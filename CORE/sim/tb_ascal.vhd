----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65: xsim only
--
-- tb_ascal: the HDMI half of the digital pipeline of M2M (M2M/vhdl/av_pipeline/digital_pipeline
-- .vhd) for the bench tb_lynx.sv: ascal with the generics of digital_pipeline, the output
-- timing of one HDMI mode from video_modes_pkg (mode_i 0 = 720p 60 Hz, 1 = 576p 50 Hz 4:3),
-- the output rectangle of the core (lynx_hdmi_fit.vhd, the real one) and the input window
-- that main.vhd gives (iwin_i, bit 48 = use it). ascal's Avalon port goes out to the memory
-- model of the bench. Mode 0 of ascal: nearest neighbour, one buffer (as the framework with
-- qnice_ascal_triplebuf_o = '0' and "No Filter").
--
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

library work;
   use work.video_modes_pkg.all;

entity tb_ascal is
   port (
      mode_i            : in  integer;                       -- 0 = 720p 60 Hz, 1 = 576p 50 Hz (4:3)
      portrait_i        : in  std_logic;
      zoom_i            : in  std_logic;                     -- "HDMI: Zoom-in" (the fit)
      reset_na_i        : in  std_logic;

      i_clk             : in  std_logic;
      i_ce              : in  std_logic;
      i_r               : in  std_logic_vector(7 downto 0);
      i_g               : in  std_logic_vector(7 downto 0);
      i_b               : in  std_logic_vector(7 downto 0);
      i_hs              : in  std_logic;
      i_vs              : in  std_logic;
      i_de              : in  std_logic;
      iwin_i            : in  std_logic_vector(48 downto 0);

      o_clk             : in  std_logic;
      o_r               : out std_logic_vector(7 downto 0);
      o_g               : out std_logic_vector(7 downto 0);
      o_b               : out std_logic_vector(7 downto 0);
      o_hs              : out std_logic;
      o_vs              : out std_logic;
      o_de              : out std_logic;
      orect_o           : out std_logic_vector(48 downto 0);

      avl_clk           : in  std_logic;
      avl_waitrequest   : in  std_logic;
      avl_readdata      : in  std_logic_vector(127 downto 0);
      avl_readdatavalid : in  std_logic;
      avl_burstcount    : out std_logic_vector(7 downto 0);
      avl_writedata     : out std_logic_vector(127 downto 0);
      avl_address       : out std_logic_vector(18 downto 0);
      avl_write         : out std_logic;
      avl_read          : out std_logic;
      avl_byteenable    : out std_logic_vector(15 downto 0)
   );
end entity tb_ascal;

architecture sim of tb_ascal is

   signal vm        : video_modes_t;
   signal vid_mode     : video_mode_type;
   signal rect      : std_logic_vector(47 downto 0);
   signal orect     : std_logic_vector(48 downto 0);
   signal hmin, hmax, vmin, vmax : integer;
   signal r, g, b   : unsigned(7 downto 0);

