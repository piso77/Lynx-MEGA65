Atari Lynx for MEGA65 - Version 1.0
===================================

Play Atari Lynx games on your MEGA65. This core is a port of the Atari Lynx
core of the MiSTer project (AtariLynx_MiSTer by Robert Peip and contributors)
on the MiSTer2MEGA65 framework, by Paolo Pisati.

The full manual: https://github.com/piso77/Lynx-MEGA65

Boards
------

* `Lynx-MEGA65-V1.0-R6.cor`: MEGA65 board revision R6. Tested on real
  hardware.
* `Lynx-MEGA65-V1.0-R3.cor`: board revisions R3 and R3A. Built and checked for
  timing, but **not tested on real hardware**: if you own an R3 or R3A, please
  report how the core works.

There are no builds for R4 and R5. The `.bit` files start the core once
through JTAG, for developers.

Installation
------------

1. Install the `.cor` file of your board into a core slot using the MEGA65's
   core installer (hold <kbd>No Scroll</kbd> during boot to reach the core
   menu).
2. Create the folder `/lynx` on your SD card and copy into it:
   * `lynxmega65-V1.0.cfg` of this ZIP: the core saves your settings in it
     (without it the core does not save your settings);
   * `states.sav` of this ZIP (512 KB, four empty slots): the core keeps your
     savestates in it (without it they are lost when you switch off);
   * **the boot ROM of the Lynx, which you must supply yourself**: the file
     `lynxboot.img`, 512 bytes, MD5 `FCD403DB69F54290B51035D82F835E7B`. It is
     not included. Without it the core shows a message at the start, and only
     BS93 homebrew (`.o`) runs;
   * your cartridges: `.lnx` and `.lyx` files (up to 512 KB) and BS93
     homebrew (`.o`), also in sub-folders.
3. Start the core from the core menu. Press <kbd>Help</kbd> for the menu:
   **Cartridge** loads a game.

Keys
----

| MEGA65 | Lynx |
|--------|------|
| Cursor keys | D-pad |
| <kbd>X</kbd> / <kbd>Z</kbd> | A / B |
| <kbd>1</kbd> / <kbd>2</kbd> | Option 1 / Option 2 |
| <kbd>Return</kbd> | Pause |
| <kbd>Tab</kbd> | Fast forward (hold, or tap to switch on and off) |
| <kbd>F9</kbd> / <kbd>F11</kbd> / <kbd>F13</kbd> | Savestate: save / next slot / load |
| <kbd>Help</kbd> | On-screen menu |

The keys can be changed in the menu (**Keys**). Joysticks work in both ports:
1-button sticks, and 2-, 3- and 5-button sticks or adapters in the C64 or the
Amiga convention: choose the type of each port in **Sticks**, where **Test the
sticks** shows what the core sees.

After a savestate is saved the drive LED is yellow until it is written to the
SD card: do not switch off the MEGA65 then.

See `VERSIONS.md` for the features and known limits of this version.

License
-------

GNU GPL v3; the Atari Lynx core of the MiSTer project is GNU GPL v2. This ZIP
contains no copyrighted ROM and no game.
