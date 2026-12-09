----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65: the states file (P4) at the level of mega65.vhd (xsim)
--
-- The whole core, mega65.vhd (clk.vhd, main.vhd with the Lynx core, lynx_loader.vhd,
-- lynx_savestate.vhd, vdrives.vhd, ss_file.vhd, the two HyperRAM masters behind avm_arbit),
-- with its QNICE device bus driven the way the Shell drives it, the resets of the framework
-- (M2M/vhdl/top_mega65-r6.vhd: main_reset_m2m_i = M2M$CSR_RESET or main_rst_o,
-- main_reset_core_i = M2M$CSR_RESET, here through two flip-flops into the core clock) and a
-- HyperRAM model behind hr_core_* (the four slots from C_HMAP_SAVESTATES on; a write burst takes
-- its first word, then the rest after 6 clocks (command and latency), then holds the device for
-- 12 more clocks, a single word for 3; a read has a latency of 17 clocks; words never written
-- read as DEAD; an access outside the slots is an error). The worst case for the commit of a
-- save: in the last burst of the state (the burst before the bridge writes the header) the model
-- holds the HyperRAM for 2 us after the second word, as other traffic of the framework could;
-- the header is then still in the FIFO of the bridge when the bridge reports the save as done.
-- The Shell's work that is not in the VHDL is done by the bench: the copy of the file into the
-- mount buffer, the mount strobe of VD_STROBE_IM, the dirty flag of LYNX_SS_RUN.
--
-- Files (made by run_m65ss.sh): boot.hex (stubboot.img), cart_a.hex (frametag60.o), cart_b.hex
-- (frametag50.o), one byte per line; crcs.txt: zlib.crc32 of the two cartridges.
--
-- Each check prints "tb_m65ss: <check>: ok" or "tb_m65ss: ERROR: <check>"; the last line is
-- "tb_m65ss: END PASS" or "tb_m65ss: END FAIL (<n> errors)".
--   A  Writes of other devices at the addresses of the vdrives.vhd registers change no drive
--      register, mount nothing and leave the drive LED off.
--   B  The boot ROM, then cartridge A: the game of ss_file is zlib.crc32 of the file.
--   C  No file (memory only): the slots are empty after the configuration; a save, its commit
--      (the check record of the slot: magic, size, the CRC of the state in the HyperRAM, the
--      game), a load of the slot.
--   D  The game check: cartridge B refuses the slot of A ("another game", result 4); A again
--      loads it (a cartridge load keeps the slots); an eject refuses it.
--   E  A file: the copy of 512 KB through the mount buffer, read back at the window and slot
--      boundaries, nothing beyond the file; the mount strobe, the check of every slot: slot 0
--      valid, slot 1 a cut write (a byte of the state differs from its record: empty), slot 2
--      of game B (another game), slot 3 blank (empty).
--   F  A save into slot 4 with the file mounted: its record; the dirty flag makes the drive
--      LED yellow; the record sector and the first sector of the slot read back through the
--      mount buffer as the Shell's write-back reads them; the end of the write-back turns the
--      LED off. The slots go to slots.hex: run_m65ss.sh checks them with states_tool.py (the
--      tool for the file on the SD card): slots 1 and 4 valid of game A, 2 cut, 3 of game B.
--   G  A reset of the core (the hold of the Shell): the file stays mounted, the slots stay.
--   J  An unmount (size 0): the slots stay (memory only from then on).
--   H  A restart of the Shell (the QNICE reset): no file, no slot.
--   I  A second mount after the restart and cartridge A again: slot 1 with a correct CRC but
--      another magic and slot 2 with another size are empty, slots 0 and 3 are valid.
--   K  The HyperRAM side restarts (the half of a press of the reset button that loses accesses:
--      hr_rst for 20 us; the core is not reset here, so that no command waits for the 1 s
--      timeout of the bridge) while an access is on its way: a read of the mount buffer that
--      the HyperRAM has taken (K1) and one that still waits in the FIFO (K1b) end after the
--      restart with their own byte, and the reads after them too (no second answer); a commit
--      loses its read (K2: the save is done, the slot stays empty, a new save works, also
--      right after the press: the device is busy until the HyperRAM is back, and the bench,
--      like LYNX_SS_RUN, waits while it is busy before a command); a check
--      loses its read (K3: it starts again, same results); a save of the bridge loses writes
--      (K4: it fails, the slot is empty, a new save works); a load of the bridge loses a read
--      (K5: it fails, the next commands work). In every phase an access of the mount buffer
--      that does not end within 1 ms is an error, an access of the loader within 20 ms (it waits
--      out an eject, 8.2 ms), a command of the bridge within 60 ms (P3's bridge and the first
--      P4 ss_file waited for ever).
-- Mutants: CORE/sim/run_m65ss.sh mutants (each must end with END FAIL; elaborated with
-- G_STOP = true, so a run ends at its first error).
-- G_FROM_K = true (run_m65ss.sh k, for work on phase K only): after B a save into slot 1, the
-- slots of the end of I made from it in the model (slot 2 with magic "SSF2", slot 3 with size
-- 66,562, slot 4 a copy) and the file mounted, then K. The full run is the test.
--
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

library std;
   use std.textio.all;

library work;
   use work.globals.all;

entity tb_m65ss is
   generic (
      G_STOP   : boolean := false;       -- end at the first error (the mutant runs)
      G_FROM_K : boolean := false        -- after B straight to K, the slots of I put into the
                                         -- model by the bench (run_m65ss.sh k: work on K only)
   );
end entity tb_m65ss;

