# Lynx for MEGA65, P2 (picture)

P2 as Paolo approved it on 2026-12-05: the HDMI picture fits the screen per orientation, the
output runs at exactly the HDMI rate without judder or tearing, the keys follow the common
rule of the console cores, and the Shell takes the rejected-file fix at this first rebuild.
P1 (its state, decisions and hardware results) is in `../p1/NOTES.md`.

## State (2026-12-05, end of the P2 agent run)

| Commit | What |
|---|---|
| `54dcf9c` | Shell: unload a CRT/ROM that the core rejected after loading (MSX-MEGA65 `f945f78`) |
| `3894696` | keys: X = A, Z = B, Return = Pause (`keyboard.vhd`, Help page, README) |
| `f879668` | picture: HDMI fit per orientation, genlocked canvas, Lynx held at the HDMI rate; the xsim bench |
| this one | the bench's frame tag program as BS93, these notes |

- Build `main-f8796683` (R6, from `f879668`; the later commit changes only notes and the
  bench): done, timing met, numbers in "Build" below.
- SD folder: `~/builds/lynx/main-f8796683/sd/lynx/` (see "SD card").
- Several xsim runs were still running at the end (see "xsim results": done / pending).

## Design

### HDMI fit per orientation (`CORE/vhdl/lynx_hdmi_fit.vhd`)

Method: the ascal output rectangle comes from the core, and the core tells ascal where the
Lynx picture is in its canvas (input window), as the M2M V2.1 HDMI fit that gbc4mega65
backported. Framework changes (marked "Lynx for MEGA65 (P2)"): `digital_pipeline.vhd` takes
`video_iwin_i` (ascal `iauto`/`himin..vimax`, bit 48 = use) and `hdmi_orect_i` (`hmin..vmax`,
bit 48 = use, else the old 4:3 placement), `av_pipeline.vhd`/`framework.vhd`/`top_mega65-r6.vhd`
route them and give the core the HDMI vsync (`xpm_cdc_single` into the core clock).

The rectangle is the largest of the Lynx shape (160 x 102 = 80:51; upright 51:80) on the
physical shape of the mode (its InfoFrame aspect; the "5:4" 576p mode as 5:4 with square
pixels), centred; on square-pixel screens an integer scale when it reaches 98 % of that.

| Mode | Landscape (Horz) | Portrait (Vert, Vert180) |
|---|---|---|
| 576p 4:3 | 720 x 490 at (0, 43) | 344 x 576 at (188, 0) |
| 576p 5:4 | 720 x 459 at (0, 58) | 367 x 576 at (176, 0) |
| 640 x 480 | 640 x 408 at (0, 36) (4x) | 306 x 480 at (167, 0) (3x) |
| 720 x 480 | 720 x 408 at (0, 36) | 344 x 480 at (188, 0) |
| 720p 50/60 | 1120 x 714 at (80, 3) (7x) | 459 x 720 at (410, 0) |
| 800 x 600 | 800 x 510 at (0, 45) (5x) | 383 x 600 at (208, 0) |

"HDMI: Zoom-in" switches it (on by default); off gives P1's 4:3 canvas picture.

**Double size** (`status[15]`): with Zoom-in on it changes nothing on HDMI (the input window
picks the Lynx picture out of the canvas in both modes, and both are scaled to the same
rectangle). It still matters for VGA and for HDMI with Zoom-in off, so it stays.

**VGA** shows the 320 x 240 canvas, scandoubled (640 x 480, 31.6 kHz), unchanged from P1 except
its frame rate: the canvas follows the HDMI frame (genlock), so VGA runs at 60 Hz in the 60 Hz
HDMI modes and at 50 Hz in the 50 Hz ones (576p, 720p 50 Hz; then about 316 x 2 lines). Horz +
Double size: 320 x 204 (fills the width); Horz single: 160 x 102 in the middle; Vert/Vert180:
102 x 160 upright in the middle.

### 60 Hz

