// Boot bench for Lynx for MEGA65 (xsim): main.vhd (keyboard, lynx_core.sv, the MiSTer Lynx
// core) and lynx_loader.vhd, driven like the Shell drives them.
//
// A QNICE bus model does what the Shell does: the auto-load of the boot ROM (device 0x0101:
// the bytes only, no CSR, while the core is held in reset), then, with the core running, the
// manual load of a cartridge (device 0x0100: CSR status "loading", the file one byte per
// address in 4K windows, file size, status "OK", then it polls the parse status and reads
// the error code and text). The core restarts when the download ends.
//
// Checks: every 16-bit word that the loader writes into the core is the word of the file;
// the error paths of the loader (+errors); the result screen of the test cartridge
// (lynxtest.lnx, CORE/sim/lynxtest): eight bands of 12 Lynx lines, all green; the audio
// output toggles (the test leaves a square wave on). Frames go to <prefix>_NNN.ppm (and PNG).
//
// +boot=<file>      boot ROM image (default lynxtest/stubboot.img, simulation only)
// +cart=<file>      cartridge (default lynxtest/lynxtest.lnx); +nocart: no cartridge
// +errors           first the error paths: empty file, file too big, eject
// +eject            after the run: eject (zero fill), check that it ends idle
// +run_ms=<ms>      simulated time after the cartridge load (default 300; with +tags at least
//                   170 at a 60 Hz canvas and 200 at 50 Hz: the tag summary needs 5 frames)
// +frames=<prefix>  +frame_every=<n>   a frame every n frames (default 4)
// +expect_fail      the result screen must NOT pass (a mutant run)
//
// P2 (picture, 60 Hz, keys, rejected file):
// +orient=<0|1|2> +double=<0|1> +buffer=<0|1> +sync=<0|1> +zoom=<0|1>   menu options (default:
//                   the P2 defaults Horz, double size, buffer video, sync, Zoom-in = HDMI fit)
// +hdmi=<720|576>   the HDMI mode of the ascal model (tb_ascal.vhd; default 720p 60 Hz); its
//                   vsync drives the genlock of the canvas; +nohdmi: no HDMI, no vsync
// +tags             the frame tag program (lynxtest/frametag<rate>.o, BS93, +rate=<50|60|75>,
//                   default 60): every Lynx frame has its own colour; the bench counts torn,
//                   repeated and dropped frames on the canvas and on HDMI, checks the HDMI
//                   picture (size, position, the marker = orientation) and the phase of the
//                   canvas to the HDMI vsync. +expect_smooth / +expect_tears / +expect_drops /
//                   +expect_repeats: what must be seen; +expect_lockin: as +expect_smooth, but one
//                   repeated frame is allowed (P3: the lock-in of a Lynx frame that ends late);
//                   +expect_locked / +expect_free: the Lynx frame held at the HDMI frame by
//                   "Sync core to 60 Hz", or running free
// +reject           after the run: a file that the loader rejects after loading (headerless,
//                   512 KB + 1 byte: "File too big"), then what the Shell does since the fix
//                   (CRTROM_M_UNLD: status idle, the loader zero-fills), then the cartridge again
// +keys             a second keyboard.vhd, every key alone (+keys_only: nothing else)
// +load_delay_us=<us>  the cartridge load that much later (another phase of the Lynx frame
//                   against the canvas: the lock-in of the sync)
//
// P3 (savestates):
// +ss               the savestate test (with +tags +nohdmi): lynx_savestate.vhd behind main.vhd,
//                   driven like the Shell drives it, a HyperRAM model behind it with a competitor
//                   for ascal's traffic; a load of an empty slot, a save into each of the 4 slots,
//                   loads that must bring the game back to the frame of the save (also after
//                   another load and after a reset of the core), a new cartridge empties the
//                   slots; +ss_stop: end at the first savestate error (mutant runs)
// Run: CORE/sim/run_sim.sh

