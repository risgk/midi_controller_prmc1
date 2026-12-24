#!/usr/bin/env ruby
# Serial (raw MIDI bytes of "PicoRuby CDC MIDI") -> MIDI port bridge for macOS, Linux, and Windows (one way)
# Usage: ruby usb_cdc_midi_bridge.rb [--port PORT] [--midi-out NAMES] [--show-messages]
# This is for CRuby on the computer (not for PicoRuby), and needs no additional gems
# On macOS and Linux, a virtual MIDI port is made. On Windows, an existing MIDI Out port (e.g. loopMIDI) is used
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

  def close
    # The virtual MIDI port is removed when the process ends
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

  def close
    # The virtual MIDI port is removed when the process ends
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

# MIDI Out port of WinMM (Windows)
class WinMidiOut
  # What is sent to the side A of the loopback of Windows comes out of the side B
  DEFAULT_NAMES = 'Default App Loopback (A);loopMIDI'
  CAPS_SIZE = 84
  HEADER_SIZE = 112  # MIDIHDR (packed) on 64-bit Windows
  STILL_PLAYING = 65

  attr_reader :name

  # names: parts of the names of the ports separated by ; (the first one available is used)
  def initialize(names)
    raise 'Only 64-bit Ruby is supported' if Fiddle::SIZEOF_VOIDP != 8
    winmm = Fiddle.dlopen('winmm.dll')
    @get_count = Native.function(winmm, 'midiOutGetNumDevs', [], Native::INT)
    @get_caps = Native.function(winmm, 'midiOutGetDevCapsW', [Native::PTR, Native::PTR, Native::INT], Native::INT)
    @open = Native.function(winmm, 'midiOutOpen', [Native::PTR, Native::INT, Native::PTR, Native::PTR, Native::INT], Native::INT)
    @short = Native.function(winmm, 'midiOutShortMsg', [Native::PTR, Native::INT], Native::INT)
    @prepare, @long, @unprepare = %w[midiOutPrepareHeader midiOutLongMsg midiOutUnprepareHeader].map do |name|
      Native.function(winmm, name, [Native::PTR, Native::PTR, Native::INT], Native::INT)
    end
    @reset = Native.function(winmm, 'midiOutReset', [Native::PTR], Native::INT)
    @close = Native.function(winmm, 'midiOutClose', [Native::PTR], Native::INT)
    @errors = 0
    open_first(names)
  end

  def send_message(message)
    result = message[0] == 0xF0 ? send_sysex(message) : @short.call(@handle, self.class.pack_short(message))
    return if result == 0
    @errors += 1
    puts "MIDI Out error #{result} (#{@errors} times)" if @errors <= 10 || @errors % 1000 == 0
  end

  def close
    @reset.call(@handle)
    @close.call(@handle)
  end

  # The unused bytes must be 0
  def self.pack_short(message)
    message.each_with_index.sum { |byte, index| byte << (8 * index) }
  end

  private

  def open_first(names)
    ports = Array.new(@get_count.call) { |id| port_name(id) }
    names.split(';').map(&:strip).reject(&:empty?).each do |candidate|
      ports.each_with_index do |port, id|
        next if !port.downcase.include?(candidate.downcase)
        reference = "\0" * Fiddle::SIZEOF_VOIDP
        result = @open.call(reference, id, nil, nil, 0)
        if result == 0
          @handle = Fiddle::Pointer.new(reference.unpack('J')[0])
          @name = port
          return
        end
        puts "Cannot open MIDI Out '#{port}': error #{result}"
      end
    end
    raise "No MIDI Out port of '#{names}' is available. If you use loopMIDI, start loopMIDI first\n" \
          "MIDI Out ports:\n#{ports.map { |port| "  #{port}" }.join("\n")}"
  end

  def port_name(id)
    caps = "\0" * CAPS_SIZE
    return '' if @get_caps.call(id, caps, CAPS_SIZE) != 0
    caps.byteslice(8, 64).force_encoding('UTF-16LE').encode('UTF-8', invalid: :replace, undef: :replace).sub(/\0.*/m, '')
  end

  def send_sysex(message)
    data = Fiddle::Pointer.malloc(message.length)
    header = Fiddle::Pointer.malloc(HEADER_SIZE)
    data[0, message.length] = message.pack('C*')
    header[0, HEADER_SIZE] = [data.to_i, message.length].pack('JL').ljust(HEADER_SIZE, "\0")
    result = @prepare.call(@handle, header, HEADER_SIZE)
    if result == 0
      result = @long.call(@handle, header, HEADER_SIZE)
      retries = 0
      while @unprepare.call(@handle, header, HEADER_SIZE) == STILL_PLAYING
        retries += 1
        return STILL_PLAYING if retries > 1000  # the memory is still in use, so it is not freed
        sleep 0.001
      end
    end
    Fiddle.free(data.to_i)
    Fiddle.free(header.to_i)
    result
  end