begin

   vm    <= C_HDMI_720p_60 when mode_i = 0 else C_HDMI_576p_50;
   vid_mode <= C_VIDEO_HDMI_16_9_60 when mode_i = 0 else C_VIDEO_HDMI_4_3_50;

   i_fit : entity work.lynx_hdmi_fit
      port map (
         video_mode_i => vid_mode,
         portrait_i   => portrait_i,
         rect_o       => rect
      );

   -- as mega65.vhd and digital_pipeline.vhd: the fit with Zoom-in, else the 4:3 placement
   orect   <= zoom_i & rect;
   orect_o <= orect;
   hmin <= to_integer(unsigned(orect(47 downto 36))) when orect(48) = '1' else
           (vm.H_PIXELS - vm.V_PIXELS * 4 / 3) / 2 when mode_i = 0 else 0;
   hmax <= to_integer(unsigned(orect(35 downto 24))) when orect(48) = '1' else
           (vm.H_PIXELS + vm.V_PIXELS * 4 / 3) / 2 - 1 when mode_i = 0 else vm.H_PIXELS - 1;
   vmin <= to_integer(unsigned(orect(23 downto 12))) when orect(48) = '1' else 0;
   vmax <= to_integer(unsigned(orect(11 downto  0))) when orect(48) = '1' else vm.V_PIXELS - 1;

   i_ascal : entity work.ascal
      generic map (
         MASK         => x"ff",
         RAMBASE      => (others => '0'),
         RAMSIZE      => to_unsigned(2**20, 32),
         INTER        => false,
         HEADER       => false,
         DOWNSCALE    => false,
         DOWNSCALE_NN => true,
         BYTESWAP     => true,
         ADAPTIVE     => true,
         PALETTE      => false,
         PALETTE2     => false,
         FRAC         => 6,
         OHRES        => 2048,
         IHRES        => 1024,
         N_DW         => 128,
         N_AW         => 19,
         N_BURST      => 128
      )
      port map (
         i_r               => unsigned(i_r),
         i_g               => unsigned(i_g),
         i_b               => unsigned(i_b),
         i_hs              => i_hs,
         i_vs              => i_vs,
         i_fl              => '0',
         i_de              => i_de,
         i_ce              => i_ce,
         i_clk             => i_clk,
         o_r               => r,
         o_g               => g,
         o_b               => b,
         o_hs              => o_hs,
         o_vs              => o_vs,
         o_de              => o_de,
         o_vbl             => open,
         o_ce              => '1',
         o_clk             => o_clk,
         o_border          => x"000000",
         o_fb_ena          => '0',
         o_fb_hsize        => 0,
         o_fb_vsize        => 0,
         o_fb_format       => "000101",
         o_fb_base         => x"0000_0000",
         o_fb_stride       => (others => '0'),
         pal1_clk          => '0',
         pal1_dw           => x"000000000000",
         pal1_dr           => open,
         pal1_a            => "0000000",
         pal1_wr           => '0',
         pal_n             => '0',
         pal2_clk          => '0',
         pal2_dw           => x"000000",
         pal2_dr           => open,
         pal2_a            => "00000000",
         pal2_wr           => '0',
         o_lltune          => open,
         iauto             => not iwin_i(48),
         himin             => to_integer(unsigned(iwin_i(47 downto 36))),
         himax             => to_integer(unsigned(iwin_i(35 downto 24))),
         vimin             => to_integer(unsigned(iwin_i(23 downto 12))),
         vimax             => to_integer(unsigned(iwin_i(11 downto  0))),
         i_hdmax           => open,
         i_vdmax           => open,
         run               => '1',
         freeze            => '0',
         mode              => "00000",
         htotal            => vm.H_PIXELS + vm.H_FP + vm.H_PULSE + vm.H_BP,
         hsstart           => vm.H_PIXELS + vm.H_FP,
         hsend             => vm.H_PIXELS + vm.H_FP + vm.H_PULSE,
         hdisp             => vm.H_PIXELS,
         vtotal            => vm.V_PIXELS + vm.V_FP + vm.V_PULSE + vm.V_BP,
         vsstart           => vm.V_PIXELS + vm.V_FP,
         vsend             => vm.V_PIXELS + vm.V_FP + vm.V_PULSE,
         vdisp             => vm.V_PIXELS,
         hmin              => hmin,
         hmax              => hmax,
         vmin              => vmin,
         vmax              => vmax,
         format            => "01",
         poly_clk          => '0',
         poly_dw           => (others => '0'),
         poly_a            => (others => '0'),
         poly_wr           => '0',
         avl_clk           => avl_clk,
         avl_waitrequest   => avl_waitrequest,
         avl_readdata      => avl_readdata,
         avl_readdatavalid => avl_readdatavalid,
         avl_burstcount    => avl_burstcount,
         avl_writedata     => avl_writedata,
         avl_address       => avl_address,
         avl_write         => avl_write,
         avl_read          => avl_read,
         avl_byteenable    => avl_byteenable,
         reset_na          => reset_na_i
      );

   o_r <= std_logic_vector(r);
   o_g <= std_logic_vector(g);
   o_b <= std_logic_vector(b);

end architecture sim;
