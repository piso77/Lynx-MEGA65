----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65: the sticks (P4 step 2) at the level of mega65.vhd (xsim)
--
-- The whole core, mega65.vhd: the two stick decoders and the register of the stick test screen
-- (padkit, vhdl/padkit), the Sticks and Keys lists, the gate of the pads, main.vhd with
-- keyboard.vhd and the Lynx. The Lynx is held in reset (M2M$CSR_RESET of the Shell): it plays
-- no part here. The QNICE device bus is driven as the Shell drives it, the menu bits
-- (main_osm_control_i) as the Shell sets them, the keyboard as m2m_keyb.vhd scans it (one key
-- number per core clock, 0 to 79), the pots as the framework gives them (255 minus the count:
-- an open pin is 0, a pin pulled up to a count of 20 is 235). What reaches the Lynx is the
-- joystick word of main.vhd (joy: 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 Option 1,
-- 7 Option 2, 8 Pause, 9 fast-forward), read through an external name.
--
-- The menu lines (C_MENU_* of mega65.vhd; menu_test.py verify keeps them in step with
-- config.vhd) are numbers in this file: a wrong number in mega65.vhd shows up as a failed check.
--
-- Each check prints "tb_m65pad: <check>: ok" or "tb_m65pad: ERROR: <check>"; the last line is
-- "tb_m65pad: END PASS" or "tb_m65pad: END FAIL (<n> errors)".
--   A  The menu bits of the defaults (OPTM_G_STDSEL), register 7 still 0 (the Shell has not
--      written it yet): every key of the defaults reaches the Lynx alone, the sticks do not;
--      the registers: 0, 7 and 8 read 0, 3 and 6 the type "2 btn C64" (1).
--   B  The first HANDLE_IO of the Shell (register 7 = the CSR, here 0xFFFF: it keeps bits 4
--      and 5): Fire and the four directions of each port.
--   C  After 6 ms at rest (the guard of the decoder): pin 9 of port 1 pulled up gives B2 = B;
--      register 1 shows B2 and "pulled up" for pin 9, register 2 the counts (pin 5 255, pin 9
--      20), register 4 nothing. Pin 5 of port 1 pulled up: nothing more ("2 btn C64" reads no
--      pin 5). Then pin 9 of port 2 instead: B, register 4 shows B2, register 1 no longer.
--   D  The stick test screen (register 0 = 1): nothing of the sticks and no key reaches the
--      Lynx, Tab included (P4B, second build); register 8 shows the keys: the keys of A, B,
--      Option 1, Option 2, Pause in bits 4-8, the cursor keys in bits 0-3 (PAD_*), two at once,
--      Tab and Space (no Lynx button) nothing; the registers still show the pads. Closed again:
--      B, X = A again, and register 8 still shows X (it is never gated).
--   E  The framework turns port 2 off (register 7 = 0x0010): port 2 reaches nothing, port 1
--      does; both off (0x0000): nothing.
--   F  Port 1 as "3 btn C64": register 3 reads 2; after 6 ms at rest pin 5 pulled up gives B3 =
--      Option 1. Port 2 as "3 btn C64" too (for G).
--   G  The lists: Fire = Pause, B2 = Nothing, B3 = A, Select = B, Start = Option 1, the keys
--      A = Space, B = Q, Option 1 = C, Option 2 = W, Pause = S: each new key gives its button,
--      the old keys nothing; Fire of both ports Pause; pin 9 of port 2 nothing, pin 5 of port 2
--      A; port 1 as "5 btn C64": up + down = Select = B, left + right = Start = Option 1; port 2
--      (still "3 btn C64"): up + down = up and down. Register 8 follows the Keys lists: Space
--      is the key of A, S the key of Pause, X nothing.
--   H  A list without a set bit (the Shell between two values) keeps its value; the lists back
--      to the defaults: X, Z, 1, 2 and Return again (Return is the last line of its list).
--   I  The QNICE reset clears register 0 and 7: the sticks reach nothing until the Shell
--      writes register 7 again.
-- Mutants: CORE/sim/run_m65pad.sh mutants (each must end with END FAIL).
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.textio.all;

