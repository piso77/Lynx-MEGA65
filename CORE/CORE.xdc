## Atari Lynx for MEGA65
##
## based on VIC 20 for MEGA65 (VIC20MEGA65), MEGA65 port done by MJoergen in 2024, and on MSX-MEGA65
## port done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3

## clk.vhd: 962.5 MHz VCO, /15 = 64.1667 MHz (Lynx clk_sys = M2M main and video clock)
create_generated_clock -name main_clk [get_pins CORE/clk_inst/i_clk_main/CLKOUT0]
