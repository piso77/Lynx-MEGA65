# Lynx for MEGA65: P1 notes

P1 = a working R6 core from the MiSTer Atari Lynx core (MiSTer-devel/AtariLynx_MiSTer
3708e45, submodule `CORE/AtariLynx_MiSTer`, local branch `mega65`), built on the M2M framework
of MSX-MEGA65 e7121eb (Shell of C16-MEGA65 V2.1, QNICE 5ccb507). Plan and P0 numbers:
`~/mega65_stuff/port-studies/lynx/NOTES.md`. R6 only in this phase; R3 later.

## Status (2026-12-02)

| Step | State |
|---|---|
| Skeleton: M2M, QNICE and core submodules, Xilinx dpram (`64a4ef7`) | done |
| Port sources: clk, main, lynx_core.sv, loader, keyboard, mega65, config, globals, Shell | done, not yet simulated |
| Shell ROM build (`make_rom.sh`) | OK: 19359/28672 words, strings 8175/16384, filter ROM 768 words |
| `menu_test.py verify` (golden Lynx menu model) | OK, see below |
| Full-design xsim elaboration (`CORE/sim/elab_top.sh`) | PASS: mega65_core complete, 0 warnings; mega65_r6 static elaboration (then a known xelab crash in the M2M framework) |
| xsim error paths of the loader (empty, too big, eject) | PASS |
| xsim boot test with the test cartridge (`CORE/sim/run_sim.sh`) | PASS: all 8 result bands green, screen checked pixel by pixel; corrupted-cartridge mutant caught |
| Shell callbacks test (`CORE/m2m-rom/tests/lynx_callbacks_test.py`) | PASS: 32 checks, 16 mutants killed |
| R6 build (`~/builds/lynx/build.sh` through the slot wrapper) | `main-4378ebd5`: timing met on the first pass (WNS +0.282, WHS +0.051) |

## The port

* `CORE/vhdl/clk.vhd`: one MMCM, 100 MHz / 5 * 48 = 960 MHz VCO / 15 = 64 MHz exactly
  (the core uses ce = clk/4 = 16 MHz).
* `CORE/rtl/lynx_core.sv`: replaces upstream's emu (AtariLynx.sv): LynxTop, the three emu
  frame buffers (flicker blend), and a 320 x 240 canvas (H total 508, V total 262 at 64 MHz/4:
  60.11 Hz) with the Lynx picture centred: double size 320 x 204 at y 18, single 160 x 102 at
  (80, 69), vertical 102 x 160 at (109, 40). The canvas is large enough for the 40 x 30
  character OSM (VGA_DX 640 x VGA_DY 480 with the 16 x 16 font).
* `CORE/vhdl/lynx_loader.vhd`: the CRT/ROM devices of the Shell. Boot ROM (device 0x0101,
  auto-load of `/lynx/lynxboot.img`, 512 bytes, written byte by byte into lynxboot) and
  cartridge (device 0x0100, manual load of `.lnx`/`.lyx`/`.o`, up to 512 KB + 64 byte header,
  CSR protocol in window 0xFFFF). The QNICE side sends one 65-bit item per byte through
  `cdc_stable`, the core side answers with the sequence number (QNICE wait until then); the core
  side writes 16-bit ioctl words at least 2 clocks apart. Eject = zero fill of the 512 KB
  (256K words, about 8.2 ms) and size 0. Errors: 1 = file too big, 2 = file empty.
* `CORE/vhdl/keyboard.vhd`: Cursor keys or either joystick = D-pad, Left Shift or fire = A,
  MEGA = B, 1 = Option 1, 2 = Option 2, Space = Pause, TAB = fast forward (hold).
* `CORE/vhdl/config.vhd` / `mega65.vhd`: the OSM menu (134 lines): Cartridge, Orientation,
  Double size, Flickerblend, Buffer video, Sync core to 60 Hz, FPS overlay, CPU/GPU turbo, Fast
  forward speed and sound, Pause when menu open, Audio improvements, Volume, Stereo mix, the
  usual HDMI / VGA / OSM display settings, About & Help.
* `CORE/m2m-rom/m2m-rom.asm`: file filter, size check, eject, the "no boot ROM" message.
  Menu heap: MENU_HEAP_SIZE 2432 (structure 1947 + slots 260 = 2207 at peak, headroom 225),
  HEAP_SIZE 27776 (release) / 4736 (debug).
