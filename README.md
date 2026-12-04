# Star Siege — General MIDI edition (v0.9.1 development)
TRS-80 Model III, 48 KB, LDOS 5.3.1. Original Z80 gameplay and graphics; all audio now uses General MIDI 1 via the shared Pico 2 interface. No cassette pulses or EMT-10 native patches.

## Hardware and controls
Use the [central Pico 2 live interface](https://github.com/royedmund/TRS-80-Model-III-Simple-Midi-Out/blob/main/INTERFACE.md), PICOOTGV v0.4 live-capable firmware, 19200 baud 8N1, MAX3232, USB MIDI adapter and GM sound module (e.g. SC-55). No central firmware, MIDIPLAY or MIDITRAK changes in this revision.
ENTER plays title then starts; CLEAR skips title and starts with GM audio; SPACE starts attract or fires; arrows move; CLEAR during play or demo returns to the main menu (with MIDI cleanup and key-release gating); BREAK exits. Attract starts automatically after six seconds. AI prioritises the mystery UFO using a 13-update intercept lead, then selects the lowest occupied alien row and nearest live alien. It prefers open bunker lanes within the chosen target's hitbox. Select 2/3 for 25/30 Hz LDOS. If the UART fails to open, gameplay continues silently. Delivery remains unacknowledged; hardware validation pending.

## Audio
Zero-based programs: ch1 Synth Bass 1 (38), ch2 Synth Brass 1 (62), ch3 Saw Lead (81), ch4 Polysynth (90), ch5 Square Lead (80), ch6 Gunshot (127), ch7 Sci-Fi (103), ch8 Orchestra Hit (55; briefly Synth Brass 1 for wave fanfare), ch10 GM percussion. Four-voice adaptive gameplay music, expanded eight-second title, live MIDI-only attract mode, laser pitch sweep, layered damage and alien/UFO hits, UFO pitch modulation, wave fanfare, descending game-over cue. A single priority effect sequencer can preempt earlier effects; the UFO voice and music are separate. Effect delays are 30 Hz ticks and are slightly longer at 25 Hz. The game sends a GM1 reset at session start, waits four LDOS ticks, and silences used channels on exit. A 64-byte linear batch is never overwritten during gameplay; no blocking UART wait in frame processing. USB timing remains dependent on the existing firmware.

## Build
```sh
python make_intro.py
python embed_intro.py
python build.py
```
Import INVADERS.CMD into LDOS (8.3 naming). Development validation: Independent two-pass encoder reproduced the previous main CMD byte-for-byte, assembled the new source and emitted the new CMD/MAP. A separate instruction-level mock of the assembled CMD passed nine scenarios: full intro at 25/30 Hz, SPACE/CLEAR skip, direct start, unavailable UART, BREAK during intro, manual and automatic attract mode. It checked stack restoration, no cassette writes, valid MIDI framing and no active notes at live close. Native Python test suite and physical hardware/USB validation remain pending. Updated regression scripts: `python test_game.py`, `python test_graphics.py`, `python test_audio_clock.py`, `python test_midi_fx.py`. v0.9.1 CMD/MAP rebuilt with baseline-matching encoder; 11 focused machine-code AI cases passed (UFO priority/lead, nearest lowest row, bunker lane, shot and key latches); full gameplay and physical verification pending. The historical cassette test is available on main/history. MIT licence.
