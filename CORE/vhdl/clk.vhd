-------------------------------------------------------------------------------------------------------------
-- Atari Lynx for MEGA65
--
-- Clock Generator using the Xilinx specific MMCME2_ADV:
--
--
--  Output     Output      Phase    Duty Cycle
--   Clock     Freq (MHz)  (degrees)    (%)
--
-- sys_clk_o__64.16667______0.000______50.0    (VCO 962.5 MHz / 15; P2: 64 MHz + 0.26 %)
--
--
-- Input Clock   Freq (MHz)    Input Jitter (UI)
--
-- __primary_________100.000____________0.010
--
-- MiSTer2MEGA65 done by sy2002 and MJoergen in 2022 and licensed under GPL v3
-- Lynx clock (64.1667 MHz) by Paolo Pisati <p.pisati@gmail.com> in 2026, licensed under GPL v3
-------------------------------------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

library unisim;
use unisim.vcomponents.all;

library xpm;
use xpm.vcomponents.all;

entity clk is
   port (
      sys_clk_i       : in  std_logic;   -- expects 100 MHz

      sys_clk_o       : out std_logic;   -- main's 64.1667 MHz clock (Lynx clk_sys)
      sys_rst_o       : out std_logic    -- main's reset, synchronized
   );
end entity clk;

architecture rtl of clk is

signal clkfb3             : std_logic;
signal clkfb3_mmcm        : std_logic;
signal main_clk_mmcm      : std_logic;

signal main_locked        : std_logic;

begin

   -------------------------------------------------------------------------------------
   -- Generate the Lynx clock: VCO 100 MHz / 5 * 48.125 = 962.5 MHz, / 15 = 64.1667 MHz (PFD
   -- 20 MHz; a fractional feedback multiplier, in steps of 1/8). P1 had 48 (64.000 MHz); P2 runs
   -- the Lynx 0.26 % fast, so that "Sync core to 60 Hz" can hold a 59.90 Hz game at the 60 Hz
   -- of HDMI (see globals.vhd and lynx_core.sv)
   -------------------------------------------------------------------------------------

   i_clk_main : MMCME2_ADV
      generic map (
         BANDWIDTH            => "OPTIMIZED",
         CLKOUT4_CASCADE      => FALSE,
         COMPENSATION         => "ZHOLD",
         STARTUP_WAIT         => FALSE,
         CLKIN1_PERIOD        => 10.000,    -- INPUT @ 100 MHz
         DIVCLK_DIVIDE        => 5,
         CLKFBOUT_MULT_F      => 48.125,
         CLKFBOUT_PHASE       => 0.000,
         CLKFBOUT_USE_FINE_PS => FALSE,
         CLKOUT0_DIVIDE_F     => 15.000,    -- 64.1667 MHz (962.5 MHz VCO / 15)
         CLKOUT0_PHASE        => 0.000,
         CLKOUT0_DUTY_CYCLE   => 0.500,
         CLKOUT0_USE_FINE_PS  => FALSE
      )
      port map (
         -- Output clocks
         CLKFBOUT            => clkfb3_mmcm,
         CLKOUT0             => main_clk_mmcm,
         -- Input clock control
         CLKFBIN             => clkfb3,
         CLKIN1              => sys_clk_i,
         CLKIN2              => '0',
         -- Tied to always select the primary input clock
         CLKINSEL            => '1',
         -- Ports for dynamic reconfiguration
         DADDR               => (others => '0'),
         DCLK                => '0',
         DEN                 => '0',
         DI                  => (others => '0'),
         DO                  => open,
         DRDY                => open,
         DWE                 => '0',
         -- Ports for dynamic phase shift
         PSCLK               => '0',
         PSEN                => '0',
         PSINCDEC            => '0',
         PSDONE              => open,
         -- Other control and status signals
         LOCKED              => main_locked,
         CLKINSTOPPED        => open,
         CLKFBSTOPPED        => open,
         PWRDWN              => '0',
         RST                 => '0'
      ); -- i_clk_main

   -------------------------------------------------------------------------------------
   -- Output buffering
   -------------------------------------------------------------------------------------

   clkfb3_bufg : BUFG
      port map (
         I => clkfb3_mmcm,
         O => clkfb3
      );

   main_clk_bufg : BUFG
      port map (
         I => main_clk_mmcm,
         O => sys_clk_o
      );

   -------------------------------------
   -- Reset generation
   -------------------------------------

   i_xpm_cdc_async_rst_main : xpm_cdc_async_rst
      generic map (
         RST_ACTIVE_HIGH => 1,
         DEST_SYNC_FF    => 6
      )
      port map (
         src_arst  => not main_locked,   -- 1-bit input: Source reset signal.
         dest_clk  => sys_clk_o,        -- 1-bit input: Destination clock.
         dest_arst => sys_rst_o         -- 1-bit output: src_rst synchronized to the destination clock domain.
                                         -- This output is registered.
      );

end architecture rtl;