library work;
   use work.globals.all;

entity tb_m65pad is
   generic (
      G_STOP : boolean := false               -- end at the first error (the mutant runs)
   );
end entity tb_m65pad;

architecture sim of tb_m65pad is

   -- the menu lines of mega65.vhd (C_MENU_*): the first line of each list (P4C: the menu of
   -- 333 lines, Controls a headline over the submenus Sticks and Keys)
   constant M_PAD1   : natural := 97;     -- 1 button, 2 btn C64, 3 btn C64, 5 btn C64, 2 btn Amiga, 3 btn Amiga
   constant M_PAD2   : natural := 108;
   constant M_FIRE   : natural := 120;     -- A, B, Option 1, Option 2, Pause, Nothing
   constant M_B2     : natural := 131;
   constant M_B3     : natural := 142;
   constant M_SELECT : natural := 153;
   constant M_START  : natural := 164;
   constant M_KEY_A  : natural := 183;    -- Z X C V A S D Q W 1 2 Space Return
   constant M_KEY_B  : natural := 201;
   constant M_KEY_O1 : natural := 219;
   constant M_KEY_O2 : natural := 237;
   constant M_KEY_P  : natural := 255;

   -- MEGA65 key numbers
   constant K_RETURN : natural := 1;
   constant K_RIGHT  : natural := 2;
   constant K_DOWN   : natural := 7;
   constant K_W      : natural := 9;
   constant K_A      : natural := 10;
   constant K_Z      : natural := 12;
   constant K_S      : natural := 13;
   constant K_C      : natural := 20;
   constant K_X      : natural := 23;
   constant K_1      : natural := 56;
   constant K_2      : natural := 59;
   constant K_SPACE  : natural := 60;
   constant K_Q      : natural := 62;
   constant K_TAB    : natural := 65;
   constant K_UP     : natural := 73;
   constant K_LEFT   : natural := 74;

   -- the joystick word of the Lynx
   constant J_NONE   : std_logic_vector(9 downto 0) := "0000000000";
   constant J_RIGHT  : std_logic_vector(9 downto 0) := "0000000001";
   constant J_LEFT   : std_logic_vector(9 downto 0) := "0000000010";
   constant J_DOWN   : std_logic_vector(9 downto 0) := "0000000100";
   constant J_UP     : std_logic_vector(9 downto 0) := "0000001000";
   constant J_A      : std_logic_vector(9 downto 0) := "0000010000";
   constant J_B      : std_logic_vector(9 downto 0) := "0000100000";
   constant J_OPT1   : std_logic_vector(9 downto 0) := "0001000000";
   constant J_OPT2   : std_logic_vector(9 downto 0) := "0010000000";
   constant J_PAUSE  : std_logic_vector(9 downto 0) := "0100000000";
   constant J_FF     : std_logic_vector(9 downto 0) := "1000000000";

   constant POT_OPEN   : std_logic_vector(7 downto 0) := x"00";     -- the count 255
   constant POT_PULLED : std_logic_vector(7 downto 0) := x"EB";     -- the count 20

   signal clk_100       : std_logic := '0';
   signal qnice_clk     : std_logic := '0';
   signal hr_clk        : std_logic := '0';
   signal qnice_rst     : std_logic := '1';
   signal main_clk      : std_logic;
   signal main_rst      : std_logic;

   signal dev_id        : std_logic_vector(15 downto 0) := (others => '0');
   signal dev_addr      : std_logic_vector(27 downto 0) := (others => '0');
   signal dev_wdata     : std_logic_vector(15 downto 0) := (others => '0');
   signal dev_rdata     : std_logic_vector(15 downto 0);
   signal dev_ce        : std_logic := '0';
   signal dev_we        : std_logic := '0';
   signal dev_wait      : std_logic;

   signal osm           : std_logic_vector(511 downto 0) := (others => '0');
   signal keys          : std_logic_vector(0 to 79) := (others => '0');   -- pressed
   signal kb_num        : integer range 0 to 79 := 0;
   signal kb_pressed_n  : std_logic := '1';

   -- the debounced lines of the framework, active low: up, down, left, right, fire
   signal j1            : std_logic_vector(4 downto 0) := (others => '1');
   signal j2            : std_logic_vector(4 downto 0) := (others => '1');
   signal pot1_x        : std_logic_vector(7 downto 0) := POT_OPEN;     -- pin 9
   signal pot1_y        : std_logic_vector(7 downto 0) := POT_OPEN;     -- pin 5
   signal pot2_x        : std_logic_vector(7 downto 0) := POT_OPEN;
   signal pot2_y        : std_logic_vector(7 downto 0) := POT_OPEN;

   signal sdram_dq      : std_logic_vector(15 downto 0);
   signal drive_led     : std_logic;
   signal drive_led_col : std_logic_vector(23 downto 0);

