The first release: the Atari Lynx core of the MiSTer project
(AtariLynx_MiSTer by Robert Peip and contributors), ported to the MEGA65.

**Boards:** R6 (tested on real hardware) and R3 / R3A (built and checked for
timing, **not tested on real hardware**: if you own an R3 or R3A, please
report how the core works). No builds for R4 and R5.

**You need the boot ROM of the Lynx** (512 bytes, not included): copy your own
dump to `/lynx/lynxboot.img` on the SD card. Copy `lynxmega65-V1.0.cfg` and
`states.sav` of this release to `/lynx` too: the first keeps your settings,
the second your savestates.

## Features

* Cartridges from the SD card: `.lnx` (with header) and `.lyx` (raw) up to
  512 KB, BS93 homebrew (`.o`); <kbd>Space</kbd> on the Cartridge line ejects
* Four savestate slots: <kbd>F9</kbd> saves, <kbd>F11</kbd> selects the next
  slot, <kbd>F13</kbd> loads; kept in `/lynx/states.sav` on the SD card (the
  drive LED is yellow while a save is written; do not switch off then); each
  slot remembers its game
* HDMI: the Lynx picture as large as it fits the screen (**HDMI: Zoom-in**,
  7 times at 720p), seven display modes (720p 50/60 Hz, 576p, 480p, 600p),
  eight HDMI filters, DVI (no sound)
* VGA 640 x 480 (at the frame rate of the HDMI mode), retro 15 kHz modes
* Orientation (Horz, Vert, Vert180), Double size, Flickerblend (2 or 3
  frames), Buffer video, Sync core to 60 Hz (in the 60 Hz HDMI modes the
  59.90 Hz of most games runs at exactly 60 Hz, smooth), FPS overlay
* Fast forward on <kbd>Tab</kbd> (hold or tap) at 400%, 133%, 160% or 200%,
  with or without sound; CPU/GPU turbo; Pause when menu open
* Volume (100% to 0% in 5% steps), Stereo Mix (Full, Wide, Narrow, Mono),
  Audio improvements
* Keyboard: cursor keys = D-pad, <kbd>X</kbd> = A, <kbd>Z</kbd> = B,
  <kbd>1</kbd> / <kbd>2</kbd> = Option 1 / 2, <kbd>Return</kbd> = Pause; the
  key of each Lynx button can be changed in the **Keys** menu (Default keys)
* Joysticks in both ports: 1-button sticks and 2-, 3- and 5-button sticks in
  the C64 or the Amiga convention (the stick type per port in the **Sticks**
  menu), each stick button mapped to a Lynx button (Default sticks), and a
  stick test screen. Tested with a plain stick, the OpenC64MegaDrivePadAdapter
  with a Sega 3-button pad, the HID2AMI with a Mayflash F500 and the USB4AMI
  with an 8BitDo controller
* Settings saved in `/lynx/lynxmega65-V1.0.cfg`; both SD card slots

## Known limits

* R3 / R3A: not tested on real hardware
* BS93 homebrew (`.o`): tested in simulation only
* The retro 15 kHz VGA modes: not tested with this core; in the 50 Hz HDMI
  modes VGA runs at 50 Hz
* Not supported: rewind, cheats, the ComLynx cable, the EEPROM of some
  homebrew cartridges
* Games whose frame rate is not close to the HDMI rate (75 Hz games, 50 Hz
  games in the 60 Hz modes, 60 Hz games in the 50 Hz modes) drop or repeat a
  frame now and then

## Files

`Lynx-MEGA65-V1.0.zip` holds the folder `Lynx-MEGA65-V1.0` with:

* `Lynx-MEGA65-V1.0-R6.cor` and `Lynx-MEGA65-V1.0-R3.cor`: install the one of
  your board into a core slot (hold <kbd>No Scroll</kbd> during boot to reach
  the core menu); `R3` is for R3 and R3A
* `Lynx-MEGA65-V1.0-R6.bit` and `Lynx-MEGA65-V1.0-R3.bit`: for JTAG
  (developers)
* `lynxmega65-V1.0.cfg`: the settings file, copy it to `/lynx` on the SD card
* `states.sav`: the empty savestates file (four empty slots), copy it to
  `/lynx`
* `VERSIONS.md` and a short `README.md`

The boot ROM of the Lynx is not included: copy your own `lynxboot.img`
(512 bytes, MD5 `FCD403DB69F54290B51035D82F835E7B`) to `/lynx`. The whole manual is the
[README](https://github.com/piso77/Lynx-MEGA65#readme) of the repository.
