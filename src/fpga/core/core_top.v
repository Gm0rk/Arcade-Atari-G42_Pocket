//
// User core top-level
//
// Instantiated by the real top-level: apf_top
//

`default_nettype none

module core_top (

    //////////////////////////////////////////////////////////////////////////
    // physical connections (see the openFPGA core template for details)
    //////////////////////////////////////////////////////////////////////////
    input   wire            clk_74a,
    input   wire            clk_74b,

    inout   wire    [7:0]   cart_tran_bank2,
    output  wire            cart_tran_bank2_dir,
    inout   wire    [7:0]   cart_tran_bank3,
    output  wire            cart_tran_bank3_dir,
    inout   wire    [7:0]   cart_tran_bank1,
    output  wire            cart_tran_bank1_dir,
    inout   wire    [7:4]   cart_tran_bank0,
    output  wire            cart_tran_bank0_dir,
    inout   wire            cart_tran_pin30,
    output  wire            cart_tran_pin30_dir,
    output  wire            cart_pin30_pwroff_reset,
    inout   wire            cart_tran_pin31,
    output  wire            cart_tran_pin31_dir,

    input   wire            port_ir_rx,
    output  wire            port_ir_tx,
    output  wire            port_ir_rx_disable,

    inout   wire            port_tran_si,
    output  wire            port_tran_si_dir,
    inout   wire            port_tran_so,
    output  wire            port_tran_so_dir,
    inout   wire            port_tran_sck,
    output  wire            port_tran_sck_dir,
    inout   wire            port_tran_sd,
    output  wire            port_tran_sd_dir,

    output  wire    [21:16] cram0_a,
    inout   wire    [15:0]  cram0_dq,
    input   wire            cram0_wait,
    output  wire            cram0_clk,
    output  wire            cram0_adv_n,
    output  wire            cram0_cre,
    output  wire            cram0_ce0_n,
    output  wire            cram0_ce1_n,
    output  wire            cram0_oe_n,
    output  wire            cram0_we_n,
    output  wire            cram0_ub_n,
    output  wire            cram0_lb_n,

    output  wire    [21:16] cram1_a,
    inout   wire    [15:0]  cram1_dq,
    input   wire            cram1_wait,
    output  wire            cram1_clk,
    output  wire            cram1_adv_n,
    output  wire            cram1_cre,
    output  wire            cram1_ce0_n,
    output  wire            cram1_ce1_n,
    output  wire            cram1_oe_n,
    output  wire            cram1_we_n,
    output  wire            cram1_ub_n,
    output  wire            cram1_lb_n,

    output  wire    [12:0]  dram_a,
    output  wire    [1:0]   dram_ba,
    inout   wire    [15:0]  dram_dq,
    output  wire    [1:0]   dram_dqm,
    output  wire            dram_clk,
    output  wire            dram_cke,
    output  wire            dram_ras_n,
    output  wire            dram_cas_n,
    output  wire            dram_we_n,

    output  wire    [16:0]  sram_a,
    inout   wire    [15:0]  sram_dq,
    output  wire            sram_oe_n,
    output  wire            sram_we_n,
    output  wire            sram_ub_n,
    output  wire            sram_lb_n,

    input   wire            vblank,

    output  wire            dbg_tx,
    input   wire            dbg_rx,

    output  wire            user1,
    input   wire            user2,

    inout   wire            aux_sda,
    output  wire            aux_scl,

    output  wire            vpll_feed,

    //////////////////////////////////////////////////////////////////////////
    // logical connections
    //////////////////////////////////////////////////////////////////////////
    output  wire    [23:0]  video_rgb,
    output  wire            video_rgb_clock,
    output  wire            video_rgb_clock_90,
    output  wire            video_de,
    output  wire            video_skip,
    output  wire            video_vs,
    output  wire            video_hs,

    output  wire            audio_mclk,
    input   wire            audio_adc,
    output  wire            audio_dac,
    output  wire            audio_lrck,

    output  wire            bridge_endian_little,
    input   wire    [31:0]  bridge_addr,
    input   wire            bridge_rd,
    output  reg     [31:0]  bridge_rd_data,
    input   wire            bridge_wr,
    input   wire    [31:0]  bridge_wr_data,

    input   wire    [31:0]  cont1_key,
    input   wire    [31:0]  cont2_key,
    input   wire    [31:0]  cont3_key,
    input   wire    [31:0]  cont4_key,
    input   wire    [31:0]  cont1_joy,
    input   wire    [31:0]  cont2_joy,
    input   wire    [31:0]  cont3_joy,
    input   wire    [31:0]  cont4_joy,
    input   wire    [15:0]  cont1_trig,
    input   wire    [15:0]  cont2_trig,
    input   wire    [15:0]  cont3_trig,
    input   wire    [15:0]  cont4_trig
);

//////////////////////////////////////////////////////////////////////////////
//  Atari G42 for Analogue Pocket -- the user core top level
//
//  Road Riot 4WD, Guardians of the 'Hood and Danger Express: the MiSTer
//  core's game system (rtl/g42_core.sv) inside rtl/pocket/g42_pocket.sv,
//  which gives it its memories, loader, controls and reset. This module is
//  the APF side: the PLL, the host commands (core_bridge_cmd), the save slot
//  and Core Settings (rtl/pocket/pocket_nvram.sv), the video output stage
//  and the I2S output (rtl/pocket/pocket_audio.sv).
//
//  One bitstream per game, or one for Guardians of the 'Hood and Danger
//  Express together. Each Quartus revision (RoadRiot4WD.qsf,
//  GuardiansOfTheHood.qsf, DangerExpress.qsf, AtariG42.qsf) defines one of
//  the macros below. A game's macro fixes its configuration bytes (the MRA's
//  <rom index="1">) and the size of the object size table; hardware the game
//  does not have is then removed by synthesis. G42_SYSTEM fixes the bytes
//  the two games share and takes the others from the ROM file's header, so
//  the game is whichever file is loaded; Road Riot's files are refused (its
//  bytes differ in the fixed bits), so its ASIC65 DSP and ADC are still
//  removed, and the object size table is Guardians' (the larger).
//
//  Clock domains: clk_74a (APF bridge, I2S, controller inputs), clk_sys
//  57.272727 MHz (the core), clk_ram 114.545454 MHz (SDRAM controller),
//  clk_vid 7.159091 MHz (video out, one clock per dot). clk_sys, clk_ram and
//  clk_vid come from one PLL and are related; clk_74a is asynchronous to
//  them.
//
//  Copyright (C) 2026 Gm0rk - GPL-3.0-or-later
//////////////////////////////////////////////////////////////////////////////

// The game this bitstream is built for. The bytes are the MRAs'
// <rom index="1">, the same for every set of a game: {game, SLOOP, flags,
// MO palette base, PF palette base, MO colour mask, object count high, low}.
// CFG_MASK: the bits a ROM file must match and the core takes from GAME_CFG;
// the others come from the file's header.
`ifdef G42_GAME_ROADRIOT
	localparam [63:0] GAME_CFG = 64'h00_01_03_02_04_1F_03_40;
	localparam [63:0] CFG_MASK = 64'hFF_FF_FF_FF_FF_FF_FF_FF;
	localparam        PRESCAN  = 1024;     // 832 objects
	localparam        NO_RR    = 0;
