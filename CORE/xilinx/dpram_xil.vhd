-- Xilinx stand-in for rtl/dpram.vhd (altsyncram BIDIR_DUAL_PORT) of AtariLynx_MiSTer.
--
-- Same entity name, generics, ports and port defaults as the Altera file, so the
-- VHDL instantiations in memorymux.vhd stay untouched (VHDL -> VHDL: Vivado honors
-- the port defaults clken_b = '1', wren_b = '0', data_b = 0 here).
--
-- altsyncram settings reproduced:
--   clock_enable_input_a/b NORMAL  -> clken gates address/data/write registers
--   outdata_reg_a/b UNREGISTERED   -> q one clock after the address (BRAM latch)
--   read_during_write NEW_DATA_NO_NBE_READ -> same-port write-first
--   power_up_uninitialized FALSE   -> contents start at 0
-- Mixed-port read-during-write (port a writes the word port b reads in the same
-- clock) is undefined on both vendors; the core does not rely on it.
--
-- dpram_dif (also in rtl/dpram.vhd) is not used by the core and is not provided.
--
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 for Atari Lynx for MEGA65 and licensed under GPL v3
library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

entity dpram is
   generic (
      addr_width : integer := 8;
      data_width : integer := 8
   );
   port (
      clock_a   : in  std_logic;
      clken_a   : in  std_logic := '1';
      address_a : in  std_logic_vector(addr_width-1 downto 0);
      data_a    : in  std_logic_vector(data_width-1 downto 0);
      wren_a    : in  std_logic := '0';
      q_a       : out std_logic_vector(data_width-1 downto 0);

      clock_b   : in  std_logic;
      clken_b   : in  std_logic := '1';
      address_b : in  std_logic_vector(addr_width-1 downto 0);
      data_b    : in  std_logic_vector(data_width-1 downto 0) := (others => '0');
      wren_b    : in  std_logic := '0';
      q_b       : out std_logic_vector(data_width-1 downto 0)
   );
end dpram;

architecture rtl of dpram is
   type mem_t is array(0 to 2**addr_width-1) of std_logic_vector(data_width-1 downto 0);
   shared variable mem : mem_t := (others => (others => '0'));
begin

   process (clock_a)
   begin
      if rising_edge(clock_a) then
         if clken_a = '1' then
            if wren_a = '1' then
               mem(to_integer(unsigned(address_a))) := data_a;
            end if;
            q_a <= mem(to_integer(unsigned(address_a)));
         end if;
      end if;
   end process;

   process (clock_b)
   begin
      if rising_edge(clock_b) then
         if clken_b = '1' then
            if wren_b = '1' then
               mem(to_integer(unsigned(address_b))) := data_b;
            end if;
            q_b <= mem(to_integer(unsigned(address_b)));
         end if;
      end if;
   end process;

end rtl;
