# Star Siege — General MIDI edition (v0.9.3 development)

**Star Siege — General MIDI Edition** is a new implementation inspired by Tim Walter (TechPrototyper) and his [TRS-80 Space Invaders project](https://github.com/TechPrototyper/trs80-space-invaders). Our version uses General MIDI audio through the shared Pico 2 interface.

Project: [TRS-80 Model III MIDI Invaders](https://github.com/royedmund/TRS-80-Model-III-MIDI-Invaders)

TRS-80 Model III, 48 KB, LDOS 5.3.1. Original Z80 gameplay and graphics; all audio now uses General MIDI 1 via the shared Pico 2 interface. No cassette pulses or EMT-10 native patches.

## Hardware and controls
Use the [central Pico 2 live interface](https://github.com/royedmund/TRS-80-Model-III-Simple-Midi-Out/blob/main/INTERFACE.md), PICOOTGV v0.4 live-capable firmware, 19200 baud 8N1, MAX3232, USB MIDI adapter and GM sound module (e.g. SC-55). No central firmware, MIDIPLAY or MIDITRAK changes in this revision.
The title automatically plays INTRO.MID's embedded score when the main menu appears (including after returning from play or demo). ENTER or CLEAR starts gameplay immediately, stopping any title music; SPACE starts attract or fires; arrows move; CLEAR during play or demo returns to the main menu (with MIDI cleanup and key-release gating); BREAK exits. Attract starts automatically six seconds after the eight-second title finishes (or six seconds after the menu appears if audio is unavailable). SPACE starts it immediately. AI prioritises the mystery UFO using a 13-update intercept lead, then selects the lowest occupied alien row and nearest live alien. It prefers open bunker lanes within the chosen target's hitbox. Select 2/3 for 25/30 Hz LDOS. If the UART fails to open, gameplay continues silently. Delivery remains unacknowledged; hardware validation pending.

## Demo AI — predictive spaceship targeting

The attract-mode AI reassesses its target on every game update instead of following a fixed patrol route.

### Priority 1 — Mystery spaceship (500 points)

The spaceship travels from left to right across the top of the screen (row 1), moving one character column per game update. A laser launched from the player's cannon at row 14 takes 13 updates to reach row 1. Rather than aiming at the spaceship's current position, the AI calculates where it will be when the laser arrives.

```text
Current spaceship position: X
Predicted spaceship position: X + 13
Valid laser columns: X + 13 through X + 16
Cannon left-edge positions: X + 12 through X + 15
```

For example, if the spaceship is currently at column 20, its predicted left edge is column 33. The AI aims the laser at one of columns 33–36, preferring an unobstructed firing lane through the two bunker rows and then the shortest movement distance within that range. It recalculates the intercept each update as the spaceship moves.

```text
Row 1       [UFO] ---------> [Predicted UFO]
                                  ^
                                  | Laser
                                  |
Rows 11–12    [Bunker]       Gap       [Bunker]
                                  |
Row 14                         [Cannon]
```

The AI fires only when aligned, no previous laser is active, and the fire latch has been released. When the spaceship reaches column 48 or beyond, a newly launched laser cannot reach it before it leaves the screen at column 61, so the AI waits for it to disappear.

### Priority 2 — Lowest and nearest surviving alien

When no spaceship is visible, the AI scans the 35 alien presence flags from the lowest row upwards. It selects the nearest live alien within the first occupied row, breaking equal-distance ties in favour of the leftmost alien. Within that alien's three-column hitbox it prefers a clear firing lane through both bunker rows; if none is clear, it aims through the nearest destructible bunker.

```mermaid
flowchart TD
    A[Reassess target every game update] --> B{Mystery spaceship visible?}
    B -- Yes --> C{Intercept still possible?}
    C -- Yes --> D[Predict position 13 updates ahead]
    C -- No --> E[Wait for spaceship to leave]
    B -- No --> F[Find lowest occupied alien row]
    F --> G[Select nearest surviving alien]
    D --> H[Choose firing lane within target hitbox]
    G --> H
    H --> I[Move cannon into position]
    I --> J{Aligned and laser available?}
    J -- Yes --> K[Fire]
    J -- No --> A
    K --> A
    E --> A
```

This uses the same player movement, projectile, collision and scoring routines as manual gameplay. Demo scores do not affect the session high score. CLEAR returns to the main menu and closes the live MIDI session. No Pico 2 firmware changes are required.

Implementation: `demo_keys`, `demo_aliens` and `demo_aim_range` in [INVADERS.ASM](INVADERS.ASM). Eleven focused machine-code AI cases passed; physical interception success and full gameplay remain to be verified. Run `python test_demo_ai.py` after rebuilding for the focused regression suite.

## Audio

### Sci-fi title soundtrack

The eight-second opening automatically begins after the title screen is drawn and GM reset settles; the menu remains responsive while it plays. It retains the original synth bass, brass, saw lead and pad motif, and adds GM Atmosphere (program 99), Goblins (101), Sci-Fi (103), Orchestra Hit (55), crashes and snare build-up. Four timed sci-fi pitch sweeps evoke the mystery spaceship, with an accented closing chord. Programs 99 and 101 are title-only; gameplay restores the existing GM patches. Starting gameplay or demo, natural completion, or exit silences all used channels and recentres the sci-fi pitch bend. The same 25/30 Hz timer and existing live MIDI firmware are used. The new score is original, generated by `make_intro.py`, and embedded for both clocks by `embed_intro.py`.

Zero-based programs: ch1 Synth Bass 1 (38), ch2 Synth Brass 1 (62), ch3 Saw Lead (81), ch4 Polysynth (90), ch5 Square Lead (80), ch6 Gunshot (127), ch7 Sci-Fi (103), ch8 Orchestra Hit (55; briefly Synth Brass 1 for wave fanfare), ch10 GM percussion. Four-voice adaptive gameplay music, expanded eight-second title, live MIDI-only attract mode, laser pitch sweep, layered damage and alien/UFO hits, UFO pitch modulation, wave fanfare, descending game-over cue. A single priority effect sequencer can preempt earlier effects; the UFO voice and music are separate. Effect delays are 30 Hz ticks and are slightly longer at 25 Hz. The game sends a GM1 reset at session start, waits four LDOS ticks, and silences used channels on exit. A 64-byte linear batch is never overwritten during gameplay; no blocking UART wait in frame processing. USB timing remains dependent on the existing firmware.

## Build
```sh
python make_intro.py
python embed_intro.py
python build.py
```
Import INVADERS.CMD into LDOS (8.3 naming). Development validation: Independent two-pass encoder reproduced the previous main CMD byte-for-byte, assembled the new source and emitted the new CMD/MAP. A separate instruction-level mock of the assembled CMD passed nine scenarios: full intro at 25/30 Hz, SPACE/CLEAR skip, direct start, unavailable UART, BREAK during intro, manual and automatic attract mode. It checked stack restoration, no cassette writes, valid MIDI framing and no active notes at live close. User confirmed audible v0.4 live MIDI with 671 USB packets and zero USB/UART errors on the initial GM build; the new title mix and later gameplay changes still need hardware validation. Native Python test suite remains pending. Updated regression scripts: `python test_game.py`, `python test_graphics.py`, `python test_audio_clock.py`, `python test_midi_fx.py`. v0.9.1 CMD/MAP rebuilt with baseline-matching encoder; 11 focused machine-code AI cases passed (UFO priority/lead, nearest lowest row, bunker lane, shot and key latches); full gameplay and physical verification pending. The historical cassette test is available on main/history. MIT licence.

### Automatic title playback (v0.9.3)
The foreground menu calls the title sequencer on every pass. Changing 25/30 Hz during playback restarts the title at the selected clock. After natural completion the live session is closed, preventing the firmware's inactivity timeout while waiting in the menu. Entering gameplay or demo during playback reuses the existing session after note cleanup. No file transfer or disk read is required. The title MIDI file and game AI are unchanged. CMD/MAP rebuilt with baseline-matching encoder; physical timing and the updated mock suite are not yet verified.

## References and acknowledgements

- Tim Walter (TechPrototyper) — [TRS-80 Space Invaders](https://github.com/TechPrototyper/trs80-space-invaders), inspiration for this new implementation.
- [TRS-80 Model III EMT-10 Invaders](https://github.com/royedmund/TRS-80-Model-III-EMT-10-Invaders) — earlier Star Siege implementation.
- [TRS-80 Model III Simple MIDI Out](https://github.com/royedmund/TRS-80-Model-III-Simple-Midi-Out) — shared Pico 2 hardware, firmware and MIDI protocol.
- [TRS-80 Model III MIDI Invaders](https://github.com/royedmund/TRS-80-Model-III-MIDI-Invaders) — current General MIDI edition.
