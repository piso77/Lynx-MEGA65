----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65
--
-- MEGA65 main file that contains the whole machine
--
-- based on VIC20MEGA65 by MJoergen and sy2002 in 2023 and on MSX-MEGA65
-- based on AtariLynx_MiSTer by Robert Peip (FPGAzumSpass)
-- port done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

library work;
   use work.globals.all;
   use work.types_pkg.all;
   use work.video_modes_pkg.all;
   use work.pad_pkg.all;

library xpm;
   use xpm.vcomponents.all;

entity mega65_core is
   generic (
      G_BOARD : string -- Which platform are we running on.
   );
   port (
      --------------------------------------------------------------------------------------------------------
      -- QNICE Clock Domain
      --------------------------------------------------------------------------------------------------------

      -- Get QNICE clock from the framework: for the vdrives as well as for RAMs and ROMs
      qnice_clk_i             : in    std_logic;
      qnice_rst_i             : in    std_logic;

      -- Video and audio mode control
      qnice_dvi_o             : out   std_logic;             -- 0=HDMI (with sound), 1=DVI (no sound)
      qnice_video_mode_o      : out   video_mode_type;       -- Defined in video_modes_pkg.vhd
      qnice_osm_cfg_scaling_o : out   std_logic_vector(8 downto 0);
      qnice_scandoubler_o     : out   std_logic;             -- 0 = no scandoubler, 1 = scandoubler
      qnice_audio_mute_o      : out   std_logic;
      qnice_audio_filter_o    : out   std_logic;
      qnice_zoom_crop_o       : out   std_logic;
      qnice_ascal_mode_o      : out   std_logic_vector(1 downto 0);
      qnice_ascal_polyphase_o : out   std_logic;
      qnice_ascal_triplebuf_o : out   std_logic;
      qnice_retro15khz_o      : out   std_logic;             -- 0 = normal frequency, 1 = retro 15 kHz frequency
      qnice_csync_o           : out   std_logic;             -- 0 = normal HS/VS, 1 = Composite Sync

      -- Flip joystick ports
      qnice_flip_joyports_o   : out   std_logic;

      -- On-Screen-Menu selections
      qnice_osm_control_i     : in    std_logic_vector(511 downto 0);

      -- QNICE general purpose register
      qnice_gp_reg_i          : in    std_logic_vector(255 downto 0);

      -- Core-specific devices
      qnice_dev_id_i          : in    std_logic_vector(15 downto 0);
      qnice_dev_addr_i        : in    std_logic_vector(27 downto 0);
      qnice_dev_data_i        : in    std_logic_vector(15 downto 0);
      qnice_dev_data_o        : out   std_logic_vector(15 downto 0);
      qnice_dev_ce_i          : in    std_logic;
      qnice_dev_we_i          : in    std_logic;
      qnice_dev_wait_o        : out   std_logic;

      --------------------------------------------------------------------------------------------------------
      -- HyperRAM Clock Domain
      --------------------------------------------------------------------------------------------------------

      hr_clk_i                : in    std_logic;
      hr_rst_i                : in    std_logic;
      hr_core_write_o         : out   std_logic;
      hr_core_read_o          : out   std_logic;
      hr_core_address_o       : out   std_logic_vector(31 downto 0);
      hr_core_writedata_o     : out   std_logic_vector(15 downto 0);
      hr_core_byteenable_o    : out   std_logic_vector( 1 downto 0);
      hr_core_burstcount_o    : out   std_logic_vector( 7 downto 0);
      hr_core_readdata_i      : in    std_logic_vector(15 downto 0);
      hr_core_readdatavalid_i : in    std_logic;
      hr_core_waitrequest_i   : in    std_logic;
      hr_high_i               : in    std_logic;             -- Core is too fast
      hr_low_i                : in    std_logic;             -- Core is too slow

      --------------------------------------------------------------------------------------------------------
      -- Video Clock Domain
      --------------------------------------------------------------------------------------------------------

      video_clk_o             : out   std_logic;
      video_rst_o             : out   std_logic;
      video_ce_o              : out   std_logic;
      video_ce_ovl_o          : out   std_logic;
      video_red_o             : out   std_logic_vector(7 downto 0);
      video_green_o           : out   std_logic_vector(7 downto 0);
      video_blue_o            : out   std_logic_vector(7 downto 0);
      video_vs_o              : out   std_logic;
      video_hs_o              : out   std_logic;
      video_hblank_o          : out   std_logic;
      video_vblank_o          : out   std_logic;

      -- Lynx for MEGA65 (P2): the HDMI fit. ascal's input window (bit 48 = use it), the HDMI
      -- output rectangle (QNICE clock domain, bit 48 = use it) and the HDMI vsync for the genlock
      -- of the canvas (see M2M/vhdl/av_pipeline/digital_pipeline.vhd)
      video_iwin_o            : out   std_logic_vector(48 downto 0);
      qnice_hdmi_orect_o      : out   std_logic_vector(48 downto 0);
      video_hdmi_vs_i         : in    std_logic := '0';

      --------------------------------------------------------------------------------------------------------
      -- Core Clock Domain
      --------------------------------------------------------------------------------------------------------

      clk_i                   : in    std_logic;             -- 100 MHz clock

      -- Share clock and reset with the framework
      main_clk_o              : out   std_logic;             -- CORE's clock
      main_rst_o              : out   std_logic;             -- CORE's reset, synchronized

      -- M2M's reset manager provides 2 signals:
      --    m2m:   Reset the whole machine: Core and Framework
      --    core:  Only reset the core
      main_reset_m2m_i        : in    std_logic;
      main_reset_core_i       : in    std_logic;

      main_pause_core_i       : in    std_logic;

      -- On-Screen-Menu selections
      main_osm_control_i      : in    std_logic_vector(511 downto 0);

      -- QNICE general purpose register converted to main clock domain
      main_qnice_gp_reg_i     : in    std_logic_vector(255 downto 0);

      -- Audio output (Signed PCM)
      main_audio_left_o       : out   signed(15 downto 0);
      main_audio_right_o      : out   signed(15 downto 0);

      -- M2M Keyboard interface (incl. power led and drive led)
      main_kb_key_num_i       : in    integer range 0 to 79; -- cycles through all MEGA65 keys
      main_kb_key_pressed_n_i : in    std_logic;             -- low active: debounced feedback: is kb_key_num_i pressed right now?
      main_power_led_o        : out   std_logic;
      main_power_led_col_o    : out   std_logic_vector(23 downto 0);
      main_drive_led_o        : out   std_logic;
      main_drive_led_col_o    : out   std_logic_vector(23 downto 0);

      -- Joysticks and paddles input
      main_joy_1_up_n_i       : in    std_logic;
      main_joy_1_down_n_i     : in    std_logic;
      main_joy_1_left_n_i     : in    std_logic;
      main_joy_1_right_n_i    : in    std_logic;
      main_joy_1_fire_n_i     : in    std_logic;
      main_joy_1_up_n_o       : out   std_logic;
      main_joy_1_down_n_o     : out   std_logic;
      main_joy_1_left_n_o     : out   std_logic;
      main_joy_1_right_n_o    : out   std_logic;
      main_joy_1_fire_n_o     : out   std_logic;
      main_joy_2_up_n_i       : in    std_logic;
      main_joy_2_down_n_i     : in    std_logic;
      main_joy_2_left_n_i     : in    std_logic;
      main_joy_2_right_n_i    : in    std_logic;
      main_joy_2_fire_n_i     : in    std_logic;
      main_joy_2_up_n_o       : out   std_logic;
      main_joy_2_down_n_o     : out   std_logic;
      main_joy_2_left_n_o     : out   std_logic;
      main_joy_2_right_n_o    : out   std_logic;
      main_joy_2_fire_n_o     : out   std_logic;

      main_pot1_x_i           : in    std_logic_vector(7 downto 0);
      main_pot1_y_i           : in    std_logic_vector(7 downto 0);
      main_pot2_x_i           : in    std_logic_vector(7 downto 0);
      main_pot2_y_i           : in    std_logic_vector(7 downto 0);
      main_rtc_i              : in    std_logic_vector(64 downto 0);

      -- CBM-488/IEC serial port
      iec_reset_n_o           : out   std_logic;
      iec_atn_n_o             : out   std_logic;
      iec_clk_en_o            : out   std_logic;
      iec_clk_n_i             : in    std_logic;
      iec_clk_n_o             : out   std_logic;
      iec_data_en_o           : out   std_logic;
      iec_data_n_i            : in    std_logic;
      iec_data_n_o            : out   std_logic;
      iec_srq_en_o            : out   std_logic;
      iec_srq_n_i             : in    std_logic;
      iec_srq_n_o             : out   std_logic;

      -- C64 Expansion Port (aka Cartridge Port)
      cart_en_o               : out   std_logic;             -- Enable port, active high
      cart_phi2_o             : out   std_logic;
      cart_dotclock_o         : out   std_logic;
      cart_dma_i              : in    std_logic;
      cart_reset_oe_o         : out   std_logic;
      cart_reset_i            : in    std_logic;
      cart_reset_o            : out   std_logic;
      cart_game_oe_o          : out   std_logic;
      cart_game_i             : in    std_logic;
      cart_game_o             : out   std_logic;
      cart_exrom_oe_o         : out   std_logic;
      cart_exrom_i            : in    std_logic;
      cart_exrom_o            : out   std_logic;
      cart_nmi_oe_o           : out   std_logic;
      cart_nmi_i              : in    std_logic;
      cart_nmi_o              : out   std_logic;
      cart_irq_oe_o           : out   std_logic;
      cart_irq_i              : in    std_logic;
      cart_irq_o              : out   std_logic;
      cart_roml_oe_o          : out   std_logic;
      cart_roml_i             : in    std_logic;
      cart_roml_o             : out   std_logic;
      cart_romh_oe_o          : out   std_logic;
      cart_romh_i             : in    std_logic;
      cart_romh_o             : out   std_logic;
      cart_ctrl_oe_o          : out   std_logic;             -- 0 : tristate (i.e. input), 1 : output
      cart_ba_i               : in    std_logic;
      cart_rw_i               : in    std_logic;
      cart_io1_i              : in    std_logic;
      cart_io2_i              : in    std_logic;
      cart_ba_o               : out   std_logic;
      cart_rw_o               : out   std_logic;
      cart_io1_o              : out   std_logic;
      cart_io2_o              : out   std_logic;
      cart_addr_oe_o          : out   std_logic;             -- 0 : tristate (i.e. input), 1 : output
      cart_a_i                : in    unsigned(15 downto 0);
      cart_a_o                : out   unsigned(15 downto 0);
      cart_data_oe_o          : out   std_logic;             -- 0 : tristate (i.e. input), 1 : output
      cart_d_i                : in    unsigned( 7 downto 0);
      cart_d_o                : out   unsigned( 7 downto 0)
   );
