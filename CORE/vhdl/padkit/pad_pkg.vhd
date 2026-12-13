----------------------------------------------------------------------------------
-- padkit: the virtual pad of the MEGA65 cores (MiSTer2MEGA65)
--
-- The names shared by the decoder (pad_decoder.vhd), the register of the test
-- screen (pad_register.vhd) and the mapping of each core.
--
-- Paolo Pisati, 2026, GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;

package pad_pkg is

   -- The bits of the virtual pad (active high)
   constant PAD_UP     : natural := 0;
   constant PAD_DOWN   : natural := 1;
   constant PAD_LEFT   : natural := 2;
   constant PAD_RIGHT  : natural := 3;
   constant PAD_FIRE   : natural := 4;
   constant PAD_B2     : natural := 5;
   constant PAD_B3     : natural := 6;
   constant PAD_SELECT : natural := 7;
   constant PAD_START  : natural := 8;
   constant PAD_BITS   : natural := 9;

   -- The stick types (the order of the list in the menu of every core)
   constant STICK_1         : std_logic_vector(2 downto 0) := "000";  -- 1 button: no pin is read
   constant STICK_2_C64     : std_logic_vector(2 downto 0) := "001";  -- pin 9 = B2, pressed = pulled up
   constant STICK_3_C64     : std_logic_vector(2 downto 0) := "010";  -- and pin 5 = B3
   constant STICK_5_C64     : std_logic_vector(2 downto 0) := "011";  -- and up+down = Select, left+right = Start
   constant STICK_2_AMIGA   : std_logic_vector(2 downto 0) := "100";  -- pin 9 = B2, pressed = open
   constant STICK_3_AMIGA   : std_logic_vector(2 downto 0) := "101";  -- and pin 5 = B3
   -- "110" and "111" are taken as 1 button

   -- The class of a pin, as the test screen shows it
   constant CLASS_NONE   : std_logic_vector(1 downto 0) := "00";  -- no class for 4 ms in a row yet
   constant CLASS_PULLED : std_logic_vector(1 downto 0) := "01";  -- below 128: pulled up
   constant CLASS_OPEN   : std_logic_vector(1 downto 0) := "10";  -- 192 and up: open

   -- The number of the selected entry of a radio list of the menu: lines
   -- first .. first + count - 1 of the OSM control vector. While no line is
   -- set, the result is old (the Shell moves a selection one bit at a time
   -- and each bit crosses into the core clock on its own, so a list can pass
   -- through "nothing selected"; the Lynx's volume decoder holds the same
   -- way); while two are set, the first one wins. Use it in a clocked
   -- process: value <= radio_hold(osm, first, count, value).
   function radio_hold(osm : std_logic_vector; first : natural; count : natural;
                       old : natural) return natural;

   -- The state word of a port for the register of the test screen
   -- (pad_register.vhd): bits 8:0 the virtual pad, 10:9 the class of pin 9,
   -- 12:11 the class of pin 5, 13 pin 9 ignored, 14 pin 5 ignored, 15 zero
   function pad_stat_word(pad : std_logic_vector(PAD_BITS - 1 downto 0);
                          class9, class5 : std_logic_vector(1 downto 0);
                          ignored9, ignored5 : std_logic) return std_logic_vector;

end package pad_pkg;

package body pad_pkg is

   function radio_hold(osm : std_logic_vector; first : natural; count : natural;
                       old : natural) return natural is
   begin
      for i in 0 to count - 1 loop
         if osm(first + i) = '1' then
            return i;
         end if;
      end loop;
      return old;
   end function radio_hold;

   function pad_stat_word(pad : std_logic_vector(PAD_BITS - 1 downto 0);
                          class9, class5 : std_logic_vector(1 downto 0);
                          ignored9, ignored5 : std_logic) return std_logic_vector is
   begin
      return '0' & ignored5 & ignored9 & class5 & class9 & pad;
   end function pad_stat_word;

end package body pad_pkg;
