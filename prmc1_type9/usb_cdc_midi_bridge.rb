#!/usr/bin/env ruby
# Serial (raw MIDI bytes of "PicoRuby CDC MIDI") -> virtual MIDI port bridge for macOS and Linux (one way)
# Usage: ruby usb_cdc_midi_bridge.rb [--port /dev/...] [--show-messages]
# This is for CRuby on the computer (not for PicoRuby), and needs no additional gems
# For Windows, use start_usb_cdc_midi_bridge.bat
require 'fiddle'
require 'io/console'
require 'optparse'

VIRTUAL_PORT_NAME = 'PRMC-1 USB CDC MIDI'

class MidiStreamParser
  MAX_SYSEX_BYTES = 65_536

  def initialize
    @status = nil
    @data_length = 0
    @data = []
    @sysex = nil
  end

  # Returns an array of messages (arrays of bytes)
  def parse(bytes)
    messages = []
    bytes.each do |byte|
      if byte >= 0xF8  # System Real-Time: may come anywhere
        messages << [byte] if byte != 0xF9 && byte != 0xFD
      elsif byte >= 0x80
        messages << @sysex + [byte] if byte == 0xF7 && @sysex
        @sysex = nil
        @status = nil
        @data = []
        case byte
        when 0xC0..0xDF, 0xF1, 0xF3
          @status = byte
          @data_length = 1
        when 0x80..0xEF, 0xF2
          @status = byte
          @data_length = 2
        when 0xF0
          @sysex = [byte]
        when 0xF6
          messages << [byte]
        end
      elsif @sysex
        @sysex << byte if @sysex.length < MAX_SYSEX_BYTES
      elsif @status  # data without status is ignored
        @data << byte
        if @data.length == @data_length
          messages << [@status] + @data
          @data = []
          @status = nil if @status >= 0xF0  # running status is for channel messages only
        end
      end
    end
    messages
  end
end

module Native
  INT = Fiddle::TYPE_INT
  LONG = Fiddle::TYPE_LONG
  PTR = Fiddle::TYPE_VOIDP

  def self.function(library, name, arguments, result)
    Fiddle::Function.new(library[name], arguments, result)
  end
end

# Virtual MIDI source of CoreMIDI (macOS)
class CoreMidiOut
  UTF8 = 0x08000100

  def initialize(name)
    foundation = Fiddle.dlopen('/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation')
    midi = Fiddle.dlopen('/System/Library/Frameworks/CoreMIDI.framework/CoreMIDI')
    create_string = Native.function(foundation, 'CFStringCreateWithCString', [Native::PTR, Native::PTR, Native::INT], Native::PTR)
    create_client = Native.function(midi, 'MIDIClientCreate', [Native::PTR] * 4, Native::INT)
    create_source = Native.function(midi, 'MIDISourceCreate', [Native::INT, Native::PTR, Native::PTR], Native::INT)
    @received = Native.function(midi, 'MIDIReceived', [Native::INT, Native::PTR], Native::INT)

    string = create_string.call(nil, name, UTF8)
    reference = "\0" * 4
    check('MIDIClientCreate', create_client.call(string, nil, nil, reference))
    client = reference.unpack('l')[0]
    check('MIDISourceCreate', create_source.call(client, string, reference))
    @source = reference.unpack('l')[0]
  end

  def send_message(message)
    # MIDIPacketList of one packet: numPackets, timeStamp (0: now), length, data (packed in 4 bytes)
    @received.call(@source, [1, 0, message.length].pack('LQS') + message.pack('C*'))
  end

  private

  def check(name, status)
    raise "#{name} failed: #{status}" if status != 0
  end
end

# Port of the ALSA sequencer (Linux)
class AlsaMidiOut
  OPEN_OUTPUT = 1
  CAPABILITY = (1 << 0) | (1 << 5)  # READ, SUBS_READ
  PORT_TYPE = (1 << 1) | (1 << 20)  # MIDI_GENERIC, APPLICATION
  EVENT_SIZE = 28
  QUEUE_DIRECT = 253
  ADDRESS_SUBSCRIBERS = 254
  ADDRESS_UNKNOWN = 253

  def initialize(name)
    alsa = Fiddle.dlopen('libasound.so.2')
    open_sequencer = Native.function(alsa, 'snd_seq_open', [Native::PTR, Native::PTR, Native::INT, Native::INT], Native::INT)
    set_name = Native.function(alsa, 'snd_seq_set_client_name', [Native::PTR, Native::PTR], Native::INT)
    create_port = Native.function(alsa, 'snd_seq_create_simple_port', [Native::PTR, Native::PTR, Native::INT, Native::INT], Native::INT)
    @output = Native.function(alsa, 'snd_seq_event_output_direct', [Native::PTR, Native::PTR], Native::INT)
    create_encoder(alsa)

    reference = "\0" * Fiddle::SIZEOF_VOIDP
    result = open_sequencer.call(reference, 'default', OPEN_OUTPUT, 0)
    raise "Cannot open the ALSA sequencer: #{result}" if result < 0
    @sequencer = Fiddle::Pointer.new(reference.unpack('J')[0])
    set_name.call(@sequencer, name)
    @port = create_port.call(@sequencer, name, CAPABILITY, PORT_TYPE)
    raise "Cannot create the port of the ALSA sequencer: #{@port}" if @port < 0
  end

  def send_message(message)
    encode(message) { |event| @output.call(@sequencer, event) }
  end

  private

  def create_encoder(alsa)
    new_encoder = Native.function(alsa, 'snd_midi_event_new', [Native::LONG, Native::PTR], Native::INT)
    @encode_byte = Native.function(alsa, 'snd_midi_event_encode_byte', [Native::PTR, Native::INT, Native::PTR], Native::INT)
    reference = "\0" * Fiddle::SIZEOF_VOIDP
    raise 'Cannot create the ALSA MIDI encoder' if new_encoder.call(MidiStreamParser::MAX_SYSEX_BYTES + 1, reference) < 0
    @encoder = Fiddle::Pointer.new(reference.unpack('J')[0])
    @event = Fiddle::Pointer.malloc(EVENT_SIZE, Fiddle::RUBY_FREE)
  end

  # snd_seq_event_t: type, flags, tag, queue, time (8 bytes), source (client, port), dest (client, port), data (12 bytes)
  def encode(message)
    @event[0, EVENT_SIZE] = "\0" * EVENT_SIZE
    message.each do |byte|
      next if @encode_byte.call(@encoder, byte, @event) != 1
      @event[3] = QUEUE_DIRECT
      @event[13] = @port
      @event[14] = ADDRESS_SUBSCRIBERS
      @event[15] = ADDRESS_UNKNOWN
      yield @event
    end
  end
