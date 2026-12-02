// Atari Lynx for MEGA65
//
// lynx_core: the Lynx core (LynxTop) with what the MiSTer emu top (AtariLynx.sv) adds to it,
// behind flat ports, in the core clock domain (64 MHz):
//   * the cartridge memory: 512 KB of BRAM (256K x 16), written by the download stream, the
//     64-byte .lnx header stripped (so a full 512 KB cartridge fits), read by the core with a
//     3-clock pipeline (the core waits for rom_ack, so latency only slows cartridge reads)
//   * the boot ROM writes, romsize ("max_addr") at the end of a download, reset during it
//   * the three framebuffers for "buffer video" and "flickerblend" and the video readout:
//     a 320 x 240 canvas (so that the on-screen menu fits; 4:3 with square pixels) at 8 clocks
//     per pixel, the Lynx picture centred in it: 320 x 204 (double size, horizontal only), 160 x 102 (horizontal)
//     or 102 x 160 (vertical, both rotations)
//   * "sync core to 60 Hz", pause, fast-forward (hold or tap), mute during fast-forward
// Savestates, rewind and cheats (DDR3 on the MiSTer) are not part of P1: their ports of
// LynxTop are tied off.
//
// The code that is the same as in AtariLynx.sv (upstream 3708e45) keeps its shape and names, so
// that it can be compared; "MEGA65:" marks the changes.
//
// based on AtariLynx_MiSTer by Robert Peip (FPGAzumSpass), GPL v2 or later
// port done by Paolo Pisati <p.pisati@gmail.com> in 2026 and licensed under GPL v3

module lynx_core (
    input             clk_sys,          // 64 MHz
    input             reset_in,         // M2M core reset (any), synchronous

    // OSD options (MiSTer status bit in brackets)
    input             pause_menu,       // on-screen menu open and "Pause when menu open" on [26]
    input             osd_open,         // on-screen menu open (fast-forward is ignored then)
    input       [1:0] orientation_in,   // [11:10] 0 = horizontal, 1 = vertical, 2 = vertical 180
    input             double_size,      // [15] "240p mode": 320 x 204, horizontal only
    input       [1:0] flickerblend,     // [31:30] 0 = off, 1 = 2 frames, 2 = 3 frames
    input             buffer_video,     // [5]
    input             sync60,           // [24] sync core to 60 Hz
    input             turbo,            // [9] CPU GPU turbo
    input       [1:0] ff_speed,         // [33:32] fast-forward speed: 400 %, 133 %, 160 %, 200 %
    input             ff_mute,          // [25] no sound while fast-forwarding
    input             fps_overlay,      // [12]

    // joystick_0 of hps_io: 0 right, 1 left, 2 down, 3 up, 4 A, 5 B, 6 Option 1, 7 Option 2,
    // 8 Pause, 9 fast-forward (active high)
    input       [9:0] joy,

    // download stream (lynx_loader.vhd), like hps_io with WIDE = 1: 16-bit words, low byte at
    // the even address, ioctl_addr holds the rounded-up size when cart_download falls
    input             cart_download,
    input             ioctl_wr,
    input      [19:0] ioctl_addr,
    input      [15:0] ioctl_dout,
    input             bios_wr_in,       // boot ROM byte
    input       [8:0] bios_addr_in,
    input       [7:0] bios_data_in,

    // video: 320 x 240 active, 508 x 262 total, a pixel every 8 clocks (8 MHz, 15.75 kHz, 60.1 Hz)
    output reg        ce_pix = 0,
    output reg  [7:0] r = 0,
    output reg  [7:0] g = 0,
    output reg  [7:0] b = 0,
    output reg        hs = 0,
    output reg        vs = 0,
    output reg        hbl = 1,
    output reg        vbl = 1,

    output     [15:0] AUDIO_L,          // signed
    output     [15:0] AUDIO_R
);

// MEGA65: declared before their first use (xsim makes undeclared nets 1 bit wide)
// LynxTop pixel_out_addr is a VHDL integer (0 to 16319): an integer here (xsim rejects a
// vector on an integer port, Quartus and Vivado synthesis accept both)
integer     pixel_addr_int;
integer     ss_number = 0;
wire [13:0] pixel_addr = pixel_addr_int[13:0];
wire [11:0] pixel_data;
wire        pixel_we;
reg  [1:0]  orientation = 0;
reg         fast_forward = 0;
reg         syncpaused = 0;
reg  [8:0]  y = 0;

