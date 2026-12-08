# Lynx for MEGA65, P3 (savestates, lock-in, menu)

P3 as Paolo approved it on 2026-12-06:

- four savestate slots in the HyperRAM (upstream's savestate support), from the menu and with keys;
- "HDMI: Flicker-free" removed from the menu;
- the lock-in fix of "Sync core to 60 Hz" from `../p2/NOTES.md` "Open issues".

Not in P3: savestates on the SD card, and rewind (its cost is under "Rewind" below).
P1 and P2 are in `../p1/NOTES.md` and `../p2/NOTES.md`.

## State (2026-12-06)

| Commit | What |
|---|---|
| `0a05886` | P2 notes: Vert180 at 720p passes, the Lynx frame does not move (Klax's shift is the game's own) |
| `10c9a1c` | sync: the lock-in (`lynx_core.sv`, `lockmodel.py`) |
| `6095f0f` | savestates: `lynx_savestate.vhd`, the core's savestate bus, the Shell (menu, keys, messages), Help page 3; the menu without Flicker-free (settings version P3); the bench `+ss`; the Shell tests |
| `05fb8ae` | the savestate keys as Paolo approved them: F9 save, F11 next slot, F13 load |
| `359bdf4` | `mega65.vhd`: the generic of the savestate base without an ambiguous `&` (the first build stopped in synthesis, see "Build"); the bench counts HyperRAM words once the port is quiet; these notes |
| `3b82a16` | the bench's `+expect_lockin`; notes: the build `main-359bdf48`, the SD folder |
| `54045ab` | notes: the savestate mutants killed, ss1b and h720 pass |

- Build: `main-359bdf48` (R6), timing met at the first pass; see "Build". **Passed on hardware
  2026-12-08** (see "Hardware result" at the end).
- xsim: every run passes and every mutant is killed (see "Tests"): savestates (ss1, ss1b), the
  lock-in (late_nobuf, late_buf2), the P2 picture runs (h720, v720, h576_r50, r50, nobuf_h,
  nosync), the P1/P2 regressions (p1exact, p2def, reject with the keys); mutants M1, M2, M3,
  ML. Shell tests pass.

## Design

### Savestates (`CORE/vhdl/lynx_savestate.vhd`)

The MiSTer Lynx core saves and loads its state itself (`savestates.vhd`, `statemanager.vhd`).
It stops, then reads or writes 8,320 64-bit words (66,560 bytes: the header, 63 internal
registers, the 512-byte register file and the 64 KB RAM) one at a time on its savestate bus.
On the MiSTer, `ddram.sv` serves that bus from DDR3. `lynx_core.sv` now brings the bus out (`ss_*`),
`main.vhd` passes it on, and `lynx_savestate.vhd` serves it from the HyperRAM:

- **Mapping.** A 64-bit access is one burst of four 16-bit HyperRAM words, bits 15:0 first,
  so a slot has the byte order of MiSTer's DDR3 window and `.ss` files. Slot n (0..3) is at
  HyperRAM word `0x200000 + n * 64K` (`C_HMAP_SAVESTATES = x"0200"` in `globals.vhd`). That is
  just above the framework's first 4 MB (ascal's frame buffer), with upstream's 128 KB stride:
  512 KB in all. The core sees its own addresses (slot n at dword `58720256 + n * 32768`); the
  bridge subtracts the base.
- **Bus.** A write is acknowledged when `avm_fifo` has taken its four words, as `ddram.sv`
  acknowledges a write at once. A read is acknowledged when its four words come back. One
  access at a time, as the core issues them.
- **HyperRAM.** `avm_fifo` (16 words deep) moves the bursts into `hr_clk`. They go to the core
  port of the framework's arbiter (`hr_core_*`, round robin with ascal and QNICE). The
  savestates are the core's only HyperRAM user.
- **Empty slots.** The core loads a slot only if the size field of its header is 16,640;
  otherwise it goes on without a load (`savestates.vhd`). The header is the first word read on a
  load and the last word written on a save. The bridge writes a zero header (makes a slot
  empty):
  - for all four slots when the FPGA is configured;
  - for all four at the end of every cartridge download, eject and reload of the same file
    included: a state belongs to its game;
  - for one slot before each save into it, so a save that is cut short never leaves a mix of
    two states;
  - for the slot of a save that an M2M hard reset broke.
  A reset of the core keeps the slots.
