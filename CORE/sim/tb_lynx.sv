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
// +run_ms=<ms>      simulated time after the cartridge load (default 300)
// +frames=<prefix>  +frame_every=<n>   a frame every n frames (default 4)
// +expect_fail      the result screen must NOT pass (a mutant run)
// Run: CORE/sim/run_sim.sh

`timescale 1ns / 1ps

module tb_lynx;

logic clk_main = 0, qnice_clk = 0;
always #7.8125 clk_main  = ~clk_main;   // 64 MHz
always #10     qnice_clk = ~qnice_clk;  // 50 MHz

logic rst_main = 1, qnice_rst = 1, reset_hard = 1;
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

main dut (
   .clk_main_i(clk_main),
   .rst_main_i(rst_main),
   .reset_soft_i(1'b0),
   .reset_hard_i(reset_hard),
   .pause_i(1'b0),
   .video_retro15khz_i(1'b0),
   .orientation_i(2'b00),
   .double_size_i(1'b1),
   .flickerblend_i(2'b00),
   .buffer_video_i(1'b0),
   .sync60_i(1'b0),
   .fps_overlay_i(1'b0),
   .turbo_i(1'b0),
   .ff_speed_i(2'b00),
   .ff_sound_i(1'b1),
   .pause_in_menu_i(1'b1),
   .kb_key_num_i(kb_key_num),
   .kb_key_pressed_n_i(kb_key_pressed_n),
   .joy_1_up_n_i(1'b1), .joy_1_down_n_i(1'b1), .joy_1_left_n_i(1'b1), .joy_1_right_n_i(1'b1), .joy_1_fire_n_i(1'b1),
   .joy_1_up_n_o(joy_out[0]), .joy_1_down_n_o(joy_out[1]), .joy_1_left_n_o(joy_out[2]), .joy_1_right_n_o(joy_out[3]), .joy_1_fire_n_o(joy_out[4]),
   .joy_2_up_n_i(1'b1), .joy_2_down_n_i(1'b1), .joy_2_left_n_i(1'b1), .joy_2_right_n_i(1'b1), .joy_2_fire_n_i(1'b1),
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
   .bios_data_i(bios_data)
);

// ------------------------------------------------------------------ the loader, QNICE side
logic        q_sel_cart = 0, q_sel_boot = 0;
logic [27:0] q_addr = '0;
logic [15:0] q_wdata = '0;
logic        q_ce = 0, q_we = 0;
wire  [15:0] q_rdata;
wire         q_wait;

lynx_loader loader (
   .qnice_clk_i(qnice_clk),
   .qnice_rst_i(qnice_rst),
   .qnice_sel_cart_i(q_sel_cart),
   .qnice_sel_boot_i(q_sel_boot),
   .qnice_addr_i(q_addr),
   .qnice_data_i(q_wdata),
   .qnice_ce_i(q_ce),
   .qnice_we_i(q_we),
   .qnice_data_o(q_rdata),
   .qnice_wait_o(q_wait),
   .main_clk_i(clk_main),
   .main_rst_i(rst_main),
   .main_cart_download_o(cart_download),
   .main_ioctl_wr_o(ioctl_wr),
   .main_ioctl_addr_o(ioctl_addr),
   .main_ioctl_dout_o(ioctl_dout),
   .main_bios_wr_o(bios_wr),
   .main_bios_addr_o(bios_addr),
   .main_bios_data_o(bios_data)
);

// QNICE bus model: an access starts at a rising edge, the device acts on the falling edge,
// and the CPU ends it at the first rising edge that sees wait low (as the QNICE CPU does).
// The selects are the decoded device id register M2M$RAMROM_DEV (mega65.vhd registers them on
// the falling edge): they change on the falling edge of a write state, followed by the
// cs_fetch cycle of the next instruction.
localparam int DEV_CART = 0, DEV_BOOT = 1;
task automatic q_access(input int dev, input logic [27:0] addr, input logic we,
                        input logic [15:0] wdata, output logic [15:0] rdata);
   if (q_sel_cart != (dev == DEV_CART) || q_sel_boot != (dev == DEV_BOOT)) begin
      @(negedge qnice_clk);
      q_sel_cart <= (dev == DEV_CART);
      q_sel_boot <= (dev == DEV_BOOT);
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

initial begin
   string boot_name, cart_name, s;
   int run_ms, code, n0;
   logic [15:0] v;
   realtime t0;

   if ($value$plusargs("frames=%s", s)) prefix = s;
   if (!$value$plusargs("frame_every=%d", frame_every)) frame_every = 4;
   if (!$value$plusargs("run_ms=%d", run_ms)) run_ms = 300;
   if (!$value$plusargs("boot=%s", boot_name)) boot_name = "lynxtest/stubboot.img";
   if (!$value$plusargs("cart=%s", cart_name)) cart_name = "lynxtest/lynxtest.lnx";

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

   if (!$test$plusargs("nocart")) begin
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

   // run the cartridge; the audio range of the last 20 ms
   t0 = $realtime;
   while ($realtime - t0 < (run_ms - 20) * 1e6) #1000000;
   audio_window = 1;
   while ($realtime - t0 < run_ms * 1e6) #1000000;
   audio_window = 0;
   $display("%0t ns: audio range %0d .. %0d in the last 20 ms", $time, audio_min, audio_max);
   // the result screen must stand still: the core writes the framebuffer while the canvas reads
   // it (no "buffer video"), so a frame read while the test draws its bands shows a tear
   t0 = $realtime;
   while (same_frames < 2 && $realtime - t0 < 200e6) #1000000;
   $display("%0t ns: %0d frames in a row unchanged%s", $time, same_frames + 1,
            same_frames < 2 ? " (NOT STABLE after 200 ms more)" : "");
   if (same_frames < 2) errors++;

   if (!$test$plusargs("nocart")) begin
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

   errors += ioctl_bad;
   $display("tb_lynx: %0d frames, %0d dumped, %0d ioctl words, %0d boot ROM writes", frame_idx, dumped,
            ioctl_words, bios_writes);
   if (errors == 0) $display("tb_lynx: PASS");
   else             $display("tb_lynx: FAIL (%0d errors)", errors);
   $finish;
end

endmodule