| Option | What it does | Verdict |
|---|---|---|
| Buffer video (`status[5]`, upstream triple buffer) | the canvas shows the last complete Lynx frame | needed for the upright modes (they read the framebuffer column by column, so unbuffered they tear); alone it still drops or repeats a frame whenever the rates drift |
| Genlocked readout (new) | the canvas starts its frame 100 lines before the HDMI vsync (waits at its last line, natural frame 260 lines) | ascal's single buffer is never read across its write position: the canvas runs at the HDMI rate, tear-free in every mode |
| HDMI at the Lynx rate | retune the HDMI pixel clock to 59.90 Hz | rejected: framework MMCM surgery, some monitors dislike 59.90 Hz, and it cannot help the 75 Hz and 50 Hz games |
| Sync core to 60 Hz (`status[24]`, upstream) | pauses the Lynx at the end of its frame until the canvas passes a line | kept, but only inside a lock window (below) |

Chosen: genlocked canvas + "Sync core to 60 Hz" with a lock window + "Buffer video", the last
two on by default. The core clock is 64.1667 MHz (+0.26 %, `clk.vhd` VCO 962.5 MHz / 15), so a
59.90 Hz game runs at 60.05 Hz and the sync pauses it at the end of each frame until the canvas
passes line 240 (buffered; 120 unbuffered): exactly 60.000 Hz, one Lynx frame per HDMI frame.
The pause applies only while the Lynx's own frame time is at most the canvas frame time and at
least 1/64 shorter, so:

| Lynx rate | 60 Hz HDMI modes | 50 Hz HDMI modes |
|---|---|---|
| 50.13 Hz (some games) | free: every 5th HDMI frame repeats one | locked at 50.000 Hz: smooth |
| 59.90 Hz (cc65, most games) | locked at 60.000 Hz: smooth | free: one Lynx frame in 6 dropped |
| 74.99 Hz (boot ROM default) | free: one Lynx frame in 5 dropped | free: one in 3 dropped |
| fast-forward | free (never held back) | free |

With Buffer video on nothing tears in any case. Costs: the Lynx runs 0.26 % fast in all cases
(game speed and audio pitch, 4.5 cents); latency: buffered + locked the Lynx finishes its
frame just before canvas line 240 and the next canvas frame shows it, about 0.57 frame more
than unbuffered; the genlock puts the HDMI vsync 6.3 ms after the canvas frame start (P1: a
random phase, 8.3 ms on average), so HDMI adds no latency. HyperRAM: ascal keeps its single
buffer and the same 320 x 240 input, so the bandwidth does not change (the bench reports the
measured ascal traffic per run).

### Keys

| Key | Lynx |
|---|---|
| 1, 2 | Option 1, Option 2 |
| Cursor keys | D-pad |
| Return | Pause |
| Tab | fast forward (hold, or tap) |
| X, joystick fire | A |
| Z | B |

Left Shift, MEGA and Space are no longer used.

### Rejected-file fix

`54dcf9c` = `git -C ../MSX-MEGA65 format-patch -1 f945f78 --stdout -- M2M | git apply --index`.
This loader rejects a file after the Shell loaded it in one case only: a headerless file
(.lyx / .o not starting with "LY") of 524,289 to 524,352 bytes, which the Shell's own size
check (512 KB + 64) lets through and the loader's 512 KB limit for headerless files rejects
("File too big", error 1). `test/empty.lnx` and `test/too_big.lnx` are rejected by the Shell
before loading (the slot is left alone). After the error the Shell now calls `CRTROM_M_UNLD`
(status idle): this loader then zero-fills the 512 KB and reports size 0 (no cartridge), the
same path as Space on a loaded line (P1 hardware item, passed).

Shell ROM against P1 (`m2m-rom.lis` and `m2m-rom.rom` of the two builds): `END_OF_ROM` moves
from 0x4B9E (`main-4378ebd5`) to 0x4BAA (`main-f8796683`), so the fix costs 12 words; the
ROM image grows from 19,359 to 19,371 words of the 32,768 that QNICE addresses (13,397 left).
`block_rom.vhd` sizes the ROM to the file, and the build still uses 258.5 BRAM tiles, as P1.
The string ROM is the same size (16 K characters, a fixed image).

## xsim results

Done and passed:

- Keys (`run_sim.sh run +keys_only`): every MEGA65 key alone (0..79) and both fire buttons; each
  of the ten Lynx inputs only from its new key, Left Shift, MEGA and Space idle. 6 of 6 mutants
  of `keyboard.vhd` killed.