architecture sim of tb_m65ss is

   constant C_DEV_NONE : std_logic_vector(15 downto 0) := x"01FF";   -- no device has this number
   constant C_BASE     : natural := to_integer(unsigned(C_HMAP_SAVESTATES)) * 4096;
   constant C_SLOT_W   : natural := 65536;                           -- HyperRAM words per slot
   constant C_HR_WORDS : natural := 4 * C_SLOT_W;
   constant C_STATE_B  : natural := 66560;
   constant C_STATE_W  : natural := C_STATE_B / 2;
   constant C_SLOT_B   : natural := 131072;
   constant C_FILE_B   : natural := 4 * C_SLOT_B;
   constant C_W_BUSY   : natural := 12;
   constant C_W_BUSY1  : natural := 3;
   constant C_W_LAT    : natural := 6;
   constant C_STALL    : natural := 200;                             -- 2 us in the last burst of a save
   constant C_R_LAT    : natural := 17;
   constant C_PRESS    : time    := 20 us;                           -- K: the HyperRAM side restarts
   constant C_CSR      : natural := 16#FFFF000#;                     -- the CSR window of the loader

   -- the HyperRAM of the slots
   type t_hram is protected
      procedure put(a : natural; d : std_logic_vector(15 downto 0); be : std_logic_vector(1 downto 0));
      impure function get(a : natural) return std_logic_vector;
   end protected t_hram;

   type t_hram is protected body
      type     t_mem is array (0 to C_HR_WORDS - 1) of std_logic_vector(15 downto 0);
      variable mem : t_mem := (others => x"DEAD");

      procedure put(a : natural; d : std_logic_vector(15 downto 0); be : std_logic_vector(1 downto 0)) is
      begin
         if be(0) = '1' then
            mem(a)(7 downto 0) := d(7 downto 0);
         end if;
         if be(1) = '1' then
            mem(a)(15 downto 8) := d(15 downto 8);
         end if;
      end procedure put;

      impure function get(a : natural) return std_logic_vector is
      begin
         return mem(a);
      end function get;
   end protected body t_hram;

   shared variable hram : t_hram;

   signal clk_100       : std_logic := '0';
   signal qnice_clk     : std_logic := '0';
   signal hr_clk        : std_logic := '0';
   signal qnice_rst     : std_logic := '1';
   signal hr_rst        : std_logic := '1';
   signal csr_reset     : std_logic := '1';                  -- M2M$CSR_RESET (QNICE clock)
   signal csr_meta      : std_logic := '1';
   signal csr_main      : std_logic := '1';
   signal main_clk      : std_logic;
   signal main_rst      : std_logic;
   signal reset_m2m     : std_logic;
   signal reset_core    : std_logic;

   signal dev_id        : std_logic_vector(15 downto 0) := (others => '0');
   signal dev_addr      : std_logic_vector(27 downto 0) := (others => '0');
   signal dev_wdata     : std_logic_vector(15 downto 0) := (others => '0');
   signal dev_rdata     : std_logic_vector(15 downto 0);
   signal dev_ce        : std_logic := '0';
   signal dev_we        : std_logic := '0';
   signal dev_wait      : std_logic;

   signal hr_write      : std_logic;
   signal hr_read       : std_logic;
   signal hr_address    : std_logic_vector(31 downto 0);
   signal hr_writedata  : std_logic_vector(15 downto 0);
   signal hr_byteenable : std_logic_vector(1 downto 0);
   signal hr_burstcount : std_logic_vector(7 downto 0);
   signal hr_readdata   : std_logic_vector(15 downto 0) := (others => '0');
   signal hr_rdv        : std_logic := '0';
   signal hr_wait       : std_logic := '0';
   signal hr_outside    : natural := 0;                      -- accesses outside the slots
   signal hr_words_wr   : natural := 0;
   signal hr_stalls     : natural := 0;                      -- the 2 us holds in the last burst of a save

   -- K: the HyperRAM half of a press of the reset button. k_arm (set by the stimulus): 1 = press
   -- when the model takes the k_nth read (burst) since; 2 = hold the HyperRAM after the next
   -- single write and press when a read waits for it (still in its FIFO); 3 = press at the
   -- k_nth word written since
   signal k_arm         : natural range 0 to 3 := 0;
   signal k_nth         : natural := 1;
   signal k_fire        : std_logic := '0';
   signal button        : std_logic := '0';
   signal hr_presses    : natural := 0;

   signal drive_led     : std_logic;
   signal drive_led_col : std_logic_vector(23 downto 0);
   signal sdram_dq      : std_logic_vector(15 downto 0);

   -- CRC-32 (zlib) of one byte, as ss_file.vhd computes it
   function crc_byte(crc : std_logic_vector(31 downto 0); d : natural) return std_logic_vector is
      variable c : std_logic_vector(31 downto 0) := crc;
      variable b : std_logic_vector(7 downto 0) := std_logic_vector(to_unsigned(d, 8));
   begin
      for i in 0 to 7 loop
         if (c(0) xor b(i)) = '1' then
            c := ('0' & c(31 downto 1)) xor x"EDB88320";
         else
            c := '0' & c(31 downto 1);
         end if;
      end loop;
      return c;
   end function crc_byte;

   -- byte k of slot s in the HyperRAM (the file layout: little endian)
   impure function hr_byte(s : natural; k : natural) return natural is
      variable w : std_logic_vector(15 downto 0);
   begin
      w := hram.get(s * C_SLOT_W + k / 2);
      if k mod 2 = 0 then
         return to_integer(unsigned(w(7 downto 0)));
      end if;
      return to_integer(unsigned(w(15 downto 8)));
   end function hr_byte;

   -- zlib.crc32 of the state of slot s in the HyperRAM
   impure function slot_crc(s : natural) return std_logic_vector is
      variable c : std_logic_vector(31 downto 0) := x"FFFFFFFF";
   begin
      for k in 0 to C_STATE_B - 1 loop
         c := crc_byte(c, hr_byte(s, k));
      end loop;
      return not c;
   end function slot_crc;

   -- word i of the record of slot s (0 magic, 1 size, 2 CRC of the state, 3 game)
   impure function rec32(s : natural; i : natural) return std_logic_vector is
   begin
      return hram.get(s * C_SLOT_W + C_STATE_W + 2 * i + 1) & hram.get(s * C_SLOT_W + C_STATE_W + 2 * i);
   end function rec32;