* `M2M/rom/tests/menu_test.py`: its core model is now the Lynx menu (CORE_MENU, CORE_C_MENU,
  CORE_RADIO), with Lynx layout checks (radio groups in core order, Cartridge line always
  visible), the boot-check self-test on the Cartridge line (fatal class 4 / 0002), and Lynx
  mutants (menu indices, OPTM_DY, labels, the heap comments).

## Results

* `python3 M2M/rom/tests/menu_test.py verify`: VERIFY OK, OPTM_SIZE 134, OPTM_DY 27, 9 regions,
  46 C_MENU constants, no dependent lines, heap 2207 of 2432 words.
* `python3 M2M/rom/tests/menu_test.py run`: ALL TESTS PASSED in 6.6 s (Lynx menu layout, heap
  2207 of 2432 words at peak, the 512-item wide menu, menu_struct / equiv / nav / optm_deps /
  optm_live). `mutate` (run in a copy of the repo, it edits files in place): ALL 46 MUTANTS
  KILLED in 2 min 45 s.
* `python3 CORE/m2m-rom/tests/lynx_callbacks_test.py`: PASS, 32 checks (PREP_START with and
  without the boot ROM, PREP_LOAD_IMAGE at 13 sizes around the limit 0x80040 and in another
  context, FILTER_FILES for 9 names, UNLOAD_CRTROM, OSM_SEL_POST), 16 mutants killed. The
  callbacks are new code (no before/after); their cost is a few dozen QNICE instructions per
  call (PREP_LOAD_IMAGE at most 20, FILTER_FILES 3 calls of M2M$CHK_EXT), once per file.
* `CORE/sim/elab_top.sh` (all 125 files of `CORE-R6.xpr`; 9 Verilog/SV, 117 VHDL of which 89
  as VHDL-2008 in xsim only): `mega65_core` (mega65.vhd, config.vhd, main.vhd, the loader, the
  keyboard, the whole Lynx core) elaborates completely with 0 warnings; `mega65_r6` passes static
  elaboration (every instance and port map binds, 1 warning in the framework's iir_filter.v).
  After that xelab 2025.2 crashes (SIGSEGV) in its data-flow analysis of the M2M framework: the
  entity `framework` alone crashes the same way, so it is not the port; with `-v 2` xelab
  reports VRFC 10-3760 in `ieee_2019/numeric_std.vhdl` instead. Not chased further (the same
  framework builds in Vivado for MSX and C16); the Vivado build is the full check.
* xsim, the error paths of the loader (`run_sim.sh run +nocart +errors`): empty file (error 2
  "File is empty"), header file of 512 KB + 65 bytes and headerless file of 512 KB + 1 byte
  (error 1 "File too big"), each followed by an eject that zero-fills the 512 KB in 8.193 ms
  (262144 words) and then answers "idle". 27.7 ms simulated in 69 s.
* xsim, the whole bench (`run_sim.sh run +errors +eject`, default run_ms 300): PASS. Boot ROM
  auto-load, the three error loads with their ejects, the 512 KB test cartridge, then the
  cartridge runs on the stub boot ROM: all eight result bands green (overall, CPU, MATH,
  SPRITE, TIMER, IRQ, AUDIO, CART), each band one colour over all its 24 x 320 canvas pixels, 0
  pixels not black outside the bands, the screen unchanged for 9 frames in a row, audio square
  wave -2048 .. +2048, then the eject (262144 zero words). 406.3 ms simulated, 24 frames,
  1,310,752 ioctl words (the cartridge plus four zero fills), each checked.
* xsim mutant (`+cart=` the test cartridge with one byte of block 255 flipped, `+expect_fail`):
  overall and CART red, the other six green, so the bench catches a wrong cartridge byte.
* Found by the boot runs: the core starts its CPU at $FF80, not at the reset vector, so the
  stub boot ROM got a jump there (ba00e7b); a frame read while the cartridge draws its bands
  tears (no buffer video), so the bench now waits for a still screen (fdc1c76); the cc65 TGI
  `tgi_clear` fills with pen 1 (green in the test palette), so the test cartridge clears with a
  black bar (242259d). None of them was a fault of the port.
* xsim, the boot ROM auto-load: 512 bytes in 0.072 ms, 512 writes into the core, each checked.
* xsim, the cartridge load: the 524352-byte test cartridge in 73.4 ms (140 ns per byte), 262176
  words written, each word checked against the file; parser answer "ready".

### R6 build `main-4378ebd5` (2026-12-02)

`~/builds/lynx/main-4378ebd5/`, bitstream `lynx-main-4378ebd5-r6.bit`, SD files in `sd/lynx/`.
The RTL is that of HEAD: the commits after 4378ebd change only the bench.

| | LUT | FF | BRAM tiles | DSP | WNS ns | WHS ns |
|---|---:|---:|---:|---:|---:|---:|
| P0 prediction (core + 512 KB BRAM cartridge + framework) | 25-26k | | 259-261 | 66 | | |
| `main-4378ebd5` | 22,737 (17.0 %) | 17,970 (6.7 %) | 258.5 (70.8 %) | 68 (9.2 %) | +0.282 | +0.051 |

* Timing met on the first pass, no re-roll. Per clock: main_clk (the Lynx, 64 MHz) WNS
  +3.381 / WHS +0.051, qnice_clk +0.614, hdmi_clk +2.049, hr_clk +1.903, hr_rwds +0.424 / WHS
  +0.081; the worst path is the HyperRAM read (hr_rwds -> hr_clk, +0.282, framework).
* Warnings: 0 critical; 0 Synth 8-11241 (implicit nets); `sv_vhdl_defaults.sh` clean. Synth
  8-7071 (4), 8-7023 (3) and 8-3848 (10) are all in the M2M framework (video_freezer,
  scandoubler, ascal, the keyboard JTAG pins of the top), the usual ones (MSX P1b: 40 / 17 /
  17). In the port's own files three: `lynxTop.vhd:791` buffer port on an out port (upstream,
  savestates tied off), `gpu.vhd:1256` PenIndex in registers (upstream), and
  `lynx_core.sv:186` 8-689 width 32 vs 14 on `pixel_out_addr` (the integer that xsim needs on
  this VHDL integer port; only bits 13:0 are used, so the netlist is the same).

