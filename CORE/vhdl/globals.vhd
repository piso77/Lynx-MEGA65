----------------------------------------------------------------------------------
-- MiSTer2MEGA65 Framework
--
-- Global Constants
--
-- based on VIC20MEGA65 by MJoergen and sy2002 in 2023 and on MSX-MEGA65
-- based on AtariLynx_MiSTer by Robert Peip (FPGAzumSpass)
-- port done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library IEEE;
use IEEE.STD_LOGIC_1164.ALL;
use IEEE.NUMERIC_STD.ALL;

library work;
use work.qnice_tools.all;
use work.video_modes_pkg.all;

package globals is

----------------------------------------------------------------------------------------------------------
-- QNICE Firmware
----------------------------------------------------------------------------------------------------------

-- QNICE Firmware: Use the regular QNICE "operating system" called "Monitor" while developing and
-- debugging the firmware/ROM itself. If you are using the M2M ROM (the "Shell") as provided by the
-- framework, then always use the release version of the M2M firmware: QNICE_FIRMWARE_M2M
--
-- Hint: You need to run QNICE/tools/make-toolchain.sh to obtain "monitor.rom" and
-- you need to run CORE/m2m-rom/make_rom.sh to obtain the .rom file
constant QNICE_FIRMWARE_MONITOR   : string  := "../../../M2M/QNICE/monitor/monitor.rom";    -- debug/development
constant QNICE_FIRMWARE_M2M       : string  := "../../../CORE/m2m-rom/m2m-rom.rom";         -- release

-- Select firmware here
constant QNICE_FIRMWARE           : string  := QNICE_FIRMWARE_M2M;

----------------------------------------------------------------------------------------------------------
-- Clock Speed(s)
--
-- Important: Make sure that you use very exact numbers - down to the actual Hertz - because some cores
-- rely on these exact numbers. By default M2M supports one core clock speed. In case you need more,
-- then add all the clocks speeds here by adding more constants.
----------------------------------------------------------------------------------------------------------

-- Lynx core clock speed: 100 MHz / 5 * 48.125 / 15 = 64.1667 MHz, see clk.vhd (MiSTer: clk_sys,
-- 64 MHz). P2: 0.26 % fast, so that a Lynx game at its usual 59.90 Hz runs a little faster than
-- the 60 Hz HDMI output and "Sync core to 60 Hz" can hold it there (lynx_core.sv)
constant CORE_CLK_SPEED       : natural := 64_166_667;

-- System clock speed (crystal that is driving the FPGA) and QNICE clock speed
-- !!! Do not touch !!!
constant BOARD_CLK_SPEED      : natural := 100_000_000;
constant QNICE_CLK_SPEED      : natural := 50_000_000;   -- a change here has dependencies in qnice_globals.vhd

----------------------------------------------------------------------------------------------------------
-- Video Mode
----------------------------------------------------------------------------------------------------------

-- Rendering constants (in pixels)
--    VGA_*   size of the core's target output post scandoubler
--    If in doubt, use twice the values found in this link:
--    https://mister-devel.github.io/MkDocs_MiSTer/advanced/nativeres/#arcade-core-default-native-resolutions
-- lynx_core.sv reads the Lynx picture into a 320 x 240 canvas (8 clk_main per pixel, 15.75 kHz):
-- the OSM needs the room (a bare 160 x 102 gives 20 x 12 characters), and 320 x 240 shown 4:3
-- on HDMI has square pixels, the Lynx's own 80:51. The OSM overlay counts columns at twice the
-- pixel rate after the scandoubler (see video_ce_ovl_o in main.vhd), rows in scandoubled lines:
-- 640 x 480 = 40 x 30 characters.
constant VGA_DX               : natural := 640;
constant VGA_DY               : natural := 480;

--    FONT_*  size of one OSM character
constant FONT_FILE            : string  := "../font/Anikki-16x16-m2m.rom";
constant FONT_DX              : natural := 16;
constant FONT_DY              : natural := 16;

-- Constants for the OSM screen memory
constant CHARS_DX             : natural := VGA_DX / FONT_DX;
constant CHARS_DY             : natural := VGA_DY / FONT_DY;
constant CHAR_MEM_SIZE        : natural := CHARS_DX * CHARS_DY;
constant VRAM_ADDR_WIDTH      : natural := f_log2(CHAR_MEM_SIZE);

----------------------------------------------------------------------------------------------------------
-- Lynx specific constants
----------------------------------------------------------------------------------------------------------

