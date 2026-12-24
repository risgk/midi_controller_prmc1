PRMC-1 (type-9) Web
===================

PRMC-1 Web (experimental): an emulator of PRMC-1 (type-9) that runs in a Web browser

- "prmc1_type9.rb" runs as it is on PicoRuby.wasm, with emulated hardware (knobs, switches, buttons, LEDs, and MIDI OUT)
- Open "prmc1_web.html" (in the parent folder) as a local file, or on a Web server (e.g. GitHub Pages)
    - No network is needed. These files must be in the same folder:
        - "prmc1_web.html": the page, with "prmc1_type9.rb" embedded
        - "prmc1_web_picoruby.js": PicoRuby.wasm 4.0.5 https://github.com/picoruby/picoruby in one file
    - The licenses of PicoRuby and mruby (in PicoRuby.wasm) are in "licenses"


How to Use
----------

1. Open "prmc1_web.html" with Google Chrome or Microsoft Edge, and allow the use of MIDI devices
2. Select a MIDI Out port
    - "Browser MIDI Link" plays another page which supports it in the same Web browser, with no driver:
      select "Browser MIDI Link" also in MIDI In of SPMS-1 (type-2) Editor, and "SPMS-1 Web (Built-in)" in its MIDI Out
        - SPMS-1 (type-2) v0.16.0 or later is needed
        - Both pages must be on the same site (e.g. risgk.github.io), or both must be local files
    - To play another software synthesizer on the same computer, use a virtual MIDI port:
      loopMIDI (Windows), IAC Driver (macOS), etc. Select the same port in MIDI In of the synthesizer
    - The bridges for USB CDC MIDI Out are not needed
3. Turn the Power on
    - As PRMC-1, hold the blue (Z key) or red (X key) button at the startup to change Start/Stop or the MIDI Channel
4. Set the SW Switch to "1: Start" to play


Limitations
-----------

- MIDI IN (Clock, Start/Stop, and MIDI Thru) and USB CDC MIDI Out are not emulated
- The timing depends on the Web browser. The tempo gets unstable while the page is hidden
    - To use it with another Web page, open them in separate windows, and keep both visible


Browser MIDI Link
-----------------

- MIDI messages are sent with BroadcastChannel, a standard feature of Web browsers
    - Channel name: "browser-midi-link"
    - Data: `{ data: [144, 60, 100] }`, an array of the bytes of one MIDI message
- There is no ID of the sender or the receiver: every page listening to it receives all the messages


Build
-----

- `ruby build.rb` (CRuby) generates "../prmc1_web.html" from "template.html", "emulated_hardware.rb", and "../prmc1_type9.rb"
    - Build again after "../prmc1_type9.rb" or the version is changed
- `ruby build_picoruby.rb DIRECTORY` generates "../prmc1_web_picoruby.js" (only when the version of PicoRuby.wasm is changed)
- The development version ("prmc1_web_dev.html") is the same file with another name
