----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65
--
-- HDMI fit of the Lynx picture: the output rectangle of ascal (its hmin, hmax, vmin, vmax,
-- inclusive) for every HDMI mode of the framework, for the landscape picture (160 x 102 Lynx
-- pixels: Orientation Horz, single or double size) or the portrait one (102 x 160: Vert and
-- Vert180). The Lynx pixel is square, so the picture is 80:51 (or 51:80).
--
-- The rectangle is the largest one of the picture's shape that the screen holds, centred:
-- landscape fills the width or the height, portrait the height. The shape of the screen is the
-- aspect of the mode's InfoFrame (4:3 or 16:9), except the "5:4" 576p mode, which M2M means for
-- a 5:4 monitor that shows the 720 x 576 pixels square. On a screen with square pixels an
-- integer scale is taken instead when it reaches 98 % of that size: 720p landscape 7x = 1120 x
-- 714 (not 1129 x 720), 640 x 480 4x and 3x, 800 x 600 landscape 5x.
--
--    mode                 landscape                   portrait
--    720p 50/60 Hz        1120 x 714 at (80, 3)       459 x 720 at (410, 0)
--    576p 4:3             720 x 490 at (0, 43)        344 x 576 at (188, 0)
--    576p 5:4             720 x 459 at (0, 58)        367 x 576 at (176, 0)
--    640 x 480            640 x 408 at (0, 36)        306 x 480 at (167, 0)
--    720 x 480            720 x 408 at (0, 36)        344 x 480 at (188, 0)
--    800 x 600            800 x 510 at (0, 45)        383 x 600 at (208, 0)
--
-- Every rectangle is a constant of the elaboration; the hardware is a 14-way mux.
--
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

library work;
   use work.video_modes_pkg.all;

entity lynx_hdmi_fit is
   port (
      video_mode_i : in    video_mode_type;                    -- the HDMI mode of the menu
      portrait_i   : in    std_logic;                          -- Orientation Vert or Vert180
      rect_o       : out   std_logic_vector(47 downto 0)       -- hmin(47:36) hmax(35:24) vmin(23:12) vmax(11:0)
   );
end entity lynx_hdmi_fit;

architecture synthesis of lynx_hdmi_fit is

   -- the HDMI modes in the order of VIDEO_MODE_VECTOR in M2M/vhdl/framework.vhd (keep in step)
   type   modes_t is array (0 to 6) of video_modes_t;
   constant C_MODES : modes_t := (
      C_HDMI_720p_50,        -- 0 C_VIDEO_HDMI_16_9_50
      C_HDMI_720p_60,        -- 1 C_VIDEO_HDMI_16_9_60
      C_HDMI_576p_50,        -- 2 C_VIDEO_HDMI_4_3_50
      C_HDMI_576p_50,        -- 3 C_VIDEO_HDMI_5_4_50
      C_HDMI_640x480p_60,    -- 4 C_VIDEO_HDMI_640_60
      C_HDMI_720x480p_5994,  -- 5 C_VIDEO_HDMI_720_5994
      C_SVGA_800_600_60);    -- 6 C_VIDEO_SVGA_800_60

   type   rects_t is array (0 to 6) of std_logic_vector(47 downto 0);

   pure function fit (vm : video_modes_t; idx : natural; src_w, src_h : positive)
      return std_logic_vector is
      variable fw, fh : positive;                              -- the physical shape of the screen
      variable w, h   : natural;
      variable n      : natural;
      variable l, t   : natural;
   begin
      if idx = 3 then                                         -- the "5:4" mode: square pixels
         fw := 5;  fh := 4;
      elsif vm.ASPECT = "10" then
         fw := 16; fh := 9;
      else
         fw := 4;  fh := 3;
      end if;
      -- fill the height: one screen pixel is (fw * V) / (fh * H) as wide as it is high
      w := (src_w * fh * vm.H_PIXELS + (src_h * fw) / 2) / (src_h * fw);
      h := vm.V_PIXELS;
      if w > vm.H_PIXELS then                                 -- too wide: fill the width
         w := vm.H_PIXELS;
         h := (fw * vm.V_PIXELS * src_h + (fh * src_w) / 2) / (fh * src_w);
      end if;
      -- square screen pixels: an integer scale when it reaches 98 % of the height found
      if fw * vm.V_PIXELS = fh * vm.H_PIXELS then
         n := vm.H_PIXELS / src_w;
         if vm.V_PIXELS / src_h < n then
            n := vm.V_PIXELS / src_h;
         end if;
         if n >= 1 and n * src_h * 50 >= h * 49 then
            w := n * src_w;
            h := n * src_h;
         end if;
      end if;
      l := (vm.H_PIXELS - w) / 2;
      t := (vm.V_PIXELS - h) / 2;
      return std_logic_vector(to_unsigned(l, 12)) & std_logic_vector(to_unsigned(l + w - 1, 12)) &
             std_logic_vector(to_unsigned(t, 12)) & std_logic_vector(to_unsigned(t + h - 1, 12));
   end function fit;

   pure function make_rects (portrait : boolean) return rects_t is
      variable r : rects_t;
   begin
      for i in 0 to 6 loop
         if portrait then
            r(i) := fit(C_MODES(i), i, 102, 160);
         else
            r(i) := fit(C_MODES(i), i, 160, 102);
         end if;
      end loop;
      return r;
   end function make_rects;

   constant C_LANDSCAPE : rects_t := make_rects(false);
   constant C_PORTRAIT  : rects_t := make_rects(true);

   signal   idx         : natural range 0 to 6;

begin

   idx    <= to_integer(unsigned(video_mode_to_slv(video_mode_i))) mod 7;
   rect_o <= C_PORTRAIT(idx) when portrait_i = '1' else C_LANDSCAPE(idx);

end architecture synthesis;
