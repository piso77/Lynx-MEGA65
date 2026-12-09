----------------------------------------------------------------------------------
-- Atari Lynx for MEGA65
--
-- Loader: what hps_io's ioctl download is for the MiSTer core
--
-- QNICE side (QNICE clock domain): two devices.
--   * C_DEV_LYNX_CART (manual load of a cartridge, .lnx / .lyx / BS93 .o): the CRT/ROM loader
--     protocol of the framework (M2M/vhdl/qnice_csr.vhd): the file in 4K windows from window 0
--     on, one byte per address, the CSR in window 0xFFFF. Status "loading" starts a download
--     (the core is held in reset), status "OK" ends it; PARSEST answers "parsing" until the
--     download is complete, then "ready" or "error" with the code in PARSEE1 and its text from
--     0x100 on. Status "idle" or "error" after a load ejects the cartridge.
--   * C_DEV_LYNX_BOOT (auto-load of the boot ROM, 512 bytes): plain byte writes, no CSR.
-- Every byte written and every status write becomes an item that crosses into the core clock
-- domain (cdc_stable, one item at a time, acknowledged): so the core sees the writes in the
-- order of the Shell. While an item is still on its way, the next write of an item waits
-- (qnice_wait_o); the write that is accepted never waits, so it cannot be taken twice.
--
-- Core side (clk_main): the stream of hps_io with WIDE = 1 for lynx_core.sv: cart_download
-- high during a load, 16-bit words (low byte at the even address) at least 2 clocks apart, and
-- at the end ioctl_addr = the size rounded up to even (lynx_core latches it as romsize when
-- cart_download falls). Boot ROM bytes go straight to the boot RAM of the core.
-- Eject: a download of 512 KB of zeros (8.2 ms) that clears the cartridge memory and the
-- header flags of the core, with size 0: the Lynx then runs without a cartridge, as the
-- MiSTer core does at power-up.
-- P4: the cartridge bytes as they are accepted (qnice_game_*), for the CRC-32 of the game in
-- ss_file.vhd: every status write other than "OK" (a load starts, an eject, an error) starts
-- it anew.
--
-- done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3
----------------------------------------------------------------------------------

library ieee;
   use ieee.std_logic_1164.all;
   use ieee.numeric_std.all;

library work;
   use work.qnice_csr_pkg.all;

entity lynx_loader is
   generic (
      G_CART_BYTES : natural := 524288;            -- cartridge memory
      G_HEADER     : natural := 64                 -- .lnx header (stripped by lynx_core.sv)
   );
   port (
      -- QNICE: the selects of the two devices (decoded from qnice_dev_id, registered here on the
      -- falling edge), the rest as for every device
      qnice_clk_i          : in    std_logic;
      qnice_rst_i          : in    std_logic;
      qnice_sel_cart_i     : in    std_logic;
      qnice_sel_boot_i     : in    std_logic;
      qnice_addr_i         : in    std_logic_vector(27 downto 0);
      qnice_data_i         : in    std_logic_vector(15 downto 0);
      qnice_ce_i           : in    std_logic;
      qnice_we_i           : in    std_logic;
      qnice_data_o         : out   std_logic_vector(15 downto 0);
      qnice_wait_o         : out   std_logic;
      qnice_game_rst_o     : out   std_logic;      -- one clock: a load starts, an eject, an error (P4)
      qnice_game_we_o      : out   std_logic;      -- one clock: a byte of the cartridge (P4)
      qnice_game_data_o    : out   std_logic_vector(7 downto 0);

      -- Core (clk_main)
      main_clk_i           : in    std_logic;
      main_rst_i           : in    std_logic;
      main_cart_download_o : out   std_logic;
      main_ioctl_wr_o      : out   std_logic;
      main_ioctl_addr_o    : out   std_logic_vector(19 downto 0);
      main_ioctl_dout_o    : out   std_logic_vector(15 downto 0);
      main_bios_wr_o       : out   std_logic;
      main_bios_addr_o     : out   std_logic_vector(8 downto 0);
      main_bios_data_o     : out   std_logic_vector(7 downto 0)
   );
end entity lynx_loader;

