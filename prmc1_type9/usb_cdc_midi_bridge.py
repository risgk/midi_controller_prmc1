#!/usr/bin/env python3
"""Serial (raw MIDI bytes of "PicoRuby CDC MIDI") -> virtual MIDI port bridge for macOS and Linux (one way)

Requirements: pip install pyserial python-rtmidi
Usage: python3 usb_cdc_midi_bridge.py [--port /dev/...] [--show-messages]
For Windows, use start_usb_cdc_midi_bridge.bat
"""
import argparse
import sys
import time

VIRTUAL_PORT_NAME = "PRMC-1 USB CDC MIDI"


class MidiStreamParser:
    def __init__(self):
        self.status = 0
        self.need = 0
        self.data = []
        self.sysex = None

    def parse(self, chunk):
        messages = []
        for b in chunk:
            if b >= 0xF8:  # System Real-Time: may come anywhere
                if b not in (0xF9, 0xFD):
                    messages.append([b])
            elif b >= 0x80:
                if b == 0xF7 and self.sysex is not None:
                    messages.append(self.sysex + [b])
                self.sysex = None
                self.data = []
                self.status = 0
                if b < 0xF0:
                    self.status = b
                    self.need = 1 if 0xC0 <= b <= 0xDF else 2
                elif b == 0xF0:
                    self.sysex = [b]
                elif b in (0xF1, 0xF3):
                    self.status = b
                    self.need = 1
                elif b == 0xF2:
                    self.status = b
                    self.need = 2
                elif b == 0xF6:
                    messages.append([b])
            elif self.sysex is not None:
                if len(self.sysex) < 65536:
                    self.sysex.append(b)
            elif self.status != 0:  # data without status is ignored
                self.data.append(b)
                if len(self.data) == self.need:
                    messages.append([self.status] + self.data)
                    self.data = []
                    if self.status >= 0xF0:  # running status is for channel messages only
                        self.status = 0
        return messages


def find_port(ports):
    """Returns the device of the CDC interface 2 (the 3rd serial port) of R2P2, or None"""
    ports = [p for p in ports if p.vid == 0x16C0 and p.pid is not None and p.pid & 0xFF00 == 0x4000]
    for p in ports:
        if p.location and p.location.endswith(".4"):  # USB interface number (Linux)
            return p.device
    if sys.platform == "darwin" and len(ports) >= 3:  # no interface number, so by the order of the names
        return sorted(p.device for p in ports)[2]
    return None


def stop_all_notes(midi_out):
    for ch in range(16):
        midi_out.send_message([0xB0 + ch, 123, 0])


def run(args, serial, comports, midi_out):
    waiting = False
    while True:
        device = args.port or find_port(comports())  # each time, as the name may change
        if device is None:
            if not waiting:
                print("Waiting for PRMC-1 (PicoRuby CDC MIDI) to be connected (or use --port)", flush=True)
                waiting = True
            time.sleep(1)
            continue

        received = False
        try:
            with serial.Serial(device, 115200, timeout=0.5) as ser:  # DTR is turned on
                waiting = False
                print(f"{device} opened", flush=True)
                parser = MidiStreamParser()
                while True:
                    chunk = ser.read(max(1, ser.in_waiting))
                    if chunk and not received:
                        received = True
                        print("Receiving", flush=True)
                    for message in parser.parse(chunk):
                        if args.show_messages and message[0] != 0xF8:
                            print(" ".join(f"{b:02X}" for b in message), flush=True)
                        midi_out.send_message(message)
        except OSError as e:  # including serial.SerialException
            if not waiting:
                print(f"{device} is not available, retrying: {e}", flush=True)
                waiting = True
            if received:
                stop_all_notes(midi_out)
        time.sleep(1)


def main():
    ap = argparse.ArgumentParser(description="USB CDC MIDI of PRMC-1 -> virtual MIDI port (macOS and Linux)")
    ap.add_argument("--port", help="serial port (found automatically by default)")
    ap.add_argument("--show-messages", action="store_true", help="print the messages except for Clock")
    args = ap.parse_args()

    if sys.platform == "win32":
        sys.exit("For Windows, use start_usb_cdc_midi_bridge.bat")
    try:
        import rtmidi
        import serial
        from serial.tools.list_ports import comports
    except ImportError as e:
        sys.exit(f"{e}\nInstall the requirements: pip install pyserial python-rtmidi")

    midi_out = rtmidi.MidiOut(name="PRMC-1")
    midi_out.open_virtual_port(VIRTUAL_PORT_NAME)
    print(f"Select '{VIRTUAL_PORT_NAME}' in MIDI In of the synthesizer   (Ctrl+C to quit)", flush=True)
    try:
        run(args, serial, comports, midi_out)
    except KeyboardInterrupt:
        pass
    finally:
        stop_all_notes(midi_out)
        midi_out.close_port()


if __name__ == "__main__":
    main()