end entity mega65_core;

architecture synthesis of mega65_core is

   ---------------------------------------------------------------------------------------------
   -- Clocks and active high reset signals for each clock domain
   ---------------------------------------------------------------------------------------------

   signal   sys_clk  : std_logic;
   signal   sys_rst  : std_logic;

   ---------------------------------------------------------------------------------------------
   -- qnice_clk
   ---------------------------------------------------------------------------------------------

   -- OSM selections within qnice_osm_control_i and main_osm_control_i: the flat line numbers of
   -- OPTM_ITEMS in config.vhd. "python3 M2M/rom/tests/menu_test.py verify" checks them against the
   -- golden model of the menu, "python3 M2M/rom/tests/menu_test.py vhdl" prints them.
   constant C_MENU_SS_SLOT1               : natural := 6;    -- P3: the Shell only (m2m-rom.asm)
   constant C_MENU_SS_SLOT2               : natural := 7;
   constant C_MENU_SS_SLOT3               : natural := 8;
   constant C_MENU_SS_SLOT4               : natural := 9;
   constant C_MENU_SS_SAVE                : natural := 11;
   constant C_MENU_SS_LOAD                : natural := 12;
   constant C_MENU_ORIENT_HORZ            : natural := 21;
   constant C_MENU_ORIENT_VERT            : natural := 22;
   constant C_MENU_ORIENT_VERT180         : natural := 23;
   constant C_MENU_DOUBLE                 : natural := 26;
   constant C_MENU_BLEND_OFF              : natural := 30;
   constant C_MENU_BLEND_2                : natural := 31;
   constant C_MENU_BLEND_3                : natural := 32;
   constant C_MENU_BUFFER                 : natural := 35;
   constant C_MENU_SYNC60                 : natural := 36;
   constant C_MENU_FPS                    : natural := 37;
   constant C_MENU_TURBO                  : natural := 47;
   constant C_MENU_FF_400                 : natural := 41;
   constant C_MENU_FF_133                 : natural := 42;
   constant C_MENU_FF_160                 : natural := 43;
   constant C_MENU_FF_200                 : natural := 44;
   constant C_MENU_FF_SOUND               : natural := 46;
   constant C_MENU_PAUSE                  : natural := 50;
   constant C_MENU_IMPROVE_AUDIO          : natural := 85;
   constant C_MENU_VOLUME_100             : natural := 54;
   constant C_MENU_STEREO_MIX_FULL        : natural := 79;
   constant C_MENU_STEREO_MIX_WIDE        : natural := 80;
   constant C_MENU_STEREO_MIX_NARROW      : natural := 81;
   constant C_MENU_STEREO_MIX_MONO        : natural := 82;
   constant C_MENU_HDMI_16_9_50           : natural := 280;
   constant C_MENU_HDMI_16_9_60           : natural := 281;
   constant C_MENU_HDMI_4_3_50            : natural := 282;
   constant C_MENU_HDMI_5_4_50            : natural := 283;
   constant C_MENU_HDMI_640_60            : natural := 284;
   constant C_MENU_HDMI_720_5994          : natural := 285;
   constant C_MENU_HDMI_800_60            : natural := 286;
   constant C_MENU_HDMI_DVI               : natural := 288;
   constant C_MENU_HDMI_FLT_NO_FILTER     : natural := 293;
   constant C_MENU_HDMI_FLT_SHARP         : natural := 294;
   constant C_MENU_HDMI_FLT_BICUBIC       : natural := 295;
   constant C_MENU_HDMI_FLT_SMOOTH        : natural := 296;
   constant C_MENU_HDMI_FLT_LANCZOS       : natural := 297;
   constant C_MENU_HDMI_FLT_SCANLINES     : natural := 298;
   constant C_MENU_HDMI_FLT_CRT_SVIDEO    : natural := 299;
   constant C_MENU_HDMI_FLT_CRT_COMPOSITE : natural := 300;
   constant C_MENU_HDMI_ZOOM              : natural := 289;
   constant C_MENU_VGA_STD                : natural := 308;
   constant C_MENU_VGA_15KHZHSVS          : natural := 312;
   constant C_MENU_VGA_15KHZCS            : natural := 313;
   -- P4 step 2 (padkit): the first line of each list of the Sticks and Keys submenus (P4C)
   constant C_MENU_PAD1_1BTN              : natural := 97;   -- 6 stick types of port 1 (STICK_* of pad_pkg.vhd)
   constant C_MENU_PAD2_1BTN              : natural := 108;   -- and of port 2
   constant C_MENU_MAP_FIRE_A             : natural := 120;   -- 6 entries: A, B, Option 1, Option 2, Pause, Nothing
   constant C_MENU_MAP_B2_A               : natural := 131;
   constant C_MENU_MAP_B3_A               : natural := 142;
   constant C_MENU_MAP_SELECT_A           : natural := 153;
   constant C_MENU_MAP_START_A            : natural := 164;
   constant C_MENU_PAD_TEST               : natural := 173;   -- "Test the sticks": the Shell only (m2m-rom.asm)
   constant C_MENU_DEF_STICKS             : natural := 174;  -- P4C: "Default sticks": the Shell only
   constant C_MENU_DEF_KEYS               : natural := 271;  -- P4C: "Default keys": the Shell only
   constant C_MENU_KEY_A_Z                : natural := 183;  -- 13 keys: Z X C V A S D Q W 1 2 Space Return
   constant C_MENU_KEY_B_Z                : natural := 201;
   constant C_MENU_KEY_OPT1_Z             : natural := 219;
   constant C_MENU_KEY_OPT2_Z             : natural := 237;
   constant C_MENU_KEY_PAUSE_Z            : natural := 255;
   subtype  C_MENU_VOLUME is natural range 74 downto 54;  -- " 100%" (C_MENU_VOLUME_100) downto " 0%"
   subtype  c_menu_osm_scaling is natural range 327 downto 319;  -- menu lines " 50%" downto " 100%"

   -- Settings that main.vhd needs as numbers (main clock domain)
   signal   main_volume       : natural range 0 to 20 := 20;           -- 0 = 0% (mute) .. 20 = 100%, 5% each
   signal   main_stereo_mix   : std_logic_vector(1 downto 0) := "00";  -- 00 = Full Stereo .. 11 = Mono
   signal   main_orientation  : std_logic_vector(1 downto 0) := "00";  -- status[11:10]: 0 Horz, 1 Vert, 2 Vert180
   signal   main_flickerblend : std_logic_vector(1 downto 0) := "00";  -- status[31:30]: 0 off, 1 two, 2 three frames
   signal   main_ff_speed     : std_logic_vector(1 downto 0) := "00";  -- status[33:32]: 400, 133, 160, 200 %
   signal   main_iwin         : std_logic_vector(47 downto 0);         -- the Lynx picture in the canvas

   -- HDMI fit (QNICE clock domain)
   signal   qnice_video_mode  : video_mode_type;
   signal   qnice_portrait    : std_logic;
   signal   qnice_orect       : std_logic_vector(47 downto 0);

   -- HDMI filter coefficients (C_DEV_VFILTERS, video_filters.vhd)
   signal   qnice_vfilters_data : std_logic_vector(15 downto 0);

   -- Loader (lynx_loader.vhd)
   signal   qnice_sel_cart      : std_logic;
   signal   qnice_sel_boot      : std_logic;
   signal   qnice_loader_data   : std_logic_vector(15 downto 0);
   signal   qnice_loader_wait   : std_logic;
   signal   main_cart_download  : std_logic;
   signal   main_ioctl_wr       : std_logic;
   signal   main_ioctl_addr     : std_logic_vector(19 downto 0);
   signal   main_ioctl_dout     : std_logic_vector(15 downto 0);
   signal   main_bios_wr        : std_logic;
   signal   main_bios_addr      : std_logic_vector(8 downto 0);
   signal   main_bios_data      : std_logic_vector(7 downto 0);

   -- Savestates (P3, lynx_savestate.vhd)
   signal   qnice_sel_ss        : std_logic;
   signal   qnice_ss_data       : std_logic_vector(15 downto 0);
   signal   main_ss_rst         : std_logic;
   signal   main_hr_rst         : std_logic;          -- P4: hr_rst_i in the core clock domain
   signal   main_ss_save        : std_logic;
   signal   main_ss_load        : std_logic;
   signal   main_ss_slot        : std_logic_vector(1 downto 0);
   signal   main_ss_loaded      : std_logic;
   signal   main_ss_addr        : std_logic_vector(25 downto 0);
   signal   main_ss_din         : std_logic_vector(63 downto 0);
   signal   main_ss_dout        : std_logic_vector(63 downto 0);
   signal   main_ss_rnw         : std_logic;
   signal   main_ss_req         : std_logic;
   signal   main_ss_be          : std_logic_vector(7 downto 0);
   signal   main_ss_ack         : std_logic;

   -- P4: the states file (vdrives.vhd drive 0, ss_file.vhd): QNICE clock domain
   signal   qnice_sel_vd        : std_logic;
   signal   qnice_sel_ssbuf     : std_logic;
   signal   qnice_vd_data       : std_logic_vector(15 downto 0);
   signal   qnice_ssbuf_data    : std_logic_vector(15 downto 0);
   signal   qnice_ssbuf_wait    : std_logic;
   signal   qnice_vd_mounted    : std_logic_vector(0 downto 0);
   signal   qnice_vd_size       : std_logic_vector(31 downto 0);
   signal   qnice_vd_dirty      : std_logic_vector(0 downto 0);
   signal   qnice_game_rst      : std_logic;
   signal   qnice_game_we       : std_logic;
   signal   qnice_game_data     : std_logic_vector(7 downto 0);
   signal   qnice_ss_slot       : natural range 0 to 3;
   signal   qnice_ss_save       : std_logic;
   signal   qnice_ss_saved      : std_logic;
   signal   qnice_ss_busy       : std_logic;
   signal   qnice_ss_valid      : std_logic_vector(3 downto 0);
   signal   qnice_ss_same       : std_logic_vector(3 downto 0);
   signal   main_vd_dirty       : std_logic;
   signal   main_led            : std_logic;
   signal   main_led_col        : std_logic_vector(23 downto 0);

   -- P4: the two HyperRAM masters of the core (hr_clk): the savestate bus and ss_file
   signal   hr_ss_write         : std_logic;
   signal   hr_ss_read          : std_logic;
   signal   hr_ss_address       : std_logic_vector(31 downto 0);
   signal   hr_ss_writedata     : std_logic_vector(15 downto 0);
   signal   hr_ss_byteenable    : std_logic_vector(1 downto 0);
   signal   hr_ss_burstcount    : std_logic_vector(7 downto 0);
   signal   hr_ss_readdata      : std_logic_vector(15 downto 0);
   signal   hr_ss_readdatavalid : std_logic;
   signal   hr_ss_waitrequest   : std_logic;
   signal   hr_sf_write         : std_logic;
   signal   hr_sf_read          : std_logic;
   signal   hr_sf_address       : std_logic_vector(31 downto 0);
   signal   hr_sf_writedata     : std_logic_vector(15 downto 0);
   signal   hr_sf_byteenable    : std_logic_vector(1 downto 0);
   signal   hr_sf_burstcount    : std_logic_vector(7 downto 0);
   signal   hr_sf_readdata      : std_logic_vector(15 downto 0);
   signal   hr_sf_readdatavalid : std_logic;
   signal   hr_sf_waitrequest   : std_logic;

   -- P4 step 2: the sticks (padkit, vhdl/padkit): a decoder per port, the lists of the Sticks
   -- and Keys submenus, the register of the stick test screen (C_DEV_LYNX_PAD)
   type     t_pad_list is array (0 to 4) of natural range 0 to 12;
   signal   main_pad1_type      : natural range 0 to 5 := 1;     -- STICK_* (1 = 2 btn C64, the default)
   signal   main_pad2_type      : natural range 0 to 5 := 1;
   signal   main_btn_list       : t_pad_list := (0, 1, 2, 3, 4);    -- Fire, B2, B3, Select, Start: A, B,
                                                                  -- Option 1, Option 2, Pause (5 = nothing)
   signal   main_key_list       : t_pad_list := (1, 0, 9, 10, 12);  -- A, B, Option 1, Option 2, Pause: X, Z,
                                                                  -- 1, 2, Return (C_KEYS of keyboard.vhd)
   signal   main_btn_map        : std_logic_vector(14 downto 0);
   signal   main_key_map        : std_logic_vector(19 downto 0);
   signal   main_pad1           : std_logic_vector(PAD_BITS - 1 downto 0);
   signal   main_pad2           : std_logic_vector(PAD_BITS - 1 downto 0);
   signal   main_pad1_lynx      : std_logic_vector(PAD_BITS - 1 downto 0);
   signal   main_pad2_lynx      : std_logic_vector(PAD_BITS - 1 downto 0);
   signal   main_pad1_raw9      : std_logic_vector(7 downto 0);
   signal   main_pad1_raw5      : std_logic_vector(7 downto 0);
   signal   main_pad2_raw9      : std_logic_vector(7 downto 0);
   signal   main_pad2_raw5      : std_logic_vector(7 downto 0);
   signal   main_pad1_class9    : std_logic_vector(1 downto 0);
   signal   main_pad1_class5    : std_logic_vector(1 downto 0);
   signal   main_pad2_class9    : std_logic_vector(1 downto 0);
   signal   main_pad2_class5    : std_logic_vector(1 downto 0);
   signal   main_pad1_ignored9  : std_logic;
   signal   main_pad1_ignored5  : std_logic;
   signal   main_pad2_ignored9  : std_logic;
   signal   main_pad2_ignored5  : std_logic;
   signal   main_pad_test_on    : std_logic;
   signal   main_pad_keys       : std_logic_vector(8 downto 0);   -- the keys, for register 8
   signal   main_pad_joy1_on    : std_logic;
   signal   main_pad_joy2_on    : std_logic;
   signal   qnice_sel_pad       : std_logic;
   signal   qnice_pad_data      : std_logic_vector(15 downto 0);

