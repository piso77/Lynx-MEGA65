----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65
--
-- MEGA65 keyboard and joysticks to the Lynx controls (joystick_0 of hps_io, active high:
-- 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 Option 1, 7 Option 2, 8 Pause, 9 fast-forward)
--
-- The common keyboard rule of the console cores (~/mega65_stuff/port-studies/CONSOLE-KEYS.md):
-- cursor keys = D-pad, Z X C V = the face buttons left to right as on the real pad, Return =
-- Start (on the Lynx: Pause); the extras of this core stay on keys 1, 2 and Tab.
--
-- P4 step 2: the Controls submenu (config.vhd) sets the key of each Lynx button and the Lynx
-- button of each stick button (padkit). The defaults are the keys of P1-P4 step 1:
--
--    Cursor keys          D-pad (fixed)
--    X                    A (the right one of the two buttons)      Keys: one of Z X C V A S D
--    Z                    B (the left one)                          Q W 1 2 Space Return per
--    1                    Option 1                                  Lynx button
--    2                    Option 2
--    Return               Pause
--    Tab                  fast-forward (hold, or tap to switch it on and off; fixed)
--
--    Sticks (both ports, the same mapping; the virtual pad of padkit's pad_decoder.vhd):
--    D-pad                D-pad (fixed)
--    Fire                 A           each: A, B, Option 1, Option 2, Pause or nothing
--    B2                   B
--    B3                   Option 1
--    Select               Option 2
--    Start                Pause
--
-- based on gbc4mega65's keyboard.vhd by sy2002
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

library work;
   use work.pad_pkg.all;

entity keyboard is
   port (
      clk_main_i         : in    std_logic;

      -- interface to the MEGA65 keyboard controller (m2m_keyb.vhd)
      key_num_i          : in    integer range 0 to 79;    -- cycles through all MEGA65 keys
      key_pressed_n_i    : in    std_logic;                -- low active: is key_num_i pressed right now?

      -- the virtual pads of the two joystick ports (padkit pad_decoder.vhd), active high, bits
      -- PAD_* of pad_pkg.vhd; mega65.vhd holds them back while the menu or the test screen is open
      pad_1_i            : in    std_logic_vector(PAD_BITS - 1 downto 0);
      pad_2_i            : in    std_logic_vector(PAD_BITS - 1 downto 0);

      -- the Controls submenu: the Lynx button of each stick button (Fire, B2, B3, Select, Start in
      -- bits 2:0, 5:3, ...: 0 A, 1 B, 2 Option 1, 3 Option 2, 4 Pause, 5 nothing) and the key of each
      -- Lynx button (A, B, Option 1, Option 2, Pause in bits 3:0, 7:4, ...: C_KEYS below)
      btn_map_i          : in    std_logic_vector(14 downto 0);
      key_map_i          : in    std_logic_vector(19 downto 0);

      joy_o              : out   std_logic_vector(9 downto 0)
   );
end entity keyboard;

architecture synthesis of keyboard is

   -- MEGA65 key codes that key_num_i is using while key_pressed_n_i is signalling
   constant m65_return     : integer := 1;
   constant m65_horz_crsr  : integer := 2;    -- cursor right
   constant m65_vert_crsr  : integer := 7;    -- cursor down
   constant m65_w          : integer := 9;
   constant m65_a          : integer := 10;
   constant m65_z          : integer := 12;
   constant m65_s          : integer := 13;
   constant m65_d          : integer := 18;
   constant m65_c          : integer := 20;
   constant m65_x          : integer := 23;
   constant m65_v          : integer := 31;
   constant m65_1          : integer := 56;
   constant m65_2          : integer := 59;
   constant m65_space      : integer := 60;
   constant m65_q          : integer := 62;
   constant m65_tab        : integer := 65;
   constant m65_up_crsr    : integer := 73;   -- cursor up
   constant m65_left_crsr  : integer := 74;   -- cursor left

   -- the keys of the lists of the Keys submenu, in their order
   type     t_keys is array (0 to 12) of integer range 0 to 79;
   constant C_KEYS         : t_keys := (m65_z, m65_x, m65_c, m65_v, m65_a, m65_s, m65_d,
                                        m65_q, m65_w, m65_1, m65_2, m65_space, m65_return);

   signal   key_pressed_n  : std_logic_vector(79 downto 0) := (others => '1');

begin

   keyboard_state_proc : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         key_pressed_n(key_num_i) <= key_pressed_n_i;
      end if;
   end process keyboard_state_proc;

   joy_proc : process (clk_main_i)
      variable pads : std_logic_vector(PAD_BITS - 1 downto 0);
      variable btn  : std_logic_vector(4 downto 0);              -- A, B, Option 1, Option 2, Pause
      variable sel  : natural range 0 to 7;
      variable key  : natural range 0 to 15;
   begin
      if rising_edge(clk_main_i) then
         pads := pad_1_i or pad_2_i;                             -- both ports drive the one Lynx
         btn  := (others => '0');
         for i in 0 to 4 loop                                    -- the stick buttons
            sel := to_integer(unsigned(btn_map_i(3 * i + 2 downto 3 * i)));
            if pads(PAD_FIRE + i) = '1' and sel <= 4 then
               btn(sel) := '1';
            end if;
         end loop;
         for b in 0 to 4 loop                                    -- the keys
            key := to_integer(unsigned(key_map_i(4 * b + 3 downto 4 * b)));
            if key <= 12 then
               if key_pressed_n(C_KEYS(key)) = '0' then
                  btn(b) := '1';
               end if;
            end if;
         end loop;
         joy_o(0) <= not key_pressed_n(m65_horz_crsr) or pads(PAD_RIGHT);
         joy_o(1) <= not key_pressed_n(m65_left_crsr) or pads(PAD_LEFT);
         joy_o(2) <= not key_pressed_n(m65_vert_crsr) or pads(PAD_DOWN);
         joy_o(3) <= not key_pressed_n(m65_up_crsr)   or pads(PAD_UP);
         joy_o(8 downto 4) <= btn;
         joy_o(9) <= not key_pressed_n(m65_tab);
      end if;
   end process joy_proc;

end architecture synthesis;