end

# Serial port of macOS and Linux
class UnixSerialPort
  # DTR is turned on by opening the port
  def self.open(path)
    File.open(path, File::RDWR | File::NOCTTY | File::NONBLOCK) do |file|
      file.raw!
      yield new(file)
    end
  end

  def initialize(file)
    @file = file
  end

  # Waits for data, and returns it (may be empty)
  def read
    @file.wait_readable
    data = @file.read_nonblock(4096, exception: false)
    raise EOFError, 'disconnected' if data.nil?
    data == :wait_readable ? '' : data
  end
end

# Serial port of Windows
class WindowsSerialPort
  GENERIC_READ_WRITE = -0x40000000  # 0xC0000000 as a signed integer
  OPEN_EXISTING = 3
  INVALID_HANDLE = [-1, 0xFFFFFFFFFFFFFFFF]  # signed or unsigned
  DCB_SIZE = 28
  DCB_FLAGS = (1 << 0) | (1 << 4) | (1 << 12)  # fBinary, DTR_CONTROL_ENABLE, RTS_CONTROL_ENABLE
  # Returns as soon as any data is received, or in 500 ms
  TIMEOUTS = [0xFFFFFFFF, 0xFFFFFFFF, 500, 0, 0].pack('L5')
  BUFFER_SIZE = 4096

  def self.open(name)
    port = new(name)
    begin
      yield port
    ensure
      port.close
    end
  end

  def initialize(name)
    kernel = Fiddle.dlopen('kernel32.dll')
    create = Native.function(kernel, 'CreateFileW', [Native::PTR, Native::INT, Native::INT, Native::PTR, Native::INT, Native::INT, Native::PTR], Native::PTR)
    get_state = Native.function(kernel, 'GetCommState', [Native::PTR, Native::PTR], Native::INT)
    set_state = Native.function(kernel, 'SetCommState', [Native::PTR, Native::PTR], Native::INT)
    set_timeouts = Native.function(kernel, 'SetCommTimeouts', [Native::PTR, Native::PTR], Native::INT)
    @read_file = Native.function(kernel, 'ReadFile', [Native::PTR, Native::PTR, Native::INT, Native::PTR, Native::PTR], Native::INT)
    @close_handle = Native.function(kernel, 'CloseHandle', [Native::PTR], Native::INT)

    path = "\\\\.\\#{name}\0".encode('UTF-16LE')
    @handle = create.call(path, GENERIC_READ_WRITE, 0, nil, OPEN_EXISTING, 0, nil)
    raise IOError, 'cannot open (in use, or disconnected)' if INVALID_HANDLE.include?(@handle.to_i)

    dcb = [DCB_SIZE].pack('L').ljust(DCB_SIZE, "\0")
    succeeded = get_state.call(@handle, dcb) != 0
    dcb[4, 8] = [115_200, DCB_FLAGS].pack('L2')
    dcb[18, 3] = [8, 0, 0].pack('C3')  # 8 bits, no parity, 1 stop bit
    succeeded &&= set_state.call(@handle, dcb) != 0 && set_timeouts.call(@handle, TIMEOUTS) != 0
    return if succeeded
    close
    raise IOError, 'cannot set up'
  end

  # Waits for data, and returns it (may be empty)
  def read
    buffer = "\0".b * BUFFER_SIZE
    length = "\0" * 4
    if @read_file.call(@handle, buffer, BUFFER_SIZE, length, nil) == 0
      raise IOError, 'disconnected'
    end
    buffer.byteslice(0, length.unpack('L')[0])
  end

  def close
    @close_handle.call(@handle)
  end
