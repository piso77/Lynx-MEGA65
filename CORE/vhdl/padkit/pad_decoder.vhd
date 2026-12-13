----------------------------------------------------------------------------------
-- padkit: the stick decoder of one MEGA65 joystick port (MiSTer2MEGA65)
--
-- It turns what the M2M framework gives the core of one port (the debounced
-- lines and the two paddle pins) into the virtual pad: up, down, left, right,
-- Fire, B2, B3, Select, Start (active high, bits in pad_pkg.vhd).
--
-- The paddle pins (pin 9 and pin 5) carry the second and third button of a
-- stick. Every 1 ms each pin is put in a class by its count (the SID-style
-- count of the framework's paddle reader: how long the pin stays low after
-- the drain; an open pin counts to 255, a pin that something pulls up stays
-- near 0, as JOYMON shows them at $D620-$D623):
--
--   below 128   pulled up
--   192 and up  open
--   128 - 191   the middle: the last class stays and the run starts again
--
-- A class counts only after 4 ms in a row of it (the run). The style of the
-- stick type says which class is "pressed": C64 style pressed = pulled up
-- (rest = open), Amiga style pressed = open (rest = pulled up).
--
-- The guard: a pin's button counts only once that pin has been seen at rest
-- (its rest class confirmed) since the stick type was last set (a change of
-- type_i or the reset). A pin that is never at rest is "ignored", for the
-- test screen. There are no timers besides the 1 ms tick.
--
-- The stick types (type_i, constants STICK_* in pad_pkg.vhd):
--   1 button             no pin is read
--   2 buttons C64/Amiga  pin 9 = B2
--   3 buttons C64/Amiga  pin 9 = B2, pin 5 = B3
--   5 buttons C64        as 3 buttons C64, and up+down = Select,
--                        left+right = Start; the d-pad then reports neither
--                        of those two directions
--   anything else        1 button
--
-- Known and wanted: a port in Amiga style reads B2 (and B3) pressed when its
-- adapter is unplugged after the pins were seen at rest (open = pressed).
--
-- The pots: the framework (M2M/vhdl/qnice_wrapper.vhd) gives the core 255
-- minus the count (main_potN_x_i = pin 9, main_potN_y_i = pin 5); connect them
-- as they are: the decoder turns them back into the count. Each bit of a pot
-- crosses into the core clock on its own, so a sample may be torn while the
-- value changes (every ~0.5 ms); one torn sample only restarts a run.
--
-- Paolo Pisati, 2026, GPL v3
----------------------------------------------------------------------------------

library ieee;
use ieee.std_logic_1164.all;
use ieee.numeric_std.all;

use work.pad_pkg.all;

entity pad_decoder is
   generic (
      G_CLK_HZ   : positive := 64_166_667             -- the core clock in Hz
   );
   port (
      clk_i      : in  std_logic;                     -- the core clock
      reset_i    : in  std_logic;                     -- synchronous

      -- the debounced lines of the framework (main_joy_N_*_n_i), active low
      up_n_i     : in  std_logic;
      down_n_i   : in  std_logic;
      left_n_i   : in  std_logic;
      right_n_i  : in  std_logic;
      fire_n_i   : in  std_logic;

      -- the pots of the framework: pin 9 = main_potN_x_i, pin 5 = main_potN_y_i
      pot9_i     : in  std_logic_vector(7 downto 0);
      pot5_i     : in  std_logic_vector(7 downto 0);

      -- the stick type of the port (STICK_*)
      type_i     : in  std_logic_vector(2 downto 0);

      -- the virtual pad, active high (PAD_*)
      pad_o      : out std_logic_vector(PAD_BITS - 1 downto 0);

      -- for the test screen: the count at the last tick (open = 255), the
      -- confirmed class (CLASS_*) and "ignored" (the type reads the pin and
      -- it was never seen at rest since the type was set)
      raw9_o     : out std_logic_vector(7 downto 0);
      raw5_o     : out std_logic_vector(7 downto 0);
      class9_o   : out std_logic_vector(1 downto 0);
      class5_o   : out std_logic_vector(1 downto 0);
      ignored9_o : out std_logic;
      ignored5_o : out std_logic
   );
end entity pad_decoder;