* Block RAM (synthesis mapping report and the cell count: 246 RAMB36 + 25 RAMB18 = 258.5
  tiles), every RTL memory of the port is there, nothing was optimized away:

  | RAM | Where | Size | BRAM |
  |-----|-------|------|-----:|
  | boot ROM | `memorymux/ilynxboot` | 512 x 8 | 1 RAMB18 |
  | cartridge | `lynx_core.sv` `cartmem` | 256K x 16 = 512 KB | 128 RAMB36 |
  | FPS overlay digits | `fpsoverlay` `col_reg` (5) | tables | 5 RAMB18 |
  | framebuffers (3) | `lynx_core.sv` `vram1..3` | 16,320 x 12 each | 18 RAMB36 |
  | M2M framework | QNICE ROM 16 + RAM 16, file browser names 32, OSM, ascal, Hq2x, FIFOs | | 84 RAMB36 + 19 RAMB18 |
  | system RAM | `memorymux/iram` | 64K x 8, true dual port | 16 RAMB36 |

  The Lynx part is 165 tiles (P0: 164.5; P0 had 3 RAMB18 for the FPS digits plus 1 for the
  register shadow, here the digits take 5 and the shadow went to LUTs).

## Decisions to review

These were Paolo's to take; he was away, so the (Recommended) option was taken:

1. Canvas 320 x 240 instead of upstream's 320 x 224: square pixels at 4:3, and the OSM gets
   40 x 30 characters.
