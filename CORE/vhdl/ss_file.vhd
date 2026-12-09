----------------------------------------------------------------------------------
-- MiSTer2MEGA65 ports (Atari Lynx for MEGA65 is the first user)
--
-- ss_file: savestate slots in the HyperRAM and their file on the SD card (P4)
--
-- G_SLOTS slots of G_SLOT_BYTES each lie one after the other in the HyperRAM from the word
-- address G_HR_BASE on, exactly as in the file (slot n from byte n * G_SLOT_BYTES on), so
-- the HyperRAM area is the mount buffer of the file: the Shell copies the whole file into it
-- when it mounts the file (a virtual drive of vdrives.vhd), and writes the sectors that a
-- save changed back to the file in the background (M2M/rom/vdsector.asm; the Shell marks the
-- sectors of the slot after a save). A slot holds a state of G_STATE_BYTES from its start on
-- and, right after it, a check record of 16 bytes (four little-endian words of 32 bits):
--    "SSF1"   magic
--    size     G_STATE_BYTES
--    crc      CRC-32 of the G_STATE_BYTES bytes of the state
--    game     CRC-32 of the cartridge (the whole file as the Shell loaded it)
-- (CRC-32 as zlib.crc32). Every slot of a file has G_SLOT_BYTES, the record fits into the
-- sector that follows the state when G_STATE_BYTES is a multiple of 512.
--
-- What this module does, all in the QNICE clock domain:
--   * the mount buffer: the QNICE device of the drive (C_VD_BUFFER), one byte per address
--     in 4K windows (as M2M's mount_buf_wrapper.vhd of C64MEGA65); bytes beyond the
--     G_SLOTS * G_SLOT_BYTES of the file are dropped (a write) or read as 0.
--   * the check of a file: when the drive gets a file (img_mounted with a size other than 0),
--     it reads every slot back, computes the CRC of its state and compares it and the rest
--     of the record. A slot is valid only if everything matches: a slot whose write to the
--     card a power-off cut short (any mix of old and new sectors) or a slot that was never
--     saved (a blank file) fails the check and is empty from then on. An unmount (size 0)
--     keeps the slots and what is known about them: memory only from then on.
--   * the commit of a save: the bridge of the core reports the start of a save into a slot
--     (the slot is not valid any more) and its successful end; then the module reads the
--     slot back, computes the CRC of the state and writes the record; the slot is valid
--     and belongs to the game that runs now. The read starts G_DRAIN clocks after the end:
--     the bridge reports the end when the FIFO of its HyperRAM port has taken the last
--     write (the header of the state, at the start of the slot), not when the write is in
--     the HyperRAM; the FIFO holds at most 16 words, which reach the HyperRAM within a few
--     microseconds even behind the video traffic.
--   * the game: the CRC-32 of the bytes of the cartridge as the Shell loads it (reset when a
--     new load starts or the cartridge is ejected).
--   * the answers for the bridge: per slot "valid" and "of the game that runs now"; "busy"
--     while a check or a commit runs or the HyperRAM restarts (the bridge then takes no
--     command).
-- At the configuration of the FPGA (QNICE reset) no slot is valid. A reset of the core and
-- the hard reset of the framework do not touch this module.
--
-- The reset button of the MEGA65 restarts the HyperRAM side (hr_rst_i: the controller, the
-- arbiters, the HyperRAM half of the FIFOs) for as long as it is pressed (+50 ms), but not
-- QNICE: an access on its way is lost then, without an answer. Seen on the QNICE side
-- (qnice_hr_rst), the module therefore
--   * holds a QNICE access of the mount buffer in wait until the HyperRAM is back and then
--     sends it again (a read in flight would otherwise keep the CPU waiting for ever), once
--     the request FIFO, reset with it, takes requests again (qnice_buf_up: qnice2hyperram
--     acts on the falling edge and would drop a request that the FIFO did not take);
--   * empties the QNICE half of its FIFOs, so that no request of before the reset gets a
--     second answer afterwards (a posted write of the mount buffer is lost: a slot that the
--     copy of a file at its mount was writing then fails the check);
--   * stops the engine: a check starts again when the HyperRAM is back; a commit is dropped
--     (the slot stays empty: the last writes of the save may be lost, too);
--   * reports busy until the HyperRAM is back, so that the next command of the Shell waits
--     instead of failing in the bridge, which the restart holds in reset.
--
-- HyperRAM: the mount buffer (qnice2hyperram) and the check/commit engine each cross into
-- the HyperRAM clock domain with avm_fifo and share the module's port through avm_arbit.
-- The engine reads in bursts of 32 words: about 0.7 ms per slot of the Lynx (33,280 words).
--
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

library xpm;
   use xpm.vcomponents.all;

entity ss_file is
   generic (
      G_SLOTS        : natural := 4;          -- slots in the file
      G_SLOT_BYTES   : natural := 131072;     -- bytes per slot (file and HyperRAM), a multiple of 512
      G_STATE_BYTES  : natural := 66560;      -- bytes of a state (even); its check record follows
      G_HR_BASE      : natural := 16#200000#; -- HyperRAM word address of slot 0
      G_DRAIN        : natural := 2500        -- QNICE clocks from the end of a save to its commit (50 us)
   );
   port (
      qnice_clk_i          : in    std_logic;
      qnice_rst_i          : in    std_logic;

      -- QNICE: the mount buffer of the drive (device C_VD_BUFFER)
      qnice_buf_sel_i      : in    std_logic;     -- decoded from the device id, registered here
      qnice_addr_i         : in    std_logic_vector(27 downto 0);
      qnice_data_i         : in    std_logic_vector(15 downto 0);
      qnice_ce_i           : in    std_logic;
      qnice_we_i           : in    std_logic;
      qnice_data_o         : out   std_logic_vector(15 downto 0);
      qnice_wait_o         : out   std_logic;

      -- the drive (vdrives.vhd, its core side on the QNICE clock)
      qnice_img_mounted_i  : in    std_logic;
      qnice_img_size_i     : in    std_logic_vector(31 downto 0);

      -- the game: the bytes of the cartridge, as the Shell loads it
      qnice_game_rst_i     : in    std_logic;     -- one clock: a load starts, or an eject
      qnice_game_we_i      : in    std_logic;     -- one clock: a byte of the cartridge
      qnice_game_data_i    : in    std_logic_vector(7 downto 0);

      -- the savestate bridge of the core
      qnice_slot_i         : in    natural range 0 to G_SLOTS - 1;
      qnice_save_i         : in    std_logic;     -- one clock: a save into the slot starts
      qnice_saved_i        : in    std_logic;     -- one clock: that save is complete in the HyperRAM
      qnice_busy_o         : out   std_logic;     -- a check or a commit runs, or the HyperRAM restarts
      qnice_valid_o        : out   std_logic_vector(G_SLOTS - 1 downto 0);  -- holds a complete state
      qnice_same_o         : out   std_logic_vector(G_SLOTS - 1 downto 0);  -- of the game that runs now

      -- HyperRAM
      hr_clk_i             : in    std_logic;
      hr_rst_i             : in    std_logic;
      hr_write_o           : out   std_logic;
      hr_read_o            : out   std_logic;
      hr_address_o         : out   std_logic_vector(31 downto 0);
      hr_writedata_o       : out   std_logic_vector(15 downto 0);
      hr_byteenable_o      : out   std_logic_vector(1 downto 0);
      hr_burstcount_o      : out   std_logic_vector(7 downto 0);
      hr_readdata_i        : in    std_logic_vector(15 downto 0);
      hr_readdatavalid_i   : in    std_logic;
      hr_waitrequest_i     : in    std_logic
   );
end entity ss_file;

architecture synthesis of ss_file is

   constant C_FILE_BYTES  : natural := G_SLOTS * G_SLOT_BYTES;
   constant C_STATE_WORDS : natural := G_STATE_BYTES / 2;
   constant C_BURST       : natural := 32;                       -- words per read burst
   constant C_MAGIC       : std_logic_vector(31 downto 0) := x"31465353";   -- "SSF1"
   constant C_SIZE        : std_logic_vector(31 downto 0) := std_logic_vector(to_unsigned(G_STATE_BYTES, 32));

   -- CRC-32 (reflected, polynomial 0xEDB88320) of one byte
   function crc_byte(crc : std_logic_vector(31 downto 0); d : std_logic_vector(7 downto 0))
      return std_logic_vector is
      variable c : std_logic_vector(31 downto 0) := crc;
   begin
      for i in 0 to 7 loop
         if (c(0) xor d(i)) = '1' then
            c := ('0' & c(31 downto 1)) xor x"EDB88320";
         else
            c := '0' & c(31 downto 1);
         end if;
      end loop;
      return c;
   end function crc_byte;

   type   t_words  is array (natural range <>) of std_logic_vector(15 downto 0);
   type   t_games  is array (0 to G_SLOTS - 1) of std_logic_vector(31 downto 0);

   -- the HyperRAM side restarts (the reset button), seen in the QNICE clock domain
   signal qnice_hr_rst       : std_logic;
   signal qnice_fifo_rst     : std_logic;
   signal qnice_buf_up       : std_logic := '0';  -- the request FIFO of the mount buffer takes requests
   signal qnice_q2h_rst      : std_logic;

   -- mount buffer
   signal qnice_sel_r        : std_logic := '0';
   signal qnice_buf_ce       : std_logic;
   signal qnice_in_file      : std_logic;
   signal qnice_hr_cs        : std_logic;
   signal qnice_hr_addr      : std_logic_vector(31 downto 0);
   signal qnice_hr_be        : std_logic_vector(1 downto 0);
   signal qnice_hr_wait      : std_logic;
   signal qnice_hr_rdata     : std_logic_vector(15 downto 0);

   signal buf_avm_write         : std_logic;
   signal buf_avm_read          : std_logic;
   signal buf_avm_address       : std_logic_vector(31 downto 0);
   signal buf_avm_writedata     : std_logic_vector(15 downto 0);
   signal buf_avm_byteenable    : std_logic_vector(1 downto 0);
   signal buf_avm_burstcount    : std_logic_vector(7 downto 0);
   signal buf_avm_readdata      : std_logic_vector(15 downto 0);
   signal buf_avm_readdatavalid : std_logic;
   signal buf_avm_waitrequest   : std_logic;

   -- the slots, the game
   signal valid              : std_logic_vector(G_SLOTS - 1 downto 0) := (others => '0');
   signal games              : t_games := (others => (others => '0'));
   signal game_crc           : std_logic_vector(31 downto 0) := x"FFFFFFFF";
   signal cur_game           : std_logic_vector(31 downto 0);
   signal same               : std_logic_vector(G_SLOTS - 1 downto 0) := (others => '0');

   -- the engine: check of a file, commit of a save
   type   t_eng is (E_IDLE, E_DRAIN, E_STATE_RD, E_STATE_DATA, E_REC_RD, E_REC_DATA, E_CHECK, E_REC_WR);
   signal eng                : t_eng := E_IDLE;
   signal img_mounted_d      : std_logic := '0';
   signal mount_pend         : std_logic := '0';
   signal commit_pend        : std_logic := '0';
   signal commit_slot        : natural range 0 to G_SLOTS - 1 := 0;
   signal eng_scan           : std_logic := '0';                 -- check (1) or commit (0)
   signal eng_slot           : natural range 0 to G_SLOTS - 1 := 0;
   signal eng_addr           : unsigned(31 downto 0) := (others => '0');
   signal eng_left           : natural range 0 to C_STATE_WORDS := 0;   -- words not requested yet
   signal eng_beats          : natural range 0 to C_BURST := 0;         -- words of the burst to come
   signal eng_crc            : std_logic_vector(31 downto 0) := (others => '1');
   signal eng_idx            : natural range 0 to 7 := 0;
   signal eng_wait           : natural range 0 to G_DRAIN := 0;
   signal eng_rec            : t_words(0 to 7) := (others => (others => '0'));

   signal eng_avm_write         : std_logic := '0';
   signal eng_avm_read          : std_logic := '0';
   signal eng_avm_address       : std_logic_vector(31 downto 0) := (others => '0');
   signal eng_avm_writedata     : std_logic_vector(15 downto 0) := (others => '0');
   signal eng_avm_burstcount    : std_logic_vector(7 downto 0) := (others => '0');
   signal eng_avm_readdata      : std_logic_vector(15 downto 0);
   signal eng_avm_readdatavalid : std_logic;
   signal eng_avm_waitrequest   : std_logic;

   -- HyperRAM clock domain: the two FIFOs into the arbiter
   signal hb_write, hb_read, he_write, he_read                  : std_logic;
   signal hb_address, he_address                                : std_logic_vector(31 downto 0);
   signal hb_writedata, he_writedata, hb_readdata, he_readdata  : std_logic_vector(15 downto 0);
   signal hb_byteenable, he_byteenable                          : std_logic_vector(1 downto 0);
   signal hb_burstcount, he_burstcount                          : std_logic_vector(7 downto 0);
   signal hb_readdatavalid, he_readdatavalid                    : std_logic;
   signal hb_waitrequest, he_waitrequest                        : std_logic;

   function slot_base(s : natural) return unsigned is
   begin
      return to_unsigned(G_HR_BASE + s * (G_SLOT_BYTES / 2), 32);
   end function slot_base;

   -- word i of the record of a state with the CRC crc of the game game
   function rec_word(i : natural; crc, game : std_logic_vector(31 downto 0)) return std_logic_vector is
   begin
      case i is
         when 0      => return C_MAGIC(15 downto 0);
         when 1      => return C_MAGIC(31 downto 16);
         when 2      => return C_SIZE(15 downto 0);
         when 3      => return C_SIZE(31 downto 16);
         when 4      => return crc(15 downto 0);
         when 5      => return crc(31 downto 16);
         when 6      => return game(15 downto 0);
         when others => return game(31 downto 16);
      end case;
   end function rec_word;

   function min_burst(n : natural) return natural is
   begin
      if n < C_BURST then
         return n;
      end if;
      return C_BURST;
   end function min_burst;

begin

   assert G_STATE_BYTES mod 2 = 0 and G_STATE_BYTES + 16 <= G_SLOT_BYTES and G_SLOT_BYTES mod 512 = 0
      report "ss_file: the state and its record must fit into a slot" severity failure;

   ---------------------------------------------------------------------------------------------
   -- The mount buffer: QNICE byte address k = HyperRAM word G_HR_BASE + k / 2, the even byte in
   -- bits 7:0 (a write repeats the byte in both halves and enables only its half)
   ---------------------------------------------------------------------------------------------

   -- The select comes from the device id register M2M$RAMROM_DEV, which only the Shell writes;
   -- registered as in lynx_loader.vhd and MSX-MEGA65's msx_stage.vhd: the next CPU state after
   -- a write of the device id is always a fetch, by whose falling edge the register is ready.
   qnice_sel_proc : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         qnice_sel_r <= qnice_buf_sel_i;
      end if;
   end process qnice_sel_proc;

   qnice_buf_ce  <= qnice_ce_i and qnice_sel_r;
   qnice_in_file <= '1' when unsigned(qnice_addr_i) < C_FILE_BYTES else '0';
   qnice_hr_cs   <= qnice_buf_ce and qnice_in_file;
   qnice_hr_addr <= std_logic_vector(to_unsigned(G_HR_BASE, 32) + unsigned(qnice_addr_i(27 downto 1)));
   qnice_hr_be   <= "10" when qnice_addr_i(0) = '1' else "01";

   qnice_data_o  <= x"00" & qnice_hr_rdata(15 downto 8) when qnice_hr_cs = '1' and qnice_addr_i(0) = '1' else
                    x"00" & qnice_hr_rdata(7 downto 0)  when qnice_hr_cs = '1' else
                    x"0000";
   -- while the HyperRAM restarts, an access waits; afterwards qnice2hyperram (reset until then)
   -- sends it again
   qnice_wait_o  <= (qnice_hr_wait or qnice_hr_rst or not qnice_buf_up) when qnice_hr_cs = '1' else '0';

   -- After its reset the request FIFO (avm_fifo_buf_inst) takes no request for some clocks
   -- (waitrequest high). qnice2hyperram acts on the falling edge: it would drop its request at
   -- the first falling edge that sees waitrequest low, also when waitrequest fell only at the
   -- rising edge before, at which the FIFO took nothing. So after a reset qnice2hyperram stays
   -- in reset until a falling edge sees waitrequest low, and sends its request at that edge
   -- (the FIFO takes it at the next rising edge); the access waits until then (qnice_buf_up).
   qnice_buf_up_proc : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         if qnice_fifo_rst = '1' then
            qnice_buf_up <= '0';
         elsif buf_avm_waitrequest = '0' then
            qnice_buf_up <= '1';
         end if;
      end if;
   end process qnice_buf_up_proc;

   qnice_q2h_rst <= qnice_fifo_rst or (not qnice_buf_up and buf_avm_waitrequest);

   qnice2hyperram_inst : entity work.qnice2hyperram
      port map (
         clk_i                 => qnice_clk_i,
         rst_i                 => qnice_q2h_rst,
         s_qnice_wait_o        => qnice_hr_wait,
         s_qnice_address_i     => qnice_hr_addr,
         s_qnice_cs_i          => qnice_hr_cs,       -- nothing new while rst_i holds it
         s_qnice_write_i       => qnice_we_i,
         s_qnice_writedata_i   => qnice_data_i(7 downto 0) & qnice_data_i(7 downto 0),
         s_qnice_byteenable_i  => qnice_hr_be,
         s_qnice_readdata_o    => qnice_hr_rdata,
         m_avm_write_o         => buf_avm_write,
         m_avm_read_o          => buf_avm_read,
         m_avm_address_o       => buf_avm_address,
         m_avm_writedata_o     => buf_avm_writedata,
         m_avm_byteenable_o    => buf_avm_byteenable,
         m_avm_burstcount_o    => buf_avm_burstcount,
         m_avm_readdata_i      => buf_avm_readdata,
         m_avm_readdatavalid_i => buf_avm_readdatavalid,
         m_avm_waitrequest_i   => buf_avm_waitrequest
      ); -- qnice2hyperram_inst

   ---------------------------------------------------------------------------------------------
   -- The reset of the HyperRAM side (the reset button), into the QNICE clock domain
   ---------------------------------------------------------------------------------------------

   cdc_hr_rst_inst : xpm_cdc_single
      generic map (
         DEST_SYNC_FF   => 2,
         SRC_INPUT_REG  => 0                -- hr_rst_i is a register of the HyperRAM clock domain
      )
      port map (
         src_clk  => hr_clk_i,
         src_in   => hr_rst_i,
         dest_clk => qnice_clk_i,
         dest_out => qnice_hr_rst
      ); -- cdc_hr_rst_inst

   qnice_fifo_rst <= qnice_rst_i or qnice_hr_rst;

   ---------------------------------------------------------------------------------------------
   -- The slots, the game and the engine
   ---------------------------------------------------------------------------------------------

   cur_game      <= not game_crc;
   qnice_valid_o <= valid;
   qnice_same_o  <= same;
   -- busy also while the HyperRAM restarts (the reset button): the bridge, held in reset then
   -- (main_hr_rst in mega65.vhd), would fail a command; LYNX_SS_RUN waits while busy before it
   -- sends one
   qnice_busy_o  <= '1' when eng /= E_IDLE or mount_pend = '1' or commit_pend = '1' or qnice_hr_rst = '1' else '0';

   eng_proc : process (qnice_clk_i)
      variable crc_v : std_logic_vector(31 downto 0);
      variable idx_v : natural range 0 to 7;
   begin
      if rising_edge(qnice_clk_i) then
         -- the requests: a file (not an unmount), the start and the end of a save
         img_mounted_d <= qnice_img_mounted_i;
         if qnice_img_mounted_i = '1' and img_mounted_d = '0' and qnice_img_size_i /= x"00000000" then
            mount_pend <= '1';
         end if;
         if qnice_save_i = '1' then
            valid(qnice_slot_i) <= '0';
         end if;
         if qnice_saved_i = '1' then
            commit_pend <= '1';
            commit_slot <= qnice_slot_i;
         end if;

         -- the game that runs now
         if qnice_game_rst_i = '1' then
            game_crc <= x"FFFFFFFF";
         elsif qnice_game_we_i = '1' then
            game_crc <= crc_byte(game_crc, qnice_game_data_i);
         end if;
         for i in 0 to G_SLOTS - 1 loop
            if games(i) = cur_game then
               same(i) <= '1';
            else
               same(i) <= '0';
            end if;
         end loop;

         case eng is
            when E_IDLE =>
               if qnice_hr_rst = '1' then                        -- the HyperRAM restarts: wait
                  null;
               elsif mount_pend = '1' then                       -- a new file: check every slot
                  mount_pend    <= '0';
                  valid         <= (others => '0');
                  eng_scan      <= '1';
                  eng_slot      <= 0;
                  eng_addr      <= slot_base(0);
                  eng_left      <= C_STATE_WORDS;
                  eng_crc       <= (others => '1');
                  eng           <= E_STATE_RD;
               elsif commit_pend = '1' then                      -- a save: the record
                  commit_pend   <= '0';
                  eng_scan      <= '0';
                  eng_slot      <= commit_slot;
                  eng_addr      <= slot_base(commit_slot);
                  eng_left      <= C_STATE_WORDS;
                  eng_crc       <= (others => '1');
                  eng_wait      <= G_DRAIN;
                  eng           <= E_DRAIN;
               end if;

            when E_DRAIN =>                                      -- the last writes of the save
               if eng_wait = 0 then                              -- are in the HyperRAM now
                  eng <= E_STATE_RD;
               else
                  eng_wait <= eng_wait - 1;
               end if;

            when E_STATE_RD =>                                   -- a burst of the state
               if eng_avm_read = '0' then
                  eng_avm_read       <= '1';
                  eng_avm_address    <= std_logic_vector(eng_addr);
                  eng_avm_burstcount <= std_logic_vector(to_unsigned(min_burst(eng_left), 8));
               elsif eng_avm_waitrequest = '0' then
                  eng_avm_read <= '0';
                  eng_beats    <= min_burst(eng_left);
                  eng_left     <= eng_left - min_burst(eng_left);
                  eng_addr     <= eng_addr + min_burst(eng_left);
                  eng          <= E_STATE_DATA;
               end if;

            when E_STATE_DATA =>
               if eng_avm_readdatavalid = '1' then
                  crc_v     := crc_byte(eng_crc, eng_avm_readdata(7 downto 0));
                  eng_crc   <= crc_byte(crc_v, eng_avm_readdata(15 downto 8));
                  eng_beats <= eng_beats - 1;
                  if eng_beats = 1 then
                     eng_idx <= 0;
                     if eng_left /= 0 then
                        eng <= E_STATE_RD;
                     elsif eng_scan = '1' then
                        eng <= E_REC_RD;
                     else
                        eng <= E_REC_WR;
                     end if;
                  end if;
               end if;

            when E_REC_RD =>                                     -- check: the record (8 words)
               if eng_avm_read = '0' then
                  eng_avm_read       <= '1';
                  eng_avm_address    <= std_logic_vector(eng_addr);
                  eng_avm_burstcount <= x"08";
               elsif eng_avm_waitrequest = '0' then
                  eng_avm_read <= '0';
                  eng          <= E_REC_DATA;
               end if;

            when E_REC_DATA =>
               if eng_avm_readdatavalid = '1' then
                  eng_rec(eng_idx) <= eng_avm_readdata;
                  if eng_idx = 7 then
                     eng <= E_CHECK;
                  else
                     eng_idx <= eng_idx + 1;
                  end if;
               end if;

            when E_CHECK =>
               if eng_rec(1) & eng_rec(0) = C_MAGIC and eng_rec(3) & eng_rec(2) = C_SIZE and
                  eng_rec(5) & eng_rec(4) = not eng_crc then
                  valid(eng_slot) <= '1';
               end if;
               games(eng_slot) <= eng_rec(7) & eng_rec(6);
               if eng_slot = G_SLOTS - 1 then
                  eng <= E_IDLE;
               else
                  eng_slot <= eng_slot + 1;
                  eng_addr <= slot_base(eng_slot + 1);
                  eng_left <= C_STATE_WORDS;
                  eng_crc  <= (others => '1');
                  eng      <= E_STATE_RD;
               end if;

            when E_REC_WR =>                                     -- commit: the record, word by word
               if eng_avm_write = '0' or eng_avm_waitrequest = '0' then  -- none pending, or taken
                  if eng_avm_write = '1' and eng_idx = 7 then           -- the last one was taken
                     eng_avm_write   <= '0';
                     valid(eng_slot) <= '1';
                     games(eng_slot) <= cur_game;
                     eng             <= E_IDLE;
                  else
                     if eng_avm_write = '1' then
                        idx_v := eng_idx + 1;
                     else
                        idx_v := 0;
                     end if;
                     eng_idx            <= idx_v;
                     eng_avm_write      <= '1';
                     eng_avm_address    <= std_logic_vector(eng_addr + idx_v);
                     eng_avm_burstcount <= x"01";
                     eng_avm_writedata  <= rec_word(idx_v, not eng_crc, cur_game);
                  end if;
               end if;
         end case;

         -- the HyperRAM restarts (the reset button): the access on its way is lost. A check
         -- starts again afterwards (it only reads); a commit is dropped, its slot stays empty
         if qnice_hr_rst = '1' then
            if eng /= E_IDLE and eng_scan = '1' then
               mount_pend <= '1';
            end if;
            commit_pend   <= '0';
            eng           <= E_IDLE;
            eng_avm_read  <= '0';
            eng_avm_write <= '0';
         end if;

         if qnice_rst_i = '1' then
            eng           <= E_IDLE;
            eng_avm_read  <= '0';
            eng_avm_write <= '0';
            mount_pend    <= '0';
            commit_pend   <= '0';
            valid         <= (others => '0');
            game_crc      <= x"FFFFFFFF";
         end if;
      end if;
   end process eng_proc;

   ---------------------------------------------------------------------------------------------
   -- Into the HyperRAM clock domain: two FIFOs and the arbiter
   ---------------------------------------------------------------------------------------------

   avm_fifo_buf_inst : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         G_RD_DEPTH     => 16,
         G_FILL_SIZE    => 1,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         s_clk_i               => qnice_clk_i,
         s_rst_i               => qnice_fifo_rst,     -- no request of before a HyperRAM reset
         s_avm_waitrequest_o   => buf_avm_waitrequest,
         s_avm_write_i         => buf_avm_write,
         s_avm_read_i          => buf_avm_read,
         s_avm_address_i       => buf_avm_address,
         s_avm_writedata_i     => buf_avm_writedata,
         s_avm_byteenable_i    => buf_avm_byteenable,
         s_avm_burstcount_i    => buf_avm_burstcount,
         s_avm_readdata_o      => buf_avm_readdata,
         s_avm_readdatavalid_o => buf_avm_readdatavalid,
         m_clk_i               => hr_clk_i,
         m_rst_i               => hr_rst_i,
         m_avm_waitrequest_i   => hb_waitrequest,
         m_avm_write_o         => hb_write,
         m_avm_read_o          => hb_read,
         m_avm_address_o       => hb_address,
         m_avm_writedata_o     => hb_writedata,
         m_avm_byteenable_o    => hb_byteenable,
         m_avm_burstcount_o    => hb_burstcount,
         m_avm_readdata_i      => hb_readdata,
         m_avm_readdatavalid_i => hb_readdatavalid
      ); -- avm_fifo_buf_inst

   avm_fifo_eng_inst : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         G_RD_DEPTH     => 2 * C_BURST,
         G_FILL_SIZE    => 1,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         s_clk_i               => qnice_clk_i,
         s_rst_i               => qnice_fifo_rst,     -- no request of before a HyperRAM reset
         s_avm_waitrequest_o   => eng_avm_waitrequest,
         s_avm_write_i         => eng_avm_write,
         s_avm_read_i          => eng_avm_read,
         s_avm_address_i       => eng_avm_address,
         s_avm_writedata_i     => eng_avm_writedata,
         s_avm_byteenable_i    => "11",
         s_avm_burstcount_i    => eng_avm_burstcount,
         s_avm_readdata_o      => eng_avm_readdata,
         s_avm_readdatavalid_o => eng_avm_readdatavalid,
         m_clk_i               => hr_clk_i,
         m_rst_i               => hr_rst_i,
         m_avm_waitrequest_i   => he_waitrequest,
         m_avm_write_o         => he_write,
         m_avm_read_o          => he_read,
         m_avm_address_o       => he_address,
         m_avm_writedata_o     => he_writedata,
         m_avm_byteenable_o    => he_byteenable,
         m_avm_burstcount_o    => he_burstcount,
         m_avm_readdata_i      => he_readdata,
         m_avm_readdatavalid_i => he_readdatavalid
      ); -- avm_fifo_eng_inst

   avm_arbit_inst : entity work.avm_arbit
      generic map (
         G_PREFER_SWAP  => false,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         clk_i                  => hr_clk_i,
         rst_i                  => hr_rst_i,
         s0_avm_write_i         => hb_write,
         s0_avm_read_i          => hb_read,
         s0_avm_address_i       => hb_address,
         s0_avm_writedata_i     => hb_writedata,
         s0_avm_byteenable_i    => hb_byteenable,
         s0_avm_burstcount_i    => hb_burstcount,
         s0_avm_readdata_o      => hb_readdata,
         s0_avm_readdatavalid_o => hb_readdatavalid,
         s0_avm_waitrequest_o   => hb_waitrequest,
         s1_avm_write_i         => he_write,
         s1_avm_read_i          => he_read,
         s1_avm_address_i       => he_address,
         s1_avm_writedata_i     => he_writedata,
         s1_avm_byteenable_i    => he_byteenable,
         s1_avm_burstcount_i    => he_burstcount,
         s1_avm_readdata_o      => he_readdata,
         s1_avm_readdatavalid_o => he_readdatavalid,
         s1_avm_waitrequest_o   => he_waitrequest,
         m_avm_write_o          => hr_write_o,
         m_avm_read_o           => hr_read_o,
         m_avm_address_o        => hr_address_o,
         m_avm_writedata_o      => hr_writedata_o,
         m_avm_byteenable_o     => hr_byteenable_o,
         m_avm_burstcount_o     => hr_burstcount_o,
         m_avm_readdata_i       => hr_readdata_i,
         m_avm_readdatavalid_i  => hr_readdatavalid_i,
         m_avm_waitrequest_i    => hr_waitrequest_i
      ); -- avm_arbit_inst

end architecture synthesis;
