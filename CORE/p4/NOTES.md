# Lynx for MEGA65, P4: step 1 (savestates on the SD card), step 2 (P4B, the sticks)

P4 step 1 as Paolo approved it on 2026-12-09:

- the four savestate slots are kept in the file `/lynx/states.sav` (512 KB: four slots of
  128 KB, as in the HyperRAM). The Shell mounts it at the start, and the four HyperRAM slots get
  its contents;
- F9 / F11 / F13 as in P3. After a save the changed slot is written to the card in the
  background; the drive LED is yellow until it is on the card;
- each slot remembers its game (a CRC-32 of the cartridge, computed while it loads): F13 on a
  slot of another game does nothing and says "Slot n is from another game";
- a write that a power-off cut short is detected: that slot is empty, the others are kept;
- no file, or a file of another size: memory only, as in P3;
- loading a cartridge no longer empties the slots; Help page 3 no longer says that the states
  are lost at power-off;
- the menu line "States file:" (like PCE's "Backup RAM:"): Return picks another copy, Space
  unmounts it (memory only);
- the drive, slot and game-check logic in one module with the slot count and slot size as
  generics (`ss_file.vhd`).

Not in this step: the 2/3-button joysticks (P4 step 2) and the first release (P5).

**P4 step 2 (P4B: 2, 3 and 5-button sticks, the Controls menu, the keys) is the second part of
this file**, after the hardware test list of step 1: build `main-f5b2bee3` (2026-12-13), which
contains step 1; its own hardware test list is the last section.
P1 to P3 are in `../p1/NOTES.md`, `../p2/NOTES.md` and `../p3/NOTES.md`.

## State (2026-12-09)

| Commit | What |
|---|---|
| `0a1b57b` | M2M: the sector write-back of MSX-MEGA65 21d512d (`vdsector.asm`, its tests, the `VDS_BITMAP` lines of `make_rom.sh`); no other framework change |
| `77c455e` | the states file: `ss_file.vhd`, the bridge's P4 ports and refusals, the game bytes of the loader, `vdrives.vhd` in `mega65.vhd`; the Shell (the mount at the start, the menu line, the marking after a save, "from another game"), Help page 3, settings P4; the Shell tests |
| `cd9957d` | `ss_file.vhd`: the drain before a commit; the reset button (`ss_file.vhd`: the access waits and is sent again once the FIFO takes requests, busy until the HyperRAM is back; `mega65.vhd`: the bridge reset with the HyperRAM, a P3 bug). Found with `tb_m65ss.vhd` |
| `5225816` | the benches: `tb_m65ss.vhd` (new: all of `mega65.vhd` with a HyperRAM model, 19 mutants), `tb_lynx.sv` for P4, the lanes `xsim_lane.sh`, `ooc_synth.tcl`, `states_tool.py` |
| (next) | these notes |

- **Done in xsim and in the QNICE emulator; not yet on hardware.** Build: `main-5225816d`
  (R6), timing met (WNS 0.380 ns, WHS 0.036 ns); see "Build". Its SD folder and the hardware
  test list (end of this file) are ready.
- xsim: `tb_m65ss.vhd` passes and its 19 mutants are killed; the P3 runs of `tb_lynx.sv`
  pass again and its 4 mutants are killed (see "Tests"). Shell tests pass
  (`lynx_callbacks_test.py`: 90 checks, 55 mutants killed). `elab_top.sh` clean.
- Checkpoint 1 passed: no framework change beyond what MSX carries (the import of
  `0a1b57b`; the reset-button fix is in `ss_file.vhd` and `mega65.vhd`; in
  `M2M/rom/tests/menu_test.py` only its section for this core, as in P2 and P3); 108
  instruction lines of new Shell code, 10 removed.
- Checkpoint 2 passed: the write-back of a slot is estimated at 2.3-2.6 s from F9 to the LED
  off (2 s of it the anti-thrashing delay), the start at about 1 s longer (estimates, see
  "Performance").

## Design

### The file and the slots

- **Layout.** `/lynx/states.sav` has exactly 524,288 bytes: slot n (0..3) from byte
  n * 131,072 on, the same layout as the four HyperRAM slots from word `0x200000` on (P3,
  `C_HMAP_SAVESTATES`). So the HyperRAM slots *are* the mount buffer of the file: the Shell
  copies the whole file into them when it mounts it (virtual drive 0 of `vdrives.vhd`), and
  writes the sectors that a save changed back to the file. A slot holds the state (66,560
  bytes, the byte order of MiSTer's `.ss` files, as in P3) and, right after it, a check record
  of 16 bytes: the magic `SSF1`, the size 66,560, the CRC-32 (zlib) of the state, the game
  (the CRC-32 of the cartridge file as the Shell loaded it), four little-endian 32-bit words.
  The state is 130 sectors; the record lies in the 131st sector of the slot. The rest of the
  slot (from byte 66,576 on) is never used.
- **A blank file** (512 KB of zeros) has no valid slot: the magic is missing.
- **A cut write.** The write-back writes sectors one by one. A power-off in the middle leaves
  any mix of old and new sectors in that slot, and its record no longer fits its state (the
  CRC, or the magic of an older record of a slot never saved before). At the next mount the
  slot is empty; the other slots are not touched by the write-back of this one and stay valid.

### `CORE/vhdl/ss_file.vhd` (new, QNICE clock)

Generics: `G_SLOTS` (4), `G_SLOT_BYTES` (131,072), `G_STATE_BYTES` (66,560), `G_HR_BASE`
(the HyperRAM word address of slot 0), `G_DRAIN` (2,500 QNICE clocks = 50 us). Nothing in it
is specific to the Lynx: a core with another state size or slot count sets the generics.

- **The mount buffer.** The QNICE device `C_DEV_LYNX_SSBUF = 0x0104` (`C_VD_BUFFER` of drive
  0): one byte per address in 4K windows, as the mount buffers of the framework. A byte goes
  to its half of a HyperRAM word (byte enables), a read fetches the word and returns the byte.
  Bytes beyond the 512 KB are dropped (writes) or read as 0. `qnice2hyperram` and `avm_fifo`
  carry the accesses into the HyperRAM clock.
- **The check of a file.** When the drive gets a file (the rising edge of `img_mounted` with a
  size other than 0), the engine reads every slot back (bursts of 32 words), computes the CRC
  of the state, reads the record and compares magic, size and CRC. Valid slots take the game
  of their record. An unmount (size 0) keeps the slots and what is known of them: memory only
  from then on.
- **The commit of a save.** The bridge reports the start of a save into a slot (the slot is
  not valid any more) and its successful end (`saved`). 50 us later (`G_DRAIN`, see below) the
  engine reads the slot back, computes the CRC and writes the record with the game that runs
  now; the slot is valid again. A save that fails leaves the slot invalid in memory; the file
  on the card keeps the old state (the Shell marks sectors only after a successful save).
- **The game.** `lynx_loader.vhd` passes every byte of the cartridge that the Shell writes
  (`qnice_game_we_o`, `qnice_game_data_o`) and a pulse at the start of a load, at an eject and
  at a failed load (`qnice_game_rst_o`). The CRC-32 restarts at the pulse; `cur_game` is the
  CRC of the bytes so far, which is zlib's CRC of the file at the end of the load.
- **For the bridge:** per slot `valid` and `same` (its game is the game that runs), and
  `busy` while a check or a commit runs or the HyperRAM restarts (the reset button, below).
- **Resets.** Only the QNICE reset (configuration, Shell restart, the long press of the reset
  button) clears the slots, the game and the engine. The core resets and the framework's hard
  reset (`M2M$CSR_RESET`, which the Shell holds for a while at a reset) do not touch the
  module. The HyperRAM reset of the reset button: see "The reset button" below.
- **The drain.** The bridge reports `saved` when the FIFO of its HyperRAM port has taken the
  last write of the save (the header of the state, at the start of the slot), not when the
  write is in the HyperRAM. If the commit read went to the arbiter before that write, it could
  read the old header and compute a CRC that does not fit the state (the slot would be empty
  after the next power cycle). The FIFO holds at most 16 words, which reach the HyperRAM in a
  few microseconds even behind other traffic; 50 us is the bound. `tb_m65ss.vhd` holds the
  HyperRAM for 2 us in the last state burst of every save; the mutant without the drain
  (`no_drain`) fails there.

### The reset button (found while writing `tb_m65ss.vhd`)

The reset button of the MEGA65 restarts the HyperRAM side of the design for as long as it is
held, plus 50 ms (`M2M/vhdl/clk_m2m.vhd`: `hr_rst_o` follows `core_rstn_i`, the short press,
too): the HyperRAM controller, the arbiters and the HyperRAM half of every `avm_fifo`. QNICE
keeps running (only the long press resets it). An access on its way is lost without an
answer, and three places waited for that answer for ever:

- `ss_file` P4 as first written: a read of the mount buffer in flight left `qnice2hyperram`,
  and with it the QNICE CPU, waiting: the Shell froze until a long press. The write-back reads
  every byte of a saved slot through the mount buffer, about half a second after the 2 s delay,
  so "F9, then the reset button" can hit it;
- `ss_file`: a check or a commit cut by the press stayed busy: every later F9 and F13 waited;
- the bridge (P3 already): a read of a load in flight left it waiting; every later save and
  load failed ("no answer from the core") until a long press.

The fix, in the two modules (no framework change):

- `ss_file`: `hr_rst_i` into the QNICE clock (`xpm_cdc_single`, `qnice_hr_rst`). While it is
  set, an access of the mount buffer waits (`qnice_wait_o`), `qnice2hyperram` and the QNICE half
  of both FIFOs are held in reset (a request of before the reset must not get a second answer
  afterwards); afterwards `qnice2hyperram` sends the access again. The engine stops: a check
  starts again when the HyperRAM is back (it only reads); a commit is dropped and its slot stays
  empty (the last writes of the save may be lost, too). Writes of the mount buffer that the
  press cut (a copy at a mount) are lost: those slots fail the check.
- `ss_file`: **the access is sent again only when the request FIFO takes requests**
  (`qnice_buf_up`). After its reset the FIFO refuses requests for some clocks (waitrequest
  high). `qnice2hyperram` acts on the falling edge and takes "waitrequest low" as "the FIFO
  took my request at the rising edge before"; when waitrequest fell at that very rising edge,
  the FIFO took nothing, and the request was gone with the access still waiting: the CPU hung
  again. So `qnice2hyperram` stays in reset until a falling edge sees waitrequest low, and
  sends the request at that edge. (Found by the first full run of phase K: the first version
  of the fix hung there. With one writer the FIFO is never full when a request starts, so
  only a reset can cause this.)
- `ss_file`: **busy until the HyperRAM is back.** The bridge is held in reset during the
  restart (below) and fails any command then; with busy set, the Shell's `LYNX_SS_RUN`, which
  waits while busy before it sends a command, waits instead (also found by phase K: a save
  right after a dropped commit failed).
- `mega65.vhd`: the bridge is also reset by `hr_rst_i` (into the core clock,
  `main_hr_rst`), so its own "hard reset" path acknowledges the lost access and the command
  fails (result 0); a save cut short leaves its slot empty, as at a hard reset.

The framework's own QNICE-to-HyperRAM path (`i_avm_fifo_qnice` in `framework.vhd`) has the same
structure (and the same falling-edge handshake after a reset); this core's Shell does not use it
(every load goes to a device).

### `vdrives.vhd` (drive 0, the framework's module)

Wired as SMS and MSX P3 after their fixes of 2026-12-08: both sides on the QNICE clock
(`clk_core_i => qnice_clk_i`), the write enable and the chip enable gated with the device
select (`vdrives.vhd` acts on every write of the bus otherwise), reset only by `qnice_rst_i`
(not by the hard reset that the Shell holds at a reset of the core). The core side of the SD
protocol (`sd_rd`, `sd_wr`, ...) is tied off: the slots are written by the bridge, not through
the drive.

### `lynx_savestate.vhd` (the bridge, P3) and `lynx_loader.vhd`

- New QNICE ports to `ss_file`: the slot, `save` (one clock: a save starts), `saved` (one
  clock: it ended well), `busy`, `valid`, `same`.
- A load of a slot that `ss_file` does not know as valid is refused at once with result 3
  ("empty"), a load of a slot of another game with result 4 ("another game"). The core is not
  asked; the result bits of the status are now 2:0.
- `busy` also covers the commit and the check of `ss_file` and the restart of the HyperRAM
  (the reset button), so the Shell's F9 waits for the record and no command goes to the bridge
  while it is held in reset (`LYNX_SS_RUN` polls busy before and after a command).
- P3 emptied all slots (zero headers) at the configuration and at the end of every cartridge
  download. That is gone: at the configuration no slot is valid (`ss_file`), and a cartridge
  load keeps the slots (the game check decides). The zero header before each save stays.
- `lynx_loader.vhd`: the three game outputs above.

### `mega65.vhd`

- `vdrives_inst` and `ss_file_inst` (base `C_HMAP_SAVESTATES * 4096`); the bridge and
  `ss_file` share the core's HyperRAM port (`hr_core_*`) through `avm_arbit`.
- The drive LED: `main_drive_led_o <= main_led or main_vd_dirty`, yellow (`FFFF00`) while the
  dirty flag of drive 0 is set (`xpm_cdc_single` into the core clock). The dirty flag is set
  by the Shell after a save and cleared when the write-back is done.
- Device decode: `C_DEV_LYNX_VD = 0x0103` (`vdrives.vhd`), `C_DEV_LYNX_SSBUF = 0x0104`.
- The menu constants `C_MENU_*` from the old index 14 on moved by 2 (the new lines).

### The Shell (`CORE/m2m-rom/m2m-rom.asm`)

- **At the start** (`PREP_START`, in an invisible menu session `SC$SESSION`): `LYNX_SS_AUTO`
  mounts `/lynx/states.sav` as drive 0, as PCE-MEGA65 P2B mounts `/pce/bram.sav`
  (`PCE_BRAM_AUTO`): the SD card, `f32_cd /lynx`, `f32_fopen states.sav`, the size check of
  `PREP_LOAD_IMAGE`, then `HANDLE_MOUNTING` with the preselected file (`HM_PRESELECT`) and the
  menu bit of the line. No card, no file or another size: nothing is mounted and nothing is
  shown (memory only).
- **The menu line** "States file:%s" (`OPTM_G_SS_FILE`, a `OPTM_G_MOUNT_DRV` line) in the
  Savestates submenu: the framework's drive line. Return opens the file browser, which shows
  only `.sav` files (`FILTER_FILES`); `PREP_LOAD_IMAGE` refuses a file that does not have
  exactly 512 KB ("The states file must have 512 KB (524288 bytes)."). Space unmounts. While
  the drive is dirty (LED yellow) the framework ignores Return and Space on the line, so a
  pending write-back is never lost by a remount. Unmounted: "<Not saved>" (`OPTM_S_MOUNT`).
- **After a save** (`LYNX_SS_RUN`, result 1, a file mounted): the 131 sectors of the slot are
  marked for the write-back (`VDS_MARK` twice, 33,536 bytes each, from slot * 128 KB on), then
  the dirty flag of the drive is set. The framework's sector write-back (`M2M/rom/vdsector.asm`,
  imported from MSX-MEGA65 21d512d) writes the marked sectors one per `HANDLE_IO` call after the
  anti-thrashing delay of `vdrives.vhd` (2 s, unchanged) and clears the dirty flag when no
  sector is marked any more.
- **Messages:** "Slot n is from another game" for result 4 (`LYNX_SS_TOAST`); the others as
  in P3.
- **Help page 3:** the file, the yellow LED ("do not switch off then"), the game check, memory
  only without the file.
- The framework import (commit `0a1b57b`): `shell.asm`, `shell_vars.asm`, `vdrives.asm`, the
  new `vdsector.asm`, its tests and the `VDS_BITMAP` lines of `make_rom.sh`, from MSX-MEGA65
  21d512d. No other framework change. Without it the framework writes the whole 512 KB file
  back after every save (about 74 million instructions, 5.7 s of CPU time, plus 1,024 sector
  writes).

### Settings

`CORE_VERSION` "P4": the settings file is `/lynx/lynxmega65-P4.cfg` (the menu has two more
lines, so the P3 file is not read).

## Tests

### xsim at the level of `mega65.vhd` (`CORE/sim/run_m65ss.sh`, `tb_m65ss.vhd`, new)

The bench instantiates `mega65_core` as the framework does (G_BOARD MEGA65_R6): `mega65.vhd`
with the Lynx core (`main.vhd`), the loader, the bridge, `ss_file`, `vdrives.vhd` and the
device decode. Around it:

- **QNICE** as the Shell drives it: the device id, then address, data, CE and WE, waiting for
  `qnice_dev_wait_o`. An access of the mount buffer that waits more than 1 ms, of the loader
  more than 20 ms (it waits out an eject, 8.2 ms), or a command of the bridge that takes more
  than 60 ms is an error (the Shell would hang).
- **The resets of the framework:** the QNICE reset, `M2M$CSR_RESET` (through two flip-flops into
  `main_reset_m2m_i` and `main_reset_core_i`, as the Shell holds it), and the HyperRAM reset
  `hr_rst` (the QNICE reset, and in phase K the reset button).
- **A HyperRAM model** on the core's port (`hr_core_*`): a write burst takes its first word,
  then 6 clocks of latency, then one word per clock, then 12 busy clocks (3 after a single
  word); a read has 17 clocks of latency, then one word per clock. In the last burst of the
  state of every save it holds the bus for 2 us (the case the drain is for). At `hr_rst` it
  drops the access on its way. Every access outside the four slots is counted (must be 0).
- **Two games:** the frame tag programs of `CORE/sim/lynxtest` (`frametag60.o` as cartridge A,
  `frametag50.o` as B), loaded through the loader as the Shell does; the bench computes their
  zlib CRC-32 itself (`crcs.txt` from Python) and checks the game of `ss_file`.
- **Commands** of the savestate device as `LYNX_SS_RUN` sends them: wait while busy, the
  command, then wait while busy and read the result and the time.

The phases (the header of `tb_m65ss.vhd` has the details):

| Phase | What |
|---|---|
| A | writes of three other devices at the addresses of the drive registers: no register of `vdrives.vhd` changes, no drive mounted, LED off |
| B | the boot ROM (the core held), cartridge A: the game of `ss_file` is zlib's CRC of the file |
| C | no file (memory only): slots empty after the configuration; a save (the model's 2 us hold must happen once), its record (magic, size, CRC of the state in the HyperRAM, game A); load; another slot still empty; LED off |
| D | the game check: cartridge B refuses slot 1 (result 4); cartridge A again loads it (a cartridge load keeps the slots); after an eject (no game) it is refused |
| E | a 512 KB file copied byte by byte into the mount buffer (slot 1 a valid state of A, slot 2 the same with one byte changed, slot 3 a valid state of B, slot 4 zeros, padding); bytes beyond the file dropped and read as 0; 14 bytes read back at window and slot borders; 1 KB compared in the model; the mount: slot 2 (cut write) and slot 4 (blank) empty, slot 3 of another game, slot 1 loads |
| F | a save into slot 4 with the file mounted, the Shell's dirty flag: the record, LED yellow (`FFFF00`); the record sector and the first sector of the slot read back through the mount buffer as the write-back reads them (magic first, little endian); load; the four slots dumped as the file (`slots.hex`, checked by `states_tool.py info`); dirty cleared: LED off |
| G | a reset of the core (the Shell's hold of `M2M$CSR_RESET`): the drive stays mounted, the slots keep their state and game |
| J | an unmount (size 0, Space on the menu line): memory only, the slots kept |
| H | a QNICE reset (Shell restart): no drive mounted, clean, all slots empty |
| I | a second mount: a slot with a correct CRC but magic "SSF2", one with size 66,562: both empty; the others load; no access outside the slots |
| K | the reset button (`hr_rst` for 20 us, the core not reset): K1 a read of the mount buffer that the HyperRAM had taken, K1b one still in its FIFO: both end after the restart with their own byte, and the reads after them too (no second answer); K2 a commit loses its read: the save is done, the slot is empty, a new save works (the device stays busy until the HyperRAM is back, so the next command waits); K3 a check loses its read: it starts again, same results; K4 a save loses writes after 1,000 words: it fails (result 0), the slot is empty, a new save works; K5 a load loses its 100th read: it fails (result 0), the next commands work |

`run_m65ss.sh k` (`G_FROM_K`): for work on phase K only, B and then K at once, the slots of the
end of I made by the bench in the model (about 10 minutes instead of 25). It found the two
faults of the first reset-button fix (see Design); the full run is the test.

**Result** (2026-12-09 12:53-13:45: `run_m65ss.sh compile`, then the base run and the 19
mutants side by side, `PAR=6`): the base run **PASSES**: 87 checks, 0 errors, 155.6 ms
simulated in 1,369 s; `states_tool.py info` on the four slots after F as expected; no HyperRAM
access outside the slots. Times in the bench: saves 2,079-2,094 us (the first one, in C,
2,833 us), commits 1,173 us, checks 4,495 us, loads 5,115 us. `run_m65ss.sh ident`: every run
ran in its own folder with its own generics (the base `G_STOP=false`, each mutant
`G_STOP=true`). The first full runs of phase K found the two faults of the first reset-button
fix (Design, "The reset button"); `cd9957d` has the fixed version.

Mutants (`run_m65ss.sh mutants`: each in its own folder, the changed file compiled again, ends
at its first error; each must fail): **all 19 killed**.

| Mutant | Change | Result |
|---|---|---|
| `raw_we` | `mega65.vhd`: the drives get every write of the bus (`qnice_we_i => qnice_dev_we_i`, the old SMS/MSX P3 wiring) | **killed**, A (54 us): 18 drive registers changed by the writes of other devices |
| `reset_hard` | `mega65.vhd`: `vdrives.vhd` also reset by the hard reset of the core (`reset_core_i => qnice_rst_i or main_reset_m2m_i`) | **killed**, G (72.9 ms): "drive 0 is still mounted" fails: the hold of the Shell unmounted it |
| `ssfile_reset_hard` | `mega65.vhd`: `ss_file` also reset by the hard reset of the core | **killed**, A (1.0 ms): a write of the mount buffer during the hold of the Shell (the core in reset at the start) never ends (1 ms limit): the Shell would hang |
| `no_game_check` | `lynx_savestate.vhd`: a load of a slot of another game is not refused | **killed**, D (20.3 ms): cartridge B loads slot 1 of A (result 2, expected 4) |
| `no_crc_check` | `ss_file.vhd`: the CRC of the state is not compared (no detection of a cut write) | **killed**, E (64.0 ms): slot 2, the cut write, loads (result 2, expected 3) |
| `no_magic_check` | `ss_file.vhd`: the magic is not compared | **killed**, I (96.2 ms): the slot with magic "SSF2" loads |
| `no_size_check` | `ss_file.vhd`: the size is not compared | **killed**, I (96.2 ms): the slot with size 66,562 loads |
| `no_drain` | `ss_file.vhd`: `G_DRAIN` 0, the commit reads at once | **killed**, C (7.6 ms): the record of slot 1 has the CRC of the old state (`EED0ED1B`, the state is `88F56A80`) |
| `commit_wrong_slot` | `ss_file.vhd`: the commit reads and writes slot 1 | **killed**, F (67.3 ms): the record of slot 4 is empty |
| `no_led` | `mega65.vhd`: the drive LED without the dirty flag | **killed**, F (67.3 ms): "the drive LED is yellow" fails |
| `byte_lanes` | `ss_file.vhd`: the bytes of the mount buffer in the wrong half of the word | **killed**, E (54.4 ms): 14 bytes read back wrong at the window and slot borders |
| `no_game_reset` | `lynx_loader.vhd`: no new game CRC at a load or an eject | **killed**, D (13.2 ms): after cartridge B the game is still A |
| `no_buf_up` | `ss_file.vhd`: after the reset button `qnice2hyperram` sends its request again at once, while the request FIFO still takes nothing (`qnice_q2h_rst <= qnice_fifo_rst`) | **killed**, K1 (102.3 ms): the read of the mount buffer cut by the press never ends (1 ms limit): its request was lost when the FIFO came out of its reset |
| `no_fifo_flush` | `ss_file.vhd`: the request FIFO of the mount buffer not flushed by the reset button | **killed**, K1 (102.3 ms): the same read never ends |
| `no_wait_buf_up` | `ss_file.vhd`: after the reset button an access of the mount buffer does not wait for `qnice2hyperram` to send it again (no `not qnice_buf_up` in `qnice_wait_o`) | **killed**, K1 (101.4 ms): the read ends with a wrong byte (0, expected 203) |
| `no_busy_restart` | `ss_file.vhd`: not busy while the HyperRAM restarts (no `qnice_hr_rst` in `qnice_busy_o`) | **killed**, K2 (105.6 ms): the save right after the press fails (result 0, expected 1) |
| `no_engine_abort` | `ss_file.vhd`: the engine not stopped by the reset button | **killed**, K2 (161.4 ms): the save never answers (60 ms limit): the commit waits for its lost read |
| `no_engine_wait` | `ss_file.vhd`: the engine may start during the reset button | **killed**, K3 (111.9 ms): slot 1 empty after the check that the press cut (result 3, expected 2) |
| `no_bridge_hr_rst` | `mega65.vhd`: the bridge not reset by the reset button (P3) | **killed**, K4 (129.9 ms): the save that lost its writes after 1,000 words reports "saved" (result 1, expected 0) |

Two mutants of the first reset-button fix were dropped: `no_q2h_reset` (`qnice2hyperram` not
reset by the reset button) and `no_wait_in_reset` (an access does not wait during the reset).
With `qnice_buf_up` they change nothing: during the reset `qnice_buf_up` is low and the FIFO
refuses requests, so `qnice2hyperram` is held in reset and the access waits all the same.

The logs: `xsim-logs/m65ss/` of the build (the compile, the base run, each mutant's run log and
the diff of its file, `ident.txt`, the runs of phase K alone in `k_only/`, `elab_top.txt`).

### xsim of the P3 benches again (`tb_lynx.sv`, `CORE/sim/xsim_lane.sh`)

`tb_lynx.sv` now has the P4 ports of the bridge, with `ss_file` modelled: no slot valid at
the configuration, a slot valid after its save, every slot of the game that runs. P4 changes
two steps of the `+ss` sequence: the load of the empty slot 4 at the start is refused at once
(result 3, no HyperRAM access: P3 read 4 header words), and after the cartridge again slot 2
loads (P3: empty). Four lanes (`p4_lane_a.txt` .. `p4_lane_d.txt`), one work folder each, one
run after the other in each lane; `xsim_lane.sh` checks that the `# xsim` line of every log
carries exactly the plusargs of its list line (no lane reported a mismatch). 2026-12-09
11:20-12:57.

| Run | Plusargs | Result |
|---|---|---|
| ss | `+tags +nohdmi +ss +run_ms=20` | **PASS**, 0 savestate errors. Empty slot 4: result 3, 0 us, no HyperRAM access, the game goes on. Saves: result 1, 2,077-2,078 us, 33,284 words, 32.1 MB/s, the port busy 65.7 %. Loads: result 2, 5,722 us, 33,280 words, 11.7 MB/s. Every load: the game is back 3 frames after the tag of its save (as P3). After the cartridge again: slot 2 loads (P4) |
| late_nobuf | `+tags +run_ms=260 +buffer=0 +load_delay_us=8870 +expect_smooth +expect_locked` | **PASS**: locked, 0 torn / 0 repeated / 0 dropped on the canvas and on HDMI |
| late_buf2 | `+tags +run_ms=260 +load_delay_us=9310 +expect_lockin +expect_locked` | **PASS**: locked at once, 1 repeated frame (the hold), 0 torn, 0 dropped |
| h720 | `+tags +run_ms=260 +expect_smooth +expect_locked` | **PASS**: 0 torn, 0 repeated, 0 dropped; locked (step -80.2 .. 16.0 us) |
| v720 | `+tags +run_ms=260 +orient=1 +expect_smooth +expect_locked` | **PASS** |
| nobuf_h | `+tags +run_ms=260 +buffer=0 +expect_smooth +expect_locked` | **PASS**: 0 torn, 0 repeated, 0 dropped on the canvas and on HDMI; locked (step -80.2 .. 16.0 us) |
| h576_r50 | `+tags +run_ms=300 +hdmi=576 +rate=50 +expect_smooth +expect_locked` | **PASS** |
| r50 | `+tags +run_ms=260 +rate=50 +expect_repeats` | **PASS**: 50 Hz game on 60 Hz HDMI: 2 repeated of 10 on HDMI (53.3 Hz shown), 0 torn, 0 dropped |
| nosync | `+tags +run_ms=260 +sync=0 +expect_free` | **PASS**: free (60.056 Hz), 0 torn, 0 repeated, 0 dropped |
| p2def | `+errors +eject` | **PASS**: the error paths, lynxtest all 8 bands green, the eject |
| p1exact | `+errors +eject +nohdmi +buffer=0 +sync=0` | **PASS** |
| reject | `+tags +run_ms=200 +nohdmi +reject +keys` | **PASS**: the 524,289-byte file refused (result 1, 73.4 ms), the picture stands still without a cartridge, the cartridge again runs |

Mutants of P3 (each in its own copy of the repo; each must fail):

| Mutant | Change | Result |
|---|---|---|
| M1 wrong slot address | `lynx_savestate.vhd`: the slot bits of the address dropped | **killed** at 165.5 ms: "save slot 2: 33280 HyperRAM words outside the slot" (P3: at the load of the empty slot 4, which P4 refuses without a HyperRAM access) |
| M2 missing HyperRAM wait | `lynx_savestate.vhd`: a read is acknowledged when the command is taken | **killed** at 262.3 ms: the load of slot 2, saved, answers "empty" (result 3) after reading its 4 header words: "load of an empty slot: 4 words read and 0 written, expected 0 and 0" |
| M3 state not restored | `lynx_savestate.vhd`: every word read is zero except the header | **killed** at 295.2 ms: "load slot 2: the game is not back at the frame of the save" |
| ML lock-in off | `lynx_core.sv`: `sync_hold_wrap = 1'b0 && ...`, run as late_nobuf | **killed**: 11 of 11 frames torn on the canvas and on HDMI: "the Lynx is not locked to the HDMI frame", "expected every Lynx frame exactly once, untorn" |

The logs: `xsim-logs/tb_lynx/` of the build (each `xsim_<run>.log`, the lane lists and their
summaries, the diff of each mutant).

### Shell (QNICE emulator; outputs in `xsim-logs/shell/` of the build)

`CORE/sim/run_shell_tests.sh` runs them all, one after the other (logs in
`CORE/sim/work/shell_logs/`); last run 2026-12-09 13:49-13:54 on the Shell code of `77c455e`
(unchanged since), 5 minutes.

- `CORE/m2m-rom/tests/lynx_callbacks_test.py`: **PASS**, 90 checks (P3: 53), 55 mutants
  killed (P3: 28). New in P4:
  - `PREP_LOAD_IMAGE` of the states file: exactly 512 KB only, 10 other sizes refused with the
    size message; `FILTER_FILES` in the drive's browser: `.sav` files and folders only, and no
    `.sav` in the cartridge browser;
  - `LYNX_SS_RUN`: after a save with a file mounted the 131 sectors of the slot are marked
    (slot 1: 0-130, slot 2: 256-386, slot 4: 768-898) and the dirty flag is set; nothing is
    marked without a file, after a load or after a refused load; F9 with a file;
  - `LYNX_SS_TOAST` result 4: "Slot n is from another game";
  - `LYNX_SS_AUTO`: 11 cases (card mounted, mounted later, changed, no card, no `/lynx`, no
    `states.sav`, four wrong sizes, `HANDLE_MOUNTING` refuses);
  - 27 new mutants (`p4_*`), all killed.
- `CORE/m2m-rom/tests/lynx_states_time_test.py` (new): **PASS**. The write-back of a slot with
  the framework's `vdsector.asm` on a FAT32 image with 4 KB clusters, four cases: slot 1,
  slot 4 (the longest seek), slot 3 in a fragmented file, all four slots; each time the card
  holds exactly the marked sectors and nothing else changed. The copy of the whole file at the
  start (`LI_COPY`, sector-wise). The numbers are in "Performance".
- `M2M/rom/tests/menu_test.py`: `run` ALL TESTS PASSED; `verify` OK (`OPTM_SIZE` 147, menu
  heap 2,466 of 2,656 words at the peak, headroom 190); `mutate`: all 46 mutants killed.
- `M2M/rom/tests/vdsector_test.py` (13 mutants caught) and `vdwrite_test.py` (6 mutants
  caught), the import of `0a1b57b`; `mount_reject_test.py`; `loadcopy_test.py` (12 files
  copied into a device, sector-wise 15.0 instructions per byte, byte-wise 159.5): PASS.
- `strrom_test.py`: 1 of 4 checks fails, as in P2 and P3 (it pins C64 names).
- `make_rom.sh`: Shell ROM 20,538 / 28,672 words, string ROM 8,175 / 16,384 characters in
  180 strings.

### Elaboration of the whole design (`CORE/sim/elab_top.sh`)

The final sources (129 files from `CORE-R6.xpr`): `xelab mega65_core` OK with 0 warnings;
`xelab mega65_r6` static elaboration OK with 1 warning (the framework's, as in P3), then the
known framework crash of xsim (as in P2 and P3).

### Out-of-context synthesis (`CORE/sim/ooc_synth.tcl`, Vivado 2025.2, xc7a200tfbg484-2)

`mega65_core` and `ss_file` (final sources, runs `mega65_core-fix2` and `ss_file-fix2` in
`~/builds/lynx/p4-ooc/`): no critical warning, no latch. `mega65_core` 10,255 LUT / 9,162 FF
/ 170 BRAM / 11 DSP; `ss_file` alone 883 LUT / 1,165 FF / 3.5 BRAM (911 LUT inside
`mega65_core`). Timing (clocks asynchronous, no crossings timed): core clock WNS 9.060 / WHS
0.029 ns, HyperRAM clock 5.960 / 0.157, QNICE clock 6.534 / 0.157 (`ss_file` alone: 6.190 /
0.157 and 7.346 / 0.157). The numbers per module are in "Build".

## Performance

Measured in xsim (`tb_m65ss`, `tb_lynx`) and in the QNICE emulator (instruction counts);
the start and the write-back are estimates from those numbers (QNICE runs at about 13 MIPS).

| What | P4 | P3 |
|---|---|---|
| F9, the save itself | 2,077-2,078 us (`tb_lynx` with the 720p competitor; `tb_m65ss`: 2,079-2,094 us, the first save of phase C 2,833 us) | 2,077-2,078 us |
| F9, the commit after it (the Shell waits for it; the time on the screen is the save alone) | **1,173 us** (`tb_m65ss`: the 50 us drain, the state read back in bursts of 32 words, CRC, 8 record writes) | none |
| F13, a load | 5,722 us (`tb_lynx`; `tb_m65ss`: 5,115 us, without the video traffic of `tb_lynx`) | 5,722 us |
| F13 on an empty slot or a slot of another game | at once, without the core (0 us on the screen) | 2 us (one header read) |
| The check at a mount (4 slots) | **4,495 us** (`tb_m65ss`, phases E and I; 4,520 us in K3, where the reset button cut it and it started again) | none |
| The start: the copy of the 512 KB file into the slots | LI_COPY 7,946,681 instructions (15.2 per byte, `lynx_states_time_test.py`), about 0.6 s, plus 1,024 sector reads of the card and the check: **about 1 s** (estimate) | none |
| The write-back of a slot, from F9 to the LED off | the 2 s delay of `vdrives.vhd`, then 131 sectors: 478,654 (slot 1) to 688,401 (slot 4, the longest seek) instructions, 37-53 ms; about 250 sector reads and 131 sector writes of the card; 67,072 reads of the mount buffer at about 1 us each (67 ms): **about 2.3-2.6 s** (estimate) | none |
| The whole-file write-back of the framework without `vdsector.asm` | 141 instructions per byte (measured on an image of 1,440 sectors: 104,121,391), so 74 million for the 512 KB file, about 5.7 s, plus 1,024 sector writes: over the 5 s checkpoint, hence the import | |
| Shell, F9 | 3,509 instructions without a file, 6,048 with a file (`VDS_MARK` of 131 sectors, the dirty flag) | 3,493 |
| Shell, F13 / F11 | 3,451 / 298 | 3,449 / 298 |
| Shell, menu Save / Load | 159 / 174 | 143 / 172 |
| Shell ROM | 20,538 / 28,672 words (+717; the framework import of `0a1b57b` included) | 19,821 |
| String ROM | 8,175 / 16,384 characters | 8,175 |
| Shell code (`m2m-rom.asm`, since P3) | 108 instruction lines added, 10 removed; data lines +10 / -3 | |
| HyperRAM | the commit reads 66.6 KB once per save, the check 4 x 66.6 KB per mount; the write-back reads the 131 sectors of the slot byte by byte | |

## Build

- **Out-of-context synthesis first** (`CORE/sim/ooc_synth.tcl`, see "Tests"): `mega65_core`
  synthesises with no critical warning and no latch, at `77c455e` and after each step of the
  reset-button fix (`~/builds/lynx/p4-ooc/`, the last runs `mega65_core-fix2`, `ss_file-fix2`).
- **`main-5225816d`** (R6, from commit `5225816`, clean tree, `~/builds/lynx/build.sh`; built
  2026-12-09 13:25-13:33, synthesis and implementation in 8 minutes). Timing met at the first
  pass, no re-roll; no critical warning in synthesis or implementation, as in P3.

| | P3 `main-359bdf48` | P4 `main-5225816d` | change |
|---|---|---|---|
| BRAM tiles | 260.5 | 264 | +3.5 |
| DSP | 68 | 69 | +1 |
| FF | 20,397 | 21,909 | +1,512 |
| LUT | 25,039 | 26,238 | +1,199 |
| WHS | 0.058 | 0.036 | |
| WNS | 0.392 | 0.380 | |

  Per clock (WNS / WHS, ns): core clock `main_clk` 1.381 / 0.053 (P3 3.287 / 0.058), QNICE 0.862
  / 0.036 (0.736 / 0.080), HyperRAM `hr_clk` 1.157 / 0.080 (1.772 / 0.081), `hr_rwds` 0.424 /
  0.150 (the same), `clk` 2.464 / 0.121 (2.194 / 0.137), HDMI 2.623 / 0.039 (2.225 / 0.063),
  audio 61.105 / 0.044 (62.036 / 0.118), SD card 30.698 / 0.049 (30.124 / 0.227). The worst
  setup slack is the HyperRAM read strobe into its clock (`hr_rwds -> hr_clk`, 0.380 ns; P3
  0.392), the worst hold the QNICE clock (0.036 ns). The core clock lost 1.9 ns of slack on a
  path that P4 did not touch (inside the MiSTer core: `isavestates/reset_out` to the maths unit,
  1.381 ns; P3's worst was a timer path at 3.287 ns): placement. The worst path of P4's own
  logic is the HyperRAM controller into the read FIFO of the engine of `ss_file` (`hr_clk`,
  1.157 ns; P3's worst there was the framework's scaler at 1.772 ns).

  Where the logic goes (out-of-context numbers of `mega65_core`, P3 → P4: 9,230 → 10,255
  LUT, 7,650 → 9,162 FF, 166.5 → 170 BRAM, 10 → 11 DSP): `ss_file` 911 LUT / 1,165 FF /
  3.5 BRAM (its two `avm_fifo`s 597 LUT, 628 FF and all of the BRAM; the engine, the CRC-32
  units and the slot table the rest; the reset-button fix: +3 LUT, +1 FF); `vdrives.vhd`
  191 LUT / 312 FF / 1 DSP (the framework's module, as in SMS and MSX); the bridge 423 LUT /
  728 FF (P3: 377 / 731: the refusals and the ports to `ss_file`); the loader 344 LUT /
  550 FF (the game outputs); the arbiter for the core's HyperRAM port and the CDC of the
  drive LED in `mega65.vhd`. Out-of-context timing of `mega65_core` (the clocks declared
  asynchronous): core clock WNS 9.060 / WHS 0.029 ns, HyperRAM clock 5.960 / 0.157, QNICE
  clock 6.534 / 0.157.

## SD card

`~/builds/lynx/main-5225816d/sd/lynx/`:

- copied from `main-359bdf48` (P3): `lynxboot.img`, `games/` (94 games),
  `test/empty.lnx`, `test/too_big.lnx`, `test/rejected.lyx`;
- from the build: `lynxmega65-P4.cfg` (147 bytes of `FF`, `make_config.sh auto`: the Shell
  writes the menu defaults into it at the first start) and `lynxtest.lnx` (524,352 bytes, the
  same as P3's);
- new: `states.sav` (524,288 bytes of zeros, `states_tool.py blank`: four empty slots),
  `test/other.sav` (the same, for test 8b), `test/wrong_size.sav` (1,000 bytes of zeros, for
  test 8a);
- `README.txt` for P4: the states file, the yellow LED, the game check, the menu line, the
  new test files. `lynxmega65-P3.cfg` is left out (P4 does not read it).

Next to the bitstream: `states_tool.py` (hardware tests 6 and 7) and `xsim-logs/` (the logs
of every run of "Tests", the mutant diffs, the Shell test outputs and the out-of-context
reports).

## Decisions to review

1. **vdrives on the QNICE clock, reset only by the QNICE reset** (the SMS/MSX P3 fix), the
   write and chip enables gated with the select.
2. **The slots are the mount buffer.** No second copy of the slots in the HyperRAM: the
   Shell's copy at the mount fills the slots directly, and the write-back reads them.
3. **Mounting a file replaces the slots in memory**, also unsaved ones of memory-only mode
   (the menu's Return on the line, or the start). An unmount keeps them.
4. **The game check also works without a file** (memory only): a slot is refused for another
   game. A cartridge load never empties the slots any more.
5. **A save overwrites a slot of another game** without asking.
6. **A QNICE reset** (start, Shell restart) clears the game: until a cartridge is loaded every
   load is refused ("from another game").
7. **A failed save** (no answer from the core) leaves the slot invalid in memory; the file keeps
   the old state of the slot (nothing is marked).
8. **The anti-thrashing delay stays 2 s** (`vdrives.vhd` default): the write-back starts 2 s
   after the save that set the dirty flag; saves until then go into the same pass.
9. **The drain of 50 us** before the commit (a timing bound, see Design).
10. **Busy ends when the FIFO has taken the last word of the record**, not when it is in the
    HyperRAM. Nothing reads the record sooner than the write-back, 2 s later; a load reads only
    the state, and the next save writes the state before its own record.
11. **No gating of the mount buffer while busy**: the Shell never touches the buffer during a
    check or a commit (`LYNX_SS_RUN` waits for busy; the copy at the mount comes before the
    check it starts).
12. **"<Not saved>"** as the text of the unmounted line.
13. **Device ids** `0x0103` (drive) and `0x0104` (mount buffer).
14. **The hardware test times nothing by hand**: the start and the write-back have no on-screen
    timer in this build; their times are estimates (Performance).
15. **The reset button during an access** (Design, "The reset button"): `ss_file` holds the
    QNICE CPU in wait until the HyperRAM is back (50 ms and more) and sends the access again
    once its request FIFO takes requests; the bridge fails the command. Found and fixed in this
    step; the bridge part is a P3 bug.
16. **A commit cut by the reset button is dropped**: the slot is empty in memory. The Shell
    still gets "saved" (the save itself had ended), marks the slot and writes it back; the old
    record on the card does not fit the new state, so the slot is empty after the next start,
    too. The window is the commit right after a save: 1.2 ms (`tb_m65ss`: 50 us + 1,173 us).
17. **Busy while the HyperRAM restarts**: a command of the Shell then waits until the
    HyperRAM is back (at most the 1.3 s of `LYNX_SS_RUN`'s wait, then "no answer from the
    core") instead of failing at once in the bridge.

## Open issues / not verified

1. **Nothing of P4 has run on hardware yet**; `main-5225816d` is untested.
2. **The times of the start and of the write-back are estimates** (Performance): the
   emulator's instruction counts at about 13 MIPS, plus SD card latencies that no test models
   (1,024 sector reads at the start; per slot about 250 sector reads and 131 sector writes).
   The build has no on-screen timer for either, so the hardware test does not time them.
3. **The sector write-back (`M2M/rom/vdsector.asm`) has not run on hardware in any core**: it
   comes from MSX-MEGA65 21d512d, whose P3 builds have not been tested on hardware either.
   Its tests (`vdsector_test.py`, `vdwrite_test.py`, `lynx_states_time_test.py`) pass in the
   emulator with a FAT32 image.
4. **A real power cut during the write-back** is only modelled: `states_tool.py tear` (one
   byte of a state changed, hardware test 7) and `tb_m65ss` phase E (the same in the mount
   buffer). A real cut leaves a mix of old and new sectors with the old record (the record
   sector is the last one written); the CRC finds any mix that differs from the old state.
5. **The Shell paths ran only in the QNICE emulator with stubs** (the SD card in
   `LYNX_SS_AUTO`, `HANDLE_MOUNTING`, the drive registers); `tb_m65ss` has no Shell: its
   QNICE accesses stand in for the copy at a mount and the reads of the write-back.
6. **The reset button in xsim is only its HyperRAM half** (`hr_rst` for 20 us, phase K):
   on hardware the core is reset, too, and a save or load cut by the press ends after the
   bridge's timeout of 1 s with result 0 (as in P3); that path is not simulated (a second of
   simulated time). The press keeps the HyperRAM contents (P3 hardware test 5).
7. **A press of the reset button within about 1 us after the last write of a record** (the
   write is in the FIFO, the slot already valid): the record may not reach the HyperRAM; the
   slot then loads until the next start and is empty after it. Not handled (a window of a
   microsecond, 1.2 ms after a save).
8. **The framework's own QNICE-to-HyperRAM path** (`i_avm_fifo_qnice` in `framework.vhd`) can
   wait for ever after a press in the same way; this core's Shell does not use it.
9. **A long press of the reset button during the write-back** counts as a power-off for that
   slot (QNICE restarts and the file is mounted again); README and the test list say so.
10. **R3**: not built (as P1 to P3).
11. `strrom_test.py`: 1 of 4 checks fails, as in P2 and P3 (it pins C64 names).
12. The OOC runs declare the clocks asynchronous (`ooc_synth.tcl`), so they do not time the
    crossings; the full build does, with the project's constraints.
13. **The reset-button fix rests on how `avm_fifo` comes out of its reset** (`qnice_buf_up`
    waits until the request FIFO takes requests): checked in xsim with Vivado's XPM FIFO
    models (phase K and its mutants); on hardware only test 11 touches it, and a press hits an
    access of the mount buffer only by chance.

## Hardware test list for `main-5225816d`

```
scp -r 'nasone:builds/lynx/main-5225816d/sd/lynx' /tmp/ && cp -r /tmp/lynx/* /media/$USER/MEGA65FDISK/lynx/
scp 'nasone:builds/lynx/main-5225816d/lynx-main-5225816d-r6.bit' 'nasone:builds/lynx/main-5225816d/states_tool.py' /tmp/
m65 -q '/tmp/lynx-main-5225816d-r6.bit'
```

The `cp` puts a blank `states.sav` on the card (four empty slots): that is the start of the
test. Copy the SD folder this way only once; a later `cp -r` overwrites the saved states.

**Never switch off while the drive LED is yellow**, and never hold the reset button long
(1.5 s and more restarts the menu system: for the slot being written that is the same as a
power-off). "Power cycle" below means: LED off, switch off, wait 5 s, switch on, and run the
`m65 -q` line again (the MEGA65 starts its own core after power-on).

P4 starts from the menu defaults (a new settings file, `lynxmega65-P4.cfg`). Every savestate
time comes from the message on the screen; please write down the ones you see. The LED and
the start have no timer in this build: no times by hand, only "goes off", "comes".

1. **Start and Help.**
   - Help, page 3: the slots are kept in `/lynx/states.sav`, the yellow LED ("do not switch off
     then"), slots of another game and empty slots are not loaded, without the file memory
     only. Nothing about states lost at power-off.
   - Menu, Savestates submenu: a new line "States file:" with the name of the file
     (`states.sav`) below "Load state  (F13)".
2. **Save, the LED, load** (California Games, BMX or surfing):
   a. Load California Games, F13: "Slot 1 is empty" (blank file).
   b. Ride, F9: "Saved to slot 1 (x.x ms)". The drive LED turns yellow and goes off after a
      few seconds (the estimate: about 2.5 s).
   c. Ride on 10-20 s, F13: "Loaded slot 1 (x.x ms)", back at the moment of 2b.
3. **Power cycle: the state survives.** Power cycle (LED off!), load California Games, F13:
   "Loaded slot 1 (x.x ms)", the game at the moment of 2b. **The main test of P4.**
4. **The game check.**
   a. Load Klax. F13 (slot 1): "Slot 1 is from another game"; Klax goes on unchanged.
   b. F11: "Savestate slot 2". Play, F9: "Saved to slot 2 (x.x ms)", LED yellow, then off.
   c. Load California Games: slot 2 is selected; F13: "Slot 2 is from another game". F11
      three times (slot 1), F13: back at the moment of 2b (a cartridge load keeps the slots).
5. **Power cycle, both games.** Power cycle. California Games: F13 on slot 1 loads (2b). Klax:
   F11 to slot 2, F13 loads (4b).
6. **The file on the PC** (card in the PC, then back):
   `python3 -I /tmp/states_tool.py info /media/$USER/MEGA65FDISK/lynx/states.sav /media/$USER/MEGA65FDISK/lynx/games`:
   slot 1 valid, game "California Games ..."; slot 2 valid, game "Klax ..."; slots 3 and 4
   empty.
7. **A cut write** (made on the PC, the same damage as a power-off during the write-back):
   `python3 -I /tmp/states_tool.py tear /media/$USER/MEGA65FDISK/lynx/states.sav 2`, card
   back, `m65 -q`. Klax, slot 2, F13: "Slot 2 is empty". California Games, slot 1, F13: loads.
8. **The menu line.**
   a. Savestates, "States file:", Return: the file browser shows folders and `.sav` files only.
      In `test/` pick `wrong_size.sav`: "The states file must have 512 KB (524288 bytes)."
      Space: the browser again; leave it with Run/Stop: the line still shows `states.sav`, and
      slot 1 still loads.
   b. Return on the line again, pick `test/other.sav`: the line shows `other.sav`; slot 1:
      "Slot 1 is empty". F9 into slot 1: saved, LED yellow, then off.
   c. Return, pick `/lynx/states.sav`: slot 1 loads the state of 2b again.
   d. F9, and while the LED is yellow open the menu: Return and Space on "States file:" do
      nothing. When the LED is off, they work again.
9. **Memory only.** Space on "States file:": the line shows "<Not saved>". F9: "Saved to slot
   n", the LED stays off; F13 loads it. Power cycle: the line shows `states.sav` again (the
   start always mounts `/lynx/states.sav`), and slot n has its state from the file again.
10. **No file.** On the PC rename `states.sav` to `states.bak`; `m65 -q`: the line shows
    "<Not saved>"; F9 and F13 work as in P3 (memory only). Rename it back.
11. **The reset button** (the fix of this step, simulated only):
    a. F9, then at once a short press of the reset button: the game starts again; the LED
       stays yellow and goes off a few seconds later. F13: back at the moment of the F9.
    b. Five times: F9, then a short press about 2-3 s later (while the LED is still yellow; try
       a little earlier or later each time). Each time: the LED goes off, Help still opens
       the menu, F13 loads. Then a power cycle: F13 loads the state of the last F9.
12. **P3 regression** (short).
    - F11 cycles 1, 2, 3, 4, 1 with "Savestate slot n"; the menu's "Save state  (F9)" and
      "Load state  (F13)" work and do not stay marked.
    - Blue Lightning and Chip's Challenge: F9, play on, F13: back, sound goes on.
    - `lynxtest.lnx`: one solid green block. Klax in Vert: upright.
    - California Games at 720p 60 Hz: smooth, no tear. Buffer video off: F9, F13: at most one
      short glitch, then no tear line.
    - `test/rejected.lyx`: "File too big"; afterwards the Cartridge line is empty.

# P4 step 2 (P4B): 2, 3 and 5-button sticks, the Controls submenu

The multi-button plan Paolo approved on 2026-12-13 ("LGTM", then "Steps 1-3 to the Lynx
build"): a shared decoder per joystick port (padkit, no timers besides a 1 ms tick) makes a
virtual pad of each port (d-pad, Fire, B2, B3, Select, Start); each core maps it with a
Controls submenu (the stick type of each port, a list per stick button, a live test screen,
editable keys). The Lynx is the pilot, built on the tip of P4 step 1 (`dcede5b`) without
waiting for the hardware tests of `main-5225816d`.

- **padkit** (`~/mega65_stuff/padkit`, local, no remote): the decoder, the register of the test
  screen, the Shell code of the screen, their benches and mutants. Its README has the rules, the
  register map and the screen; this section has the Lynx side only.
- The files in this core are copies of padkit **`cbf1b0d`** (byte-identical):
  `CORE/vhdl/padkit/pad_pkg.vhd`, `pad_decoder.vhd`, `pad_register.vhd`;
  `CORE/m2m-rom/stick_test.asm`, `stick_test_vars.asm`; `CORE/m2m-rom/tests/stick_test_test.py`.
  A later padkit change is copied again and the commit noted here.

## State (2026-12-13)

| Commit | What |
|---|---|
| `e23ca50` | the padkit files at `cbf1b0d` (byte-identical copies), in `CORE-R6.xpr`; not used yet |
| `0276975` | step 2: the Controls submenu (`config.vhd`, P4B), the decoders, lists, gate and register in `mega65.vhd`, `main.vhd` and `keyboard.vhd` with the pads and the maps, the Shell (the CSR into register 7, "Test the sticks", the heap sizes), the tests that had to follow (`tb_lynx.sv` +keys, `lynx_callbacks_test.py`, the core section of `menu_test.py`, `run_shell_tests.sh`, `run_sim.sh`) |
| `f5b2bee` | `tb_m65pad.vhd` (new: the sticks at the level of `mega65.vhd`, 8 mutants), `run_m65pad.sh`, the lanes of `tb_lynx.sv` for P4B |
| `64a78b3`, (next) | these notes; the result of the 12 `tb_lynx.sv` runs |

- **Done in xsim and in the QNICE emulator; not on hardware.** Build: `main-f5b2bee3` (R6),
  timing met at the first pass (WNS 0.366 ns, WHS 0.052 ns); see "Build (step 2)". Its SD
  folder and the hardware test list (end of this file) are ready. `main-5225816d` (step 1) has
  not been on hardware either; this build contains it.
- xsim: `tb_m65pad.vhd` passes (141 checks) and its 8 mutants are killed; padkit's benches pass
  with all their mutants killed; `tb_m65ss.vhd` passes again; the 12 runs of `tb_lynx.sv` pass
  again (`reject` with `+keys`). Shell tests pass (`lynx_callbacks_test.py`: 93 checks, 58 mutants
  killed; `stick_test_test.py`: 21 mutants; `menu_test.py mutate`: 46 of 46).
- No framework file changed except the section of this core in `M2M/rom/tests/menu_test.py`
  (as in P2 - P4 step 1). Shell ROM 21,616 of 28,672 words.

## How a press reaches the Lynx

```
 port 1 (DE9)            M2M framework                 mega65.vhd (core clock)
 +-----------+  lines  +--------------------+  main_joy_1_*_n_i  +------------------+
 | stick or  |-------->| debouncer, gated by|------------------->| pad1_inst        |
 | adapter   |  pin 9  | CSR bit JOY1       |  main_pot1_x_i (9) | (pad_decoder,    |
 |           |-------->| paddle reader, not |  main_pot1_y_i (5) |  type: Port 1)   |
 +-----------+  pin 5  | gated: 255 - count |------------------->|                  |
                       +--------------------+                    +--------+---------+
                                                                          | pad 1 (9 bits)
           register 7 = the CSR (the Shell, every HANDLE_IO)                v
           register 0 = the test screen is open  ----------------->  gate: JOY1 on and
                                                                     screen closed
 port 2: the same (pad2_inst, type: Port 2, gate: JOY2)                   |
                                                                          v
 keyboard (m2m_keyb) ----------------------------------------> keyboard.vhd (main.vhd)
                                                               Fire/B2/B3/Select/Start lists,
                                                               the key of each Lynx button
                                                                          | joy (10 bits)
                                                                          v
                                                               the Lynx (joystick_0)
```

One press, traced: the Sega pad adapter in J4 C64 mode on port 2, the menu at its defaults
(Port 2 "2 btn C64", B2 = B). C on the pad pulls pin 9 up through 2.2 kOhm; the framework's
paddle reader counts 0-3 and gives the core 255 minus that (252-255) on `main_pot2_x_i`;
`pad2_inst` turns it back into the count, sees "pulled up" for 4 ms in a row (pin 9 was open,
its C64 rest, since the start: the guard is passed) and sets B2 of pad 2; the gate is open (the
Shell has written the CSR with bit JOY2 into register 7, the test screen is closed);
`keyboard.vhd` looks up the B2 list (B) and sets bit 5 of `joy`: the Lynx sees B 3.3 - 5 ms
after the press. B on the pad is the fire line: the debouncer, then Fire, then the Fire list
(A), at once.

## Design

### The Controls submenu (`config.vhd`)

After Savestates in the main menu. 179 more lines (326 instead of 147), 14 more submenus (24);
the blank line between "About & Help" and "Close Menu" went to keep the main menu within
`OPTM_DY` (28).

```
 Controls
   Port 1: %s          1 button | 2 btn C64 (default) | 3 btn C64 | 5 btn C64 |
   Port 2: %s          2 btn Amiga | 3 btn Amiga
                       (headlines "Port 1 stick type", "Port 2 stick type")

   Fire: %s            A (default) | B | Option 1 | Option 2 | Pause | Nothing
   B2: %s              ... default B         (headline "Stick button 2 (B2)")
   B3: %s              ... default Option 1  (headline "Stick button 3 (B3)")
   Select: %s          ... default Option 2  (headline "Stick Select")
   Start: %s           ... default Pause     (headline "Stick Start")

   Test the sticks     the stick test screen (an action line, never shown selected)
   Keys
     A: %s             Z X C V A S D Q W 1 2 Space Return, default X  ("Key for A")
     B: %s             default Z
     Option 1: %s      default 1
     Option 2: %s      default 2
     Pause: %s         default Return
```

- One list per stick button, the same for both ports (as approved). The defaults give the
  keys and the fire button of P1 - P4 step 1 (Fire = A).
- The d-pad stays on the cursor keys and Tab (fast-forward, `joy_o(9)`) as it was; both are not
  in the menu.
- A key may be picked for two Lynx buttons (both get it): no check, as the lists are
  independent.
- New group ids 17 (Test the sticks), 25-30, 33-38 (the free ids of `config.vhd`); the
  `C_MENU_*` of `mega65.vhd` moved by 180 from line 17 on; `menu_test.py`'s model of this core
  has the new lines (`verify` OK).

### `mega65.vhd`

- `pad1_inst`, `pad2_inst`: `pad_decoder` with `G_CLK_HZ = CORE_CLK_SPEED`, reset `sys_rst`
  (the clock reset only: a reset of the Lynx does not reset the guard), pin 9 =
  `main_potN_x_i`, pin 5 = `main_potN_y_i`.
- `pad_lists_proc`: the twelve lists of the submenu, each with `radio_hold` (padkit
  `cbf1b0d`): a list with no line set keeps its value (the Shell moves a selection one bit at a
  time). Initial values = the defaults, so the core works before the Shell sets the bits.
- The gate: `main_padN_lynx <= main_padN when main_pad_joyN_on = '1' and main_pad_test_on = '0'`.
  The framework gates the lines of a port with its CSR bit, but never the pins 9 and 5: without
  the gate B2/B3 would reach the Lynx while the menu is open (the CSR bits off). The Shell
  copies the CSR into register 7 in every `HANDLE_IO`; until its first write (and after a QNICE
  reset) the gate is shut.
- `pad_register_inst`: device `C_DEV_LYNX_PAD` = 0x0105 (`globals.vhd`), in the read
  multiplexer of the devices.

### `keyboard.vhd`, `main.vhd`

- `main.vhd`: the joystick inputs of the framework are gone; `pad_1_i`, `pad_2_i`,
  `btn_map_i` (3 bits per stick button), `key_map_i` (4 bits per Lynx button). The joystick
  outputs stay at '1'.
- `keyboard.vhd`: d-pad = cursor keys or the d-pad of either pad; each Lynx button = its key or
  any stick button whose list names it ("Nothing" = 5 is no button); both ports drive the one
  Lynx, the same mapping. Tab is still fast-forward. The header has the table.

### The Shell (`m2m-rom.asm`)

- `HANDLE_CORE_IO` = `RBRA PT_CORE_IO, 1` (it was `RET`): 15 more instructions per
  `HANDLE_IO` (the CSR to register 7, device and window kept).
- `OSM_SEL_POST`: the group of "Test the sticks" clears its line (`M2M$FORCE_MENU`, as Save
  state does), then `PT_RUN`. `OSM_SEL_POST`, not `OSM_SEL_PRE` (the plan said "when picked"):
  after `OSM_SEL_PRE` the framework still toggles the line.
- `PT_DEVICE` = 0x0105, `PT_LISTS` = the first line of the Fire, B2, B3, Select and Start lists
  (6 lines each): the screen names each button with the entry selected in its list.
- `MENU_HEAP_SIZE` 2,656 -> 4,996 words (the peak of the menu: 4,104 + 27 x 26 = 4,806, headroom
  190 as before); the file browser heap 27,552 -> 25,212 words (RELEASE) and 4,512 -> 2,172
  (without RELEASE); the stack 1,608 -> 1,544 words (`HEAP` 0x8298 -> 0x82D8: the 64 words of
  `stick_test_vars.asm`).

### Settings: `CORE_VERSION` P4B

`OPTM_SIZE` 147 -> 326. The Shell treats a settings file of another size as corrupt: it uses
the defaults and never saves (`CONFIG_FILE` = 0), so step 2 with the file of step 1 would forget
every setting. As the rule in `config.vhd` says ("a new menu layout never meets the file of an
older stage") and as PCE-MEGA65 did for P2B, the stage is **P4B**: the settings file is
`/lynx/lynxmega65-P4B.cfg` (326 bytes, `make_config.sh auto`), next to the `lynxmega65-P4.cfg`
of step 1, so `main-5225816d` and this build can share the card. The welcome screen and the
Help pages say "P4B". Help page 1: "Controls (menu: Controls):" and "Joysticks: fire A, 2nd
B" (the defaults), with the same number of lines.

## Tests (step 2)

### padkit (`~/mega65_stuff/padkit` at `cbf1b0d`; details in its README)

| Test | Result |
|---|---|
| `tests/tb_pad_decoder.vhd` (xsim) | 92 checks, END PASS: the JOYMON values of Paolo's devices, the class edges, short pulses, the guard, unplugging in Amiga style, the wrong style both ways, the 5-button combos, `radio_hold` |
| `tests/mutants.py` | 32 mutants, all killed |
| `tests/tb_pad_register.vhd` (xsim) | 37 checks, END PASS; `register_mutants.sh`: 8 mutants, all killed |
| `shell/stick_test_test.py` (QNICE emulator) | PASS: the screen cell by cell on 32 x 24 (SMS) and 40 x 30 (Lynx), the registers, the CSR, the names from the lists; 21 mutants, all killed |
| Out of context, xc7a200tfbg484-2 | decoder 52 LUT / 63 FF, WNS 12.415 / WHS 0.255 ns at 64.17 MHz; register 65 LUT / 292 FF, WNS 13.613 / WHS 0.163 ns |

### `tb_m65pad.vhd` (new, `CORE/sim/run_m65pad.sh`): the sticks at the level of `mega65.vhd`

The whole `mega65_core` (the Lynx held in reset), the QNICE device bus as the Shell drives it,
the menu bits as the Shell sets them, the keyboard scanned as `m2m_keyb.vhd` does, the lines
and pots of both ports as the framework gives them (255 minus the count); what reaches the Lynx
is `joy` of `main.vhd`, read through an external name. Phases A to I (the header of the bench):
the keys of the defaults before the Shell's first write of register 7 (the sticks shut out),
the CSR into register 7, Fire and the directions of both ports, pins 9 and 5 after the guard
with the state words and counts of the register, the test screen (sticks held back, keys not),
the joystick bits per port, 3 and 5 btn C64, every list and every key changed, a list with no
line set, the defaults again, the QNICE reset. **141 checks, END PASS** (55 ms simulated, 8
minutes). The first run found a fault of the bench itself (it checked the next phase within
4 ms of letting go of pin 5: the button of a pin also ends with a 4 ms run).

Mutants (`run_m65pad.sh mutants`, four at a time; each mutant's run stops at its first
error): **8 of 8 killed**.

| Mutant (`mega65.vhd`) | Killed by |
|---|---|
| `no_gate`: the pad of port 1 reaches the Lynx ungated | A, 1.1 ms: Fire of port 1 before the Shell's first write of register 7 |
| `no_mux`: the register missing from the read multiplexer of the devices | A, 1.1 ms: register 0 reads `EEEE` |
| `lists_swapped`: the Fire and the B2 lists swapped | B, 1.1 ms: Fire of port 1 gives B |
| `pots_swapped`: pins 9 and 5 of port 1 swapped | C, 13.2 ms: pin 9 pulled up gives no B2 |
| `port2_pin9_of_port1`: pin 9 of port 2 read from port 1 | C, 13.2 ms: the state word of port 2 shows B2 |
| `no_test_gate`: the test screen does not hold port 2 back | D, 25.2 ms: B2 of port 2 reaches the Lynx |
| `type_of_port1`: the decoder of port 2 gets the type of port 1 | G, 55.4 ms: up + down of port 2 at "3 btn C64" read as Select |
| `key_list_short`: the Pause key list one line short (Return never seen) | H, 55.4 ms: Return is not Pause again |

`run_m65pad.sh texts` checks that the text of each mutant occurs once in `mega65.vhd`.
`tb_lynx.sv +keys_only` (all keys of the matrix one by one, each pad bit of both ports, the
defaults and a remap): 0 errors.

### The benches of P4 step 1 again

- The 12 runs of `tb_lynx.sv` of P4 step 1 again (`p4b_lane_a/b/c.txt`, `xsim_lane.sh`, three
  lanes in new work folders `work_p4Ba/b/c`, 2026-12-13 21:12-22:43): **12 of 12 PASS**:
  `ss` 1,419 s, `h720` 1,438, `v720` 1,268, `nobuf_h` 1,315; `late_nobuf` 1,656, `late_buf2`
  1,431, `h576_r50` 984, `r50` 1,319; `nosync` 1,566, `p2def` 2,131, `p1exact` 826, `reject`
  832. The `reject` run also ran `+keys`: "80 keys one by one and 9 pad bits per port,
  defaults and a remap: 0 errors". Their 4 mutants (M1-M3, ML: the savestate bridge) were not
  run again: no file they change was touched.

- `tb_m65ss.vhd` (`run_m65ss.sh all`, the whole core with the pads in it): **END PASS**, 87
  checks, the same times as step 1 (a commit 1,173 us, a check 4,495 / 4,520 us), the slots
  after F as `states_tool.py` expects; 23 minutes. Its 19 mutants were not run again (no file
  they change was touched).

### Shell (QNICE emulator; `CORE/sim/run_shell_tests.sh`, logs in `CORE/sim/work/shell_logs`)

- `lynx_callbacks_test.py`: **PASS**, 93 checks (step 1: 90), 58 mutants killed (55): new are
  "Test the sticks" (the line cleared with `M2M$FORCE_MENU` (99, 0), then `PT_RUN`) and two
  other Controls groups that do nothing in `OSM_SEL_POST`; mutants `pad_test_line_kept`,
  `pad_test_not_run`, `pad_test_wrong_group`. The screen itself is a stub here (its own test
  below).
- `stick_test_test.py --mutants` (the copy of padkit's): **PASS**, 21 mutants killed.
- `menu_test.py`: `run` ALL TESTS PASSED; `verify` OK (`OPTM_SIZE` 326, 24 regions, 64
  `C_MENU_*` constants, the menu heap 4,806 of 4,996 words at the peak, headroom 190); `mutate`:
  **46 of 46 killed** after its 15 Lynx mutants moved to the new line numbers and heap sizes
  (they failed their setup on the old texts).
- `lynx_states_time_test.py`, `mount_reject_test.py`, `loadcopy_test.py`, `vdsector_test.py`
  (13 mutants), `vdwrite_test.py` (6): PASS. `strrom_test.py`: 1 of 4 fails, as before.
- `make_rom.sh`: Shell ROM 21,616 / 28,672 words, string ROM 8,175 / 16,384 characters.

### Elaboration and out-of-context synthesis

- `CORE/sim/elab_top.sh`: 132 files from `CORE-R6.xpr` (the three of padkit new); `xelab
  mega65_core` OK, 0 warnings; `xelab mega65_r6` static elaboration OK with the 1 known
  warning, then the known framework crash of xsim (as in P2 - P4 step 1).
- `CORE/sim/ooc_synth.tcl mega65_core` (`~/builds/lynx/p4b-ooc/mega65_core`): no critical
  warning, no latch. 10,589 LUT / 9,627 FF / 170 BRAM / 11 DSP (step 1: 10,255 / 9,162 / 170 /
  11): the decoders 48 LUT / 63 FF each, the register 100 LUT / 290 FF, `main` +31 LUT / +8 FF
  (`keyboard.vhd` with the mapping: 61 LUT / 28 FF). Core clock WNS 9.060 / WHS 0.029 ns,
  HyperRAM 5.960 / 0.157, QNICE 6.534 / 0.157: the same as step 1 (the worst paths are not in
  the new logic).


## Performance (step 2)

| What | P4B | P4 step 1 |
|---|---|---|
| A line of a stick (directions, fire) to the Lynx | 2 core clocks after the framework's debouncer | the same |
| A button on pin 9 or 5 to the Lynx (press or release) | 3.3 - 5 ms: the framework measures the pins every 515 us (`mouse_input.vhdl`: 515 steps of 50 QNICE clocks, the count in the second half), so a new value is there 0.26 - 1.03 ms after the change; then the decoder's next 1 ms tick and three more (a run of 4) | none |
| `HANDLE_IO` | +15 instructions (`PT_CORE_IO`) | |
| The test screen | one redraw of a port (5 buttons) 757 instructions; a turn of its loop without a change 64 (plus `HANDLE_IO` and the keyboard); both ports drawn 1,585; the test case "change" (open, 6 turns, one change, close) 11,670 | |
| Shell ROM | 21,616 / 28,672 words (+1,078: the screen 1,054, the hooks and `PT_LISTS` 24); 7,056 free | 20,538 |
| Shell RAM | +64 words (`stick_test_vars.asm`); `HEAP` 0x82D8 | 0x8298 |
| Menu heap | 4,996 words, peak 4,806 | 2,656, peak 2,466 |
| File browser heap | 25,212 words (RELEASE), 2,172 (without) | 27,552, 4,512 |
| Stack | 1,544 words (774 below the browser's 768) | 1,608 |


## Build (step 2)

- **`main-f5b2bee3`** (R6, from commit `f5b2bee`, clean tree, `~/builds/lynx/build.sh`; built
  2026-12-13 21:33-21:44: synthesis 7 minutes, implementation 4). Timing met at the first
  pass, no re-roll; no critical warning in synthesis or implementation, no latch, as in step 1.
  10 more synthesis warnings than step 1: unused upper address and data bits of
  `pad_register` (it decodes 3 address bits; the window repeats), the unused source clock of
  one `cdc_stable`, and 7 more "unconnected internal register ... trimmed" inside the
  framework's scaler (`ascal.vhd`, the same HDL and generics as before: bits that nothing
  reads, trimmed this time).

| | P4 step 1 `main-5225816d` | P4B `main-f5b2bee3` | change |
|---|---|---|---|
| BRAM tiles | 264 | 264 | 0 |
| DSP | 69 | 69 | 0 |
| FF | 21,909 | 23,255 | +1,346 |
| LUT | 26,238 | 26,877 | +639 |
| WHS | 0.036 | 0.052 | |
| WNS | 0.380 | 0.366 | |

  Per clock (WNS / WHS, ns; step 1 in brackets): core clock `main_clk` 0.757 / 0.052 (1.381 /
  0.053), QNICE 0.870 / 0.076 (0.862 / 0.036), HyperRAM `hr_clk` 1.152 / 0.055 (1.157 / 0.080),
  `hr_rwds` 0.463 / 0.247 (0.424 / 0.150), `clk` 1.750 / 0.127 (2.464 / 0.121), HDMI 2.150 /
  0.053 (2.623 / 0.039), audio 61.697 / 0.096 (61.105 / 0.044), SD card 28.341 / 0.075 (30.698
  / 0.049). The worst setup slack is still the HyperRAM read strobe into its clock (`hr_rwds ->
  hr_clk`, 0.366 ns; step 1 0.380), the worst hold the core clock (0.052 ns).

  The core clock lost 0.6 ns on a path that step 2 did not touch: inside the MiSTer core, the
  CPU's register bus (`imemorymux/RegBus_Din`) into the timer registers, 0 logic levels and
  14.1 ns of routing (a net with a large fan-out); step 1's worst (`isavestates/reset_out` into
  the maths unit, 13.7 ns of routing) was of the same kind: placement. Step 2's own logic: the
  worst setup path is in the QNICE clock, 3.337 ns (the read multiplexer of `pad_register` into
  the CPU's address bus, 10 levels), 5.188 ns into it (the QNICE reset), the worst hold 0.076 ns
  (its `cdc_stable`); no path of the decoders or of `keyboard.vhd` is among the worst of the
  core clock.

  Where the logic goes (hierarchical utilization of the two routed designs,
  `~/builds/lynx/p4b-compare/`): `mega65_core` +329 LUT / +465 FF: the two decoders 51 LUT /
  63 FF each, `pad_register` 65 / 290 (278 FF are its `cdc_stable`), `keyboard.vhd` 81 / 28
  (`main` +38 / +8: it was merged into `main` before), the lists and the gate in `mega65.vhd`
  +122 / +41. The framework +311 LUT / +881 FF: its crossing of the menu bits and the paddle
  values into the core clock (`i_qnice2main`, `xpm_cdc_array_single`, 5 FF per bit) +695 FF
  for 139 more bits in use (the 107 lines of the twelve lists and the four paddle values of 8
  bits); the paddle reader (`i_mouse_paddles`) +56 LUT / +192 FF (no core logic read the
  paddles in step 1, so Vivado removed it); the menu's config ROM (`shell_cfg`, 326 lines)
  +222 LUT. Out of context `mega65_core` gives the same +334 LUT / +465 FF (see "Tests").

## SD card (step 2)

`~/builds/lynx/main-f5b2bee3/sd/lynx/`:

- from the build: `lynxmega65-P4B.cfg` (326 bytes of `FF`, `make_config.sh auto`: the Shell
  writes the menu defaults into it at the first start) and `lynxtest.lnx` (the same as P4's);
- copied from `main-5225816d` (step 1): `lynxboot.img`, `games/` (94), `test/` (the five test
  files of P4), `states.sav` (four empty slots), `lynxmega65-P4.cfg` (147 bytes of `FF`, for
  test 9, which goes back to `main-5225816d` once);
- `README.txt` for P4B: the P4 README with the Controls menu, the stick types, the test screen,
  the keys and the unplugging rule added, and the keys line of the defaults.

Next to the bitstream: `states_tool.py` (as in step 1) and `xsim-logs/` (`shell/` the Shell test
outputs, `m65pad/` the run and the 8 mutants with their diffs, `m65ss/` the run, `tb_lynx/`
the lanes and +keys_only, `ooc/` the out-of-context reports and `elab_top.sh`, `impl-compare/`
the hierarchical utilization and the worst paths of both routed builds).

## Decisions to review (step 2)

1. **The gate of register 7** (not in the plan): the core gates each whole pad with the CSR bit
   of its port and with the test screen. Without it B2/B3 (pins 9/5, which the framework never
   gates) would reach the Lynx with the menu open. Cost: 15 instructions per `HANDLE_IO`.
2. **`OSM_SEL_POST`** for "Test the sticks", not `OSM_SEL_PRE` (see the Shell).
3. **Any key closes the test screen**; the footer says "Return: back to the menu" (letter keys
   never reach the Shell).
4. **Controls after Savestates**, and the blank line before "Close Menu" removed (the main menu
   keeps its height).
5. **`M2M/rom/tests/menu_test.py`**: its section for this core (the model of the menu, the
   `C_MENU_*` list, the 15 Lynx mutants of `mutate` moved to the new line numbers and heap
   sizes), as in P2, P3 and P4 step 1; the framework part is untouched. No other file of `M2M/`
   changed.
6. **`radio_hold`** for the lists (a list with no line set keeps its value), padkit `cbf1b0d`.
7. **P4B** for the settings file (see "Settings").

## Open points (step 2)

- **The stack.** 1,544 words, of which 768 are the browser's (`B_STACK_SIZE`) and 2 the
  browser's start: 774 below. While a callback of the menu draws the menu again (a help page,
  the stick test screen) `OPTM_RUN` and `OPTM_SHOW` hold 2 x 327 + 3 = 657 of them: 117 words
  for the rest (the calls from the main loop to the menu, `PT_RUN`, the inside of `OPTM_SHOW`).
  C64MEGA65 runs 340 lines in a stack of 1,599 (margin about 146) and works on hardware. An
  overflow would go into the end of the browser heap, which is not in use while the menu
  shows; not measured in the emulator.
- **The heap without RELEASE** is 2,172 words (4,512 before): a debug build's file browser has
  less room for long folders. The release build (RELEASE) is not affected (25,212).
- Not on hardware: everything of step 2.
- The 5-button types (`5 btn C64`): no device of Paolo's sends Select/Start that way (only a
  mouSTer could); tested in xsim only.


## Hardware test list for `main-f5b2bee3` (P4B)

```
scp -r 'nasone:builds/lynx/main-f5b2bee3/sd/lynx' /tmp/ && cp -rn /tmp/lynx/* /media/$USER/MEGA65FDISK/lynx/ && cp /tmp/lynx/README.txt /media/$USER/MEGA65FDISK/lynx/
scp 'nasone:builds/lynx/main-f5b2bee3/lynx-main-f5b2bee3-r6.bit' /tmp/ && m65 -q '/tmp/lynx-main-f5b2bee3-r6.bit'
```

`cp -rn` adds what the card lacks and overwrites nothing: `states.sav` keeps its states and
`lynxmega65-P4.cfg` (step 1) stays as it is; the new `lynxmega65-P4B.cfg` (326 bytes of `FF`)
makes this build start from the menu defaults. On a card without the P4 files it copies them
all, a blank `states.sav` included. The second `cp` puts the README of P4B on the card.

Adapters can be swapped with the power on (Paolo, 2026-12-11). On the test screen a pin shows
its count (255 = open) and its class; a button of a pin counts 3.3 - 5 ms after the press,
which nobody sees. "Port n" below means the port the adapter is in: each device once in port 1
and once in port 2.

1. **Start, Help and the menu.**
   a. The welcome screen says "Atari Lynx for MEGA65 P4B". Help page 1: "Controls (menu:
      Controls):" and "Joysticks: fire A, 2nd B"; page 3 unchanged.
   b. Main menu: "Controls" right after "Savestates"; "About & Help" now directly above "Close
      Menu" (the blank line between them is gone). The whole main menu fits the screen.
   c. Controls: "Port 1: 2 btn C64", "Port 2: 2 btn C64", "Fire: A", "B2: B", "B3: Option 1",
      "Select: Option 2", "Start: Pause", "Test the sticks", "Keys". Keys: "A: X", "B: Z",
      "Option 1: 1", "Option 2: 2", "Pause: Return". Each list opens with its headline (e.g.
      "Port 1 stick type", "Stick button 2 (B2)", "Key for A"), Run/Stop leaves it.
2. **The keyboard at the defaults** (California Games): cursor keys, X = A, Z = B, 1 and 2 =
   Option 1 and 2, Return = Pause, Tab = fast-forward: as in step 1.
3. **Devices at the defaults ("2 btn C64")**, each first on the test screen (Controls, "Test the
   sticks"), then in a game:
   a. **Sega pad adapter** (OpenC64MegaDrivePadAdapter, J4 on C64, the Sega 3-button pad): at
      rest pin 9 "255 open", pin 5 "255 open". B = [Fire] A, C = [B2] B in reverse, pin 9 near
      0 "pulled up" while C is held. In the game B (pad) = A (Lynx), C (pad) = B (Lynx). A and
      Start of the pad never reach the MEGA65 (the adapter).
   b. **HID2AMI + F500** (F500 on DIN, the HID2AMI DIP in C64 mode: SW1 OFF, SW2 ON): T1, T4,
      B3, B4 = [Fire] A; T3, B1 = [B2] B (pin 9 "pulled up" while held, its count near 50:
      JOYMON read 49-50; "255 open" released); T2 = up, B2 = down. Pin 5 shows "pulled up" all
      the time, its count near 0 (JOYMON read 0: the HID2AMI drives it in C64 mode; "2 btn C64"
      does not read it). In the game: T1 = A, T3 = B.
   c. **USB4AMI + 8BitDo** (stick on S or X, USB4AMI in C64 mode, blue LED): the bottom-row 1st
      button = [Fire] A, the directions; no other button. Pin 9 "255 open"; pin 5 "pulled up",
      its count near 37 (JOYMON read 36-38; "2 btn C64" does not read it).
   d. **A plain 1-button stick**: directions, [Fire] A; pins "255 open".
   e. Two devices at once, one per port: both drive the Lynx (the same mapping).
4. **Wrong settings.**
   a. The HID2AMI (C64 mode) with its port at "3 btn C64": the screen shows [B3] "ignored" (pin
      5 never at rest); in the game the stick gives no Option 1, and B2 (T3) still works. The
      same with the USB4AMI (C64 mode). Back to "2 btn C64": no "ignored", B3 not shown.
   b. The Sega adapter (J4 C64) with its port at "2 btn Amiga": [B2] "ignored" at first (pin 9
      never seen pulled up, the Amiga rest). Press C once and let go: from then on B2 shows
      pressed whenever C is NOT held (the wrong convention, visible on the screen). Back to "2
      btn C64": normal again (B2 "ignored" for a moment is fine).
5. **Unplugging in Amiga style.** The HID2AMI in Amiga mode (SW1 OFF, SW2 OFF) with its port at
   "2 btn Amiga": at rest pin 9 "pulled up", its count near 50 (JOYMON read 49-50); T3 and B1 =
   [B2] B (pin 9 "255 open" while held).
   Unplug the adapter: [B2] shows pressed (pin 9 open) and the game sees B held: known and
   wanted (padkit README). Plug it in again: released.
6. **The test screen.**
   - Both ports one under the other, each with its type and only its buttons; the name after
     each button follows the lists (set Fire to Pause: the screen says Pause).
   - A pressed direction or button in reverse; the counts change at once.
   - Any key the Shell knows closes it (cursor keys, Return, Space, Run/Stop, Help): back in the
     Controls submenu, "Test the sticks" not marked. The sticks do not close it.
   - Menu "Pause when menu open" off, a game running behind the menu: while the test screen is
     open the game does not react to the sticks; with the menu open (no test screen), B2 held
     on a "2 btn C64" port does not reach the game either (the core's gate).
7. **The lists.** Fire = Pause, B2 = Nothing, B3 = A (port at "3 btn C64" with a device that
   has a pin-5 button, if any), Select = B, Start = Option 1: in the game the stick's fire
   pauses, its B2 does nothing. Back to the defaults.
8. **Remapped keys.** Keys: A = Space, B = Q, Pause = S. In the game Space = A, Q = B, S =
   Pause; X, Z and Return do nothing. Back to the defaults: X, Z, Return again.
9. **Settings.** First start of this build: the defaults (the new `lynxmega65-P4B.cfg`). Change
   Port 1 to "3 btn C64", Fire to B and Key A to Space, close the menu (the settings are saved
   then), power cycle: all three kept. Then `m65 -q` of `main-5225816d` (P4 step 1): its own
   settings, no Controls menu; back to this build: the P4B settings again.
10. **Savestates of step 1** (short): F9 "Saved to slot n", LED yellow, then off; power cycle;
    F13 "Loaded slot n". F11 slots, "States file:" line as in step 1.
11. **Regression** (short): `lynxtest.lnx` one solid green block; Klax in Vert upright;
    California Games at 720p 60 Hz smooth.

### Results on hardware (Paolo, 2026-12-14)

| Test | Result |
|---|---|
| 1. Start, Help and the menu | **PASSED**, except the stray "s" after one-letter names ("Fire: As", "B2: Bs"; the Keys lines the same): the menu draws `%s` first and prints the name over it without blanking the rest. Fixed in the next build (a trailing space on each one-letter name). |
| 2. The keyboard at the defaults | **PASSED** |
| 3 - 5 | blocked by the bug of 6 |
| 6. The test screen | **FAILED**: both ports "1 button", only Fire, no pin values, nothing reacts (photo `~/builds/lynx/hw-photos/IMG_2518.jpeg`); the Sega pad adapter does nothing in a game either, in port 1 or 2. Cause: `PT_REGS`, `PT_VRAM_C`, `PT_VRAM_A` assembled as 0xFFFF (qasm and `.EQU M2M$RAMROM_DATA`), see the next section. |
| 7 | blocked by the bug of 6 |
| 8. Remapped keys | **PASSED** in a game (A = Space, B = Q, Pause = S, then back to X, Z, Return) |
| 9. Settings | **PASSED**: the defaults at the first start, three changes kept over a power cycle, P4 step 1 with its own settings, then back to the P4B settings |
| 10. Savestates of step 1 | **PASSED**: F9 save, power cycle, F13 load, F11 slots, the "States file:" line. The first hardware run of the SD savestates; the full step-1 list ("Hardware test list" of step 1, this file) has still not been run. |
| 11. Regression | **PASSED**: `lynxtest.lnx`, Klax in Vert, California Games at 720p 60 Hz |

Tally: PASS 1 (apart from the stray "s"), 2, 8 (in a game), 9, 10, 11; FAIL 6 (the sticks dead on the
test screen and in a game: the 0xFFFF `.EQU` bug); blocked by the same bug: 3, 4, 5, 7.

# P4 step 2, second build (P4C): the 0xFFFF fix, the stray "s", the menu of P4C, the KEYS block

Paolo's first hardware look at `main-f5b2bee3` (2026-12-14, photo `~/builds/lynx/hw-photos/
IMG_2518.jpeg`): the stick test screen shows both ports as "1 button", only Fire, no pin values,
and nothing reacts; the Sega pad does nothing in a game either. The menu shows "Fire: As",
"B2: Bs" (and in Keys "A: Xs", ...). Paolo's decisions the same day: fix both, and add the keys
to the test screen (a KEYS block: "[key] then the Lynx button", the cursor keys as its d-pad;
only Run/Stop and Help close the screen), then one build. Later the same day (after the M3
commit) a new menu for this build: "Controls" a headline of the main menu over the submenus
Sticks and Keys, each with a Default line, folds so that the main menu has 28 lines, and the
stage P4C (its own settings file); see the row (P4C) below.

**The cause of the dead sticks:** qasm assembles an `.EQU` whose value is a symbol as 0xFFFF,
without a warning or an error. `PT_REGS`, `PT_VRAM_C` and `PT_VRAM_A` of `stick_test.asm` were
`.EQU M2M$RAMROM_DATA`, so the screen read the register at 0xFFFF + n (the Shell ROM: the type
word gave "1 button"; the words never differed from the 0xFFFF the screen starts from, so
nothing was drawn) and drew into the ROM (writes there are ignored), and `PT_CORE_IO` wrote the
joystick bits to 0x0006 (ROM) instead of register 7, so `main_pad_joyN_on` stayed 0 and the core
never let a stick through. The emulator test had replaced exactly those three lines with its
own addresses; the VHDL benches drive the register directly. Nothing was harmed (QNICE ignores
writes below 0x8000, and nothing answers at 0xFFFF).

## State

| Commit | What |
|---|---|
| `622e601` | padkit `b9849e1`: the three windows as `0x7000`; `stick_test_test.py` checks the source (no `.EQU` of a symbol, the framework's `M2M$RAMROM_DATA`, the real source assembled to 0x7000). New `CORE/m2m-rom/check_rom.sh`, run by `make_rom.sh` (so by every build): no `.EQU` of a symbol in the core's `.asm`, no name 0xFFFF in the EQU-list of `m2m-rom.lis` but `CRTROM_CSR_4KWIN` and `LYNX_FLT_SAME`. New `tests/rom_listing_test.py` (in `run_shell_tests.sh`): runs `make_rom.sh`, checks `PT_REGS`/`PT_VRAM_C`/`PT_VRAM_A` = 0x7000 and `PT_DEVICE` = `C_DEV_LYNX_PAD`, and feeds `check_rom.sh` made-up bad input. Shell ROM unchanged: 21,616 of 28,672 words. |
| `6ef1e0d` | the stray "s": a trailing space on the 65 one-letter names of the Controls lists (`" A "`, `" Z "`; 10 in the button lists, 55 in the Keys lists), the callback drops leading spaces only. `menu_test.py`: the Lynx model follows, and a new rule (`percent_s_label_errors`) rejects a label of one character under a `%s` opener, with 3 new mutants (49 of 49 killed). `OPTM_ITEMS` 65 characters longer (2,843): `MENU_HEAP_SIZE` 4,996 to 5,061 words to keep its 190 words of headroom, the file browser heap 65 words less (`HEAP_SIZE` 25,147; without RELEASE 2,107); the stack does not change. `OPTM_SIZE` stays 326, `CORE_VERSION` P4B. Shell ROM unchanged. |
| `85cb8fb` | M3, the keys path. padkit `1c17757`: `pad_register.vhd` decodes 4 address bits (16 words; with 3 bits a write to word 8 was a write to word 0, test on); word 8 = the keys word, through a `cdc_stable` of its own (the counts of the pins change all the time and would hold the keys back in the shared one); words 9-15 read 0. `keyboard.vhd`: the keys word in the bits of `pad_pkg` (the cursor keys in `PAD_UP`..`PAD_RIGHT`, the keys of A, B, Option 1, Option 2 and Pause from the Keys lists in `PAD_FIRE`..`PAD_START`) for register 8, and while `test_on` (register 0) is 1 none of its keys reach the Lynx (the d-pad, the five buttons and Tab; the sticks were held back already, by `mega65.vhd`). `main.vhd` and `mega65.vhd` carry `test_on` in and the word out; `tb_lynx.sv` ties the two new ports of `main.vhd` (no test screen). padkit: `tb_pad_register` 64 checks (was 37), END PASS; `register_mutants.sh` 13 of 13 killed (was 8); out of context 79 LUT / 328 FF (was 65 / 292), WNS 13.613 ns. `tb_m65pad`: 192 checks (was 141), END PASS: register 8 is 0 at the start; on the test screen each of the 9 keys gives its bit in register 8 and nothing at the Lynx, Tab and Space neither, X + cursor up 0x0011; after the screen X is A again; the remapped keys of G in register 8 too. Mutants (`run_m65pad.sh mutants`): 13 of 13 caught (was 8), the 5 new ones in D at 25.2 ms: `keys_reach_lynx` (the keys not held back on the screen: X reaches the Lynx), `tab_not_held` (Tab reaches it), `test_on_not_to_main` (`test_on` not wired to `main.vhd`: X reaches it), `keys_word_gated` (the word gated by `test_on` too: register 8 reads 0), `keys_word_shifted` (the word one bit up: X gives 0x0020). |
| (P4C) | the menu of P4C (Paolo, 2026-12-14). The main menu has 28 lines: Cartridge, Savestates; Orientation, Double size, Flickerblend, Buffer video, Sync core to 60 Hz, FPS overlay, Fast forward, Pause when menu open, Volume; the headline "Controls" (as Display Settings) over the submenus Sticks (Port 1, Port 2, Fire, B2, B3, Select, Start, Test the sticks, Default sticks) and Keys (A, B, Option 1, Option 2, Pause, Default keys); Display Settings: HDMI, VGA, OSM; About & Help, Close Menu. Folded: Fast forward sound and CPU/GPU turbo into Fast forward, Audio improvements into Volume, HDMI: Zoom-in into HDMI, each toggle after the radio list of its submenu, so the `%s` shows the radio entry (`menu_test.py` checks it with every other line on). `config.vhd`: `OPTM_SIZE` 333 (was 326), `OPTM_ITEMS` 2903 characters (was 2843), `OPTM_G_DEF_STICKS` 39, `OPTM_G_DEF_KEYS` 40, `CORE_VERSION` "P4C" (so `lynxmega65-P4C.cfg`; the P4B file stays as it is), Help page 1 "Controls (menu: Sticks, Keys)"; `mega65.vhd`: every `C_MENU_*` at its new line, `C_MENU_DEF_STICKS` 174, `C_MENU_DEF_KEYS` 271. **Default sticks / Default keys** (`m2m-rom.asm`, `OSM_SEL_POST`): the line is cleared (`M2M$FORCE_MENU`), then `LYNX_DEFAULTS` walks a table of lists (sticks: `LYNX_DEF_TYPES` + `PT_LISTS`, both types and the five button lists; keys: `PT_KEYLISTS`), finds each default in the STDSEL flags of `config.vhd` (window `M2M$CFG_OPTM_STDSEL` of the config device) and selects it with `M2M$FORCE_MENU`, skipping a list that is at its default already (`OPTM_SET` of a selected radio line goes FATAL), then `OPTM_SHOW` draws the menu again; the menu stays open, the core takes the lists through `radio_hold`, the settings file is written when the menu closes. Heap: `MENU_HEAP_SIZE` 5149 (was 5061: budget 1 = 22 + 2903 + 4 x 333 = 4257, peak 4959, 190 of headroom), the heap total 30194 (was 30208), so the file browser heap 25045 (was 25147) and the stack 1558 words: while a callback draws the menu again OPTM_RUN and OPTM_SHOW hold 2 x 334 + 3 = 671, 117 words stay free below `B_STACK_SIZE`, as in P4B (`rom_listing_test.py` now computes this from the listing and fails under 100). Shell ROM 21,721 of 28,672 words (was 21,616: +105, the two actions). Instructions with the stubs of the Shell (`lynx_callbacks_test.py`): Default sticks 608 (all at the default) to 769 (7 lists set), Default keys 983 to 1098 (5 lists set). Tests: `menu_test.py` verify/run OK (28 lines in the main menu, a `%s` never shows a toggle, with a self-test), mutate 49 of 49 killed (the heap mutants at the new numbers); `lynx_callbacks_test.py` PASS, 71 mutants killed (13 new: the line kept, no redraw, the keys from the stick lists, the types missing, a list less, the groups swapped, the wrong window or device, a list set again or set off, only the first list, the end of a list ignored, the device not restored); `tb_m65pad` END PASS, 192 checks, with its menu lines moved to P4C; the whole Shell suite as before (strrom 1 of 4, known). |
| (M4) | the KEYS block. padkit `8c6ef6b` (`shell/stick_test.asm`, `stick_test_vars.asm`, `stick_test_test.py`, copied to `CORE/m2m-rom` and `CORE/m2m-rom/tests`): on an OSM of 30 rows or more (the Lynx) a core with keys gets a KEYS block under port 2 (rows 21-26, the footer moves to row 28): the cursor keys as its d-pad, then a box per Lynx button, "[key] button" (the selected entry of the button's Keys list, at most 6 characters, and the name from `PT_KEYBTNS`), reversed while register 8 says the key is pressed; the SMS's 32 x 24 shows no block, the stick blocks are as before, Tab is not shown. Only Run/Stop and Help close the screen (footer "Run/Stop: back to the menu"); every other key is ignored. With the block the keyboard bit of the CSR goes on with the joystick bits. The order: the test on, then the CSR bits (and `PT_CORE_IO`); at the end the CSR as before (all three bits from `PT_CSRSAVE`, `PT_CORE_IO`), then `_PT_SETTLE` waits for three ticks of `IO$CYC_MID` (2.6 to 3.9 ms at 50 MHz; the framework releases a held key for the core only when its 1 kHz scan reaches that key, so without the wait a key still held at Run/Stop could reach the Lynx for up to 1 ms; at most 65535 turns, so it cannot hang), then the test off. `_PT_KSTATIC` and `_PT_KDRAW` take the first row of the block in R8 (for the second page that SMS and PCE will get); padkit's README documents what a core supplies (`PT_KEYLISTS`, `PT_KEYBTNS`, register 8) and the order. `m2m-rom.asm`: `PT_KEYBTNS` (A, B, Option 1, Option 2, Pause), `PT_KEYLISTS` was there for Default keys. Numbers: Shell ROM 22,007 of 28,672 words (P4C menu 21,721: +286; `stick_test.asm` 1,313 words, was 1,054), 6,665 free; RAM +2 words (`PT_KROW`, the keys in `PT_LAST`; `HEAP` 0x82D8 -> 0x82DA), the stack 1,556 words, 115 free while a menu callback draws the menu again (was 117; `rom_listing_test.py` wants 100). Instructions (emulator, with the stubs of the Shell): a redraw of a port 793 (was 757: the shared `_PT_ATTRS`/`_PT_ROWADDR`), a turn of the loop without a change 67 (was 64), 72 with the KEYS block, a redraw of the keys 472 (a poll with only the keys changed 542), the opening of the block 10,870 in the testbed's short menu (on the Lynx the selected keys sit at lines 184-267 of `OPTM_ITEMS`, 1,689 to 2,195 characters in, and `_PT_LABEL` walks them at 4 instructions a character: about 42,000 instructions more, estimated, once at the opening; the stick names of P4B cost 38,000 the same way), the whole screen without the wait 12,256 (32 x 24; was 11,670) and 26,640 (40 x 30 with the block). Tests: `stick_test_test.py` 175 checks (the block on 40 x 30, none on 32 x 24, the block from row 3, the OSM moved; the exit keys after all the others; the keyboard bit; hooks at `PT_CORE_IO` and `_PT_SETTLE` log the state, plus the source order of `PT_RUN`; the CSR numbers against `sysdef.asm`), 48 mutants (21 before, 27 new), all killed, in padkit and in the Lynx copy; `lynx_callbacks_test.py`: `PT_KEYBTNS` names the buttons as the Keys submenu does (PASS, 71 mutants killed); the whole Shell suite (`run_shell_tests.sh`) as before (strrom 1 of 4, known). |
| (M5) | `6512826` and the next commit: the build **`main-38ad7161`** of `38ad716` (R6, see "Build (P4C)"): timing met at the first pass, WNS 0.356 ns / WHS 0.051 ns, LUT 26,929 (+52 on P4B), FF 23,310 (+55), the core clock 1.188 ns of slack (P4B 0.757), QNICE 0.596 (0.870); the SD folder ("SD card (P4C)"); the benches ("Benches (P4C)": the 12 `tb_lynx` runs after a fix of the bench, `tb_m65ss` END PASS); the hardware test list ("Hardware test list for `main-38ad7161`"). Nothing on hardware. |


## Benches (P4C)

- **`tb_lynx.sv`**, the 12 runs of P4B again on `38ad716` (`p4c_lane_a/b/c.txt`, three lanes in
  new work folders `work_p4Ca/b/c`, 2026-12-14 12:33-14:03, beside the build and `tb_m65ss`):
  11 PASS: `ss` 1,421 s, `h720` 1,337, `v720` 1,286, `nobuf_h` 1,343; `late_nobuf` 1,570,
  `late_buf2` 1,385, `h576_r50` 1,002, `r50` 1,357; `nosync` 1,522, `p2def` 2,081, `p1exact` 853.
  **`reject` FAILED, 2 errors, both in its `+keys` part**: "key 65 (Tab): joy x000000000,
  expected 1000000000", once with the default lists, once with the remap. The cause is the
  bench, not the core: the `+keys` check has a second `keyboard.vhd` of its own (`kt`), and M3
  gave `keyboard.vhd` the ports `test_on_i` and `keys_o` but tied them only at the `main.vhd`
  of the bench, so `test_on_i` of `kt` stayed undriven and Tab (`not key_pressed_n(m65_tab) and
  not test_on_i`) gave X; the other keys pass an undriven `test_on_i` (an `if` takes X as
  false). In the core `main.vhd` drives the port from `mega65.vhd` (`tb_m65pad`: every key with
  the test on and off). Fix: `tb_lynx.sv` ties `test_on_i` of `kt` to 0 (`keys_o` open, as for
  `main.vhd`); `reject` again in a new work folder (`p4c_lane_d.txt`, `work_p4Cd`):
  **PASS** (937 s; "keys: 80 keys one by one and 9 pad bits per port, defaults and a remap: 0
  errors", the reject checks as before). So all 12 runs pass on `38ad716` with the fixed bench.
- **`tb_m65ss.vhd`** (`run_m65ss.sh all`, work folder `work_p4C_m65ss`): **END PASS**, 87
  checks, 1,318 s; its output is the same as P4B's line by line (the commits 1,173 us, the
  checks 4,495 us, the slots after F as `states_tool.py` expects). Its 19 mutants were not run
  again (no file they change was touched).
- **`tb_m65pad.vhd`**: END PASS on the menu of P4C (row (P4C) above, 192 checks); no VHDL
  changed after it (M4 is Shell code only).
- **Shell**: `run_shell_tests.sh` on `38ad716` (row (M4) above): every test passes but strrom
  (1 of 4, known); padkit `stick_test_test.py` 175 checks and 48 of 48 mutants, in padkit and
  in the Lynx copy.

## Performance (P4C)

| What | P4C `main-38ad7161` | P4B `main-f5b2bee3` |
|---|---|---|
| `HANDLE_IO` | +15 instructions (`PT_CORE_IO`) | the same |
| The test screen (emulator, stubs of the Shell) | a redraw of a port (5 buttons) 793; a turn of its loop without a change 67, with the KEYS block 72 (plus `HANDLE_IO` and the keyboard); the KEYS block: drawn at the opening 10,870 (testbed menu; on the Lynx about 42,000 more for the walk to the labels, estimated), a redraw of the keys 472, a poll with only the keys changed 542; the case "change" (32 x 24: open, 6 turns, one change, close, without the wait) 12,256; the same on 40 x 30 with the block 26,640; the wait at the end: 3 ticks of `IO$CYC_MID`, 2.6 - 3.9 ms | 757; 64; no KEYS block; 11,670; no wait |
| Shell ROM | 22,007 / 28,672 words (+391: the menu of P4C +105, the KEYS block +286), 6,665 free | 21,616, 7,056 free |
| Shell RAM | +66 words (`stick_test_vars.asm`, was 64); `HEAP` 0x82DA | 0x82D8 |
| Menu heap | 5,149 words, peak 4,959 (333 lines) | 4,996, peak 4,806 (326 lines) |
| File browser heap | 25,045 words (RELEASE), 2,019 (without) | 25,212, 2,172 |
| Stack | 1,556 words; 115 free while a menu callback draws the menu again | 1,544; 117 |

## Build (P4C)

- **`main-38ad7161`** (R6, from commit `38ad716`, clean tree, `~/builds/lynx/build.sh`; built
  2026-12-14 12:34-12:43: synthesis 5 minutes, implementation 4, while the three `tb_lynx`
  lanes and `tb_m65ss` compiled and ran beside it). Timing met at the first pass, no re-roll.
  The same warnings as P4B: 380 in synthesis, 24 in implementation, no critical warning, no
  latch.

| | P4B `main-f5b2bee3` | P4C `main-38ad7161` | change |
|---|---|---|---|
| BRAM tiles | 264 | 264 | 0 |
| DSP | 69 | 69 | 0 |
| FF | 23,255 | 23,310 | +55 |
| LUT | 26,877 | 26,929 | +52 |
| WHS | 0.052 | 0.051 | |
| WNS | 0.366 | 0.356 | |

  Per clock (WNS / WHS, ns; P4B in brackets): core clock `main_clk` 1.188 / 0.051 (0.757 /
  0.052), QNICE 0.596 / 0.060 (0.870 / 0.076), HyperRAM `hr_clk` 0.751 / 0.070 (1.152 / 0.055),
  `hr_rwds` 0.436 / 0.101 (0.463 / 0.247), `clk` 1.806 / 0.109 (1.750 / 0.127), HDMI 2.128 /
  0.063 (2.150 / 0.053), audio 62.626 / 0.073 (61.697 / 0.096), SD card 30.209 / 0.060 (28.341
  / 0.075). The worst setup slack is still the HyperRAM read strobe into its clock (`hr_rwds ->
  hr_clk`, 0.356 ns), the worst hold the core clock (0.051 ns). The core clock gained 0.43 ns.
  The QNICE clock lost 0.27 ns: its worst path is now the framework's read multiplexer from the
  4K window register (`reg_ramrom_4kwin_reg`) through the device data into the CPU's address
  register (12 levels, 78 % routing; the flattened names do not show which device's data is on
  it); P4B's worst, the file browser's name RAM into the CPU (0.870), is now 0.630. On the
  QNICE read side P4C adds only the bigger menu (`shell_cfg`: 7 more lines, 60 more
  characters) and the 4th address bit of `pad_register` (M3); the rest of P4C is Shell code.

## SD card (P4C)

`~/builds/lynx/main-38ad7161/sd/lynx/`:

- from the build: `lynxmega65-P4C.cfg` (333 bytes of `FF`, `make_config.sh auto`: the Shell
  writes the menu defaults into it at the first start) and `lynxtest.lnx` (the same as P4's);
- copied from `main-f5b2bee3` (P4B): `lynxboot.img`, `games/` (94), `test/` (the five test
  files of P4), `states.sav` (four empty slots), `lynxmega65-P4.cfg` and `lynxmega65-P4B.cfg`
  (blank; `cp -rn` keeps the ones on the card, for test 9, which goes back to `main-f5b2bee3`);
- `README.txt` for P4C: the P4B README with the menu of P4C (Controls, Sticks, Keys, the
  folded lines), the KEYS block, Run/Stop and Help, Default sticks and Default keys, and the
  three settings files.

Next to the bitstream: `states_tool.py` (as in step 1) and `xsim-logs/` (`shell/` the Shell
test outputs, `padkit/` the padkit test of the screen, `m65ss/` the run, `tb_lynx/` the lanes).


## Decisions to review (P4C)

1. **The wait before the test goes off** (not in the brief, which says only "CSR restored first,
   test off last"): with its CSR bit off the framework reports a key as released only when its
   1 kHz scan reaches that key, and `keyboard.vhd` keeps the last state it got; so a key still
   held at Run/Stop would reach the Lynx for up to 1 ms if the test went off at once.
   `_PT_SETTLE` waits for three ticks of `IO$CYC_MID` (2.6 to 3.9 ms; at most 65,535 turns, so
   a stopped counter cannot hang the Shell). The same wait without the KEYS block (SMS): it
   costs nothing visible.
2. **The keyboard bit only with the KEYS block**: a core without keys, or an OSM under 30 rows
   (SMS), never touches it; the CSR save and restore always covers all three bits.
3. **The interface for cores**: every core that takes this padkit defines `PT_KEYLISTS` (five
   pairs, all 0 for a core without keys) and `PT_KEYBTNS` (five names, 0 for none), or the
   Shell does not assemble; padkit README, "What the core supplies".
4. **A key name is cut at 6 characters** (the box); every key of the Lynx lists fits ("Return",
   "Space").
5. **The heap total stays 30,194 words**: the two new variables leave 115 words of stack free
   while a menu callback draws the menu again (P4B and the P4C menu: 117; the check wants 100).
6. **`lynx_callbacks_test.py`** checks that the names of `PT_KEYBTNS` are those of the Keys
   submenu (A, B, Option 1, Option 2, Pause).

## Open points (P4C)

- Not on hardware: everything of P4C (the fix of the dead sticks included). **All 12 tests
  passed on hardware on 2026-12-14**, see "Results on hardware (P4C)" at the end of this file.
- The opening of the KEYS block on the Lynx is estimated (about 42,000 instructions more than
  in the testbed, for the walk to the labels), not measured; the wait is measured in the
  emulator only (its counter counts instructions there, cycles on hardware).
- The KEYS block needs 30 rows: the SMS (32 x 24) and the PC Engine get it on a second page
  that F1 switches, to be added to padkit by a later agent (`_PT_KSTATIC`/`_PT_KDRAW` take the
  first row in R8 for that).
- `strrom_test.py` 1 of 4 checks, as since P2 (it pins names of the C64 core).
- M3 did not run the `tb_lynx` lanes: the bench gap of the `+keys` instance showed only now
  (see "Benches (P4C)"); the fix is in the bench only, the bitstream is unaffected.

## Hardware test list for `main-38ad7161` (P4C)

```
scp -r 'nasone:builds/lynx/main-38ad7161/sd/lynx' /tmp/ && cp -rn /tmp/lynx/* /media/$USER/MEGA65FDISK/lynx/ && cp /tmp/lynx/README.txt /media/$USER/MEGA65FDISK/lynx/
scp 'nasone:builds/lynx/main-38ad7161/lynx-main-38ad7161-r6.bit' /tmp/ && m65 -q '/tmp/lynx-main-38ad7161-r6.bit'
```

`cp -rn` adds what the card lacks and overwrites nothing: `states.sav` keeps its states,
`lynxmega65-P4.cfg` and `lynxmega65-P4B.cfg` stay as they are; the new `lynxmega65-P4C.cfg`
(333 bytes of `FF`) makes this build start from the menu defaults. The second `cp` puts the
README of P4C on the card. (If `/tmp/lynx` of an older build is still on the desktop, remove it
first: `scp` merges into it.)

The list is the one of `main-f5b2bee3` with tests 1, 6, 8 and 9 rewritten and test 12 new;
3, 4, 5 and 7 are as before (they were blocked by the dead sticks). Menu paths: the Controls
lines are now in the submenus **Sticks** and **Keys** under the headline "Controls" of the main
menu. Adapters can be swapped with the power on. "Port n" below means the port the adapter is
in: each device once in port 1 and once in port 2.

1. **Start, Help and the menu.**
   a. The welcome screen says "Atari Lynx for MEGA65 P4C". Help page 1: "Controls (menu:
      Sticks, Keys):" and "Joysticks: fire A, 2nd B"; pages 2 and 3 unchanged.
   b. The main menu (28 lines, fits the screen): Cartridge, "Savestates: Slot 1"; "Orientation:
      Horz", Double size, "Flickerblend: Off", Buffer video, Sync core to 60 Hz, FPS overlay,
      "Fast forward: 400%", Pause when menu open, "Volume: 100%"; the headline "Controls" (drawn
      like "Display Settings"), Sticks, Keys; "Display Settings", "HDMI: 16:9 720p 60 Hz",
      "VGA: Standard", "OSM: 100%"; About & Help, Close Menu.
   c. **No stray "s"**: Sticks shows "Port 1: 2 btn C64", "Port 2: 2 btn C64", "Fire: A",
      "B2: B", "B3: Option 1", "Select: Option 2", "Start: Pause", "Test the sticks",
      "Default sticks", "Back to main menu"; Keys shows "A: X", "B: Z", "Option 1: 1",
      "Option 2: 2", "Pause: Return", "Default keys", "Back to main menu". Each list opens with
      its headline (e.g. "Port 1 stick type", "Stick button 2 (B2)", "Key for A"), Run/Stop
      leaves it. Set Fire to B, Key A to Z, Pause to Space: "Fire: B", "A: Z", "Pause: Space",
      no letter left over; back to A, X, Return.
   d. **The folded lines work where they live now.** Fast forward: the speeds, then "Fast
      forward sound" (on) and "CPU/GPU turbo" (off); Tab in California Games with the sound
      off: silent fast forward, on again: with sound. Volume: the levels, Stereo, "Audio
      improvements" (on). HDMI: the modes, "HDMI: DVI (no sound)", "HDMI: Zoom-in" (on by
      default; off and on again changes the size of the picture as in P4B), Filter. Whatever
      the toggles, the main menu line shows the speed, the volume and the mode ("Fast forward:
      400%", "Volume: 100%", "HDMI: 16:9 720p 60 Hz"), never the name of a toggle.
2. **The keyboard at the defaults** (California Games): cursor keys, X = A, Z = B, 1 and 2 =
   Option 1 and 2, Return = Pause, Tab = fast-forward: as in step 1.
3. **Devices at the defaults ("2 btn C64")**, each first on the test screen (Controls, Sticks,
   "Test the sticks"), then in a game:
   a. **Sega pad adapter** (OpenC64MegaDrivePadAdapter, J4 on C64, the Sega 3-button pad): at
      rest pin 9 "255 open", pin 5 "255 open". B = [Fire] A, C = [B2] B in reverse, pin 9 near
      0 "pulled up" while C is held. In the game B (pad) = A (Lynx), C (pad) = B (Lynx). A and
      Start of the pad never reach the MEGA65 (the adapter).
   b. **HID2AMI + F500** (F500 on DIN, the HID2AMI DIP in C64 mode: SW1 OFF, SW2 ON): T1, T4,
      B3, B4 = [Fire] A; T3, B1 = [B2] B (pin 9 "pulled up" while held, its count near 50:
      JOYMON read 49-50; "255 open" released); T2 = up, B2 = down. Pin 5 shows "pulled up" all
      the time, its count near 0 (JOYMON read 0: the HID2AMI drives it in C64 mode; "2 btn C64"
      does not read it). In the game: T1 = A, T3 = B.
   c. **USB4AMI + 8BitDo** (stick on S or X, USB4AMI in C64 mode, blue LED): the bottom-row 1st
      button = [Fire] A, the directions; no other button. Pin 9 "255 open"; pin 5 "pulled up",
      its count near 37 (JOYMON read 36-38; "2 btn C64" does not read it).
   d. **A plain 1-button stick**: directions, [Fire] A; pins "255 open".
   e. Two devices at once, one per port: both drive the Lynx (the same mapping).
4. **Wrong settings.**
   a. The HID2AMI (C64 mode) with its port at "3 btn C64": the screen shows [B3] "ignored" (pin
      5 never at rest); in the game the stick gives no Option 1, and B2 (T3) still works. The
      same with the USB4AMI (C64 mode). Back to "2 btn C64": no "ignored", B3 not shown.
   b. The Sega adapter (J4 C64) with its port at "2 btn Amiga": [B2] "ignored" at first (pin 9
      never seen pulled up, the Amiga rest). Press C once and let go: from then on B2 shows
      pressed whenever C is NOT held (the wrong convention, visible on the screen). Back to "2
      btn C64": normal again (B2 "ignored" for a moment is fine).
5. **Unplugging in Amiga style.** The HID2AMI in Amiga mode (SW1 OFF, SW2 OFF) with its port at
   "2 btn Amiga": at rest pin 9 "pulled up", its count near 50 (JOYMON read 49-50); T3 and B1 =
   [B2] B (pin 9 "255 open" while held).
   Unplug the adapter: [B2] shows pressed (pin 9 open) and the game sees B held: known and
   wanted (padkit README). Plug it in again: released.
6. **The test screen** (Controls, Sticks, "Test the sticks").
   a. Both ports one under the other, each with its type and only its buttons; the name after
      each button follows the lists (set Fire to Pause: the screen says Pause). A pressed
      direction or button in reverse; the counts change at once.
   b. **The KEYS block** under port 2: "KEYS", a d-pad (U, L, R, D), then "[X     ] A",
      "[Z     ] B", "[1     ] Option 1", "[2     ] Option 2", "[Return] Pause"; the footer
      "Run/Stop: back to the menu" at the bottom, just above the frame. Each cursor key turns
      its letter reverse, X, Z, 1, 2 and Return their boxes; two keys at once, both. Tab,
      Space, the other letters and the F keys change nothing on the screen. Right after opening
      the screen with Return, "[Return]" can show pressed for a moment (the key is still
      down): fine.
   c. **Only Run/Stop and Help close it**: back in the Sticks submenu, "Test the sticks" not
      marked, the menu stays open (also with Help). Return, Space, the cursor keys, F1, F3, F9,
      F11, F13 and the sticks do not close it (and F9/F13 save or load nothing).
   d. Menu "Pause when menu open" off, a game running behind the menu (California Games):
      while the test screen is open the game reacts neither to the sticks nor to the keys (the
      cursor keys, X, Z, Return does not pause, Tab does not fast-forward); with the menu open
      (no test screen), B2 held on a "2 btn C64" port does not reach the game either (the
      core's gate). After the screen and the menu are closed, keys and sticks work again.
7. **The lists.** Fire = Pause, B2 = Nothing, B3 = A (port at "3 btn C64" with a device that
   has a pin-5 button, if any), Select = B, Start = Option 1: in the game the stick's fire
   pauses, its B2 does nothing. Back to the defaults ("Default sticks", test 12, is fine).
8. **Remapped keys.** Keys: A = Space, B = Q, Pause = S. On the test screen the KEYS block says
   "[Space ] A", "[Q     ] B", "[S     ] Pause", and Space, Q and S light those boxes (X, Z and
   Return nothing). In the game Space = A, Q = B, S = Pause; X, Z and Return do nothing. Back
   to the defaults (by hand or "Default keys"): X, Z, Return again, on the screen too.
9. **Settings.** First start of this build: the defaults (the new `lynxmega65-P4C.cfg`). Change
   Port 1 to "3 btn C64", Fire to B, Key A to Space and Fast forward sound to off, close the
   menu (the settings are saved then), power cycle: all four kept. Then `m65 -q` of
   `main-f5b2bee3` (P4B): its own settings, as you left them in its test 9 (P4C does not touch
   `lynxmega65-P4B.cfg`); back to this build: the P4C settings again.
10. **Savestates of step 1** (short): F9 "Saved to slot n", LED yellow, then off; power cycle;
    F13 "Loaded slot n". F11 slots, "States file:" line as in step 1.
11. **Regression** (short): `lynxtest.lnx` one solid green block; Klax in Vert upright;
    California Games at 720p 60 Hz smooth.
12. **Default sticks and Default keys** (new).
    a. Sticks: Port 1 "3 btn C64", Port 2 "1 button", Fire B, Start Nothing, then "Default
       sticks": at once "Port 1: 2 btn C64", "Port 2: 2 btn C64", "Fire: A", "Start: Pause",
       the other lists as they were (at their defaults); the menu stays open, "Default
       sticks" is not marked; the Keys lines do not change. The test screen agrees, and so
       does a game.
    b. Keys: A Space, Option 2 Q, then "Default keys": at once "A: X", "Option 2: 2"; the
       Sticks lines do not change.
    c. Both again with everything at the default already: nothing changes, no error screen.
    d. Saved like a hand selection: set Port 1 "3 btn C64" and Key A Space, close the menu,
       power cycle (both kept); then "Default sticks" and "Default keys", close the menu, power
       cycle: "Port 1: 2 btn C64" and "A: X".

### Results on hardware (P4C, Paolo, 2026-12-14)

All 12 tests of `main-38ad7161` (R6) **PASSED**: 1 to 12, the stick tests 3, 4, 5 and 7 (blocked
in P4B by the dead sticks) included. P4C is the first hardware pass of padkit: the decoder of both
ports with the Sega pad adapter, the HID2AMI + F500 (C64 and Amiga mode) and the USB4AMI + 8BitDo,
the stick test screen with its KEYS block, the Sticks and Keys lists, Default sticks and Default
keys, and the P4C settings file. P4 step 2 (the sticks) is done.

- Test 4b: Paolo first read it as a failure: after the first press of C the pin 9 line says
  "open" while C is not held. The screen was right: the [B2] box is in reverse (B2 pressed), the
  wrong convention the test wants to see (in Amiga style "open" is the pressed state). The list
  said "B2 shows pressed" without naming the box; later lists name the box and say what "open"
  means in Amiga style (the SMS P3B list is reworded the same way).

Still open from step 1: its full hardware test list (savestates, "Hardware test list" of step 1
in this file) has not been run; test 10 of P4B and of P4C ran only its short form.