`timescale 1ns / 1ps

module tb_lynx;

logic clk_main = 0, qnice_clk = 0;
always #7.792  clk_main  = ~clk_main;   // 64.1667 MHz (P2: clk.vhd 64 MHz + 0.26 %)
always #10     qnice_clk = ~qnice_clk;  // 50 MHz

logic rst_main = 1, qnice_rst = 1, reset_hard = 1, reset_soft = 0;
int   kb_key_num = 0;
logic kb_key_pressed_n = 1;
int   volume = 20;                                   // the menu: 100%

wire        video_ce, video_ce_ovl, video_vs, video_hs, video_hblank, video_vblank;
wire  [7:0] video_r, video_g, video_b;
wire signed [15:0] audio_l, audio_r;
wire        drive_led;
wire [23:0] drive_led_col;
wire  [9:0] joy_out;

wire        cart_download, ioctl_wr, bios_wr;
wire [19:0] ioctl_addr;
wire [15:0] ioctl_dout;
wire  [8:0] bios_addr;
wire  [7:0] bios_data;

// P3: the savestate bus between main.vhd and lynx_savestate.vhd
wire        ss_save, ss_load, ss_loaded, ss_rnw, ss_req, ss_ack;
wire  [1:0] ss_slot;
wire [25:0] ss_addr;
wire [63:0] ss_din, ss_dout;
wire  [7:0] ss_be;

// ================================================================== P2: picture and timing
// Options of the menu (defaults = the P2 menu defaults): +orient=<0|1|2> (Horz, Vert,
// Vert180), +double=<0|1>, +buffer=<0|1>, +sync=<0|1>, +zoom=<0|1> ("HDMI: Zoom-in", the fit),
// +hdmi=<720|576> (the HDMI mode of the ascal model, default 720p 60 Hz), +nohdmi (no HDMI
// vsync: the canvas runs free).
logic [1:0] opt_orient = 2'd0;
logic       opt_double = 1, opt_buffer = 1, opt_sync = 1, opt_zoom = 1, opt_portrait = 0;
int         hdmi_mode = 0;                     // 0 = 720p 60 Hz, 1 = 576p 50 Hz, -1 = none
int         asc_mode = 0;
initial begin
   int v;
   if ($value$plusargs("orient=%d", v)) opt_orient = v;
   if ($value$plusargs("double=%d", v)) opt_double = v;
   if ($value$plusargs("buffer=%d", v)) opt_buffer = v;
   if ($value$plusargs("sync=%d", v))   opt_sync = v;
   if ($value$plusargs("zoom=%d", v))   opt_zoom = v;
   if ($test$plusargs("nohdmi")) hdmi_mode = -1;
   else if ($value$plusargs("hdmi=%d", v)) hdmi_mode = (v == 576) ? 1 : 0;
   asc_mode = (hdmi_mode == 1) ? 1 : 0;
   opt_portrait = (opt_orient != 0);
end
wire [47:0] iwin48;                                // the input window of ascal (main.vhd)
wire        lynx_frame;                            // the Lynx wrote the last pixel of a frame
wire        hdmi_vs_core;                          // the HDMI vsync in the core clock domain

// P4 step 2: the default Sticks and Keys lists (keyboard.vhd): Fire A, B2 B, B3 Option 1,
// Select Option 2, Start Pause; keys A X, B Z, Option 1 1, Option 2 2, Pause Return
localparam logic [14:0] KT_BTN_DEFAULT = {3'd4, 3'd3, 3'd2, 3'd1, 3'd0};
localparam logic [19:0] KT_KEY_DEFAULT = {4'd12, 4'd10, 4'd9, 4'd0, 4'd1};

main dut (
   .clk_main_i(clk_main),
   .rst_main_i(rst_main),
   .reset_soft_i(reset_soft),
   .reset_hard_i(reset_hard),
   .pause_i(1'b0),
   .video_retro15khz_i(1'b0),
   .orientation_i(opt_orient),
   .double_size_i(opt_double),
   .flickerblend_i(2'b00),
   .buffer_video_i(opt_buffer),
   .sync60_i(opt_sync),
   .fps_overlay_i(1'b0),
   .turbo_i(1'b0),
   .ff_speed_i(2'b00),
   .ff_sound_i(1'b1),
   .pause_in_menu_i(1'b1),
   .kb_key_num_i(kb_key_num),
   .kb_key_pressed_n_i(kb_key_pressed_n),
   .pad_1_i(9'd0), .pad_2_i(9'd0),                    // P4 step 2: no stick, the default lists
   .btn_map_i(KT_BTN_DEFAULT), .key_map_i(KT_KEY_DEFAULT),
   .pad_test_on_i(1'b0), .pad_keys_o(),                 // P4B, second build: no test screen
   .joy_1_up_n_o(joy_out[0]), .joy_1_down_n_o(joy_out[1]), .joy_1_left_n_o(joy_out[2]), .joy_1_right_n_o(joy_out[3]), .joy_1_fire_n_o(joy_out[4]),
   .joy_2_up_n_o(joy_out[5]), .joy_2_down_n_o(joy_out[6]), .joy_2_left_n_o(joy_out[7]), .joy_2_right_n_o(joy_out[8]), .joy_2_fire_n_o(joy_out[9]),
   .video_ce_o(video_ce),
   .video_ce_ovl_o(video_ce_ovl),
   .video_red_o(video_r),
   .video_green_o(video_g),
   .video_blue_o(video_b),
   .video_vs_o(video_vs),
   .video_hs_o(video_hs),
   .video_hblank_o(video_hblank),
   .video_vblank_o(video_vblank),
   .hdmi_vs_i(hdmi_vs_core),
   .video_iwin_o(iwin48),
   .video_lynx_frame_o(lynx_frame),
   .audio_left_o(audio_l),
   .audio_right_o(audio_r),
   .audio_volume_i(volume),
   .audio_stereo_mix_i(2'b00),
   .drive_led_o(drive_led),
   .drive_led_col_o(drive_led_col),
   .cart_download_i(cart_download),
   .ioctl_wr_i(ioctl_wr),
   .ioctl_addr_i(ioctl_addr),
   .ioctl_dout_i(ioctl_dout),
   .bios_wr_i(bios_wr),
   .bios_addr_i(bios_addr),
   .bios_data_i(bios_data),
   .ss_save_i(ss_save),
   .ss_load_i(ss_load),
   .ss_slot_i(ss_slot),
   .ss_loaded_o(ss_loaded),
   .ss_addr_o(ss_addr),
   .ss_din_o(ss_din),
   .ss_dout_i(ss_dout),
   .ss_rnw_o(ss_rnw),
   .ss_req_o(ss_req),
   .ss_be_o(ss_be),
   .ss_ack_i(ss_ack)
);

// ------------------------------------------------------------------ the loader, QNICE side
logic        q_sel_cart = 0, q_sel_boot = 0, q_sel_ss = 0;
logic [27:0] q_addr = '0;
logic [15:0] q_wdata = '0;
logic        q_ce = 0, q_we = 0;
wire  [15:0] q_rdata_ld, q_rdata_ss;
wire         q_wait_ld;
wire  [15:0] q_rdata = q_sel_ss ? q_rdata_ss : q_rdata_ld;
wire         q_wait  = q_sel_ss ? 1'b0 : q_wait_ld;
wire         q_game_rst, q_game_we;
wire  [7:0]  q_game_data;

lynx_loader loader (
   .qnice_clk_i(qnice_clk),
   .qnice_rst_i(qnice_rst),
   .qnice_sel_cart_i(q_sel_cart),
   .qnice_sel_boot_i(q_sel_boot),
   .qnice_addr_i(q_addr),
   .qnice_data_i(q_wdata),
   .qnice_ce_i(q_ce),
   .qnice_we_i(q_we),
   .qnice_data_o(q_rdata_ld),
   .qnice_wait_o(q_wait_ld),
   .main_clk_i(clk_main),
   .main_rst_i(rst_main),
   .main_cart_download_o(cart_download),
   .main_ioctl_wr_o(ioctl_wr),
   .main_ioctl_addr_o(ioctl_addr),
   .main_ioctl_dout_o(ioctl_dout),
   .main_bios_wr_o(bios_wr),
   .main_bios_addr_o(bios_addr),
   .main_bios_data_o(bios_data),
   // P4: the bytes of the cartridge for the game CRC of ss_file.vhd (tested in tb_m65ss.vhd)
   .qnice_game_rst_o(q_game_rst),
   .qnice_game_we_o(q_game_we),
   .qnice_game_data_o(q_game_data)
);

// QNICE bus model: an access starts at a rising edge, the device acts on the falling edge,
// and the CPU ends it at the first rising edge that sees wait low (as the QNICE CPU does).
// The selects are the decoded device id register M2M$RAMROM_DEV (mega65.vhd registers them on
// the falling edge): they change on the falling edge of a write state, followed by the
// cs_fetch cycle of the next instruction.
localparam int DEV_CART = 0, DEV_BOOT = 1, DEV_SS = 2;
task automatic q_access(input int dev, input logic [27:0] addr, input logic we,
                        input logic [15:0] wdata, output logic [15:0] rdata);
   if (q_sel_cart != (dev == DEV_CART) || q_sel_boot != (dev == DEV_BOOT) || q_sel_ss != (dev == DEV_SS)) begin
      @(negedge qnice_clk);
      q_sel_cart <= (dev == DEV_CART);
      q_sel_boot <= (dev == DEV_BOOT);
      q_sel_ss   <= (dev == DEV_SS);
      @(posedge qnice_clk);
   end
   @(posedge qnice_clk);
   q_addr  <= addr;
   q_we    <= we;
   q_wdata <= wdata;
   q_ce    <= 1;
   do @(posedge qnice_clk); while (q_wait);
   rdata = q_rdata;
   q_ce  <= 0;
   q_we  <= 0;
endtask

task automatic csr_write(input int dev, input logic [11:0] reg_, input logic [15:0] v);
   logic [15:0] dummy;
   q_access(dev, {16'hFFFF, reg_}, 1, v, dummy);
endtask

task automatic csr_read(input int dev, input logic [11:0] reg_, output logic [15:0] v);
   q_access(dev, {16'hFFFF, reg_}, 0, 16'h0, v);
endtask

// ------------------------------------------------------------------ M2M keyboard scan model
always @(posedge clk_main) begin
   static int hold = 0;
   if (hold == 15) begin
      hold = 0;
      kb_key_num <= (kb_key_num == 79) ? 0 : kb_key_num + 1;
   end else hold++;
end

// ------------------------------------------------------------------ video capture
string prefix = "lynx";
int    frame_every = 4;
int    frame_idx = 0, dumped = 0;
int    x = 0, y = 0, last_w = -1;
bit    in_frame = 0, dumping = 0, prev_vbl = 1, prev_hbl = 1;
int    fd;
int    colors[int];
byte unsigned frame_buf[$];
logic [23:0] cur[240][320], last[240][320];     // the frame being drawn, the last complete one
int    last_h = 0, last_frame_w = 0;
int unsigned cur_sig = 0, last_sig = 0;         // a signature of each frame and how many complete
int    same_frames = 0;                         // frames in a row had the same one

always @(posedge clk_main) begin
   if (video_ce) begin
      if (video_vblank && !prev_vbl && in_frame) begin
         if (y > 0 && last_w > 0) begin
            last = cur;
            last_h = y;
            last_frame_w = last_w;
            same_frames = (cur_sig == last_sig) ? same_frames + 1 : 0;
            last_sig = cur_sig;
            canvas_frame_done();
            if (dumping) begin
               fd = $fopen($sformatf("%s_%03d.ppm", prefix, frame_idx), "wb");
               $fwrite(fd, "P6\n%0d %0d\n255\n", last_w, y);
               foreach (frame_buf[i]) $fwrite(fd, "%c", frame_buf[i]);
               $fclose(fd);
               $display("%0t ns: frame %0d dumped: %0d x %0d, %0d colors", $time, frame_idx, last_w, y,
                        colors.num());
               dumped++;
            end
         end
         in_frame = 0;
         frame_idx++;
      end
      if (!video_vblank && prev_vbl) begin
         in_frame = 1;
         cv_start_t.push_back($realtime);
         y = 0;
         x = 0;
         dumping = (frame_idx % frame_every == 0);
         cur_sig = 0;
         frame_buf.delete();
         colors.delete();
      end
      if (in_frame && !video_vblank) begin
         if (!video_hblank) begin
            if (y < 240 && x < 320) cur[y][x] = {video_r, video_g, video_b};
            cur_sig = cur_sig * 32'd16777619 ^ {8'(x), video_r, video_g, video_b};
            if (dumping) begin
               frame_buf.push_back(video_r);
               frame_buf.push_back(video_g);
               frame_buf.push_back(video_b);
               colors[{video_r, video_g, video_b}] = 1;
            end
            x++;
         end else if (!prev_hbl) begin
            last_w = x;
            x = 0;
            y++;
         end
      end
      prev_vbl = video_vblank;
      prev_hbl = video_hblank;
   end
end


// ------------------------------------------------------------------ HDMI: ascal and memory
logic hdmi_clk = 0, avl_clk = 0, asc_rstn = 0;
initial begin
   #1;
   if (hdmi_mode >= 0) begin
      fork
         forever #(hdmi_mode == 1 ? 18.5185 : 6.7340) hdmi_clk = ~hdmi_clk;   // 27 / 74.25 MHz
         forever #5 avl_clk = ~avl_clk;                                        // 100 MHz (hr_clk)
         begin #200; asc_rstn = 1; end
      join_none
   end
end
// ascal samples the core's video on the falling edge of clk_main (no race with the core's
// registers); stopped without HDMI
wire        asc_iclk = (hdmi_mode >= 0) ? ~clk_main : 1'b0;
wire  [7:0] h_r, h_g, h_b;
wire        h_hs, h_vs, h_de;
wire [48:0] h_orect;
wire  [7:0] avl_bc;
wire [48:0] asc_iwin = {opt_zoom, iwin48};          // no expressions on the ports of a VHDL instance
wire        asc_ide  = !(video_hblank || video_vblank);
wire [127:0] avl_wdata;
wire [18:0] avl_addr;
wire        avl_wr, avl_rd;
wire [15:0] avl_be;
logic [127:0] avl_rdata = '0;
logic       avl_rvalid = 0;

tb_ascal hdmi (
   .mode_i(asc_mode), .portrait_i(opt_portrait), .zoom_i(opt_zoom), .reset_na_i(asc_rstn),
   .i_clk(asc_iclk), .i_ce(video_ce), .i_r(video_r), .i_g(video_g), .i_b(video_b),
   .i_hs(video_hs), .i_vs(video_vs), .i_de(asc_ide), .iwin_i(asc_iwin),
   .o_clk(hdmi_clk), .o_r(h_r), .o_g(h_g), .o_b(h_b), .o_hs(h_hs), .o_vs(h_vs), .o_de(h_de),
   .orect_o(h_orect),
   .avl_clk(avl_clk), .avl_waitrequest(1'b0), .avl_readdata(avl_rdata), .avl_readdatavalid(avl_rvalid),
   .avl_burstcount(avl_bc), .avl_writedata(avl_wdata), .avl_address(avl_addr), .avl_write(avl_wr),
   .avl_read(avl_rd), .avl_byteenable(avl_be)
);

// the HyperRAM behind ascal: an Avalon memory with burst writes and reads, no wait states
logic [127:0] avl_mem[int];
int  avl_wr_left = 0, avl_wr_ptr = 0, avl_rd_q[$];
longint avl_bytes = 0;
always @(posedge avl_clk) begin
   avl_rvalid <= 0;
   if (avl_wr) begin
      logic [127:0] w;
      if (avl_wr_left == 0) begin avl_wr_ptr = avl_addr; avl_wr_left = avl_bc; end
      w = avl_mem.exists(avl_wr_ptr) ? avl_mem[avl_wr_ptr] : '0;
      for (int i = 0; i < 16; i++) if (avl_be[i]) w[8 * i +: 8] = avl_wdata[8 * i +: 8];
      avl_mem[avl_wr_ptr] = w;
      avl_wr_ptr++;
      avl_wr_left--;
      avl_bytes += 16;
   end
   if (avl_rd) for (int i = 0; i < avl_bc; i++) avl_rd_q.push_back(avl_addr + i);
   if (avl_rd_q.size() > 0) begin
      int a;
      a = avl_rd_q.pop_front();
      avl_rdata  <= avl_mem.exists(a) ? avl_mem[a] : '0;
      avl_rvalid <= 1;
      avl_bytes += 16;
   end
end

// the Lynx frame ends (the last pixel of a frame written into the framebuffer)
realtime lf_t[$];
always @(posedge clk_main) if (lynx_frame) lf_t.push_back($realtime);

// the HDMI vsync into the core clock (xpm_cdc_single in av_pipeline.vhd: 3 stages)
logic [2:0] hvs_sync = 3'b000;
always @(posedge clk_main) hvs_sync <= {hvs_sync[1:0], (hdmi_mode >= 0) ? h_vs : 1'b0};
assign hdmi_vs_core = hvs_sync[2];
realtime hvs_core_t[$];                            // ... its rising edges as the core sees them
logic    hvs_core_d = 0;
always @(posedge clk_main) begin
   hvs_core_d <= hdmi_vs_core;
   if (hdmi_vs_core && !hvs_core_d) hvs_core_t.push_back($realtime);
end

// ------------------------------------------------------------------ frame tags (frametag.c)
// a pixel of the frame tag cartridge: -1 black, -2 white (the marker), -3 another colour, else
// the frame number (10 bits)
function automatic int tag_of(logic [23:0] p);
   logic [3:0] r, g, b;
   r = p[23:20]; g = p[15:12]; b = p[7:4];
   if (p == 24'h000000) return -1;
   if (r == 4'hF && g == 4'hF && b == 4'hF) return -2;
   if (r[3] && g < 8 && p[19:16] == r && p[11:8] == g && p[3:0] == b) return {g[2:0], b, r[2:0]};
   return -3;
endfunction

bit  tags_on = 0;                                  // +tags: analyse the frame tags
int  st_skip = 2;                                  // frames after the first valid one not counted

// canvas (the core's output): one sample per Lynx line, away from the marker
// the statistics of the canvas (cv_*) and of HDMI (hs_*): frames analysed, torn, repeated,
// dropped Lynx frames, the first and last frame tag seen whole and when
int  cv_frames = 0, cv_tears = 0, cv_repeats = 0, cv_drops = 0, cv_first_tag = -1, cv_last_tag = -1;
realtime cv_t_first = 0, cv_t_last = 0;
int  hs_frames = 0, hs_tears = 0, hs_repeats = 0, hs_drops = 0, hs_first_tag = -1, hs_last_tag = -1;
realtime hs_t_first = 0, hs_t_last = 0;
int  cv_prev = -1, cv_seen_valid = 0;
int  cv_now_tag = -1, cv_now_count = 0;             // P3: the tag of the last canvas frame (-1: none
                                                    // or torn), canvas frames so far
realtime cv_start_t[$], hvs_t[$];
int  cv_tear_lines[$];

function automatic void canvas_frame_done();
   int t[102], n_distinct, first, change_at;
   bit ok;
   if (!tags_on) return;
   ok = 1; n_distinct = 0; first = -9; change_at = -1;
   for (int l = 0; l < 102; l++) begin
      int row, col;
      case (opt_orient)
         2'd0:    if (opt_double) begin row = 18 + 2 * l; col = 300; end else begin row = 69 + l; col = 230; end
         2'd1:    begin row = 190; col = 109 + 101 - l; end
         default: begin row = 49;  col = 109 + l; end
      endcase
      t[l] = tag_of(last[row][col]);
      if (t[l] < 0) ok = 0;
      if (l == 0) first = t[l];
      else if (t[l] != t[l - 1]) begin n_distinct++; if (change_at < 0) change_at = l; end
   end
   cv_now_tag = (ok && n_distinct == 0) ? first : -1;
   cv_now_count++;
   if (!ok) begin cv_prev = -1; return; end
   cv_seen_valid++;
   if (cv_seen_valid <= st_skip) begin cv_prev = (n_distinct == 0) ? first : -1; return; end
   cv_frames++;
   if (cv_first_tag < 0) begin cv_first_tag = first; cv_t_first = $realtime; end
   if (n_distinct > 0) begin
      cv_tears++;
      cv_tear_lines.push_back(change_at);
      cv_prev = -1;
   end else begin
      if (cv_prev >= 0) begin
         int d;
         d = (first - cv_prev) & 1023;
         if (d == 0) cv_repeats++;
         else if (d > 1) cv_drops += d - 1;
      end
      cv_prev = first;
      cv_last_tag = first; cv_t_last = $realtime;
   end
endfunction

// HDMI (ascal's output): the whole frame
bit [23:0] hfb[1280 * 720];
int  hx = 0, hy = 0, hdmi_frames = 0;
bit  h_de_d = 0, h_vs_d = 0;
int  h_prev = -1, h_seen_valid = 0, rect_bad = 0, rect_checked = 0, marker_bad = 0;
int  exp_x0, exp_y0, exp_w, exp_h;                 // the expected picture (independent of lynx_hdmi_fit.vhd)

function automatic void expected_rect();
   // landscape: 720p 1120 x 714 at (80, 3) (7x), 576p 4:3 720 x 490 at (0, 43);
   // portrait:  720p 459 x 720 at (410, 0),     576p 4:3 344 x 576 at (188, 0)
   if (asc_mode == 0) begin
      if (!opt_portrait) begin exp_x0 = 80;  exp_y0 = 3; exp_w = 1120; exp_h = 714; end
      else               begin exp_x0 = 410; exp_y0 = 0; exp_w = 459;  exp_h = 720; end
   end else begin
      if (!opt_portrait) begin exp_x0 = 0;   exp_y0 = 43; exp_w = 720; exp_h = 490; end
      else               begin exp_x0 = 188; exp_y0 = 0;  exp_w = 344; exp_h = 576; end
   end
endfunction

function automatic void hdmi_frame_done(int lines);
   int HH, VV, bx0, bx1, by0, by1, wx0, wx1, wy0, wy1, n_tags, tg;
   int distinct[int];
   bit any_invalid;
   HH = (asc_mode == 0) ? 1280 : 720; VV = (asc_mode == 0) ? 720 : 576;
   hdmi_frames++;
   if (!tags_on || lines != VV) return;
   bx0 = HH; bx1 = -1; by0 = VV; by1 = -1; wx0 = HH; wx1 = -1; wy0 = VV; wy1 = -1;
   any_invalid = 0;
   for (int yy = 0; yy < VV; yy++)
      for (int xx = 0; xx < HH; xx++) begin
         int t;
         t = tag_of(hfb[yy * HH + xx]);
         if (t == -1) continue;
         if (xx < bx0) bx0 = xx; if (xx > bx1) bx1 = xx; if (yy < by0) by0 = yy; if (yy > by1) by1 = yy;
         if (t == -2) begin
            if (xx < wx0) wx0 = xx; if (xx > wx1) wx1 = xx; if (yy < wy0) wy0 = yy; if (yy > wy1) wy1 = yy;
         end else if (t == -3) any_invalid = 1;
         else if ((xx & 7) == 0) distinct[t] = 1;
      end
   n_tags = distinct.num();
   if (n_tags == 0 || any_invalid) begin h_prev = -1; return; end
   h_seen_valid++;
   if (h_seen_valid <= st_skip) begin
      if (n_tags == 1) void'(distinct.first(h_prev)); else h_prev = -1;
      return;
   end
   // the picture: size, position, orientation (the marker in its corner)
   if (opt_zoom) begin
      bit bad, mbad;
      int sx, sy;
      rect_checked++;
      bad = (bx0 != exp_x0 || by0 != exp_y0 || bx1 - bx0 + 1 != exp_w || by1 - by0 + 1 != exp_h);
      // the marker: Horz top-left, Vert (90 degrees clockwise) top-right, Vert180 bottom-left;
      // its size: 40 x 24 Lynx pixels (landscape), 24 x 40 (portrait), scaled
      case (opt_orient)
         2'd0:    mbad = (wx0 != exp_x0 || wy0 != exp_y0 ||
                          wx1 - wx0 + 1 < exp_w * 40 / 160 - 2 || wx1 - wx0 + 1 > exp_w * 40 / 160 + 2 ||
                          wy1 - wy0 + 1 < exp_h * 24 / 102 - 2 || wy1 - wy0 + 1 > exp_h * 24 / 102 + 2);
         2'd1:    mbad = (wx1 != exp_x0 + exp_w - 1 || wy0 != exp_y0 ||
                          wx1 - wx0 + 1 < exp_w * 24 / 102 - 2 || wx1 - wx0 + 1 > exp_w * 24 / 102 + 2 ||
                          wy1 - wy0 + 1 < exp_h * 40 / 160 - 2 || wy1 - wy0 + 1 > exp_h * 40 / 160 + 2);
         default: mbad = (wx0 != exp_x0 || wy1 != exp_y0 + exp_h - 1 ||
                          wx1 - wx0 + 1 < exp_w * 24 / 102 - 2 || wx1 - wx0 + 1 > exp_w * 24 / 102 + 2 ||
                          wy1 - wy0 + 1 < exp_h * 40 / 160 - 2 || wy1 - wy0 + 1 > exp_h * 40 / 160 + 2);
      endcase
      if (bad || mbad || rect_checked == 1) begin
         string e1, e2;
         e1 = ""; e2 = "";
         if (bad) e1 = $sformatf(" EXPECTED %0d x %0d at (%0d, %0d)", exp_w, exp_h, exp_x0, exp_y0);
         if (mbad) e2 = " MARKER WRONG";
         $display("%0t ns: HDMI frame %0d: picture %0d x %0d at (%0d, %0d)%s, marker %0d x %0d at (%0d, %0d)%s",
                  $time, hdmi_frames, bx1 - bx0 + 1, by1 - by0 + 1, bx0, by0, e1,
                  wx1 - wx0 + 1, wy1 - wy0 + 1, wx0, wy0, e2);
      end
      if (bad) rect_bad++;
      if (mbad) marker_bad++;
   end
   hs_frames++;
   void'(distinct.first(tg));
   if (hs_first_tag < 0) begin hs_first_tag = tg; hs_t_first = $realtime; end
   if (n_tags > 1) begin
      hs_tears++;
      h_prev = -1;
   end else begin
      if (h_prev >= 0) begin
         int d;
         d = (tg - h_prev) & 1023;
         if (d == 0) hs_repeats++;
         else if (d > 1) hs_drops += d - 1;
      end
      h_prev = tg;
      hs_last_tag = tg; hs_t_last = $realtime;
   end
endfunction

always @(posedge hdmi_clk) begin
   if (h_vs && !h_vs_d) begin
      hvs_t.push_back($realtime);
      if (hy > 0) hdmi_frame_done(hy);
      hy = 0;
      hx = 0;
   end
   if (h_de) begin
      if (hy < 720 && hx < 1280) hfb[hy * ((asc_mode == 0) ? 1280 : 720) + hx] = {h_r, h_g, h_b};
      hx++;
   end
   if (!h_de && h_de_d) begin hy++; hx = 0; end
   h_de_d = h_de;
   h_vs_d = h_vs;
end

// the phase: canvas frame start (its first active line) to the next HDMI vsync, in canvas lines
function automatic void phase_report(output real pmin, output real pmax, output int n);
   int j;
   pmin = 1e9; pmax = -1e9; n = 0; j = 0;
   foreach (cv_start_t[i]) begin
      if (cv_start_t[i] < cv_t_first) continue;
      while (j < hvs_t.size() && hvs_t[j] < cv_start_t[i]) j++;
      if (j >= hvs_t.size()) break;
      begin
         real p;
         p = (hvs_t[j] - cv_start_t[i]) / (4064.0 * 15.584);
         if (p < pmin) pmin = p;
         if (p > pmax) pmax = p;
         n++;
      end
   end
endfunction

// ------------------------------------------------------------------ keys (+keys)
// a second keyboard.vhd, pressed key by key: every MEGA65 key alone, then each bit of the virtual
// pads of both ports (P4 step 2, padkit); first with the default Sticks and Keys lists,
// then with a remap of every key and every stick button
int   kt_num = 0;
logic kt_pressed_n = 1;
logic [8:0]  kt_pad1 = 0, kt_pad2 = 0;
logic [14:0] kt_btn;
logic [19:0] kt_key;
wire  [9:0] kt_joy;
keyboard kt (
   .clk_main_i(clk_main), .key_num_i(kt_num), .key_pressed_n_i(kt_pressed_n),
   .pad_1_i(kt_pad1), .pad_2_i(kt_pad2), .btn_map_i(kt_btn), .key_map_i(kt_key),
   .test_on_i(1'b0), .keys_o(),        // P4C: the ports of M3 (no test screen; tb_m65pad checks them)
   .joy_o(kt_joy)
);
int key_errors = 0;
// joystick_0 bits: 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 Option 1, 7 Option 2, 8 Pause, 9 fast-forward
// the lists of keyboard.vhd: stick buttons Fire, B2, B3, Select, Start -> 0 A .. 4 Pause, 5 nothing;
// Lynx buttons A, B, Option 1, Option 2, Pause -> key 0..12 of Z X C V A S D Q W 1 2 Space Return
int key_codes[13] = '{12, 23, 20, 31, 10, 13, 18, 62, 9, 56, 59, 60, 1};
string key_names[13] = '{"Z", "X", "C", "V", "A", "S", "D", "Q", "W", "1", "2", "Space", "Return"};
task automatic key_pass(input int btn_of[5], input int key_of[5], input string what);
   int expect_bit[int];
   string names[int];
   for (int i = 0; i < 5; i++) kt_btn[3*i +: 3] = 3'(btn_of[i]);
   for (int b = 0; b < 5; b++) kt_key[4*b +: 4] = 4'(key_of[b]);
   expect_bit[2]  = 0; names[2]  = "Cursor right";
   expect_bit[74] = 1; names[74] = "Cursor left";
   expect_bit[7]  = 2; names[7]  = "Cursor down";
   expect_bit[73] = 3; names[73] = "Cursor up";
   expect_bit[65] = 9; names[65] = "Tab";
   for (int b = 0; b < 5; b++) begin
      expect_bit[key_codes[key_of[b]]] = 4 + b; names[key_codes[key_of[b]]] = key_names[key_of[b]];
   end
   for (int k = 0; k < 80; k++) begin
      logic [9:0] want;
      want = expect_bit.exists(k) ? 10'(1) << expect_bit[k] : 10'd0;
      @(negedge clk_main); kt_num = k; kt_pressed_n = 0;
      repeat (3) @(negedge clk_main);
      if (kt_joy !== want) begin
         string nm;
         nm = "";
         if (names.exists(k)) nm = {" (", names[k], ")"};
         $display("tb_lynx: ERROR %s: key %0d%s: joy %010b, expected %010b", what, k, nm, kt_joy, want);
         key_errors++;
      end else if (want != 0)
         $display("keys (%s): %-12s (key %2d) -> joystick bit %0d", what, names[k], k, expect_bit[k]);
      kt_pressed_n = 1;
      repeat (3) @(negedge clk_main);
      if (kt_joy !== 10'd0) begin $display("tb_lynx: ERROR %s: key %0d stays pressed", what, k); key_errors++; end
   end
   // the pads: each bit alone on port 1, then on port 2 (PAD_* of pad_pkg.vhd: 0 up, 1 down,
   // 2 left, 3 right, 4 Fire, 5 B2, 6 B3, 7 Select, 8 Start)
   for (int port = 1; port <= 2; port++)
      for (int bit_ = 0; bit_ < 9; bit_++) begin
         logic [9:0] want;
         case (bit_)
            0: want = 10'b0000001000;
            1: want = 10'b0000000100;
            2: want = 10'b0000000010;
            3: want = 10'b0000000001;
            default: want = (btn_of[bit_ - 4] <= 4) ? 10'(1) << (4 + btn_of[bit_ - 4]) : 10'd0;
         endcase
         @(negedge clk_main);
         if (port == 1) kt_pad1 = 9'(1) << bit_; else kt_pad2 = 9'(1) << bit_;
         repeat (3) @(negedge clk_main);
         if (kt_joy !== want) begin
            $display("tb_lynx: ERROR %s: port %0d pad bit %0d: joy %010b, expected %010b", what, port, bit_, kt_joy, want);
            key_errors++;
         end
         kt_pad1 = 0; kt_pad2 = 0;
         repeat (3) @(negedge clk_main);
         if (kt_joy !== 10'd0) begin $display("tb_lynx: ERROR %s: pad bit %0d stays pressed", what, bit_); key_errors++; end
      end
   // both ports at once: they add up (port 1 Fire, port 2 Start)
   @(negedge clk_main); kt_pad1 = 9'b000010000; kt_pad2 = 9'b100000000; repeat (3) @(negedge clk_main);
   begin
      logic [9:0] want;
      want = 10'd0;
      if (btn_of[0] <= 4) want |= 10'(1) << (4 + btn_of[0]);
      if (btn_of[4] <= 4) want |= 10'(1) << (4 + btn_of[4]);
      if (kt_joy !== want) begin
         $display("tb_lynx: ERROR %s: both ports: joy %010b, expected %010b", what, kt_joy, want);
         key_errors++;
      end
   end
   kt_pad1 = 0; kt_pad2 = 0; repeat (3) @(negedge clk_main);
endtask
task automatic key_test();
   // the default Sticks and Keys lists = the keys of P1 - P4 step 1 (X A, Z B, 1, 2, Return Pause)
   key_pass('{0, 1, 2, 3, 4}, '{1, 0, 9, 10, 12}, "defaults");
   // a remap: Fire Pause, B2 nothing, B3 A, Select B, Start Option 1; keys Space, Q, C, W, S
   key_pass('{4, 5, 0, 1, 2}, '{11, 7, 2, 8, 5}, "remap");
   // the defaults again for the rest of the run
   kt_btn = KT_BTN_DEFAULT; kt_key = KT_KEY_DEFAULT;
   $display("keys: 80 keys one by one and 9 pad bits per port, defaults and a remap: %0d errors", key_errors);
endtask

// ------------------------------------------------------------------ checks of the core side
byte unsigned file_data[$];
int  errors = 0;
bit  check_ioctl = 0, expect_zero = 0;
int  ioctl_words = 0, ioctl_bad = 0, bios_writes = 0;
byte unsigned boot_data[$];

// every word that the loader writes: the word of the file (or 0 during an eject)
always @(posedge clk_main) begin
   if (ioctl_wr) begin
      logic [15:0] want;
      int a;
      a = ioctl_addr;
      if (expect_zero) want = 16'h0000;
      else want = {(a + 1 < file_data.size()) ? 8'(file_data[a + 1]) : 8'h00,
                   (a < file_data.size()) ? 8'(file_data[a]) : 8'h00};
      ioctl_words++;
      if (!cart_download) begin
         if (ioctl_bad < 10) $display("tb_lynx: ERROR ioctl write at %05x outside of a download", a);
         ioctl_bad++;
      end else if (check_ioctl && (ioctl_dout !== want || a[0] !== 1'b0)) begin
         if (ioctl_bad < 10) $display("tb_lynx: ERROR ioctl %05x = %04x, expected %04x", a, ioctl_dout, want);
         ioctl_bad++;
      end
   end
   if (bios_wr) begin
      if (bios_addr >= boot_data.size() || bios_data !== 8'(boot_data[bios_addr])) begin
         if (ioctl_bad < 10) $display("tb_lynx: ERROR boot ROM byte %03x = %02x", bios_addr, bios_data);
         ioctl_bad++;
      end
      bios_writes++;
   end
end

// the audio output: its range in the last 20 ms
int audio_min = 0, audio_max = 0;
bit audio_window = 0;
always @(posedge clk_main) begin
   if (audio_window) begin
      if (audio_l < audio_min) audio_min = audio_l;
      if (audio_l > audio_max) audio_max = audio_l;
   end
end

initial $timeformat(-9, 0, "", 0);                   // %t in ns

// ------------------------------------------------------------------ test sequence
task automatic read_file(input string name, ref byte unsigned data[$]);
   int f, c;
   data.delete();
   f = $fopen(name, "rb");
   if (f == 0) begin $display("tb_lynx: ERROR cannot open %s", name); $finish; end
   c = $fgetc(f);
   while (c >= 0) begin
      logic [7:0] b8;                                  // byte'(c) gives 0 in xsim 2025.2
      b8 = c[7:0];
      data.push_back(b8);
      c = $fgetc(f);
   end
   $fclose(f);
endtask

// the CSR handshake of a manual load (HANDLE_CRTROM_M): size, status OK, poll the parser;
// returns -1 when ready, otherwise the error code (and checks its text)
task automatic csr_finish(input int size, input string want_text, output int code);
   logic [15:0] v;
   string       text;
   int          polls;
   csr_write(DEV_CART, 12'h001, size[15:0]);
   csr_write(DEV_CART, 12'h002, size[31:16]);
   csr_write(DEV_CART, 12'h000, 16'h0003);
   polls = 0;
   do begin
      csr_read(DEV_CART, 12'h010, v);
      polls++;
   end while (v != 16'h0002 && v != 16'h0003 && polls < 2000000);
   if (v == 16'h0002) code = -1;
   else if (v == 16'h0003) begin
      csr_read(DEV_CART, 12'h011, v);
      code = v;
      text = "";
      for (int i = 0; i < 40; i++) begin
         csr_read(DEV_CART, 12'h100 + 12'(i), v);
         if (v == 0) break;
         text = {text, string'(8'(v))};
      end
      $display("%0t ns: parse error %0d: \"%s\"", $time, code, text);
      if (want_text != "" && text.substr(0, want_text.len() - 1) != want_text) begin
         $display("tb_lynx: ERROR error text \"%s\", expected \"%s...\"", text, want_text);
         errors++;
      end
   end else begin
      $display("tb_lynx: ERROR the parser does not answer (PARSEST %0d)", v);
      errors++;
      code = -2;
   end
endtask

// eject (CRTROM_M_UNLD): status idle, then the parser must become idle
task automatic eject(input int max_polls);
   logic [15:0] v;
   int polls;
   realtime t0;
   t0 = $realtime;
   csr_write(DEV_CART, 12'h000, 16'h0000);
   polls = 0;
   do begin
      csr_read(DEV_CART, 12'h010, v);
      polls++;
   end while (v != 16'h0000 && polls < max_polls);
   if (v != 16'h0000) begin
      $display("tb_lynx: ERROR eject: the parser is not idle after %0d polls", polls);
      errors++;
   end else
      $display("%0t ns: eject done in %.3f ms", $time, ($realtime - t0) / 1e6);
endtask


// ------------------------------------------------------------------ P2: tag summary, rejected file
string cart_file;
// frames per second of the canvas (which = 0: its frame starts) or of HDMI (1: its vsyncs) since t0
// (a queue argument crashes xelab 2025.2)
function automatic real rate_of(input int which, input realtime t0);
   int n, sz;
   realtime a, b, v;
   n = 0; a = 0; b = 0;
   sz = (which == 0) ? cv_start_t.size() : hvs_t.size();
   for (int i = 0; i < sz; i++) begin
      v = (which == 0) ? cv_start_t[i] : hvs_t[i];
      if (v >= t0) begin
         if (n == 0) a = v;
         b = v;
         n++;
      end
   end
   return (n > 1) ? (n - 1) / ((b - a) * 1e-9) : 0.0;
endfunction

// the Lynx frames since the first tagged canvas frame: their period, and the phase of each frame
// end to the next HDMI vsync, and its step from one frame to the next (modulo the HDMI period).
// A Lynx running free has its own period, so the phase moves by the same step every frame
// (59.90 Hz games at 64.1667 MHz: 60.056 Hz, 15.5 us per frame against 60 Hz; 50.13 Hz games
// against 50 Hz: 104 us): +expect_free wants that, at least 8 frames, steps within 5 us of each
// other (the display DMA moves the frame end by about 1 us) and at least 1 us. Locked
// (+expect_locked): the step changes (the Lynx waits for canvas line 241, or 121 unbuffered, and
// the genlock places each canvas frame by whole lines: its start
// stays within a window of 2 canvas lines before the vsync, 98.16 .. 100.16 lines at 720p) and the
// phase stays within 2.5 canvas lines (158 us). The line model of lynx_core.sv
// (CORE/sim/lockmodel.py, 80 random phases) gives at most 1.90 lines (120 us) over 11 locked frames,
// 720p or 576p, buffered or not; a free 59.90 Hz game spreads 155 us over 11 frames, so the earlier
// limit of 95 us (1.5 lines) failed correct locks and a spread limit alone cannot tell the two
// apart in a run this short: the uniform step can.
task automatic lynx_timing();
   int n, j, nd;
   realtime a, b;
   real ph, pmin, pmax, per, prev, d, dmin, dmax, dsum, hper;
   bit uniform, locked, free_run;
   n = 0; j = 0; a = 0; b = 0; pmin = 1e12; pmax = -1e12; nd = 0; dmin = 1e12; dmax = -1e12; dsum = 0;
   prev = 0;
   // the HDMI period, from the second vsync on (the first one comes early: ascal's first frame
   // starts at its reset, 16.197 ms before the second vsync at 720p)
   hper = (hvs_t.size() > 2) ? (hvs_t[hvs_t.size() - 1] - hvs_t[1]) / (hvs_t.size() - 2) / 1000.0 : 0.0;
   foreach (lf_t[i]) begin
      if (lf_t[i] < cv_t_first) continue;
      if (n == 0) a = lf_t[i];
      b = lf_t[i];
      n++;
      while (j < hvs_t.size() && hvs_t[j] < lf_t[i]) j++;
      if (j < hvs_t.size()) begin
         ph = (hvs_t[j] - lf_t[i]) / 1000.0;
         if (ph < pmin) pmin = ph;
         if (ph > pmax) pmax = ph;
         if ($test$plusargs("timing_log"))
            $display("timing: Lynx frame %0d ends at %.3f ms, %.1f us before the next HDMI vsync, %.1f us after the last frame end",
                     n, lf_t[i] / 1e6, ph, (n > 1) ? (lf_t[i] - lf_t[i - 1]) / 1000.0 : 0.0);
         if (n > 1 && hper > 0) begin
            d = ph - prev;
            while (d > hper / 2) d -= hper;
            while (d <= -hper / 2) d += hper;
            if (d < dmin) dmin = d;
            if (d > dmax) dmax = d;
            dsum += d;
            nd++;
         end
         prev = ph;
      end
   end
   per = (n > 1) ? (b - a) / (n - 1) / 1e6 : 0.0;
   uniform  = (nd > 0) && (dmax - dmin <= 5.0);
   free_run = (n >= 8) && uniform && (dsum / nd >= 1.0 || dsum / nd <= -1.0);
   locked   = (n >= 8) && !free_run && (pmax - pmin <= 158.0);
   if (hdmi_mode >= 0)
      $display("Lynx: %0d frames, period %.4f ms (%.3f Hz), frame end to the next HDMI vsync %.1f .. %.1f us (spread %.1f us), step %.1f .. %.1f us: %s",
               n, per, (per > 0) ? 1000.0 / per : 0.0, pmin, pmax, pmax - pmin, dmin, dmax,
               free_run ? "free" : locked ? "locked" : "neither");
   else
      $display("Lynx: %0d frames, period %.4f ms (%.3f Hz)", n, per, (per > 0) ? 1000.0 / per : 0.0);
   if ($test$plusargs("expect_locked") && !locked) begin
      $display("tb_lynx: ERROR the Lynx is not locked to the HDMI frame"); errors++;
   end
   if ($test$plusargs("expect_free") && !free_run) begin
      $display("tb_lynx: ERROR the Lynx was expected to run free"); errors++;
   end
endtask

task automatic tag_summary();
   real pmin, pmax, lynx_hz, cv_hz, h_hz, h_lynx_hz;
   int  np;
   if ($test$plusargs("timing_log")) begin
      foreach (cv_start_t[i]) if (i > 0 && i < 40)
         $display("timing: canvas frame %0d starts at %.3f ms, %.2f lines", i, cv_start_t[i] / 1e6,
                  (cv_start_t[i] - cv_start_t[i - 1]) / (4064.0 * 15.584));
      foreach (hvs_t[i]) if (i < 40)
         $display("timing: HDMI vsync %0d at %.3f ms", i, hvs_t[i] / 1e6);
      foreach (hvs_core_t[i]) if (i < 40)
         $display("timing: HDMI vsync in the core %0d at %.3f ms", i, hvs_core_t[i] / 1e6);
   end
   phase_report(pmin, pmax, np);
   lynx_hz   = (cv_t_last > cv_t_first) ? ((cv_last_tag - cv_first_tag) & 1023) / ((cv_t_last - cv_t_first) * 1e-9) : 0.0;
   h_lynx_hz = (hs_t_last > hs_t_first) ? ((hs_last_tag - hs_first_tag) & 1023) / ((hs_t_last - hs_t_first) * 1e-9) : 0.0;
   cv_hz = rate_of(0, cv_t_first);
   h_hz  = rate_of(1, cv_t_first);
   $display("canvas: %0d frames with tags (after %0d): %0d torn, %0d repeated, %0d dropped; Lynx %.3f Hz, canvas %.3f Hz",
            cv_frames, st_skip, cv_tears, cv_repeats, cv_drops, lynx_hz, cv_hz);
   if (cv_tears > 0) begin
      string l;
      l = "";
      foreach (cv_tear_lines[i]) if (i < 12) l = {l, $sformatf(" %0d", cv_tear_lines[i])};
      $display("canvas: the torn frames change Lynx frame at Lynx line:%s", l);
   end
   if (hdmi_mode >= 0) begin
      $display("HDMI %s: %0d frames with tags: %0d torn, %0d repeated, %0d dropped; Lynx frames %.3f Hz on HDMI, HDMI %.3f Hz",
               asc_mode == 0 ? "720p 60 Hz" : "576p 50 Hz", hs_frames, hs_tears, hs_repeats, hs_drops, h_lynx_hz, h_hz);
      $display("HDMI picture: %0d frames checked, %0d with a wrong rectangle, %0d with a wrong marker (expected %0d x %0d at (%0d, %0d)%s)",
               rect_checked, rect_bad, marker_bad, exp_w, exp_h, exp_x0, exp_y0, opt_zoom ? "" : ", not checked: Zoom-in off");
      $display("phase: canvas frame start to the next HDMI vsync %.2f .. %.2f canvas lines over %0d frames",
               pmin, pmax, np);
      $display("ascal memory traffic: %.1f MB/s", avl_bytes / ($realtime * 1e-9) / 1e6);
   end
   lynx_timing();
   // the statistics need 5 counted frames: the first 3 canvas frames carry no tags yet (the
   // program starts, and buffer video shows a Lynx frame one frame later), 2 more are skipped
   if (cv_frames < 5) begin
      $display("tb_lynx: ERROR fewer than 5 canvas frames with tags (+tags needs run_ms >= 170 at a 60 Hz canvas, 200 at 50 Hz)");
      errors++;
   end
   if (hdmi_mode >= 0 && hs_frames < 5) begin $display("tb_lynx: ERROR fewer than 5 HDMI frames with tags"); errors++; end
   if (rect_bad || marker_bad) begin $display("tb_lynx: ERROR the HDMI picture is wrong"); errors++; end
   if ($test$plusargs("expect_smooth")) begin
      if (cv_tears || cv_repeats || cv_drops || hs_tears || hs_repeats || hs_drops) begin
         $display("tb_lynx: ERROR expected every Lynx frame exactly once, untorn"); errors++;
      end
      // genlocked, the canvas frame starts within a window of 2 lines (98.16 .. 100.16 lines
      // before the vsync at 720p: the vsync's place in its line and the measured period of 263
      // or 264 lines); 2.05 leaves room for the 3-flip-flop synchronizer. Free-running it drifts
      // 3.16 lines a frame at 720p, 56 at 576p.
      if (hdmi_mode >= 0 && (np < 5 || pmax - pmin > 2.05)) begin
         $display("tb_lynx: ERROR the canvas is not locked to the HDMI vsync"); errors++;
      end
   end
   if ($test$plusargs("expect_lockin")) begin
      // P3: a Lynx frame that ends past the release line is held until the release line of the
      // next canvas frame: one repeated frame, then every frame once, nothing torn or dropped
      if (cv_tears || cv_drops || hs_tears || hs_drops || cv_repeats > 1 || hs_repeats > 1) begin
         $display("tb_lynx: ERROR expected at most one repeated frame (the lock-in), nothing torn or dropped"); errors++;
      end
      if (hdmi_mode >= 0 && (np < 5 || pmax - pmin > 2.05)) begin
         $display("tb_lynx: ERROR the canvas is not locked to the HDMI vsync"); errors++;
      end
   end
   if ($test$plusargs("expect_tears") && cv_tears == 0) begin
      $display("tb_lynx: ERROR expected torn canvas frames"); errors++;
   end
   if ($test$plusargs("expect_drops") && (cv_drops == 0 || cv_tears || hs_tears)) begin
      $display("tb_lynx: ERROR expected dropped frames and no tears"); errors++;
   end
   if ($test$plusargs("expect_repeats") && (cv_repeats == 0 || cv_tears || hs_tears)) begin
      $display("tb_lynx: ERROR expected repeated frames and no tears"); errors++;
   end
endtask

// the loader rejects a file after the Shell loaded it; the Shell (fix f945f78) then unloads the
// slot (CRTROM_M_UNLD: status idle) and the loader ejects; then the cartridge loads again
task automatic reject_test();
   string cart;
   int code, n0, tag;
   logic [15:0] v;
   realtime t0;
   cart = cart_file;
   file_data.delete();
   for (int i = 0; i < 524289; i++) file_data.push_back(8'((i * 7 + 1) & 255));   // headerless
   check_ioctl = 1;
   expect_zero = 0;
   n0 = ioctl_words;
   t0 = $realtime;
   csr_write(DEV_CART, 12'h000, 16'h0001);
   for (int i = 0; i < file_data.size(); i++)
      q_access(DEV_CART, 28'(i), 1, {8'h00, file_data[i]}, v);
   csr_finish(file_data.size(), "File too big", code);
   $display("%0t ns: reject: %0d bytes loaded in %.3f ms, %0d words written, result %0d", $time,
            file_data.size(), ($realtime - t0) / 1e6, ioctl_words - n0, code);
   if (code != 1) begin $display("tb_lynx: ERROR reject: code %0d, expected 1", code); errors++; end
   if (ioctl_words - n0 != 262145) begin
      $display("tb_lynx: ERROR reject: %0d words written, expected 262145", ioctl_words - n0); errors++;
   end
   expect_zero = 1;
   n0 = ioctl_words;
   eject(400000);
   if (ioctl_words - n0 != 262144) begin
      $display("tb_lynx: ERROR reject: the unload wrote %0d zero words, expected 262144", ioctl_words - n0);
      errors++;
   end
   expect_zero = 0;
   check_ioctl = 0;
   // no cartridge: the Lynx is reset and finds none; the picture stands still
   t0 = $realtime;
   while (same_frames < 3 && $realtime - t0 < 150e6) #1000000;
   $display("%0t ns: reject: without a cartridge the picture %s (%0d frames unchanged)", $time,
            same_frames >= 3 ? "stands still" : "KEEPS CHANGING", same_frames + 1);
   if (same_frames < 3) errors++;
   // the cartridge again
   read_file(cart, file_data);
   check_ioctl = 1;
   n0 = ioctl_words;
   csr_write(DEV_CART, 12'h000, 16'h0001);
   for (int i = 0; i < file_data.size(); i++)
      q_access(DEV_CART, 28'(i), 1, {8'h00, file_data[i]}, v);
   csr_finish(file_data.size(), "", code);
   check_ioctl = 0;
   if (code != -1) begin $display("tb_lynx: ERROR reject: the cartridge does not load again"); errors++; end
   t0 = $realtime;
   while ($realtime - t0 < 150e6) #1000000;
   tag = tag_of(last[120][300]);
   $display("%0t ns: reject: the cartridge again: %s (tag %0d, %0d frames unchanged)", $time,
            (same_frames == 0 && tag >= 0) ? "runs" : "DOES NOT RUN", tag, same_frames);
   if (tags_on && !(same_frames == 0 && tag >= 0)) errors++;
endtask



// ================================================================== P3: savestates
// lynx_savestate.vhd as mega65.vhd connects it (slot n at HyperRAM word 0x200000 + n * 64K),
// its QNICE device driven like LYNX_SS_RUN in m2m-rom.asm drives it, and a HyperRAM model behind
// it: the core port of the M2M arbiter, round robin with a competitor that stands for ascal (a
// 64-word burst every 5.95 us = 21.5 MB/s, the 720p traffic of the P2 bench). Device timing as
// the M2M HyperRAM controller at 100 MHz: a 4-word write burst takes the device for 16 clocks
// (the 4 beats, then 12), a 4-word read 22 (the command, 17 clocks, the 4 data words), a
// competitor burst 80. Words never written read as 16'hDEAD.
localparam int HR_BASE = 32'h200000, HR_SLOT = 65536, SS_WORDS = 8320 * 4;
localparam int HR_W_BUSY = 12, HR_R_LAT = 17, HR_C_BURST = 80, HR_C_PERIOD = 595;
localparam int SS_SAVE = 1, SS_LOAD = 2;
logic hr_clk = 0, hr_rst = 1;
always #5 hr_clk = ~hr_clk;
always @(posedge hr_clk) hr_rst <= rst_main;
wire        hr_write, hr_read;
wire [31:0] hr_address;
wire [15:0] hr_writedata;
wire  [1:0] hr_byteenable;
wire  [7:0] hr_burstcount;
logic [15:0] hr_readdata = '0;
logic        hr_readdatavalid = 0, hr_waitrequest = 1;

// P4: the valid flags of ss_file.vhd (CORE/sim/tb_m65ss.vhd tests ss_file itself): a save makes
// its slot invalid, its end valid again (ss_file: after the commit); every slot is of the game
// that runs (the game check is in tb_m65ss.vhd)
int         q_ss_slot;                 // natural range 0 to 3 (xelab: a size mismatch warning)
wire        q_ss_save, q_ss_saved;
logic [3:0] q_ss_valid = 4'b0000;
always @(posedge qnice_clk)
   if (q_ss_save) q_ss_valid[q_ss_slot] <= 1'b0;
   else if (q_ss_saved) q_ss_valid[q_ss_slot] <= 1'b1;

lynx_savestate #(.G_BASE(HR_BASE)) ss_bridge (
   .qnice_clk_i(qnice_clk), .qnice_sel_i(q_sel_ss), .qnice_addr_i(q_addr), .qnice_data_i(q_wdata),
   .qnice_ce_i(q_ce), .qnice_we_i(q_we), .qnice_data_o(q_rdata_ss),
   .qnice_ss_slot_o(q_ss_slot), .qnice_ss_save_o(q_ss_save), .qnice_ss_saved_o(q_ss_saved),
   .qnice_ss_busy_i(1'b0), .qnice_ss_valid_i(q_ss_valid), .qnice_ss_same_i(4'b1111),
   .main_clk_i(clk_main), .main_rst_i(rst_main),
   .main_ss_save_o(ss_save), .main_ss_load_o(ss_load), .main_ss_slot_o(ss_slot),
   .main_ss_loaded_i(ss_loaded), .main_ss_addr_i(ss_addr), .main_ss_din_i(ss_din),
   .main_ss_dout_o(ss_dout), .main_ss_rnw_i(ss_rnw), .main_ss_req_i(ss_req), .main_ss_be_i(ss_be),
   .main_ss_ack_o(ss_ack),
   .hr_clk_i(hr_clk), .hr_rst_i(hr_rst), .hr_write_o(hr_write), .hr_read_o(hr_read),
   .hr_address_o(hr_address), .hr_writedata_o(hr_writedata), .hr_byteenable_o(hr_byteenable),
   .hr_burstcount_o(hr_burstcount), .hr_readdata_i(hr_readdata),
   .hr_readdatavalid_i(hr_readdatavalid), .hr_waitrequest_i(hr_waitrequest)
);

logic [15:0] hram [int unsigned];
typedef enum {H_FREE, H_WRITE, H_READ, H_LAT, H_DATA, H_BUSY} t_hst;
t_hst        h_st = H_FREE;
int          h_cnt = 0, h_beats = 0;
int unsigned h_addr = 0;
bit          c_last = 0;                          // the competitor had the last grant
int          c_timer = 0;
realtime     c_req_t[$];                          // its bursts waiting for the device
realtime     c_wait_max = 0;
longint      c_bursts = 0, hr_wr_words = 0, hr_rd_words = 0, hr_ss_busy = 0;
int unsigned hr_win_lo = 0, hr_win_hi = 32'hFFFFFFFF; // the slot of the command running
int          hr_outside = 0, hr_burst_bad = 0;
realtime     hr_last_t = 0;                       // the last word of the core port

always @(posedge hr_clk) begin
   int unsigned a;
   if (c_timer == 0) begin c_timer = HR_C_PERIOD - 1; c_req_t.push_back($realtime); end
   else c_timer--;
   case (h_st)
      H_FREE:
         if ((hr_write || hr_read) && (c_req_t.size() == 0 || c_last)) begin
            c_last = 0;
            h_beats = 0;
            hr_waitrequest <= 0;
            h_st = hr_write ? H_WRITE : H_READ;
         end else if (c_req_t.size() > 0) begin
            realtime w;
            w = $realtime - c_req_t.pop_front();
            if (w > c_wait_max) c_wait_max = w;
            c_last = 1;
            c_bursts++;
            h_cnt = HR_C_BURST;
            h_st = H_BUSY;
         end
      H_WRITE: begin
         hr_ss_busy++;
         if (hr_write && !hr_waitrequest) begin
            if (h_beats == 0) begin
               h_addr = hr_address;
               if (hr_burstcount != 8'd4) hr_burst_bad++;
            end else if (hr_address != h_addr) hr_burst_bad++;
            a = h_addr + h_beats;
            if (a < hr_win_lo || a > hr_win_hi) hr_outside++;
            if (!hram.exists(a)) hram[a] = 16'hDEAD;
            if (hr_byteenable[0]) hram[a][7:0]  = hr_writedata[7:0];
            if (hr_byteenable[1]) hram[a][15:8] = hr_writedata[15:8];
            hr_wr_words++;
            hr_last_t = $realtime;
            h_beats++;
            if (h_beats == 4) begin hr_waitrequest <= 1; h_cnt = HR_W_BUSY; h_st = H_BUSY; end
         end
      end
      H_READ: begin
         hr_ss_busy++;
         if (hr_read && !hr_waitrequest) begin
            h_addr = hr_address;
            if (hr_burstcount != 8'd4) hr_burst_bad++;
            hr_waitrequest <= 1;
            h_cnt = HR_R_LAT;
            h_st = H_LAT;
         end
      end
      H_LAT: begin
         hr_ss_busy++;
         h_cnt--;
         if (h_cnt == 0) begin h_beats = 0; h_st = H_DATA; end
      end
      H_DATA: begin
         hr_ss_busy++;
         if (h_beats < 4) begin
            a = h_addr + h_beats;
            if (a < hr_win_lo || a > hr_win_hi) hr_outside++;
            hr_readdata      <= hram.exists(a) ? hram[a] : 16'hDEAD;
            hr_readdatavalid <= 1;
            hr_rd_words++;
            hr_last_t = $realtime;
            h_beats++;
         end else begin
            hr_readdatavalid <= 0;
            h_st = H_FREE;
         end
      end
      H_BUSY: begin
         if (!c_last) hr_ss_busy++;
         h_cnt--;
         if (h_cnt <= 0) h_st = H_FREE;
      end
   endcase
end

int ss_errors = 0;

task automatic ss_error(input string what);
   $display("%0t ns: tb_lynx: ERROR savestate: %s", $time, what);
   ss_errors++;
   if ($test$plusargs("ss_stop")) begin
      $display("tb_lynx: FAIL (the first savestate error, +ss_stop)");
      $finish;
   end
endtask

// a command as LYNX_SS_RUN gives it: write it, poll the busy bit every 2 us, then the result and
// the time; checks that the HyperRAM traffic stays in the slot and has the expected size
task automatic ss_cmd(input int op, input int slot, output int result, output int us);
   logic [15:0] v;
   realtime t0, dt;
   longint w0, r0, b0, c0, words;
   string what;
   what = (op == SS_SAVE) ? "save" : "load";
   w0 = hr_wr_words; r0 = hr_rd_words; b0 = hr_ss_busy; c0 = c_bursts;
   hr_win_lo = HR_BASE + slot * HR_SLOT;
   hr_win_hi = hr_win_lo + SS_WORDS - 1;
   hr_outside = 0;
   c_wait_max = 0;
   t0 = $realtime;
   q_access(DEV_SS, 28'h0, 1, 16'((slot << 4) | op), v);
   do begin
      repeat (100) @(posedge qnice_clk);
      q_access(DEV_SS, 28'h0, 0, 16'h0, v);
   end while (v[15] && $realtime - t0 < 50e6);
   dt = $realtime - t0;
   // "saved" comes when the FIFO has taken the header (the last write): the last words may still
   // be on their way to the HyperRAM, so the counts wait until the core port is quiet for 2 us
   while ($realtime - hr_last_t < 2000 && $realtime - t0 < 60e6) #100;
   result = v[15] ? -1 : int'(v[2:0]);       // P4: 3 bits (4: another game)
   if (!v[15] && v[5:4] != slot) ss_error($sformatf("the status gives slot %0d, expected %0d", v[5:4], slot));
   q_access(DEV_SS, 28'h1, 0, 16'h0, v);
   us = v;
   words = (hr_wr_words - w0) + (hr_rd_words - r0);
   $display("%0t ns: savestate %s slot %0d: result %0d, %0d us (the device's time), %.1f us (the bench), HyperRAM: %0d words written, %0d read (%.1f MB/s), the core port busy %.1f %% of the time, %0d competitor bursts, the longest waited %.2f us",
            $time, what, slot + 1, result, us, dt / 1e3, hr_wr_words - w0, hr_rd_words - r0,
            words * 2.0 / (dt / 1e3), (hr_ss_busy - b0) * 10.0 / dt * 100.0, c_bursts - c0, c_wait_max / 1e3);
   if (result < 0) ss_error($sformatf("%s slot %0d: still busy after 50 ms", what, slot + 1));
   if (hr_outside) ss_error($sformatf("%s slot %0d: %0d HyperRAM words outside the slot", what, slot + 1, hr_outside));
   if (hr_burst_bad) ss_error($sformatf("%0d broken HyperRAM bursts", hr_burst_bad));
   if (op == SS_SAVE && result == 1 && (hr_wr_words - w0 != SS_WORDS + 4 || hr_rd_words != r0))
      ss_error($sformatf("save: %0d words written and %0d read, expected %0d and 0", hr_wr_words - w0, hr_rd_words - r0, SS_WORDS + 4));
   if (op == SS_LOAD && result == 2 && (hr_rd_words - r0 != SS_WORDS || hr_wr_words != w0))
      ss_error($sformatf("load: %0d words read and %0d written, expected %0d and 0", hr_rd_words - r0, hr_wr_words - w0, SS_WORDS));
   // P4: the bridge refuses a load of a slot that ss_file does not know as valid at once
   if (op == SS_LOAD && result == 3 && (hr_rd_words != r0 || hr_wr_words != w0))
      ss_error($sformatf("load of an empty slot: %0d words read and %0d written, expected 0 and 0", hr_rd_words - r0, hr_wr_words - w0));
   hr_win_lo = 0;
   hr_win_hi = 32'hFFFFFFFF;
endtask

// wait for n more canvas frames (at most 30 ms each)
task automatic ss_frames(input int n);
   int c;
   realtime t0;
   c = cv_now_count;
   t0 = $realtime;
   while (cv_now_count < c + n && $realtime - t0 < n * 30e6) #100000;
   if (cv_now_count < c + n) ss_error("no canvas frames");
endtask

// load a slot; two canvas frames later the game must show the frame of the save again (the
// program counts its frames in RAM and shows the count as the colour of the screen, so the
// count of the frame on the screen tells the game state): 0 .. 4 frames after the tag that was
// on the screen when the save ended. The game must have been elsewhere before the load.
task automatic ss_load_check(input int slot, input int saved);
   int res, us, tag0, d;
   tag0 = cv_now_tag;
   ss_cmd(SS_LOAD, slot, res, us);
   if (res != 2) ss_error($sformatf("load slot %0d: result %0d, expected 2 (loaded)", slot + 1, res));
   ss_frames(2);
   if (cv_now_tag < 0) ss_frames(1);
   d = (cv_now_tag - saved) & 1023;
   $display("%0t ns: savestate: load slot %0d: the frame on the screen %0d before the load, %0d after it; saved at %0d: %0d frames on",
            $time, slot + 1, tag0, cv_now_tag, saved, d);
   if (cv_now_tag < 0 || d > 4)
      ss_error($sformatf("load slot %0d: the game is not back at the frame of the save", slot + 1));
   if (tag0 >= 0 && ((tag0 - saved) & 1023) <= 4)
      ss_error($sformatf("load slot %0d: the test did not move the game far enough from the save", slot + 1));
endtask

task automatic ss_test();
   int res, us, tag0, d, saved[4], code;
   logic [15:0] v;
   realtime t0;
   $display("%0t ns: savestate test", $time);
   t0 = $realtime;
   while (cv_seen_valid < 3 && $realtime - t0 < 300e6) #100000;
   if (cv_seen_valid < 3) ss_error("no frame tags");

   // 1. a load from an empty slot does nothing (P4: no slot is valid at the configuration)
   tag0 = cv_now_tag;
   ss_cmd(SS_LOAD, 3, res, us);
   if (res != 3) ss_error($sformatf("load of the empty slot 4: result %0d, expected 3 (empty)", res));
   ss_frames(2);
   d = (cv_now_tag - tag0) & 1023;
   $display("%0t ns: savestate: empty slot 4: the frame on the screen %0d before the load, %0d after it", $time, tag0, cv_now_tag);
   if (tag0 < 0 || cv_now_tag < 0 || d < 1 || d > 3) ss_error("the load of an empty slot changed the game");

   // 2. a save into each slot, two canvas frames apart
   for (int k = 0; k < 4; k++) begin
      ss_cmd(SS_SAVE, k, res, us);
      if (res != 1) ss_error($sformatf("save slot %0d: result %0d, expected 1 (saved)", k + 1, res));
      saved[k] = cv_now_tag;
      ss_frames(2);
   end

   // 3. loads: slot 2, then slot 1 (a state survives the load of another one)
   ss_load_check(1, saved[1]);
   ss_load_check(0, saved[0]);

   // 4. a reset of the core (the reset button, F3): the program starts again; the slots stay
   @(posedge clk_main) reset_soft = 1;
   repeat (200) @(posedge clk_main);
   reset_soft = 0;
   ss_frames(2);
   $display("%0t ns: savestate: after the reset of the core: the frame on the screen %0d", $time, cv_now_tag);
   ss_load_check(3, saved[3]);
   ss_load_check(2, saved[2]);
   ss_load_check(1, saved[1]);

   // 5. P4: the same cartridge again keeps the slots (the game check of ss_file decides, not the
   //    load: P3 emptied them here)
   check_ioctl = 1;
   csr_write(DEV_CART, 12'h000, 16'h0001);
   for (int i = 0; i < file_data.size(); i++)
      q_access(DEV_CART, 28'(i), 1, {8'h00, file_data[i]}, v);
   csr_finish(file_data.size(), "", code);
   check_ioctl = 0;
   if (code != -1) ss_error("the cartridge load failed");
   repeat (1000) @(posedge clk_main);
   ss_frames(3);
   ss_load_check(1, saved[1]);
   $display("%0t ns: savestate test: %0d errors", $time, ss_errors);
endtask

initial begin
   string boot_name, cart_name, s;
   int run_ms, code, n0;
   logic [15:0] v;
   realtime t0;

   if ($value$plusargs("frames=%s", s)) prefix = s;
   tags_on = $test$plusargs("tags");
   if ($test$plusargs("keys") || $test$plusargs("keys_only")) begin
      if ($test$plusargs("keys_only")) begin
         repeat (20) @(posedge clk_main);
         key_test();
         if (key_errors == 0) $display("tb_lynx: PASS");
         else                 $display("tb_lynx: FAIL (%0d errors)", key_errors);
         $finish;
      end
      fork key_test(); join_none
   end
   expected_rect();
   if (!$value$plusargs("frame_every=%d", frame_every)) frame_every = 4;
   if (!$value$plusargs("run_ms=%d", run_ms)) run_ms = 300;
   if (!$value$plusargs("boot=%s", boot_name)) boot_name = "lynxtest/stubboot.img";
   if (!$value$plusargs("cart=%s", cart_name)) begin
      int rate;
      if (!$value$plusargs("rate=%d", rate)) rate = 60;
      cart_name = tags_on ? $sformatf("lynxtest/frametag%0d.o", rate) : "lynxtest/lynxtest.lnx";
   end

   repeat (20) @(posedge clk_main);
   rst_main  = 0;
   qnice_rst = 0;
   repeat (50) @(posedge qnice_clk);

   // auto-load of the boot ROM (CRTROM_AUTOLOAD: the bytes, no CSR), the core in reset
   read_file(boot_name, boot_data);
   t0 = $realtime;
   for (int i = 0; i < boot_data.size(); i++)
      q_access(DEV_BOOT, 28'(i), 1, {8'h00, boot_data[i]}, v);
   repeat (20) @(posedge clk_main);
   $display("%0t ns: boot ROM: %0d bytes in %.3f ms, %0d writes into the core", $time, boot_data.size(),
            ($realtime - t0) / 1e6, bios_writes);
   if (bios_writes != boot_data.size()) begin
      $display("tb_lynx: ERROR %0d boot ROM writes, expected %0d", bios_writes, boot_data.size());
      errors++;
   end
   reset_hard = 0;                                  // the Shell lets the core run
   repeat (2000) @(posedge qnice_clk);

   if ($test$plusargs("errors")) begin
      file_data.delete();
      csr_write(DEV_CART, 12'h000, 16'h0001);
      csr_finish(0, "File is empty", code);
      if (code != 2) begin $display("tb_lynx: ERROR empty file: code %0d, expected 2", code); errors++; end
      eject(400000);
      csr_write(DEV_CART, 12'h000, 16'h0001);
      csr_finish(524288 + 65, "File too big", code);
      if (code != 1) begin $display("tb_lynx: ERROR too big: code %0d, expected 1", code); errors++; end
      eject(400000);
      // a headerless file one byte over 512 KB is too big as well
      csr_write(DEV_CART, 12'h000, 16'h0001);
      csr_finish(524289, "File too big", code);
      if (code != 1) begin $display("tb_lynx: ERROR headerless too big: code %0d, expected 1", code); errors++; end
      eject(400000);
   end

   // +load_delay_us=<us>: load the cartridge that much later; the Lynx frames then end at another
   // place of the canvas frame (the sync's lock-in from behind the release line)
   if ($value$plusargs("load_delay_us=%d", n0)) begin
      $display("%0t ns: the cartridge load waits %0d us", $time, n0);
      #(n0 * 1000.0);
   end

   if (!$test$plusargs("nocart")) begin
      cart_file = cart_name;
      read_file(cart_name, file_data);
      check_ioctl = 1;
      n0 = ioctl_words;
      t0 = $realtime;
      csr_write(DEV_CART, 12'h000, 16'h0001);
      for (int i = 0; i < file_data.size(); i++)
         q_access(DEV_CART, 28'(i), 1, {8'h00, file_data[i]}, v);
      csr_finish(file_data.size(), "", code);
      $display("%0t ns: cartridge %s: %0d bytes in %.3f ms, %0d words written, result %0d", $time, cart_name,
               file_data.size(), ($realtime - t0) / 1e6, ioctl_words - n0, code);
      if (code != -1) begin $display("tb_lynx: ERROR the cartridge load failed"); errors++; end
      if (ioctl_words - n0 != (file_data.size() + 1) / 2) begin
         $display("tb_lynx: ERROR %0d words written, expected %0d", ioctl_words - n0, (file_data.size() + 1) / 2);
         errors++;
      end
      check_ioctl = 0;
   end

   if ($test$plusargs("ss")) ss_test();

   // run the cartridge; the audio range of the last 20 ms
   t0 = $realtime;
   while ($realtime - t0 < (run_ms - 20) * 1e6) #1000000;
   audio_window = 1;
   while ($realtime - t0 < run_ms * 1e6) #1000000;
   audio_window = 0;
   $display("%0t ns: audio range %0d .. %0d in the last 20 ms", $time, audio_min, audio_max);
   if (tags_on) tag_summary();
   // the result screen must stand still: the core writes the framebuffer while the canvas reads
   // it (no "buffer video"), so a frame read while the test draws its bands shows a tear
   t0 = $realtime;
   while (!tags_on && same_frames < 2 && $realtime - t0 < 200e6) #1000000;
   if (!tags_on) $display("%0t ns: %0d frames in a row unchanged%s", $time, same_frames + 1,
            same_frames < 2 ? " (NOT STABLE after 200 ms more)" : "");
   if (!tags_on && same_frames < 2) errors++;

   if (!$test$plusargs("nocart") && !tags_on) begin
      // the result screen: band i covers Lynx lines 12i..12i+11, canvas lines 18 + 24i.. (double
      // size); sample the centre of each band, all green
      string names[8] = '{"overall", "CPU", "MATH", "SPRITE", "TIMER", "IRQ", "AUDIO", "CART"};
      int fails = 0;
      if (last_h != 240 || last_frame_w != 320) begin
         $display("tb_lynx: ERROR the last frame is %0d x %0d, expected 320 x 240", last_frame_w, last_h);
         errors++;
      end
      for (int i = 0; i < 8; i++) begin
         logic [23:0] p;
         bit green, red;
         int odd = 0;
         p = last[18 + 24 * i + 12][160];
         green = p[15:8] >= 8'hC0 && p[23:16] < 8'h40 && p[7:0] < 8'h40;
         red   = p[23:16] >= 8'hC0 && p[15:8] < 8'h40 && p[7:0] < 8'h40;
         // the whole band (canvas lines 18 + 24i .. 18 + 24i + 23, all 320 pixels) is one colour
         for (int yy = 18 + 24 * i; yy < 18 + 24 * i + 24; yy++)
            for (int xx = 0; xx < 320; xx++)
               if (last[yy][xx] !== p) odd++;
         $display("result band %0d %-8s: %06x %s%s", i, names[i], p, green ? "PASS" : red ? "FAIL" : "NOT DRAWN",
                  odd ? $sformatf(", %0d pixels of the band differ", odd) : "");
         if (!green) fails++;
         if (odd) begin $display("tb_lynx: ERROR band %0d is not one colour", i); errors++; end
      end
      // below the bands (Lynx lines 96..101) and the canvas outside the picture: black
      begin
         int nb = 0;
         for (int yy = 0; yy < 240; yy++)
            for (int xx = 0; xx < 320; xx++)
               if ((yy < 18 || yy >= 210) && last[yy][xx] !== 24'h000000) nb++;
         $display("result screen: %0d pixels not black outside the bands", nb);
         if (nb) begin $display("tb_lynx: ERROR the screen outside the bands is not black"); errors++; end
      end
      if ($test$plusargs("expect_fail")) begin
         if (fails == 0) begin $display("tb_lynx: ERROR the result screen passes, a failure was expected"); errors++; end
      end else if (fails != 0) errors++;
      if (!$test$plusargs("expect_fail") && (audio_min > -1000 || audio_max < 1000)) begin
         $display("tb_lynx: ERROR no square wave on the audio output");
         errors++;
      end
   end

   if ($test$plusargs("reject")) reject_test();

   if ($test$plusargs("eject")) begin
      expect_zero = 1;
      check_ioctl = 1;
      n0 = ioctl_words;
      eject(400000);
      if (ioctl_words - n0 != 262144) begin
         $display("tb_lynx: ERROR eject: %0d zero words, expected 262144", ioctl_words - n0);
         errors++;
      end
      check_ioctl = 0;
   end

   errors += ioctl_bad + key_errors + ss_errors;
   $display("tb_lynx: %0d frames, %0d dumped, %0d ioctl words, %0d boot ROM writes", frame_idx, dumped,
            ioctl_words, bios_writes);
   if (errors == 0) $display("tb_lynx: PASS");
   else             $display("tb_lynx: FAIL (%0d errors)", errors);
   $finish;
end

endmodule