-- QNICE devices of the loader (lynx_loader.vhd)
constant C_DEV_LYNX_CART      : std_logic_vector(15 downto 0) := x"0100";     -- cartridge: CRT/ROM loader protocol, CSR in window 0xFFFF
constant C_DEV_LYNX_BOOT      : std_logic_vector(15 downto 0) := x"0101";     -- boot ROM (512 bytes): plain byte writes
constant C_DEV_LYNX_SS        : std_logic_vector(15 downto 0) := x"0102";     -- savestates (P3): command and status (lynx_savestate.vhd)
constant C_DEV_LYNX_VD        : std_logic_vector(15 downto 0) := x"0103";     -- P4: vdrives.vhd (drive 0: the states file)
constant C_DEV_LYNX_SSBUF     : std_logic_vector(15 downto 0) := x"0104";     -- P4: mount buffer of the states file = the slots (ss_file.vhd)
constant C_DEV_LYNX_PAD       : std_logic_vector(15 downto 0) := x"0105";     -- P4 step 2: the register of the stick test screen (padkit pad_register.vhd)
constant C_DEV_VFILTERS       : std_logic_vector(15 downto 0) := x"010B";     -- HDMI filter coefficients (read-only BRAM, video_filters.vhd)

-- HyperRAM map (P3), in 4k-word windows of 8 KB as the C_HMAP_* constants of the M2M template:
-- the framework (ascal's frame buffer, 1 MB at 0) owns the first 4 MB (x"0000" .. x"01FF"); the
-- savestates are the core's only data in the HyperRAM: four slots of 128 KB (64K words) from 4 MB on.
-- P4: the same 512 KB are the mount buffer of the states file /lynx/states.sav (ss_file.vhd)
constant C_HMAP_SAVESTATES    : std_logic_vector(15 downto 0) := x"0200";

----------------------------------------------------------------------------------------------------------
-- Virtual Drive Management System
----------------------------------------------------------------------------------------------------------

-- Virtual drive management system (handled by vdrives.vhd and the firmware)
-- If you are not using virtual drives, make sure that:
--    C_VDNUM        is 0
--    C_VD_DEVICE    is x"EEEE"
--    C_VD_BUFFER    is (x"EEEE", x"EEEE")
-- Otherwise make sure that you wire C_VD_DEVICE in the qnice_ramrom_devices process and that you
-- have as many appropriately sized RAM buffers for disk images as you have drives
type vd_buf_array is array(natural range <>) of std_logic_vector;
-- P4: drive 0 is the savestate file /lynx/states.sav (512 KB, the menu line "States file" in the
-- Savestates submenu; the Shell mounts it at the start), its mount buffer the four slots
constant C_VDNUM              : natural := 1;                                          -- amount of virtual drives; maximum is 15
constant C_VD_DEVICE          : std_logic_vector(15 downto 0) := C_DEV_LYNX_VD;        -- device number of vdrives.vhd device
constant C_VD_BUFFER          : vd_buf_array := (  C_DEV_LYNX_SSBUF,                  -- drive 0: the states file
                                                   x"EEEE");                           -- Always finish the array using x"EEEE"

----------------------------------------------------------------------------------------------------------
-- System for handling simulated cartridges and ROM loaders
----------------------------------------------------------------------------------------------------------

type crtrom_buf_array is array(natural range<>) of std_logic_vector;
constant ENDSTR : character := character'val(0);

-- Cartridges and ROMs can be stored into QNICE devices, HyperRAM and SDRAM
constant C_CRTROMTYPE_DEVICE     : std_logic_vector(15 downto 0) := x"0000";
constant C_CRTROMTYPE_HYPERRAM   : std_logic_vector(15 downto 0) := x"0001";
constant C_CRTROMTYPE_SDRAM      : std_logic_vector(15 downto 0) := x"0002";           -- @TODO/RESERVED for future R4 boards

-- Types of automatically loaded ROMs:
-- If a mandatory file is missing, then the core outputs the missing file and goes fatal
constant C_CRTROMTYPE_MANDATORY  : std_logic_vector(15 downto 0) := x"0003";
constant C_CRTROMTYPE_OPTIONAL   : std_logic_vector(15 downto 0) := x"0004";

-- Manually loadable ROMs and cartridges as defined in config.vhd
--
-- If you are not using this, then make sure that:
--    C_CRTROMS_MAN_NUM   is 0
--    C_CRTROMS_MAN       is (x"EEEE", x"EEEE", x"EEEE")
-- Each entry of the array consists of two constants:
--    1) Type of CRT or ROM: Load to a QNICE device, load into HyperRAM, load into SDRAM
--    2) If (1) = QNICE device, then this is the device ID
--       else it is a 4k window in HyperRAM or in SDRAM
-- In case we are loading to a QNICE device, then the control and status register is located at the 4k window 0xFFFF.
-- @TODO: See @TODO for more details about the control and status register
constant C_CRTROMS_MAN_NUM       : natural := 1;                                       -- Amount of manually loadable ROMs and carts, maximum is 16
constant C_CRTROMS_MAN           : crtrom_buf_array := ( C_CRTROMTYPE_DEVICE, C_DEV_LYNX_CART,   -- Cartridge: (*.lnx, *.lyx, *.o)
                                                         x"EEEE");                     -- Always finish the array using x"EEEE"