begin

   clk_100   <= not clk_100 after 5 ns;
   qnice_clk <= not qnice_clk after 10 ns;
   hr_clk    <= not hr_clk after 5 ns;
   sdram_dq  <= (others => 'H');

   csr_sync_proc : process (main_clk)
   begin
      if rising_edge(main_clk) then
         csr_meta <= csr_reset;
         csr_main <= csr_meta;
      end if;
   end process csr_sync_proc;

   reset_m2m  <= csr_main or main_rst;
   reset_core <= csr_main;

   hr_rst_proc : process (hr_clk)
   begin
      if rising_edge(hr_clk) then
         hr_rst <= qnice_rst or button;
      end if;
   end process hr_rst_proc;

   button_proc : process
   begin
      wait until k_fire = '1';
      button     <= '1';
      hr_presses <= hr_presses + 1;
      wait for C_PRESS;
      button     <= '0';
   end process button_proc;

   -- the HyperRAM model
   hr_model_proc : process (hr_clk)
      type     t_hst is (H_FREE, H_WLAT, H_WRITE, H_STALL, H_BUSY, H_LAT, H_DATA, H_HOLD);
      variable st   : t_hst := H_FREE;
      variable cnt  : natural := 0;
      variable addr : integer := 0;
      variable left : natural := 0;
      variable bc   : natural := 0;
      variable last : boolean := false;                  -- the last burst of the state of a save
      variable done : boolean := false;                  -- K: pressed since k_arm was set
      variable kw   : natural := 0;                      -- K: words written since k_arm was set
      variable kr   : natural := 0;                      -- K: reads taken since k_arm was set

      impure function inside(a : integer) return boolean is
      begin
         return a >= 0 and a < C_HR_WORDS;
      end function inside;
   begin
      if rising_edge(hr_clk) then
         hr_rdv <= '0';
         k_fire <= '0';
         if k_arm = 0 then
            done := false;
            kw   := 0;
            kr   := 0;
         end if;
         if hr_rst = '1' then                            -- the controller restarts: the access
            st      := H_FREE;                           -- on its way is lost
            hr_wait <= '1';
         else
         case st is
            when H_FREE =>
               if hr_wait = '1' then                     -- out of a reset: ready from now on
                  hr_wait <= '0';
               elsif hr_write = '1' then
                  addr := to_integer(unsigned(hr_address)) - C_BASE;
                  bc   := to_integer(unsigned(hr_burstcount));
                  last := bc = 4 and inside(addr) and addr mod C_SLOT_W = C_STATE_W - 4;
                  if inside(addr) then
                     hram.put(addr, hr_writedata, hr_byteenable);
                  else
                     hr_outside <= hr_outside + 1;
                  end if;
                  hr_words_wr <= hr_words_wr + 1;
                  kw      := kw + 1;
                  addr    := addr + 1;
                  left    := bc - 1;
                  hr_wait <= '1';
                  if left = 0 and k_arm = 2 and not done then
                     st  := H_HOLD;                      -- K1b: a read shall wait in its FIFO
                  elsif left = 0 then
                     st  := H_BUSY;
                     cnt := C_W_BUSY1;
                  else
                     st  := H_WLAT;
                     cnt := C_W_LAT;
                  end if;
               elsif hr_read = '1' then
                  addr    := to_integer(unsigned(hr_address)) - C_BASE;
                  left    := to_integer(unsigned(hr_burstcount));
                  st      := H_LAT;
                  cnt     := C_R_LAT;
                  hr_wait <= '1';
                  kr      := kr + 1;
                  if k_arm = 1 and kr >= k_nth and not done then   -- K: taken, then lost
                     k_fire <= '1';
                     done   := true;
                  end if;
               end if;

            when H_HOLD =>                               -- K1b: until the press
               if hr_read = '1' and not done then
                  k_fire <= '1';
                  done   := true;
               end if;

            when H_WLAT | H_STALL =>
               if cnt <= 1 then
                  st      := H_WRITE;
                  hr_wait <= '0';
               else
                  cnt := cnt - 1;
               end if;

            when H_WRITE =>
               if hr_write = '1' then
                  if inside(addr) then
                     hram.put(addr, hr_writedata, hr_byteenable);
                  else
                     hr_outside <= hr_outside + 1;
                  end if;
                  hr_words_wr <= hr_words_wr + 1;
                  kw   := kw + 1;
                  addr := addr + 1;
                  left := left - 1;
                  if k_arm = 3 and kw >= k_nth and not done then  -- K4: in the middle of a save
                     k_fire <= '1';
                     done   := true;
                  end if;
                  if left = 0 then
                     st      := H_BUSY;
                     cnt     := C_W_BUSY;
                     hr_wait <= '1';
                  elsif last and left = 2 then
                     st         := H_STALL;
                     cnt        := C_STALL;
                     hr_wait    <= '1';
                     hr_stalls  <= hr_stalls + 1;
                  end if;
               end if;

            when H_BUSY =>
               if cnt <= 1 then
                  st      := H_FREE;
                  hr_wait <= '0';
               else
                  cnt := cnt - 1;
               end if;

            when H_LAT =>
               if cnt <= 1 then
                  st := H_DATA;
               else
                  cnt := cnt - 1;
               end if;

            when H_DATA =>
               if inside(addr) then
                  hr_readdata <= hram.get(addr);
               else
                  hr_readdata <= x"0BAD";
                  hr_outside  <= hr_outside + 1;
               end if;
               hr_rdv <= '1';
               addr   := addr + 1;
               left   := left - 1;
               if left = 0 then
                  st  := H_BUSY;
                  cnt := 2;
               end if;
         end case;
         end if;
      end if;
   end process hr_model_proc;

   dut : entity work.mega65_core
      generic map (
         G_BOARD => "MEGA65_R6"
      )
      port map (
         qnice_clk_i             => qnice_clk,
         qnice_rst_i             => qnice_rst,
         qnice_osm_control_i     => (others => '0'),
         qnice_gp_reg_i          => (others => '0'),
         qnice_dev_id_i          => dev_id,
         qnice_dev_addr_i        => dev_addr,
         qnice_dev_data_i        => dev_wdata,
         qnice_dev_data_o        => dev_rdata,
         qnice_dev_ce_i          => dev_ce,
         qnice_dev_we_i          => dev_we,
         qnice_dev_wait_o        => dev_wait,
         hr_clk_i                => hr_clk,
         hr_rst_i                => hr_rst,
         hr_core_write_o         => hr_write,
         hr_core_read_o          => hr_read,
         hr_core_address_o       => hr_address,
         hr_core_writedata_o     => hr_writedata,
         hr_core_byteenable_o    => hr_byteenable,
         hr_core_burstcount_o    => hr_burstcount,
         hr_core_readdata_i      => hr_readdata,
         hr_core_readdatavalid_i => hr_rdv,
         hr_core_waitrequest_i   => hr_wait,
         hr_high_i               => '0',
         hr_low_i                => '0',
         clk_i                   => clk_100,
         main_clk_o              => main_clk,
         main_rst_o              => main_rst,
         main_reset_m2m_i        => reset_m2m,
         main_reset_core_i       => reset_core,
         main_pause_core_i       => '0',
         main_osm_control_i      => (others => '0'),
         main_qnice_gp_reg_i     => (others => '0'),
         main_kb_key_num_i       => 0,
         main_kb_key_pressed_n_i => '1',
         main_drive_led_o        => drive_led,
         main_drive_led_col_o    => drive_led_col,
         main_joy_1_up_n_i       => '1',
         main_joy_1_down_n_i     => '1',
         main_joy_1_left_n_i     => '1',
         main_joy_1_right_n_i    => '1',
         main_joy_1_fire_n_i     => '1',
         main_joy_2_up_n_i       => '1',
         main_joy_2_down_n_i     => '1',
         main_joy_2_left_n_i     => '1',
         main_joy_2_right_n_i    => '1',
         main_joy_2_fire_n_i     => '1',
         main_pot1_x_i           => (others => '0'),
         main_pot1_y_i           => (others => '0'),
         main_pot2_x_i           => (others => '0'),
         main_pot2_y_i           => (others => '0'),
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

   -- the times of the engine of ss_file.vhd: from the end of a save to the end of its commit,
   -- from the mount strobe to the end of the check (an unmount starts no check)
   times_proc : process
      alias ss_busy  is << signal .tb_m65ss.dut.qnice_ss_busy  : std_logic >>;
      alias ss_saved is << signal .tb_m65ss.dut.qnice_ss_saved : std_logic >>;
      alias vd_mnt   is << signal .tb_m65ss.dut.qnice_vd_mounted : std_logic_vector(0 downto 0) >>;
      variable t0  : time;
      variable l   : line;
      variable why : string(1 to 6);
   begin
      wait until rising_edge(qnice_clk) and (ss_saved = '1' or vd_mnt(0) = '1');
      t0 := now;
      if ss_saved = '1' then
         why := "commit";
      else
         why := "check ";
      end if;
      for i in 1 to 10 loop                              -- the engine starts within a few clocks
         exit when ss_busy = '1';
         wait until rising_edge(qnice_clk);
      end loop;
      if ss_busy = '1' then
         wait until rising_edge(qnice_clk) and ss_busy = '0';
         write(l, integer'image(now / 1 us) & " us: tb_m65ss: the " & why & " took " &
                  integer'image((now - t0) / 1 us) & " us");
      else
         write(l, integer'image(now / 1 us) & " us: tb_m65ss: no " & why & " started");
      end if;
      writeline(output, l);
      if vd_mnt(0) = '1' then                            -- the mount bit is a level
         wait until rising_edge(qnice_clk) and vd_mnt(0) = '0';
      end if;
   end process times_proc;

   stim_proc : process
      alias cur_game is << signal .tb_m65ss.dut.ss_file_inst.cur_game : std_logic_vector(31 downto 0) >>;

      type     t_bytes is array (natural range <>) of natural range 0 to 255;
      type     nat_array is array (natural range <>) of natural;
      type     reg_values is array (0 to 17) of std_logic_vector(15 downto 0);
      -- the vdrives.vhd registers that A compares: window 0, then drive 0
      constant C_REGS  : nat_array(0 to 17) := (16#0000#, 16#0001#, 16#0002#, 16#0003#, 16#0004#,
                                                16#0005#, 16#0006#, 16#0007#, 16#0008#, 16#0009#,
                                                16#000A#, 16#1008#, 16#1009#, 16#100A#, 16#100C#,
                                                16#100D#, 16#100E#, 16#100F#);
      constant C_STRAY : nat_array(0 to 17) := C_REGS;
      -- bytes of the file read back through the mount buffer: window and slot boundaries
      constant C_PEEK  : nat_array(0 to 13) := (0, 1, 2, 4095, 4096, 4097, 66559, 66560, 66575,
                                                131071, 131072, 262144 + 1000, 393216 + 66575, 524287);

      variable errors  : natural := 0;
      variable img     : t_bytes(0 to C_FILE_B - 1);
      variable boot    : t_bytes(0 to 4095);
      variable cart_a  : t_bytes(0 to 65535);
      variable cart_b  : t_bytes(0 to 65535);
      variable n_boot  : natural;
      variable n_a     : natural;
      variable n_b     : natural;
      variable crc_a   : std_logic_vector(31 downto 0);
      variable crc_b   : std_logic_vector(31 downto 0);
      variable c       : std_logic_vector(31 downto 0);
      variable d       : std_logic_vector(15 downto 0);
      variable regs0   : reg_values;
      variable regs1   : reg_values;
      variable res     : natural;
      variable ok      : boolean;
      variable k       : natural;
      variable kb      : natural;
      variable kp      : natural;
      variable v8      : std_logic_vector(7 downto 0);

      procedure say(s : string) is
         variable l : line;
      begin
         write(l, integer'image(now / 1 us) & " us: " & s);
         writeline(output, l);
      end procedure say;

      procedure check(what : string; good : boolean) is
      begin
         if good then
            say("tb_m65ss: " & what & ": ok");
         else
            say("tb_m65ss: ERROR: " & what);
            errors := errors + 1;
            if G_STOP then
               say("tb_m65ss: END FAIL (" & integer'image(errors) & " errors, stopped at the first)");
               std.env.finish;
            end if;
         end if;
      end procedure check;

      function hex(v : std_logic_vector) return string is
      begin
         return to_hstring(v);
      end function hex;

      procedure read_hex(name : string; data : out t_bytes; n : out natural) is
         file     f  : text;
         variable l  : line;
         variable b  : std_logic_vector(7 downto 0);
         variable st : file_open_status;
         variable i  : natural := 0;
      begin
         file_open(st, f, name, read_mode);
         assert st = open_ok report "tb_m65ss: cannot open " & name severity failure;
         while not endfile(f) loop
            readline(f, l);
            hread(l, b);
            data(i) := to_integer(unsigned(b));
            i := i + 1;
         end loop;
         file_close(f);
         n := i;
      end procedure read_hex;

      procedure read_crcs is
         file     f  : text;
         variable l  : line;
         variable st : file_open_status;
      begin
         file_open(st, f, "crcs.txt", read_mode);
         assert st = open_ok report "tb_m65ss: cannot open crcs.txt" severity failure;
         readline(f, l);
         hread(l, crc_a);
         readline(f, l);
         hread(l, crc_b);
         file_close(f);
      end procedure read_crcs;

      -- one access of the Shell: M2M$RAMROM_DEV (two clocks before the access when it changes),
      -- then the access; gap: QNICE clocks since the last one
      procedure q_access(dev : std_logic_vector(15 downto 0); a : natural; we : std_logic;
                         wd : std_logic_vector(15 downto 0); rd : out std_logic_vector(15 downto 0);
                         gap : natural) is
         variable n     : natural := 0;
         variable limit : natural;                      -- in ms
      begin
         -- the mount buffer waits only for the HyperRAM (and for its restart); the loader also
         -- waits out an eject (a download of 512 KB of zeros, 8.2 ms)
         if dev = C_DEV_LYNX_SSBUF then
            limit := 1;
         else
            limit := 20;
         end if;
         for i in 1 to gap loop
            wait until rising_edge(qnice_clk);
         end loop;
         if dev_id /= dev then
            dev_id <= dev;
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
            n := n + 1;
            if n = limit * 50000 then                    -- 50 MHz: the QNICE CPU would hang
               check("an access of device " & hex(dev) & " at " & integer'image(a) & " ends within " &
                     integer'image(limit) & " ms", false);
               exit;
            end if;
         end loop;
         rd     := dev_rdata;
         dev_ce <= '0';
         dev_we <= '0';
      end procedure q_access;

      procedure q_write(dev : std_logic_vector(15 downto 0); a : natural; wd : std_logic_vector(15 downto 0);
                        gap : natural := 22) is
         variable dummy : std_logic_vector(15 downto 0);
      begin
         q_access(dev, a, '1', wd, dummy, gap);
      end procedure q_write;

      procedure q_read(dev : std_logic_vector(15 downto 0); a : natural; rd : out std_logic_vector(15 downto 0);
                       gap : natural := 22) is
      begin
         q_access(dev, a, '0', x"0000", rd, gap);
      end procedure q_read;

      procedure read_regs(v : out reg_values) is
         variable r : std_logic_vector(15 downto 0);
      begin
         for i in C_REGS'range loop
            q_read(C_DEV_LYNX_VD, C_REGS(i), r);
            v(i) := r;
         end loop;
      end procedure read_regs;

      -- VD_STROBE_IM (M2M/rom/vdrives.asm): size, read-only flag, type, the mount bit of drive 0
      -- set and cleared again
      procedure vd_mount(size : natural) is
         variable m  : std_logic_vector(15 downto 0);
         variable sz : std_logic_vector(31 downto 0);
      begin
         sz := std_logic_vector(to_unsigned(size, 32));
         q_write(C_DEV_LYNX_VD, 2, sz(15 downto 0));
         q_write(C_DEV_LYNX_VD, 3, sz(31 downto 16));
         q_write(C_DEV_LYNX_VD, 1, x"0000");
         q_write(C_DEV_LYNX_VD, 4, x"0000");
         q_read(C_DEV_LYNX_VD, 0, m);
         m(0) := '1';
         q_write(C_DEV_LYNX_VD, 0, m);
         m(0) := '0';
         q_write(C_DEV_LYNX_VD, 0, m);
         say("tb_m65ss: mount strobe, " & integer'image(size) & " bytes");
      end procedure vd_mount;

      -- the savestate device as LYNX_SS_RUN drives it: the status until it is not busy (an older
      -- command, a check, the restart of the HyperRAM), the command, then the status until it is
      -- not busy (the save, its commit); result: bits 2:0 of the status
      procedure ss_cmd(op : natural; slot : natural; result : out natural; t_us : out natural) is
         variable st : std_logic_vector(15 downto 0);
         variable r  : std_logic_vector(15 downto 0);
         variable t0 : time;
      begin
         t0 := now;
         loop                                            -- as LYNX_SS_RUN: while busy, wait
            q_read(C_DEV_LYNX_SS, 0, st, 100);
            exit when st(15) = '0' or now - t0 > 60 ms;
         end loop;
         if st(15) = '1' then
            check("command " & integer'image(op) & " slot " & integer'image(slot + 1) & ": not busy within 60 ms", false);
         end if;
         q_write(C_DEV_LYNX_SS, 0, std_logic_vector(to_unsigned(slot * 16 + op, 16)));
         t0 := now;
         loop
            q_read(C_DEV_LYNX_SS, 0, st, 100);
            exit when st(15) = '0' or now - t0 > 60 ms;
         end loop;
         if st(15) = '1' then
            check("command " & integer'image(op) & " slot " & integer'image(slot + 1) & ": an answer within 60 ms", false);
         end if;
         result := to_integer(unsigned(st(2 downto 0)));
         if to_integer(unsigned(st(5 downto 4))) /= slot then
            check("command " & integer'image(op) & " slot " & integer'image(slot + 1) & ": the status gives slot " &
                  integer'image(to_integer(unsigned(st(5 downto 4))) + 1), false);
         end if;
         q_read(C_DEV_LYNX_SS, 1, r);
         t_us := to_integer(unsigned(r));
      end procedure ss_cmd;

      procedure expect(what : string; op : natural; slot : natural; want : natural) is
         variable r : natural;
         variable t : natural;
      begin
         ss_cmd(op, slot, r, t);
         check(what & " (command " & integer'image(op) & ", slot " & integer'image(slot + 1) &
               "): result " & integer'image(r) & ", expected " & integer'image(want) &
               ", " & integer'image(t) & " us", r = want);
      end procedure expect;

      procedure wait_idle is
         variable r  : std_logic_vector(15 downto 0);
         variable t0 : time;
      begin
         t0 := now;
         loop
            q_read(C_DEV_LYNX_SS, 0, r, 100);
            exit when r(15) = '0' or now - t0 > 60 ms;
         end loop;
         check("the savestate device is idle again", r(15) = '0');
      end procedure wait_idle;

      -- a manual load of the loader (HANDLE_CRTROM_M): status loading, the bytes, the size,
      -- status OK, then the parser must answer "OK"
      procedure cart_load(data : t_bytes; n : natural; name : string) is
         variable r  : std_logic_vector(15 downto 0);
         variable t0 : time;
         variable sz : std_logic_vector(31 downto 0);
      begin
         q_write(C_DEV_LYNX_CART, C_CSR + 0, x"0001");
         for i in 0 to n - 1 loop
            q_write(C_DEV_LYNX_CART, i, std_logic_vector(to_unsigned(data(i), 16)), 6);
         end loop;
         sz := std_logic_vector(to_unsigned(n, 32));
         q_write(C_DEV_LYNX_CART, C_CSR + 1, sz(15 downto 0));
         q_write(C_DEV_LYNX_CART, C_CSR + 2, sz(31 downto 16));
         q_write(C_DEV_LYNX_CART, C_CSR + 0, x"0003");
         t0 := now;
         loop
            q_read(C_DEV_LYNX_CART, C_CSR + 16#010#, r, 100);
            exit when r = x"0002" or r = x"0003" or now - t0 > 20 ms;
         end loop;
         check("cartridge " & name & " (" & integer'image(n) & " bytes) loaded", r = x"0002");
      end procedure cart_load;

      procedure buf_write(a : natural; b : natural; gap : natural := 1) is
      begin
         q_write(C_DEV_LYNX_SSBUF, a, std_logic_vector(to_unsigned(b, 16)), gap);
      end procedure buf_write;

      procedure buf_read(a : natural; b : out natural) is
         variable r : std_logic_vector(15 downto 0);
      begin
         q_read(C_DEV_LYNX_SSBUF, a, r, 3);
         b := to_integer(unsigned(r));
      end procedure buf_read;

      -- the record of slot s in the HyperRAM: magic, size, the CRC of its state, game g
      procedure check_record(what : string; s : natural; g : std_logic_vector(31 downto 0)) is
         variable crc : std_logic_vector(31 downto 0);
      begin
         crc := slot_crc(s);
         check(what & ": the record of slot " & integer'image(s + 1) & ": magic " & hex(rec32(s, 0)) & ", size " &
               hex(rec32(s, 1)) & ", CRC " & hex(rec32(s, 2)) & " (the state in the HyperRAM: " & hex(crc) &
               "), game " & hex(rec32(s, 3)) & " (expected " & hex(g) & ")",
               rec32(s, 0) = x"31465353" and rec32(s, 1) = x"00010400" and rec32(s, 2) = crc and rec32(s, 3) = g);
      end procedure check_record;

      -- the four slots as the write-back puts them into the file: slots.hex, one 16-bit word per
      -- line (run_m65ss.sh makes slots.sav of it and runs states_tool.py info on it)
      procedure dump_slots is
         file     f : text;
         variable l : line;
      begin
         file_open(f, "slots.hex", write_mode);
         for i in 0 to C_HR_WORDS - 1 loop
            hwrite(l, hram.get(i));
            writeline(f, l);
         end loop;
         file_close(f);
         say("tb_m65ss: F: the slots are in slots.hex");
      end procedure dump_slots;

      procedure core_reset is
      begin
         wait until rising_edge(qnice_clk);
         csr_reset <= '1';
         for i in 1 to 200 loop
            wait until rising_edge(qnice_clk);
         end loop;
         csr_reset <= '0';
         for i in 1 to 200 loop
            wait until rising_edge(qnice_clk);
         end loop;
      end procedure core_reset;

      procedure led_check(what : string; lit : boolean) is
      begin
         for i in 1 to 50 loop                           -- the CDC of the dirty flag
            wait until rising_edge(qnice_clk);
         end loop;
         if lit then
            check(what & ": the drive LED is yellow", drive_led = '1' and drive_led_col = x"FFFF00");
         else
            check(what & ": the drive LED is off", drive_led /= '1');
         end if;
      end procedure led_check;

   begin
      read_hex("boot.hex", boot, n_boot);
      read_hex("cart_a.hex", cart_a, n_a);
      read_hex("cart_b.hex", cart_b, n_b);
      read_crcs;
      say("tb_m65ss: boot ROM " & integer'image(n_boot) & " bytes, cartridge A " & integer'image(n_a) &
          " bytes (zlib.crc32 " & hex(crc_a) & "), B " & integer'image(n_b) & " bytes (" & hex(crc_b) & ")");

      for i in 1 to 20 loop
         wait until rising_edge(qnice_clk);
      end loop;
      qnice_rst <= '0';
      wait until main_rst = '0' for 1 ms;
      for i in 1 to 100 loop
         wait until rising_edge(qnice_clk);
      end loop;

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: A: writes of other devices at the addresses of the drive registers");
      read_regs(regs0);
      for i in C_STRAY'range loop
         q_write(C_DEV_NONE, C_STRAY(i), x"FFFF");
         q_write(C_DEV_LYNX_BOOT, C_STRAY(i), x"0001");
         q_write(C_DEV_LYNX_SSBUF, C_STRAY(i), x"0001");
      end loop;
      read_regs(regs1);
      ok := true;
      for i in C_REGS'range loop
         if regs0(i) /= regs1(i) then
            say("tb_m65ss: register " & hex(std_logic_vector(to_unsigned(C_REGS(i), 16))) & ": " &
                hex(regs0(i)) & " -> " & hex(regs1(i)));
            ok := false;
         end if;
      end loop;
      check("A: no drive register changed (" & integer'image(C_REGS'length) & " registers)", ok);
      check("A: no drive mounted (register 000A = " & hex(regs1(10)) & ")", regs1(10)(0) = '0');
      led_check("A", false);

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: B: the boot ROM (the core held), then cartridge A");
      for i in 0 to n_boot - 1 loop
         q_write(C_DEV_LYNX_BOOT, i, std_logic_vector(to_unsigned(boot(i), 16)), 6);
      end loop;
      csr_reset <= '0';
      for i in 1 to 2000 loop
         wait until rising_edge(qnice_clk);
      end loop;
      cart_load(cart_a, n_a, "A");
      check("B: the game of ss_file is zlib.crc32 of cartridge A: " & hex(cur_game), cur_game = crc_a);
      c := x"FFFFFFFF";
      for i in 0 to n_a - 1 loop
         c := crc_byte(c, cart_a(i));
      end loop;
      check("B: the CRC of the bench agrees: " & hex(not c), (not c) = crc_a);
      wait for 3 ms;                                     -- the program runs

      if G_FROM_K then
      -------------------------------------------------------------------------------------------
      say("tb_m65ss: K0: the slots of the end of I, made in the model (G_FROM_K)");
      expect("K0: save", 1, 0, 1);
      wait for 2 us;
      check_record("K0", 0, crc_a);
      for s in 1 to 3 loop
         for i in 0 to C_STATE_W + 7 loop
            hram.put(s * C_SLOT_W + i, hram.get(i), "11");
         end loop;
      end loop;
      hram.put(1 * C_SLOT_W + C_STATE_W + 1, x"3200", "10");          -- slot 2: "SSF2"
      hram.put(2 * C_SLOT_W + C_STATE_W + 2, x"0002", "01");          -- slot 3: size 66562
      vd_mount(C_FILE_B);
      wait_idle;
      expect("K0: slot 2 (another magic) is empty", 2, 1, 3);
      expect("K0: slot 3 (another size) is empty", 2, 2, 3);
      expect("K0: slot 4 loads", 2, 3, 2);
      expect("K0: slot 1 loads", 2, 0, 2);
      else
      -------------------------------------------------------------------------------------------
      say("tb_m65ss: C: no file: memory only");
      expect("C: the slots are empty after the configuration", 2, 0, 3);
      k := hr_stalls;
      expect("C: save", 1, 0, 1);
      check("C: the model held the HyperRAM for 2 us in the last burst of the save (" &
            integer'image(hr_stalls - k) & " times)", hr_stalls - k = 1);
      wait for 2 us;
      check_record("C", 0, crc_a);
      expect("C: load of the saved slot", 2, 0, 2);
      expect("C: slot 2 is still empty", 2, 1, 3);
      led_check("C (no file)", false);

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: D: the game check");
      cart_load(cart_b, n_b, "B");
      check("D: the game is B: " & hex(cur_game), cur_game = crc_b);
      wait for 2 ms;
      expect("D: another game refuses slot 1", 2, 0, 4);
      cart_load(cart_a, n_a, "A");
      check("D: the game is A again: " & hex(cur_game), cur_game = crc_a);
      wait for 2 ms;
      expect("D: cartridge A again: slot 1 loads (a cartridge load keeps the slots)", 2, 0, 2);
      q_write(C_DEV_LYNX_CART, C_CSR + 0, x"0000");      -- eject (CRTROM_M_UNLD: status idle)
      wait for 10 us;
      check("D: no game after the eject: " & hex(cur_game), cur_game = x"00000000");
      expect("D: after the eject the slot is refused", 2, 0, 4);
      cart_load(cart_a, n_a, "A");
      wait for 2 ms;

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: E: a file of 512 KB: slot 1 valid, slot 2 cut, slot 3 of game B, slot 4 blank");
      for s in 0 to 3 loop
         for kk in 0 to C_SLOT_B - 1 loop
            if kk < C_STATE_B + 16 then
               if s = 3 then
                  img(s * C_SLOT_B + kk) := 0;
               else
                  img(s * C_SLOT_B + kk) := hr_byte(0, kk);
               end if;
            else
               img(s * C_SLOT_B + kk) := (s * C_SLOT_B + kk) mod 251;
            end if;
         end loop;
      end loop;
      v8  := std_logic_vector(to_unsigned(img(C_SLOT_B + 1000), 8)) xor x"55";
      img(C_SLOT_B + 1000) := to_integer(unsigned(v8));                    -- slot 2: a cut write
      for i in 0 to 3 loop                                                 -- slot 3: game B
         img(2 * C_SLOT_B + C_STATE_B + 12 + i) := to_integer(unsigned(crc_b(8 * i + 7 downto 8 * i)));
      end loop;
      for i in 0 to C_FILE_B - 1 loop
         buf_write(i, img(i));
         if i mod 131072 = 131071 then
            say("tb_m65ss: E: " & integer'image((i + 1) / 1024) & " KB copied into the mount buffer");
         end if;
      end loop;
      buf_write(C_FILE_B, 16#AB#);                       -- beyond the file: dropped
      buf_write(C_FILE_B + 70000, 16#CD#);
      ok := true;
      for i in C_PEEK'range loop
         buf_read(C_PEEK(i), k);
         if k /= img(C_PEEK(i)) then
            say("tb_m65ss: byte " & integer'image(C_PEEK(i)) & ": " & integer'image(k) & ", expected " &
                integer'image(img(C_PEEK(i))));
            ok := false;
         end if;
      end loop;
      check("E: the mount buffer reads back " & integer'image(C_PEEK'length) & " bytes at the window and slot boundaries", ok);
      buf_read(C_FILE_B, k);
      check("E: beyond the file it reads 0 (" & integer'image(k) & ")", k = 0);
      ok := true;
      for kk in 0 to 1023 loop                           -- a whole HyperRAM check of two windows
         if hr_byte(1, 4096 + kk) /= img(C_SLOT_B + 4096 + kk) then
            ok := false;
         end if;
      end loop;
      check("E: the HyperRAM holds the file (1 KB of slot 2 compared)", ok);
      check("E: no HyperRAM access outside the slots (" & integer'image(hr_outside) & ")", hr_outside = 0);
      vd_mount(C_FILE_B);
      wait_idle;
      q_read(C_DEV_LYNX_VD, 16#000A#, d);
      check("E: drive 0 is mounted (register 000A = " & hex(d) & ")", d(0) = '1');
      expect("E: slot 2, a cut write, is empty", 2, 1, 3);
      expect("E: slot 4, blank, is empty", 2, 3, 3);
      expect("E: slot 3 is of another game", 2, 2, 4);
      expect("E: slot 1 loads", 2, 0, 2);

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: F: a save into slot 4 with the file mounted, the write-back");
      expect("F: save", 1, 3, 1);
      q_write(C_DEV_LYNX_VD, 16#100C#, x"0001");          -- LYNX_SS_RUN: the dirty flag
      wait for 2 us;
      check_record("F", 3, crc_a);
      led_check("F (dirty)", true);
      ok := true;                                        -- the record sector, as VDS_STEP reads it
      for kk in 0 to 511 loop
         buf_read(3 * C_SLOT_B + C_STATE_B + kk, k);
         if k /= hr_byte(3, C_STATE_B + kk) then
            ok := false;
         end if;
         if kk < 16 then
            c := rec32(3, kk / 4);
            if k /= to_integer(unsigned(c(8 * (kk mod 4) + 7 downto 8 * (kk mod 4)))) then
               ok := false;
            end if;
         end if;
      end loop;
      check("F: the record sector of slot 4 reads back through the mount buffer (magic first, little endian)", ok);
      c := x"FFFFFFFF";                                  -- the first sector
      ok := true;
      for kk in 0 to 511 loop
         buf_read(3 * C_SLOT_B + kk, k);
         if k /= hr_byte(3, kk) then
            ok := false;
         end if;
      end loop;
      check("F: the first sector of slot 4 reads back through the mount buffer", ok);
      expect("F: load of slot 4", 2, 3, 2);
      dump_slots;
      q_write(C_DEV_LYNX_VD, 16#100C#, x"0000");          -- FLUSH_CACHE: the write-back is done
      led_check("F (clean)", false);

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: G: a reset of the core (the hold of the Shell)");
      core_reset;
      q_read(C_DEV_LYNX_VD, 16#000A#, d);
      check("G: drive 0 is still mounted (register 000A = " & hex(d) & ")", d(0) = '1');
      wait for 1 ms;
      expect("G: slot 1 still loads", 2, 0, 2);
      expect("G: slot 2 is still empty", 2, 1, 3);
      expect("G: slot 3 is still of another game", 2, 2, 4);

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: J: an unmount (Space on the menu line): memory only");
      vd_mount(0);
      wait_idle;
      q_read(C_DEV_LYNX_VD, 16#000A#, d);
      check("J: drive 0 is not mounted (register 000A = " & hex(d) & ")", d(0) = '0');
      expect("J: slot 4 still loads", 2, 3, 2);

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: H: a restart of the Shell (the QNICE reset)");
      wait until rising_edge(qnice_clk);
      qnice_rst <= '1';
      for i in 1 to 20 loop
         wait until rising_edge(qnice_clk);
      end loop;
      qnice_rst <= '0';
      for i in 1 to 100 loop
         wait until rising_edge(qnice_clk);
      end loop;
      read_regs(regs1);
      check("H: no drive mounted (register 000A = " & hex(regs1(10)) & ")", regs1(10)(0) = '0');
      check("H: the drive is clean (register 100C = " & hex(regs1(14)) & ")", regs1(14)(0) = '0');
      cart_load(cart_a, n_a, "A");
      wait for 2 ms;
      expect("H: slot 1 is empty", 2, 0, 3);
      expect("H: slot 4 is empty", 2, 3, 3);

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: I: a second file: slot 2 with another magic, slot 3 with another size");
      buf_write(C_SLOT_B + 1000, img(0 * C_SLOT_B + 1000), 22);       -- slot 2: the state again ..
      buf_write(C_SLOT_B + C_STATE_B + 3, 16#32#, 22);                -- .. "SSF2"
      for i in 0 to 3 loop                                            -- slot 3: game A ..
         buf_write(2 * C_SLOT_B + C_STATE_B + 12 + i, to_integer(unsigned(crc_a(8 * i + 7 downto 8 * i))), 22);
      end loop;
      buf_write(2 * C_SLOT_B + C_STATE_B + 4, 16#02#, 22);            -- .. size 66562
      vd_mount(C_FILE_B);
      wait_idle;
      expect("I: slot 2 (another magic) is empty", 2, 1, 3);
      expect("I: slot 3 (another size) is empty", 2, 2, 3);
      expect("I: slot 4 loads", 2, 3, 2);
      expect("I: slot 1 loads", 2, 0, 2);
      check("I: no HyperRAM access outside the slots (" & integer'image(hr_outside) & ")", hr_outside = 0);
      end if;

      -------------------------------------------------------------------------------------------
      say("tb_m65ss: K: the HyperRAM side restarts (the reset button) with an access on its way");
      kp    := hr_presses;
      k_nth <= 1;
      k_arm <= 1;
      wait until rising_edge(qnice_clk);
      buf_read(2 * C_SLOT_B + 100001, kb);               -- the padding of slot 3: k mod 251
      k_arm <= 0;
      check("K1: the press came (" & integer'image(hr_presses - kp) & ")", hr_presses = kp + 1);
      check("K1: the read that the HyperRAM had taken ends after the restart with its byte (" &
            integer'image(kb) & ", expected " & integer'image(hr_byte(2, 100001)) & ")", kb = hr_byte(2, 100001));
      ok := true;
      for i in 100002 to 100009 loop
         buf_read(2 * C_SLOT_B + i, kb);
         if kb /= hr_byte(2, i) then
            ok := false;
         end if;
      end loop;
      check("K1: the reads after it are right", ok);

      kp    := hr_presses;
      k_arm <= 2;
      wait until rising_edge(qnice_clk);
      buf_write(2 * C_SLOT_B + 100020, 16#5A#);          -- taken, then the HyperRAM holds
      buf_read(2 * C_SLOT_B + 100031, kb);               -- waits in the FIFO: the press
      k_arm <= 0;
      check("K1b: the press came (" & integer'image(hr_presses - kp) & ")", hr_presses = kp + 1);
      check("K1b: the read that waited in the FIFO ends after the restart with its byte (" &
            integer'image(kb) & ", expected " & integer'image(hr_byte(2, 100031)) & ")", kb = hr_byte(2, 100031));
      ok := true;
      for i in 100032 to 100039 loop
         buf_read(2 * C_SLOT_B + i, kb);
         if kb /= hr_byte(2, i) then
            say("tb_m65ss: byte " & integer'image(i) & ": " & integer'image(kb) & ", expected " &
                integer'image(hr_byte(2, i)));
            ok := false;
         end if;
      end loop;
      check("K1b: the reads after it are right (no second answer)", ok);
      buf_read(2 * C_SLOT_B + 100020, kb);
      check("K1b: the write before the press is in the HyperRAM (" & integer'image(kb) & ")", kb = 16#5A#);

      kp    := hr_presses;
      k_nth <= 1;
      k_arm <= 1;
      wait until rising_edge(qnice_clk);
      expect("K2: save, the press with the first read of its commit", 1, 0, 1);
      k_arm <= 0;
      check("K2: the press came (" & integer'image(hr_presses - kp) & ")", hr_presses = kp + 1);
      expect("K2: the slot of the dropped commit is empty", 2, 0, 3);
      expect("K2: save again", 1, 0, 1);
      wait for 2 us;
      check_record("K2", 0, crc_a);
      expect("K2: load", 2, 0, 2);

      kp    := hr_presses;
      k_nth <= 5;
      k_arm <= 1;
      wait until rising_edge(qnice_clk);
      vd_mount(C_FILE_B);                                -- the press with the 5th read of the check
      wait_idle;
      k_arm <= 0;
      check("K3: the press came (" & integer'image(hr_presses - kp) & ")", hr_presses = kp + 1);
      expect("K3: slot 1 loads", 2, 0, 2);
      expect("K3: slot 2 (another magic) is empty", 2, 1, 3);
      expect("K3: slot 3 (another size) is empty", 2, 2, 3);
      expect("K3: slot 4 loads", 2, 3, 2);

      kp    := hr_presses;
      k_nth <= 1000;
      k_arm <= 3;
      wait until rising_edge(qnice_clk);
      expect("K4: save, the press after 1,000 words: it fails", 1, 3, 0);
      k_arm <= 0;
      check("K4: the press came (" & integer'image(hr_presses - kp) & ")", hr_presses = kp + 1);
      expect("K4: the slot of the failed save is empty", 2, 3, 3);
      expect("K4: save again", 1, 3, 1);
      expect("K4: load", 2, 3, 2);

      kp    := hr_presses;
      k_nth <= 100;
      k_arm <= 1;
      wait until rising_edge(qnice_clk);
      expect("K5: load, the press with its 100th read: it fails", 2, 0, 0);
      k_arm <= 0;
      check("K5: the press came (" & integer'image(hr_presses - kp) & ")", hr_presses = kp + 1);
      expect("K5: another slot loads", 2, 3, 2);
      expect("K5: save", 1, 0, 1);
      expect("K5: load", 2, 0, 2);
      check("K: no HyperRAM access outside the slots (" & integer'image(hr_outside) & ")", hr_outside = 0);

      -------------------------------------------------------------------------------------------
      if errors = 0 then
         say("tb_m65ss: END PASS");
      else
         say("tb_m65ss: END FAIL (" & integer'image(errors) & " errors)");
      end if;
      std.env.finish;
   end process stim_proc;

   watchdog_proc : process
   begin
      wait for 600 ms;
      report "tb_m65ss: END FAIL (timeout)" severity note;
      std.env.finish;
   end process watchdog_proc;

end architecture sim;