- HDMI fit (`CORE/sim/fit_test.sh`): the rectangle of all 7 modes x 2 orientations equals an
  independent computation in exact fractions (table above). 6 of 6 mutants killed (16:9 as 4:3,
  no 5:4 case, no integer snap, not centred, orientation swapped, truncation).
- Genlock (debug run, 720p 60 Hz): HDMI vsync every 16.667 ms; the canvas runs free (260 lines)
  until two vsyncs measured the period, waits once (422 lines), then starts 98..100 lines ahead
  of each vsync (frames of 262..265 lines).
- The BS93 frame tag program runs from the first frame (the cc65 cartridge version needs over
  100 ms of simulated time to start, so the bench uses the BS93 one).
- Shell: `menu_test.py run` and `verify` pass, `mutate`: all 46 mutants killed;
  `mount_reject_test.py` PASS (the unload after a parse error costs 711 instructions);
  `CORE/m2m-rom/tests/lynx_callbacks_test.py` PASS, 16 mutants killed. `strrom_test.py`: 1 of 4
  checks fails, as before the fix (it pins C64 names).

### The frame tag runs (verification run, 2026-12-05 evening)

`CORE/sim/run_sim.sh run <plusargs>`; logs in `~/builds/lynx/main-f8796683/xsim-logs/`
(`xsim_<run>.log`, mutants with their `.diff`). Frame tags: `frametag<rate>.o` (60 = 59.90 Hz,
50 = 50.13 Hz, 75 = 74.99 Hz). "canvas" and "HDMI": frames counted, torn / repeated / dropped.

| Run | Plusargs | Result |
|---|---|---|
| h720 | `+tags +run_ms=260 +expect_smooth +expect_locked` | PASS: canvas 11, HDMI 10, 0 / 0 / 0; 1120 x 714 at (80, 3), marker top-left; canvas start 98.16 .. 100.00 lines before the vsync; Lynx 60.000 Hz on HDMI, frame end 7636 .. 7716 us before the vsync (spread 80 us) |
| v720 | `+tags +run_ms=260 +orient=1 +expect_smooth +expect_locked` | PASS: as h720; 459 x 720 at (410, 0), marker top-right |
| v180_576 | `+tags +run_ms=260 +orient=2 +hdmi=576 +expect_drops` | PASS: 59.90 Hz game at 576p 50 Hz runs free: canvas 8, 1 dropped, 0 torn; 344 x 576 at (188, 0), marker bottom-left |
| r75 | `+tags +run_ms=260 +rate=75 +expect_drops` | PASS: 75 Hz game at 720p runs free: canvas 11 with 3 dropped, HDMI 10 with 2 dropped, 0 torn |
| h576_r50 | `+tags +run_ms=300 +hdmi=576 +rate=50 +expect_smooth +expect_locked` | PASS: 50 Hz game locked at 576p: canvas 10, HDMI 10, 0 / 0 / 0; 720 x 490 at (0, 43); Lynx 50.002 Hz, 49.999 Hz on HDMI; spread 102.9 us, step -65.6 .. 102.7 us (locked; the old 95 us rule would have failed it, see below) |
| p1exact | `+errors +eject +nohdmi +buffer=0 +sync=0` | PASS: the P1 settings: error paths, all 8 result bands green, audio square wave, eject |
| reject | `+tags +run_ms=200 +nohdmi +reject +keys` | PASS: keys 0 errors; canvas 7 tagged frames; the 524,289-byte headerless file: "File too big" (1), 262,145 words written, unload 262,144 zero words, picture stands still (4 frames), the cartridge again runs |
| p2def | `+errors +eject` (the P2 defaults: 720p 60 Hz, Horz, double size, buffer video, sync, Zoom-in) | pending |
| nobuf_h | `+tags +run_ms=260 +buffer=0 +expect_smooth +expect_locked` | pending |
| nobuf_v | `+tags +run_ms=260 +orient=1 +buffer=0 +expect_tears` | pending |
| nosync | `+tags +run_ms=260 +sync=0 +expect_free` | pending |
| r50 | `+tags +run_ms=260 +rate=50 +expect_repeats` | pending |

Mutants of `CORE/rtl/lynx_core.sv` (each must fail the h720 checks,
`+tags +run_ms=260 +expect_smooth +expect_locked`):