architecture synthesis of lynx_loader is

   -- item kinds
   constant C_K_CART   : std_logic_vector(1 downto 0) := "00";   -- a byte of the cartridge
   constant C_K_BOOT   : std_logic_vector(1 downto 0) := "01";   -- a byte of the boot ROM
   constant C_K_STATUS : std_logic_vector(1 downto 0) := "10";   -- a status write of the Shell

   -- PARSEE1 codes
   constant C_ERR_NONE  : std_logic_vector(3 downto 0) := x"0";
   constant C_ERR_BIG   : std_logic_vector(3 downto 0) := x"1";
   constant C_ERR_EMPTY : std_logic_vector(3 downto 0) := x"2";

   constant C_ERROR_STRINGS : string_vector(0 to 3) := (
     "OK                 \n",   -- 0
     "File too big       \n",   -- 1
     "File is empty      \n",   -- 2
     "Unknown error      \n"    -- 3
   );

   -- ASCII value of the string at the zero-based index (0 after the end), as in the
   -- architecture of M2M qnice_csr.vhd (not part of its package)
   pure function str2data(str : string; index : integer) return std_logic_vector is
      variable strpos : integer;
   begin
      strpos := index + 1;
      if strpos <= str'length then
         return std_logic_vector(to_unsigned(character'pos(str(strpos)), 16));
      else
         return x"0000";
      end if;
   end function str2data;

   -- item: seq(8) kind(2) addr(20) data(8) status(4) length(23) = 65 bits
   subtype  t_seq    is std_logic_vector(7 downto 0);
   constant C_ITEM_W : natural := 65;
   constant C_RESP_W : natural := 16;            -- ack seq(8) status(4) error(4)

   ---------------------------------------------------------------------------------------------
   -- QNICE clock domain
   ---------------------------------------------------------------------------------------------

   signal qnice_sel_cart   : std_logic := '0';
   signal qnice_sel_boot   : std_logic := '0';
   signal qnice_dev_ce     : std_logic;
   signal qnice_csr        : std_logic;
   signal qnice_status_wr  : std_logic;            -- a write of the CSR status register
   signal qnice_data_wr    : std_logic;            -- a write of a byte of the file
   signal qnice_item_wr    : std_logic;            -- one of both: it becomes an item
   signal qnice_busy       : std_logic;            -- the last item is not acknowledged yet
   signal qnice_accepted   : std_logic := '0';     -- this access already gave its item
   signal qnice_req_status : std_logic_vector(3 downto 0)  := C_CSR_REQ_IDLE;
   signal qnice_req_length : std_logic_vector(22 downto 0) := (others => '0');
   signal qnice_seq        : t_seq := (others => '0');
   signal qnice_kind       : std_logic_vector(1 downto 0)  := C_K_CART;
   signal qnice_iaddr      : std_logic_vector(19 downto 0) := (others => '0');
   signal qnice_idata      : std_logic_vector(7 downto 0)  := (others => '0');
   signal qnice_istatus    : std_logic_vector(3 downto 0)  := C_CSR_REQ_IDLE;
   signal qnice_ilength    : std_logic_vector(22 downto 0) := (others => '0');
   signal qnice_item       : std_logic_vector(C_ITEM_W - 1 downto 0);
   signal qnice_resp       : std_logic_vector(C_RESP_W - 1 downto 0);
   signal qnice_ack_seq    : t_seq;
   signal qnice_resp_st    : std_logic_vector(3 downto 0);
   signal qnice_resp_err   : std_logic_vector(3 downto 0);

   ---------------------------------------------------------------------------------------------
   -- Core clock domain
   ---------------------------------------------------------------------------------------------

   type   t_state is (S_IDLE, S_GAP, S_FLUSH, S_END_ADDR, S_END, S_CLEAR, S_CLEAR_GAP, S_END_EJECT);

   signal main_item      : std_logic_vector(C_ITEM_W - 1 downto 0);
   signal main_state     : t_state := S_IDLE;
   signal main_seq       : t_seq := (others => '0');            -- last item taken (= the ack)
   signal main_resp_st   : std_logic_vector(3 downto 0) := C_CSR_RESP_IDLE;
   signal main_resp_err  : std_logic_vector(3 downto 0) := C_ERR_NONE;
   signal main_resp      : std_logic_vector(C_RESP_W - 1 downto 0);
   signal main_download  : std_logic := '0';
   signal main_loaded    : std_logic := '0';                    -- a cartridge was loaded
   signal main_hold      : std_logic_vector(7 downto 0) := (others => '0');  -- even byte
   signal main_hold_addr : unsigned(19 downto 0) := (others => '0');
   signal main_hold_ok   : std_logic := '0';
   signal main_header    : std_logic := '0';                    -- the file starts with "LY"
   signal main_size      : unsigned(22 downto 0) := (others => '0');
   signal main_wr        : std_logic := '0';
   signal main_addr      : unsigned(19 downto 0) := (others => '0');
   signal main_dout      : std_logic_vector(15 downto 0) := (others => '0');

begin

   ---------------------------------------------------------------------------------------------
   -- QNICE: CSR, items
   ---------------------------------------------------------------------------------------------

   -- The selects come from the device id register M2M$RAMROM_DEV, which only the Shell writes;
   -- registered as in MSX-MEGA65's msx_stage.vhd: the next CPU state after a write of the device
   -- id is always a fetch at the PC (code never runs from the 0x7000 window), and by the falling
   -- edge in that fetch this register is up to date, before any window access can start.
   qnice_sel_reg_proc : process (qnice_clk_i)
   begin
      if falling_edge(qnice_clk_i) then
         qnice_sel_cart <= qnice_sel_cart_i;
         qnice_sel_boot <= qnice_sel_boot_i;
      end if;
   end process qnice_sel_reg_proc;

   qnice_dev_ce    <= qnice_ce_i and (qnice_sel_cart or qnice_sel_boot);
   qnice_csr       <= qnice_dev_ce and qnice_sel_cart when qnice_addr_i(27 downto 12) = x"FFFF" else '0';
   qnice_status_wr <= qnice_csr and qnice_we_i when qnice_addr_i(11 downto 0) = x"000" else '0';
   qnice_data_wr   <= qnice_dev_ce and qnice_we_i and not qnice_csr;
   qnice_item_wr   <= qnice_status_wr or qnice_data_wr;
   qnice_busy      <= '1' when qnice_seq /= qnice_ack_seq else '0';
   qnice_wait_o    <= qnice_item_wr and qnice_busy and not qnice_accepted;

   qnice_write_proc : process (qnice_clk_i)
      variable addr_v : unsigned(27 downto 0);
   begin
      if falling_edge(qnice_clk_i) then
         qnice_game_rst_o <= '0';
         qnice_game_we_o  <= '0';
         if qnice_dev_ce = '0' then
            qnice_accepted <= '0';
         end if;

         if qnice_csr = '1' and qnice_we_i = '1' then
            case qnice_addr_i(11 downto 0) is
               when x"001" => qnice_req_length(15 downto  0) <= qnice_data_i;
               when x"002" => qnice_req_length(22 downto 16) <= qnice_data_i(6 downto 0);
               when others => null;
            end case;
         end if;

         if qnice_item_wr = '1' and qnice_busy = '0' and qnice_accepted = '0' then
            qnice_accepted <= '1';
            addr_v         := unsigned(qnice_addr_i);
            if qnice_status_wr = '1' then
               qnice_req_status <= qnice_data_i(3 downto 0);
               if qnice_data_i(3 downto 0) /= C_CSR_REQ_OK then
                  qnice_game_rst_o <= '1';
               end if;
               qnice_kind       <= C_K_STATUS;
               qnice_istatus    <= qnice_data_i(3 downto 0);
               qnice_ilength    <= qnice_req_length;
               qnice_seq        <= std_logic_vector(unsigned(qnice_seq) + 1);
            elsif qnice_sel_boot = '1' then
               if addr_v < 512 then                       -- beyond the boot ROM: dropped
                  qnice_kind  <= C_K_BOOT;
                  qnice_iaddr <= std_logic_vector(addr_v(19 downto 0));
                  qnice_idata <= qnice_data_i(7 downto 0);
                  qnice_seq   <= std_logic_vector(unsigned(qnice_seq) + 1);
               end if;
            else
               if addr_v < G_CART_BYTES + G_HEADER then   -- beyond: dropped ("too big" at "OK")
                  qnice_game_we_o   <= '1';
                  qnice_game_data_o <= qnice_data_i(7 downto 0);
                  qnice_kind  <= C_K_CART;
                  qnice_iaddr <= std_logic_vector(addr_v(19 downto 0));
                  qnice_idata <= qnice_data_i(7 downto 0);
                  qnice_seq   <= std_logic_vector(unsigned(qnice_seq) + 1);
               end if;
            end if;
         end if;

         if qnice_rst_i = '1' then
            qnice_req_status <= C_CSR_REQ_IDLE;
            qnice_req_length <= (others => '0');
         end if;
      end if;
   end process qnice_write_proc;

   qnice_read_proc : process (all)
   begin
      qnice_data_o <= x"0000";
      if qnice_csr = '1' and qnice_we_i = '0' then
         case qnice_addr_i(11 downto 0) is
            when x"000" => qnice_data_o <= x"000" & qnice_req_status;
            when x"001" => qnice_data_o <= qnice_req_length(15 downto 0);
            when x"002" => qnice_data_o <= "000000000" & qnice_req_length(22 downto 16);
            when x"010" =>                                -- still on its way: "parsing"
               if qnice_busy = '1' then
                  qnice_data_o <= x"000" & C_CSR_RESP_PARSING;
               else
                  qnice_data_o <= x"000" & qnice_resp_st;
               end if;
            when x"011" => qnice_data_o <= x"000" & qnice_resp_err;
            when others =>
               if qnice_addr_i(11 downto 8) = x"1" then
                  qnice_data_o <= str2data(C_ERROR_STRINGS(to_integer(unsigned(qnice_resp_err(1 downto 0)))),
                                           to_integer(unsigned(qnice_addr_i(4 downto 0))));
               end if;
         end case;
      end if;
   end process qnice_read_proc;

   qnice_item <= qnice_seq & qnice_kind & qnice_iaddr & qnice_idata & qnice_istatus & qnice_ilength;

   cdc_item_inst : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => C_ITEM_W,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i  => qnice_clk_i,
         src_data_i => qnice_item,
         dst_clk_i  => main_clk_i,
         dst_data_o => main_item
      ); -- cdc_item_inst

   cdc_resp_inst : entity work.cdc_stable
      generic map (
         G_DATA_SIZE    => C_RESP_W,
         G_REGISTER_SRC => true
      )
      port map (
         src_clk_i  => main_clk_i,
         src_data_i => main_resp,
         dst_clk_i  => qnice_clk_i,
         dst_data_o => qnice_resp
      ); -- cdc_resp_inst

   qnice_ack_seq  <= qnice_resp(15 downto 8);
   qnice_resp_st  <= qnice_resp(7 downto 4);
   qnice_resp_err <= qnice_resp(3 downto 0);
   main_resp      <= main_seq & main_resp_st & main_resp_err;

   ---------------------------------------------------------------------------------------------
   -- Core: the download stream
   ---------------------------------------------------------------------------------------------

   main_cart_download_o <= main_download;
   main_ioctl_wr_o      <= main_wr;
   main_ioctl_addr_o    <= std_logic_vector(main_addr);
   main_ioctl_dout_o    <= main_dout;

   main_proc : process (main_clk_i)
      variable seq_v    : t_seq;
      variable kind_v   : std_logic_vector(1 downto 0);
      variable addr_v   : unsigned(19 downto 0);
      variable data_v   : std_logic_vector(7 downto 0);
      variable status_v : std_logic_vector(3 downto 0);
      variable length_v : unsigned(22 downto 0);
      variable limit_v  : natural;
   begin
      if rising_edge(main_clk_i) then
         seq_v    := main_item(64 downto 57);
         kind_v   := main_item(56 downto 55);
         addr_v   := unsigned(main_item(54 downto 35));
         data_v   := main_item(34 downto 27);
         status_v := main_item(26 downto 23);
         length_v := unsigned(main_item(22 downto 0));

         main_wr        <= '0';
         main_bios_wr_o <= '0';

         case main_state is
            when S_IDLE =>
               if not is_x(seq_v) and seq_v /= main_seq then  -- (is_x: simulation start)
                  main_seq <= seq_v;                      -- taken: acknowledged
                  case kind_v is
                     when C_K_BOOT =>
                        main_bios_addr_o <= std_logic_vector(addr_v(8 downto 0));
                        main_bios_data_o <= data_v;
                        main_bios_wr_o   <= '1';

                     when C_K_CART =>
                        if main_download = '1' then
                           if addr_v(0) = '0' then
                              main_hold      <= data_v;
                              main_hold_addr <= addr_v;
                              main_hold_ok   <= '1';
                           else
                              main_addr    <= addr_v(19 downto 1) & '0';
                              main_dout    <= data_v & main_hold;
                              main_wr      <= '1';
                              main_hold_ok <= '0';
                              if addr_v = 1 then
                                 if data_v & main_hold = x"594C" then
                                    main_header <= '1';
                                 else
                                    main_header <= '0';
                                 end if;
                              end if;
                              main_state   <= S_GAP;
                           end if;
                        end if;

                     when C_K_STATUS =>
                        if status_v = C_CSR_REQ_LDNG then
                           main_download <= '1';
                           main_hold_ok  <= '0';
                           main_header   <= '0';
                           main_resp_st  <= C_CSR_RESP_IDLE;
                           main_resp_err <= C_ERR_NONE;
                        elsif status_v = C_CSR_REQ_OK then
                           main_resp_st  <= C_CSR_RESP_PARSING;
                           main_resp_err <= C_ERR_NONE;
                           main_size     <= length_v;
                           if main_download = '1' then
                              main_state <= S_FLUSH;
                           else                           -- "OK" without "loading": nothing to do
                              main_resp_st <= C_CSR_RESP_ERROR;
                              main_resp_err <= C_ERR_EMPTY;
                           end if;
                        else                              -- "idle" or "error": eject
                           main_resp_st  <= C_CSR_RESP_IDLE;
                           main_resp_err <= C_ERR_NONE;
                           if main_loaded = '1' or main_download = '1' then
                              -- the parser stays busy until the memory is cleared: the Shell
                              -- (CRTROM_M_UNLD) polls for "idle" before it goes on
                              main_resp_st  <= C_CSR_RESP_PARSING;
                              main_download <= '1';
                              main_hold_ok  <= '0';
                              main_addr     <= (others => '0');
                              main_dout     <= (others => '0');
                              main_state    <= S_CLEAR;
                           end if;
                        end if;

                     when others =>
                        null;
                  end case;
               end if;

            when S_GAP =>                                 -- words at least 2 clocks apart
               main_state <= S_IDLE;

            when S_FLUSH =>                               -- an odd size: the last byte alone
               if main_hold_ok = '1' then
                  main_addr    <= main_hold_addr;
                  main_dout    <= x"00" & main_hold;
                  main_wr      <= '1';
                  main_hold_ok <= '0';
               end if;
               main_state <= S_END_ADDR;

            when S_END_ADDR =>                            -- hps_io: the size, rounded up to even
               main_addr    <= resize(main_size + 1, 20);
               main_addr(0) <= '0';
               main_state   <= S_END;

            when S_END =>
               main_download <= '0';
               main_loaded   <= '1';
               if main_header = '1' then
                  limit_v := G_CART_BYTES + G_HEADER;
               else
                  limit_v := G_CART_BYTES;
               end if;
               if main_size = 0 then
                  main_resp_st  <= C_CSR_RESP_ERROR;
                  main_resp_err <= C_ERR_EMPTY;
               elsif main_size > limit_v then
                  main_resp_st  <= C_CSR_RESP_ERROR;
                  main_resp_err <= C_ERR_BIG;
               else
                  main_resp_st  <= C_CSR_RESP_READY;
               end if;
               main_state <= S_IDLE;

            when S_CLEAR =>                               -- eject: zeros over the whole memory
               main_wr    <= '1';
               main_state <= S_CLEAR_GAP;

            when S_CLEAR_GAP =>
               if main_addr = G_CART_BYTES - 2 then
                  main_addr  <= (others => '0');          -- size 0: no cartridge
                  main_state <= S_END_EJECT;
               else
                  main_addr  <= main_addr + 2;
                  main_state <= S_CLEAR;
               end if;

            when S_END_EJECT =>
               main_download <= '0';
               main_loaded   <= '0';
               main_resp_st  <= C_CSR_RESP_IDLE;
               main_state    <= S_IDLE;

         end case;

         if main_rst_i = '1' then
            main_state    <= S_IDLE;
            main_download <= '0';
            main_wr       <= '0';
         end if;
      end if;
   end process main_proc;

end architecture synthesis;