end

# Finds the serial port of the CDC interface 2 (the 3rd serial port) of R2P2
module PortFinder
  def self.find
    RUBY_PLATFORM.include?('darwin') ? find_macos(Dir.glob('/dev/cu.usbmodem*')) : find_linux('/sys/class/tty')
  end

  def self.find_linux(directory)
    Dir.glob("#{directory}/ttyACM*").sort.each do |tty|
      interface = File.realpath("#{tty}/device")
      next if File.read("#{interface}/bInterfaceNumber").strip != '04'
      device = File.dirname(interface)
      next if File.read("#{device}/idVendor").strip != '16c0' || File.read("#{device}/idProduct").strip !~ /\A40/
      return "/dev/#{File.basename(tty)}"
    rescue SystemCallError
      next  # disconnected just now
    end
    nil
  end

  # The names end with the USB interface number + 1, so the serial ports of R2P2 end with 1, 3, and 5
  def self.find_macos(paths)
    paths.sort.find do |path|
      path.end_with?('5') && paths.include?(path.sub(/5\z/, '1')) && paths.include?(path.sub(/5\z/, '3'))
    end
  end
end

class Bridge
  def initialize(midi_out:, port: nil, show_messages: false)
    @midi_out = midi_out
    @port = port
    @show_messages = show_messages
    @waiting = false
  end

  def run
    loop do
      path = @port || PortFinder.find  # each time, as the name may change
      if path
        forward(path)
      else
        notice('Waiting for PRMC-1 (PicoRuby CDC MIDI) to be connected (or use --port)')
      end
      sleep 1
    end
  end

  def stop_all_notes
    16.times { |channel| @midi_out.send_message([0xB0 + channel, 123, 0]) }
  end

  private

  # Prints the message only once while waiting
  def notice(message)
    puts message if !@waiting
    @waiting = true
  end

  def forward(path)
    received = false
    # DTR is turned on by opening the port
    File.open(path, File::RDWR | File::NOCTTY | File::NONBLOCK) do |serial|
      serial.raw!
      @waiting = false
      puts "#{path} opened"
      parser = MidiStreamParser.new
      loop do
        serial.wait_readable
        bytes = serial.read_nonblock(4096, exception: false)
        next if bytes == :wait_readable
        raise EOFError, 'disconnected' if bytes.nil?
        puts 'Receiving' if !received
        received = true
        parser.parse(bytes.bytes).each do |message|
          puts message.map { |byte| format('%02X', byte) }.join(' ') if @show_messages && message[0] != 0xF8
          @midi_out.send_message(message)
        end
      end
    end
  rescue SystemCallError, IOError => e
    notice("#{path} is not available, retrying: #{e.message}")
    stop_all_notes if received
  end
end

if $PROGRAM_NAME == __FILE__
  $stdout.sync = true
  options = {}
  OptionParser.new do |parser|
    parser.on('--port PORT', 'serial port (found automatically by default)') { |value| options[:port] = value }
    parser.on('--show-messages', 'print the messages except for Clock') { options[:show_messages] = true }
  end.parse!

  begin
    case RUBY_PLATFORM
    when /darwin/ then midi_out = CoreMidiOut.new(VIRTUAL_PORT_NAME)
    when /linux/ then midi_out = AlsaMidiOut.new(VIRTUAL_PORT_NAME)
    else abort 'For Windows, use start_usb_cdc_midi_bridge.bat'
    end
  rescue Fiddle::DLError, RuntimeError => e
    abort "Cannot create the virtual MIDI port: #{e.message}"
  end

  puts "Select '#{VIRTUAL_PORT_NAME}' in MIDI In of the synthesizer   (Ctrl+C to quit)"
  bridge = Bridge.new(midi_out: midi_out, **options)
  begin
    bridge.run
  rescue Interrupt
    # quit
  ensure
    bridge.stop_all_notes
  end
end
