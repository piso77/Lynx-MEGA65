# Lynx for MEGA65, P4 step 1 (savestates on the SD card)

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