- **The Shell's commands.** They use QNICE device `C_DEV_LYNX_SS = 0x0102`:
  - write register 0: bits 1:0 = 1 save, 2 load; bits 5:4 = slot (ignored while busy);
  - read register 0: bit 15 busy; bits 1:0 the result: 0 failed (no answer from the core
    within 1 s), 1 saved, 2 loaded, 3 empty slot; bits 5:4 the slot;
  - read register 1: the time of the last command in microseconds (64 core clocks), up to
    65,535.
  The command and the status cross the clock domains with `cdc_stable`: a toggle bit with the
  data, held until the other side answers.
- **Pause.** A save waits for an idle point of the Lynx (`SAVE_WAITIDLE`: CPU idle and `ce`
  low), which a paused core never reaches. `lynx_core.sv` lifts the pause from the save
  request to the first access (`ss_wait`), so a save from the open menu with "Pause when
  menu open" works. The core sleeps during the save itself. A load does not need the core to
  run: the CPU takes its registers on the reset that the load gives (`cpu.vhd`), without `ce`.
- **Reset.** The bridge's FIFO restarts with the M2M hard reset (`main_ss_rst = sys_rst or
  main_reset_m2m_i`), not with a reset of the core. An access cut short by it is still
  acknowledged (a read then returns garbage), so the core never waits forever, and the slot is
  made empty again.

### The Shell (`CORE/m2m-rom/m2m-rom.asm`, `shortcuts_lynx.asm`)

- **Menu.** A "Savestates: %s" submenu below "Cartridge:" with these lines:
  - Slot 1-4: a radio group, kept in the settings file; `%s` shows the slot in the main menu;
  - "Save state  (F9)" and "Load state  (F13)": actions (SINGLESEL lines). `OSM_SEL_POST`
    clears the line at once with `M2M$FORCE_MENU`, then runs the command. The menu stays open.
- **Keys** (`SC_KEY`; the OSM must be closed):
  - F9 saves into the slot of the menu;
  - F11 selects the next slot (1, 2, 3, 4, 1 ...) and saves the settings a little later
    (`SC$SAVE_LATER`);
  - F13 loads;
  - F10, F12 and F14 (the Shift layer) do nothing.
  Each key shows a one-line message at the bottom of the screen for 1 s while the game runs:
  - "Saved to slot 1 (2.0 ms)" or "Loaded slot 1 (5.7 ms)": the time measured by the core, cut
    (not rounded) to 0.1 ms;
  - "Slot 4 is empty";
  - "Savestate slot 2" (F11);
  - "Savestate: no answer from the core".
- `LYNX_SS_RUN` writes the command, polls the busy bit, and gives up after 1,000 ticks of
  `IO$CYC_MID` (1.3 s; the core itself gives up after 1 s). It restores `M2M$RAMROM_DEV` and
  `M2M$RAMROM_4KWIN`, so it is safe in any Shell context.
- **Help page 3** lists the keys and the menu. It says that a load of an empty slot does
  nothing, that the states stay in memory until power off or another cartridge (a reset keeps
  them), and that they are not saved on the SD card.

### The savestate keys (common to the console cores)

**Approved by Paolo on 2026-12-06** with one change to my proposal: F11 and F13 swapped. The
rule is now in `port-studies/CONSOLE-KEYS.md` ("Savestates"):

| Key | Action |
|---|---|
| F9 | save the state into the selected slot |
| F11 | select the next slot (1, 2, 3, 4, 1 ...) |
| F13 | load the state of the selected slot |
| F10, F12, F14 | nothing |

F9, F11 and F13 are neighbours on the MEGA65 (F9 F11 F13 HELP). With the slot key between
save and load, a slip only changes the slot. These are the keys that the Shell's shortcut
machinery (`M2M/rom/shortcuts.asm`) already reads, so no core needs a `keyboard.vhd` change.
The letters, Return, Space and F3 of the console key rule stay as they are.
Each key shows a 1 s message with the time that the core measured. The menu has the same
actions (a "Savestates" submenu: Slot 1-4 kept in the settings file, Save, Load). A new
cartridge empties the slots.

### Menu: no "HDMI: Flicker-free"

The line did nothing: menu bit 87 (`C_MENU_HDMI_FF`) was not used, and the genlock does that
job. The line and its constant are gone. With the Savestates submenu (12 lines), the menu
changes as follows:

- `OPTM_SIZE` 134 → 145; `OPTM_DY` 27 → 28 (the main menu fills the OSM);
- `MENU_HEAP_SIZE` 2432 → 2592 (peak 2101 + 286 = 2387 words, 205 headroom);
- `HEAP_SIZE` 27776 → 27616 (RELEASE) and 4736 → 4576;
- every `C_MENU_*` index from 3 on moves. `menu_test.py verify` checks all 51 constants
  against the golden model:
  - `SS_SLOT1..4` 6..9, `SS_SAVE` 11, `SS_LOAD` 12;
  - `ORIENT` 19..21, `DOUBLE` 24, `BLEND` 28..30;
  - `BUFFER` 33, `SYNC60` 34, `FPS` 35, `TURBO` 36, `FF` 40..43, `FF_SOUND` 46, `PAUSE` 47;
  - `IMPROVE_AUDIO` 48, `VOLUME` 72..52, `STEREO` 77..80;
  - HDMI modes 91..97, `DVI` 99, filters 103..110, `ZOOM` 115;
  - VGA 119 / 123 / 124, `osm_scaling` 138..130.
- `CORE_VERSION` "P3": a new settings file `/lynx/lynxmega65-P3.cfg`, starting from the menu
  defaults (slot 1). The P2 file is not read: its bits are at other places.

### The lock-in of "Sync core to 60 Hz" (`CORE/rtl/lynx_core.sv`)

P2 held a Lynx frame that ends before the release line of the canvas (line 240 buffered, 120
unbuffered). A frame that ended behind it ran free and crept back by 0.245 lines a frame. With
Buffer video off, that is a tear that crawls for up to 9.7 s after a start, a load, the menu or
fast-forward.

Now a frame that ends more than `SYNC_JITTER` = 2 lines past the release line holds the Lynx
until the release line of the next canvas frame (`sync_wrap`: until that frame starts). The
sync locks at once, for one repeated frame. A lock never lands more than 2 lines past the
release line (`lockmodel.py`), so a locked Lynx never triggers the hold.

## Tests

### xsim (`CORE/sim/run_sim.sh run <plusargs>`)

New `+ss` test (`tb_lynx.sv`):

- **The bridge** is connected as `mega65.vhd` connects it: base `0x200000`, QNICE device
  driven like `LYNX_SS_RUN`.
- **HyperRAM model.** The core port of the arbiter, round robin with a competitor for ascal:
  a 64-word burst every 5.95 us, 21.5 MB/s, the P2 bench's 720p traffic.
  - device timing: a 4-word write takes the device 16 clocks, a 4-word read 22, a competitor
    burst 80;
  - checks: every access must stay in the slot of the command, and every burst must have 4 beats
    at one address;
  - counts: words per command, the time the core port is busy, the competitor's longest wait.
- **The game.** The frame tag program (`lynxtest/frametag60.o`) counts its frames in RAM and
  shows the count as the colour of the screen. So the tag on the screen is the game state, and
  after a load it must continue from the tag at the save.
- **The sequence:**
  1. a load from the empty slot 4: nothing may change;
  2. a save into each slot, 2 canvas frames apart;
  3. loads of slots 2 and 1 (a state survives the load of another);
  4. a reset of the core (`reset_soft`: the program starts again), then loads of slots 4, 3
     and 2;
  5. the cartridge again: slot 2 must be empty.
- `+ss_stop` ends the run at the first savestate error (the mutant runs).

| Run | Plusargs | Result |
|---|---|---|
| ss1 | `+tags +nohdmi +ss +run_ms=20` | **PASS**, 0 errors. Empty slot 4: result 3, 2 us, 4 words read, the game goes on (tag 3, 2 frames later 5). Saves: result 1, 2,077-2,078 us each, 33,284 words written (4 for the empty header + 33,280), 32.1 MB/s, the core port busy 65.7 % of the time, the competitor waited at most 0.17 us. Loads: result 2, 5,722 us each, 33,280 words read, 11.7 MB/s, port busy 33.5 %, competitor at most 0.23 us. Every load: the game is back 3 frames after the tag of its save (slot 2: saved at 7, 10 after the load; slot 1: 5 → 8; slot 4 after the reset: 11 → 14; slot 3: 9 → 12; slot 2 again: 7 → 10). After the cartridge again: slot 2 empty (result 3). |
| ss1b | the same, with the bench fix of `359bdf4` | **PASS**, the same numbers: every save 2,078 us and 33,284 words, every load 5,722 us and 33,280 words, the competitor waited at most 0.23 us |
| late_nobuf | `+tags +run_ms=260 +buffer=0 +load_delay_us=8870 +expect_smooth +expect_locked` | **PASS** (P2: free, every frame torn): locked, canvas 11 and HDMI 11 frames, 0 torn / 0 repeated / 0 dropped, step -117.8 .. 16.0 us |
| late_buf (first run) | `+tags +run_ms=260 +load_delay_us=9310 +expect_smooth +expect_locked` | FAIL, as the fix predicts (P2: free, the frame end at canvas line ~251, behind the release line 241): now **locked** at once, with **1 repeated frame** (the hold), 0 torn, 0 dropped on the canvas and on HDMI; phase 98.16 .. 100.10 lines (spread 1.94, locked); step -117.8 .. 16.0 us. `+expect_smooth` allows no repeated frame, so the bench now has `+expect_lockin` (at most one repeated frame, nothing torn or dropped, the canvas locked) |
| h720 | `+tags +run_ms=260 +expect_smooth +expect_locked` | **PASS**: canvas 11 / HDMI 10 frames, 0 torn, 0 repeated, 0 dropped; locked (step -80.2 .. 16.0 us), phase 98.16 .. 100.00 lines |
| late_buf2 | `+tags +run_ms=260 +load_delay_us=9310 +expect_lockin +expect_locked` | **PASS**: locked at once; 1 repeated frame (the hold), 0 torn, 0 dropped on the canvas and on HDMI |
| v720 | `+tags +run_ms=260 +orient=1 +expect_smooth +expect_locked` | **PASS**: 0 torn, 0 repeated, 0 dropped; the HDMI picture right in 10 frames; locked |
| nobuf_h | `+tags +run_ms=260 +buffer=0 +expect_smooth +expect_locked` | **PASS**: 0 torn, 0 repeated, 0 dropped on the canvas and on HDMI; locked (frame end 15.2-15.3 ms before the vsync) |
| h576_r50 | `+tags +run_ms=300 +hdmi=576 +rate=50 +expect_smooth +expect_locked` | **PASS**: 576p 50 Hz, 0 torn, 0 repeated, 0 dropped; locked (Lynx period 19.9993 ms) |
| r50 | `+tags +run_ms=260 +rate=50 +expect_repeats` | **PASS**: a 50 Hz Lynx program on the 60 Hz canvas runs free, as in P2: 2 repeated, 0 torn, 0 dropped |
| nosync | `+tags +run_ms=260 +sync=0 +expect_free` | **PASS**: free (60.056 Hz), buffered: 0 torn, 0 repeated, 0 dropped |
| p2def | `+errors +eject` | **PASS** (the P2 defaults): the error paths (empty file, file too big, eject), lynxtest (512 KB): all 8 result bands green, nothing else on the screen; the eject at the end |
| p1exact | `+errors +eject +nohdmi +buffer=0 +sync=0` | **PASS** (P1 settings): as p2def, all 8 result bands green |
| reject | `+tags +run_ms=200 +nohdmi +reject +keys` | **PASS**: the rejected file (result 1), then no cartridge: the picture stands still; the cartridge again runs. Keys: 80 keys one by one and both fire buttons, 0 errors |

Mutants (copies of the repo, the diff in each folder; each must fail):

| Mutant | Change | Result |
|---|---|---|
| M1 wrong slot address | `lynx_savestate.vhd`: the slot bits of the address dropped (`"00" & req_offset(14 downto 0)`) | **killed** (both runs) at 97.6 ms: "load slot 4: 4 HyperRAM words outside the slot" |
| M2 missing HyperRAM wait | `lynx_savestate.vhd`: a read is acknowledged when the command is taken, without waiting for the data | **killed** at 262.3 ms: "load slot 2: result 3, expected 2 (loaded)" (the header is read before its data came, so the slot looks empty). Its first run, before the bench fix of `359bdf4`, had failed for the wrong reason (33,274 words counted at the second save) |
| M3 state not restored | `lynx_savestate.vhd`: every word read is zero except the header | **killed** at 295.2 ms: "load slot 2: the game is not back at the frame of the save" |
| ML lock-in off | `lynx_core.sv`: `sync_hold_wrap = 1'b0 && ...`; run late_nobuf with `+expect_smooth +expect_locked` | **killed**: free, 11 of 11 frames torn on the canvas and on HDMI (P2's crawling tear): "the Lynx is not locked to the HDMI frame", "expected every Lynx frame exactly once, untorn" |

