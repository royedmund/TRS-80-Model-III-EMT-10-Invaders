# TRS-80 Model III EMT-10 Invaders — Star Siege

Original Z80 Space Invaders-style game for Model III, 48 KB, LDOS 5.3.1. Cassette laser/explosion effects plus Yamaha EMT-10 music (native voice selection, bass split as appropriate). Title composition, adaptive soundtrack, attract mode, graphics and gameplay retained.

## Shared MIDI interface

Use [central Pico 2 hardware](https://github.com/royedmund/TRS-80-Model-III-Simple-Midi-Out/tree/main/Pico2/OTG) and [v0.4 live protocol](https://github.com/royedmund/TRS-80-Model-III-Simple-Midi-Out/blob/main/INTERFACE.md), Visual firmware at 19200 baud 8N1. The game opens live MIDI with 58h, sends channel messages and closes with F4h. No alternate transport is maintained. The timer choice is 2=25 Hz or 3=30 Hz; it is not a firmware selection.

## Build and play

```sh
python build.py
```

Import INVADERS.CMD into LDOS. ENTER starts music/title, CLEAR starts cassette-only gameplay, SPACE starts/advances game or attract mode as indicated on the title, arrows move, BREAK exits. Select the EMT-10 receive channel 1, enable program changes and set appropriate Bass Split/voice mode. The original cassette sound output remains separate.

New transport build: [INVADERS.CMD](INVADERS.CMD), 5877 bytes; assembled with equivalent two-pass Z80 encoder, 128-byte LDOS load records verified. Physical and full emulator regression tests remain pending. Historical builds, documentation and tests are available in [Git history](https://github.com/royedmund/TRS-80-Model-III-EMT-10-Invaders/tree/a44c659c0d9d3402110fa2b334335cc6508652e9). Original INTRO.MID, source, build and graphics tests retained. Run build.py before regression tests; game-harness assertions updated for the new session bytes but not executed here.

MIT licensed; see LICENSE. Original musical and game work by project contributors; development assistance from ChatGPT Plus.