| Mutant | Change | Result |
|---|---|---|
| mut_genlock | `frame_go = 1'b1` (no genlock) | killed, 3 errors: canvas start 11.5 .. 39.9 lines before the vsync (free, 60.73 Hz), 1 torn HDMI frame, Lynx not locked |
| mut_sync | `sync_lock = 1'b0 && ...` ("Sync core to 60 Hz" never holds the Lynx) | pending |
| mut_iwin | the input window of mode 3 = the whole canvas `{0, 319, 0, 239}` (what ascal does when it ignores the window) | pending |

**The first reject run failed** (`+run_ms=100`: "fewer than 5 canvas frames with tags", the
reject flow itself passed). Not the design, and not a wrong check: the bench prints the tag
summary at `run_ms` after the cartridge load, before the reject flow. With `+nohdmi` the canvas
runs free at 60.73 Hz, so 100 ms hold 6 canvas frames; the first 3 carry no tags yet (the
program starts and draws its screen, and buffer video shows each Lynx frame one canvas frame
later) and the bench skips 2 more by design, so 1 was counted. Five counted frames are what the
torn / repeated / dropped counts need, so the run command was wrong: `+run_ms=200` (7 counted).
The bench now says so (header and the error message: `+tags` needs `run_ms` >= 170 at a 60 Hz
canvas, 200 at 50 Hz).

**The lock rule of the bench was wrong** and is replaced (`tb_lynx.sv`, `lynx_timing`). Old:
locked = the Lynx frame end to the next HDMI vsync spreads at most 95 us (1.5 canvas lines) over
at least 8 frames; free = more. But the genlock places each canvas frame by whole lines, so its
start sits anywhere in a 2-line window before the vsync (98.16 .. 100.16 lines at 720p: the
vsync's place in its line, and the measured period of 263 or 264 lines; the bench's own phase
report shows 98.16 .. 100.00), and a locked Lynx follows its canvas. `CORE/sim/lockmodel.py`, a
line model of the genlock and the sync of `lynx_core.sv` (no HDL, 80 random phases), gives up to
120 us (1.90 lines) over 11 locked frames; h576_r50 measured 102.9 us. A free 59.90 Hz game
spreads 155 us over 11 frames, so no spread limit separates the two in a 260 ms run. New rule:
free = the phase moves by the same step every frame (a free Lynx and HDMI are both periodic:
15.5 us a frame for a 59.90 Hz game at 60 Hz, 104 us for a 50.13 Hz game at 50 Hz; steps within
2 us of each other, at least 1 us); locked = not that, and the spread at most 2.5 lines
(158 us); both need 8 frames. The log line shows the steps and the verdict. Also `+expect_smooth`:
the canvas start window may now be 2.05 lines instead of 2.0 (2.0 is the exact width of the
genlock's window, which the model reaches, and the synchronizer adds up to 3 clocks; a canvas
without genlock drifts 3.16 lines a frame at 720p).

## Build

`main-f8796683` (R6, built 2026-12-05 19:51-20:20, timing met):

| | P1 `main-4378ebd5` | P2 `main-f8796683` | change |
|---|---|---|---|
| BRAM tiles | 258.5 | 258.5 | 0 |
| DSP | 68 | 68 | 0 |
| FF | 17,970 | 18,383 | +413 (+2.3 %) |
| LUT | 22,737 | 22,996 | +259 (+1.1 %) |
| WHS | +0.051 | 0.053 | |
| WNS | +0.282 | 0.428 | |

The added logic: the frame-time counters and the lock window of the sync, the genlock line
counters, the input window and the rectangle mux, the wider QNICE-to-HDMI CDC word (96 bits).

## SD card

`~/builds/lynx/main-f8796683/sd/lynx/`: `lynxboot.img`, `games/` (94), `lynxtest.lnx`,
`test/empty.lnx`, `test/too_big.lnx` copied from `main-4378ebd5`; new `test/rejected.lyx`
(524,289 zero bytes, no header: loaded, then rejected by the core); `README.txt` updated;
`lynxmega65-P2.cfg` from the build.

## Decisions to review

1. Genlock (framework gives the core the HDMI vsync) instead of HDMI at the Lynx rate.
2. Core clock +0.26 % (64.1667 MHz): every Lynx game 0.26 % fast, so that the sync can hold
   59.90 Hz games at 60.000 Hz. **Kept by Paolo (2026-12-05)**, with the audio pitch about
   4.5 cents high.
