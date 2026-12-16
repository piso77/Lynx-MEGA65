# Lynx for MEGA65, P5: the release V1.0

P5 is the first public release, **V1.0**, prepared locally on nasone (2026-12-14). Nothing is
published: no push, no remote, no tag, no upload, no post. Paolo publishes later with the
commands and drafts of `publish.md` (next to this file).

**History rewrite (2026-12-15):** before the first publication the history was rewritten once
(Paolo's choice, the same for SMS-MEGA65): the development notes no longer name local folders and
sets of the test files. The development notes are published with the repository (Paolo,
2026-12-15). The hashes and build names in these notes are the old ones; `doc/history-rewrite.md`
maps them: the release builds `main-0dc73501` are of the commit now called `92b6a32a`. Nothing
that goes into a bitstream changed (every file but three notes files is byte for byte the same in
every commit).

Paolo's decisions (2026-12-14), not revisited here:

- the version is "V1.0";
- the boards are R6 and R3. R6 is tested by Paolo; R3 is built and timing-checked but cannot be
  tested on hardware: the documents say so and ask R3 owners to report;
- padkit stays exactly as it passed (padkit `8c6ef6b` in `CORE/vhdl/padkit` and
  `CORE/m2m-rom/stick_test*`), no newer padkit commit;
- no more savestate testing before the release.

The base: `main-38ad7161` (R6, commit `38ad716`, stage P4C) passed all 12 hardware tests on
2026-12-14 (`../p4/NOTES.md`, the end). The release changes the version, comments, documents,
the R3 project and the packaging; the design of the core is the one of P4C, except that the R3
top now has the wiring that P2 gave the R6 top only (see "R3").

## State (2026-12-14)

| Commit | What |
|---|---|
| `46735a5` | the version: `CORE_VERSION` "V1.0" (was "P4C"), so Help pages 1-3, `CORENAME` and the settings file `/lynx/lynxmega65-V1.0.cfg` (`CFG_FILE` as before; `OPTM_SIZE` stays 333, the menu of P4C). New `CORE/m2m-rom/tests/release_test.py` (in `run_shell_tests.sh`): one `CORE_VERSION` of the release grammar, `CFG_FILE` built from it, the version on the screens, no stage name ("P4C", "WIP", alpha, beta, debug) in anything a user sees |
| `74af222` | R3: `CORE/CORE-R3.xpr` (`CORE-R6.xpr` with the R3 top, `MEGA65-R3.xdc` and the two R3-only framework files `max10.vhdl` and `pcm_to_pdm.vhdl` in place of the R6 `audio.vhd`), `CORE/run_vivado_r3.sh`, `sim/elab_top.sh` with `BOARD=R3`; the 9 lines of P2's Lynx wiring in `M2M/vhdl/top_mega65-r3.vhd` |
| `14ecd6e` | hygiene: the file headers (`m2m-rom.asm` described P1; `CORE.xdc` had the wrong clock; three author lines), the `@todo` list (10 hits, all template text, none resolved by code) |
| `cc5b978` | the documents: `README.md` (the user manual), `AUTHORS`, `LICENSE` (GPL v3), `VERSIONS.md` ("Version 1.0 - TBD") |
| `0dc7350` | the packaging: `make_release.py` (C64MEGA65's, unmodified), `CORE/release.toml`, `CORE/release_hooks.py`, `doc/release-README.md`; `release_test.py` checks the documents and the packaging (30 of 30 mutants killed). **The release builds are of this commit: `main-0dc73501`** |
| (this commit) | these notes (the builds of `0dc7350` for R6 and R3, the tests, the release folder and ZIP, the hardware test list of the release candidate), `publish.md`, `github-release.md` |

## The version (`46735a5`)

`CORE_VERSION` is the single source of the version (comment in `config.vhd`): Help pages 1, 2
and 3 ("Atari Lynx for MEGA65 V1.0"), `CORENAME` (the Shell logs it on the serial line), the
settings file `lynxmega65-V1.0.cfg`, and make_release.py's check (`CORE/release.toml`). The
`.cor` header gets "Atari Lynx for MEGA65" and "V1.0" from make_release.py (`display_name` and
the version on its command line, which must equal `CORE_VERSION`).

**The core has no welcome screen**: `WELCOME_ACTIVE` is false since the first port commit
(`8308e1b`); `SCR_WELCOME` is in the string ROM (and shows the version) but is never shown.
The step "The welcome screen says 'Atari Lynx for MEGA65 P4B/P4C'" of the P4B and P4C test
lists can only have been read on Help page 1. The release candidate list below checks the Help
pages and the name and version in the core menu of the MEGA65 (from the `.cor` header).

`release_test.py` (`CORE/m2m-rom/tests`, also in `CORE/sim/run_shell_tests.sh`):

1. exactly one `CORE_VERSION`, `V<n>` or `V<n>.<m>` (make_release.py's major and minor);
2. `CFG_FILE` = `"/lynx/lynxmega65-" & CORE_VERSION & ".cfg"`; `SCR_WELCOME`, `HELP_1..3` and
   `CORENAME` contain `"Atari Lynx for MEGA65 " & CORE_VERSION`;
3. no stage name in `SCR_WELCOME`, `HELP_*`, `CORENAME`, `OPTM_ITEMS`, `OPTM_S_*` and the 55
   `.ASCII_W`/`.ASCII_P` strings of the core's Shell code;
4. (`0dc7350`) the documents: `VERSIONS.md` starts with the entry of `CORE_VERSION`;
   `README.md` and `doc/release-README.md` name the settings file and both `.cor` files of the
   version (and no other settings file), the boot ROM MD5 and "not tested on real hardware"
   (R3); no stage name in `VERSIONS.md` and the release README; `LICENSE` is the GPL v3;
   `AUTHORS` names the upstream core, Robert Peip, Paolo, both licenses, M2M and QNICE;
5. (`0dc7350`) the packaging: `make_release.py` has the SHA-256 of C64MEGA65's (develop,
   `dca3d7e3`); `release.toml` as below; the guards of `release_hooks.py` (loaded from its
   text, so the mutants can change it).

`--mutants`: 30 of 30 killed (11 for checks 1-3, 19 for 4-5: an old VERSIONS entry, the P4C
settings file in the README, a `.cor` of another version, an MD5 typo, R3 "tested", a stage in
the release README, a GPL v2 `LICENSE`, `AUTHORS` without the upstream author, an edited
`make_release.py`, one board only, a file association, no version check, a wrong settings
file name, `VERSIONS.md` optional, the hooks letting a boot ROM, a `.lnx` or any file through,
no `states.sav`, the `CFG_FILE` guard off).

## The documents (`cc5b978`)

`README.md` is the user manual, on the model of the C16-MEGA65 README (sections: credits,
features, installation, the SD card, the boot ROM, cartridges, the settings file, savestates,
keys, joysticks, the menu, known limits, feedback, building, license). Every statement was
checked against the code or these notes; where it comes from:

| Topic | Source |
|---|---|
| upstream, contributors | `CORE/AtariLynx_MiSTer`: README, `git log` (Robert Peip 23 commits, birdybro 9, MikeS11 3, Keith Conger 2, misteraddons, Terry Janas, Brendan Saricks 1 each), `AtariLynx.sv` header |
| boot ROM: name, MD5/SHA-1, not included | upstream README; `md5sum`/`sha1sum` of Paolo's dump; `lynxboot.vhd` is a zero-initialised RAM (no ROM in the sources); the message text from `m2m-rom.asm` (`LYNX_S_NO_BOOT`) |
| BS93 without boot ROM | `header.vhd` (the program to its load address), `cpu.vhd` (reset PC = the BS93 address); P1 notes ("untested" on hardware) |
| sizes, rejects | `m2m-rom.asm` `PREP_LOAD_IMAGE` (524,352 bytes), `lynx_loader.vhd` (`G_CART_BYTES` + header only with the `LYNX` header; "File too big", "File is empty") |
| file browser | `selectfile.asm` and `keyboard.asm` identical to C16-MEGA65 V2.1 (wrap-around, page keys, repeat, F1/F3), the C16 README wording |
| settings file | `config.vhd` (`CFG_FILE`, `OPTM_SIZE` 333), make_config.sh (FF), the framework rule (saved on menu close, only into an existing file of the right size) |
| savestates | `config.vhd` `HELP_3`, `shortcuts_lynx.asm` (keys, only while the menu is closed, one second), P3/P4 notes (2 ms / 5 ms on hardware, the write-back "a few seconds" (estimate 2.5 s), the cut write, the game check, loading a cartridge keeps the slots, Return/Space on "States file:" ignored while the LED is yellow, a long reset press during the write-back), `port-studies/CONSOLE-KEYS.md` |
| keys | `keyboard.vhd`, `config.vhd` (Keys lists), `lynx_core.sv` (Tab: hold, or a tap under 6,400,000 clocks toggles; not with the menu open), upstream README (Option 2 + Pause rotation), `HELP_2` (reset short / long > 1.5 s) |
| joysticks | padkit README of `8c6ef6b` (conventions, the rest guard, the 5-button combos, unplugging in Amiga style), `stick_test.asm` header (layout, reverse, KEYS, Run/Stop and Help), `config.vhd` (lists, Default sticks: both types and the five lists), P4C hardware list and results (the devices, DIP switches, pins) |
| menu | `config.vhd` `OPTM_ITEMS` (labels, nesting, defaults); P2 notes (the fit table, Double size only Horz and only without Zoom-in, VGA follows the HDMI rate, Buffer video needed upright, the refresh-rate table); `lynxTop.vhd` (turbo: CPU and Suzy at every clock, timers and sound keep their rate via `turbocnt`); `main.vhd` (Stereo Mix weights); `av_pipeline.vhd` (Audio improvements = the MiSTer `audio_out`: IIR filter and DC blocker); `vga_osm.vhd` (OSM scaling) |
| limits | P1/P2 notes (BS93 and 15 kHz untested), upstream README (EEPROM), `lynx_core.sv` (rewind, cheats, ComLynx tied off) |

What the README does not say, because it was not verified: anything about the cartridge after
a long reset press, the exact tap time of Tab, how a `.lyx` behaves on hardware (only the
reject case of P1 ran there), the behaviour of a cartridge without the boot ROM.

`AUTHORS`: in the style of C16-MEGA65's, with Paolo's credit line copied from it (the URL
`https://github.com/piso77/Lynx-MEGA65` assumed). The upstream contributors with what their
commits did; Sorgelig for the MiSTer framework part of `AtariLynx.sv` (`lynx_core.sv` is based
on it); the Shell (based on C16-MEGA65 V2.1, on the Shell of C64MEGA65 by sy2002 and MJoergen);
padkit `8c6ef6b`; the list of components of C16-MEGA65 without its C16-only entries (VIC20MEGA65,
the RTC GEOS driver); KiDra stays (the eight HDMI filters); the VGA timing generator of the
template is not in the Lynx build (no `vga_controller.vhd` in the project), so not listed.
Licenses as C16 states them, plus a paragraph: the Lynx core is GPL v2 (its `LICENSE` is the
GPL v2 text without an "or later" clause; `AtariLynx.sv` says "or later"; its `rtl/*.vhd` have
no header).

`VERSIONS.md`: "Version 1.0 - TBD", what you need, the features, the known limits.

## R3 (`74af222`)

- **Project.** `CORE-R3.xpr` is `CORE-R6.xpr` with: the R3 top `top_mega65-r3.vhd`
  (`mega65_r3`), `MEGA65-R3.xdc`, and the framework files the R3 top instantiates instead of
  the R6 audio path (`controllers/M65/max10.vhdl`, `controllers/M65/pcm_to_pdm.vhdl`; the R6
  `audio.vhd` dropped), as the R3 projects of the M2M template and of C16-MEGA65. Same part
  (`xc7a200tfbg484-2`), same Lynx sources. The first `elab_top.sh BOARD=R3` found the two
  missing files.
- **The HyperRAM placement fix of C16-MEGA65 `f52a26f`**: already in the Lynx's
  `M2M/MEGA65-R3.xdc` (`pblock_i_hyperram`, `SLICE_X0Y200:SLICE_X7Y224`) since the skeleton
  `64a4ef7`; the file equals C16's.
- **Found and fixed: the Lynx wiring of P2 was in the R6 top only.** `f879668` (P2) added
  `qnice_hdmi_orect` (the HDMI output rectangle of the fit), `video_iwin` (the input window)
  and `video_hdmi_vs` (the HDMI vsync for the genlocked canvas) to `top_mega65-r6.vhd`. In the
  R3 top the framework's inputs would have taken their defaults (zeros) and `mega65.vhd`'s
  `video_hdmi_vs_i` its default `'0'`: an R3 build would have had the canvas readout waiting
  for an HDMI vsync that never comes. The same 9 lines are now in `top_mega65-r3.vhd`, line for
  line as in the R6 top (checked with a diff of the changed lines). A framework file (M2M):
  see "Decisions to review".
- **The sticks on R3.** padkit's decoders need the pot counts of pin 9 and pin 5 of both ports.
  The R3 top wires `paddle_i` / `paddle_drain_o` into the same framework path as R6
  (`qnice_wrapper.vhd`: `mouse_input` of mega65-core, board-independent,
  `correct_and_flip_paddles`) and `main_pot1/2_x/y` to the core as R6; the FPGA pins are the
  same in the M2M R3 and R6 constraints (drain H22, CP0 H13, CP1 G15, CP2 J14, CP3 J22) and in
  mega65-core's `mega65r3.xdc`; mega65-core's `mega65r3.vhdl` and `mega65r6.vhdl` connect the
  paddles the same way. The R3 joystick outputs are not connected on the R3 board (the R3 top
  says so); the Lynx does not drive them. Not verifiable here: the analog side of the R3 board
  (pull-ups, the RC of the pots) against padkit's classes (pulled up < 128, open >= 192),
  measured on R6 only.
- No Lynx file depends on `G_BOARD`.
- **Checks:** `BOARD=R3 CORE/sim/elab_top.sh`: 134 files compiled (9 Verilog/SV, 125 VHDL),
  `xelab mega65_core` OK with 0 warnings, `xelab mega65_r3`: static elaboration OK with the one
  framework warning that the R6 top has too (`iir_filter.v` port width). A trial build of
  `14ecd6e` (`main-14ecd6e4`, R3 only) met timing at the first pass (WNS 0.282, WHS 0.052).

## Packaging (`0dc7350`)

- `make_release.py`: C64MEGA65's (origin/develop, last changed in `dca3d7e3`, 2026-07-14),
  unmodified, at the root as in C64MEGA65.
- `CORE/release.toml`: `file_base` "Lynx-MEGA65", `display_name` "Atari Lynx for MEGA65",
  `boards` R3 and R6; version check `core_version_constant` on `CORE_VERSION` of
  `CORE/vhdl/config.vhd`; `[cor]` empty (the core registers no MEGA65 file type: no
  `bit2core_tail`, no coretool flags or caps); `[shell_config]` `lynxmega65-{version}.cfg`;
  `VERSIONS.md` required; alpha `inofficial_md` "skip" (no `doc/inofficial.md`).
- `CORE/release_hooks.py`: `validate()` checks `CFG_FILE` against the toml's settings file name
  (as C64MEGA65's hook) and that `doc/release-README.md` exists. `after_package()` adds
  `README.md` (a copy of `doc/release-README.md`, the standalone README for Filehost users) and
  `states.sav` (524,288 zero bytes: four empty slots, generated, never copied from a test card),
  checks that the release folder holds exactly the release files (per board `.bit` and `.cor`,
  the settings file, `VERSIONS.md`, `README.md`, `states.sav`), with no file of a forbidden kind
  (`.img .rom .bin .lnx .lyx .o .zip .hex .png .jpg`: the boot ROM, cartridges, homebrew, ROM
  images, archives, pictures), then writes `<parent>/Lynx-MEGA65-V1.0.zip` (one folder
  `Lynx-MEGA65-V1.0/` inside), reads it back (CRC test) and checks its list the same way. A
  ZIP of an earlier run is deleted first, so a failed run leaves none.
- Smoke test before the builds (scratch copy, P4C's R6 bitstream, R6 only): the folder, the
  `.cor` header ("MEGA65BITSTREAM0", "Atari Lynx for MEGA65", "V1.0", mega65r6), 333 bytes of
  FF, `states.sav` of zeros, the ZIP with 6 files; a `lynxboot.img` dropped into the folder made
  the hook fail. The scratch copy was deleted.

## Hygiene (`14ecd6e`)

- Headers of the Lynx's own files (`CORE/vhdl`, `CORE/m2m-rom`, `CORE/rtl`, `CORE/xilinx`): no
  template placeholder. Fixed: `m2m-rom.asm` (its header still described P1: "no virtual
  drives"), `keyboard.vhd` (pointed to a file outside the repository; now README "Keys"),
  `CORE.xdc` (the comment said 960 MHz / 64.000 MHz; `clk.vhd` makes 962.5 MHz / 15 = 64.1667
  MHz), author lines in `shortcuts_lynx.asm`, `dpram_xil.vhd`, `clk.vhd`. Comments only.
  `config.vhd` and `globals.vhd` keep the framework header, as in C16-MEGA65;
  `make_rom.sh` and `synth_pre.tcl` are template files without a header.
- `git grep -i @todo` in the Lynx's own code (M2M/ and the submodule excluded): 10 hits, all
  text of the M2M template (each is in MyFirstM2M), none resolved by a code change:
  `m2m-rom.asm:1186` (".ORG 0xFEE0 ; automate calculation"), `config.vhd:255, 259, 263` (the
  anti-thrashing and iteration constants are one value for all virtual drives; the Lynx has
  one), `config.vhd:324` (a reminder in "DO NOT TOUCH"), `globals.vhd:130` (`C_CRTROMTYPE_SDRAM`
  reserved), `globals.vhd:147` (a pointer to another @TODO), `globals.vhd:188` ("Sample values
  from the C64: adjust to your needs": the audio filter, see "Settled on 2026-12-15"), `mega65.vhd:460`
  (expansion port bus master), `mega65.vhd:1106` (ascal triple buffering only OFF).

## Build (V1.0): `main-0dc73501`

Both boards from commit `0dc7350`, in one tree, `~/builds/lynx/main-0dc73501`
(`~/builds/lynx/build.sh R6 && ~/builds/lynx/build.sh R3`, Vivado 2025.2, 2026-12-14: R6
17:57-18:07, synthesis 5 minutes, implementation 5; R3 18:07-18:17), while the test suites ran
beside them. One Vivado build at a time (the count of `pgrep -fc '[u]nwrapped/lnx64.o/vivado
.*-source build.tcl'` was 1, this build, each time it was checked). Both met timing at the first
pass, no re-roll. Logs: `~/builds/lynx/build-0dc73501-r6.log`, `build-0dc73501-r3.log`; the
bitstreams `lynx-main-0dc73501-r6.bit` and `-r3.bit` in the tree are the same files as
`CORE/CORE-R<n>.runs/impl_1/mega65_r<n>.bit`, which make_release.py takes.

| | P4C R6 `main-38ad7161` (passed on hardware) | V1.0 R6 `main-0dc73501` | V1.0 R3 `main-0dc73501` |
|---|---|---|---|
| Slice LUTs | 26,929 | 26,938 (+9) | 27,007 |
| Slice registers | 23,310 | 23,310 | 23,460 |
| Block RAM tiles | 264 | 264 | 264 |
| DSPs | 69 | 69 | 69 |
| WNS / WHS (ns) | 0.356 / 0.051 | 0.381 / 0.054 | 0.282 / 0.052 |
| worst setup path | `hr_rwds` -> `hr_clk` | the same | the same |
| warnings: synthesis / implementation | 380 / 24 | 370 / 24 | 322 / 24 |
| critical warnings, inferred latches | 0, 0 | 0, 0 | 0, 0 |
| Shell ROM | 22,007 of 28,672 words (6,665 free) | the same `m2m-rom.rom`, byte for byte | the same |
| stack | 1,556 words, 115 free while a callback draws the menu again | the same (`rom_listing_test.py`) | the same |

Per clock, setup WNS / hold WHS in ns:

| Clock | P4C R6 | V1.0 R6 | V1.0 R3 |
|---|---|---|---|
| `clk` | 1.806 / 0.109 | 2.936 / 0.089 | 2.864 / 0.096 |
| `main_clk` (the Lynx) | 1.188 / 0.051 | 3.654 / 0.058 | 1.961 / 0.052 |
| `qnice_clk` | 0.596 / 0.060 | 0.583 / 0.054 | 1.043 / 0.070 |
| `hdmi_clk` | 2.128 / 0.063 | 2.597 / 0.072 | 1.800 / 0.081 |
| `hr_clk` | 0.751 / 0.070 | 0.914 / 0.068 | 0.929 / 0.080 |
| `hr_rwds` | 0.436 / 0.101 | 0.487 / 0.189 | 0.487 / 0.101 |
| `audio_clk` | 62.626 / 0.073 | 62.278 / 0.089 | 61.554 / 0.120 |
| `sdcard_clk` | 30.209 / 0.060 | 28.942 / 0.070 | 30.291 / 0.094 |

For R6 the design of V1.0 differs from P4C only in the strings of `config.vhd` that carry
`CORE_VERSION` (the Shell ROM is the same file), so the slack differences are placement. The
ten synthesis warnings less are ten "unconnected internal register ... trimmed" messages
(`Synth 8-3936`) of ascal that P4C printed in RTL Optimization Phase 2 and V1.0 does not; the
register count is the same, so the same bits were trimmed. The R3 build has exactly the numbers
of the trial build `main-14ecd6e4` (commit `14ecd6e`: the same design, only documents and
packaging changed after it), every slack and count above included.

## Tests (V1.0)

Every test suite of the repository on commit `0dc7350`, in copies so the repository was not
touched (`menu_test.py mutate` edits its copy in place): `~/builds/lynx/v1.0-tests` with
`shell/` and `sim/` (the repository at `0dc7350`, `commit.txt`) and `padkit-src/` (the tests of
padkit `8c6ef6b` with the Lynx copies of its VHDL). `run_all.sh` ran them 2026-12-14
17:58-19:31 beside the builds, each xsim run in its own work folder; logs `<suite>.log`,
`summary.txt`.

| Suite | V1.0 (`0dc7350`) | Before |
|---|---|---|
| Shell, `run_shell_tests.sh` (13 tests, 510 s) | every test passes but `strrom_test.py` (1 of 4, known): `lynx_callbacks_test.py` PASS, 71 mutants killed; `stick_test_test.py` 175 checks, 48 mutants killed; `release_test.py` PASS, 30 of 30 mutants killed (new); `menu_test.py` run OK, mutate 49 of 49 killed (verify: its VHDL decoder part skipped, no GHDL, as always); `rom_listing_test.py` PASS (115 words of stack free); `lynx_states_time`, `mount_reject`, `loadcopy`, `vdsector`, `vdwrite` PASS | P4C: the same, without `release_test.py` |
| `tb_lynx.sv`, the 12 runs in 3 lanes (`v10_lane_a/b/c.txt`, work folders `work_v10a/b/c`) | **12 of 12 PASS**: `ss` 1,541 s, `h720` 1,334, `v720` 1,293, `nobuf_h` 1,351; `late_nobuf` 1,674, `late_buf2` 1,374, `h576_r50` 993, `r50` 1,333; `nosync` 1,655, `p2def` 2,068, `p1exact` 855, `reject` 874 (with `+keys`: 80 keys and 9 pad bits per port, defaults and a remap, 0 errors). The result lines with their simulation times equal those of the P4C runs (`work_p4Ca/b/c/d`) in all 12 | P4C: 12 of 12 (with the bench fix) |
| `tb_m65ss.vhd` (`run_m65ss.sh all`) | END PASS, 87 checks (1,398 s), the check lines equal P4C's; `states_tool.py` on the slots after F: as expected | P4C: END PASS, 87 checks |
| `tb_m65pad.vhd` | END PASS, 192 checks (546 s) | P4C: END PASS, 192 checks |
| padkit `tb_pad_decoder.vhd`, `mutants.py` | END PASS, 92 checks; 32 of 32 mutants killed | padkit `8c6ef6b` README: the same |
| padkit `tb_pad_register.vhd` (with the Lynx `M2M/vhdl/cdc_stable.vhd`), `register_mutants.sh` | END PASS, 64 checks; 13 of 13 mutants killed | padkit `8c6ef6b` README: the same |

Not run again: the 19 mutants of `tb_m65ss` (no file they change was touched since P4C, as
for P4C) and the `tb_lynx` mutants of P3 (M1-M3, ML: `lynx_savestate.vhd` and `lynx_core.sv`
are as in P4C).

## The release

`cd ~/builds/lynx/main-0dc73501 && ./make_release.py V1.0 ~/builds/lynx/main-0dc73501/release
--verbatim` (log `~/builds/lynx/make_release-0dc73501.log`, 2026-12-14 18:17): the version
'V1.0' matches `config.vhd`, both boards, coretool `20260304.17-develo-a0d93a1` (from
`mega65-tools/bin`), the settings file by `M2M/tools/make_config.sh`, then the hook. The result:

- the folder `~/builds/lynx/main-0dc73501/release/Lynx-MEGA65-V1.0/`;
- the ZIP `~/builds/lynx/main-0dc73501/release/Lynx-MEGA65-V1.0.zip`, 4,556,470 bytes, one
  folder `Lynx-MEGA65-V1.0/` with the 8 files of the folder (`unzip -t`: no errors):

| File | Bytes | What |
|---|---|---|
| `Lynx-MEGA65-V1.0-R3.bit` | 5,042,108 | the R3 bitstream (`lynx-main-0dc73501-r3.bit`) |
| `Lynx-MEGA65-V1.0-R3.cor` | 5,046,204 | header "MEGA65BITSTREAM0", "Atari Lynx for MEGA65", "V1.0", `mega65r3` |
| `Lynx-MEGA65-V1.0-R6.bit` | 5,192,928 | the R6 bitstream (`lynx-main-0dc73501-r6.bit`) |
| `Lynx-MEGA65-V1.0-R6.cor` | 5,197,024 | the same header with `mega65r6` |
| `lynxmega65-V1.0.cfg` | 333 | the settings file, 333 bytes of FF |
| `states.sav` | 524,288 | zeros: four empty slots |
| `README.md` | 2,727 | `doc/release-README.md` |
| `VERSIONS.md` | 2,968 | `VERSIONS.md` of `0dc7350` ("Version 1.0 - TBD") |

```
f7466428259ae10eb05e0424379474e0ecbbaad671bd74ce84dc75d66406ce6e  Lynx-MEGA65-V1.0-R3.bit
6d4ded99714913c72fdb91719f4b67b170bfc66aaccafe6119fe5a7b8f3f38e3  Lynx-MEGA65-V1.0-R3.cor
201f38ea4f1edf14b0a3928a03bf451f748b9526698b3876b175aca8c34cf7d8  Lynx-MEGA65-V1.0-R6.bit
eddd9989b11e4113d4f41ed88a3ab0944d0b15e73b356cf43a41c378252bfe1d  Lynx-MEGA65-V1.0-R6.cor
bd7c3676160a6b9477a9dc1b5c3758dee820f02187df8279e7e295f181f4afe6  README.md
473d53c441ca6f30e12a05820e589af2638500f7c142558a2f06d1b3f057d7cf  VERSIONS.md
9d43c24e6ecbea918edb1b35e511a183df2214b807efc7fe09ddb7a44a7e3ff3  lynxmega65-V1.0.cfg
07854d2fef297a06ba81685e660c332de36d5d18d546927d30daad6d7fda1541  states.sav
```

Checked after the run: the files of the ZIP equal those of the folder (SHA-256 after an
`unzip` into a scratch folder, deleted), the `.bit` files equal the build's, the `.cor`
headers as above, the settings file all FF, `states.sav` all zeros, `README.md` and
`VERSIONS.md` equal their sources. Nothing else is in the ZIP: no boot ROM, no cartridge, no
`lynxtest.lnx`, nothing of a test SD folder (`~/builds/lynx/*/sd`); the hook's check of the
list passed and `unzip -l` shows the 8 files. Dating `VERSIONS.md` later means packaging again
(`publish.md`, step 1): the same `.bit`, `.cor`, settings, states and README files, a new
`VERSIONS.md` and ZIP (coretool is deterministic: run again on the R6 `.bit` it wrote the same
`.cor`, byte for byte).

## Decisions to review

1. **The R3 top got the Lynx wiring** (`M2M/vhdl/top_mega65-r3.vhd`, a framework file): the
   9 lines that P2 put into the R6 top. Without them R3 would build but the HDMI vsync of the
   core would stay 0. The alternative, R6 only, contradicts the decision "R6 and R3".
2. **The R3 project lists `max10.vhdl` and `pcm_to_pdm.vhdl` and not `audio.vhd`**, as the R3
   projects of the template and of C16-MEGA65 (the R3 top instantiates those two).
3. **An empty `states.sav` in the release** (not in the brief's list): generated by the hook
   (524,288 zeros), so a new user gets savestates on the SD card at once; the README tells how
   to make one (dd / fsutil) and what the core does without it.
4. **The release folder is flat** (make_release.py's layout: both boards' files side by side
   in `Lynx-MEGA65-V1.0/`), not one folder per board; the ZIP holds that one folder. The README
   tells which `.cor` is for which board.
5. **The ZIP is made by the hook** (`after_package`), next to the release folder, read back and
   checked, so `make_release.py V1.0 <parent>` gives the whole release in one step and cannot
   put a boot ROM or a game into it.
6. **Names:** `file_base` "Lynx-MEGA65" (the repository name: `Lynx-MEGA65-V1.0-R6.cor`),
   `display_name` "Atari Lynx for MEGA65" (the core menu and the `.cor` header, as the Help
   pages), the release README in `doc/release-README.md`, the tag `v1.0` (lightweight, as
   C16's `v1.0` and `v2.0`), the GitHub repository `piso77/Lynx-MEGA65` (in `AUTHORS`, the
   release README and `publish.md`).
7. **`release_test.py` pins the SHA-256 of `make_release.py`**: taking a newer make_release.py
   later needs the pin changed (the test says what to do).
8. **The welcome screen stays off** (as since P1): the version is on the Help pages and in the
   core menu (the `.cor` header). Turning it on would change the start of the core after the
   hardware tests.
9. **`audio_cx1` stays 2** (see "Settled on 2026-12-15"): changing it would change the sound that passed.
10. **The `@todo` hits are listed, not resolved**: all are template text that does not apply
    to the Lynx or would need framework work.
11. **AUTHORS**: Sorgelig credited for the MiSTer framework part of `AtariLynx.sv`; the
    components list is C16-MEGA65's without its C16-only entries; KiDra kept for the HDMI
    filters; no "VGA Timing Generator" (not in this build).
12. **`~/builds/lynx/build.sh`** (outside the repository; the P4C version is
    `build.sh.p4c`): takes the board (`R6` or `R3`), builds a second board of the same commit in
    the same tree (one at a time: the pre-synthesis hook runs make_rom.sh in the tree), and
    holds a lock per build name.
13. **The license paragraph in AUTHORS**: the Lynx core is stated as GPL v2 (its `LICENSE`),
    the whole as GPL v3 as C16 does; whether GPL v2 parts without "or later" can be combined
    with the GPL v3 parts was for Paolo to judge: kept as it is (see "Settled on 2026-12-15").

## Not verified

- **R3 on hardware** (no board): the R3 bitstream is built and meets timing; nothing else. In
  particular the analog side of the paddle pins of an R3 board against padkit's thresholds.
- **The `.cor` install on R3** (no board). On R6 the install through the core menu is part of
  the release candidate list below, which passed on 2026-12-16.
- **The ZIP on other systems**: read back with Python's `zipfile` and `unzip -l` on nasone only.
- **From the notes, not from new tests:** BS93 homebrew on hardware (never), real `.lyx`
  games on hardware (never), the 15 kHz VGA modes (never), the 2 ms / 5 ms savestate times
  (P3 hardware), "a few seconds" of the write-back (P4: an estimate of 2.5 s; the P4C test saw
  the LED go off), the P4 step-1 savestate list (never run in full; Paolo: no more savestate
  testing before the release).
- **The submodule commits on GitHub**: `3708e45` is on `origin/main` of the local
  AtariLynx_MiSTer clone, `5ccb507` on `origin/dev-V1.61` of the local QNICE-FPGA clone (both
  as of their last fetch); not checked online.
- **The empty-file commands** of the README (`dd`, `fsutil`) were not run on Windows or macOS.

## Open points

- **Before publishing:** done on 2026-12-16. The release candidate passed on hardware (Paolo),
  `VERSIONS.md` is dated and the release is packaged again (below, "The dated release"). Left:
  Paolo publishes (`publish.md`, steps 2-6).
- **Release order** (Paolo, 2026-12-15): each core as soon as its release candidate passes,
  the Lynx first, then SMS-MEGA65, then PCE-MEGA65; each with its own release and
  announcement.

## Settled on 2026-12-15 (evening)

- **The package, checked again after the history rewrite:** the two bitstreams of
  `release/Lynx-MEGA65-V1.0.zip` are those of the builds (`md5` R6 `37d28519e2e152aba611ae48c23e620b`,
  R3 `858d110fea646f165771f375c72928d1`); its `README.md` equals `doc/release-README.md` and its
  `VERSIONS.md` equals `VERSIONS.md` of the tip (`ed941a1`); `lynxmega65-V1.0.cfg` is 333 bytes
  of FFh, `states.sav` 524,288 zeros; no collection name in the texts. The commits after the
  packaging commit `92b6a32` touch only the notes, `doc/history-rewrite.md` and a test.
- **"FPGAzumSpass"** on Help page 1 (since P1) is right: Robert Peip develops under that name
  (RetroRGB, https://www.retrorgb.com/?p=29223 and
  https://retrorgb.com/misterfpga-psx-core-in-development-by-fpgazumspass.html; his Patreon
  https://www.patreon.com/FPGAzumSpass). No change.
- **Licenses: kept as they are** (Paolo). AtariLynx_MiSTer's `LICENSE` is the GPL v2 text
  (`AtariLynx.sv` says "or later", `rtl/*.vhd` have no header); Lynx-MEGA65 is GPL v3 and has
  to be: the M2M framework and QNICE-FPGA are GPL v3. Upstream itself ships GPL v3 files next to
  its GPL v2 `LICENSE` (`sys/hps_io.sv`, `sys/sd_card.sv`, `sys/ddr_svc.sv`, `sys/scandoubler.v`:
  "either version 3"), so the port mixes the two as upstream does. `AUTHORS` and the release
  README already say it; no request upstream.
- **`audio_cx1`** (`globals.vhd`, the "Audio improvements" filter): 2, as in every M2M core (the
  template), where MiSTer's `sys_top.v` has 3. Computed with the filter of
  `M2M/vhdl/controllers/MiSTer/iir_filter.v` (the taps weigh `cx/16`): the response is **0.39 dB
  lower at every frequency** (0.24 dB below unity at DC with 3, 0.62 dB with 2; at 1, 5, 10,
  15, 20 and 24 kHz the difference is 0.39 dB each time), so the shape of the filter is the same
  and the change is inaudible. Paolo: not reported to the M2M authors for now; no change.
- `strrom_test.py`: 1 of 4 checks fails, as since P2 (it pins C64 names); known.
- The older test lists (P4B, P4C) speak of a welcome screen that the core does not show.
- After the release: R3 reports from owners; the version bump rule for the next release
  (`CORE_VERSION` V1.1 gives `lynxmega65-V1.1.cfg` and needs `release_test.py`'s mutants on the
  new version strings).

## Hardware test list for the release candidate (`main-0dc73501`, V1.0)

Only a `.cor` installed into a core slot proves the release (JTAG proves only the bitstream),
so this list starts from the ZIP of the release, as a user gets it. On the desktop, with the
SD card of the MEGA65 mounted (`/media/$USER/MEGA65FDISK`, as for P4C):

```
rm -rf /tmp/Lynx-MEGA65-V1.0 && scp 'nasone:builds/lynx/main-0dc73501/release/Lynx-MEGA65-V1.0.zip' /tmp/ && unzip -q -o /tmp/Lynx-MEGA65-V1.0.zip -d /tmp && cp -n /tmp/Lynx-MEGA65-V1.0/Lynx-MEGA65-V1.0-R6.cor /media/$USER/MEGA65FDISK/ && cp -n /tmp/Lynx-MEGA65-V1.0/lynxmega65-V1.0.cfg /tmp/Lynx-MEGA65-V1.0/states.sav /media/$USER/MEGA65FDISK/lynx/ && cp /tmp/Lynx-MEGA65-V1.0/README.md /media/$USER/MEGA65FDISK/lynx/README.md && ls -l /media/$USER/MEGA65FDISK/Lynx-MEGA65-V1.0-R6.cor /media/$USER/MEGA65FDISK/lynx/lynxmega65-V1.0.cfg
```

`cp -n` overwrites nothing: the `.cor` goes to the root of the card (where the core installer
looks), the new `lynxmega65-V1.0.cfg` (333 bytes of FF) to `/lynx`; `states.sav` is copied only
if the card has none (yours keeps its states); `lynxboot.img`, the games, `lynxtest.lnx` and the
P4 settings files stay as they are. Only `README.md` (the README of the release) is written
over. The last command shows the two new files (the `.cfg` must have 333 bytes).

1. **Install from the `.cor`.** Hold No Scroll while switching on: the core menu. Install
   `Lynx-MEGA65-V1.0-R6.cor` into a free slot (or over an older Lynx slot). The slot shows
   "Atari Lynx for MEGA65" and "V1.0". Switch off, switch on with No Scroll, start the core
   **from that slot**. It starts without the "No boot ROM" message.
2. **The version.** Help, "About & Help": the three pages begin with "Atari Lynx for MEGA65
   V1.0". Nothing in the menu, on the Help pages or in a message says "P4C" or "P4". The main
   menu is the one of P4C (28 lines). (The core has no welcome screen.)
3. **The settings file is used and survives a power cycle.** Menu: Flickerblend "2 frames",
   Volume 80%; close the menu (the file is written now). Switch off, wait 5 s, switch on, start
   the core from its slot, open the menu: "Flickerblend: 2 frames", "Volume: 80%". Set them
   back (Off, 100%) and close the menu.
4. **A cartridge.** Cartridge: `/lynx/games/California Games (USA, Europe).lnx`: the title
   screen and the music.
5. **One savestate.** In California Games (BMX or surfing): F9 "Saved to slot n (x.x ms)", the
   drive LED yellow, then off after a few seconds; play on 10-20 s; F13 "Loaded slot n (x.x
   ms)": back at the moment of F9.
6. **The stick test screen.** Controls, Sticks, "Test the sticks", with a stick in port 1 (the
   plain stick or the Sega pad adapter): directions and Fire in reverse when pressed; the KEYS
   block: X, Z and Return turn their boxes reverse. Run/Stop: back in the Sticks submenu.
7. **A stick and the keys in a game** (California Games or Klax): the stick's directions and
   Fire (A) work; on the keyboard the cursor keys, X (A), Z (B) and Return (Pause).
8. **Regression.**
   a. `/lynx/lynxtest.lnx`: one solid green block, no red stripe.
   b. Klax in Orientation "Vert": upright, playable.
   c. California Games at HDMI 16:9 720p 60 Hz: smooth scrolling, the sound right.

Afterwards: the core menu keeps the V1.0 slot; the P4C bitstream and its settings file are
not needed any more.

## The release candidate on hardware: PASSED (2026-12-16)

Paolo ran the list above on his R6 on 2026-12-16: **every step passed** (1 to 8, with 8a to
8c). The `.cor` came from the ZIP of the release (R6 `.cor` MD5
`ec39e6346515481b7795b87bc0993b47`), was installed into a core slot and the core started from
that slot.

## The dated release (`2add315`, 2026-12-16)

- `VERSIONS.md`: "Version 1.0 - 16 Dec 2026", in the style of C16-MEGA65 ("Version 2.0 - 8 Nov
  2026"); the `=` line under it grows with it.
- `release_test.py`: the mutant "old VERSIONS entry" looked for "Version 1.0 - TBD", so on the
  dated file the `--mutants` run stopped with an `AssertionError`. It now changes
  "Version 1.0 - ", dated or not. Before and after: 31 of 31 mutants killed, `RESULT: PASS`
  (1.0 s).
- Packaged again in the build folder, as on 2026-12-14 but with `--force`:
  `cp VERSIONS.md ~/builds/lynx/main-0dc73501/ && cd ~/builds/lynx/main-0dc73501 &&
  ./make_release.py V1.0 release --force --verbatim` (log
  `~/builds/lynx/make_release-0dc73501-dated.log`, 2026-12-16 17:00). Four warning lines, all
  expected: three say that the bitstreams were built on 2026-12-14 (a summary line and one line
  per board), one that the release folder was written over.
- The package Paolo tested is kept as `~/builds/lynx/main-0dc73501/release-rc-tested/`.
  Compared file by file with the new one, 7 of the 8 files are the same bytes (both `.bit`, both
  `.cor`, `README.md`, `lynxmega65-V1.0.cfg`, `states.sav`). Only `VERSIONS.md` differs, in lines
  3-4 (2,968 → 2,984 bytes). Both `.bit` equal the build's `lynx-main-0dc73501-r*.bit`,
  `VERSIONS.md` equals the repository's, `README.md` equals `doc/release-README.md`.
- The ZIP `~/builds/lynx/main-0dc73501/release/Lynx-MEGA65-V1.0.zip`: 4,556,476 bytes, 8 entries
  in one folder, equal to the files of the folder, no CRC error. The other files have the
  SHA-256 of "The release" above.

```
9faa4a266fd2741b1ce98328213027185c87b4c00f4a4c43c35b4600f0091f1d  Lynx-MEGA65-V1.0.zip
1d9022d6da88a4fc604ba4828418375e71f89519c2a57d8b9f537bb412ee7e34  VERSIONS.md
```

- The submodules, checked again: `.gitmodules` names `https://github.com/sy2002/QNICE-FPGA` and
  `https://github.com/MiSTer-devel/AtariLynx_MiSTer`; `3708e45` is on `origin/main` of the local
  AtariLynx_MiSTer clone and `5ccb507` on `origin/dev-V1.61` of the local QNICE-FPGA clone, as of
  their last fetch.

## Publishing (for Paolo)

`publish.md`: step 1 (the date of `VERSIONS.md` and repackaging) is done (above). Steps 2-6
are Paolo's: the commands for the GitHub repository, the tag `v1.0` and the release, the
Filehost description (Type "Alternate Core") and a Discord announcement. Nothing is pushed,
tagged, uploaded or posted. `github-release.md`: the body of the GitHub
release (the text of `VERSIONS.md` with the files of the ZIP).
