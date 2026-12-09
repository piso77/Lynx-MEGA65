----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65
--
-- lynx_savestate: the four savestate slots of the Lynx core in the HyperRAM (P3, P4)
--
-- The Lynx core saves and loads its state itself (savestates.vhd, statemanager.vhd of the
-- MiSTer core): it stops, then reads or writes 8,320 64-bit words (66,560 bytes: a header, 63
-- internal registers, the 512-byte register file and the 64 KB RAM) one at a time on its
-- savestate bus, which the MiSTer serves from DDR3 (ddram.sv). This module serves the bus from
-- the HyperRAM and takes the commands of the Shell:
--
--   * the bus (core clock): a 64-bit access = one burst of four 16-bit HyperRAM words (bits 15:0
--     first, so the slot image has the byte order of MiSTer's DDR3 window and of its .ss files).
--     A write is acknowledged when the FIFO took its four words (as ddram.sv acknowledges a
--     write at once), a read when its four words came back. Slot n (0..3) is at
--     G_BASE + n * 64K words (128 KB stride, as the MiSTer's 0x3E000000 window; 512 KB in all).
--   * a header check: the core loads a slot only if the size field of its header is 16,640
--     (savestates.vhd), else it goes on without a load. A slot's header is made empty before
--     a save into it, so that a save that a hard reset cuts short never leaves a mix of two
--     states. A reset of the core keeps the slots.
--   * P4: the slots are also the mount buffer of the file /lynx/states.sav (ss_file.vhd, the
--     QNICE ports qnice_ss_*): this module tells ss_file the start of every save and the end
--     of every successful one (then ss_file writes the check record of the slot and the
--     Shell marks the slot for the write-back to the file), and loads only a slot that
--     ss_file reports as valid and of the game that runs now. A cartridge download no longer
--     empties the slots (P3 did, at the end of every download), and at the configuration of
--     the FPGA no slot is valid (ss_file), so the headers are not cleared then either.
--   * the QNICE device C_DEV_LYNX_SS (QNICE clock):
--       write 0: command: bits 1:0 = 1 save, 2 load; bits 5:4 = slot (ignored while busy)
--       read  0: status: bit 15 = busy; bits 2:0 = result of the last command: 0 = none or
--                failed (no answer from the core within 1 s), 1 = saved, 2 = loaded,
--                3 = the slot is empty (nothing loaded), 4 = the slot is of another game
--                (nothing loaded, P4); bits 5:4 = its slot. Results 3 and 4 of a slot that
--                ss_file reports as empty or of another game come at once, without the core.
--       read  1: the time of the last command in microseconds (64 clocks of the core), up to
--                65535; from the command to the end of the save or load, so a save includes
--                the wait for an idle point of the Lynx
--     The command and the status cross the clock domains with cdc_stable (a toggle bit and the
--     data, held until the other side answered). Busy also covers the commit of ss_file after
--     a save (qnice_ss_busy_i).
--   * the HyperRAM side: avm_fifo into hr_clk, the core port of the framework's arbiter (the
--     savestates are the core's only HyperRAM client).
--
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

entity lynx_savestate is
   generic (
      G_BASE           : natural := 16#200000#    -- HyperRAM word address of slot 0
   );
   port (
      -- QNICE clock domain: device C_DEV_LYNX_SS
      qnice_clk_i      : in    std_logic;
      qnice_sel_i      : in    std_logic;         -- the device is selected
      qnice_addr_i     : in    std_logic_vector(27 downto 0);
      qnice_data_i     : in    std_logic_vector(15 downto 0);
      qnice_ce_i       : in    std_logic;
      qnice_we_i       : in    std_logic;
      qnice_data_o     : out   std_logic_vector(15 downto 0);

      -- QNICE clock domain: the slots in the file (ss_file.vhd, P4)
      qnice_ss_slot_o  : out   natural range 0 to 3;                 -- the slot of the pulses
      qnice_ss_save_o  : out   std_logic;         -- one clock: a save into the slot starts
      qnice_ss_saved_o : out   std_logic;         -- one clock: it is complete in the HyperRAM
      qnice_ss_busy_i  : in    std_logic;
      qnice_ss_valid_i : in    std_logic_vector(3 downto 0);
      qnice_ss_same_i  : in    std_logic_vector(3 downto 0);

      -- core clock domain
      main_clk_i       : in    std_logic;
      main_rst_i       : in    std_logic;         -- MMCM not locked, M2M hard reset, or (P4) the
                                                  -- HyperRAM restarts (the reset button)
      main_ss_save_o   : out   std_logic;         -- lynx_core.sv ss_*
      main_ss_load_o   : out   std_logic;
      main_ss_slot_o   : out   std_logic_vector(1 downto 0);
      main_ss_loaded_i : in    std_logic;
      main_ss_addr_i   : in    std_logic_vector(25 downto 0);
      main_ss_din_i    : in    std_logic_vector(63 downto 0);   -- core -> memory
      main_ss_dout_o   : out   std_logic_vector(63 downto 0);   -- memory -> core
      main_ss_rnw_i    : in    std_logic;
      main_ss_req_i    : in    std_logic;
      main_ss_be_i     : in    std_logic_vector(7 downto 0);
      main_ss_ack_o    : out   std_logic;

      -- HyperRAM clock domain: hr_core_* of the framework
      hr_clk_i           : in  std_logic;
      hr_rst_i           : in  std_logic;
      hr_write_o         : out std_logic;
      hr_read_o          : out std_logic;
      hr_address_o       : out std_logic_vector(31 downto 0);
      hr_writedata_o     : out std_logic_vector(15 downto 0);
      hr_byteenable_o    : out std_logic_vector(1 downto 0);
      hr_burstcount_o    : out std_logic_vector(7 downto 0);
      hr_readdata_i      : in  std_logic_vector(15 downto 0);
      hr_readdatavalid_i : in  std_logic;
      hr_waitrequest_i   : in  std_logic
   );
end entity lynx_savestate;

architecture synthesis of lynx_savestate is

   constant C_SS_BASE    : unsigned(25 downto 0) := to_unsigned(58720256, 26);  -- lynxTop.vhd Softmap_SaveState_ADDR
   constant C_STATESIZE  : std_logic_vector(31 downto 0) := std_logic_vector(to_unsigned(16640, 32));
   constant C_TIMEOUT    : natural := 1000000;                  -- us: no answer from the core

   -- QNICE side
   signal qnice_cmd      : std_logic_vector(4 downto 0) := (others => '0');   -- toggle, slot, op
   signal qnice_status   : std_logic_vector(20 downto 0);                     -- toggle, slot, result, time
   signal qnice_busy     : std_logic;
   signal qnice_seen     : std_logic := '0';                    -- the status toggle taken
   signal qnice_save     : std_logic := '0';
   signal qnice_saved    : std_logic := '0';
   signal qnice_slot     : natural range 0 to 3 := 0;
   signal qnice_refused  : std_logic_vector(2 downto 0) := "000";  -- 3 empty, 4 another game
   signal qnice_rslot    : std_logic_vector(1 downto 0) := "00";   -- the slot of the refusal

   -- core side: commands
   signal main_cmd       : std_logic_vector(4 downto 0);
   signal main_cmd_tog   : std_logic := '0';                    -- the last command taken
   signal main_status    : std_logic_vector(20 downto 0) := (others => '0');
   type   t_ctl is (C_IDLE, C_CLEAR, C_SAVE, C_LOAD, C_HEADER, C_DONE);
   signal ctl            : t_ctl := C_IDLE;
   signal ctl_op         : std_logic_vector(1 downto 0) := "00";
   signal ctl_slot       : std_logic_vector(1 downto 0) := "00";
   signal ctl_result     : std_logic_vector(1 downto 0) := "00";
   signal ctl_pulse      : std_logic := '0';                    -- save or load: one clock
   signal us_div         : unsigned(5 downto 0) := (others => '0');
   signal us_count       : natural range 0 to C_TIMEOUT := 0;
   signal ctl_broken     : std_logic := '0';                    -- a hard reset during the command

   -- core side: the bus and the HyperRAM master
   signal clear_mask     : std_logic_vector(3 downto 0) := "0000";  -- slots to make empty
   signal req_pending    : std_logic := '0';
   signal req_rnw        : std_logic := '0';
   signal req_offset     : unsigned(16 downto 0) := (others => '0');  -- dword offset from slot 0
   signal req_din        : std_logic_vector(63 downto 0) := (others => '0');
   signal req_be         : std_logic_vector(7 downto 0) := (others => '0');
   type   t_avm is (A_IDLE, A_WRITE, A_READ, A_DATA);
   signal avm_state      : t_avm := A_IDLE;
   signal avm_clear      : std_logic := '0';                    -- the burst makes a slot empty
   signal avm_header     : std_logic := '0';                    -- the access is a slot's header
   signal avm_beat       : unsigned(1 downto 0) := (others => '0');
   signal avm_wdata      : std_logic_vector(63 downto 0) := (others => '0');
   signal avm_wbe        : std_logic_vector(7 downto 0) := (others => '0');
   signal avm_rdata      : std_logic_vector(63 downto 0) := (others => '0');
   signal ack            : std_logic := '0';
   signal hdr_write_ack  : std_logic := '0';                    -- one clock: a header write was taken
   signal hdr_read_ack   : std_logic := '0';                    -- one clock: a header was read

   signal m_avm_write         : std_logic := '0';
   signal m_avm_read          : std_logic := '0';
   signal m_avm_address       : std_logic_vector(31 downto 0) := (others => '0');
   signal m_avm_writedata     : std_logic_vector(15 downto 0);
   signal m_avm_byteenable    : std_logic_vector(1 downto 0);
   signal m_avm_burstcount    : std_logic_vector(7 downto 0);
   signal m_avm_readdata      : std_logic_vector(15 downto 0);
   signal m_avm_readdatavalid : std_logic;
   signal m_avm_waitrequest   : std_logic;

begin

   ---------------------------------------------------------------------------------------------
   -- QNICE side: the command register and the status
   ---------------------------------------------------------------------------------------------

   -- busy: a command on its way, a status not yet taken, a save that ss_file is about to commit
   -- or commits, a check of a new file (no gap between them: qnice_saved rises with the
   -- falling edge that takes the status, ss_file's busy with the next rising edge)
   qnice_busy <= (qnice_cmd(4) xor qnice_status(20)) or (qnice_status(20) xor qnice_seen) or
                 qnice_saved or qnice_ss_busy_i;

   qnice_ss_slot_o  <= qnice_slot;
   qnice_ss_save_o  <= qnice_save;
   qnice_ss_saved_o <= qnice_saved;

   qnice_proc : process (qnice_clk_i)
      variable slot_v : natural range 0 to 3;
   begin
      if falling_edge(qnice_clk_i) then          -- QNICE devices: writes on the falling edge
         qnice_save  <= '0';
         qnice_saved <= '0';

         -- a new status: a successful save goes to ss_file (check record, write-back)
         if qnice_status(20) /= qnice_seen then
            qnice_seen <= qnice_status(20);
            if qnice_status(17 downto 16) = "01" then
               qnice_saved <= '1';
               qnice_slot  <= to_integer(unsigned(qnice_status(19 downto 18)));
            end if;
         end if;

         -- a command: a load of a slot that is empty or of another game is refused at once
         if qnice_sel_i = '1' and qnice_ce_i = '1' and qnice_we_i = '1' and
            qnice_addr_i(1 downto 0) = "00" and qnice_busy = '0' then
            slot_v := to_integer(unsigned(qnice_data_i(5 downto 4)));
            qnice_rslot <= qnice_data_i(5 downto 4);
            if qnice_data_i(1 downto 0) = "10" and qnice_ss_valid_i(slot_v) = '0' then
               qnice_refused <= "011";
            elsif qnice_data_i(1 downto 0) = "10" and qnice_ss_same_i(slot_v) = '0' then
               qnice_refused <= "100";
            else
               qnice_refused <= "000";
               qnice_cmd     <= (not qnice_cmd(4)) & qnice_data_i(5 downto 4) & qnice_data_i(1 downto 0);
               if qnice_data_i(1 downto 0) = "01" then
                  qnice_save <= '1';
                  qnice_slot <= slot_v;
               end if;
            end if;
         end if;
      end if;
   end process qnice_proc;

   qnice_data_o <= qnice_busy & "000000000" & qnice_rslot & '0' & qnice_refused
                      when qnice_addr_i(1 downto 0) = "00" and qnice_refused /= "000" else
                   qnice_busy & "000000000" & qnice_status(19 downto 18) & "00" & qnice_status(17 downto 16)
                      when qnice_addr_i(1 downto 0) = "00" else
                   x"0000"
                      when qnice_addr_i(1 downto 0) = "01" and qnice_refused /= "000" else
                   qnice_status(15 downto 0)
                      when qnice_addr_i(1 downto 0) = "01" else
                   x"0000";

   cdc_cmd_inst : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 5,
         G_REGISTER_SRC => false               -- qnice_cmd is a register
      )
      port map (
         src_clk_i   => qnice_clk_i,
         src_data_i  => qnice_cmd,
         dst_clk_i   => main_clk_i,
         dst_data_o  => main_cmd
      ); -- cdc_cmd_inst

   cdc_status_inst : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => 21,
         G_REGISTER_SRC => false               -- main_status is a register
      )
      port map (
         src_clk_i   => main_clk_i,
         src_data_i  => main_status,
         dst_clk_i   => qnice_clk_i,
         dst_data_o  => qnice_status
      ); -- cdc_status_inst

   ---------------------------------------------------------------------------------------------
   -- Core side: a command of the Shell, from the request to the end of the save or load
   ---------------------------------------------------------------------------------------------

   main_ss_save_o <= ctl_pulse when ctl_op = "01" else '0';
   main_ss_load_o <= ctl_pulse when ctl_op = "10" else '0';
   main_ss_slot_o <= ctl_slot;

   ctl_proc : process (main_clk_i)
   begin
      if rising_edge(main_clk_i) then
         ctl_pulse <= '0';

         -- microseconds since the command (64 clocks of the core: 0.997 us)
         us_div <= us_div + 1;
         if us_div = 63 and us_count < C_TIMEOUT then
            us_count <= us_count + 1;
         end if;

         case ctl is
            when C_IDLE =>
               if main_cmd(4) /= main_cmd_tog then
                  main_cmd_tog <= main_cmd(4);
                  ctl_slot     <= main_cmd(3 downto 2);
                  ctl_op       <= main_cmd(1 downto 0);
                  us_div       <= (others => '0');
                  us_count     <= 0;
                  if main_cmd(1 downto 0) = "01" then          -- save: make the slot empty first
                     ctl <= C_CLEAR;
                  elsif main_cmd(1 downto 0) = "10" then       -- load
                     ctl <= C_HEADER;
                  else
                     ctl_result <= "00";
                     ctl        <= C_DONE;
                  end if;
               end if;

            when C_CLEAR =>                                    -- the empty header is written
               if us_count = C_TIMEOUT then
                  ctl_result <= "00";
                  ctl        <= C_DONE;
               elsif clear_mask(to_integer(unsigned(ctl_slot))) = '0' then
                  ctl <= C_HEADER;
               end if;

            when C_HEADER =>                                   -- ctl_slot is stable: the request
               ctl_pulse <= '1';
               if ctl_op = "01" then
                  ctl <= C_SAVE;
               else
                  ctl <= C_LOAD;
               end if;

            when C_SAVE =>                                     -- the header is the last write
               if us_count = C_TIMEOUT then
                  ctl_result <= "00";
                  ctl        <= C_DONE;
               elsif hdr_write_ack = '1' then
                  ctl_result <= "01";
                  ctl        <= C_DONE;
               end if;

            when C_LOAD =>                                     -- the header is the first read
               if us_count = C_TIMEOUT then
                  ctl_result <= "00";
                  ctl        <= C_DONE;
               elsif hdr_read_ack = '1' and avm_rdata(63 downto 32) /= C_STATESIZE then
                  ctl_result <= "11";                          -- empty: savestates.vhd stops
                  ctl        <= C_DONE;
               elsif main_ss_loaded_i = '1' then
                  ctl_result <= "10";
                  ctl        <= C_DONE;
               end if;

            when C_DONE =>                                     -- a hard reset cut it short: failed
               if us_count > 65535 then
                  main_status <= (not main_status(20)) & ctl_slot & (ctl_result and not (ctl_broken & ctl_broken)) & x"FFFF";
               else
                  main_status <= (not main_status(20)) & ctl_slot & (ctl_result and not (ctl_broken & ctl_broken)) &
                                 std_logic_vector(to_unsigned(us_count, 16));
               end if;
               ctl_broken  <= '0';
               ctl         <= C_IDLE;
         end case;

         if main_rst_i = '1' and ctl /= C_IDLE and ctl /= C_DONE then
            ctl_broken <= '1';
         end if;
      end if;
   end process ctl_proc;

   ---------------------------------------------------------------------------------------------
   -- Core side: the savestate bus as bursts of four 16-bit words (Avalon master), and the
   -- empty headers
   ---------------------------------------------------------------------------------------------

   main_ss_dout_o <= avm_rdata;
   main_ss_ack_o  <= ack;

   avm_proc : process (main_clk_i)
      variable offset : unsigned(25 downto 0);
      variable mask   : std_logic_vector(3 downto 0);         -- the next clear_mask
      variable cslot  : natural range 0 to 3;                 -- the slot to make empty now
   begin
      if rising_edge(main_clk_i) then
         ack           <= '0';
         hdr_write_ack <= '0';
         hdr_read_ack  <= '0';
         mask          := clear_mask;

         if clear_mask(0) = '1' then                           -- the lowest slot first
            cslot := 0;
         elsif clear_mask(1) = '1' then
            cslot := 1;
         elsif clear_mask(2) = '1' then
            cslot := 2;
         else
            cslot := 3;
         end if;

         -- a request of the core (one clock; the next one comes after the acknowledge)
         if main_ss_req_i = '1' then
            offset      := unsigned(main_ss_addr_i) - C_SS_BASE;
            req_pending <= '1';
            req_rnw     <= main_ss_rnw_i;
            req_offset  <= offset(16 downto 0);
            req_din     <= main_ss_din_i;
            req_be      <= main_ss_be_i;
         end if;

         case avm_state is
            when A_IDLE =>
               avm_beat <= "00";
               if clear_mask /= "0000" then                    -- an empty header: 4 zero words
                  avm_clear     <= '1';
                  avm_header    <= '0';
                  avm_wdata     <= (others => '0');
                  avm_wbe       <= (others => '1');
                  m_avm_write   <= '1';
                  m_avm_address <= std_logic_vector(to_unsigned(G_BASE + cslot * 65536, 32));
                  avm_state     <= A_WRITE;
               elsif req_pending = '1' then
                  req_pending   <= '0';
                  avm_clear     <= '0';
                  if req_offset(14 downto 0) = 0 then
                     avm_header <= '1';
                  else
                     avm_header <= '0';
                  end if;
                  avm_wdata     <= req_din;
                  avm_wbe       <= req_be;
                  m_avm_address <= std_logic_vector(to_unsigned(G_BASE, 32) + (req_offset & '0'));
                  if req_rnw = '0' then
                     m_avm_write <= '1';
                     avm_state   <= A_WRITE;
                  else
                     m_avm_read  <= '1';
                     avm_state   <= A_READ;
                  end if;
               end if;

            when A_WRITE =>                                    -- four beats, each when taken
               if m_avm_waitrequest = '0' then
                  avm_beat  <= avm_beat + 1;
                  avm_wdata <= x"0000" & avm_wdata(63 downto 16);
                  avm_wbe   <= "00" & avm_wbe(7 downto 2);
                  if avm_beat = 3 then
                     m_avm_write <= '0';
                     avm_state   <= A_IDLE;
                     if avm_clear = '1' then
                        mask(to_integer(unsigned(m_avm_address(17 downto 16)))) := '0';
                     else
                        ack           <= '1';
                        hdr_write_ack <= avm_header;
                     end if;
                  end if;
               end if;

            when A_READ =>                                     -- the command, then the data
               if m_avm_waitrequest = '0' then
                  m_avm_read <= '0';
                  avm_state  <= A_DATA;
               end if;

            when A_DATA =>
               if m_avm_readdatavalid = '1' then
                  avm_beat  <= avm_beat + 1;
                  avm_rdata <= m_avm_readdata & avm_rdata(63 downto 16);
                  if avm_beat = 3 then
                     avm_state    <= A_IDLE;
                     ack          <= '1';
                     hdr_read_ack <= avm_header;
                  end if;
               end if;
         end case;

         -- the slot to make empty before a save
         if ctl = C_IDLE and main_cmd(4) /= main_cmd_tog and main_cmd(1 downto 0) = "01" then
            mask(to_integer(unsigned(main_cmd(3 downto 2)))) := '1';
         end if;

         -- a hard reset, or (P4) the reset button (the FIFO and the HyperRAM controller restart;
         -- P3 did not see the button, and a read that it lost left this side waiting for ever):
         -- a burst is dropped; an access of the core is acknowledged all the same (a read gives
         -- garbage), so that the core never waits for ever, and the slot of the command is made
         -- empty again afterwards
         if main_rst_i = '1' then
            avm_state   <= A_IDLE;
            m_avm_write <= '0';
            m_avm_read  <= '0';
            req_pending <= '0';
            if (avm_state /= A_IDLE and avm_clear = '0') or req_pending = '1' or main_ss_req_i = '1' then
               ack <= '1';
            end if;
         end if;
         if ctl = C_DONE and ctl_broken = '1' and ctl_op = "01" then   -- after a broken save
            mask(to_integer(unsigned(ctl_slot))) := '1';
         end if;
         clear_mask <= mask;
      end if;
   end process avm_proc;

   m_avm_writedata  <= avm_wdata(15 downto 0);
   m_avm_byteenable <= avm_wbe(1 downto 0);
   m_avm_burstcount <= x"04";

   ---------------------------------------------------------------------------------------------
   -- Into the HyperRAM clock domain
   ---------------------------------------------------------------------------------------------

   avm_fifo_inst : entity work.avm_fifo
      generic map (
         G_WR_DEPTH     => 16,
         G_RD_DEPTH     => 16,
         G_FILL_SIZE    => 5,
         G_ADDRESS_SIZE => 32,
         G_DATA_SIZE    => 16
      )
      port map (
         s_clk_i               => main_clk_i,
         s_rst_i               => main_rst_i,
         s_avm_waitrequest_o   => m_avm_waitrequest,
         s_avm_write_i         => m_avm_write,
         s_avm_read_i          => m_avm_read,
         s_avm_address_i       => m_avm_address,
         s_avm_writedata_i     => m_avm_writedata,
         s_avm_byteenable_i    => m_avm_byteenable,
         s_avm_burstcount_i    => m_avm_burstcount,
         s_avm_readdata_o      => m_avm_readdata,
         s_avm_readdatavalid_o => m_avm_readdatavalid,
         m_clk_i               => hr_clk_i,
         m_rst_i               => hr_rst_i,
         m_avm_waitrequest_i   => hr_waitrequest_i,
         m_avm_write_o         => hr_write_o,
         m_avm_read_o          => hr_read_o,
         m_avm_address_o       => hr_address_o,
         m_avm_writedata_o     => hr_writedata_o,
         m_avm_byteenable_o    => hr_byteenable_o,
         m_avm_burstcount_o    => hr_burstcount_o,
         m_avm_readdata_i      => hr_readdata_i,
         m_avm_readdatavalid_i => hr_readdatavalid_i
      ); -- avm_fifo_inst

end architecture synthesis;
