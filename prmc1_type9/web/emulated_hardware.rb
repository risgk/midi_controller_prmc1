# Emulated hardware for "prmc1_type9.rb" on PicoRuby.wasm
# The states of the knobs, switches, and LEDs are kept in JavaScript ("window.prmc1Hardware" in "template.html")
require 'js'

HARDWARE = JS.global[:prmc1Hardware]

class Object
  EMULATED_LIBRARIES = ['i2c', 'uart', 'usb/cdc/midi']

  alias require_without_emulation require

  def require(name)
    return true if EMULATED_LIBRARIES.include?(name)
    require_without_emulation(name)
  end
end

class GPIO
  IN = 0
  OUT = 1

  def initialize(pin, _mode)
    @pin = pin
  end

  def read
    HARDWARE.readGpio(@pin).to_i
  end

  def write(_value)
  end
end

class UART
  @@received = []

  def initialize(**_options)
  end

  def write(data)
    HARDWARE.sendMidi(data.bytes.map { |byte| byte.to_s }.join(','))
    data.bytesize
  end

  # Returns one byte, or nil if there is none ("prmc1_type9.rb" reads byte by byte)
  def read(_length)
    @@received.shift&.chr
  end

  # Takes the bytes received by the Web browser
  def self.receive
    data = HARDWARE.receiveMidi.to_s
    data.split(',').each { |byte| @@received << byte.to_i } if data != ''
  end
end

class I2C
  BYTE_SWITCH_ADDR = 0x46

  def initialize(**_options)
    @register = 0
  end

  def write(address, register, value = nil)
    @register = register
    HARDWARE.writeRegister(address, register, value) if value
  end

  def read(address, _length)
    # The Byte Switch is read once in the main loop, so the Web browser gets the time to work here
    if address == BYTE_SWITCH_ADDR
      sleep_ms 1
      UART.receive
      ChordMonitor.update
    end

    HARDWARE.readRegister(address, @register).to_i.chr
  end
end

# Shows the notes of the current step (for the chord name), from the values in Prmc1Core of "prmc1_type9.rb"
module ChordMonitor
  @step_status_bits = 0

  def self.update
    if @core.nil?
      ObjectSpace.each_object(Prmc1Core) { |core| @core = core }
      return if @core.nil?
    end

    # changed at the beginning of each step, and 0 while the sequencer is stopped
    return if @core.step_status_bits == @step_status_bits
    @step_status_bits = @core.step_status_bits
    HARDWARE.showChord(@step_status_bits == 0 ? '' : notes.join(','), value(:@transpose))
  end

  def self.value(name)
    @core.instance_variable_get(name)
  end

  def self.notes
    step = value(:@step)
    root = value(:@root_degrees)[step]
    intervals = value(value(:@alternative_patterns)[step] ? :@alternative_arpeggio_intervals : :@arpeggio_intervals)
    scale = Prmc1Core::SCALE_NOTES
    if value(:@scale_is_pentatonic)
      scale = Prmc1Core::SCALE_NOTES_PENTATONIC
      root = Prmc1Core::PENTATONIC_ROOT_DEGREES[root]
    end
    intervals.uniq.map { |interval| scale[root + interval - 1] + value(:@transpose) }
  end
end

module USB
  module CDC
    # USB CDC MIDI is not emulated
    def self._midi_connected?
      false
    end

    def self._midi_write(_data, _offset)
      0
    end
  end
end