`elsif G42_GAME_GUARDIAN
	localparam [63:0] GAME_CFG = 64'h02_02_0C_04_00_3F_12_8E;
	localparam [63:0] CFG_MASK = 64'hFF_FF_FF_FF_FF_FF_FF_FF;
	localparam        PRESCAN  = 5120;     // 4750 objects
	localparam        NO_RR    = 0;
`elsif G42_GAME_DANGEREX
	localparam [63:0] GAME_CFG = 64'h01_00_00_04_00_3F_10_00;
	localparam [63:0] CFG_MASK = 64'hFF_FF_FF_FF_FF_FF_FF_FF;
	localparam        PRESCAN  = 4096;     // 4096 objects
	localparam        NO_RR    = 0;
`elsif G42_SYSTEM
	// Guardians 02_02_0C_04_00_3F_12_8E and Danger Express
	// 01_00_00_04_00_3F_10_00: fixed are the bits they share (game id 7:2,
	// SLOOP but bit 1, flags but bits 3:2, the three palette bytes); open
	// the game id's low bits, SLOOP bit 1 (none or Guardians'), flags 3:2
	// (Guardians' RTS at $080000 and 32768 tiles) and the object count.
	// Road Riot (00_01_03_02_04_1F_03_40) differs in SLOOP bit 0, flags 1:0
	// (the ADC and the ASIC65 DSP) and the palette bytes.
	localparam [63:0] GAME_CFG = 64'h00_00_00_04_00_3F_00_00;
	localparam [63:0] CFG_MASK = 64'hFC_FD_F3_FF_FF_FF_00_00;
	localparam        PRESCAN  = 5120;     // Guardians' 4750 objects, Danger Express's 4096
	localparam        NO_RR    = 1;
`else
	// No game macro: open one of the revisions (Project > Revisions).
	G42_no_game_selected__open_the_RoadRiot4WD_GuardiansOfTheHood_DangerExpress_or_AtariG42_revision no_game ();
	localparam [63:0] GAME_CFG = 64'd0;
	localparam [63:0] CFG_MASK = 64'hFF_FF_FF_FF_FF_FF_FF_FF;
	localparam        PRESCAN  = 5120;
	localparam        NO_RR    = 0;