All runs and mutants: two lanes, one xsim each, 13:04-16:03 (`lane.sh`, the lists and
`summary.txt` in `/tmp/claude-1000/s/157387556805/scratchpad/p3/`, a scratchpad that the next
boot wipes). The logs and the mutant diffs are kept in `~/builds/lynx/main-359bdf48/xsim-logs/`.

### Shell

- `CORE/m2m-rom/tests/lynx_callbacks_test.py`: **PASS**, 53 checks, 28 mutants killed. New:
  - the savestate stubs (`M2M$FORCE_MENU`, `M2M$GET_SETTING`, `M2M$SET_SETTING`,
    `SC$MSG_*`, `SC$SAVE_LATER`) and the device as plain words of the testbed;
  - cases: the menu's Save/Load (line cleared, command word, device and window restored), F9 /
    F13 (command, message), F11 (slot 4 → 1 and 2 → 3, settings saved later, message), F10 /
    F12 / F14 (nothing), 10 message formats (0 us, 50, 100, 999, 1,000, 9,999, 12,345, 65,535,
    empty, no answer) and the slot of the menu (none selected: slot 1);
  - 12 new mutants, all killed: F9 loads, slot not shifted, device not restored, menu line
    left on, Load clears the Save line, next slot without wrap, next slot not saved, wrong digit
    of the time, tenths always zero, empty shown as saved, key repeats, F11 and F13 swapped back.