2. HDMI 4:3 for now; the default HDMI mode stays 720p 60 Hz like the other cores.
3. The core runs at 60.11 Hz; exact 60 Hz (or the Lynx's 75 Hz) is P2.
4. Integer MMCM dividers (960 / 15 = 64 MHz exactly).
5. Keys as listed above; both joysticks are merged into the one Lynx pad, so there is no
   "flip joysticks" option.
6. "Pause when menu open" defaults to on.
7. The port strips the 64-byte `.lnx` header while loading (so a full 512 KB cartridge fits
   the 512 KB BRAM) when the file starts with "LY"; the core adds 64 to its reads when the
   file starts with "LYNX" (`header.vhd`). A raw image that starts with "LY" but not "LYNX"
   would load 64 bytes off. No real cartridge starts like that (its first byte is the block
   count of the boot loader, BS93 files start with $80 $08), so P1 keeps the one-word check;
   the exact check (defer word 0 until word 2 is seen) is noted under open issues.
8. Savestates, rewind and cheats tied off (P3/P4).
9. Eject = zero fill + size 0 (the core then sees no cartridge).
10. PREP_LOAD_IMAGE allows up to 512 KB + 64 bytes; the loader checks the exact limit.
11. The test cartridge is built with cc65 (`lynx` target, its encrypted boot loader), not
    vasm, so the same file also boots with the real boot ROM on the hardware.
12. The simulation uses a stub boot ROM (sim only, documented in `CORE/sim`); the real
    `lynxboot.img` is never committed or downloaded.
13. R6 only in P1; R3 later.

## Hardware test (R6)

The bitstream and the SD card files are in `~/builds/lynx/<build>/` on nasone (`sd/lynx/`:
the settings file `lynxmega65-P1.cfg` and the test cartridge `lynxtest.lnx`; the boot ROM is
not included). On the SD card: `/lynx/lynxboot.img` (your own dump, 512 bytes; upstream lists
MD5 FCD403DB69F54290B51035D82F835E7B), the two files above, and cartridges (`.lnx`).

1. Without `/lynx/lynxboot.img`: the core shows the "no boot ROM" message; Return continues.
2. With the boot ROM: the core starts; the Help menu opens; the picture is 4:3 and centred.
3. Load `/lynx/lynxtest.lnx` (menu "Cartridge"): one green block with a thin black strip
   below it, and a steady tone. The eight result bands (overall, CPU, MATH, SPRITE, TIMER,
   IRQ, AUDIO, CART, from the top) touch each other, so all green looks like a single block;
   a failed part is a red stripe at its place (reference: `CORE/sim/work/full2_020.png`
   passing, `mut3_016.png` with overall and CART failing).
   The `lynxtest.lnx` next to the build is the one of 242259d (copied after the build; the
   cartridge is not part of the bitstream).
4. A commercial `.lnx` game: it starts; D-pad (cursor keys or a joystick in port 1 or 2),
   A (Left Shift or fire), B (MEGA), Option 1 / 2 (1 / 2), Pause (Space), sound.
5. Menu: Orientation, Double size, Flickerblend, Fast forward (TAB), Volume, Pause when menu
   open.
6. Eject (Space on the Cartridge line): the game stops, the core shows no cartridge.
7. Errors: a file over 512 KB + 64 bytes shows "File too big", an empty file "File is empty".
8. Settings are kept after reloading the core.

## Open issues / next

* Hardware test on R6 (list above): nothing of P1 has run on a MEGA65 yet.
* R3 project: later (only `CORE-R6.xpr` exists).
* The xpr was generated by a script from the MSX one (DisplayOnly source management): when
  files are added, add them to `CORE/CORE-R6.xpr` by hand.
* xsim: the whole design (`mega65_r6`) passes only the static elaboration; xelab 2025.2 then
  crashes in the M2M framework (`framework` alone does the same). Not chased: it is the
  framework of MSX and C16, which builds and runs; `mega65_core` elaborates fully.
* Header strip on "LY" while the core wants "LYNX" (decision 7): the exact check would hold
  word 0 back until word 2 is seen and write it one clock later (the ioctl writes are at least
  2 clocks apart).
* `lynx_core.sv`: the SV integer on the VHDL integer port `pixel_out_addr` gives Synth 8-689
  (32 vs 14 bits); harmless (bits 13:0 only), could be a 14-bit wire under `ifdef SYNTHESIS`.
* Video: no "buffer video" by default (as upstream), so a picture that changes while the canvas
  reads it tears; the canvas runs at 60.11 Hz, cc65 programs at 59.9 Hz, the boot ROM default
  is 75 Hz. Exact 60 Hz / 75 Hz output (and "Sync core to 60 Hz") is P2.
* BS93 homebrew (`.o`): the core starts it at its load address without the boot ROM; untested.
* The stub boot ROM of the simulation only starts cartridges built by cc65 (it cannot decrypt);
  commercial cartridges need the real boot ROM, on the hardware.

## Known framework bug: a rejected file leaves its menu line marked (2026-12-04)

Found on the MSX core (MSX-MEGA65, P2 retest step 7, build main-9ebe0b23): when the core's
loader rejects a file after the Shell has loaded it (parse status "error"), the menu line
afterwards reads "<name>: <name>:<Load>" with the loaded marker. HANDLE_CRTROM_M
(M2M/rom/crts-and-roms.asm) sets the CSR status "OK" and the "loaded" flag before the core
parses the file, and nothing undoes them after the error, although the rejected file has
already overwritten what the slot held before. Upstream has the same code (MiSTer2MEGA65
develop 86de3aa, C64MEGA65 develop, MyFirstM2M, as of the last sync).

This port is affected: `CORE/vhdl/lynx_loader.vhd` can answer "error" after the load. It is not fixed here yet:
take the MSX fix (the Shell unloads the slot after a rejected file, as Space on a loaded line
does; see MSX-MEGA65 CORE/p2/NOTES.md) in the next phase, and check first what this loader
does with the status "idle" after an error.

**Update 2026-12-05: fix it at the first rebuild.** The MSX fix (MSX-MEGA65 `f945f78`, build
main-f945f78b) passed its hardware retest on 2026-12-05. Paolo's decision: this port takes it
with its first rebuild, whatever that rebuild is for (not only with the next phase); no
upstream report for now. This port's `M2M/rom/shell.asm` is byte-identical to the one the fix
was made on (MSX-MEGA65 `f3c07d2`), and the M2M part of the commit applied cleanly here
(`git apply --check`, 2026-12-05):

    git -C ../MSX-MEGA65 format-patch -1 f945f78 --stdout -- M2M | git apply --index

That brings `M2M/rom/shell.asm`, `M2M/rom/crts-and-roms.asm` and the Shell tests
(`mount_reject_test.py` with its device model, a `strrom_test.py` change, the tests README);
the MSX xsim bench (`CORE/sim/tb_stage.sv`) stays out. Then, before the build: run
`M2M/rom/tests` in the QNICE emulator; the check above (this loader and the status "idle"
after an error); one xsim run in which this loader rejects a file after loading (as the reject
runs in MSX-MEGA65 `CORE/sim/tb_stage.sv`: the picture matches the frame from before the file,
and the slot ends empty); Shell ROM size and timing against the previous build. The build's
hardware list gets the retest items of MSX-MEGA65 `CORE/p2/NOTES.md` ("Retest list for
main-f945f78b"), adapted to this core's slots.

## Test files from Paolo's collection (2026-12-05)

Source: a local Lynx collection on nasone (95 zips).
Extracted into `~/builds/lynx/main-4378ebd5/sd/lynx/` (outside git), with a `README.txt` that
names ten good first tests:

- `lynxboot.img`: from "[BIOS] Atari Lynx (USA, Europe)", 512 bytes. Its MD5,
  FCD403DB69F54290B51035D82F835E7B, is the one upstream lists.
- `games/`: all 94 cartridges, headered `.lnx`, each at most 512 KB + 64 bytes, so the whole set
  fits P1. Upstream emulates no cartridge EEPROM ("not used in official games, only homebrew"),
  so an unlicensed release that saves to one cannot save.

Step 1 of the hardware test (no boot ROM) now needs `lynxboot.img` renamed on the card first;
it moved to the end of the list given to Paolo.

### Hardware: the test cartridge (2026-12-05)

Paolo's photo (`~/builds/lynx/hw-photos/IMG_2497.jpeg`, build `main-4378ebd5`, the real boot
ROM from his collection): one green block, no red stripe, as the passing xsim reference
`full2_020.png`. The CPU, maths unit, sprite, timers, interrupt, audio channel and cartridge
reads across 512 KB all pass with the real boot ROM. The test list said "eight green bands on
black", which made a pass look like a failure; step 3 now describes the real picture.

### Hardware result of `main-4378ebd5` (2026-12-05)

Paolo: **all tests passed** (steps 1-8 of the hardware test list, with the boot ROM and the
games from his collection). P1 is done on R6; `main-4378ebd5` is the P1 reference build.

## Keyboard: the common rule of the console cores (Paolo, 2026-12-05)

Paolo adopted one keyboard rule for all console cores (`~/mega65_stuff/port-studies/CONSOLE-KEYS.md`):
cursor keys = D-pad, Z X C V = face buttons left to right as on the real pad, A S D = upper row,
Q W = L R, Return = Start, Space = Select, F3 = the console reset button. **At its next build**
this core changes: X = A, Z = B, Return = Pause (`keyboard.vhd`, the Help page, the comments);
Left Shift, MEGA and Space are no longer used. Option 1 / 2 stay on keys 1 / 2, Tab stays fast
forward, joystick fire stays A. Check the keys in xsim (all five buttons and the old keys idle)
and add them to the build's hardware list.
