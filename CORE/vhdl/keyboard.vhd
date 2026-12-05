----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65
--
-- MEGA65 keyboard and joysticks to the Lynx controls (joystick_0 of hps_io, active high:
-- 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 Option 1, 7 Option 2, 8 Pause, 9 fast-forward)
--
-- The common keyboard rule of the console cores (~/mega65_stuff/port-studies/CONSOLE-KEYS.md):
-- cursor keys = D-pad, Z X C V = the face buttons left to right as on the real pad, Return =
-- Start (on the Lynx: Pause); the extras of this core stay on keys 1, 2 and Tab. One key per
-- button, no aliases.
--
--    Cursor keys          D-pad
--    Z                    B (the left one of the two buttons)
--    X                    A (the right one)
--    Return               Pause
--    1                    Option 1
--    2                    Option 2
--    Tab                  fast-forward (hold, or tap to switch it on and off)
--    Joystick 1 and 2     D-pad, fire = A (both ports work at the same time)
--
-- based on gbc4mega65's keyboard.vhd by sy2002
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity keyboard is
   port (
      clk_main_i         : in    std_logic;

      -- interface to the MEGA65 keyboard controller (m2m_keyb.vhd)
      key_num_i          : in    integer range 0 to 79;    -- cycles through all MEGA65 keys
      key_pressed_n_i    : in    std_logic;                -- low active: is key_num_i pressed right now?

      -- MEGA65 joysticks, low active
      joy_1_up_n_i       : in    std_logic;
      joy_1_down_n_i     : in    std_logic;
      joy_1_left_n_i     : in    std_logic;
      joy_1_right_n_i    : in    std_logic;
      joy_1_fire_n_i     : in    std_logic;
      joy_2_up_n_i       : in    std_logic;
      joy_2_down_n_i     : in    std_logic;
      joy_2_left_n_i     : in    std_logic;
      joy_2_right_n_i    : in    std_logic;
      joy_2_fire_n_i     : in    std_logic;

      joy_o              : out   std_logic_vector(9 downto 0)
   );
end entity keyboard;

architecture synthesis of keyboard is

   -- MEGA65 key codes that key_num_i is using while key_pressed_n_i is signalling
   constant m65_return     : integer := 1;
   constant m65_horz_crsr  : integer := 2;    -- cursor right
   constant m65_vert_crsr  : integer := 7;    -- cursor down
   constant m65_z          : integer := 12;
   constant m65_x          : integer := 23;
   constant m65_1          : integer := 56;
   constant m65_2          : integer := 59;
   constant m65_tab        : integer := 65;
   constant m65_up_crsr    : integer := 73;   -- cursor up
   constant m65_left_crsr  : integer := 74;   -- cursor left

   signal   key_pressed_n  : std_logic_vector(79 downto 0) := (others => '1');

begin

   keyboard_state_proc : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         key_pressed_n(key_num_i) <= key_pressed_n_i;
      end if;
   end process keyboard_state_proc;

   joy_proc : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         joy_o(0) <= not (key_pressed_n(m65_horz_crsr)  and joy_1_right_n_i and joy_2_right_n_i);
         joy_o(1) <= not (key_pressed_n(m65_left_crsr)  and joy_1_left_n_i  and joy_2_left_n_i);
         joy_o(2) <= not (key_pressed_n(m65_vert_crsr)  and joy_1_down_n_i  and joy_2_down_n_i);
         joy_o(3) <= not (key_pressed_n(m65_up_crsr)    and joy_1_up_n_i    and joy_2_up_n_i);
         joy_o(4) <= not (key_pressed_n(m65_x)          and joy_1_fire_n_i  and joy_2_fire_n_i);
         joy_o(5) <= not key_pressed_n(m65_z);
         joy_o(6) <= not key_pressed_n(m65_1);
         joy_o(7) <= not key_pressed_n(m65_2);
         joy_o(8) <= not key_pressed_n(m65_return);
         joy_o(9) <= not key_pressed_n(m65_tab);
      end if;
   end process joy_proc;

end architecture synthesis;
