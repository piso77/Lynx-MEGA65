----------------------------------------------------------------------------------
-- padkit: the register of the stick test screen (a QNICE device of the core)
--
-- The Shell (shell/stick_test.asm) reads what the two decoders see and tells
-- the core when the test screen is open and which joystick ports the
-- framework has on. Registers (word addresses; bits 2:0 of the address, the
-- rest of the 4K windows repeats them):
--
--   0  R/W  bit 0: the test screen is open (the core holds both pads back
--                  from the machine); the other bits read 0
--   1  R    port 1: the state word (pad_stat_word in pad_pkg.vhd): bits 8:0
--           the virtual pad, 10:9 the class of pin 9, 12:11 the class of
--           pin 5, 13 pin 9 ignored, 14 pin 5 ignored
--   2  R    port 1: the counts, pin 5 in bits 15:8, pin 9 in bits 7:0
--   3  R    port 1: the stick type in bits 2:0 (STICK_* in pad_pkg.vhd)
--   4  R    port 2: the state word
--   5  R    port 2: the counts
--   6  R    port 2: the stick type
--   7  R/W  the framework's CSR (M2M$CSR) as the Shell writes it in
--           HANDLE_CORE_IO: the register keeps bits 4 and 5 (joystick port 1
--           and 2 on) and reads them back, the other bits read 0. The
--           framework never gates the paddle pins, so the core gates B2 and
--           B3 of a port with these bits, as the framework gates its lines.
--
-- Clock domains: the words of the decoders cross into the QNICE clock with
-- cdc_stable (M2M/vhdl/cdc_stable.vhd: a word is taken when it is the same in
-- two clocks in a row; constrained by M2M/common.xdc), the three control bits
-- the other way. Writes on the falling edge of the QNICE clock, as the other
-- QNICE devices.
--
-- Paolo Pisati, 2026, GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity pad_register is
   port (
      -- the core clock domain
      main_clk_i     : in  std_logic;
      main_stat1_i   : in  std_logic_vector(15 downto 0);   -- pad_stat_word of port 1
      main_raw1_i    : in  std_logic_vector(15 downto 0);   -- raw5 & raw9 of port 1
      main_type1_i   : in  std_logic_vector(2 downto 0);
      main_stat2_i   : in  std_logic_vector(15 downto 0);
      main_raw2_i    : in  std_logic_vector(15 downto 0);
      main_type2_i   : in  std_logic_vector(2 downto 0);
      main_test_on_o : out std_logic;                       -- the test screen is open
      main_joy1_on_o : out std_logic;                       -- the framework has port 1 on
      main_joy2_on_o : out std_logic;                       -- the framework has port 2 on

      -- the QNICE clock domain
      qnice_clk_i    : in  std_logic;
      qnice_rst_i    : in  std_logic;
      qnice_sel_i    : in  std_logic;                       -- the device is selected
      qnice_addr_i   : in  std_logic_vector(27 downto 0);
      qnice_data_i   : in  std_logic_vector(15 downto 0);
      qnice_ce_i     : in  std_logic;
      qnice_we_i     : in  std_logic;
      qnice_data_o   : out std_logic_vector(15 downto 0)
   );
end entity pad_register;

architecture synthesis of pad_register is

   signal main_words  : std_logic_vector(69 downto 0);
   signal qnice_words : std_logic_vector(69 downto 0);
   signal qnice_ctl   : std_logic_vector(2 downto 0) := "000";   -- joy2 on, joy1 on, test on
   signal main_ctl    : std_logic_vector(2 downto 0);

begin

   main_words <= main_type2_i & main_raw2_i & main_stat2_i & main_type1_i & main_raw1_i & main_stat1_i;

   cdc_words_inst : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 70,
         G_REGISTER_SRC => true                -- the type comes from the menu bits
      )
      port map (
         src_clk_i   => main_clk_i,
         src_data_i  => main_words,
         dst_clk_i   => qnice_clk_i,
         dst_data_o  => qnice_words
      ); -- cdc_words_inst

   qnice_proc : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         if qnice_sel_i = '1' and qnice_ce_i = '1' and qnice_we_i = '1' then
            if qnice_addr_i(2 downto 0) = "000" then
               qnice_ctl(0) <= qnice_data_i(0);
            elsif qnice_addr_i(2 downto 0) = "111" then
               qnice_ctl(2 downto 1) <= qnice_data_i(5 downto 4);
            end if;
         end if;
         if qnice_rst_i = '1' then
            qnice_ctl <= "000";
         end if;
      end if;
   end process qnice_proc;

   with qnice_addr_i(2 downto 0) select qnice_data_o <=
      "000000000000000" & qnice_ctl(0)            when "000",
      qnice_words(15 downto 0)                    when "001",
      qnice_words(31 downto 16)                   when "010",
      "0000000000000" & qnice_words(34 downto 32) when "011",
      qnice_words(50 downto 35)                   when "100",
      qnice_words(66 downto 51)                   when "101",
      "0000000000000" & qnice_words(69 downto 67) when "110",
      "0000000000" & qnice_ctl(2 downto 1) & "0000" when others;

   cdc_ctl_inst : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 3,
         G_REGISTER_SRC => false               -- qnice_ctl is a register
      )
      port map (
         src_clk_i   => qnice_clk_i,
         src_data_i  => qnice_ctl,
         dst_clk_i   => main_clk_i,
         dst_data_o  => main_ctl
      ); -- cdc_ctl_inst

   main_test_on_o <= main_ctl(0);
   main_joy1_on_o <= main_ctl(1);
   main_joy2_on_o <= main_ctl(2);

end architecture synthesis;
