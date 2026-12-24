PRMC-1 (type-9) Web
===================

PRMC-1 Web (experimental): an emulator of PRMC-1 (type-9) that runs in a Web browser

PRMC-1 Web and Browser MIDI Link are for trying out and demos. For a steadier tempo and sound,
use the devices (PRMC-1 and a synthesizer) with MIDI.

- "prmc1_type9.rb" runs as it is on PicoRuby.wasm, with emulated hardware (knobs, switches, buttons, LEDs, MIDI IN, and MIDI OUT)
- Open "prmc1_web.html" (in the parent folder) as a local file, or on a Web server (e.g. GitHub Pages)
    - No network is needed. These files must be in the same folder:
        - "prmc1_web.html": the page, with "prmc1_type9.rb" embedded
        - "prmc1_web_picoruby.js": PicoRuby.wasm 4.0.5 https://github.com/picoruby/picoruby in one file
    - PicoRuby.wasm contains PicoRuby, mruby, Prism, Mbed TLS, SQLite, etc. Their licenses are in "licenses",
      at the beginning of "prmc1_web_picoruby.js", and in "Licenses" at the bottom of the page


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
3. Select a MIDI In port if necessary, for Clock, Start/Stop, and MIDI Thru (as MIDI IN of PRMC-1)
    - MIDI In is not used if the messages of MIDI Out come back to it (e.g. the same loopMIDI port), to avoid an endless loop
        - To check it, All Notes Off of the MIDI channel 16 is sent to MIDI Out when the ports are selected
    - "Browser MIDI Link" is only for MIDI Out
4. Turn the Power on
    - As PRMC-1, hold the blue (Z key) or red (X key) button while turning it on to change Start/Stop or the MIDI Channel
5. Set the SW Switch to "1: Start" to play


Features not in PRMC-1
----------------------

- The positions of the knobs and the Byte Switch are kept in the Web browser. "Reset Knobs and Byte Switch" puts the initial ones back
    - The transpose is 0 every time the power is turned on, as PRMC-1
- The MIDI Channel and Send and Receive Start/Stop (On or Off) are shown below the MIDI ports
    - Before the power is turned on, those for the buttons held now are shown
- "Clock" shows "External" while PRMC-1 is synced to the clock received at MIDI In
    - The BPM Knob is not used then. Turn it to go back to the internal clock, after the external clock is stopped
- "Now Playing" shows the chord of the step (some chords have no 5th), and the note on the MIDI Channel of PRMC-1


Limitations
-----------

- System Exclusive messages are not received at MIDI In
- USB CDC MIDI Out is not emulated
- The timing depends on the Web browser. The tempo is kept while the page is hidden too, with a timer in a Web Worker
    - Notes may be a little late while the Web browser is being operated
    - If the tempo is unstable, open the page in a separate window, and keep it visible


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
    - Check the software in PicoRuby.wasm, and update "licenses.rb" and "licenses"
- The development version ("prmc1_web_dev.html") is the same file with another name