wire [9:0]  joystick_0 = joy;

///////////////////////// cartridge memory (MEGA65: BRAM, replaces sdram.sv) /////////////////////////

wire [19:0] rom_addr;
wire [15:0] rom_dout;
wire  [7:0] rom_byte = rom_addr[0] ? rom_dout[15:8] : rom_dout[7:0];
wire        rom_req;
wire        rom_ack;

// 512 KB = 256K x 16. A .lnx header (64 bytes, "LYNX") is stripped while loading, so a full
// 512 KB cartridge fits; the core adds 64 to rom_addr when it saw a header, the same offset is
// taken off here. The header is recognised by its first word ("LY") as in the P0 study.
reg  [15:0] cartmem[262144];
reg         hdr = 0;
wire        hdr_now = (ioctl_addr == 0) ? (ioctl_dout == 16'h594C) : hdr;
wire [19:0] wr_byte = ioctl_addr - (hdr_now ? 20'd64 : 20'd0);
wire [19:0] rd_byte = rom_addr - (hdr ? 20'd64 : 20'd0);
reg         cw_en = 0;
reg  [17:0] cw_addr;
reg  [15:0] cw_data;
reg  [17:0] cr_addr;
reg  [15:0] cr_q, cr_q2;
reg         cr_req1 = 0, cr_req2 = 0, cr_ack = 0;

always @(posedge clk_sys) begin
	// write: registered once, so the 128 BRAMs see a register, not the header subtraction
	cw_en <= 0;
	if (cart_download & ioctl_wr) begin
		hdr     <= hdr_now;
		cw_en   <= !(hdr_now && ioctl_addr < 20'd64);
		cw_addr <= wr_byte[18:1];
		cw_data <= ioctl_dout;
	end
	if (cw_en) cartmem[cw_addr] <= cw_data;

	// read: address register, BRAM, output register (the 128-way output mux), then rom_ack
	cr_addr <= rd_byte[18:1];
	cr_req1 <= rom_req & ~cart_download;
	cr_q    <= cartmem[cr_addr];
	cr_req2 <= cr_req1;
	cr_q2   <= cr_q;
	cr_ack  <= cr_req2;
end
assign rom_dout = cr_q2;
assign rom_ack  = cr_ack;

///////////////////////// copied from AtariLynx.sv 416-775 /////////////////////////

// MEGA65: ioctl_wait is not needed (the BRAM takes a word every clock)

reg [19:0] max_addr = 0;
reg        old_download = 0;
always @(posedge clk_sys) begin
	old_download <= cart_download;
	if (old_download & ~cart_download) begin
		max_addr   <= ioctl_addr[19:0];
	end
end

wire [15:0] Lynx_AUDIO_L;
wire [15:0] Lynx_AUDIO_R;

wire reset = (reset_in | cart_download);

wire comlynx_tx;
wire comlynx_rx = comlynx_tx;          // MEGA65: no ComLynx cable (P4), the line is idle high

reg paused = 0;
always_ff @(posedge clk_sys) begin
	paused <= syncpaused || pause_menu;  // MEGA65: no rewind capture
end

// MEGA65: the boot ROM comes byte by byte (lynx_loader.vhd), not as 16-bit words
reg [8:0]  bios_wraddr = 0;
reg [7:0]  bios_wrdata = 0;
reg        bios_wr = 0;
always @(posedge clk_sys) begin
	bios_wr     <= bios_wr_in;
	bios_wraddr <= bios_addr_in;
	bios_wrdata <= bios_data_in;
end

LynxTop LynxTop (
	.clk              ( clk_sys),
	.reset_in         ( reset  ),
	.pause_in         ( paused ),

	// rom
	.rom_addr         ( rom_addr ),
	.rom_byte         ( rom_byte ),
	.rom_req          ( rom_req  ),
	.rom_ack          ( rom_ack  ),

	.romsize          (max_addr),
	.romwrite_data    (ioctl_dout),
	.romwrite_addr    (ioctl_addr[19:0]),
	.romwrite_wren    (cart_download & ioctl_wr),

	// bios
	.bios_wraddr      (bios_wraddr),
	.bios_wrdata      (bios_wrdata),
	.bios_wr          (bios_wr    ),

	// Video
	.pixel_out_addr   (pixel_addr_int),    // integer range 0 to 16319; -- address for framebuffer
	.pixel_out_data   (pixel_data),        // RGB data for framebuffer
	.pixel_out_we     (pixel_we),          // new pixel for framebuffer

	// audio
	.audio_l          (Lynx_AUDIO_L),
	.audio_r          (Lynx_AUDIO_R),

	//settings
	.fastforward      ( fast_forward ),
	.turbo            ( turbo        ),
	.speedselect      ( ff_speed     ),
	.fpsoverlay_on    ( fps_overlay  ),

	// joystick
	.JoyUP            ((orientation == 2) ? joystick_0[1] : (orientation == 1) ? joystick_0[0] : joystick_0[3]),
	.JoyDown          ((orientation == 2) ? joystick_0[0] : (orientation == 1) ? joystick_0[1] : joystick_0[2]),
	.JoyLeft          ((orientation == 2) ? joystick_0[2] : (orientation == 1) ? joystick_0[3] : joystick_0[1]),
	.JoyRight         ((orientation == 2) ? joystick_0[3] : (orientation == 1) ? joystick_0[2] : joystick_0[0]),
	.Option1          (joystick_0[6]),
	.Option2          (joystick_0[7]),
	.KeyB             (joystick_0[5]),
	.KeyA             (joystick_0[4]),
	.KeyPause         (joystick_0[8]),
	.comm_rx          (comlynx_rx),
	.comm_tx          (comlynx_tx),

	// savestates: MEGA65: not in P1, idle
	.increaseSSHeaderCount(1'b1),
	.save_state       (1'b0),
	.load_state       (1'b0),
	.savestate_number (ss_number),         // integer port: an integer (xsim)
	.state_loaded     (),

	.SAVE_out_Din     (),
	.SAVE_out_Dout    (64'd0),
	.SAVE_out_Adr     (),
	.SAVE_out_rnw     (),
	.SAVE_out_ena     (),
	.SAVE_out_be      (),
	.SAVE_out_done    (1'b0),

	.rewind_on        (1'b0),
	.rewind_active    (1'b0),

	// cheats: MEGA65: not in P1, off
	.cheat_clear      (1'b0),
	.cheats_enabled   (1'b0),
	.cheat_on         (1'b0),
	.cheat_in         (128'd0),
	.cheats_active    ()
);

assign AUDIO_L = (fast_forward && ff_mute) ? 16'd0 : Lynx_AUDIO_L;
assign AUDIO_R = (fast_forward && ff_mute) ? 16'd0 : Lynx_AUDIO_R;

////////////////////////////  VIDEO  ////////////////////////////////////

wire buffervideo = buffer_video | flickerblend[1]; // OSD option for buffer or flickerblend on

reg [11:0] vram1[16320];
reg [11:0] vram2[16320];
reg [11:0] vram3[16320];
reg [1:0] buffercnt_write    = 0;
reg [1:0] buffercnt_readnext = 0;
reg [1:0] buffercnt_read     = 0;
reg [1:0] buffercnt_last     = 0;

always @(posedge clk_sys) begin
	if (buffervideo) begin
		if(pixel_we && pixel_addr == 16319) begin
			buffercnt_readnext <= buffercnt_write;
			if (buffercnt_write < 2) begin
				buffercnt_write <= buffercnt_write + 1'd1;
			end else begin
				buffercnt_write <= 0;
			end
		end
	end else begin
		buffercnt_write    <= 0;
		buffercnt_readnext <= 0;
	end

	if(pixel_we) begin
		if (buffercnt_write == 0) vram1[pixel_addr] <= pixel_data;
		if (buffercnt_write == 1) vram2[pixel_addr] <= pixel_data;
		if (buffercnt_write == 2) vram3[pixel_addr] <= pixel_data;
	end

	// MEGA65: released when the readout passes the middle of the canvas (upstream: line 150 of
	// 270, the middle of its pictures)
	if (y > 120) begin
		syncpaused <= 0;
	end else if (sync60 && pixel_we && pixel_addr == 16319) begin
		syncpaused <= 1;
	end
end

reg  [13:0] px_addr = 0;
reg  [11:0] rgb0;
reg  [11:0] rgb1;
reg  [11:0] rgb2;

always @(posedge clk_sys) begin
	rgb0 <= vram1[px_addr];
	rgb1 <= vram2[px_addr];
	rgb2 <= vram3[px_addr];
end

wire [11:0] rgb_last = (buffercnt_last == 0) ? rgb0 :
                       (buffercnt_last == 1) ? rgb1 :
                       rgb2;

wire [11:0] rgb_now = (buffercnt_read == 0) ? rgb0 :
                      (buffercnt_read == 1) ? rgb1 :
                      rgb2;

wire [4:0] r2_5 = rgb_now[11:8] + rgb_last[11:8];
wire [4:0] g2_5 = rgb_now[ 7:4] + rgb_last[ 7:4];
wire [4:0] b2_5 = rgb_now[ 3:0] + rgb_last[ 3:0];

wire [5:0] r3_6 = rgb0[11:8] + rgb1[11:8] + rgb2[11:8];
wire [5:0] g3_6 = rgb0[ 7:4] + rgb1[ 7:4] + rgb2[ 7:4];
wire [5:0] b3_6 = rgb0[ 3:0] + rgb1[ 3:0] + rgb2[ 3:0];

// MEGA65: the blend is pipelined (a pixel lasts 8 clocks, the readout below computes the next
// pixel from the first clock on): registers after the sums and after the products
reg  [7:0] r3_8, g3_8, b3_8;
reg  [7:0] r2_8, g2_8, b2_8;
reg  [7:0] r1_8, g1_8, b1_8;
always @(posedge clk_sys) begin
	r3_8 <= {r3_6, r3_6[5:4]};
	g3_8 <= {g3_6, g3_6[5:4]};
	b3_8 <= {b3_6, b3_6[5:4]};
	r2_8 <= {r2_5, r2_5[4:2]};
	g2_8 <= {g2_5, g2_5[4:2]};
	b2_8 <= {b2_5, b2_5[4:2]};
	r1_8 <= {rgb_now[11:8], rgb_now[11:8]};
	g1_8 <= {rgb_now[ 7:4], rgb_now[ 7:4]};
	b1_8 <= {rgb_now[ 3:0], rgb_now[ 3:0]};
end

wire [23:0] r3_mul24 = r3_8 * 16'D21845;
wire [23:0] g3_mul24 = g3_8 * 16'D21845;
wire [23:0] b3_mul24 = b3_8 * 16'D21845;

wire [23:0] r3_div24 = r3_mul24 / 16'D16384;
wire [23:0] g3_div24 = g3_mul24 / 16'D16384;
wire [23:0] b3_div24 = b3_mul24 / 16'D16384;

reg  [7:0] r_blend, g_blend, b_blend;
always @(posedge clk_sys) begin
	if (flickerblend == 0) begin // flickerblend off
		r_blend <= r1_8;
		g_blend <= g1_8;
		b_blend <= b1_8;
	end else if (flickerblend == 1) begin // flickerblend 2 frames
		r_blend <= r2_8;
		g_blend <= g2_8;
		b_blend <= b2_8;
	end else begin // flickerblend 3 frames
		r_blend <= r3_div24[7:0];
		g_blend <= g3_div24[7:0];
		b_blend <= b3_div24[7:0];
	end
end

// MEGA65: the readout (replaces AtariLynx.sv 461-590). Canvas 320 x 240, 508 x 262 total at
// 8 MHz (64 MHz / 8): 15.748 kHz, 60.11 Hz. The picture is read from the framebuffer by
// address, so the rotation is the address computation fb = a * 160 + b of the canvas pixel:
//   mode 3, double size  320 x 204 at (0, 18):    a = (y - 18) / 2,  b = x / 2
//   mode 0, horizontal   160 x 102 at (80, 69):   a = y - 69,        b = x - 80
//   mode 1, vertical     102 x 160 at (109, 40):  a = 101 - c,       b = r      (c = x - 109,
//   mode 2, vertical 180 102 x 160 at (109, 40):  a = c,             b = 159 - r r = y - 40)
// (modes 1 and 2 read the framebuffer column-wise as upstream: 90 degrees clockwise and
// counter-clockwise). Double size applies to horizontal only: 204 x 320 does not fit in 240.
// Per pixel: clock 0 the coordinates of the next pixel, clock 1 its framebuffer address,
// clock 2 the BRAM read, clocks 3 and 4 the blend registers above, clock 7 the output.
localparam H_TOTAL = 508, H_ACTIVE = 320, HS_START = 382, HS_END = 420;   // sync 4.75 us
localparam V_TOTAL = 262, V_ACTIVE = 240, VS_START = 243, VS_END = 246;   // sync 3 lines

reg  [2:0] div = 0;
reg  [8:0] x = 0;                       // pixel on the output now (y: declared at the top)
wire       line_end  = (x == H_TOTAL - 1);
wire [8:0] nx        = line_end ? 9'd0 : x + 1'd1;
wire [8:0] ny        = line_end ? ((y == V_TOTAL - 1) ? 9'd0 : y + 1'd1) : y;
reg  [1:0] videomode = 0;
reg        in_pic = 0;
reg  [6:0] fa = 0;                      // 0 .. 101
reg  [7:0] fb = 0;                      // 0 .. 159
wire [8:0] c_x = nx - 9'd109;
wire [8:0] r_y = ny - 9'd40;

always @(posedge clk_sys) begin
	div <= div + 1'd1;

	if (div == 0) begin
		case (videomode)
			3: begin
				in_pic <= (nx < 320) && (ny >= 18) && (ny < 222);
				fa     <= 7'((ny - 9'd18) >> 1);
				fb     <= 8'(nx >> 1);
			end
			0: begin
				in_pic <= (nx >= 80) && (nx < 240) && (ny >= 69) && (ny < 171);
				fa     <= 7'(ny - 9'd69);
				fb     <= 8'(nx - 9'd80);
			end
			1: begin
				in_pic <= (nx >= 109) && (nx < 211) && (ny >= 40) && (ny < 200);
				fa     <= 7'(9'd101 - c_x);
				fb     <= 8'(r_y);
			end
			default: begin
				in_pic <= (nx >= 109) && (nx < 211) && (ny >= 40) && (ny < 200);
				fa     <= 7'(c_x);
				fb     <= 8'(9'd159 - r_y);
			end
		endcase
	end

	if (div == 1) begin
		px_addr <= {fa, 7'd0} + {2'd0, fa, 5'd0} + {6'd0, fb};
	end

	ce_pix <= 0;
	if (div == 7) begin
		ce_pix <= 1;
		x      <= nx;
		y      <= ny;

		r      <= in_pic ? r_blend : 8'd0;
		g      <= in_pic ? g_blend : 8'd0;
		b      <= in_pic ? b_blend : 8'd0;
		hbl    <= (nx >= H_ACTIVE);
		vbl    <= (ny >= V_ACTIVE);
		hs     <= (nx >= HS_START) && (nx < HS_END);
		if (nx == HS_START) vs <= (ny >= VS_START) && (ny < VS_END);  // VS changes with HS

		if (nx == 0 && ny == 0) begin       // a new frame: as upstream at the end of a frame
			buffercnt_read <= buffercnt_readnext;
			buffercnt_last <= buffercnt_read;
			orientation    <= orientation_in;
			if (double_size && orientation_in == 0) begin
				videomode <= 3;                // 320*204
			end else begin
				videomode <= (orientation_in == 2) ? 2'd2 : (orientation_in == 1) ? 2'd1 : 2'd0;
			end
		end
	end
end

///////////////////////////// Fast Forward Latch /////////////////////////////////

reg ff_latch = 0;

wire fastforward = joystick_0[9] && !cart_download && !osd_open;

always @(posedge clk_sys) begin : ffwd
	reg last_ffw;
	reg ff_was_held;
	longint ff_count;

	last_ffw <= fastforward;

	if (fastforward)
		ff_count <= ff_count + 1;

	if (~last_ffw & fastforward) begin
		ff_latch <= 0;
		ff_count <= 0;
	end

	if ((last_ffw & ~fastforward)) begin // 64mhz clock, 0.2 seconds
		ff_was_held <= 0;

		if (ff_count < 6400000 && ~ff_was_held) begin
			ff_was_held <= 1;
			ff_latch <= 1;
		end
	end

	fast_forward <= (fastforward | ff_latch);
end

endmodule
