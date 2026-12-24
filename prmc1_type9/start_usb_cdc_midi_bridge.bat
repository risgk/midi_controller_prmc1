@echo off
rem Double-click to start the bridge from PRMC-1 (USB CDC MIDI) to the MIDI Out port below
rem Options may be added, e.g. start_usb_cdc_midi_bridge.bat -ShowMessages
set MIDI_OUT=loopMIDI
title PRMC-1 USB CDC MIDI Bridge
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0usb_cdc_midi_bridge.ps1" -MidiOut "%MIDI_OUT%" %*
pause
