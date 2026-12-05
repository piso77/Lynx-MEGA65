# Lynx-MEGA65

MEGA65 port of the MiSTer **Atari Lynx** core (Robert Peip and contributors,
`MiSTer-devel/AtariLynx_MiSTer`, GPL v2), on the MiSTer2MEGA65 framework with the Shell of
C16-MEGA65 V2.1 (via MSX-MEGA65). Local repository, no remote. Work in progress: P1 (first
R6 core, simulated in xsim); plan and P0 numbers in `~/mega65_stuff/port-studies/lynx`,
state of P1 in `CORE/p1/NOTES.md`.

## SD card

| File | What |
|------|------|
| `/lynx/lynxboot.img` | The 512-byte boot ROM of the Lynx. Not included: supply your own. Without it the core shows a message at the start. Cartridges need it; BS93 homebrew (`.o`) starts at its own address (the core skips the boot ROM for it), not tested yet |
| `/lynx/*.lnx`, `*.lyx`, `*.o` | Cartridges (up to 512 KB plus the 64-byte `.lnx` header) and BS93 homebrew, loaded from the menu ("Cartridge") |
| `/lynx/lynxmega65-P1.cfg` | The settings file (from the release, or made with `M2M/tools/make_config.sh`) |

## Keys

| MEGA65 | Lynx |
|--------|------|
| Cursor keys, joystick in port 1 or 2 | D-pad |
| Z | B |
| X, joystick fire | A |
| Return | Pause |
| 1 / 2 | Option 1 / Option 2 |
| TAB (hold, or tap) | Fast forward |
| Help | The menu |

The keys follow the common rule of the console cores (cursor keys = D-pad, Z X = the face
buttons left to right as on the pad, Return = Start/Pause); Left Shift, MEGA and Space are not
used by the Lynx (P1 had A, B and Pause there).

## Layout

| Path | What |
|------|------|
| `CORE/AtariLynx_MiSTer` | Upstream core (submodule at `3708e45`, local branch `mega65` for fixes) |
| `CORE/xilinx` | Xilinx stand-in for the Altera dual-port RAM of the core (`dpram_xil.vhd`) |
| `CORE/rtl/lynx_core.sv` | LynxTop with what MiSTer's `AtariLynx.sv` adds (frame buffers, flicker blend, orientation) and a 320 x 240 canvas |
| `CORE/vhdl` | M2M glue: `main.vhd`, `lynx_loader.vhd` (boot ROM and cartridge from the Shell into the core), `keyboard.vhd`, `mega65.vhd`, `config.vhd` (menu), `globals.vhd`, `clk.vhd` (64 MHz) |
| `CORE/m2m-rom` | Shell callbacks (file filter, size check, eject, the "no boot ROM" message) and their test |
| `CORE/sim` | xsim benches: `run_sim.sh` (boot of a test cartridge through the loader), `elab_top.sh` (the whole R6 design); `lynxtest/` the test cartridge (cc65) and a stub boot ROM for the simulation only |
| `M2M` | MiSTer2MEGA65 framework and Shell (from MSX-MEGA65 `e7121eb`, QNICE `5ccb507`) |

## Build

R6 only so far: open `CORE/CORE-R6.xpr` in Vivado 2025.2, or on nasone
`~/builds/study-vivado.sh ~/builds/lynx/build.sh R6`. The Shell ROM is built by the
pre-synthesis hook (`CORE/m2m-rom/make_rom.sh`; the QNICE toolchain once with
`M2M/QNICE/tools/make-toolchain.sh`).
