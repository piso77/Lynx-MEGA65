# Lynx for MEGA65 V1.0: drafts for publishing (for Paolo)

The release-candidate test of `NOTES.md` ("Hardware test list for the release candidate")
passed on 2026-12-16, and step 1 below is done: the release is dated and packaged again.
Steps 2-6 are for Paolo to read, change and run himself. Nothing was pushed, tagged, uploaded
or posted.

The release: `~/builds/lynx/main-0dc73501/release/Lynx-MEGA65-V1.0/` and
`~/builds/lynx/main-0dc73501/release/Lynx-MEGA65-V1.0.zip` on nasone (`~/builds` is not in the
mirror: copy the ZIP to the desktop with `scp` when needed).

## 1. The date of the release

**Done on 2026-12-16** (`2add315`; `NOTES.md`, "The dated release"). `VERSIONS.md` says
"Version 1.0 - 16 Dec 2026", in the style of C16-MEGA65. The release is packaged again with it:
the same `.bit`, `.cor`, settings, states and README files, a new `VERSIONS.md` and a new ZIP
(4,556,476 bytes, SHA-256 `9faa4a266fd2741b1ce98328213027185c87b4c00f4a4c43c35b4600f0091f1d`).
`release_test.py` passes with the dated file.

If the release goes out on another day, date it again on nasone and package again (put the day
in place of `17 Dec 2026`):

```
cd ~/mega65_stuff/Lynx-MEGA65 && sed -i '3s/^Version 1.0 - .*$/Version 1.0 - 17 Dec 2026/' VERSIONS.md && git commit -s -m "VERSIONS.md: the date of V1.0" VERSIONS.md
cp ~/mega65_stuff/Lynx-MEGA65/VERSIONS.md ~/builds/lynx/main-0dc73501/VERSIONS.md && cd ~/builds/lynx/main-0dc73501 && ./make_release.py V1.0 release --force
```

make_release.py warns that the bitstreams were not built today and that the release folder is
written over: both expected. `CORE/release_hooks.py` checks the file list of the new ZIP.

## 2. GitHub: the repository, the tag, the release

The repository name `piso77/Lynx-MEGA65` is assumed in `AUTHORS` and `doc/release-README.md`
(change both if the name differs). The submodules point to the upstream repositories
(`MiSTer-devel/AtariLynx_MiSTer` at `3708e45`, on its `main`; `sy2002/QNICE-FPGA` at `5ccb507`,
on its `dev-V1.61`), so `git clone --recursive` works for everyone.

On the desktop (after `./cores mirror`, so that the repository there has the commits) or on
nasone, with `gh` logged in:

```
cd ~/mega65_stuff/Lynx-MEGA65 && git status --short && git log --oneline -3
gh repo create piso77/Lynx-MEGA65 --public --description "Atari Lynx for MEGA65: a port of the MiSTer Atari Lynx core (AtariLynx_MiSTer by Robert Peip) on MiSTer2MEGA65"
git remote add origin git@github.com:piso77/Lynx-MEGA65.git && git push -u origin main
git tag v1.0 && git push origin v1.0
scp 'nasone:builds/lynx/main-0dc73501/release/Lynx-MEGA65-V1.0.zip' /tmp/ && gh release create v1.0 /tmp/Lynx-MEGA65-V1.0.zip --repo piso77/Lynx-MEGA65 --title "Atari Lynx for MEGA65 V1.0" --notes-file CORE/p5/github-release.md
```

(`v1.0` is a lightweight tag, as `v1.0` and `v2.0` of C16-MEGA65. `git tag` without a
commit tags `HEAD`: the notes commit after the dated `VERSIONS.md` of `2add315`; the
bitstreams are from `92b6a32` (`0dc7350` before the history rewrite of 2026-12-15, see
`doc/history-rewrite.md`), and the commits after it change no file of the bitstream, only
`CORE/p5`, `VERSIONS.md`, `doc/history-rewrite.md` and a test
(`release_test.py`). On nasone the `scp` is not needed: use the path in `~/builds`.)
The release body is in `CORE/p5/github-release.md` (section 3 below, as a file for
`--notes-file`).

## 3. GitHub release body

See `github-release.md` next to this file (the text of `VERSIONS.md`, with the files of the
ZIP and the first steps).

## 4. MEGA65 Filehost (files.mega65.org, "My File Uploads")

- **Title:** Atari Lynx for MEGA65
- **Type:** Alternate Core
- **Version:** V1.0
- **File:** `Lynx-MEGA65-V1.0.zip`
- **Description:**

```
Play Atari Lynx games on your MEGA65: a port of the Atari Lynx core of the MiSTer project
(AtariLynx_MiSTer by Robert Peip and contributors) on the MiSTer2MEGA65 framework.

Version 1.0, the first release. For the MEGA65 board revisions R6 (tested on real hardware)
and R3/R3A (built and checked for timing, NOT tested on real hardware: R3 owners, please
report how it works). No builds for R4 and R5.

* Cartridges from the SD card: .lnx and .lyx up to 512 KB, BS93 homebrew (.o)
* Four savestate slots on the SD card: F9 save, F11 next slot, F13 load
* HDMI: the Lynx picture as large as it fits the screen (7x at 720p), eight HDMI filters;
  VGA 640x480; upright orientations for the games played on the side
* Fast forward (Tab), CPU/GPU turbo, Flickerblend, volume and stereo mix
* Keyboard and joysticks in both ports, also 2-, 3- and 5-button sticks through adapters
  (C64 or Amiga convention), with a stick test screen

You need the boot ROM of the Lynx (lynxboot.img, 512 bytes, MD5
FCD403DB69F54290B51035D82F835E7B): it is not included. Install the .cor of your board into a
core slot, then copy lynxmega65-V1.0.cfg, states.sav and your lynxboot.img to /lynx on the SD
card. The README.md in the ZIP has the details; the full manual:
https://github.com/piso77/Lynx-MEGA65
```

- Screenshots: two or three photos of the screen (California Games at 720p, Klax upright, the
  menu or the stick test screen) and a link to the manual.

## 5. Discord announcement (MEGA65 Discord, #announcements-only, with a photo)

```
Atari Lynx for MEGA65 V1.0 is out!

A port of the MiSTer Atari Lynx core (AtariLynx_MiSTer by Robert Peip) to the MEGA65:
cartridges from the SD card, four savestates (F9/F11/F13), a 7x picture on HDMI at 720p,
upright modes for the vertical games, fast forward, and joysticks with 2, 3 or 5 buttons
through adapters, with a stick test screen.

For R6 boards (tested) and R3/R3A (built, but untested: R3 owners, please let me know how it
works). You need your own Lynx boot ROM (lynxboot.img).

Download: <Filehost link>
Manual and source: https://github.com/piso77/Lynx-MEGA65
```

## 6. Other places (optional, from the release guide)

- the list of alternative cores (sy2002.github.io/m65cores: contact its maintainer);
- the MEGA65 board of Forum64, r/mega65.