- `M2M/rom/tests/menu_test.py`: `run` ALL TESTS PASSED; `verify` OK (P3 golden model);
  `mutate`: all 46 mutants killed. Its 16 mutants that pinned the P2 layout (C_MENU values,
  heap sizes, comments) now pin the P3 one.
- `mount_reject_test.py` PASS; `strrom_test.py` 1 of 4 checks fails, as in P2 (it pins C64
  names).
- Not tested: the "no answer" path of `LYNX_SS_RUN` (the testbed's device answers at once).

### Out-of-context synthesis (Vivado 2025.2, xc7a200tfbg484-2)

| Module | LUT | FF | BRAM | DSP | WNS / WHS (estimate) |
|---|---|---|---|---|---|
| `lynx_savestate` (clocks 50 / 64.17 / 100 MHz) | 377 (16 as RAM) | 731 | 1.5 (the FIFO) | 0 | 7.133 / 0.157 ns |
| `main` (64.17 MHz) | 8,530 | 6,383 | 164.5 | 10 | 8.566 / 0.153 ns |
| `mega65_core` (100 MHz in, 50 QNICE, 100 HyperRAM) | 9,230 | 7,650 | 166.5 | 10 | in each clock: main 8.360 / 0.029, HyperRAM 7.133 / 0.157, QNICE 6.296 / 0.163 ns |

No critical warnings, no latches. In `mega65_core` only the paths between clocks fail (WNS
-1.759 ns, 164 endpoints): the OOC run has none of the project's CDC constraints
(`M2M/common.xdc`: `cdc_stable`, the clock groups), so it times the `cdc_stable` and FIFO
crossings as if the clocks were related; the full build checks them with the real
constraints. `main` reports `PenIndex_reg` as RAM in registers
(Synth 8-4767, upstream `gpu.vhd`, not changed by P3). In `main`, upstream's `savestates`
instance now takes 622 LUT / 285 FF: P2 tied the bus off, so it was optimised away.

## Performance

| Change | Cost |
|---|---|
| Save, per state | 2.08 ms (xsim, HyperRAM model with the 720p competitor), from the command to the end, the wait for the idle point included; 33,284 words = 66.6 KB written, 32.1 MB/s |
| Load, per state | 5.72 ms; 33,280 words read, 11.7 MB/s. Slower than a save because each 64-bit read is a round trip (FIFO both ways and the HyperRAM latency, about 690 ns) while writes are posted. Read-ahead in the bridge could bring it near 2 ms (not done: 6 ms is a third of a frame) |
| Load, empty slot | 2 us, one header read |
| HyperRAM | only during a save or load. The core port is busy 66 % (save) or 34 % (load) of that time, next to ascal's 21.5 MB/s at 720p. The competitor waits at most 0.23 us (one 4-word burst), so ascal does not starve |
| Shell | instructions in the QNICE emulator (stubs included, the device answers at once): F9 3,493, F13 3,449 (mostly `h2dstr` and the message), F11 298, menu Save 143, menu Load 172, the message for 12,345 us 4,099; each poll of the busy bit 10 instructions. Shell ROM 19,821 / 28,672 words; string ROM 8,175 / 16,384 characters |
| Menu | 145 items, `MENU_HEAP_SIZE` +160 words (2,592), so `HEAP_SIZE` −160 |
| Lock-in fix | 2 registers, 1 comparator. The lock-in takes a median of 1 frame (lockmodel.py, max 6) instead of 5 / 84 (buffered) or 48 / 582 (unbuffered) |
| Build | see "Build" |

## Rewind (not done; its cost)

Upstream captures a state every 320 ms into a ring of 256 slots of 128 KB (32 MB of DDR3,
82 s). While rewinding, it loads one every 160 ms. On the MEGA65:

- **Memory.** The 8 MB HyperRAM has 3.5 MB free after the framework's 4 MB and these 4
  slots (words `0x240000` to `0x3FFFFF`): 28 slots of 128 KB, or 55 if packed at 66,560 bytes.
  That is 9.0 s (or 17.6 s) of rewind at upstream's rate.
- **Time.** Each capture freezes the Lynx for about 2.1 ms. That is 0.65 % of the time, but
  with "Sync core to 60 Hz" every capture makes one repeated frame (3 a second).
- **HyperRAM.** 0.2 MB/s for the captures; a load every 160 ms while rewinding (5.7 ms each).
- **Logic.** `statemanager.vhd` already has the ring; it needs `REWIND_COUNT` 28 (an upstream
  change), the rewind window in the bridge (another base), a held key for "rewind", and the
  pause rule of upstream (no pause while capture is on).

## Build

- **First attempt `main-05fb8ae8`: synthesis stopped** at `mega65.vhd` line 531:
  `to_integer(unsigned(C_HMAP_SAVESTATES & x"000"))`. Vivado cannot tell the type of `x"000"`:
  `crtrom_buf_array` from `globals.vhd` is also an array of `std_logic_vector`. The xsim compile
  never reads `mega65.vhd`, and my out-of-context runs covered only `lynx_savestate` and
  `main`. Fixed as `to_integer(unsigned(C_HMAP_SAVESTATES)) * 4096`; the OOC synthesis of all
  of `mega65_core` now runs before the build. The log is
  `~/builds/lynx/build-05fb8ae8-failed-mega65-vhd.log`; its folder is removed. No bitstream.
- **`main-359bdf48`** (R6, from commit `359bdf4`, clean tree; built 2026-12-06
  13:26-13:38, timing met at the first pass, no re-roll):

| | P2 `main-f8796683` | P3 `main-359bdf48` | change |
|---|---|---|---|
| BRAM tiles | 258.5 | 260.5 | +2.0 |
| DSP | 68 | 68 | 0 |
| FF | 18,383 | 20,397 | +2,014 (+11.0 %) |
| LUT | 22,996 | 25,039 | +2,043 (+8.9 %) |
| WHS | 0.053 | 0.058 | |
| WNS | 0.428 | 0.392 | |

  Per clock (WNS / WHS, ns): main 3.287 / 0.058, HyperRAM 1.772 / 0.081, QNICE 0.736 / 0.080,
  HDMI 2.225 / 0.063, 100 MHz 2.194 / 0.137. The worst path (0.392) is the framework's
  HyperRAM PHY (`hr_rwds` to `hr_clk`).

  Where the logic goes (out-of-context numbers): the bridge 379 LUT / 720 FF / 1.5 BRAM (its
  FIFO; most FFs are the two `cdc_stable` words and the FIFO); upstream's `savestates`
  622 LUT / 285 FF (P2 tied its bus off, so Vivado removed it). The rest, about 1,000 LUT and
  1,000 FF, is not broken down; most of it should be the savestate read-back in the core's
  modules (the `eReg_SavestateV` registers and the bus mux of each), which the tied-off bus
  let Vivado remove in P2. The lock-in is 2 registers and a comparator. BRAM (the synthesis
  mapping reports of both builds compared): +1.5 the bridge's FIFO, +0.5 upstream's 512-byte
  register shadow (`memorymux` `ireg_shadow`), now a dual-port block RAM because the
  savestate bus reads it.

## SD card

`~/builds/lynx/main-359bdf48/sd/lynx/`:

- copied from `main-f8796683`: `lynxboot.img`, `games/` (94 games),
  `test/empty.lnx`, `test/too_big.lnx`, `test/rejected.lyx`;
- from the build: `lynxmega65-P3.cfg` (145 bytes, the menu defaults) and `lynxtest.lnx` (the
  same as P2's, MD5 65d01db5...);
- `README.txt` for P3: the savestate keys and messages, the menu, the lock-in, Flicker-free
  gone, the P3 settings file. `lynxmega65-P2.cfg` is left out (P3 does not read it).

## Decisions to review

1. **HyperRAM place:** the slots at word `0x200000` (4 MB, just above the framework), 128 KB
   apart as upstream, 512 KB in all; the core's only HyperRAM use.
2. **One 4-word burst per 64-bit access.** Writes are posted (acknowledged when the FIFO takes
   them), reads wait for the data, no read-ahead: load 5.7 ms, save 2.1 ms.
3. **When a slot is made empty:** at configuration, at the end of every cartridge download (also
   an eject and the same file again), before each save into it, and after a save that a hard
   reset broke. A reset of the core keeps the slots.
4. **A load of an empty slot does nothing** and says "Slot n is empty"; a load needs no
   cartridge check beyond that.
5. **Menu Save / Load are actions that keep the menu open.** The line is cleared at once and
   no message is shown in the menu: the result shows only in the game. The keys show the
   message.
6. **The slot is a menu setting** (kept in the settings file); F11 changes it and saves the
   settings a little later.
7. **The pause is lifted from a save request to its first access**, so a save from the open
   menu works with "Pause when menu open".
8. **Timeouts:** the core gives up after 1 s (result "failed"), the Shell after 1.3 s.
9. **Messages:** times cut, not rounded, to 0.1 ms; the time includes the wait for the Lynx's
   idle point.
10. **Lock-in:** `SYNC_JITTER` 2 lines; the hold costs one repeated frame.
11. **Flicker-free removed; settings version "P3"** (the P2 file is not read).
12. **Keys F9 / F11 / F13** (approved by Paolo, F11 and F13 swapped from my proposal).
13. **Device id `0x0102`** for the savestates.
14. **The bench's HyperRAM model** (16 / 22 / 80 clocks, 21.5 MB/s competitor) stands in for
    the M2M controller; the hardware shows the real times on screen.
15. **late_buf expects the lock-in now:** `+expect_lockin +expect_locked` (at most one repeated
    frame, nothing torn or dropped) instead of P2's `+expect_free`.

## Open issues / not verified

- The real HyperRAM times: the messages show them (expected near 2 ms and 6 ms). On hardware
  (2026-12-08): save about 2 ms, load about 5 ms.
- `mega65.vhd` is checked by synthesis only: xsim instantiates the bridge in the bench, as
  `mega65.vhd` does.
- The Shell code ran in the QNICE emulator with stubs. The real `M2M$FORCE_MENU`,
  `M2M$SET_SETTING` and `SC$` routines and the "no answer" path are not exercised.
- A hard reset during a save (the broken-save path) is not simulated.
- Savestates of real games: xsim ran the frame tag program only. Upstream's support covers
  the whole Lynx (CPU, Mikey, Suzy, sound, timers, RAM); the hardware test covers games.
- Fast-forward, turbo and pause together with a save or load: not simulated.

## Hardware test list for `main-359bdf48`

```
scp -r 'nasone:builds/lynx/main-359bdf48/sd/lynx' /tmp/ && cp -r /tmp/lynx/* /media/$USER/MEGA65FDISK/lynx/
scp 'nasone:builds/lynx/main-359bdf48/lynx-main-359bdf48-r6.bit' /tmp/ && m65 -q '/tmp/lynx-main-359bdf48-r6.bit'
```

P3 starts from the menu defaults (a new settings file, `lynxmega65-P3.cfg`). Every savestate
time comes from the message on the screen (the core measures it); please write down the ones
you see. xsim expects about 2 ms for a save and 6 ms for a load.

1. **Menu and Help.**
   - The main menu has a new line "Savestates: Slot 1" right below "Cartridge:". Its submenu:
     "Savestates", Slot 1-4 (Slot 1 marked), "Save state  (F9)", "Load state  (F13)", "Back to
     main menu".
   - The HDMI submenu has no "HDMI: Flicker-free" line; its other lines are as in P2.
   - Help has three pages. Page 3 lists F9 save, F11 next slot, F13 load, and says that the
     states are lost at power off and are not saved on the SD card.
2. **Save and load with the keys** (California Games, BMX or surfing):
   a. F9 while riding: "Saved to slot 1 (x.x ms)" at the bottom of the screen for a second;
      the game goes on.
   b. Ride on for 10-20 s (position and score change), then F13: "Loaded slot 1 (x.x ms)". The
      game is back where it was at F9 (position, score, music) and plays on.
   c. F13 a few more times: back to the same moment each time.
3. **Slots** (same game):
   a. F11: "Savestate slot 2". F13: "Slot 2 is empty", and the game goes on unchanged.
   b. Ride on, F9: "Saved to slot 2 (x.x ms)".
   c. F11 three times: "Savestate slot 3", "slot 4", "slot 1". F13: back to the moment of 2a.
      F11, F13: back to the moment of 3b.
   d. Open the menu: the line reads "Savestates: Slot 2".
4. **The menu** (same game; "Pause when menu open" is on by default):
   a. In the Savestates submenu select Slot 3, then "Save state  (F9)". The line does not stay
      marked. Close the menu: the game goes on from where it was.
   b. Play on, open the menu, Savestates, "Load state  (F13)", close the menu: the game is at
      the moment of 4a.
5. **A reset keeps the states.** F9, then press the reset button shortly (the core resets:
   the game starts again from its title). F13: "Loaded slot n (x.x ms)", and the game is back
   at the saved moment.
6. **A new cartridge empties the slots.** Load Klax, F13: "Slot n is empty". Load California
   Games again, F13: "Slot n is empty" too (a state belongs to the load it was saved from).
7. **More games.** In each: F9, play on a little, F13: back to the moment, sound and music go
   on normally; note both times.
   - Blue Lightning, in flight.
   - Chip's Challenge, inside a level: walk around, F13, Chip is back.
   - Ninja Gaiden III (512 KB).
   - Gauntlet - The Third Encounter in Orientation "Vert".
8. **Buffer video off after a load (the lock-in).** In the main menu turn "Buffer video" off and
   leave the rest at the defaults ("Sync core to 60 Hz" on). In California Games:
   - F9, ride on, F13: right after the load, at most one short glitch (one repeated or torn
     frame), then no tear line. In P2 a tear line could crawl through the picture for up to
     10 s.
   - The same after closing the menu, and after fast forward (Tab held for a second).
   Then turn "Buffer video" on again.
9. **Power off.** Switch off and on, load California Games, F13: "Slot n is empty" (the states
   are gone). The menu still shows "Savestates: Slot 3" (step 4; kept in the settings file).
10. **Short P2 regression.**
    - `lynxtest.lnx`: one solid green block.
    - Klax in Vert: upright, filling the height.
    - California Games at 720p 60 Hz with the defaults: smooth, no judder, no tear.
    - Keys: X = A, Z = B, Return = Pause, Tab = fast forward.
    - `test/rejected.lyx`: "File too big"; afterwards the Cartridge line is empty.

## Hardware result of `main-359bdf48` (2026-12-08)

Paolo: **all tests passed** (steps 1-10 of the hardware test list). The savestate times on the
screen: **save about 2 ms, load about 5 ms**, in line with the xsim HyperRAM model (2.08 ms and
5.72 ms, see "Performance").

**P3 is done on R6.** `main-359bdf48` is the P3 reference build.