begin

   -- MMCME2_ADV clock generator: 64.1667 MHz (64 MHz + 0.26 %, see globals.vhd)
   clk_inst : entity work.clk
      port map (
         sys_clk_i  => clk_i,
         sys_clk_o  => sys_clk,
         sys_rst_o  => sys_rst
      ); -- clk_inst

   main_clk_o           <= sys_clk;
   main_rst_o           <= sys_rst;
   video_clk_o          <= sys_clk;
   video_rst_o          <= sys_rst;

   ---------------------------------------------------------------------------------------------
   -- hr_clk (HyperRAM clock)
   ---------------------------------------------------------------------------------------------

   -- The core uses the HyperRAM for the savestates only (lynx_savestate_inst below; the
   -- cartridge is in BRAM)

   -- Tristate all expansion port drivers that we can directly control
   -- @TODO: As soon as we support modules that can act as busmaster, we need to become more flexible here
   cart_ctrl_oe_o       <= '0';
   cart_addr_oe_o       <= '0';
   cart_data_oe_o       <= '0';

   -- Due to a bug in the R5/R6 boards, the cartridge port needs to be enabled for joystick port 2 to work
   cart_en_o            <= '1';

   cart_reset_oe_o      <= '0';
   cart_game_oe_o       <= '0';
   cart_exrom_oe_o      <= '0';
   cart_nmi_oe_o        <= '0';
   cart_irq_oe_o        <= '0';
   cart_roml_oe_o       <= '0';
   cart_romh_oe_o       <= '0';

   -- Default values for all signals
   cart_phi2_o          <= '0';
   cart_reset_o         <= '1';
   cart_dotclock_o      <= '0';
   cart_game_o          <= '1';
   cart_exrom_o         <= '1';
   cart_nmi_o           <= '1';
   cart_irq_o           <= '1';
   cart_roml_o          <= '0';
   cart_romh_o          <= '0';
   cart_ba_o            <= '0';
   cart_rw_o            <= '0';
   cart_io1_o           <= '0';
   cart_io2_o           <= '0';
   cart_a_o             <= (others => '0');
   cart_d_o             <= (others => '0');

   -- MEGA65's power led: By default, it is on and glows green when the MEGA65 is powered on.
   -- We switch it to blue when a long reset is detected and as long as the user keeps pressing the preset button
   main_power_led_o     <= '1';
   main_power_led_col_o <= x"0000FF" when main_reset_m2m_i else
                           x"FF0000" when main_reset_core_i else
                           x"00FF00";

   -- The MEGA65 IEC port is not used: drive the outputs inactive (open-drain enables off)
   iec_reset_n_o        <= '1';
   iec_atn_n_o          <= '1';
   iec_clk_en_o         <= '0';
   iec_clk_n_o          <= '1';
   iec_data_en_o        <= '0';
   iec_data_n_o         <= '1';
   iec_srq_en_o         <= '0';
   iec_srq_n_o          <= '1';

   -- main.vhd contains the actual MiSTer core
   main_inst : entity work.main
      port map (
         clk_main_i             => sys_clk,
         rst_main_i             => sys_rst,

         -- reset_soft_i minimum pulse length is 32 clock cycles
         reset_soft_i           => main_reset_core_i,
         reset_hard_i           => main_reset_m2m_i,

         pause_i                => main_pause_core_i,

         ---------------------------
         -- Configuration options
         ---------------------------

         video_retro15khz_i     => main_osm_control_i(C_MENU_VGA_15KHZHSVS) or main_osm_control_i(C_MENU_VGA_15KHZCS),
         orientation_i          => main_orientation,
         double_size_i          => main_osm_control_i(C_MENU_DOUBLE),
         flickerblend_i         => main_flickerblend,
         buffer_video_i         => main_osm_control_i(C_MENU_BUFFER),
         sync60_i               => main_osm_control_i(C_MENU_SYNC60),
         fps_overlay_i          => main_osm_control_i(C_MENU_FPS),
         turbo_i                => main_osm_control_i(C_MENU_TURBO),
         ff_speed_i             => main_ff_speed,
         ff_sound_i             => main_osm_control_i(C_MENU_FF_SOUND),
         pause_in_menu_i        => main_osm_control_i(C_MENU_PAUSE),

         ---------------------------
         -- Lynx I/O ports
         ---------------------------

         -- M2M Keyboard interface
         kb_key_num_i           => main_kb_key_num_i,
         kb_key_pressed_n_i     => main_kb_key_pressed_n_i,

         -- P4 step 2: the sticks as virtual pads and the Sticks and Keys lists (see "Sticks" below)
         pad_1_i                => main_pad1_lynx,
         pad_2_i                => main_pad2_lynx,
         btn_map_i              => main_btn_map,
         key_map_i              => main_key_map,
         pad_test_on_i          => main_pad_test_on,
         pad_keys_o             => main_pad_keys,

         -- MEGA65 joysticks: outputs
         joy_1_up_n_o           => main_joy_1_up_n_o,
         joy_1_down_n_o         => main_joy_1_down_n_o,
         joy_1_left_n_o         => main_joy_1_left_n_o,
         joy_1_right_n_o        => main_joy_1_right_n_o,
         joy_1_fire_n_o         => main_joy_1_fire_n_o,
         joy_2_up_n_o           => main_joy_2_up_n_o,
         joy_2_down_n_o         => main_joy_2_down_n_o,
         joy_2_left_n_o         => main_joy_2_left_n_o,
         joy_2_right_n_o        => main_joy_2_right_n_o,
         joy_2_fire_n_o         => main_joy_2_fire_n_o,

         -- Video output: 320 x 240 at 8 MHz (a pixel every 8 clocks), clk_main domain
         video_ce_o             => video_ce_o,
         video_ce_ovl_o         => video_ce_ovl_o,
         video_red_o            => video_red_o,
         video_green_o          => video_green_o,
         video_blue_o           => video_blue_o,
         video_vs_o             => video_vs_o,
         video_hs_o             => video_hs_o,
         video_hblank_o         => video_hblank_o,
         video_vblank_o         => video_vblank_o,
         hdmi_vs_i              => video_hdmi_vs_i,
         video_iwin_o           => main_iwin,

         -- Audio output (PCM format, signed values)
         audio_left_o           => main_audio_left_o,
         audio_right_o          => main_audio_right_o,
         audio_volume_i         => main_volume,
         audio_stereo_mix_i     => main_stereo_mix,

         -- Status (P4: combined with the states file below)
         drive_led_o            => main_led,
         drive_led_col_o        => main_led_col,

         -- Download stream (lynx_loader_inst below)
         cart_download_i        => main_cart_download,
         ioctl_wr_i             => main_ioctl_wr,
         ioctl_addr_i           => main_ioctl_addr,
         ioctl_dout_i           => main_ioctl_dout,
         bios_wr_i              => main_bios_wr,
         bios_addr_i            => main_bios_addr,
         bios_data_i            => main_bios_data,

         -- Savestates (lynx_savestate_inst below)
         ss_save_i              => main_ss_save,
         ss_load_i              => main_ss_load,
         ss_slot_i              => main_ss_slot,
         ss_loaded_o            => main_ss_loaded,
         ss_addr_o              => main_ss_addr,
         ss_din_o               => main_ss_din,
         ss_dout_i              => main_ss_dout,
         ss_rnw_o               => main_ss_rnw,
         ss_req_o               => main_ss_req,
         ss_be_o                => main_ss_be,
         ss_ack_i               => main_ss_ack
      ); -- main_inst

   ---------------------------------------------------------------------------------------------
   -- Savestates (P3): four slots of 128 KB in the HyperRAM from C_HMAP_SAVESTATES on; the
   -- Shell's commands come through the QNICE device C_DEV_LYNX_SS. Spans the QNICE, the core
   -- and the HyperRAM clocks. Its FIFO restarts with the M2M hard reset, not with a reset of the
   -- core alone, which keeps the slots.
   -- P4: the slots are the mount buffer of the states file (ss_file_inst below); the two share
   -- the core's HyperRAM port through avm_arbit.
   -- P4: and with the HyperRAM: the reset button (short and long) restarts the HyperRAM side
   -- (hr_rst_i: controller, arbiters, the HyperRAM half of the FIFOs; M2M/vhdl/clk_m2m.vhd),
   -- which loses an access on its way. P3 restarted the bridge only with the M2M hard reset, so
   -- a press during a load could leave it waiting for data for ever (every later command:
   -- "no answer from the core"). Now the bridge acknowledges the access and the command fails.
   ---------------------------------------------------------------------------------------------

   cdc_hr_rst_inst : xpm_cdc_single
      generic map (
         DEST_SYNC_FF   => 2,
         SRC_INPUT_REG  => 0                -- hr_rst_i is a register of the HyperRAM clock domain
      )
      port map (
         src_clk  => hr_clk_i,
         src_in   => hr_rst_i,
         dest_clk => sys_clk,
         dest_out => main_hr_rst
      ); -- cdc_hr_rst_inst

   main_ss_rst <= sys_rst or main_reset_m2m_i or main_hr_rst;

   lynx_savestate_inst : entity work.lynx_savestate
      generic map (
         G_BASE => to_integer(unsigned(C_HMAP_SAVESTATES)) * 4096   -- C_HMAP_* counts 4K words
      )
      port map (
         qnice_clk_i        => qnice_clk_i,
         qnice_sel_i        => qnice_sel_ss,
         qnice_addr_i       => qnice_dev_addr_i,
         qnice_data_i       => qnice_dev_data_i,
         qnice_ce_i         => qnice_dev_ce_i,
         qnice_we_i         => qnice_dev_we_i,
         qnice_data_o       => qnice_ss_data,
         qnice_ss_slot_o    => qnice_ss_slot,
         qnice_ss_save_o    => qnice_ss_save,
         qnice_ss_saved_o   => qnice_ss_saved,
         qnice_ss_busy_i    => qnice_ss_busy,
         qnice_ss_valid_i   => qnice_ss_valid,
         qnice_ss_same_i    => qnice_ss_same,
         main_clk_i         => sys_clk,
         main_rst_i         => main_ss_rst,
         main_ss_save_o     => main_ss_save,
         main_ss_load_o     => main_ss_load,
         main_ss_slot_o     => main_ss_slot,
         main_ss_loaded_i   => main_ss_loaded,
         main_ss_addr_i     => main_ss_addr,
         main_ss_din_i      => main_ss_din,
         main_ss_dout_o     => main_ss_dout,
         main_ss_rnw_i      => main_ss_rnw,
         main_ss_req_i      => main_ss_req,
         main_ss_be_i       => main_ss_be,
         main_ss_ack_o      => main_ss_ack,
         hr_clk_i           => hr_clk_i,
         hr_rst_i           => hr_rst_i,
         hr_write_o         => hr_ss_write,
         hr_read_o          => hr_ss_read,
         hr_address_o       => hr_ss_address,
         hr_writedata_o     => hr_ss_writedata,
         hr_byteenable_o    => hr_ss_byteenable,
         hr_burstcount_o    => hr_ss_burstcount,
         hr_readdata_i      => hr_ss_readdata,
         hr_readdatavalid_i => hr_ss_readdatavalid,
         hr_waitrequest_i   => hr_ss_waitrequest
      ); -- lynx_savestate_inst

   ---------------------------------------------------------------------------------------------
   -- The states file (P4): /lynx/states.sav, 512 KB = the four slots, drive 0 of vdrives.vhd.
   -- The core side of vdrives.vhd runs on the QNICE clock, as ss_file.vhd: only the mount
   -- events, the size and the dirty flag are used (the core never reads or writes sectors:
   -- the Shell marks the sectors of a saved slot itself). Two rules of the framework's drives
   -- (SMS and MSX P3): vdrives.vhd ignores its CE, so its write enable is gated with the
   -- device select; and it is reset only by the QNICE reset (here on its own clock), never
   -- by the hard reset of the core (reset_hard_i, M2M$CSR_RESET), which would unmount the
   -- file at every reset of the core.
   ---------------------------------------------------------------------------------------------

   vdrives_inst : entity work.vdrives
      generic map (
         VDNUM => C_VDNUM,
         BLKSZ => 2
      )
      port map (
         clk_qnice_i      => qnice_clk_i,
         clk_core_i       => qnice_clk_i,
         reset_core_i     => qnice_rst_i,
         img_mounted_o    => qnice_vd_mounted,
         img_readonly_o   => open,
         img_size_o       => qnice_vd_size,
         img_type_o       => open,
         drive_mounted_o  => open,
         cache_dirty_o    => qnice_vd_dirty,
         cache_flushing_o => open,
         sd_lba_i         => (others => (others => '0')),
         sd_blk_cnt_i     => (others => (others => '0')),
         sd_rd_i          => (others => '0'),
         sd_wr_i          => (others => '0'),
         sd_ack_o         => open,
         sd_buff_addr_o   => open,
         sd_buff_dout_o   => open,
         sd_buff_din_i    => (others => (others => '0')),
         sd_buff_wr_o     => open,
         qnice_addr_i     => qnice_dev_addr_i,
         qnice_data_i     => qnice_dev_data_i,
         qnice_data_o     => qnice_vd_data,
         qnice_ce_i       => qnice_dev_ce_i and qnice_sel_vd,
         qnice_we_i       => qnice_dev_we_i and qnice_sel_vd
      ); -- vdrives_inst

   ss_file_inst : entity work.ss_file
      generic map (
         G_SLOTS        => 4,
         G_SLOT_BYTES   => 131072,
         G_STATE_BYTES  => 66560,                                   -- 8,320 words of 64 bits
         G_HR_BASE      => to_integer(unsigned(C_HMAP_SAVESTATES)) * 4096
      )
      port map (
         qnice_clk_i         => qnice_clk_i,
         qnice_rst_i         => qnice_rst_i,
         qnice_buf_sel_i     => qnice_sel_ssbuf,
         qnice_addr_i        => qnice_dev_addr_i,
         qnice_data_i        => qnice_dev_data_i,
         qnice_ce_i          => qnice_dev_ce_i,
         qnice_we_i          => qnice_dev_we_i,
         qnice_data_o        => qnice_ssbuf_data,
         qnice_wait_o        => qnice_ssbuf_wait,
         qnice_img_mounted_i => qnice_vd_mounted(0),
         qnice_img_size_i    => qnice_vd_size,
         qnice_game_rst_i    => qnice_game_rst,
         qnice_game_we_i     => qnice_game_we,
         qnice_game_data_i   => qnice_game_data,
         qnice_slot_i        => qnice_ss_slot,
         qnice_save_i        => qnice_ss_save,
         qnice_saved_i       => qnice_ss_saved,
         qnice_busy_o        => qnice_ss_busy,
         qnice_valid_o       => qnice_ss_valid,
         qnice_same_o        => qnice_ss_same,
         hr_clk_i            => hr_clk_i,
         hr_rst_i            => hr_rst_i,
         hr_write_o          => hr_sf_write,
         hr_read_o           => hr_sf_read,
         hr_address_o        => hr_sf_address,
         hr_writedata_o      => hr_sf_writedata,
         hr_byteenable_o     => hr_sf_byteenable,
         hr_burstcount_o     => hr_sf_burstcount,
         hr_readdata_i       => hr_sf_readdata,
         hr_readdatavalid_i  => hr_sf_readdatavalid,
         hr_waitrequest_i    => hr_sf_waitrequest
      ); -- ss_file_inst

   hr_arbit_inst : entity work.avm_arbit
      generic map (
         G_PREFER_SWAP  => false,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         clk_i                  => hr_clk_i,
         rst_i                  => hr_rst_i,
         s0_avm_write_i         => hr_ss_write,
         s0_avm_read_i          => hr_ss_read,
         s0_avm_address_i       => hr_ss_address,
         s0_avm_writedata_i     => hr_ss_writedata,
         s0_avm_byteenable_i    => hr_ss_byteenable,
         s0_avm_burstcount_i    => hr_ss_burstcount,
         s0_avm_readdata_o      => hr_ss_readdata,
         s0_avm_readdatavalid_o => hr_ss_readdatavalid,
         s0_avm_waitrequest_o   => hr_ss_waitrequest,
         s1_avm_write_i         => hr_sf_write,
         s1_avm_read_i          => hr_sf_read,
         s1_avm_address_i       => hr_sf_address,
         s1_avm_writedata_i     => hr_sf_writedata,
         s1_avm_byteenable_i    => hr_sf_byteenable,
         s1_avm_burstcount_i    => hr_sf_burstcount,
         s1_avm_readdata_o      => hr_sf_readdata,
         s1_avm_readdatavalid_o => hr_sf_readdatavalid,
         s1_avm_waitrequest_o   => hr_sf_waitrequest,
         m_avm_write_o          => hr_core_write_o,
         m_avm_read_o           => hr_core_read_o,
         m_avm_address_o        => hr_core_address_o,
         m_avm_writedata_o      => hr_core_writedata_o,
         m_avm_byteenable_o     => hr_core_byteenable_o,
         m_avm_burstcount_o     => hr_core_burstcount_o,
         m_avm_readdata_i       => hr_core_readdata_i,
         m_avm_readdatavalid_i  => hr_core_readdatavalid_i,
         m_avm_waitrequest_i    => hr_core_waitrequest_i
      ); -- hr_arbit_inst

   -- The drive LED: green while a cartridge loads (main.vhd), yellow while a save is not yet in
   -- the file on the SD card (the cache of drive 0 is dirty: from the save until the end of the
   -- write-back; do not switch off then)
   cdc_vd_dirty_inst : xpm_cdc_single
      generic map (
         DEST_SYNC_FF   => 2,
         SRC_INPUT_REG  => 0
      )
      port map (
         src_clk  => qnice_clk_i,
         src_in   => qnice_vd_dirty(0),
         dest_clk => sys_clk,
         dest_out => main_vd_dirty
      ); -- cdc_vd_dirty_inst

   main_drive_led_o     <= main_led or main_vd_dirty;
   main_drive_led_col_o <= x"FFFF00" when main_vd_dirty = '1' else main_led_col;

   ---------------------------------------------------------------------------------------------
   -- Loader: cartridge (manual load) and boot ROM (auto-load), see lynx_loader.vhd. Spans the
   -- QNICE and the core clocks.
   ---------------------------------------------------------------------------------------------

   lynx_loader_inst : entity work.lynx_loader
      port map (
         qnice_clk_i          => qnice_clk_i,
         qnice_rst_i          => qnice_rst_i,
         qnice_sel_cart_i     => qnice_sel_cart,
         qnice_sel_boot_i     => qnice_sel_boot,
         qnice_addr_i         => qnice_dev_addr_i,
         qnice_data_i         => qnice_dev_data_i,
         qnice_ce_i           => qnice_dev_ce_i,
         qnice_we_i           => qnice_dev_we_i,
         qnice_data_o         => qnice_loader_data,
         qnice_wait_o         => qnice_loader_wait,
         qnice_game_rst_o     => qnice_game_rst,
         qnice_game_we_o      => qnice_game_we,
         qnice_game_data_o    => qnice_game_data,
         main_clk_i           => sys_clk,
         main_rst_i           => sys_rst,
         main_cart_download_o => main_cart_download,
         main_ioctl_wr_o      => main_ioctl_wr,
         main_ioctl_addr_o    => main_ioctl_addr,
         main_ioctl_dout_o    => main_ioctl_dout,
         main_bios_wr_o       => main_bios_wr,
         main_bios_addr_o     => main_bios_addr,
         main_bios_data_o     => main_bios_data
      ); -- lynx_loader_inst

   ---------------------------------------------------------------------------------------------
   -- Sticks (P4 step 2, padkit in vhdl/padkit; README of padkit): one decoder per joystick port
   -- makes a virtual pad (d-pad, Fire, B2, B3, Select, Start) of the debounced lines and of the
   -- paddle pins 9 and 5 (buttons 2 and 3), for the stick type of the port in the Sticks
   -- submenu. keyboard.vhd maps the pads (both ports the same) and the keys to the Lynx buttons
   -- with the lists of the Sticks and Keys submenus. The framework gates the lines of a port with the joystick bit
   -- of its CSR (off while the menu is open) but never the paddle pins: the Shell copies the CSR
   -- into the register of the test screen in every HANDLE_IO (PT_CORE_IO), and a pad reaches the
   -- Lynx only while the bit of its port is on and the stick test screen is closed.
   ---------------------------------------------------------------------------------------------

   pad1_inst : entity work.pad_decoder
      generic map (
         G_CLK_HZ    => CORE_CLK_SPEED
      )
      port map (
         clk_i       => sys_clk,
         reset_i     => sys_rst,
         up_n_i      => main_joy_1_up_n_i,
         down_n_i    => main_joy_1_down_n_i,
         left_n_i    => main_joy_1_left_n_i,
         right_n_i   => main_joy_1_right_n_i,
         fire_n_i    => main_joy_1_fire_n_i,
         pot9_i      => main_pot1_x_i,
         pot5_i      => main_pot1_y_i,
         type_i      => std_logic_vector(to_unsigned(main_pad1_type, 3)),
         pad_o       => main_pad1,
         raw9_o      => main_pad1_raw9,
         raw5_o      => main_pad1_raw5,
         class9_o    => main_pad1_class9,
         class5_o    => main_pad1_class5,
         ignored9_o  => main_pad1_ignored9,
         ignored5_o  => main_pad1_ignored5
      ); -- pad1_inst

   pad2_inst : entity work.pad_decoder
      generic map (
         G_CLK_HZ    => CORE_CLK_SPEED
      )
      port map (
         clk_i       => sys_clk,
         reset_i     => sys_rst,
         up_n_i      => main_joy_2_up_n_i,
         down_n_i    => main_joy_2_down_n_i,
         left_n_i    => main_joy_2_left_n_i,
         right_n_i   => main_joy_2_right_n_i,
         fire_n_i    => main_joy_2_fire_n_i,
         pot9_i      => main_pot2_x_i,
         pot5_i      => main_pot2_y_i,
         type_i      => std_logic_vector(to_unsigned(main_pad2_type, 3)),
         pad_o       => main_pad2,
         raw9_o      => main_pad2_raw9,
         raw5_o      => main_pad2_raw5,
         class9_o    => main_pad2_class9,
         class5_o    => main_pad2_class5,
         ignored9_o  => main_pad2_ignored9,
         ignored5_o  => main_pad2_ignored5
      ); -- pad2_inst

   -- The lists of the Sticks and Keys submenus (radio_hold: held while the Shell moves a selection)
   pad_lists_proc : process (sys_clk)
   begin
      if rising_edge(sys_clk) then
         main_pad1_type <= radio_hold(main_osm_control_i, C_MENU_PAD1_1BTN, 6, main_pad1_type);
         main_pad2_type <= radio_hold(main_osm_control_i, C_MENU_PAD2_1BTN, 6, main_pad2_type);
         main_btn_list(0) <= radio_hold(main_osm_control_i, C_MENU_MAP_FIRE_A,   6, main_btn_list(0));
         main_btn_list(1) <= radio_hold(main_osm_control_i, C_MENU_MAP_B2_A,     6, main_btn_list(1));
         main_btn_list(2) <= radio_hold(main_osm_control_i, C_MENU_MAP_B3_A,     6, main_btn_list(2));
         main_btn_list(3) <= radio_hold(main_osm_control_i, C_MENU_MAP_SELECT_A, 6, main_btn_list(3));
         main_btn_list(4) <= radio_hold(main_osm_control_i, C_MENU_MAP_START_A,  6, main_btn_list(4));
         main_key_list(0) <= radio_hold(main_osm_control_i, C_MENU_KEY_A_Z,     13, main_key_list(0));
         main_key_list(1) <= radio_hold(main_osm_control_i, C_MENU_KEY_B_Z,     13, main_key_list(1));
         main_key_list(2) <= radio_hold(main_osm_control_i, C_MENU_KEY_OPT1_Z,  13, main_key_list(2));
         main_key_list(3) <= radio_hold(main_osm_control_i, C_MENU_KEY_OPT2_Z,  13, main_key_list(3));
         main_key_list(4) <= radio_hold(main_osm_control_i, C_MENU_KEY_PAUSE_Z, 13, main_key_list(4));
      end if;
   end process pad_lists_proc;

   pad_maps_gen : for i in 0 to 4 generate
      main_btn_map(3 * i + 2 downto 3 * i) <= std_logic_vector(to_unsigned(main_btn_list(i), 3));
      main_key_map(4 * i + 3 downto 4 * i) <= std_logic_vector(to_unsigned(main_key_list(i), 4));
   end generate pad_maps_gen;

   -- To the Lynx only while the framework has the port on and the stick test screen is closed
   main_pad1_lynx <= main_pad1 when main_pad_joy1_on = '1' and main_pad_test_on = '0' else (others => '0');
   main_pad2_lynx <= main_pad2 when main_pad_joy2_on = '1' and main_pad_test_on = '0' else (others => '0');

   -- The register of the stick test screen (QNICE device C_DEV_LYNX_PAD, the Shell: stick_test.asm)
   pad_register_inst : entity work.pad_register
      port map (
         main_clk_i     => sys_clk,
         main_stat1_i   => pad_stat_word(main_pad1, main_pad1_class9, main_pad1_class5,
                                         main_pad1_ignored9, main_pad1_ignored5),
         main_raw1_i    => main_pad1_raw5 & main_pad1_raw9,
         main_type1_i   => std_logic_vector(to_unsigned(main_pad1_type, 3)),
         main_stat2_i   => pad_stat_word(main_pad2, main_pad2_class9, main_pad2_class5,
                                         main_pad2_ignored9, main_pad2_ignored5),
         main_raw2_i    => main_pad2_raw5 & main_pad2_raw9,
         main_type2_i   => std_logic_vector(to_unsigned(main_pad2_type, 3)),
         main_keys_i    => main_pad_keys,
         main_test_on_o => main_pad_test_on,
         main_joy1_on_o => main_pad_joy1_on,
         main_joy2_on_o => main_pad_joy2_on,
         qnice_clk_i    => qnice_clk_i,
         qnice_rst_i    => qnice_rst_i,
         qnice_sel_i    => qnice_sel_pad,
         qnice_addr_i   => qnice_dev_addr_i,
         qnice_data_i   => qnice_dev_data_i,
         qnice_ce_i     => qnice_dev_ce_i,
         qnice_we_i     => qnice_dev_we_i,
         qnice_data_o   => qnice_pad_data
      ); -- pad_register_inst

   ---------------------------------------------------------------------------------------------
   -- Menu selections that main.vhd needs as numbers (main clock domain)
   ---------------------------------------------------------------------------------------------

   -- Volume (from C16-MEGA65 V2.1 / C64MEGA65): the " Volume: %s" submenu is a 21-way radio group in
   -- 5% steps; its lowest bit (C_MENU_VOLUME'low) is 100% and its highest bit 0%. The decoder HOLDS its
   -- value while no bit of the group is set (the Shell moves the selection one bit at a time and each bit
   -- crosses into the main clock domain on its own) and prefers the lower volume when two bits are set,
   -- so no loud sample gets through while the selection moves.
   volume_decode_proc : process (sys_clk)
   begin
      if rising_edge(sys_clk) then
         for b in C_MENU_VOLUME'low to C_MENU_VOLUME'high loop
            if main_osm_control_i(b) = '1' then
               main_volume <= C_MENU_VOLUME'high - b;  -- " 100%" -> 20 .. " 0%" -> 0
            end if;
         end loop;
      end if;
   end process volume_decode_proc;

   assert C_MENU_VOLUME_100 = C_MENU_VOLUME'low
      report "C_MENU_VOLUME_100 must be the first item of C_MENU_VOLUME"
      severity failure;

   -- Stereo Mix: MiSTer's AUDIO_MIX encoding (00 Full Stereo, 01 Wide, 10 Narrow, 11 Mono); holds its
   -- value like the volume decoder
   stereo_mix_decode_proc : process (sys_clk)
   begin
      if rising_edge(sys_clk) then
         if main_osm_control_i(C_MENU_STEREO_MIX_WIDE) = '1' then
            main_stereo_mix <= "01";
         elsif main_osm_control_i(C_MENU_STEREO_MIX_NARROW) = '1' then
            main_stereo_mix <= "10";
         elsif main_osm_control_i(C_MENU_STEREO_MIX_MONO) = '1' then
            main_stereo_mix <= "11";
         elsif main_osm_control_i(C_MENU_STEREO_MIX_FULL) = '1' then
            main_stereo_mix <= "00";
         end if;
      end if;
   end process stereo_mix_decode_proc;

   -- Orientation, flickerblend and fast-forward speed: the index of the selected line in its radio
   -- group is the value of the status bits of upstream's CONF_STR. Held like the volume, so that the
   -- core never sees a passing value.
   radio_decode_proc : process (sys_clk)
   begin
      if rising_edge(sys_clk) then
         if main_osm_control_i(C_MENU_ORIENT_HORZ) = '1' then
            main_orientation <= "00";
         elsif main_osm_control_i(C_MENU_ORIENT_VERT) = '1' then
            main_orientation <= "01";
         elsif main_osm_control_i(C_MENU_ORIENT_VERT180) = '1' then
            main_orientation <= "10";
         end if;

         if main_osm_control_i(C_MENU_BLEND_OFF) = '1' then
            main_flickerblend <= "00";
         elsif main_osm_control_i(C_MENU_BLEND_2) = '1' then
            main_flickerblend <= "01";
         elsif main_osm_control_i(C_MENU_BLEND_3) = '1' then
            main_flickerblend <= "10";
         end if;

         if main_osm_control_i(C_MENU_FF_400) = '1' then
            main_ff_speed <= "00";
         elsif main_osm_control_i(C_MENU_FF_133) = '1' then
            main_ff_speed <= "01";
         elsif main_osm_control_i(C_MENU_FF_160) = '1' then
            main_ff_speed <= "10";
         elsif main_osm_control_i(C_MENU_FF_200) = '1' then
            main_ff_speed <= "11";
         end if;
      end if;
   end process radio_decode_proc;

   ---------------------------------------------------------------------------------------------
   -- Audio and video settings (QNICE clock domain)
   ---------------------------------------------------------------------------------------------

   -- Due to a discussion on the MEGA65 discord (https://discord.com/channels/719326990221574164/794775503818588200/1039457688020586507)
   -- we decided to choose a naming convention for the PAL modes that might be more intuitive for the end users than it is
   -- for the programmers: "4:3" means "meant to be run on a 4:3 monitor", "5:4 on a 5:4 monitor".
   -- The technical reality is though, that in our "5:4" mode we are actually doing a 4/3 aspect ratio adjustment
   -- while in the 4:3 mode we are outputting a 5:4 image. This is kind of odd, but it seemed that our 4/3 aspect ratio
   -- adjusted image looks best on a 5:4 monitor and the other way round.
   -- Not sure if this will stay forever or if we will come up with a better naming convention.
   qnice_video_mode        <= C_VIDEO_SVGA_800_60   when qnice_osm_control_i(C_MENU_HDMI_800_60)    = '1' else
                              C_VIDEO_HDMI_720_5994 when qnice_osm_control_i(C_MENU_HDMI_720_5994)  = '1' else
                              C_VIDEO_HDMI_640_60   when qnice_osm_control_i(C_MENU_HDMI_640_60)    = '1' else
                              C_VIDEO_HDMI_5_4_50   when qnice_osm_control_i(C_MENU_HDMI_5_4_50)    = '1' else
                              C_VIDEO_HDMI_4_3_50   when qnice_osm_control_i(C_MENU_HDMI_4_3_50)    = '1' else
                              C_VIDEO_HDMI_16_9_50  when qnice_osm_control_i(C_MENU_HDMI_16_9_50)   = '1' else
                              C_VIDEO_HDMI_16_9_60;
   qnice_video_mode_o      <= qnice_video_mode;

   -- HDMI fit (P2): with "HDMI: Zoom-in" (the default) ascal scales the Lynx picture alone (its
   -- input window comes from lynx_core.sv, the picture of the mode shown) into the largest
   -- rectangle of the picture's shape (lynx_hdmi_fit.vhd): landscape 1120 x 714 at 720p,
   -- portrait (Vert, Vert180) the full height. Without Zoom-in the whole 320 x 240 canvas is
   -- shown 4:3, as in P1. The C64 crop of the framework (crop.vhd) is not used.
   qnice_portrait          <= qnice_osm_control_i(C_MENU_ORIENT_VERT) or qnice_osm_control_i(C_MENU_ORIENT_VERT180);

   i_lynx_hdmi_fit : entity work.lynx_hdmi_fit
      port map (
         video_mode_i => qnice_video_mode,
         portrait_i   => qnice_portrait,
         rect_o       => qnice_orect
      ); -- i_lynx_hdmi_fit

   qnice_hdmi_orect_o      <= qnice_osm_control_i(C_MENU_HDMI_ZOOM) & qnice_orect;
   video_iwin_o            <= main_osm_control_i(C_MENU_HDMI_ZOOM) & main_iwin;

   -- Use On-Screen-Menu selections to configure several audio and video settings
   -- Video and audio mode control
   qnice_dvi_o             <= qnice_osm_control_i(C_MENU_HDMI_DVI); -- 0=HDMI (with sound), 1=DVI (no sound)

   -- no scandoubler when using the retro 15 kHz RGB mode
   qnice_scandoubler_o     <= (not qnice_osm_control_i(C_MENU_VGA_15KHZHSVS)) and
                              (not qnice_osm_control_i(C_MENU_VGA_15KHZCS));

   qnice_audio_mute_o      <= '0';                                       -- audio is not muted
   qnice_audio_filter_o    <= qnice_osm_control_i(C_MENU_IMPROVE_AUDIO); -- 0 = raw audio, 1 = use filters from globals.vhd
   qnice_zoom_crop_o       <= '0';     -- the C64 crop window of crop.vhd: never (Zoom-in is the HDMI fit above)
   qnice_retro15khz_o      <= qnice_osm_control_i(C_MENU_VGA_15KHZHSVS) or qnice_osm_control_i(C_MENU_VGA_15KHZCS);
   qnice_csync_o           <= qnice_osm_control_i(C_MENU_VGA_15KHZCS);   -- Composite sync (CSYNC)
   qnice_osm_cfg_scaling_o <= qnice_osm_control_i(c_menu_osm_scaling);

   -- ascal filters that are applied while processing the input
   -- 00 : Nearest Neighbour
   -- 01 : Bilinear
   -- 10 : Sharp Bilinear
   -- 11 : Bicubic
   qnice_ascal_mode_o      <= "00";

   -- If polyphase is '1' then the ascal filter mode is ignored and polyphase filters are used instead
   qnice_ascal_polyphase_o <= '0';     -- ASCAL_USAGE = 1: the Shell sets the mode (LOAD_HDMI_FILTER)

   -- ascal triple-buffering
   -- @TODO: Right now, the M2M framework only supports OFF, so do not touch until the framework is upgraded
   qnice_ascal_triplebuf_o <= '0';

   -- Both joystick ports drive the same Lynx controls (keyboard.vhd, P4 step 2: the same mapping
   -- for both): nothing to flip
   qnice_flip_joyports_o   <= '0';

   ---------------------------------------------------------------------------------------------
   -- Core specific device handling (QNICE clock domain, device IDs in globals.vhd)
   ---------------------------------------------------------------------------------------------

   qnice_sel_cart <= '1' when qnice_dev_id_i = C_DEV_LYNX_CART else '0';
   qnice_sel_boot <= '1' when qnice_dev_id_i = C_DEV_LYNX_BOOT else '0';
   qnice_sel_ss   <= '1' when qnice_dev_id_i = C_DEV_LYNX_SS   else '0';
   qnice_sel_vd   <= '1' when qnice_dev_id_i = C_DEV_LYNX_VD   else '0';    -- P4
   qnice_sel_ssbuf <= '1' when qnice_dev_id_i = C_DEV_LYNX_SSBUF else '0';  -- P4 (registered in ss_file)
   qnice_sel_pad  <= '1' when qnice_dev_id_i = C_DEV_LYNX_PAD  else '0';    -- P4 step 2 (padkit)

   qnice_dev_data_o <= qnice_loader_data   when qnice_sel_cart = '1' or qnice_sel_boot = '1' else
                       qnice_ss_data       when qnice_sel_ss = '1' else
                       qnice_vd_data       when qnice_sel_vd = '1' else
                       qnice_ssbuf_data    when qnice_sel_ssbuf = '1' else
                       qnice_pad_data      when qnice_sel_pad = '1' else
                       qnice_vfilters_data when qnice_dev_id_i = C_DEV_VFILTERS else
                       x"EEEE";

   -- HDMI filter coefficients, preloaded from video_filters.rom, which make_rom.sh regenerates from
   -- M2M/video_filters/ on every build (from C16-MEGA65 V2.1)
   i_video_filters : entity work.video_filters
      port map (
         qnice_clk_i       => qnice_clk_i,
         qnice_addr_i      => qnice_dev_addr_i(9 downto 0),
         qnice_data_o      => qnice_vfilters_data
      ); -- i_video_filters
   qnice_dev_wait_o <= qnice_loader_wait or qnice_ssbuf_wait;

end architecture synthesis;
