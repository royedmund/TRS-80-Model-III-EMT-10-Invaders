# Star Siege v0.9 — General MIDI prototype

Source-only development branch. The checked-in CMD, MAP and INTRO.MID inherited from main are OLD and must be regenerated before testing.

## Hardware

Independent transparent raw MIDI bridge: Model III RS-232 9600 8N1 -> MAX3232 -> dedicated serial-to-MIDI bridge -> DIN MIDI at 31250 -> SC-55 MIDI IN. Use a compliant MIDI output circuit. No Pico 2 player hardware, SMF upload protocol, or timed Nano tokens. Set SC-55 to GM mode manually before launch. No firmware change has been made. A transparent bridge must be available separately.

## Audio

Channels 1/2: Synth Bass 1 / Synth Brass 1, adaptive original ostinato. Channel 4: Sawtooth laser, 5: Brightness UFO hit, 6: Synth Drum alien hit, 7: Orchestra Hit player damage, 10: standard percussion layered with each effect. The intro retains its original composition with a single GM synth bass patch. Effects are nonblocking with explicit releases after five logical ticks, or earlier on retrigger. One pending effect and one active effect; bursts may replace older effects. CLEAR retains cassette effects; demo remains silent. Raw 25/30 Hz via 2/3. Cleanup uses channel-specific note offs/controllers. No wave fanfare, separate pad, or game-over music yet.

## Build

From this branch run:

```sh
python make_intro.py
python embed_intro.py
python build.py
```

Transfer the rebuilt INVADERS.CMD (binary) to LDOS. Old tests assume EMT-10 and timed modes; adapt expectations before treating them as GM regression tests. Check both clock rates, intro skip/mute, all four effects, rapid retrigger, demo silence, BREAK and unavailable UART. Capture raw serial to verify messages. The source has not been assembled or exercised in this session; physical audio quality and timing are unverified. Main remains the original release.
