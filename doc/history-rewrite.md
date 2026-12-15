# The history rewrite of 2026-12-15

Before its first publication the history of this repository was rewritten once (git
filter-branch, 2026-12-15): lines of the development notes (`CORE/p1/NOTES.md`, `CORE/p3/NOTES.md` and `CORE/p4/NOTES.md`)
named local folders and sets of the test files; they now say "a local collection". Nothing
else changed: the same commits in the same order, the same authors, dates and messages, every
other file byte for byte (the code and everything that goes into a bitstream); only the commit
hashes are new (68 commits, 52 with a changed notes file, 213 lines in all).

The development notes and the commit messages written before the rewrite quote the old
hashes, and the builds are named after them (`main-` and the first 8 digits). This table maps
each old hash to the new one, oldest first:

| Old | New | Commit |
|---|---|---|
| `64a4ef7e` | `64a4ef7e` | Skeleton: M2M framework and the MiSTer Atari Lynx core |
| `8308e1b6` | `8308e1b6` | Port sources: Lynx core in the M2M framework (not yet simulated) |
| `467c4f66` | `467c4f66` | Simulation: boot bench, test cartridge, Shell callbacks test |
| `1e154da5` | `1e154da5` | NOTES: status of the simulations |
| `4ed698bf` | `4ed698bf` | README: what the port is, SD card, keys, layout, build |
| `809cb043` | `809cb043` | elab_top.sh: check the core glue fully, the whole design statically |
| `ba00e7ba` | `ba00e7ba` | Stub boot ROM: enter at $FF80 |
| `4378ebd5` | `4378ebd5` | NOTES: the hardware test list |
| `fdc1c767` | `fdc1c767` | tb_lynx: wait for a still result screen, check every pixel of it |
| `e0dee353` | `e0dee353` | NOTES: R6 build main-4378ebd5 results |
| `242259da` | `242259da` | lynxtest: clear the result screen with a black bar, not tgi_clear |
| `a723b8ae` | `a723b8ae` | NOTES: block RAM inventory of the R6 build |
| `1a7d3782` | `1a7d3782` | NOTES: open issues after P1 |
| `1692c8d6` | `1692c8d6` | NOTES: final P1 simulation results |
| `801edac9` | `801edac9` | notes: known framework bug, a rejected file leaves its menu line marked |
| `b3035f88` | `b3035f88` | notes: rejected-file fix: apply it at the first rebuild |
| `0f9f7e05` | `69d65ef1` | notes: test files from Paolo's collection on the SD card |
| `67b50338` | `687141b2` | notes: the test cartridge passed on hardware; describe the passing picture |
| `e05280e7` | `c937138c` | notes: main-4378ebd5 passed on hardware, P1 done |
| `0fc07fc8` | `5be87618` | notes: the common keyboard rule of the console cores, at the next build |
| `54dcf9c6` | `469822c4` | p2: Shell: unload a CRT/ROM that the core rejected after loading |
| `38946968` | `e81db3e0` | p2: keys: the keyboard rule of the console cores (X = A, Z = B, Return = Pause) |
| `f8796683` | `c963b437` | p2: picture: HDMI fit per orientation, genlocked canvas, Lynx held at the HDMI rate |
| `b39f38a0` | `0746aef8` | p2: notes, hardware test list; the bench's frame tag program as BS93 |
| `340340de` | `d4b092d9` | p2: notes: the numbers of build main-f8796683 |
| `3a709728` | `d76c7b49` | p2: notes: the 16 mutants are those of lynx_callbacks_test.py |
| `63ecc491` | `370b0622` | p2: bench: the lock rule follows the whole-line genlock; reject run with run_ms 200 |
| `bf7e31f7` | `df6ba44f` | p2: bench: HDMI period from the second vsync, +load_delay_us; notes: all xsim runs passed |
| `40bfe032` | `6eae3977` | p2: notes: hardware result, every test passed (main-f8796683) |
| `0a058866` | `edabd5ea` | p2: notes: Vert180 at 720p passes, the Lynx frame does not move |
| `10c9a1c6` | `0375dd2d` | p3: sync: the lock-in, a late Lynx frame waits for the next canvas frame |
| `6095f0fb` | `bb0d5c40` | p3: savestates: 4 slots in the HyperRAM; menu without Flicker-free |
| `05fb8ae8` | `95a932c4` | p3: savestate keys as approved: F9 save, F11 next slot, F13 load |
| `359bdf48` | `4b30aa70` | p3: mega65.vhd: the savestate base without an ambiguous "&"; bench, notes |
| `3b82a163` | `00ad3a3d` | p3: build main-359bdf48, the lock-in expectation of the bench, notes |
| `54045ab9` | `41a05932` | p3: notes: savestate mutants killed, ss1b and h720 pass |
| `c1e7dc0d` | `bfb21014` | p3: notes: every xsim run passes, every mutant is killed |
| `1d82703c` | `07566c7c` | p3: notes: hardware result, every test passed (main-359bdf48) |
| `0a1b57b1` | `21268f7b` | p4: M2M: the sector write-back of MSX-MEGA65 21d512d (vdsector.asm) |
| `77c455e8` | `6da0e35f` | p4: the savestates on the SD card: /lynx/states.sav (ss_file.vhd, Shell) |
| `cd9957d4` | `f6df6cc8` | p4: ss_file: the drain before a commit; the reset button |
| `5225816d` | `fb5e3d7b` | p4: benches: tb_m65ss.vhd at the level of mega65.vhd, tb_lynx for P4 |
| `8d234f4b` | `c506e1ad` | p4: notes: step 1 done in xsim and the emulator, build main-5225816d |
| `dcede5b0` | `2d37cbf0` | p4: CORE/sim/run_shell_tests.sh: every Shell test in one run |
| `e23ca501` | `4fef956e` | p4: padkit cbf1b0d: the stick decoder, its register, the test screen |
| `0276975a` | `1c4de8ba` | p4: step 2 (P4B): the Controls submenu, the sticks of padkit, the keys |
| `f5b2bee3` | `04a6b623` | p4: tb_m65pad.vhd: the sticks at the level of mega65.vhd; lanes for P4B |
| `64a78b39` | `bde20a41` | p4: notes: step 2 (P4B), build main-f5b2bee3, its hardware test list |
| `8f499670` | `273b6d30` | p4: notes: the 12 tb_lynx.sv runs of step 2 pass |
| `622e601b` | `7abdd07e` | p4: padkit b9849e1: the stick test windows as numbers; check_rom.sh in make_rom.sh |
| `f42645b4` | `2174437c` | p4: notes: main-f5b2bee3 on hardware: tests 1 and 2 pass, test 6 fails |
| `c844b9ac` | `346343d6` | p4: notes: main-f5b2bee3 on hardware: test 8 (the Keys menu) passes |
| `91185773` | `ffe27b63` | p4: notes: main-f5b2bee3 on hardware: test 9 (settings) passes |
| `4bbabc21` | `d75ad7d2` | p4: notes: main-f5b2bee3 on hardware: test 10 (step-1 savestates) passes |
| `fdbef93d` | `3dea76a8` | p4: notes: main-f5b2bee3 on hardware: test 11 passes, the tally |
| `6ef1e0df` | `085bae24` | p4: Controls: a trailing space on the one-letter names (the stray "s") |
| `85cb8fb5` | `3699c0d8` | P4B second build, M3: the keys to register 8, held back on the test screen |
| `33edbe19` | `ebe611d1` | P4C: Controls a headline over Sticks and Keys, Default sticks/keys |
| `38ad7161` | `6844358c` | p4: padkit 8c6ef6b: the KEYS block of the stick test screen |
| `65128269` | `633ad8a6` | p4: P4C build main-38ad7161, its SD folder and hardware test list |
| `ae12afac` | `ea61908c` | p4: P4C benches: tb_lynx 12 of 12 after a bench fix, tb_m65ss passes |
| `0d751aad` | `f6aa7d98` | p4: notes: main-38ad7161 (P4C) on hardware: all 12 tests pass |
| `46735a52` | `876ade2a` | V1.0: CORE_VERSION V1.0, the settings file lynxmega65-V1.0.cfg |
| `74af222a` | `07d50b21` | R3: CORE-R3.xpr, run_vivado_r3.sh, the Lynx wiring in the R3 top |
| `14ecd6e4` | `c78002b5` | V1.0 hygiene: file headers; the @todo list |
| `cc5b9785` | `48119629` | V1.0 docs: README.md is the user manual; AUTHORS, LICENSE, VERSIONS.md |
| `0dc73501` | `92b6a32a` | V1.0 packaging: make_release.py, release.toml, release hooks, the ZIP |
| `a649f3c2` | `28ca76f9` | p5: notes of the V1.0 release, the drafts for publishing |