begin

   clk_100   <= not clk_100 after 5 ns;
   qnice_clk <= not qnice_clk after 10 ns;
   hr_clk    <= not hr_clk after 5 ns;
   sdram_dq  <= (others => 'H');

   -- the keyboard as m2m_keyb.vhd scans it: one key per core clock
   kb_proc : process (main_clk)
   begin
      if rising_edge(main_clk) then
         if kb_num = 79 then
            kb_num <= 0;
         else
            kb_num <= kb_num + 1;
         end if;
      end if;
   end process kb_proc;
   kb_pressed_n <= not keys(kb_num);

   dut : entity work.mega65_core
      generic map (
         G_BOARD => "MEGA65_R6"
      )
      port map (
         qnice_clk_i             => qnice_clk,
         qnice_rst_i             => qnice_rst,
         qnice_osm_control_i     => osm,
         qnice_gp_reg_i          => (others => '0'),
         qnice_dev_id_i          => dev_id,
         qnice_dev_addr_i        => dev_addr,
         qnice_dev_data_i        => dev_wdata,
         qnice_dev_data_o        => dev_rdata,
         qnice_dev_ce_i          => dev_ce,
         qnice_dev_we_i          => dev_we,
         qnice_dev_wait_o        => dev_wait,
         hr_clk_i                => hr_clk,
         hr_rst_i                => qnice_rst,
         hr_core_write_o         => open,
         hr_core_read_o          => open,
         hr_core_address_o       => open,
         hr_core_writedata_o     => open,
         hr_core_byteenable_o    => open,
         hr_core_burstcount_o    => open,
         hr_core_readdata_i      => (others => '0'),
         hr_core_readdatavalid_i => '0',
         hr_core_waitrequest_i   => '0',
         hr_high_i               => '0',
         hr_low_i                => '0',
         clk_i                   => clk_100,
         main_clk_o              => main_clk,
         main_rst_o              => main_rst,
         main_reset_m2m_i        => '1',              -- the Lynx held in reset
         main_reset_core_i       => '1',
         main_pause_core_i       => '0',
         main_osm_control_i      => osm,
         main_qnice_gp_reg_i     => (others => '0'),
         main_kb_key_num_i       => kb_num,
         main_kb_key_pressed_n_i => kb_pressed_n,
         main_drive_led_o        => drive_led,
         main_drive_led_col_o    => drive_led_col,
         main_joy_1_up_n_i       => j1(4),
         main_joy_1_down_n_i     => j1(3),
         main_joy_1_left_n_i     => j1(2),
         main_joy_1_right_n_i    => j1(1),
         main_joy_1_fire_n_i     => j1(0),
         main_joy_2_up_n_i       => j2(4),
         main_joy_2_down_n_i     => j2(3),
         main_joy_2_left_n_i     => j2(2),
         main_joy_2_right_n_i    => j2(1),
         main_joy_2_fire_n_i     => j2(0),
         main_pot1_x_i           => pot1_x,
         main_pot1_y_i           => pot1_y,
         main_pot2_x_i           => pot2_x,
         main_pot2_y_i           => pot2_y,
         main_rtc_i              => (others => '0'),
         iec_clk_n_i             => '1',
         iec_data_n_i            => '1',
         iec_srq_n_i             => '1',
         cart_dma_i              => '1',
         cart_reset_i            => '1',
         cart_game_i             => '1',
         cart_exrom_i            => '1',
         cart_nmi_i              => '1',
         cart_irq_i              => '1',
         cart_roml_i             => '0',
         cart_romh_i             => '0',
         cart_ba_i               => '1',
         cart_rw_i               => '1',
         cart_io1_i              => '1',
         cart_io2_i              => '1',
         cart_a_i                => (others => '0'),
         cart_d_i                => (others => '0')
      ); -- dut

   stim_proc : process
      alias lynx_joy is << signal .tb_m65pad.dut.main_inst.joy : std_logic_vector(9 downto 0) >>;

      -- the lines of the sticks, as names
      constant L_UP    : natural := 4;
      constant L_DOWN  : natural := 3;
      constant L_LEFT  : natural := 2;
      constant L_RIGHT : natural := 1;
      constant L_FIRE  : natural := 0;

      variable errors  : natural := 0;

      procedure say(s : string) is
         variable l : line;
      begin
         write(l, integer'image(now / 1 us) & " us: " & s);
         writeline(output, l);
      end procedure say;

      procedure check(what : string; good : boolean) is
      begin
         if good then
            say("tb_m65pad: " & what & ": ok");
         else
            say("tb_m65pad: ERROR: " & what);
            errors := errors + 1;
            if G_STOP then
               say("tb_m65pad: END FAIL (" & integer'image(errors) & " errors, stopped at the first)");
               std.env.finish;
            end if;
         end if;
      end procedure check;

      function bits(v : std_logic_vector) return string is
      begin
         return to_string(v);
      end function bits;

      -- one access of the Shell to the register of the stick test screen (window 0)
      procedure q_access(a : natural; we : std_logic; wd : std_logic_vector(15 downto 0);
                         rd : out std_logic_vector(15 downto 0)) is
      begin
         for i in 1 to 22 loop
            wait until rising_edge(qnice_clk);
         end loop;
         if dev_id /= C_DEV_LYNX_PAD then
            dev_id <= C_DEV_LYNX_PAD;
            wait until rising_edge(qnice_clk);
            wait until rising_edge(qnice_clk);
         end if;
         dev_addr  <= std_logic_vector(to_unsigned(a, 28));
         dev_wdata <= wd;
         dev_we    <= we;
         dev_ce    <= '1';
         wait until rising_edge(qnice_clk);              -- the devices act on the falling edge
         while dev_wait = '1' loop
            wait until rising_edge(qnice_clk);
         end loop;
         rd     := dev_rdata;
         dev_ce <= '0';
         dev_we <= '0';
      end procedure q_access;

      procedure q_write(a : natural; wd : std_logic_vector(15 downto 0)) is
         variable dummy : std_logic_vector(15 downto 0);
      begin
         q_access(a, '1', wd, dummy);
         wait for 1 us;                                  -- the control bits into the core clock
      end procedure q_write;

      procedure q_check(a : natural; want : std_logic_vector(15 downto 0); what : string) is
         variable r : std_logic_vector(15 downto 0);
      begin
         wait for 1 us;                                  -- the words into the QNICE clock
         q_access(a, '0', x"0000", r);
         check(what & ": register " & integer'image(a) & " = " & to_hstring(r) &
               " (expected " & to_hstring(want) & ")", r = want);
      end procedure q_check;

      -- the word of the register under a mask
      procedure q_mask(a : natural; mask : std_logic_vector(15 downto 0);
                       want : std_logic_vector(15 downto 0); what : string) is
         variable r : std_logic_vector(15 downto 0);
      begin
         wait for 1 us;
         q_access(a, '0', x"0000", r);
         check(what & ": register " & integer'image(a) & " = " & to_hstring(r) & ", under the mask " &
               to_hstring(mask) & " expected " & to_hstring(want), (r and mask) = want);
      end procedure q_mask;

      procedure joy_is(want : std_logic_vector(9 downto 0); what : string) is
      begin
         wait for 3 us;                                  -- two scans of the keyboard and more
         check(what & ": joy " & bits(lynx_joy) & " (expected " & bits(want) & ")", lynx_joy = want);
      end procedure joy_is;

      procedure key(k : natural; want : std_logic_vector(9 downto 0); what : string) is
      begin
         keys(k) <= '1';
         joy_is(want, what);
         keys(k) <= '0';
         joy_is(J_NONE, what & ", released");
      end procedure key;

      -- a key with the test screen open: nothing for the Lynx, register 8 shows it
      procedure key8(k : natural; want8 : std_logic_vector(15 downto 0); what : string) is
      begin
         keys(k) <= '1';
         joy_is(J_NONE, what & ": not to the Lynx");
         q_check(8, want8, what);
         keys(k) <= '0';
         joy_is(J_NONE, what & ", released");
         q_check(8, x"0000", what & ", released");
      end procedure key8;

      -- register 8 while a key is held (the screen open or not)
      procedure reg8(k : natural; want8 : std_logic_vector(15 downto 0); what : string) is
      begin
         keys(k) <= '1';
         wait for 3 us;                                  -- two scans of the keyboard and more
         q_check(8, want8, what);
         keys(k) <= '0';
         wait for 3 us;
      end procedure reg8;

      procedure line1(l : natural; want : std_logic_vector(9 downto 0); what : string) is
      begin
         j1(l) <= '0';
         joy_is(want, what);
         j1(l) <= '1';
         joy_is(J_NONE, what & ", released");
      end procedure line1;

      procedure line2(l : natural; want : std_logic_vector(9 downto 0); what : string) is
      begin
         j2(l) <= '0';
         joy_is(want, what);
         j2(l) <= '1';
         joy_is(J_NONE, what & ", released");
      end procedure line2;

      -- a radio list of the menu: its first line, its size, the selected line
      procedure sel(first : natural; count : natural; s : natural) is
      begin
         for i in 0 to count - 1 loop
            osm(first + i) <= '1' when i = s else '0';
         end loop;
         wait for 1 us;
      end procedure sel;

   begin
      -- the Shell at the start: the defaults of the menu (OPTM_G_STDSEL), then the QNICE reset
      -- ends (the register is cleared by it)
      sel(M_PAD1, 6, 1);
      sel(M_PAD2, 6, 1);
      sel(M_FIRE, 6, 0);
      sel(M_B2, 6, 1);
      sel(M_B3, 6, 2);
      sel(M_SELECT, 6, 3);
      sel(M_START, 6, 4);
      sel(M_KEY_A, 13, 1);
      sel(M_KEY_B, 13, 0);
      sel(M_KEY_O1, 13, 9);
      sel(M_KEY_O2, 13, 10);
      sel(M_KEY_P, 13, 12);
      wait for 2 us;
      qnice_rst <= '0';
      wait until main_rst = '0' for 1 ms;
      check("the core clock runs (main_rst low)", main_rst = '0');
      wait for 5 us;

      say("tb_m65pad: A: the defaults, register 7 still 0");
      key(K_X, J_A, "A: X = A");
      key(K_Z, J_B, "A: Z = B");
      key(K_1, J_OPT1, "A: 1 = Option 1");
      key(K_2, J_OPT2, "A: 2 = Option 2");
      key(K_RETURN, J_PAUSE, "A: Return = Pause");
      key(K_TAB, J_FF, "A: Tab = fast-forward");
      key(K_RIGHT, J_RIGHT, "A: cursor right");
      key(K_LEFT, J_LEFT, "A: cursor left");
      key(K_DOWN, J_DOWN, "A: cursor down");
      key(K_UP, J_UP, "A: cursor up");
      key(K_SPACE, J_NONE, "A: Space = nothing");
      line1(L_FIRE, J_NONE, "A: Fire of port 1 before the Shell writes register 7");
      line2(L_UP, J_NONE, "A: up of port 2 before the Shell writes register 7");
      q_check(0, x"0000", "A: the test screen is closed");
      q_check(7, x"0000", "A: no port on");
      q_check(8, x"0000", "A: no key");
      q_check(3, x"0001", "A: port 1 is 2 btn C64");
      q_check(6, x"0001", "A: port 2 is 2 btn C64");

      say("tb_m65pad: B: the Shell writes the CSR into register 7");
      q_write(7, x"FFFF");
      q_check(7, x"0030", "B: register 7 keeps bits 4 and 5");
      line1(L_FIRE, J_A, "B: Fire of port 1 = A");
      line1(L_UP, J_UP, "B: up of port 1");
      line1(L_DOWN, J_DOWN, "B: down of port 1");
      line1(L_LEFT, J_LEFT, "B: left of port 1");
      line1(L_RIGHT, J_RIGHT, "B: right of port 1");
      line2(L_FIRE, J_A, "B: Fire of port 2 = A");
      line2(L_UP, J_UP, "B: up of port 2");
      line2(L_DOWN, J_DOWN, "B: down of port 2");
      line2(L_LEFT, J_LEFT, "B: left of port 2");
      line2(L_RIGHT, J_RIGHT, "B: right of port 2");
      j1(L_FIRE) <= '0';
      q_mask(1, x"01FF", x"0010", "B: Fire of port 1 in its state word");
      q_mask(4, x"01FF", x"0000", "B: nothing in the state word of port 2");
      j1(L_FIRE) <= '1';

      say("tb_m65pad: C: the paddle pins (6 ms at rest first: the guard)");
      wait for 6 ms;
      q_mask(1, x"7E00", x"1400", "C: port 1 at rest: pin 9 and pin 5 open, not ignored");
      pot1_x <= POT_PULLED;
      wait for 6 ms;
      joy_is(J_B, "C: pin 9 of port 1 pulled up = B2 = B");
      q_mask(1, x"7FFF", x"1220", "C: port 1: B2, pin 9 pulled up, pin 5 open");
      q_check(2, x"FF14", "C: port 1: the counts, pin 5 255, pin 9 20");
      q_mask(4, x"01FF", x"0000", "C: nothing in the state word of port 2");
      pot1_y <= POT_PULLED;
      wait for 6 ms;
      joy_is(J_B, "C: pin 5 of port 1 pulled up as well: still B only (2 btn C64 reads no pin 5)");
      pot1_x <= POT_OPEN;
      pot1_y <= POT_OPEN;
      pot2_x <= POT_PULLED;
      wait for 6 ms;
      joy_is(J_B, "C: pin 9 of port 2 pulled up instead = B");
      q_mask(4, x"01FF", x"0020", "C: port 2: B2");
      q_mask(1, x"01FF", x"0000", "C: port 1: nothing");

      say("tb_m65pad: D: the stick test screen");
      q_write(0, x"0001");
      q_check(0, x"0001", "D: the test screen is open");
      joy_is(J_NONE, "D: the B2 of port 2 does not reach the Lynx");
      line1(L_FIRE, J_NONE, "D: Fire of port 1 does not reach the Lynx");
      q_mask(4, x"01FF", x"0020", "D: the register still shows B2 of port 2");
      key8(K_X, x"0010", "D: X, the key of A");
      key8(K_Z, x"0020", "D: Z, the key of B");
      key8(K_1, x"0040", "D: 1, the key of Option 1");
      key8(K_2, x"0080", "D: 2, the key of Option 2");
      key8(K_RETURN, x"0100", "D: Return, the key of Pause");
      key8(K_UP, x"0001", "D: cursor up");
      key8(K_DOWN, x"0002", "D: cursor down");
      key8(K_LEFT, x"0004", "D: cursor left");
      key8(K_RIGHT, x"0008", "D: cursor right");
      key8(K_TAB, x"0000", "D: Tab (fast-forward, not on the screen)");
      key8(K_SPACE, x"0000", "D: Space (no Lynx button at the defaults)");
      keys(K_X) <= '1';
      keys(K_UP) <= '1';
      joy_is(J_NONE, "D: X and cursor up at once: not to the Lynx");
      q_check(8, x"0011", "D: X and cursor up at once");
      keys(K_X) <= '0';
      keys(K_UP) <= '0';
      q_write(0, x"0000");
      joy_is(J_B, "D: closed: B again");
      keys(K_X) <= '1';
      joy_is(J_A or J_B, "D: closed: X = A again (and B2 of port 2)");
      q_check(8, x"0010", "D: closed: register 8 still shows X");
      keys(K_X) <= '0';
      joy_is(J_B, "D: closed: X released");

      say("tb_m65pad: E: the joystick bits of the framework");
      q_write(7, x"0010");
      joy_is(J_NONE, "E: port 2 off: its B2 does not reach the Lynx");
      line1(L_FIRE, J_A, "E: port 1 on: Fire = A");
      q_write(7, x"0000");
      line1(L_FIRE, J_NONE, "E: both off: nothing");
      q_write(7, x"0030");
      joy_is(J_B, "E: both on again: B");
      pot2_x <= POT_OPEN;

      say("tb_m65pad: F: 3 btn C64");
      sel(M_PAD1, 6, 2);
      sel(M_PAD2, 6, 2);
      q_check(3, x"0002", "F: port 1 is 3 btn C64");
      q_check(6, x"0002", "F: port 2 is 3 btn C64");
      wait for 6 ms;
      joy_is(J_NONE, "F: at rest");
      pot1_y <= POT_PULLED;
      wait for 6 ms;
      joy_is(J_OPT1, "F: pin 5 of port 1 pulled up = B3 = Option 1");
      q_mask(1, x"01FF", x"0040", "F: port 1: B3");
      pot1_y <= POT_OPEN;
      wait for 6 ms;
      joy_is(J_NONE, "F: released");

      say("tb_m65pad: G: the lists changed");
      sel(M_FIRE, 6, 4);                                 -- Pause
      sel(M_B2, 6, 5);                                   -- Nothing
      sel(M_B3, 6, 0);                                   -- A
      sel(M_SELECT, 6, 1);                               -- B
      sel(M_START, 6, 2);                                -- Option 1
      sel(M_KEY_A, 13, 11);                              -- Space
      sel(M_KEY_B, 13, 7);                               -- Q
      sel(M_KEY_O1, 13, 2);                              -- C
      sel(M_KEY_O2, 13, 8);                              -- W
      sel(M_KEY_P, 13, 5);                               -- S
      key(K_SPACE, J_A, "G: Space = A");
      key(K_Q, J_B, "G: Q = B");
      key(K_C, J_OPT1, "G: C = Option 1");
      key(K_W, J_OPT2, "G: W = Option 2");
      key(K_S, J_PAUSE, "G: S = Pause");
      key(K_X, J_NONE, "G: X = nothing");
      key(K_Z, J_NONE, "G: Z = nothing");
      key(K_1, J_NONE, "G: 1 = nothing");
      key(K_2, J_NONE, "G: 2 = nothing");
      key(K_RETURN, J_NONE, "G: Return = nothing");
      key(K_A, J_NONE, "G: A = nothing");
      key(K_TAB, J_FF, "G: Tab = fast-forward still");
      reg8(K_SPACE, x"0010", "G: register 8: Space is the key of A");
      reg8(K_S, x"0100", "G: register 8: S is the key of Pause");
      reg8(K_X, x"0000", "G: register 8: X is no key any more");
      line1(L_FIRE, J_PAUSE, "G: Fire of port 1 = Pause");
      line2(L_FIRE, J_PAUSE, "G: Fire of port 2 = Pause");
      pot2_x <= POT_PULLED;
      pot2_y <= POT_PULLED;
      wait for 6 ms;
      joy_is(J_A, "G: pins 9 and 5 of port 2 pulled up: B2 = Nothing, B3 = A");
      pot2_x <= POT_OPEN;
      pot2_y <= POT_OPEN;
      wait for 6 ms;                                     -- a pin's button ends with its run too
      joy_is(J_NONE, "G: pins of port 2 open again");
      sel(M_PAD1, 6, 3);                                 -- 5 btn C64
      j1(L_UP) <= '0';
      j1(L_DOWN) <= '0';
      joy_is(J_B, "G: port 1 5 btn C64: up + down = Select = B");
      j1(L_UP) <= '1';
      j1(L_DOWN) <= '1';
      j1(L_LEFT) <= '0';
      j1(L_RIGHT) <= '0';
      joy_is(J_OPT1, "G: port 1 5 btn C64: left + right = Start = Option 1");
      j1(L_LEFT) <= '1';
      j1(L_RIGHT) <= '1';
      joy_is(J_NONE, "G: released");
      j2(L_UP) <= '0';
      j2(L_DOWN) <= '0';
      joy_is(J_UP or J_DOWN, "G: port 2 still 3 btn C64: up + down = up and down");
      j2(L_UP) <= '1';
      j2(L_DOWN) <= '1';
      joy_is(J_NONE, "G: released");
      q_check(3, x"0003", "G: port 1 is 5 btn C64");
      q_check(6, x"0002", "G: port 2 is 3 btn C64");

      say("tb_m65pad: H: a list without a set bit, the defaults again");
      osm(M_FIRE + 4) <= '0';                            -- the Fire list: no bit set
      wait for 1 us;
      line1(L_FIRE, J_PAUSE, "H: no bit in the Fire list: still Pause");
      sel(M_FIRE, 6, 0);
      sel(M_B2, 6, 1);
      sel(M_B3, 6, 2);
      sel(M_SELECT, 6, 3);
      sel(M_START, 6, 4);
      sel(M_KEY_A, 13, 1);
      sel(M_KEY_B, 13, 0);
      sel(M_KEY_O1, 13, 9);
      sel(M_KEY_O2, 13, 10);
      sel(M_KEY_P, 13, 12);
      sel(M_PAD1, 6, 1);
      sel(M_PAD2, 6, 1);
      key(K_X, J_A, "H: X = A again");
      key(K_Z, J_B, "H: Z = B again");
      key(K_1, J_OPT1, "H: 1 = Option 1 again");
      key(K_2, J_OPT2, "H: 2 = Option 2 again");
      key(K_RETURN, J_PAUSE, "H: Return = Pause again");
      key(K_S, J_NONE, "H: S = nothing again");
      line2(L_FIRE, J_A, "H: Fire of port 2 = A again");

      say("tb_m65pad: I: the QNICE reset");
      qnice_rst <= '1';
      wait for 1 us;
      qnice_rst <= '0';
      wait for 2 us;
      q_check(7, x"0000", "I: register 7 cleared");
      line1(L_FIRE, J_NONE, "I: Fire of port 1 reaches nothing");
      q_write(7, x"0030");
      line1(L_FIRE, J_A, "I: register 7 written again: Fire = A");

      wait for 1 us;
      if errors = 0 then
         say("tb_m65pad: END PASS");
      else
         say("tb_m65pad: END FAIL (" & integer'image(errors) & " errors)");
      end if;
      std.env.finish;
   end process stim_proc;

end architecture sim;
