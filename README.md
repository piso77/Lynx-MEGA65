Atari Lynx for MEGA65
=====================

Play [Atari Lynx](https://en.wikipedia.org/wiki/Atari_Lynx) games on your
[MEGA65](https://mega65.org/)!

This core turns the MEGA65 into an Atari Lynx, the handheld console of 1989. It
is a port of the [Atari Lynx core of the MiSTer project](https://github.com/MiSTer-devel/AtariLynx_MiSTer)
by Robert Peip and contributors, on the
[MiSTer2MEGA65](https://github.com/sy2002/MiSTer2MEGA65) framework. It runs
Lynx cartridges from `.lnx` and `.lyx` files and BS93 homebrew (`.o`) from the
SD card, keeps four savestates on the SD card, and shows the Lynx picture on
HDMI and VGA, scaled to the screen and turned upright for the games that are
played with the Lynx on its side. The MEGA65 keyboard and up to two joysticks
(also 2-, 3- and 5-button sticks through adapters) are the Lynx controls, and
everything is set up in an on-screen menu.

**Version 1.0** is the first release. It runs on the MEGA65 board revisions
**R6** and **R3** (R3A included):

* **R6**: tested on real hardware.
* **R3**: built and checked for timing, but **not tested on real hardware**,
  because we have no R3 board. If you own an R3 or R3A MEGA65, please try the
  core and report what works and what does not (see [Feedback](#feedback)).

There are no builds for the R4 and R5 boards.

Credits
-------

* The Atari Lynx core of the MiSTer project is by
  [Robert Peip](https://github.com/RobertPeip), with contributions by
  birdybro, MikeS11, Keith Conger, misteraddons, Terry Janas and Brendan
  Saricks.
* Paolo Pisati ported the core to the MEGA65 in 2026, on the MiSTer2MEGA65
  framework by sy2002 and MJoergen. The Shell (the on-screen menu, the file
  browser, the settings) is based on the one of C16-MEGA65 V2.1.
* The core uses [QNICE-FPGA](https://github.com/sy2002/QNICE-FPGA) for the
  on-screen menu and for reading and writing the SD card.

See [AUTHORS](AUTHORS) for the full list of credits and [VERSIONS.md](VERSIONS.md)
for the changelog.

Features
--------

* The Atari Lynx of the MiSTer core: CPU, Mikey (timers, sound, display) and
  Suzy (sprites, maths), stereo sound
* Cartridges from the SD card: `.lnx` (with header), `.lyx` (raw image) up to
  512 KB, and BS93 homebrew (`.o`)
* Four savestate slots, kept in the file `/lynx/states.sav` on the SD card:
  <kbd>F9</kbd> saves, <kbd>F13</kbd> loads, <kbd>F11</kbd> selects the slot
* HDMI: the Lynx picture as large as the screen allows (7 times its size at
  720p, with **HDMI: Zoom-in**), seven display modes, eight HDMI filters,
  DVI mode
* VGA: 640 x 480, plus the retro 15 kHz modes (HS/VS and CSYNC) of the
  framework for analog CRT displays
* Orientation (horizontal, and the two upright ways for games played with the
  Lynx on its side), Flickerblend, Buffer video, Sync core to 60 Hz, FPS
  overlay
* Fast forward on <kbd>Tab</kbd> (hold it, or tap it), at 400%, 133%, 160% or
  200%, with or without sound; CPU/GPU turbo
* Volume (100% to 0% in 5% steps), Stereo Mix, Audio improvements
* Keys for each Lynx button, chosen in the menu
* Joysticks in both ports: 1-button sticks and 2-, 3- and 5-button sticks in
  the C64 or Amiga convention, each button mapped to a Lynx button in the
  menu; a stick test screen
* All settings are kept in a settings file on the SD card
* Both MEGA65 SD card slots are supported

Not supported: rewind, cheats, the ComLynx cable (multiplayer), and the
EEPROM that some homebrew cartridges save to (see
[Known limits](#known-limits)).

Installation
------------

1. Download the ZIP file of the release and unpack it. It holds a `.cor` and a
   `.bit` file for each board (`Lynx-MEGA65-V1.0-R6.cor`,
   `Lynx-MEGA65-V1.0-R3.cor`, ...), the settings file
   `lynxmega65-V1.0.cfg`, an empty savestates file `states.sav`, this
   version's `VERSIONS.md` and a short `README.md`.
2. Choose the `.cor` file of your board: **R6** for a MEGA65 of board revision
   R6, **R3** for R3 and R3A. A `.cor` file only works on the board it was
   built for.
3. Copy the `.cor` file onto your SD card and install it into a core slot
   using the MEGA65's core installer (hold <kbd>No Scroll</kbd> during boot
   to reach the core menu).
4. Prepare the SD card (next section), then start the core from the core
   menu.

The `.bit` file is for developers: it starts the core once, without
installing it, through a JTAG connection (for example with `m65 -q` of the
[mega65-tools](https://github.com/MEGA65/mega65-tools)).

The SD card
-----------

Create a folder `/lynx` on the SD card. The core reads and writes these files
there:

| File | What it is | Without it |
|------|------------|------------|
| `/lynx/lynxboot.img` | The boot ROM of the Lynx, 512 bytes. **Not included**: supply your own dump (see [The boot ROM](#the-boot-rom)) | The core shows a message at the start. Cartridges need the boot ROM; BS93 homebrew runs without it |
| `/lynx/lynxmega65-V1.0.cfg` | The settings file of this version (333 bytes, from the release) | The core starts with the default settings every time and does not save your settings |
| `/lynx/states.sav` | The savestates file (512 KB, the empty one from the release) | Savestates work, but they are kept in memory only and lost when you switch off the MEGA65 |
| `/lynx/*.lnx`, `*.lyx`, `*.o` | Your cartridges and homebrew, in `/lynx` or in any sub-folder | - |

The file browser of the core starts in `/lynx`. Long file names and
arbitrary sub-folders are supported. Both SD card slots work: the card in
the **back** of the MEGA65 takes precedence over the card at the
**bottom**.

While the core runs, press <kbd>Help</kbd> to open the on-screen menu.

The boot ROM
------------

Cartridges need the boot ROM of the Lynx: it decrypts the start of every
cartridge and runs it. The boot ROM is copyrighted by Atari, so the core does
not include it, and the release does not contain it. Copy your own dump to
`/lynx/lynxboot.img`. The file is often called `lynxboot.img` (the MiSTer core
calls it `boot.rom`); a good dump has 512 bytes and these checksums (the ones
that the MiSTer core lists):

    MD5:   FCD403DB69F54290B51035D82F835E7B
    SHA-1: E4ED47FAE31693E016B081C6BDA48DA5B70D7CCB

The core loads the file each time it starts. It does not check the contents,
so use a good dump.

Without the boot ROM the core shows this message once at the start (press
<kbd>Return</kbd> to continue):

    No boot ROM: /lynx/lynxboot.img
    is not on the SD card.

    Cartridges (*.lnx, *.lyx) need
    the boot ROM of the Lynx (512
    bytes, not included). BS93
    homebrew (*.o) runs without it.

BS93 homebrew does not need the boot ROM: the core copies the program to its
load address and starts it there.

Cartridges
----------

**Cartridge** in the menu opens the file browser, which shows only `.lnx`,
`.lyx` and `.o` files (and folders):

* `.lnx`: a cartridge image with a 64-byte header (it starts with `LYNX`),
  up to 512 KB plus the header (524,352 bytes). The header tells the core the
  bank size of the cartridge.
* `.lyx`: a raw cartridge image without header, up to 512 KB (524,288 bytes).
* `.o`: BS93 homebrew (a program for the RAM of the Lynx), up to 512 KB.

Loading a file restarts the Lynx with it. A file that is empty or too big is
rejected with an error message.

<kbd>Space</kbd> on the **Cartridge** line ejects the cartridge: the Lynx
restarts without it.

In the file browser:

* <kbd>Cursor up</kbd> / <kbd>Cursor down</kbd> - move the file selection;
  at the end of the list it wraps around to the other end
* <kbd>Cursor left</kbd> / <kbd>Cursor right</kbd> - page up / down
* All cursor keys repeat while you hold them down
* <kbd>Return</kbd> - load the file, or open the folder
* <kbd>F1</kbd> - switch to the bottom SD card
* <kbd>F3</kbd> - switch to the back SD card
* <kbd>Run/Stop</kbd> - cancel browsing

The settings file
-----------------

The core keeps the settings of the on-screen menu in `/lynx/lynxmega65-V1.0.cfg`
and saves them when you close the menu. It only saves into a file that already
exists and has exactly the size of its menu (333 bytes), so copy the file of
the release to `/lynx`: it is "empty" (all bytes `FF`), and the core fills it
with your settings. If the file is missing, the core starts with the defaults
every time and saves nothing.

The name of the file carries the version, so every version of the core has
its own settings file: **when you update the core, copy the file of the new
release**.

Savestates
----------

The core has four savestate slots. A state holds the whole Lynx (CPU, Mikey,
Suzy, the 64 KB of RAM): saving takes about 2 ms, loading about 5 ms, and the
game goes on at once.

| Key | What it does |
|-----|--------------|
| <kbd>F9</kbd> | Save the state into the selected slot: "Saved to slot 1 (2.0 ms)" |
| <kbd>F11</kbd> | Select the next slot (1, 2, 3, 4, 1, ...): "Savestate slot 2" |
| <kbd>F13</kbd> | Load the state of the selected slot: "Loaded slot 1 (5.7 ms)" |

Each key shows its message for one second. <kbd>F9</kbd>, <kbd>F11</kbd> and
<kbd>F13</kbd> sit next to each other: the slot key is between save and load,
so a slip while loading only changes the slot and never overwrites a state.
The keys do nothing while the menu is open. The **Savestates** submenu has the
same actions: the slots **Slot 1** to **Slot 4**, **Save state (F9)** and
**Load state (F13)**. The selected slot is kept in the settings file.

**The states file.** The four slots are kept in `/lynx/states.sav` (exactly
512 KB, 524,288 bytes; the release has an empty one). The core opens it at the
start and reads the slots from it. After a save it writes the slot back to the
SD card in the background: the drive LED is **yellow** until the slot is on the
card, a few seconds. **Do not switch off the MEGA65, and do not hold the
reset button, while the drive LED is yellow.** If a save is cut short that
way, only that slot is lost (it is empty at the next start); the other slots
are kept.

* Each slot remembers its game. <kbd>F13</kbd> on a slot that was saved with
  another cartridge does nothing and says "Slot 1 is from another game"; an
  empty slot says "Slot 1 is empty". Loading a cartridge does not empty the
  slots.
* The line **States file:** of the Savestates submenu shows the file in use.
  <kbd>Return</kbd> there opens the file browser to use another `.sav` file of
  512 KB (for example a second set of slots); <kbd>Space</kbd> stops using the
  file. While the drive LED is yellow the line ignores both keys.
* Without a states file (or with a file of another size) the line shows `<Not
  saved>` and the savestates are kept in memory only: they are lost when you
  switch off the MEGA65.
* To make an empty states file yourself: on Linux or macOS
  `dd if=/dev/zero of=states.sav bs=1024 count=512`, on Windows
  `fsutil file createnew states.sav 524288`.

Keys
----

The keys follow the rule of the MEGA65 console cores: the cursor keys are the
D-pad, <kbd>Z</kbd> <kbd>X</kbd> are the two face buttons from left to right as
on the Lynx, <kbd>Return</kbd> is the start button (on the Lynx: Pause).

| MEGA65 | Lynx | Can be changed |
|--------|------|----------------|
| Cursor keys | D-pad | no |
| <kbd>X</kbd> | A (the right button) | yes, menu **Keys** |
| <kbd>Z</kbd> | B (the left button) | yes |
| <kbd>1</kbd> | Option 1 | yes |
| <kbd>2</kbd> | Option 2 | yes |
| <kbd>Return</kbd> | Pause | yes |
| <kbd>Tab</kbd> | Fast forward: hold it, or tap it quickly to switch it on and tap again to switch it off | no |
| <kbd>F9</kbd> <kbd>F11</kbd> <kbd>F13</kbd> | Savestates: save, next slot, load | no |
| <kbd>Help</kbd> | Open and close the on-screen menu | no |

In the **Keys** submenu each of the five buttons A, B, Option 1, Option 2 and
Pause gets one of the keys <kbd>Z</kbd> <kbd>X</kbd> <kbd>C</kbd> <kbd>V</kbd>
<kbd>A</kbd> <kbd>S</kbd> <kbd>D</kbd> <kbd>Q</kbd> <kbd>W</kbd> <kbd>1</kbd>
<kbd>2</kbd> <kbd>Space</kbd> <kbd>Return</kbd>. **Default keys** sets all five
back to the table above.

Most games have the built-in rotation of the Lynx on Option 2 + Pause.

In the menu: <kbd>Help</kbd> opens and closes it, the cursor keys move,
<kbd>Return</kbd> selects, <kbd>Run/Stop</kbd> leaves a submenu.

Press the **reset button** briefly to reset just the Lynx (the cartridge stays
loaded, the game starts again); hold it for longer than 1.5 s to reset the
whole MEGA65.

Joysticks
---------

Joysticks work in both ports at the same time: both drive the one Lynx, with
the same button mapping. The D-pad of a stick is the D-pad of the Lynx; its
buttons are mapped in the **Sticks** submenu (under **Controls** in the
menu).

### Stick types

A MEGA65 joystick port has the four directions and Fire on their own pins;
a second and a third button come on pin 9 and pin 5 (the paddle pins). Sticks
and adapters use one of two conventions for them, so choose the type for
each port in the lines **Port 1** and **Port 2**:

| Type | Buttons | Pin 9 / pin 5 |
|------|---------|---------------|
| **1 button** | Fire | not read |
| **2 btn C64** (default) | Fire, B2 (pin 9) | C64 convention: a pressed button pulls its pin up, at rest the pin is open |
| **3 btn C64** | Fire, B2 (pin 9), B3 (pin 5) | C64 convention |
| **5 btn C64** | Fire, B2, B3, and Select = up + down, Start = left + right (the D-pad then reports neither direction) | C64 convention |
| **2 btn Amiga** | Fire, B2 (pin 9) | Amiga convention: a pressed button leaves its pin open, at rest the pin is pulled up |
| **3 btn Amiga** | Fire, B2 (pin 9), B3 (pin 5) | Amiga convention |

A plain 1-button stick works with every type. A button on pin 9 or pin 5
counts only once its pin has been seen at rest since the type was last set;
until then the stick test screen shows it as "ignored". So a device that
holds a pin pulled up all the time (in C64 convention) never presses that
button. With the wrong convention a button works inverted after its first
press: the test screen shows it.

In the Amiga convention an unplugged device reads as pressed buttons: if you
unplug an adapter from a port set to an Amiga type, the Lynx sees B2 (and B3)
held until you plug it in again or set the port to another type.

### Buttons

The lines **Fire**, **B2**, **B3**, **Select** and **Start** of the Sticks
submenu give each stick button a Lynx button (A, B, Option 1, Option 2, Pause
or Nothing), the same for both ports:

| Stick | Lynx (default) |
|-------|----------------|
| Fire | A |
| B2 | B |
| B3 | Option 1 |
| Select | Option 2 |
| Start | Pause |

**Default sticks** sets both port types back to "2 btn C64" and the five
buttons back to this table; the menu stays open.

### Tested devices

Tested on the R6 with the default settings ("2 btn C64"), in both ports:

* **A plain 1-button stick**: the directions and Fire (A).
* **OpenC64MegaDrivePadAdapter** with a Sega Mega Drive 3-button pad (the
  adapter's jumper J4 on C64): the pad's B = Fire (A), C = B2 (B). The pad's A
  and Start do not reach the MEGA65 through this adapter.
* **HID2AMI** with a Mayflash F500 stick (HID2AMI in C64 mode: DIP switch SW1
  off, SW2 on): T1, T4, B3 and B4 = Fire (A); T3 and B1 = B2 (B). In C64 mode
  the HID2AMI holds pin 5 pulled up all the time, so with "3 btn C64" the
  test screen shows B3 as "ignored". In Amiga mode (SW1 off, SW2 off) it works
  with "2 btn Amiga": T3 and B1 = B2.
* **USB4AMI** with an 8BitDo controller (USB4AMI in C64 mode, blue LED): the
  directions and the first button of the bottom row = Fire (A); no other
  button. It also holds pin 5 pulled up.
* Two devices at once, one in each port: both drive the Lynx.

### The stick test screen

**Test the sticks** in the Sticks submenu shows both ports, one under the
other: the type of each port, its D-pad and only the buttons of its type,
each with the Lynx button it is mapped to, and for pin 9 and pin 5 the count
(255 = open) and the state ("open", "pulled up"). A pressed direction or
button is shown in reverse. Below the ports, the **KEYS** block shows the
keyboard: the cursor keys as a D-pad and a box for each Lynx button with its
key, for example `[X     ] A`; a pressed key turns its box reverse.

While the test screen is open nothing reaches the game, neither the sticks
nor the keys. Only <kbd>Run/Stop</kbd> and <kbd>Help</kbd> close it (back to
the menu); the other keys can be tried on the screen.

The menu
--------

Press <kbd>Help</kbd> to open the menu. The defaults are in brackets.

* **Cartridge**: load a cartridge (see [Cartridges](#cartridges)).
* **Savestates** (Slot 1): the slots, Save state, Load state and the states
  file (see [Savestates](#savestates)).
* **Orientation** (Horz): **Horz** for the games that are played with the
  Lynx held normally; **Vert** and **Vert180** turn the picture upright (the
  two directions) for the games that are played with the Lynx on its side.
* **Double size** (on): the picture of the Horz orientation at double size
  (320 x 204 instead of 160 x 102) in the 320 x 240 picture of the core. With
  **HDMI: Zoom-in** on it changes nothing on HDMI; it matters on VGA and on
  HDMI with Zoom-in off.
* **Flickerblend** (Off): blends the last **2 frames** or **3 frames**, like
  the screen of the real Lynx.
* **Buffer video** (on): triple buffering: the picture shows complete Lynx
  frames only, so it does not tear, at the cost of a little more lag (about
  half a frame). Keep it on for Vert and Vert180: without it the upright
  picture tears.
* **Sync core to 60 Hz** (on): Lynx games set their own frame rate. When it
  is close to the rate of the HDMI mode, the core runs the game at exactly
  the HDMI rate, so it scrolls smoothly: the 59.90 Hz of most games in the
  60 Hz HDMI modes, and the 50.13 Hz of some games in the 50 Hz modes. Other
  rates run free and drop or repeat a frame now and then (for example a
  59.90 Hz game in the 50 Hz modes, or a game at the 75 Hz that the boot ROM
  sets).
* **FPS overlay** (off): shows the frame rate of the Lynx.
* **Fast forward** (400%): the speed of fast forward (<kbd>Tab</kbd>): 400%,
  133%, 160% or 200%. In the same submenu: **Fast forward sound** (on; off
  makes fast forward silent) and **CPU/GPU turbo** (off): the CPU and the
  graphics chip (Suzy) run faster while the timers and the sound keep their
  speed, which gives games more computing power.
* **Pause when menu open** (on): the Lynx pauses while the menu is open.
* **Volume** (100%): 100% down to 0% in 5% steps. In the same submenu:
  **Stereo** (Full Stereo): **Wide Stereo** (each side gets 1/8 of the
  other), **Narrow Stereo** (1/4) or **Mono**; **Audio improvements** (on):
  the audio filter of the MiSTer framework (an IIR filter and a DC blocker).
* **Controls**:
  * **Sticks**: the type of **Port 1** and **Port 2** (2 btn C64), the Lynx
    button of **Fire**, **B2**, **B3**, **Select** and **Start**, **Test the
    sticks** and **Default sticks** (see [Joysticks](#joysticks)).
  * **Keys**: the key of **A**, **B**, **Option 1**, **Option 2** and
    **Pause**, and **Default keys** (see [Keys](#keys)).
* **Display Settings**:
  * **HDMI** (16:9 720p 60 Hz): 16:9 720p 50 Hz, 16:9 720p 60 Hz, 4:3 576p
    50 Hz, 5:4 576p 50 Hz, 4:3 480p 60 Hz, 3:2 480p 59.94 Hz, 4:3 600p
    60 Hz. In the same submenu: **HDMI: DVI (no sound)** (off); **HDMI:
    Zoom-in** (on): the Lynx picture as large as its shape fits the screen,
    centred (at 720p: 1120 x 714, 7 times the Lynx picture; upright 459 x
    720); off shows the whole 4:3 picture of the core, with the Lynx picture
    in it; **Filter** (Scanlines): No Filter, Sharp Bilinear, Bicubic,
    Smooth, Lanczos, Scanlines, CRT (S-Video), CRT (Composite).
  * **VGA** (Standard): 640 x 480 at the frame rate of the HDMI mode (60 Hz
    in the 60 Hz HDMI modes, 50 Hz in the 50 Hz ones); **15 kHz with HS/VS**
    and **15 kHz with CSYNC** for analog CRT displays.
  * **OSM** (100%): the size of the on-screen menu, 100% down to 50%.
* **About & Help**: three pages: the keys and the boot ROM, the menu and
  reset, the savestates.

Known limits
------------

* **R3 and R3A are not tested** on real hardware: please report how the core
  works on your board. There are no builds for R4 and R5.
* **BS93 homebrew (`.o`)** ran in simulation only, not yet on real hardware.
* **The retro 15 kHz VGA modes** were not tested with this core. VGA follows
  the frame rate of the HDMI mode: in the 50 Hz HDMI modes it runs at 50 Hz,
  which some VGA monitors do not take.
* Not supported: **rewind**, **cheats**, the **ComLynx** cable, and the
  **EEPROM** that some homebrew cartridges save to (the MiSTer core does not
  emulate it either; official games do not use it).
* Joysticks: the MEGA65 reads a second and third button on the paddle pins,
  so 2-, 3- and 5-button devices work only in the C64 or the Amiga
  convention (see [Stick types](#stick-types)).

Feedback
--------

Please report bugs, and how the core works on an R3 or R3A board, as an
issue on the GitHub page of this core, or in the MEGA65 Discord.

Building the core
-----------------

You need Vivado 2025.2 and the QNICE toolchain:

    git clone --recursive <this repository>
    cd Lynx-MEGA65/M2M/QNICE/tools && ./make-toolchain.sh   # once
    cd ../../../CORE && ./run_vivado_r6.sh                   # or ./run_vivado_r3.sh

The bitstream is `CORE/CORE-R6.runs/impl_1/mega65_r6.bit` (R3:
`CORE/CORE-R3.runs/impl_1/mega65_r3.bit`); the pre-synthesis hook of the
projects builds the Shell firmware (`CORE/m2m-rom/make_rom.sh`). You can also
open `CORE/CORE-R6.xpr` or `CORE/CORE-R3.xpr` in the Vivado GUI.
`./make_release.py V1.0 <folder>` packages both bitstreams as configured in
`CORE/release.toml` and `CORE/release_hooks.py`: the folder
`Lynx-MEGA65-V1.0` with the `.bit` and `.cor` files, the settings file, the
empty `states.sav`, `VERSIONS.md` and `doc/release-README.md` as `README.md`,
and the ZIP `Lynx-MEGA65-V1.0.zip` next to it (it needs `coretool` or
`bit2core` of the [mega65-tools](https://github.com/MEGA65/mega65-tools)).

The development notes of the port (design, tests, measurements, hardware test
lists) are in `CORE/p1` to `CORE/p5`.

License
-------

Lynx-MEGA65 is licensed under the GNU GPL v3, see [LICENSE](LICENSE). Parts of
the project are licensed under other free-software licenses, as described in
the source code and in [AUTHORS](AUTHORS): the Atari Lynx core of the MiSTer
project is licensed under the GNU GPL v2.

This repository contains no copyrighted ROMs and no games: the boot ROM and the
cartridges come from you.