-- Automatically loaded ROMs: These ROMs are loaded before the core starts
--
-- Works similar to manually loadable ROMs and cartridges and each line item has two additional parameters:
--    1) and 2) see above
--    3) Mandatory or optional ROM
--    4) Start address of ROM file name within C_CRTROM_AUTO_NAMES
-- If you are not using this, then make sure that:
--    C_CRTROMS_AUTO_NUM  is 0
--    C_CRTROMS_AUTO      is (x"EEEE", x"EEEE", x"EEEE", x"EEEE", x"EEEE")
-- How to pass the filenames of the ROMs to the framework:
--    C_CRTROMS_AUTO_NAMES is a concatenation of all filenames (see config.vhd's WHS_DATA for an example of how to concatenate)
--    The start addresses of the filename can be determined similarly to how it is done in config.vhd's HELP_x_START
--    using a concatenated addition and VHDL's string length operator.
--    IMPORTANT: a) The framework is not doing any consistency or error check when it comes to C_CRTROMS_AUTO_NAMES, so you
--                  need to be extra careful that the string itself plus the start position of the namex are correct.
--               b) Don't forget to zero-terminate each of your substrings of C_CRTROMS_AUTO_NAMES by adding "& ENDSTR;"
--               c) Don't forget to finish the C_CRTROMS_AUTO array with x"EEEE"

-- Lynx: the boot ROM is optional: without it, BS93 homebrew still runs, and m2m-rom.asm shows a
-- help screen in PREP_START. It goes straight into the boot RAM of the core (no CSR).
constant AUTO_BOOT               : string  := "/lynx/lynxboot.img" & ENDSTR;
constant AUTO_BOOT_START         : std_logic_vector(15 downto 0) := x"0000";

constant C_CRTROMS_AUTO_NUM      : natural := 1;                                       -- Amount of automatically loadable ROMs and carts, maximum is 16
constant C_CRTROMS_AUTO_NAMES    : string  := AUTO_BOOT;
constant C_CRTROMS_AUTO          : crtrom_buf_array := ( C_CRTROMTYPE_DEVICE, C_DEV_LYNX_BOOT, C_CRTROMTYPE_OPTIONAL, AUTO_BOOT_START,
                                                         x"EEEE");                     -- Always finish the array using x"EEEE"

----------------------------------------------------------------------------------------------------------
-- Audio filters
--
-- If you use audio filters, then you need to copy the correct values from the MiSTer core
-- that you are porting: sys/sys_top.v
----------------------------------------------------------------------------------------------------------

-- Sample values from the C64: @TODO: Adjust to your needs
constant audio_flt_rate : std_logic_vector(31 downto 0) := std_logic_vector(to_signed(7056000, 32));
constant audio_cx       : std_logic_vector(39 downto 0) := std_logic_vector(to_signed(4258969, 40));
constant audio_cx0      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(3, 8));
constant audio_cx1      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(2, 8));
constant audio_cx2      : std_logic_vector( 7 downto 0) := std_logic_vector(to_signed(1, 8));
constant audio_cy0      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed(-6216759, 24));
constant audio_cy1      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed( 6143386, 24));
constant audio_cy2      : std_logic_vector(23 downto 0) := std_logic_vector(to_signed(-2023767, 24));
constant audio_att      : std_logic_vector( 4 downto 0) := "00000";
constant audio_mix      : std_logic_vector( 1 downto 0) := "00"; -- 0 - no mix, 1 - 25%, 2 - 50%, 3 - 100% (mono)

----------------------------------------------------------------------------------------------------------
-- File browser of the Shell
----------------------------------------------------------------------------------------------------------

-- The file browser keeps the names of the current folder in a RAM of the framework (QNICE device
-- 0x0008, see M2M/rom/dirbrowse.asm) and its list in the QNICE RAM. C_FB_NAMES_AW is the address
-- width of the RAM in 16-bit words: 12 = 4K words (2 RAMB36) .. 16 = 64K words (32 RAMB36).
-- 16 holds about 2,800 names of 45 characters. CORE/m2m-rom/make_rom.sh passes it to the Shell.
constant C_FB_NAMES_AW        : natural := 16;

end package globals;

