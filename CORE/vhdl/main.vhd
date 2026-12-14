----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65
--
-- Wrapper for the MiSTer Atari Lynx core that runs exclusively in the core's clock domain
--
-- lynx_core.sv holds the core (LynxTop) with what the MiSTer emu top adds to it: cartridge
-- memory, framebuffers and the video readout. This file adds what the M2M framework gives:
--   * the MEGA65 keyboard and joysticks as the Lynx controls (keyboard.vhd; P4 step 2: the
--     sticks come as virtual pads of padkit, see mega65.vhd)
--   * the download stream of lynx_loader.vhd (outside: it spans the QNICE clock domain)
--   * video and audio in the form the M2M framework expects
--
-- based on M2M by MJoergen and sy2002 and on MSX-MEGA65
-- based on AtariLynx_MiSTer by Robert Peip (FPGAzumSpass)
-- port done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

library work;
   use work.globals.all;

entity main is
   port (
      clk_main_i             : in    std_logic;    -- 64.1667 MHz (clk.vhd)
      rst_main_i             : in    std_logic;    -- MMCM not locked, synchronized to clk_main_i

      -- A pulse of reset_soft_i needs to be 32 clock cycles long at a minimum
      reset_soft_i           : in    std_logic;
      reset_hard_i           : in    std_logic;

      -- Pull high to pause the core (the on-screen menu is open, OPTM_PAUSE in config.vhd)
      pause_i                : in    std_logic;

      ---------------------------
      -- Configuration options
      ---------------------------
      video_retro15khz_i     : in    std_logic;
      orientation_i          : in    std_logic_vector(1 downto 0);  -- status[11:10]: 0 Horz, 1 Vert, 2 Vert180
      double_size_i          : in    std_logic;                     -- status[15]: "240p mode"
      flickerblend_i         : in    std_logic_vector(1 downto 0);  -- status[31:30]
      buffer_video_i         : in    std_logic;                     -- status[5]
      sync60_i               : in    std_logic;                     -- status[24]
      fps_overlay_i          : in    std_logic;                     -- status[12]
      turbo_i                : in    std_logic;                     -- status[9]
      ff_speed_i             : in    std_logic_vector(1 downto 0);  -- status[33:32]
      ff_sound_i             : in    std_logic;                     -- not status[25]
      pause_in_menu_i        : in    std_logic;                     -- status[26]

      ---------------------------
      -- Lynx I/O ports
      ---------------------------

      -- M2M Keyboard interface
      kb_key_num_i           : in    integer range 0 to 79; -- cycles through all MEGA65 keys
      kb_key_pressed_n_i     : in    std_logic;             -- low active: debounced feedback: is kb_key_num_i pressed right now?

      -- P4 step 2: the sticks of both ports as virtual pads (padkit pad_decoder.vhd in mega65.vhd,
      -- active high, PAD_* of pad_pkg.vhd; nothing pressed while the menu or the stick test screen
      -- is open) and the Sticks and Keys lists: the Lynx button of each stick button (3 bits each, Fire
      -- first) and the key of each Lynx button (4 bits each, A first); see keyboard.vhd
      pad_1_i                : in    std_logic_vector(8 downto 0);
      pad_2_i                : in    std_logic_vector(8 downto 0);
      btn_map_i              : in    std_logic_vector(14 downto 0);
      key_map_i              : in    std_logic_vector(19 downto 0);
      -- P4B, second build: the stick test screen is open (no key reaches the Lynx, Tab included)
      -- and the keys for its KEYS block (padkit register word 8); see keyboard.vhd
      pad_test_on_i          : in    std_logic;
      pad_keys_o             : out   std_logic_vector(8 downto 0);

      -- MEGA65 joysticks: outputs (the Lynx drives no joystick pin)
      joy_1_up_n_o           : out   std_logic;
      joy_1_down_n_o         : out   std_logic;
      joy_1_left_n_o         : out   std_logic;
      joy_1_right_n_o        : out   std_logic;
      joy_1_fire_n_o         : out   std_logic;

      joy_2_up_n_o           : out   std_logic;
      joy_2_down_n_o         : out   std_logic;
      joy_2_left_n_o         : out   std_logic;
      joy_2_right_n_o        : out   std_logic;
      joy_2_fire_n_o         : out   std_logic;

      -- Video output
      video_ce_o             : out   std_logic;
      video_ce_ovl_o         : out   std_logic;
      video_red_o            : out   std_logic_vector(7 downto 0);
      video_green_o          : out   std_logic_vector(7 downto 0);
      video_blue_o           : out   std_logic_vector(7 downto 0);
      video_vs_o             : out   std_logic;
      video_hs_o             : out   std_logic;
      video_hblank_o         : out   std_logic;
      video_vblank_o         : out   std_logic;

      -- HDMI genlock and fit (P2): the HDMI vsync in this clock domain (from the framework), and
      -- where the Lynx picture is in the canvas (ascal's input window: himin himax vimin vimax)
      hdmi_vs_i              : in    std_logic;
      video_iwin_o           : out   std_logic_vector(47 downto 0);
      video_lynx_frame_o     : out   std_logic;     -- the Lynx finished a frame (for the xsim bench only)

      -- Audio output (Signed PCM)
      audio_left_o           : out   signed(15 downto 0);
      audio_right_o          : out   signed(15 downto 0);
      audio_volume_i         : in    natural range 0 to 20;         -- OSM "Volume": 0 = 0% (mute) .. 20 = 100%
      audio_stereo_mix_i     : in    std_logic_vector(1 downto 0);  -- OSM "Stereo Mix": 00 = Full Stereo .. 11 = Mono

      -- Drive led: lights while a cartridge is loading
      drive_led_o            : out   std_logic;
      drive_led_col_o        : out   std_logic_vector(23 downto 0);

      -- Download stream (lynx_loader.vhd)
      cart_download_i        : in    std_logic;
      ioctl_wr_i             : in    std_logic;
      ioctl_addr_i           : in    std_logic_vector(19 downto 0);
      ioctl_dout_i           : in    std_logic_vector(15 downto 0);
      bios_wr_i              : in    std_logic;
      bios_addr_i            : in    std_logic_vector(8 downto 0);
      bios_data_i            : in    std_logic_vector(7 downto 0);

      -- Savestates (P3): the savestate bus of the core, served by lynx_savestate.vhd (see
      -- lynx_core.sv for the protocol)
      ss_save_i              : in    std_logic;
      ss_load_i              : in    std_logic;
      ss_slot_i              : in    std_logic_vector(1 downto 0);
      ss_loaded_o            : out   std_logic;
      ss_addr_o              : out   std_logic_vector(25 downto 0);
      ss_din_o               : out   std_logic_vector(63 downto 0);   -- core -> memory
      ss_dout_i              : in    std_logic_vector(63 downto 0);   -- memory -> core
      ss_rnw_o               : out   std_logic;
      ss_req_o               : out   std_logic;
      ss_be_o                : out   std_logic_vector(7 downto 0);
      ss_ack_i               : in    std_logic
   );
end entity main;

architecture synthesis of main is

   signal   core_reset   : std_logic;
   signal   joy          : std_logic_vector(9 downto 0);
   signal   pause_menu   : std_logic;

   -- core video and audio
   signal   audio_l, audio_r          : std_logic_vector(15 downto 0);
   signal   mix_l, mix_r              : signed(15 downto 0);     -- after the Stereo Mix crossfeed

   -- Master-volume LUT (from C16-MEGA65 V2.1 / C64MEGA65): perceptual, loudness-linear attenuation for
   -- the OSM "Volume" submenu: the amplitude gain follows (percent/100)^1.661, unsigned Q15 (0x8000 =
   -- 1.0). Index 0 = 0% (mute) .. 20 = 100% (bit-transparent).
   type     vol_lut_t is array (0 to 20) of unsigned(15 downto 0);
   constant C_VOL_LUT : vol_lut_t := (
      x"0000", x"00E2", x"02CB", x"057B", x"08D6", x"0CCD", x"1154", x"1662",
      x"1BF1", x"21FB", x"287A", x"2F6C", x"36CB", x"3E96", x"46C8", x"4F60",
      x"585C", x"61B8", x"6B73", x"758C", x"8000");

   signal   div_ovl                   : unsigned(1 downto 0) := (others => '0');

begin

   -- Joystick port outputs are open-drain controls on R6: never leave them undriven
   joy_1_up_n_o    <= '1';
   joy_1_down_n_o  <= '1';
   joy_1_left_n_o  <= '1';
   joy_1_right_n_o <= '1';
   joy_1_fire_n_o  <= '1';
   joy_2_up_n_o    <= '1';
   joy_2_down_n_o  <= '1';
   joy_2_left_n_o  <= '1';
   joy_2_right_n_o <= '1';
   joy_2_fire_n_o  <= '1';

   -- Any reset restarts the Lynx; the cartridge and the boot ROM stay
   core_reset <= rst_main_i or reset_soft_i or reset_hard_i;

   -- upstream: paused <= (syncpaused || (status[26] && OSD_STATUS)) && ~status[27]
   pause_menu <= pause_in_menu_i and pause_i;

   drive_led_o     <= cart_download_i;
   drive_led_col_o <= x"00FF00";

   keyboard_inst : entity work.keyboard
      port map (
         clk_main_i      => clk_main_i,
         key_num_i       => kb_key_num_i,
         key_pressed_n_i => kb_key_pressed_n_i,
         pad_1_i         => pad_1_i,
         pad_2_i         => pad_2_i,
         btn_map_i       => btn_map_i,
         key_map_i       => key_map_i,
         test_on_i       => pad_test_on_i,
         keys_o          => pad_keys_o,
         joy_o           => joy
      ); -- keyboard_inst

   --------------------------------------------------------------------------------------------------
   -- MiSTer Atari Lynx core with the emu's cartridge memory, framebuffers and readout
   --------------------------------------------------------------------------------------------------

   lynx_core_inst : entity work.lynx_core
      port map (
         clk_sys        => clk_main_i,
         reset_in       => core_reset,
         pause_menu     => pause_menu,
         osd_open       => pause_i,
         orientation_in => orientation_i,
         double_size    => double_size_i,
         flickerblend   => flickerblend_i,
         buffer_video   => buffer_video_i,
         sync60         => sync60_i,
         turbo          => turbo_i,
         ff_speed       => ff_speed_i,
         ff_mute        => not ff_sound_i,
         fps_overlay    => fps_overlay_i,
         joy            => joy,
         hdmi_vs        => hdmi_vs_i,
         iwin           => video_iwin_o,
         lynx_frame     => video_lynx_frame_o,
         cart_download  => cart_download_i,
         ioctl_wr       => ioctl_wr_i,
         ioctl_addr     => ioctl_addr_i,
         ioctl_dout     => ioctl_dout_i,
         bios_wr_in     => bios_wr_i,
         bios_addr_in   => bios_addr_i,
         bios_data_in   => bios_data_i,
         ce_pix         => video_ce_o,
         r              => video_red_o,
         g              => video_green_o,
         b              => video_blue_o,
         hs             => video_hs_o,
         vs             => video_vs_o,
         hbl            => video_hblank_o,
         vbl            => video_vblank_o,
         AUDIO_L        => audio_l,
         AUDIO_R        => audio_r,
         ss_save        => ss_save_i,
         ss_load        => ss_load_i,
         ss_slot        => ss_slot_i,
         ss_loaded      => ss_loaded_o,
         ss_addr        => ss_addr_o,
         ss_din         => ss_din_o,
         ss_dout        => ss_dout_i,
         ss_rnw         => ss_rnw_o,
         ss_req         => ss_req_o,
         ss_be          => ss_be_o,
         ss_ack         => ss_ack_i
      ); -- lynx_core_inst

   --------------------------------------------------------------------------------------------------
   -- OSM overlay clock enable: the overlay counts columns at this rate while the picture is
   -- active, which sets the OSM's horizontal coordinate space. lynx_core gives a pixel every
   -- 8 clk_main; after the scandoubler every 4, so counting every other clk_main gives 2 counts
   -- per output pixel: 640 counts for the 320 pixels of a line (VGA_DX in globals.vhd). At 15 kHz
   -- (no scandoubler) the same is every 4th clk_main.
   --------------------------------------------------------------------------------------------------

   ovl_proc : process (clk_main_i)
   begin
      if rising_edge(clk_main_i) then
         div_ovl <= div_ovl + 1;
      end if;
   end process ovl_proc;

   video_ce_ovl_o <= not div_ovl(0) when video_retro15khz_i = '0' else
                     '1' when div_ovl = 0 else
                     '0';

   --------------------------------------------------------------------------------------------------
   -- Audio: LynxTop gives 16-bit signed stereo (AtariLynx.sv: AUDIO_S = 1)
   --------------------------------------------------------------------------------------------------

   -- Stereo Mix (from C16-MEGA65 V2.1 / C64MEGA65): crossfeed between the two channels; every blend is a
   -- weighted average (weights sum to one), clamp16 is a guard only. Registered on the main clock.
   audio_stereo_mix_proc : process (clk_main_i)
      variable l, r   : signed(16 downto 0);
      variable lm, rm : signed(16 downto 0);

      function clamp16(v : signed(16 downto 0)) return signed is
      begin
         if v(16) /= v(15) then
            if v(16) = '0' then
               return to_signed(32767, 16);
            else
               return to_signed(-32768, 16);
            end if;
         end if;
         return v(15 downto 0);
      end function clamp16;
   begin
      if rising_edge(clk_main_i) then
         l := resize(signed(audio_l), 17);
         r := resize(signed(audio_r), 17);
         case audio_stereo_mix_i is
            when "01" =>                                            -- Wide Stereo
               lm := l - shift_right(l, 3) + shift_right(r, 3);
               rm := r - shift_right(r, 3) + shift_right(l, 3);
            when "10" =>                                            -- Narrow Stereo
               lm := l - shift_right(l, 2) + shift_right(r, 2);
               rm := r - shift_right(r, 2) + shift_right(l, 2);
            when "11" =>                                            -- Mono
               lm := shift_right(l, 1) + shift_right(r, 1);
               rm := lm;
            when others =>                                          -- Full Stereo
               lm := l;
               rm := r;
         end case;
         mix_l <= clamp16(lm);
         mix_r <= clamp16(rm);
      end if;
   end process audio_stereo_mix_proc;

   -- Volume (from C16-MEGA65 V2.1 / C64MEGA65): registered, so that the two 16x17 products map to
   -- pipelined DSP48 slices; at 100% (0x8000) bit-transparent, the gain is <= 1.0 and cannot clip.
   audio_volume_proc : process (clk_main_i)
      variable gain   : signed(16 downto 0);
      variable prod_l : signed(32 downto 0);
      variable prod_r : signed(32 downto 0);
   begin
      if rising_edge(clk_main_i) then
         gain          := signed('0' & std_logic_vector(C_VOL_LUT(audio_volume_i)));
         prod_l        := mix_l * gain;
         prod_r        := mix_r * gain;
         audio_left_o  <= prod_l(30 downto 15);
         audio_right_o <= prod_r(30 downto 15);
      end if;
   end process audio_volume_proc;

end architecture synthesis;