end

# Finds the serial port of the CDC interface 2 (the 3rd serial port) of R2P2
module PortFinder
  def self.find
    case RUBY_PLATFORM
    when /darwin/ then find_macos(Dir.glob('/dev/cu.usbmodem*'))
    when /mingw|mswin/ then find_windows
    else find_linux('/sys/class/tty')
    end
  end

  # The registry keeps the devices once connected, so only the COM ports in use now are chosen
  def self.find_windows
    require 'win32/registry'
    root = Win32::Registry::HKEY_LOCAL_MACHINE
    connected = []
    root.open('HARDWARE\\DEVICEMAP\\SERIALCOMM') { |key| key.each_value { |_name, _type, data| connected << data } }
    root.open('SYSTEM\\CurrentControlSet\\Enum\\USB') do |usb|
      usb.each_key do |id, _time|
        next if id !~ /\AVID_16C0&PID_40\h\h&MI_04\z/i
        usb.open(id) do |device|
          device.each_key do |instance, _time2|
            name = device.open("#{instance}\\Device Parameters") { |key| key['PortName'] }
            return name if connected.include?(name)
          rescue Win32::Registry::Error
            next
          end
        end
      end
    end
    nil
  rescue Win32::Registry::Error  # e.g. no COM port
    nil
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
  def initialize(midi_out:, serial_port_class: UnixSerialPort, port: nil, show_messages: false)
    @midi_out = midi_out
    @serial_port_class = serial_port_class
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
    @serial_port_class.open(path) do |serial|
      @waiting = false
      puts "#{path} opened"
      parser = MidiStreamParser.new
      loop do
        data = serial.read
        next if data.empty?
        puts 'Receiving' if !received
        received = true
        parser.parse(data.bytes).each do |message|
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
  midi_out_names = nil
  OptionParser.new do |parser|
    parser.on('--port PORT', 'serial port (found automatically by default)') { |value| options[:port] = value }
    parser.on('--show-messages', 'print the messages except for Clock') { options[:show_messages] = true }
    parser.on('--midi-out NAMES', 'MIDI Out ports to try, separated by ; (Windows only)') { |value| midi_out_names = value }
  end.parse!

  begin
    port_name = VIRTUAL_PORT_NAME
    case RUBY_PLATFORM
    when /darwin/
      midi_out = CoreMidiOut.new(VIRTUAL_PORT_NAME)
    when /mingw|mswin/
      midi_out = WinMidiOut.new(midi_out_names || WinMidiOut::DEFAULT_NAMES)
      puts "MIDI Out: #{midi_out.name}"
      port_name = midi_out.name.sub('Loopback (A)', 'Loopback (B)')
      options[:serial_port_class] = WindowsSerialPort
    else
      midi_out = AlsaMidiOut.new(VIRTUAL_PORT_NAME)
    end
  rescue Fiddle::DLError, RuntimeError => e
    abort "Cannot open the MIDI port: #{e.message}"
  end

  puts "Select '#{port_name}' in MIDI In of the synthesizer   (Ctrl+C to quit)"
  bridge = Bridge.new(midi_out: midi_out, **options)
  begin
    bridge.run
  rescue Interrupt
    # quit
  ensure
    bridge.stop_all_notes
    midi_out.close
    puts 'The bridge is stopped'
  end
end
