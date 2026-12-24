PRMC-1 (type-9) Web
===================

PRMC-1 Web (prototype): an emulator of PRMC-1 (type-9) that runs in a Web browser

- "prmc1_type9.rb" runs as it is on PicoRuby.wasm, with emulated hardware (knobs, switches, buttons, LEDs, and MIDI OUT)
- "prmc1_web.html" (in the parent folder): the built file. Open it as a local file or on a Web server (e.g. GitHub Pages)
    - An Internet connection is needed: PicoRuby.wasm (jsDelivr) and SPMS-1 Web (risgk.github.io) are loaded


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
- The development version ("prmc1_web_dev.html") is the same file with another name
