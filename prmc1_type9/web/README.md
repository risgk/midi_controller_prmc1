PRMC-1 (type-9) Web
===================

PRMC-1 Web (prototype): an emulator of PRMC-1 (type-9) that runs in a Web browser

- "prmc1_type9.rb" runs as it is on PicoRuby.wasm, with emulated hardware (knobs, switches, buttons, LEDs, and MIDI OUT)
- Open "prmc1_web.html" (in the parent folder) as a local file, or on a Web server (e.g. GitHub Pages)
    - No network is needed. These files must be in the same folder:
        - "prmc1_web.html": the page, with "prmc1_type9.rb" embedded
        - "prmc1_web_picoruby.js": PicoRuby.wasm 4.0.5 https://github.com/picoruby/picoruby in one file
        - "spms1_web_synth.js": SPMS-1 Web v0.15.1, the built-in synthesizer, a copy from SPMS-1 (type-2) https://github.com/risgk/midi_synthesizer_spms1
    - The licenses of PicoRuby, mruby (in PicoRuby.wasm), and Spinel (in SPMS-1 Web) are in "licenses"


How to Use
----------

1. Open "prmc1_web.html" with Google Chrome or Microsoft Edge
2. Press "Power On"
    - MIDI Out is SPMS-1 Web (Built-in) by default. Press "Use MIDI Devices" to select other MIDI Out ports
    - As PRMC-1, hold the blue (Z key) or red (X key) button at the startup to change Start/Stop or the MIDI Channel
3. Press the SW Switch to play


Limitations
-----------

- MIDI IN (Clock, Start/Stop, and MIDI Thru) and USB CDC MIDI Out are not emulated
- The timing depends on the Web browser. The tempo gets unstable while the page is hidden
- SPMS-1 Web plays only MIDI Channel 1


Build
-----

- `ruby build.rb` (CRuby) generates "../prmc1_web.html" from "template.html", "emulated_hardware.rb", and "../prmc1_type9.rb"
    - Build again after "../prmc1_type9.rb" or the version is changed
- `ruby build_picoruby.rb DIRECTORY` generates "../prmc1_web_picoruby.js" (only when the version of PicoRuby.wasm is changed)
- The development version ("prmc1_web_dev.html") is the same file with another name