3. The lock window: the Lynx frame at most the canvas frame and at least 1/64 shorter.
4. Buffer video, Sync core to 60 Hz and HDMI: Zoom-in on by default; CORE_VERSION "P2" (a new
   settings file, P1 settings are not read).
5. The integer snap at 98 % (720p landscape 7x 1120 x 714 instead of 1129 x 720).
6. The "5:4" 576p mode treated as square pixels (M2M means it for 5:4 monitors).
7. Release lines 240 (buffered) and 120 (unbuffered).
8. `lynx_frame`: a bench-only output of `lynx_core.sv`/`main.vhd`, open in `mega65.vhd`.
9. The bench's frame tag program as BS93 (`lynxtest/frametag.c`), not a cartridge.
10. `test/rejected.lyx` added to the SD folder for the retest.

## Open issues

- VGA follows the HDMI rate: 50 Hz in the 50 Hz HDMI modes; a VGA monitor that wants 60 Hz
  may not take it.
- The pending xsim runs above; the Shell ROM size and timing against `main-4378ebd5` were not
  compared.
- Not in this P2 brief (P0 row): VGA overlay taps, 15 kHz modes.

## Hardware test list for `main-f8796683`

```
scp -r 'nasone:builds/lynx/main-f8796683/sd/lynx' /tmp/ && cp -r /tmp/lynx/* /media/$USER/MEGA65FDISK/lynx/
scp 'nasone:builds/lynx/main-f8796683/lynx-main-f8796683-r6.bit' /tmp/ && m65 -q /tmp/lynx-main-f8796683-r6.bit
```

1. Picture at 720p 60 Hz (Video menu): `lynxtest.lnx` shows one solid green block, 1120 x 714,
   centred with thin bars top and bottom (3 lines) and wide ones left and right. Orientation
   Vert with Gauntlet - The Third Encounter and Klax: upright, filling the height (459 x 720 in
   the middle); Vert180: upside down the other way. Double size on and off: no change.
   "HDMI: Zoom-in" off: the P1 picture (4:3); on again: the fit.
2. Picture at 576p 50 Hz 4:3: landscape fills the width (720 x 490), Vert fills the height.
   Also 576p 5:4 if the monitor takes it.
3. VGA (monitor on the VGA port, any HDMI mode): the P1 picture, at 60 Hz with 720p 60 Hz and
   at 50 Hz with the 50 Hz modes; note if the monitor loses sync at 50 Hz. Vert: the upright
   picture in the middle.
4. Smooth scrolling at 720p 60 Hz (defaults: Buffer video and Sync core to 60 Hz on): no
   judder, no tearing in California Games (surfing, BMX), Ninja Gaiden III (side scroll), Blue
   Lightning (3D), S.T.U.N. Runner, and Klax/Gauntlet in Vert. Then Sync core to 60 Hz off:
   California Games should judder about every 18 s (one dropped frame). The boot ROM's own
   logo runs at 75 Hz: slight unevenness there is expected.
5. Keys: X and joystick fire = A, Z = B, Return = Pause, 1 and 2 = Option 1 and 2, Tab = fast
   forward; Left Shift, MEGA and Space do nothing in a game (Chip's Challenge or California
   Games menus).
6. Rejected file (MSX-MEGA65 retest list for `main-f945f78b`, adapted):
   a. "Cartridge:" `test/rejected.lyx`: an error from the core ("File too big", error 1),
      Space: the browser again; Run/Stop: the Cartridge line shows no file and no marker,
      and the Lynx starts without a cartridge (the boot ROM's insert-game screen).
   b. A rejected file in a slot that held a good one: load `lynxtest.lnx` (green block), then
      `test/rejected.lyx`: error, Space, Run/Stop: the line empty (not `lynxtest.lnx`), no
      cartridge running. `lynxtest.lnx` again: the green block.
   c. Rejected before loading leaves the slot alone: `lynxtest.lnx`, then `test/too_big.lnx`
      ("The cartridge is too big") and `test/empty.lnx` ("The file is empty."): the line still
      shows `lynxtest.lnx` with its marker, the green block stays.
7. P1 regression, short: a 512 KB game (Ninja Gaiden III) and a 256 KB one (Lemmings) start;
   Space on the Cartridge line ejects; audio plays; the settings survive a power cycle.