architecture rtl of pad_decoder is

   constant C_TICK    : positive := G_CLK_HZ / 1000;  -- core clocks per ms
   constant C_CONFIRM : positive := 4;                -- ticks in a row

   type pin_t is record
      raw     : std_logic_vector(7 downto 0);         -- the count at the last tick
      run_cls : std_logic_vector(1 downto 0);         -- the class of the run
      run_len : natural range 0 to C_CONFIRM;         -- ticks of the run
      stable  : std_logic_vector(1 downto 0);         -- the confirmed class
      armed   : std_logic;                            -- seen at rest since the type was set
   end record pin_t;

   constant C_PIN_RESET : pin_t := (raw => x"FF", run_cls => CLASS_NONE, run_len => 0,
                                    stable => CLASS_NONE, armed => '0');

   -- below 128 pulled up, 192 and up open, the middle: none
   function class_of(count : std_logic_vector(7 downto 0)) return std_logic_vector is
   begin
      if unsigned(count) < 128 then
         return CLASS_PULLED;
      elsif unsigned(count) >= 192 then
         return CLASS_OPEN;
      else
         return CLASS_NONE;
      end if;
   end function class_of;

   -- the class of a pin at rest in the style of the type (none: no style)
   function rest_of(t : std_logic_vector(2 downto 0)) return std_logic_vector is
   begin
      if t = STICK_2_C64 or t = STICK_3_C64 or t = STICK_5_C64 then
         return CLASS_OPEN;
      elsif t = STICK_2_AMIGA or t = STICK_3_AMIGA then
         return CLASS_PULLED;
      else
         return CLASS_NONE;
      end if;
   end function rest_of;

   -- one tick of a pin: the run, the confirmed class and the guard
   function pin_tick(p : pin_t; pot : std_logic_vector(7 downto 0);
                     rest : std_logic_vector(1 downto 0)) return pin_t is
      variable r   : pin_t;
      variable cls : std_logic_vector(1 downto 0);
   begin
      r     := p;
      r.raw := not pot;                               -- the framework gives 255 - count
      cls   := class_of(not pot);
      if cls = CLASS_NONE then                        -- the middle: the class stays,
         r.run_len := 0;                              -- the run starts again
      else
         if cls /= p.run_cls then
            r.run_cls := cls;
            r.run_len := 1;
         elsif p.run_len < C_CONFIRM then
            r.run_len := p.run_len + 1;
         end if;
         if r.run_len = C_CONFIRM then
            r.stable := cls;
            if cls = rest then
               r.armed := '1';
            end if;
         end if;
      end if;
      return r;
   end function pin_tick;

   signal tick_cnt : natural range 0 to C_TICK - 1 := 0;
   signal tick     : std_logic := '0';
   signal type_r   : std_logic_vector(2 downto 0) := STICK_1;
   signal pin9     : pin_t := C_PIN_RESET;
   signal pin5     : pin_t := C_PIN_RESET;

begin

   p_tick : process (clk_i)
   begin
      if rising_edge(clk_i) then
         tick <= '0';
         if tick_cnt = C_TICK - 1 then
            tick_cnt <= 0;
            tick     <= '1';
         else
            tick_cnt <= tick_cnt + 1;
         end if;
         if reset_i = '1' then
            tick_cnt <= 0;
            tick     <= '0';
         end if;
      end if;
   end process p_tick;

   p_pins : process (clk_i)
      variable v9, v5 : pin_t;
   begin
      if rising_edge(clk_i) then
         v9 := pin9;
         v5 := pin5;
         if tick = '1' then
            v9 := pin_tick(pin9, pot9_i, rest_of(type_r));
            v5 := pin_tick(pin5, pot5_i, rest_of(type_r));
         end if;
         if type_i /= type_r then                     -- a new type: the guard again
            v9.armed := '0';
            v5.armed := '0';
         end if;
         type_r <= type_i;
         pin9   <= v9;
         pin5   <= v5;
         if reset_i = '1' then
            pin9 <= C_PIN_RESET;
            pin5 <= C_PIN_RESET;
         end if;
      end if;
   end process p_pins;

   p_pad : process (clk_i)
      variable reads9, reads5 : boolean;
      variable pressed        : std_logic_vector(1 downto 0);
      variable up, down, left, right, five, sel, start : std_logic;
   begin
      if rising_edge(clk_i) then
         reads9 := type_r = STICK_2_C64 or type_r = STICK_3_C64 or type_r = STICK_5_C64 or
                   type_r = STICK_2_AMIGA or type_r = STICK_3_AMIGA;
         reads5 := type_r = STICK_3_C64 or type_r = STICK_5_C64 or type_r = STICK_3_AMIGA;
         if type_r = STICK_2_AMIGA or type_r = STICK_3_AMIGA then
            pressed := CLASS_OPEN;
         else
            pressed := CLASS_PULLED;
         end if;

         up    := not up_n_i;
         down  := not down_n_i;
         left  := not left_n_i;
         right := not right_n_i;
         five  := '0';
         if type_r = STICK_5_C64 then
            five := '1';
         end if;
         sel   := five and up and down;
         start := five and left and right;

         pad_o             <= (others => '0');
         pad_o(PAD_UP)     <= up and not sel;
         pad_o(PAD_DOWN)   <= down and not sel;
         pad_o(PAD_LEFT)   <= left and not start;
         pad_o(PAD_RIGHT)  <= right and not start;
         pad_o(PAD_FIRE)   <= not fire_n_i;
         pad_o(PAD_SELECT) <= sel;
         pad_o(PAD_START)  <= start;
         if reads9 and pin9.armed = '1' and pin9.stable = pressed then
            pad_o(PAD_B2) <= '1';
         end if;
         if reads5 and pin5.armed = '1' and pin5.stable = pressed then
            pad_o(PAD_B3) <= '1';
         end if;

         ignored9_o <= '0';
         ignored5_o <= '0';
         if reads9 and pin9.armed = '0' then
            ignored9_o <= '1';
         end if;
         if reads5 and pin5.armed = '0' then
            ignored5_o <= '1';
         end if;
      end if;
   end process p_pad;

   raw9_o   <= pin9.raw;
   raw5_o   <= pin5.raw;
   class9_o <= pin9.stable;
   class5_o <= pin5.stable;

end architecture rtl;