`endif

// Bring-up status colours while the game is held, and the green block at the
// start of a game (rtl/pocket/g42_pocket.sv). 0 in a release (as the T-Unit
// port's): those frames are black. Set to 1 to diagnose a core that does not
// start.
localparam DEBUG_STATUS = 0;

// ---------------------------------------------------------------------------
// unused Pocket hardware (as the core template)
// ---------------------------------------------------------------------------
assign port_ir_tx         = 1'b0;
assign port_ir_rx_disable = 1'b1;

assign bridge_endian_little = 1'b0;

assign cart_tran_bank3         = 8'hzz;
assign cart_tran_bank3_dir     = 1'b0;
assign cart_tran_bank2         = 8'hzz;
assign cart_tran_bank2_dir     = 1'b0;
assign cart_tran_bank1         = 8'hzz;
assign cart_tran_bank1_dir     = 1'b0;
assign cart_tran_bank0         = 4'hf;
assign cart_tran_bank0_dir     = 1'b1;
assign cart_tran_pin30         = 1'b0;
assign cart_tran_pin30_dir     = 1'bz;
assign cart_pin30_pwroff_reset = 1'b0;
assign cart_tran_pin31         = 1'bz;
assign cart_tran_pin31_dir     = 1'b0;

assign port_tran_so      = 1'bz;
assign port_tran_so_dir  = 1'b0;
assign port_tran_si      = 1'bz;
assign port_tran_si_dir  = 1'b0;
assign port_tran_sck     = 1'bz;
assign port_tran_sck_dir = 1'b0;
assign port_tran_sd      = 1'bz;
assign port_tran_sd_dir  = 1'b0;

assign cram1_a     = 'h0;
assign cram1_dq    = {16{1'bZ}};
assign cram1_clk   = 1'b0;
assign cram1_adv_n = 1'b1;
assign cram1_cre   = 1'b0;
assign cram1_ce0_n = 1'b1;
assign cram1_ce1_n = 1'b1;
assign cram1_oe_n  = 1'b1;
assign cram1_we_n  = 1'b1;
assign cram1_ub_n  = 1'b1;
assign cram1_lb_n  = 1'b1;

assign dbg_tx    = 1'bZ;
assign user1     = 1'bZ;
assign aux_scl   = 1'bZ;
assign vpll_feed = 1'bZ;

// ---------------------------------------------------------------------------
// clocks
// ---------------------------------------------------------------------------
wire clk_sys, clk_ram, clk_vid, clk_vid_90;
wire pll_core_locked;
wire pll_core_locked_s;                    // in clk_74a

mf_pll_g42 mp1 (
	.refclk   ( clk_74a ),
	.rst      ( 1'b0 ),
	.outclk_0 ( clk_sys ),
	.outclk_1 ( clk_ram ),
	.outclk_2 ( clk_vid ),
	.outclk_3 ( clk_vid_90 ),
	.locked   ( pll_core_locked )
);

synch_3 s01 (pll_core_locked, pll_core_locked_s, clk_74a);

// The Pocket starts sending the data slots when Setup is reported, and the
// loader's FIFO cannot hold a ROM image: Setup waits for the SDRAM's
// power-up sequence (about 290 us after the PLL locks).
wire sdram_init_done;
wire sdram_init_done_s;
synch_3 s02 (sdram_init_done, sdram_init_done_s, clk_74a);

// ---------------------------------------------------------------------------
// host commands (core_bridge_cmd, from the template)
// ---------------------------------------------------------------------------
wire            reset_n;
wire    [31:0]  cmd_bridge_rd_data;

wire            status_boot_done  = pll_core_locked_s;
wire            status_setup_done = pll_core_locked_s & sdram_init_done_s;
wire            status_running    = reset_n;

wire            dataslot_requestread;
wire    [15:0]  dataslot_requestread_id;
wire            dataslot_requestread_ack = 1'b1;
wire            dataslot_requestread_ok  = 1'b1;

wire            dataslot_requestwrite;
wire    [15:0]  dataslot_requestwrite_id;
wire    [31:0]  dataslot_requestwrite_size;
wire            dataslot_requestwrite_ack = 1'b1;
wire            dataslot_requestwrite_ok  = 1'b1;

wire            dataslot_update;
wire    [15:0]  dataslot_update_id;
wire    [31:0]  dataslot_update_size;

wire            dataslot_allcomplete;

wire    [31:0]  rtc_epoch_seconds;
wire    [31:0]  rtc_date_bcd;
wire    [31:0]  rtc_time_bcd;
wire            rtc_valid;

wire            savestate_supported   = 1'b0;
wire    [31:0]  savestate_addr        = 32'd0;
wire    [31:0]  savestate_size        = 32'd0;
wire    [31:0]  savestate_maxloadsize = 32'd0;

wire            savestate_start;
wire            savestate_start_ack  = 1'b0;
wire            savestate_start_busy = 1'b0;
wire            savestate_start_ok   = 1'b0;
wire            savestate_start_err  = 1'b0;

wire            savestate_load;
wire            savestate_load_ack  = 1'b0;
wire            savestate_load_busy = 1'b0;
wire            savestate_load_ok   = 1'b0;
wire            savestate_load_err  = 1'b0;

wire            osnotify_inmenu;

// The core never starts a data slot transfer itself.
reg             target_dataslot_read       = 1'b0;
reg             target_dataslot_write      = 1'b0;
reg             target_dataslot_getfile    = 1'b0;
reg             target_dataslot_openfile   = 1'b0;
wire            target_dataslot_ack;
wire            target_dataslot_done;
wire    [2:0]   target_dataslot_err;
reg     [15:0]  target_dataslot_id         = 16'd0;
reg     [31:0]  target_dataslot_slotoffset = 32'd0;
reg     [31:0]  target_dataslot_bridgeaddr = 32'd0;
reg     [31:0]  target_dataslot_length     = 32'd0;
wire    [31:0]  target_buffer_param_struct;
wire    [31:0]  target_buffer_resp_struct;

wire    [9:0]   datatable_addr;
wire            datatable_wren;
wire    [31:0]  datatable_data;
wire    [31:0]  datatable_q;

core_bridge_cmd icb (
	.clk                        ( clk_74a ),
	.reset_n                    ( reset_n ),

	.bridge_endian_little       ( bridge_endian_little ),
	.bridge_addr                ( bridge_addr ),
	.bridge_rd                  ( bridge_rd ),
	.bridge_rd_data             ( cmd_bridge_rd_data ),
	.bridge_wr                  ( bridge_wr ),
	.bridge_wr_data             ( bridge_wr_data ),

	.status_boot_done           ( status_boot_done ),
	.status_setup_done          ( status_setup_done ),
	.status_running             ( status_running ),

	.dataslot_requestread       ( dataslot_requestread ),
	.dataslot_requestread_id    ( dataslot_requestread_id ),
	.dataslot_requestread_ack   ( dataslot_requestread_ack ),
	.dataslot_requestread_ok    ( dataslot_requestread_ok ),

	.dataslot_requestwrite      ( dataslot_requestwrite ),
	.dataslot_requestwrite_id   ( dataslot_requestwrite_id ),
	.dataslot_requestwrite_size ( dataslot_requestwrite_size ),
	.dataslot_requestwrite_ack  ( dataslot_requestwrite_ack ),
	.dataslot_requestwrite_ok   ( dataslot_requestwrite_ok ),

	.dataslot_update            ( dataslot_update ),
	.dataslot_update_id         ( dataslot_update_id ),
	.dataslot_update_size       ( dataslot_update_size ),

	.dataslot_allcomplete       ( dataslot_allcomplete ),

	.rtc_epoch_seconds          ( rtc_epoch_seconds ),
	.rtc_date_bcd               ( rtc_date_bcd ),
	.rtc_time_bcd               ( rtc_time_bcd ),
	.rtc_valid                  ( rtc_valid ),

	.savestate_supported        ( savestate_supported ),
	.savestate_addr             ( savestate_addr ),
	.savestate_size             ( savestate_size ),
	.savestate_maxloadsize      ( savestate_maxloadsize ),

	.savestate_start            ( savestate_start ),
	.savestate_start_ack        ( savestate_start_ack ),
	.savestate_start_busy       ( savestate_start_busy ),
	.savestate_start_ok         ( savestate_start_ok ),
	.savestate_start_err        ( savestate_start_err ),

	.savestate_load             ( savestate_load ),
	.savestate_load_ack         ( savestate_load_ack ),
	.savestate_load_busy        ( savestate_load_busy ),
	.savestate_load_ok          ( savestate_load_ok ),
	.savestate_load_err         ( savestate_load_err ),

	.osnotify_inmenu            ( osnotify_inmenu ),

	.target_dataslot_read       ( target_dataslot_read ),
	.target_dataslot_write      ( target_dataslot_write ),
	.target_dataslot_getfile    ( target_dataslot_getfile ),
	.target_dataslot_openfile   ( target_dataslot_openfile ),

	.target_dataslot_ack        ( target_dataslot_ack ),
	.target_dataslot_done       ( target_dataslot_done ),
	.target_dataslot_err        ( target_dataslot_err ),

	.target_dataslot_id         ( target_dataslot_id ),
	.target_dataslot_slotoffset ( target_dataslot_slotoffset ),
	.target_dataslot_bridgeaddr ( target_dataslot_bridgeaddr ),
	.target_dataslot_length     ( target_dataslot_length ),

	.target_buffer_param_struct ( target_buffer_param_struct ),
	.target_buffer_resp_struct  ( target_buffer_resp_struct ),

	.datatable_addr             ( datatable_addr ),
	.datatable_wren             ( datatable_wren ),
	.datatable_data             ( datatable_data ),
	.datatable_q                ( datatable_q )
);

// ---------------------------------------------------------------------------
// save slot readback and Core Settings (clk_74a)
// ---------------------------------------------------------------------------
wire    [31:0]  nv_rd_data;
wire    [8:0]   nv_baddr;
wire    [31:0]  nv_bq;
wire            svc_test;
wire    [1:0]   sensitivity;

pocket_nvram nvram (
	.clk            ( clk_74a ),
	.bridge_addr    ( bridge_addr ),
	.bridge_rd      ( bridge_rd ),
	.bridge_wr      ( bridge_wr ),
	.bridge_wr_data ( bridge_wr_data ),
	.rd_data        ( nv_rd_data ),
	.nv_addr        ( nv_baddr ),
	.nv_q           ( nv_bq ),
	.dt_addr        ( datatable_addr ),
	.dt_wren        ( datatable_wren ),
	.dt_data        ( datatable_data ),
	.dt_q           ( datatable_q ),
	.svc_test       ( svc_test ),
	.sensitivity    ( sensitivity )
);

// bridge reads: the save slot and the settings, and the host command block
always @(*) begin
	casex (bridge_addr)
	32'h2xxxxxxx: bridge_rd_data = nv_rd_data;
	32'h4xxxxxxx: bridge_rd_data = nv_rd_data;
	32'hF8xxxxxx: bridge_rd_data = cmd_bridge_rd_data;
	default:      bridge_rd_data = 32'd0;
	endcase
end

// ---------------------------------------------------------------------------
// the board
// ---------------------------------------------------------------------------
wire            ce_pix;
wire    [7:0]   vid_r, vid_g, vid_b;
wire            vid_hs, vid_vs, vid_hb, vid_vb;
wire    [15:0]  audio_sys;
wire            running;

g42_pocket #(
	.GAME_CFG     ( GAME_CFG ),
	.CFG_MASK     ( CFG_MASK ),
	.NO_RR        ( NO_RR ),
	.PRESCAN      ( PRESCAN ),
	.DEBUG_STATUS ( DEBUG_STATUS )
) board (
	.clk_74a               ( clk_74a ),
	.bridge_wr             ( bridge_wr ),
	.bridge_addr           ( bridge_addr ),
	.bridge_wr_data        ( bridge_wr_data ),
	.dataslot_requestwrite ( dataslot_requestwrite ),
	.dataslot_allcomplete  ( dataslot_allcomplete ),
	.host_reset            ( ~reset_n ),
	.svc_test              ( svc_test ),
	.sensitivity           ( sensitivity ),
	.cont1_key             ( cont1_key ),
	.cont2_key             ( cont2_key ),
	.cont3_key             ( cont3_key ),
	.cont1_joy             ( cont1_joy ),
	.nv_baddr              ( nv_baddr ),
	.nv_bq                 ( nv_bq ),

	.clk                   ( clk_sys ),
	.clk_ram               ( clk_ram ),
	.pll_locked            ( pll_core_locked ),

	.dram_dq               ( dram_dq ),
	.dram_a                ( dram_a ),
	.dram_ba               ( dram_ba ),
	.dram_dqm              ( dram_dqm ),
	.dram_ras_n            ( dram_ras_n ),
	.dram_cas_n            ( dram_cas_n ),
	.dram_we_n             ( dram_we_n ),
	.dram_cke              ( dram_cke ),
	.sdram_init_done       ( sdram_init_done ),

	.cram0_a               ( cram0_a ),
	.cram0_dq              ( cram0_dq ),
	.cram0_clk             ( cram0_clk ),
	.cram0_adv_n           ( cram0_adv_n ),
	.cram0_cre             ( cram0_cre ),
	.cram0_ce0_n           ( cram0_ce0_n ),
	.cram0_ce1_n           ( cram0_ce1_n ),
	.cram0_oe_n            ( cram0_oe_n ),
	.cram0_we_n            ( cram0_we_n ),
	.cram0_ub_n            ( cram0_ub_n ),
	.cram0_lb_n            ( cram0_lb_n ),

	.sram_a                ( sram_a ),
	.sram_dq               ( sram_dq ),
	.sram_oe_n             ( sram_oe_n ),
	.sram_we_n             ( sram_we_n ),
	.sram_ub_n             ( sram_ub_n ),
	.sram_lb_n             ( sram_lb_n ),

	.ce_pix                ( ce_pix ),
	.vid_r                 ( vid_r ),
	.vid_g                 ( vid_g ),
	.vid_b                 ( vid_b ),
	.vid_hs                ( vid_hs ),
	.vid_vs                ( vid_vs ),
	.vid_hb                ( vid_hb ),
	.vid_vb                ( vid_vb ),
	.audio                 ( audio_sys ),
	.running               ( running )
);

// The SDRAM's clock: clk_ram inverted through a DDIO output, so the chip
// samples each command half a clock after the controller launches it, with
// the same I/O delay on clock and command.
pin_ddio_clk dram_clk_ddio (
	.datain_h ( 1'b0 ),
	.datain_l ( 1'b1 ),
	.outclock ( clk_ram ),
	.dataout  ( dram_clk )
);

// ---------------------------------------------------------------------------
// video (rtl/pocket/pocket_video.sv: VS, HS 4 dots later, DE, RGB 0 outside DE)
// ---------------------------------------------------------------------------
pocket_video video (
	.clk_vid   ( clk_vid ),
	.vid_r     ( vid_r ),
	.vid_g     ( vid_g ),
	.vid_b     ( vid_b ),
	.vid_hs    ( vid_hs ),
	.vid_vs    ( vid_vs ),
	.vid_hb    ( vid_hb ),
	.vid_vb    ( vid_vb ),
	.video_rgb ( video_rgb ),
	.video_de  ( video_de ),
	.video_hs  ( video_hs ),
	.video_vs  ( video_vs )
);

assign video_rgb_clock    = clk_vid;
assign video_rgb_clock_90 = clk_vid_90;
assign video_skip         = 1'b0;

// ---------------------------------------------------------------------------
// audio
// ---------------------------------------------------------------------------
pocket_audio audio (
	.clk_74a    ( clk_74a ),
	.clk        ( clk_sys ),
	.sample     ( audio_sys ),
	.audio_mclk ( audio_mclk ),
	.audio_lrck ( audio_lrck ),
	.audio_dac  ( audio_dac )
);

endmodule

`default_nettype wire
