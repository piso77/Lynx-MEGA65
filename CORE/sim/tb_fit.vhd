----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65: xsim only
--
-- tb_fit: prints the output rectangle of lynx_hdmi_fit.vhd for every HDMI mode and both
-- orientations ("FIT <mode> <portrait> <hmin> <hmax> <vmin> <vmax>"); fit_test.sh compares the
-- lines with its own computation.
--
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;
   use std.textio.all;

library work;
   use work.video_modes_pkg.all;

entity tb_fit is
end entity tb_fit;

architecture sim of tb_fit is
   signal mode     : video_mode_type := C_VIDEO_HDMI_16_9_50;
   signal portrait : std_logic := '0';
   signal rect     : std_logic_vector(47 downto 0);
begin

   i_fit : entity work.lynx_hdmi_fit
      port map (
         video_mode_i => mode,
         portrait_i   => portrait,
         rect_o       => rect
      );

   process
      variable l : line;
   begin
      for m in video_mode_type loop
         for p in 0 to 1 loop
            mode     <= m;
            portrait <= '1' when p = 1 else '0';
            wait for 1 ns;
            write(l, string'("FIT ") & video_mode_type'image(m) & " " & integer'image(p) & " " &
                     integer'image(to_integer(unsigned(rect(47 downto 36)))) & " " &
                     integer'image(to_integer(unsigned(rect(35 downto 24)))) & " " &
                     integer'image(to_integer(unsigned(rect(23 downto 12)))) & " " &
                     integer'image(to_integer(unsigned(rect(11 downto  0)))));
            writeline(output, l);
         end loop;
      end loop;
      wait;
   end process;

end architecture sim;
