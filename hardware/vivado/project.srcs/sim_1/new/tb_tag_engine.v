`timescale 1ns / 1ps
// Self-checking testbench for the Tag Engine read and write checkers (tag_engine + axilite + tag_tbl).
//
// Set tb_tag_engine as the simulation top and run all. It prints one line per check
// and a summary; "ALL TESTS PASSED" at the end means every check passed.
//
// The testbench plays three roles:
//   - the CPU on s_axi.
//       Reads: one at a time from tasks; every R beat the CPU takes is logged.
//       Writes: two independent queues, one for AW and one for W beats. A test fills them
//       (q_write), and a driver offers each entry from its "earliest cycle" on and holds it
//       until it is accepted. So a test can put W before, with, or after its AW, or queue
//       many writes back to back. Every B the CPU takes is logged (B log index = write index).
//       While WVALID is low, WLAST is driven to 1 on purpose (a stale value).
//   - a fake MIG on m_axi.
//       Reads: an in-order queue; each read is answered mig_lat cycles after it was accepted;
//       the data of beat b is {address + 8*b, 24'hC0DE00, b}.
//       Writes: logs every AW and W beat it accepts. It answers B in order, mig_blat cycles
//       after both the AW and the last W beat of that write have arrived. AWREADY/WREADY can
//       be held low, randomised, or made to wait on the other channel (aw_wait_w, w_wait_aw).
//   - the software on s_axil (sets tags through the tag window, sets CTRL, reads the
//     fault registers).
// The CPU's write data is {address + 8*beat, 20'hDA7A0, id, beat}, so every W beat says which
// write it belongs to. check_pairing() verifies that the n-th W burst the MIG received belongs
// to the n-th AW it received, so a stray, lost or eaten-by-mistake W burst shows up.
//
// Protocol monitors run all the time and count as failures:
//   - m_axi_arvalid / m_axi_awvalid / m_axi_wvalid must hold (same payload) until accepted,
//   - s_axi_rvalid / s_axi_bvalid must hold (same beat) until the CPU takes it,
//   - the MIG must never have R or B waiting while the engine sends its own SLVERR,
//   - in EAT: w_credit must be 0 and no W may go to the MIG,
//   - always: -1 <= w_credit <= outstanding_w.
// It peeks at dut.state, dut.state_w, dut.outstanding, dut.outstanding_w, dut.w_credit,
// dut.ar_fire and dut.r_done (state numbers: 5 = RESP, 6 = EAT).
//
// Inputs are driven on the falling clock edge, so nothing races with the rising edge.

`default_nettype none
module tb_tag_engine;

    localparam integer LA = 21;                 // AXI-Lite address width
    localparam [LA-1:0] CTRL        = 21'h00_0000;
    localparam [LA-1:0] FAULT_COUNT = 21'h00_0004;
    localparam [LA-1:0] FAULT_ADDR  = 21'h00_0008;
    localparam [LA-1:0] FAULT_INFO  = 21'h00_000C;
    localparam [LA-1:0] WINDOW      = 21'h10_0000;

    // CTRL values (bit0 check_en, bit1 fault_mode = report-only)
    localparam [31:0] CHECK_OFF   = 32'h0;
    localparam [31:0] ENFORCE     = 32'h1;
    localparam [31:0] REPORT_ONLY = 32'h3;

    localparam [1:0] OKAY = 2'b00, SLVERR = 2'b10;
    localparam [2:0] ST_RESP = 3'd5, ST_EAT = 3'd6;

    // heap addresses used by the tests (heap = 0x8400_0000, 4 MB)
    localparam [31:0] HA = 32'h8400_1230;       // granule 0x123, tag set to 5
    localparam [31:0] HB = 32'h8400_3000;       // granule 0x300, tag left at 0
    localparam [31:0] NONHEAP = 32'h8000_0100;  // cached DDR region, not heap
    localparam [31:0] ABOVE   = 32'h8440_0000;  // just past the 4 MB heap

    function [31:0] tagp(input [3:0] t, input [31:0] a);   // put tag t into bits [30:27]
        tagp = (a & 32'h87FF_FFFF) | ({28'd0, t} << 27);
    endfunction
    function [31:0] strip(input [31:0] a);
        strip = a & 32'h87FF_FFFF;
    endfunction
    function [63:0] exp_data(input [31:0] a, input [7:0] b);   // what the fake MIG returns on R
        exp_data = {a + b * 8, 24'hC0DE00, b};
    endfunction
    function [63:0] wdat(input [31:0] a, input [3:0] id, input [7:0] b);   // what the CPU writes
        wdat = {a + b * 8, 20'hDA7A0, id, b};
    endfunction

    // ---------------------------------------------------------------- clock, reset
    reg clk = 0;
    always #3 clk = ~clk;          // 6 ns, about the 166 MHz ui_clk
    reg aresetn = 0;
    integer cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;

    // ---------------------------------------------------------------- CPU side (s_axi)
    reg  [3:0]  s_arid = 0;
    reg  [31:0] s_araddr = 0;
    reg  [7:0]  s_arlen = 0;
    reg         s_arvalid = 0;
    wire        s_arready;
    reg         s_rready = 1;
    wire [3:0]  s_rid;
    wire [63:0] s_rdata;
    wire [1:0]  s_rresp;
    wire        s_rlast, s_rvalid;

    reg  [3:0]  s_awid = 0;
    reg  [31:0] s_awaddr = 0;
    reg  [7:0]  s_awlen = 0;
    reg         s_awvalid = 0;
    wire        s_awready;
    reg  [63:0] s_wdata = 0;
    reg         s_wlast = 1;
    reg         s_wvalid = 0;
    wire        s_wready;
    reg         s_bready = 1;
    wire [3:0]  s_bid;
    wire [1:0]  s_bresp;
    wire        s_bvalid;

    // ---------------------------------------------------------------- MIG side (m_axi)
    wire [3:0]  m_arid;
    wire [31:0] m_araddr;
    wire [7:0]  m_arlen;
    wire [2:0]  m_arsize;
    wire [1:0]  m_arburst;
    wire        m_arlock;
    wire [3:0]  m_arcache, m_arqos;
    wire [2:0]  m_arprot;
    wire        m_arvalid;
    wire        m_arready;
    wire        m_rready;
    wire [3:0]  m_rid;
    wire [63:0] m_rdata;
    wire        m_rlast, m_rvalid;
    wire [3:0]  m_awid;
    wire [31:0] m_awaddr;
    wire [7:0]  m_awlen;
    wire [2:0]  m_awsize, m_awprot;
    wire [1:0]  m_awburst;
    wire        m_awlock, m_awvalid, m_awready;
    wire [3:0]  m_awcache, m_awqos;
    wire [63:0] m_wdata;
    wire [7:0]  m_wstrb;
    wire        m_wlast, m_wvalid, m_wready;
    wire        m_bready, m_bvalid;
    wire [3:0]  m_bid;

    // ---------------------------------------------------------------- software side (s_axil)
    reg  [LA-1:0] l_awaddr = 0;
    reg           l_awvalid = 0;
    wire          l_awready;
    reg  [31:0]   l_wdata = 0;
    reg           l_wvalid = 0;
    wire          l_wready;
    wire [1:0]    l_bresp;
    wire          l_bvalid;
    reg           l_bready = 0;
    reg  [LA-1:0] l_araddr = 0;
    reg           l_arvalid = 0;
    wire          l_arready;
    wire [31:0]   l_rdata;
    wire [1:0]    l_rresp;
    wire          l_rvalid;
    reg           l_rready = 0;

    // ---------------------------------------------------------------- write-side state (declared before use)
    localparam integer WN = 1024;
    // CPU AW queue
    reg  [3:0]  ca_id   [0:WN-1];
    reg  [31:0] ca_addr [0:WN-1];
    reg  [7:0]  ca_len  [0:WN-1];
    integer     ca_t    [0:WN-1];      // earliest cycle the AW is offered
    integer     ca_h = 0, ca_n = 0;
    // CPU W queue (one entry per beat)
    reg  [63:0] cw_data [0:WN-1];
    reg         cw_last [0:WN-1];
    integer     cw_t    [0:WN-1];
    integer     cw_hs_cyc [0:WN-1];    // cycle the engine accepted the beat
    integer     cw_h = 0, cw_n = 0;
    // CPU B log
    integer     bn = 0;
    reg  [3:0]  bl_id   [0:WN-1];
    reg  [1:0]  bl_resp [0:WN-1];
    integer     bl_cyc  [0:WN-1];
    // fake MIG, write side
    reg         mig_aw_en = 1, mig_w_en = 1;
    reg         aw_wait_w = 0;         // 1: AWREADY only while WVALID is high
    reg         w_wait_aw = 0;         // 1: WREADY only once this burst's AW was accepted
    integer     mig_blat = 4;
    integer     maw_n = 0;
    reg  [3:0]  maw_id   [0:WN-1];
    reg  [31:0] maw_addr [0:WN-1];
    reg  [7:0]  maw_len  [0:WN-1];
    integer     maw_cyc  [0:WN-1];
    integer     mw_n = 0;              // W beats received
    reg  [63:0] mw_data [0:WN-1];
    reg         mw_last [0:WN-1];
    integer     mwb_n = 0;             // W bursts completed
    integer     mwb_cyc [0:WN-1];
    integer     mb_h = 0;              // next write to answer on B
    // random stalls
    reg         rand_stall = 0;
    integer     seed_s = 1234;

    // ---------------------------------------------------------------- DUT
    tag_engine dut (
        .aclk(clk), .aresetn(aresetn),
        // s_axi write channels
        .s_axi_awid(s_awid), .s_axi_awaddr(s_awaddr), .s_axi_awlen(s_awlen), .s_axi_awsize(3'd2),
        .s_axi_awburst(2'b01), .s_axi_awlock(1'b0), .s_axi_awcache(4'd0), .s_axi_awprot(3'd0),
        .s_axi_awqos(4'd0), .s_axi_awvalid(s_awvalid), .s_axi_awready(s_awready),
        .s_axi_wdata(s_wdata), .s_axi_wstrb(8'h0F), .s_axi_wlast(s_wlast), .s_axi_wvalid(s_wvalid),
        .s_axi_wready(s_wready),
        .s_axi_bready(s_bready), .s_axi_bid(s_bid), .s_axi_bresp(s_bresp), .s_axi_bvalid(s_bvalid),
        // s_axi read channels
        .s_axi_arid(s_arid), .s_axi_araddr(s_araddr), .s_axi_arlen(s_arlen), .s_axi_arsize(3'd2),
        .s_axi_arburst(2'b01), .s_axi_arlock(1'b0), .s_axi_arcache(4'd0), .s_axi_arprot(3'd0),
        .s_axi_arqos(4'd0), .s_axi_arvalid(s_arvalid), .s_axi_arready(s_arready),
        .s_axi_rready(s_rready), .s_axi_rid(s_rid), .s_axi_rdata(s_rdata), .s_axi_rresp(s_rresp),
        .s_axi_rlast(s_rlast), .s_axi_rvalid(s_rvalid),
        // m_axi write channels
        .m_axi_awid(m_awid), .m_axi_awaddr(m_awaddr), .m_axi_awlen(m_awlen), .m_axi_awsize(m_awsize),
        .m_axi_awburst(m_awburst), .m_axi_awlock(m_awlock), .m_axi_awcache(m_awcache),
        .m_axi_awprot(m_awprot), .m_axi_awqos(m_awqos), .m_axi_awvalid(m_awvalid),
        .m_axi_awready(m_awready),
        .m_axi_wdata(m_wdata), .m_axi_wstrb(m_wstrb), .m_axi_wlast(m_wlast), .m_axi_wvalid(m_wvalid),
        .m_axi_wready(m_wready),
        .m_axi_bready(m_bready), .m_axi_bid(m_bid), .m_axi_bresp(2'b00), .m_axi_bvalid(m_bvalid),
        // m_axi read channels
        .m_axi_arid(m_arid), .m_axi_araddr(m_araddr), .m_axi_arlen(m_arlen), .m_axi_arsize(m_arsize),
        .m_axi_arburst(m_arburst), .m_axi_arlock(m_arlock), .m_axi_arcache(m_arcache),
        .m_axi_arprot(m_arprot), .m_axi_arqos(m_arqos), .m_axi_arvalid(m_arvalid),
        .m_axi_arready(m_arready),
        .m_axi_rready(m_rready), .m_axi_rid(m_rid), .m_axi_rdata(m_rdata), .m_axi_rresp(2'b00),
        .m_axi_rlast(m_rlast), .m_axi_rvalid(m_rvalid),
        // control port
        .s_axil_awaddr(l_awaddr), .s_axil_awprot(3'd0), .s_axil_awvalid(l_awvalid),
        .s_axil_awready(l_awready),
        .s_axil_wdata(l_wdata), .s_axil_wstrb(4'hF), .s_axil_wvalid(l_wvalid), .s_axil_wready(l_wready),
        .s_axil_bresp(l_bresp), .s_axil_bvalid(l_bvalid), .s_axil_bready(l_bready),
        .s_axil_araddr(l_araddr), .s_axil_arprot(3'd0), .s_axil_arvalid(l_arvalid),
        .s_axil_arready(l_arready),
        .s_axil_rdata(l_rdata), .s_axil_rresp(l_rresp), .s_axil_rvalid(l_rvalid), .s_axil_rready(l_rready)
    );

    // ---------------------------------------------------------------- fake MIG, read side
    // In-order queue of accepted reads; each is answered mig_lat cycles after it was accepted.
    localparam integer QN = 64;
    reg  [3:0]  q_id   [0:QN-1];
    reg  [31:0] q_addr [0:QN-1];
    reg  [7:0]  q_len  [0:QN-1];
    integer     q_t    [0:QN-1];
    integer     q_head = 0, q_tail = 0;
    reg  [7:0]  beat = 0;
    reg         mig_ar_en = 1;           // drives m_axi_arready
    integer     mig_lat = 4;
    integer     mig_ar_count = 0;        // reads the MIG has accepted
    reg  [31:0] mig_last_addr = 0;

    wire q_nonempty = (q_head != q_tail);
    wire [5:0] qh = q_head % QN;
    assign m_arready = mig_ar_en;
    assign m_rvalid  = q_nonempty && (cycle >= q_t[qh] + mig_lat);
    assign m_rid     = q_id[qh];
    assign m_rdata   = exp_data(q_addr[qh], beat);
    assign m_rlast   = (beat == q_len[qh]);

    always @(posedge clk) begin
        if (m_arvalid && m_arready) begin
            q_id  [q_tail % QN] <= m_arid;
            q_addr[q_tail % QN] <= m_araddr;
            q_len [q_tail % QN] <= m_arlen;
            q_t   [q_tail % QN] <= cycle;
            q_tail        <= q_tail + 1;
            mig_ar_count  <= mig_ar_count + 1;
            mig_last_addr <= m_araddr;
        end
        if (m_rvalid && m_rready) begin
            if (m_rlast) begin
                beat   <= 0;
                q_head <= q_head + 1;
            end else
                beat <= beat + 1;
        end
    end

    // ---------------------------------------------------------------- fake MIG, write side
    // A slave may make AWREADY wait for WVALID or WREADY wait for the AW (ready may depend on
    // valid), so both orders are modelled. B for write j goes out once AW j and the last beat of
    // W burst j have both arrived, mig_blat cycles after the later of the two.
    wire mb_have = (mb_h < maw_n) && (mb_h < mwb_n);
    assign m_awready = mig_aw_en && (!aw_wait_w || m_wvalid);
    assign m_wready  = mig_w_en  && (!w_wait_aw || maw_n > mwb_n);
    assign m_bvalid  = mb_have &&
                       (cycle >= ((maw_cyc[mb_h] > mwb_cyc[mb_h]) ? maw_cyc[mb_h] : mwb_cyc[mb_h]) + mig_blat);
    assign m_bid     = maw_id[mb_h];

    always @(posedge clk) begin
        if (m_awvalid && m_awready) begin
            maw_id  [maw_n] <= m_awid;
            maw_addr[maw_n] <= m_awaddr;
            maw_len [maw_n] <= m_awlen;
            maw_cyc [maw_n] <= cycle;
            maw_n <= maw_n + 1;
        end
        if (m_wvalid && m_wready) begin
            mw_data[mw_n] <= m_wdata;
            mw_last[mw_n] <= m_wlast;
            mw_n <= mw_n + 1;
            if (m_wlast) begin
                mwb_cyc[mwb_n] <= cycle;
                mwb_n <= mwb_n + 1;
            end
        end
        if (m_bvalid && m_bready) mb_h <= mb_h + 1;
    end

    // ---------------------------------------------------------------- CPU write driver
    // Offers the head of each queue from its earliest cycle on and holds it until accepted.
    reg aw_hs = 0, w_hs = 0;
    always @(posedge clk) begin
        aw_hs <= s_awvalid && s_awready;
        w_hs  <= s_wvalid && s_wready;
        if (s_wvalid && s_wready) cw_hs_cyc[cw_h] <= cycle;
    end
    always @(negedge clk) begin
        if (aw_hs) ca_h = ca_h + 1;
        if (w_hs)  cw_h = cw_h + 1;
        if (ca_h < ca_n && cycle >= ca_t[ca_h]) begin
            s_awid = ca_id[ca_h]; s_awaddr = ca_addr[ca_h]; s_awlen = ca_len[ca_h]; s_awvalid = 1;
        end else
            s_awvalid = 0;
        if (cw_h < cw_n && cycle >= cw_t[cw_h]) begin
            s_wdata = cw_data[cw_h]; s_wlast = cw_last[cw_h]; s_wvalid = 1;
        end else begin
            s_wdata = 64'hBAD0_BAD0_BAD0_BAD0; s_wlast = 1; s_wvalid = 0;   // stale WLAST = 1 on purpose
        end
    end

    // random MIG stalls and CPU B back-pressure (only while rand_stall = 1)
    always @(negedge clk)
        if (rand_stall) begin
            mig_aw_en = ({$random(seed_s)} % 4) != 0;
            mig_w_en  = ({$random(seed_s)} % 4) != 0;
            s_bready  = ({$random(seed_s)} % 3) != 0;
        end

    // ---------------------------------------------------------------- R log and B log
    localparam integer RN = 1024;
    integer     rn = 0;
    reg  [3:0]  rl_id   [0:RN-1];
    reg  [1:0]  rl_resp [0:RN-1];
    reg         rl_last [0:RN-1];
    reg  [63:0] rl_data [0:RN-1];
    integer     rl_cyc  [0:RN-1];
    always @(posedge clk) begin
        if (s_rvalid && s_rready) begin
            rl_id[rn]   <= s_rid;
            rl_resp[rn] <= s_rresp;
            rl_last[rn] <= s_rlast;
            rl_data[rn] <= s_rdata;
            rl_cyc[rn]  <= cycle;
            rn <= rn + 1;
        end
        if (s_bvalid && s_bready) begin
            bl_id[bn]   <= s_bid;
            bl_resp[bn] <= s_bresp;
            bl_cyc[bn]  <= cycle;
            bn <= bn + 1;
        end
    end

    // ---------------------------------------------------------------- protocol monitors
    integer proto_err = 0;
    integer coincide = 0;                     // cycles with ar_fire and r_done together
    integer eaten = 0;                        // W beats the engine ate in EAT
    integer cov_neg = 0;                      // cycles with w_credit = -1
    integer cov_owed = 0;                     // W beats passed while a checked AW waited
    reg        p_mv = 0, p_mrdy = 0, p_sv = 0, p_srdy = 0;
    reg [31:0] p_maddr = 0;
    reg [3:0]  p_sid = 0;
    reg [1:0]  p_sresp = 0;
    reg [63:0] p_sdata = 0;
    reg        p_slast = 0;
    reg        p_awv = 0, p_awr = 0, p_wv = 0, p_wr = 0, p_bv = 0, p_br = 0;
    reg [31:0] p_awa = 0;
    reg [3:0]  p_awi = 0, p_bi = 0;
    reg [63:0] p_wd = 0;
    reg        p_wl = 0;
    reg [1:0]  p_brs = 0;
    always @(posedge clk) begin
        if (aresetn) begin
            // read side
            if (p_mv && !p_mrdy && (!m_arvalid || m_araddr !== p_maddr)) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  m_axi_arvalid dropped or address changed before arready (t=%0t ns)", $time);
            end
            if (p_sv && !p_srdy && (!s_rvalid || s_rid !== p_sid || s_rresp !== p_sresp ||
                                    s_rdata !== p_sdata || s_rlast !== p_slast)) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  s_axi R beat changed or dropped before rready (t=%0t ns)", $time);
            end
            if (dut.state == ST_RESP && m_rvalid) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  MIG has read data waiting while the engine sends SLVERR (t=%0t ns)", $time);
            end
            if (dut.ar_fire && dut.r_done) coincide = coincide + 1;
            // write side
            if (p_awv && !p_awr && (!m_awvalid || m_awaddr !== p_awa || m_awid !== p_awi)) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  m_axi_awvalid dropped or AW changed before awready (t=%0t ns)", $time);
            end
            if (p_wv && !p_wr && (!m_wvalid || m_wdata !== p_wd || m_wlast !== p_wl)) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  m_axi_wvalid dropped or W beat changed before wready (t=%0t ns)", $time);
            end
            if (p_bv && !p_br && (!s_bvalid || s_bid !== p_bi || s_bresp !== p_brs)) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  s_axi B changed or dropped before bready (t=%0t ns)", $time);
            end
            if (dut.state_w == ST_RESP && m_bvalid) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  MIG has a B waiting while the engine sends SLVERR (t=%0t ns)", $time);
            end
            if (dut.state_w == ST_EAT && dut.w_credit !== 4'd0) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  in EAT with w_credit = %0d, not 0 (t=%0t ns)", $signed(dut.w_credit), $time);
            end
            if (dut.state_w == ST_EAT && m_wvalid) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  W offered to the MIG while in EAT (t=%0t ns)", $time);
            end
            if ($signed(dut.w_credit) < -1 ||
                $signed(dut.w_credit) > $signed({1'b0, dut.outstanding_w})) begin
                proto_err = proto_err + 1;
                $display("  PROTOCOL  w_credit = %0d out of range (-1 .. outstanding_w = %0d) (t=%0t ns)",
                         $signed(dut.w_credit), dut.outstanding_w, $time);
            end
            if (dut.state_w == ST_EAT && s_wvalid && s_wready) eaten = eaten + 1;
            if (dut.w_credit === 4'hF) cov_neg = cov_neg + 1;
            if ((dut.state_w == 3'd1 || dut.state_w == 3'd2 || dut.state_w == 3'd4) &&
                m_wvalid && m_wready) cov_owed = cov_owed + 1;
        end
        p_mv <= m_arvalid;  p_mrdy <= m_arready;  p_maddr <= m_araddr;
        p_sv <= s_rvalid;   p_srdy <= s_rready;   p_sid <= s_rid;
        p_sresp <= s_rresp; p_sdata <= s_rdata;   p_slast <= s_rlast;
        p_awv <= m_awvalid; p_awr <= m_awready;   p_awa <= m_awaddr;  p_awi <= m_awid;
        p_wv <= m_wvalid;   p_wr <= m_wready;     p_wd <= m_wdata;    p_wl <= m_wlast;
        p_bv <= s_bvalid;   p_br <= s_bready;     p_bi <= s_bid;      p_brs <= s_bresp;
    end

    // ---------------------------------------------------------------- bookkeeping
    integer checks = 0;
    integer errors = 0;
    task check(input [8*72-1:0] what, input [63:0] got, input [63:0] exp);
        begin
            checks = checks + 1;
            if (got === exp)
                $display("  ok    %0s: 0x%0h", what, got);
            else begin
                errors = errors + 1;
                $display("  FAIL  %0s: got 0x%0h, expected 0x%0h   (t=%0t ns)", what, got, exp, $time);
            end
        end
    endtask

    integer wait_cycles;
    task tick_or_hang(input [8*64-1:0] what);
        begin
            @(negedge clk);
            wait_cycles = wait_cycles + 1;
            if (wait_cycles > 200) begin
                $display("  HANG  waiting for %0s for 200 cycles (t=%0t ns)", what, $time);
                $display("        dut.state=%0d outstanding=%0d | dut.state_w=%0d outstanding_w=%0d w_credit=%0d",
                         dut.state, dut.outstanding, dut.state_w, dut.outstanding_w, $signed(dut.w_credit));
                $display("        CPU: AW queue %0d/%0d awvalid=%0d awready=%0d | W queue %0d/%0d wvalid=%0d wready=%0d | B taken %0d",
                         ca_h, ca_n, s_awvalid, s_awready, cw_h, cw_n, s_wvalid, s_wready, bn);
                $display("        MIG: AWs %0d, W bursts %0d, Bs sent %0d", maw_n, mwb_n, mb_h);
                $display("SIMULATION STOPPED: %0d errors before the hang", errors + proto_err + 1);
                $finish;
            end
        end
    endtask

    // ---------------------------------------------------------------- AXI-Lite tasks (software)
    reg aw_done, w_done;
    task l_write(input [LA-1:0] addr, input [31:0] data);
        begin
            @(negedge clk);
            l_awaddr = addr; l_awvalid = 1; l_wdata = data; l_wvalid = 1; l_bready = 1;
            aw_done = 0; w_done = 0; wait_cycles = 0;
            while (!(aw_done && w_done)) begin
                if (l_awvalid && l_awready) aw_done = 1;
                if (l_wvalid  && l_wready)  w_done  = 1;
                tick_or_hang("s_axil AWREADY/WREADY");
                if (aw_done) l_awvalid = 0;
                if (w_done)  l_wvalid  = 0;
            end
            wait_cycles = 0;
            while (!l_bvalid) tick_or_hang("s_axil BVALID");
            @(negedge clk);
            l_bready = 0;
        end
    endtask

    task l_read(input [LA-1:0] addr, output [31:0] data);
        begin
            @(negedge clk);
            l_araddr = addr; l_arvalid = 1; l_rready = 1;
            wait_cycles = 0;
            while (!l_arready) tick_or_hang("s_axil ARREADY");
            @(negedge clk);
            l_arvalid = 0;
            wait_cycles = 0;
            while (!l_rvalid) tick_or_hang("s_axil RVALID");
            data = l_rdata;
            @(negedge clk);
            l_rready = 0;
        end
    endtask

    // ---------------------------------------------------------------- CPU read tasks
    // cpu_ar: offer one read address and return once it is accepted. Must be called
    // right after a falling edge (every task here ends on one), so back-to-back calls
    // keep ARVALID high continuously. t_offer = cycle count when it was offered.
    task cpu_ar(input [3:0] id, input [31:0] addr, input [7:0] len, output integer t_offer);
        begin
            s_arid = id; s_araddr = addr; s_arlen = len; s_arvalid = 1;
            t_offer = cycle;
            #1;                              // let the DUT's combinational arready settle
            wait_cycles = 0;
            while (!s_arready) tick_or_hang("s_axi ARREADY");
            @(negedge clk);                  // handshake happened at the rising edge before this
            s_arvalid = 0;
        end
    endtask

    // wait until the read with this ID (logged at index >= from) has its last beat
    task wait_done(input [3:0] id, input integer from, output integer i_first, output integer i_last);
        integer k;
        begin
            i_first = -1; i_last = -1; wait_cycles = 0;
            while (i_last < 0) begin
                for (k = from; k < rn; k = k + 1)
                    if (rl_id[k] === id) begin
                        if (i_first < 0) i_first = k;
                        if (rl_last[k] && i_last < 0) i_last = k;
                    end
                if (i_last < 0) tick_or_hang("s_axi R last beat");
            end
        end
    endtask

    // one complete single-beat read; returns data, response and latency
    // (cycles from offering the address to the cycle the data was taken)
    integer t_off, i0, i1, from0;
    task cpu_read(input [3:0] id, input [31:0] addr, output [63:0] data, output [1:0] resp,
                  output integer lat);
        begin
            from0 = rn;
            cpu_ar(id, addr, 8'd0, t_off);
            wait_done(id, from0, i0, i1);
            data = rl_data[i0];
            resp = rl_resp[i0];
            lat  = rl_cyc[i0] - t_off;
            if (i0 != i1) begin
                errors = errors + 1;
                $display("  FAIL  single-beat read %0d returned more than one beat", id);
            end
        end
    endtask

    // ---------------------------------------------------------------- CPU write tasks
    // q_write: queue one write and return at once. Its AW is offered from (next cycle + aw_dly),
    // its W beats from (next cycle + w_dly). W before AW: aw_dly > w_dly. Delays must be >= 0.
    task q_write(input [3:0] id, input [31:0] addr, input [7:0] len,
                 input integer aw_dly, input integer w_dly);
        integer b, t0;
        begin
            t0 = cycle + 1;
            ca_id[ca_n] = id; ca_addr[ca_n] = addr; ca_len[ca_n] = len; ca_t[ca_n] = t0 + aw_dly;
            for (b = 0; b <= len; b = b + 1) begin
                cw_data[cw_n] = wdat(strip(addr), id, b);
                cw_last[cw_n] = (b == len);
                cw_t[cw_n]    = t0 + w_dly;
                cw_n = cw_n + 1;
            end
            ca_n = ca_n + 1;
        end
    endtask

    // wait until the CPU has taken n B responses in total (hang = 200 cycles without progress)
    task wait_b(input integer n);
        integer last;
        begin
            wait_cycles = 0; last = bn;
            while (bn < n) begin
                tick_or_hang("s_axi B");
                if (bn != last) begin last = bn; wait_cycles = 0; end
            end
        end
    endtask

    // one complete write on an idle bus; returns BRESP and latency
    // (cycles from offering the AW to the cycle the B was taken)
    integer wi;
    task cpu_write(input [3:0] id, input [31:0] addr, input [7:0] len,
                   input integer aw_dly, input integer w_dly, output [1:0] resp, output integer lat);
        begin
            wi = ca_n;
            q_write(id, addr, len, aw_dly, w_dly);
            wait_b(wi + 1);
            resp = bl_resp[wi];
            lat  = bl_cyc[wi] - ca_t[wi];
            if (bl_id[wi] !== id) begin
                errors = errors + 1;
                $display("  FAIL  B for write %0d has BID %0d, expected %0d", wi, bl_id[wi], id);
            end
        end
    endtask

    // every W burst the MIG received must belong to the AW it received in the same position
    task check_pairing(output integer bad);
        integer j, k, b;
        begin
            bad = 0; j = 0; b = 0;
            for (k = 0; k < mw_n; k = k + 1) begin
                if (j >= maw_n || mw_data[k] !== wdat(maw_addr[j], maw_id[j], b) ||
                    mw_last[k] !== (b == maw_len[j])) begin
                    if (bad == 0)
                        $display("  FAIL  MIG W beat %0d (burst %0d beat %0d): data 0x%0h last %0d, AW addr 0x%0h id %0d",
                                 k, j, b, mw_data[k], mw_last[k], maw_addr[j], maw_id[j]);
                    bad = bad + 1;
                end
                if (mw_last[k]) begin j = j + 1; b = 0; end else b = b + 1;
            end
            if (j != maw_n) begin
                if (bad == 0) $display("  FAIL  MIG has %0d AWs but %0d complete W bursts", maw_n, j);
                bad = bad + 1;
            end
        end
    endtask

    // ---------------------------------------------------------------- stress (writes + reads)
    reg  [31:0] st_waddr [0:63];
    reg  [3:0]  st_wid   [0:63];
    reg         st_wbad  [0:63];
    reg  [7:0]  s_len;
    reg  [31:0] s_radr, s_v;
    reg  [1:0]  s_rr;
    reg  [63:0] s_rd;
    integer     s_i, s_k, s_j, s_i0, s_ma, s_e0, s_nexp, s_rexp, s_rbad, s_bad, s_lat;
    integer     seed_t = 99;
    task stress(input enforce);
        begin
            s_i0 = ca_n; s_ma = maw_n; s_e0 = eaten;
            s_nexp = 0; s_rexp = 0; s_rbad = 0;
            rand_stall = 1;
            for (s_i = 0; s_i < 64; s_i = s_i + 1) begin
                s_k = {$random(seed_t)} % 8;
                s_len = 0;
                case (s_k)
                    0, 1, 2, 3: begin
                        st_waddr[s_i] = NONHEAP + 32'h1000 + 64 * s_i;          // bypass, 1-4 beats
                        s_len = {$random(seed_t)} % 4;
                    end
                    4, 5:    st_waddr[s_i] = tagp(5, HA);                       // checked, match
                    6:       st_waddr[s_i] = tagp(0, HB);                       // checked, match
                    default: st_waddr[s_i] = tagp(9, HA);                       // checked, wrong tag
                endcase
                st_wbad[s_i] = (s_k == 7);
                if (s_k == 7) s_nexp = s_nexp + 1;
                st_wid[s_i] = s_i % 16;
                q_write(st_wid[s_i], st_waddr[s_i], s_len, {$random(seed_t)} % 3, {$random(seed_t)} % 5);
                if (s_i % 4 == 3) begin
                    // a read while the writes are in flight
                    case ((s_i / 4) % 3)
                        0: s_radr = NONHEAP + 32'h40;
                        1: s_radr = tagp(5, HA);
                        default: s_radr = tagp(9, HA);                          // wrong tag
                    endcase
                    cpu_read(4'd15, s_radr, s_rd, s_rr, s_lat);
                    if ((s_i / 4) % 3 == 2) begin
                        s_rexp = s_rexp + 1;
                        if (s_rr !== (enforce ? SLVERR : OKAY)) s_rbad = s_rbad + 1;
                        if (!enforce && s_rd !== exp_data(strip(s_radr), 0)) s_rbad = s_rbad + 1;
                    end else if (s_rr !== OKAY || s_rd !== exp_data(strip(s_radr), 0))
                        s_rbad = s_rbad + 1;
                end else
                    repeat ({$random(seed_t)} % 3) @(negedge clk);
            end
            @(negedge clk);
            rand_stall = 0;
            mig_aw_en = 1; mig_w_en = 1; s_bready = 1;
            wait_b(s_i0 + 64);
            repeat (10) @(negedge clk);

            // every write: B in order, right ID, right response
            s_bad = 0;
            for (s_i = 0; s_i < 64; s_i = s_i + 1)
                if (bl_id[s_i0 + s_i] !== st_wid[s_i] ||
                    bl_resp[s_i0 + s_i] !== ((enforce && st_wbad[s_i]) ? SLVERR : OKAY)) begin
                    if (s_bad < 5)
                        $display("  FAIL  stress write %0d (addr 0x%0h): BID %0d BRESP %0d", s_i,
                                 st_waddr[s_i], bl_id[s_i0 + s_i], bl_resp[s_i0 + s_i]);
                    s_bad = s_bad + 1;
                end
            check("stress: every write's B in order, right BID and BRESP", s_bad, 0);
            // the MIG got exactly the writes that should get through, in order
            s_bad = 0; s_j = s_ma;
            for (s_i = 0; s_i < 64; s_i = s_i + 1)
                if (!(enforce && st_wbad[s_i])) begin
                    if (maw_addr[s_j] !== strip(st_waddr[s_i]) || maw_id[s_j] !== st_wid[s_i]) s_bad = s_bad + 1;
                    s_j = s_j + 1;
                end
            check("stress: MIG got the right AWs in order", s_bad, 0);
            check("stress: MIG write count", maw_n - s_ma, enforce ? 64 - s_nexp : 64);
            check_pairing(s_bad);
            check("stress: every W burst at the MIG belongs to its AW", s_bad, 0);
            check("stress: W bursts eaten", eaten - s_e0, enforce ? s_nexp : 0);
            check("stress: reads correct", s_rbad, 0);
            l_read(FAULT_COUNT, s_v);
            check("stress: FAULT_COUNT (wrong-tag writes + reads)", s_v, s_nexp + s_rexp);
            check("outstanding_w back to 0", dut.outstanding_w, 0);
            check("w_credit back to 0", dut.w_credit, 0);
            $display("  info  %0d wrong-tag writes, %0d wrong-tag reads; w_credit was -1 in %0d cycles;",
                     s_nexp, s_rexp, cov_neg);
            $display("        %0d W beats passed while a checked AW was waiting", cov_owed);
        end
    endtask

    // ---------------------------------------------------------------- tests
    reg [63:0] d;
    reg [31:0] v;
    reg [1:0]  r;
    integer lat, lat_bypass, lat_checked, mc, i, k, n, from, ia, ib, fa, fb, nbad, t;
    integer lat_bypass_w, lat_checked_w, ma, mb, mw0, e0, cw0, wb;   // wb: a write's index (cpu_read clobbers i0)
    reg [31:0] st_addr [0:63];
    reg [3:0]  st_id   [0:63];

    initial begin
        $display("=== tb_tag_engine: read checker ===");
        repeat (5) @(negedge clk);
        aresetn = 1;
        repeat (3) @(negedge clk);

        // tags: granule of HA = 5, granule of HB = 0. In simulation the BRAM starts as X
        // (unknown), not 0 as on the board, so HB's tag is written explicitly.
        l_write(WINDOW + 4 * HA[21:4], 32'h5);
        l_write(WINDOW + 4 * HB[21:4], 32'h0);
        l_read (WINDOW + 4 * HA[21:4], v);
        check("setup: tag of HA's granule", v, 5);

        // ------------------------------------------------ 1. check off
        $display("[1] check_en = 0: a heap read with a wrong tag passes untouched");
        l_write(CTRL, CHECK_OFF);
        mc = mig_ar_count;
        cpu_read(4'd1, tagp(3, HA), d, r, lat_bypass);
        check("RRESP", r, OKAY);
        check("data", d, exp_data(HA, 0));
        check("MIG got the stripped address", mig_last_addr, HA);
        check("MIG reads", mig_ar_count - mc, 1);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 0);

        // ------------------------------------------------ 2. non-heap reads with checking on
        $display("[2] check_en = 1: non-heap reads bypass the check with no extra delay");
        l_write(CTRL, ENFORCE);
        cpu_read(4'd2, tagp(7, NONHEAP), d, r, lat);
        check("cached-region read: RRESP", r, OKAY);
        check("cached-region read: data", d, exp_data(NONHEAP, 0));
        check("cached-region read: same latency as bypass", lat, lat_bypass);
        cpu_read(4'd2, tagp(7, ABOVE), d, r, lat);
        check("read just above the 4 MB heap: RRESP", r, OKAY);
        check("read just above the 4 MB heap: same latency", lat, lat_bypass);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 0);

        // ------------------------------------------------ 3. matching tag
        $display("[3] heap read with the matching tag is forwarded");
        mc = mig_ar_count;
        cpu_read(4'd3, tagp(5, HA), d, r, lat_checked);
        check("RRESP", r, OKAY);
        check("data", d, exp_data(HA, 0));
        check("MIG got the stripped address", mig_last_addr, HA);
        check("MIG reads", mig_ar_count - mc, 1);
        cpu_read(4'd3, tagp(0, HB), d, r, lat);
        check("tag 0 pointer on a tag-0 granule: RRESP", r, OKAY);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 0);
        $display("  info  read latency: bypass %0d cycles, checked %0d cycles (+%0d)",
                 lat_bypass, lat_checked, lat_checked - lat_bypass);
        check("extra cycles for a checked read", lat_checked - lat_bypass, 3);

        // ------------------------------------------------ 3b. MIG not ready in FWD
        $display("[3b] MIG holds arready low while the engine forwards a checked read");
        mig_ar_en = 0;
        from = rn;
        s_arid = 4'd4; s_araddr = tagp(5, HA); s_arlen = 0; s_arvalid = 1;
        nbad = 0;
        for (i = 0; i < 12; i = i + 1) begin
            @(negedge clk);
            if (s_arready) nbad = nbad + 1;
        end
        check("CPU arready stayed low while the MIG was busy", nbad, 0);
        check("engine is offering the read to the MIG", m_arvalid, 1);
        mig_ar_en = 1;
        wait_cycles = 0;
        while (!s_arready) tick_or_hang("s_axi ARREADY after MIG ready");
        @(negedge clk);
        s_arvalid = 0;
        wait_done(4'd4, from, i0, i1);
        check("RRESP", rl_resp[i0], OKAY);
        check("data", rl_data[i0], exp_data(HA, 0));

        // ------------------------------------------------ 4. report-only mismatch
        $display("[4] report-only: a wrong tag is forwarded and counted");
        l_write(CTRL, REPORT_ONLY);
        mc = mig_ar_count;
        cpu_read(4'd5, tagp(3, HA), d, r, lat);
        check("RRESP", r, OKAY);
        check("data", d, exp_data(HA, 0));
        check("MIG reads", mig_ar_count - mc, 1);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 1);
        l_read(FAULT_ADDR, v);   check("FAULT_ADDR (tagged address)", v, tagp(3, HA));
        l_read(FAULT_INFO, v);   check("FAULT_INFO {read, ptr 3, mem 5}", v, 32'h035);

        // ------------------------------------------------ 5. enforce mismatch
        $display("[5] enforce: a wrong tag gets SLVERR and never reaches the MIG");
        l_write(CTRL, ENFORCE);
        mc = mig_ar_count;
        s_rready = 0;                                  // CPU is slow to take the response
        from = rn;
        cpu_ar(4'd6, tagp(3, HA), 8'd0, t);
        wait_cycles = 0;
        while (!s_rvalid) tick_or_hang("s_axi RVALID (SLVERR)");
        repeat (5) @(negedge clk);                     // the monitor checks the beat holds still
        check("RRESP", s_rresp, SLVERR);
        check("RID", s_rid, 6);
        check("RLAST", s_rlast, 1);
        check("RDATA", s_rdata, 0);
        s_rready = 1;
        wait_done(4'd6, from, i0, i1);
        check("exactly one beat", i1 - i0, 0);
        check("MIG reads", mig_ar_count - mc, 0);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 2);
        l_read(FAULT_INFO, v);   check("FAULT_INFO", v, 32'h035);
        cpu_read(4'd7, tagp(0, HA), d, r, lat);
        check("untagged pointer to a tag-5 granule: RRESP", r, SLVERR);
        l_read(FAULT_INFO, v);   check("FAULT_INFO {read, ptr 0, mem 5}", v, 32'h005);
        cpu_read(4'd8, tagp(5, HA), d, r, lat);
        check("matching read right after a fault: RRESP", r, OKAY);
        check("matching read right after a fault: data", d, exp_data(HA, 0));
        l_write(FAULT_COUNT, 32'h0);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT after clear", v, 0);

        // ------------------------------------------------ 6. fault behind an outstanding read
        $display("[6] fault while a slow burst read is outstanding: SLVERR comes after it");
        mig_lat = 30;
        mc = mig_ar_count;
        from = rn;
        cpu_ar(4'd1, NONHEAP + 32'h100, 8'd3, t);      // 4-beat burst, like a cache-line fill
        cpu_ar(4'd2, tagp(3, HA), 8'd0, t);            // faulting heap read right behind it
        wait_done(4'd1, from, ia, fa);
        wait_done(4'd2, from, ib, fb);
        check("burst: 4 beats", fa - ia + 1, 4);
        nbad = 0;
        for (k = ia; k <= fa; k = k + 1)
            if (rl_resp[k] !== OKAY || rl_data[k] !== exp_data(NONHEAP + 32'h100, k - ia)) nbad = nbad + 1;
        check("burst: all beats OKAY with the right data", nbad, 0);
        check("SLVERR for the heap read", rl_resp[ib], SLVERR);
        check("SLVERR comes after the burst's last beat", ib > fa, 1);
        check("MIG reads (burst only)", mig_ar_count - mc, 1);
        mig_lat = 4;
        l_write(FAULT_COUNT, 32'h0);

        // ------------------------------------------------ 7. pipelined stress
        // Back-to-back reads, short MIG latency: many cycles where a new read goes to the
        // MIG while an old one finishes. The outstanding count must stay exact.
        $display("[7] 48 back-to-back reads (bypass, matching, wrong-tag), report-only");
        l_write(CTRL, REPORT_ONLY);
        mig_lat = 2;
        coincide = 0;
        from = rn;
        n = 0;
        for (i = 0; i < 48; i = i + 1) begin
            case (i % 6)
                0, 1, 2: st_addr[i] = NONHEAP + 16 * i;     // bypass
                3:       st_addr[i] = tagp(5, HA);          // checked, match
                4:       st_addr[i] = tagp(0, HB);          // checked, match
                5:       st_addr[i] = tagp(9, HA);          // checked, wrong tag (counted)
            endcase
            st_id[i] = i % 16;
            cpu_ar(st_id[i], st_addr[i], 8'd0, t);
        end
        wait_cycles = 0;
        while (rn - from < 48) tick_or_hang("all 48 stress reads");
        repeat (5) @(negedge clk);
        nbad = 0;
        for (i = 0; i < 48; i = i + 1)
            if (rl_id[from + i] !== st_id[i] || rl_resp[from + i] !== OKAY ||
                rl_data[from + i] !== exp_data(strip(st_addr[i]), 0)) begin
                if (nbad < 5)
                    $display("  FAIL  stress read %0d: id %0d resp %0d data 0x%0h", i,
                             rl_id[from + i], rl_resp[from + i], rl_data[from + i]);
                nbad = nbad + 1;
            end
        check("stress: every read in order, OKAY, right data", nbad, 0);
        $display("  info  cycles where ar_fire and r_done coincided: %0d", coincide);
        check("stress actually hit ar_fire and r_done together", coincide > 0, 1);
        check("outstanding back to 0", dut.outstanding, 0);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT (8 wrong-tag reads)", v, 8);
        l_write(CTRL, ENFORCE);
        mig_lat = 4;
        cpu_read(4'd9, tagp(9, HA), d, r, lat);
        check("enforce fault after the stress does not hang: RRESP", r, SLVERR);

        // ======================================================== write checker
        $display("=== tb_tag_engine: write checker ===");
        l_write(FAULT_COUNT, 32'h0);

        // ------------------------------------------------ 8. check off
        $display("[8] check_en = 0: a heap write with a wrong tag passes untouched");
        l_write(CTRL, CHECK_OFF);
        ma = maw_n; mb = mwb_n; mw0 = mw_n;
        cpu_write(4'd1, tagp(3, HA), 8'd0, 0, 0, r, lat_bypass_w);
        check("BRESP", r, OKAY);
        check("MIG writes", maw_n - ma, 1);
        check("MIG got the stripped address", maw_addr[ma], HA);
        check("MIG got the write's data", mw_data[mw0], wdat(HA, 4'd1, 0));
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 0);

        // ------------------------------------------------ 9. non-heap writes with checking on
        $display("[9] check_en = 1: non-heap writes bypass the check (W with, after, before AW; bursts)");
        l_write(CTRL, ENFORCE);
        cpu_write(4'd2, tagp(7, NONHEAP), 8'd0, 0, 0, r, lat);
        check("AW and W together: BRESP", r, OKAY);
        check("AW and W together: same latency as check off", lat, lat_bypass_w);
        cpu_write(4'd2, tagp(7, ABOVE), 8'd0, 0, 0, r, lat);
        check("write just above the 4 MB heap: BRESP", r, OKAY);
        check("write just above the 4 MB heap: same latency", lat, lat_bypass_w);
        cpu_write(4'd3, NONHEAP + 32'h40, 8'd0, 0, 3, r, lat);
        check("W 3 cycles after AW: BRESP", r, OKAY);
        cpu_write(4'd3, NONHEAP + 32'h80, 8'd0, 3, 0, r, lat);
        check("W 3 cycles before AW: BRESP", r, OKAY);
        cpu_write(4'd4, NONHEAP + 32'h100, 8'd3, 0, 0, r, lat);
        check("4-beat burst (like a cache write-back): BRESP", r, OKAY);
        cpu_write(4'd4, NONHEAP + 32'h140, 8'd1, 0, 2, r, lat);
        check("2-beat burst, W late: BRESP", r, OKAY);
        check_pairing(nbad);
        check("every W burst at the MIG belongs to its AW", nbad, 0);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 0);

        // ------------------------------------------------ 10. matching tag
        $display("[10] heap write with the matching tag is forwarded");
        ma = maw_n; mw0 = mw_n;
        cpu_write(4'd5, tagp(5, HA), 8'd0, 0, 0, r, lat_checked_w);
        check("BRESP", r, OKAY);
        check("MIG writes", maw_n - ma, 1);
        check("MIG got the stripped address", maw_addr[ma], HA);
        check("MIG got the write's data", mw_data[mw0], wdat(HA, 4'd5, 0));
        cpu_write(4'd5, tagp(0, HB), 8'd0, 0, 0, r, lat);
        check("tag 0 pointer on a tag-0 granule: BRESP", r, OKAY);
        $display("  info  write latency: bypass %0d cycles, checked %0d cycles (+%0d)",
                 lat_bypass_w, lat_checked_w, lat_checked_w - lat_bypass_w);
        check("extra cycles for a checked write", lat_checked_w - lat_bypass_w, 3);
        cpu_write(4'd6, tagp(5, HA), 8'd0, 0, 4, r, lat);
        check("checked write, W 4 cycles late: BRESP", r, OKAY);
        cpu_write(4'd6, tagp(5, HA), 8'd0, 4, 0, r, lat);
        check("checked write, W 4 cycles early: BRESP", r, OKAY);
        check_pairing(nbad);
        check("every W burst at the MIG belongs to its AW", nbad, 0);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 0);

        // ------------------------------------------------ 10b. W reaches the MIG before its AW
        $display("[10b] MIG takes a bypass write's W before its AW (w_credit = -1): the next W must wait");
        mig_aw_en = 0;
        ma = maw_n; mb = mwb_n; i0 = ca_n;
        q_write(4'd7, NONHEAP + 32'h200, 8'd0, 0, 0);   // bypass
        q_write(4'd8, tagp(3, HA), 8'd0, 0, 0);         // checked, wrong tag: its W must never reach the MIG
        repeat (10) @(negedge clk);
        check("MIG holds AW: W bursts at the MIG", mwb_n - mb, 1);
        check("MIG holds AW: AWs at the MIG", maw_n - ma, 0);
        check("w_credit is -1", dut.w_credit, 4'hF);
        mig_aw_en = 1;
        wait_b(i0 + 2);
        check("bypass write: BRESP", bl_resp[i0], OKAY);
        check("wrong-tag write: BRESP", bl_resp[i0 + 1], SLVERR);
        check("wrong-tag write: BID", bl_id[i0 + 1], 8);
        check("MIG writes (bypass only)", maw_n - ma, 1);
        check("MIG W bursts (bypass only)", mwb_n - mb, 1);
        check_pairing(nbad);
        check("every W burst at the MIG belongs to its AW", nbad, 0);
        l_write(FAULT_COUNT, 32'h0);

        // ------------------------------------------------ 11. report-only mismatch
        $display("[11] report-only: a wrong-tag write is forwarded and counted");
        l_write(CTRL, REPORT_ONLY);
        ma = maw_n; mw0 = mw_n;
        cpu_write(4'd9, tagp(3, HA), 8'd0, 0, 0, r, lat);
        check("BRESP", r, OKAY);
        check("MIG writes", maw_n - ma, 1);
        check("MIG got the write's data", mw_data[mw0], wdat(HA, 4'd9, 0));
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 1);
        l_read(FAULT_ADDR, v);   check("FAULT_ADDR (tagged address)", v, tagp(3, HA));
        l_read(FAULT_INFO, v);   check("FAULT_INFO {write, ptr 3, mem 5}", v, 32'h135);

        // ------------------------------------------------ 12. enforce mismatch
        $display("[12] enforce: a wrong-tag write gets SLVERR; its AW and W never reach the MIG");
        l_write(CTRL, ENFORCE);
        ma = maw_n; mb = mwb_n; e0 = eaten; i0 = ca_n;
        s_bready = 0;                                  // CPU is slow to take the response
        q_write(4'd10, tagp(3, HA), 8'd0, 0, 0);
        wait_cycles = 0;
        while (!s_bvalid) tick_or_hang("s_axi BVALID (SLVERR)");
        repeat (5) @(negedge clk);                     // the monitor checks the B holds still
        check("BRESP", s_bresp, SLVERR);
        check("BID", s_bid, 10);
        s_bready = 1;
        wait_b(i0 + 1);
        check("MIG writes", maw_n - ma, 0);
        check("MIG W bursts", mwb_n - mb, 0);
        check("W beats eaten by the engine", eaten - e0, 1);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT", v, 2);
        l_read(FAULT_INFO, v);   check("FAULT_INFO {write, ptr 3, mem 5}", v, 32'h135);
        cpu_write(4'd11, tagp(0, HA), 8'd0, 0, 0, r, lat);
        check("untagged pointer to a tag-5 granule: BRESP", r, SLVERR);
        l_read(FAULT_INFO, v);   check("FAULT_INFO {write, ptr 0, mem 5}", v, 32'h105);
        // the faulting write's W arrives late: the SLVERR must wait for it (B only after W)
        i0 = ca_n; cw0 = cw_n; mb = mwb_n;
        q_write(4'd12, tagp(3, HA), 8'd0, 0, 10);
        wait_b(i0 + 1);
        check("W 10 cycles late: BRESP", bl_resp[i0], SLVERR);
        check("W 10 cycles late: B comes after the W was taken", bl_cyc[i0] > cw_hs_cyc[cw0], 1);
        check("W 10 cycles late: MIG W bursts", mwb_n - mb, 0);
        ma = maw_n; mw0 = mw_n;
        cpu_write(4'd13, tagp(5, HA), 8'd0, 0, 0, r, lat);
        check("matching write right after a fault: BRESP", r, OKAY);
        check("matching write right after a fault: MIG data", mw_data[mw0], wdat(HA, 4'd13, 0));
        check_pairing(nbad);
        check("every W burst at the MIG belongs to its AW", nbad, 0);
        l_write(FAULT_COUNT, 32'h0);

        // ------------------------------------------------ 13. checked write behind a write that still owes W
        $display("[13] checked write behind a forwarded write whose W is late: that W must keep flowing");
        mig_blat = 20;
        ma = maw_n; i0 = ca_n;
        q_write(4'd1, NONHEAP + 32'h300, 8'd1, 0, 8);  // bypass 2-beat, W 8 cycles after its AW
        q_write(4'd2, tagp(3, HA), 8'd0, 0, 9);         // wrong tag, its W right after
        wait_b(i0 + 2);
        check("bypass write: BRESP", bl_resp[i0], OKAY);
        check("wrong-tag write: BRESP", bl_resp[i0 + 1], SLVERR);
        check("SLVERR comes after the bypass write's B", bl_cyc[i0 + 1] > bl_cyc[i0], 1);
        check("MIG writes (bypass only)", maw_n - ma, 1);
        ma = maw_n; i0 = ca_n;
        q_write(4'd3, NONHEAP + 32'h340, 8'd1, 0, 8);
        q_write(4'd4, tagp(5, HA), 8'd0, 0, 9);         // matching tag this time
        wait_b(i0 + 2);
        check("bypass write: BRESP", bl_resp[i0], OKAY);
        check("matching write: BRESP", bl_resp[i0 + 1], OKAY);
        check("MIG writes (both)", maw_n - ma, 2);
        check_pairing(nbad);
        check("every W burst at the MIG belongs to its AW", nbad, 0);
        mig_blat = 4;
        l_write(FAULT_COUNT, 32'h0);

        // ------------------------------------------------ 14. MIG handshake orders
        $display("[14] MIG that waits for WVALID before AWREADY, then one that waits for the AW before WREADY");
        aw_wait_w = 1;
        cpu_write(4'd5, NONHEAP + 32'h400, 8'd0, 0, 0, r, lat);
        check("awready waits for wvalid: bypass write: BRESP", r, OKAY);
        cpu_write(4'd5, NONHEAP + 32'h440, 8'd0, 0, 3, r, lat);
        check("awready waits for wvalid: bypass write, W late: BRESP", r, OKAY);
        cpu_write(4'd6, tagp(5, HA), 8'd0, 0, 0, r, lat);
        check("awready waits for wvalid: matching write: BRESP", r, OKAY);
        cpu_write(4'd6, tagp(3, HA), 8'd0, 0, 0, r, lat);
        check("awready waits for wvalid: wrong-tag write: BRESP", r, SLVERR);
        aw_wait_w = 0;
        w_wait_aw = 1;
        cpu_write(4'd7, NONHEAP + 32'h480, 8'd1, 0, 0, r, lat);
        check("wready waits for the AW: bypass write: BRESP", r, OKAY);
        cpu_write(4'd7, NONHEAP + 32'h4C0, 8'd0, 3, 0, r, lat);
        check("wready waits for the AW: bypass write, W early: BRESP", r, OKAY);
        cpu_write(4'd8, tagp(5, HA), 8'd0, 0, 0, r, lat);
        check("wready waits for the AW: matching write: BRESP", r, OKAY);
        cpu_write(4'd8, tagp(3, HA), 8'd0, 0, 0, r, lat);
        check("wready waits for the AW: wrong-tag write: BRESP", r, SLVERR);
        w_wait_aw = 0;
        check_pairing(nbad);
        check("every W burst at the MIG belongs to its AW", nbad, 0);
        l_write(FAULT_COUNT, 32'h0);

        // ------------------------------------------------ 15. port A sharing
        $display("[15] checked read and checked write starting together or one cycle apart (port A)");
        // (a) same cycle, both match, different granules: the read wins, the write starts 1 cycle later
        wb = ca_n;
        q_write(4'd7, tagp(0, HB), 8'd0, 0, 0);        // offered from the next cycle
        @(negedge clk);
        cpu_read(4'd7, tagp(5, HA), d, r, lat);         // offered in that same cycle
        wait_b(wb + 1);
        check("(a) same cycle: read RRESP", r, OKAY);
        check("(a) same cycle: read data", d, exp_data(HA, 0));
        check("(a) same cycle: write BRESP", bl_resp[wb], OKAY);
        check("(a) same cycle: write is 1 cycle slower (read won the tie)",
              (bl_cyc[wb] - ca_t[wb]) - lat_checked_w, 1);
        // (b) same cycle, the write has the wrong tag
        wb = ca_n;
        q_write(4'd8, tagp(3, HA), 8'd0, 0, 0);
        @(negedge clk);
        cpu_read(4'd8, tagp(0, HB), d, r, lat);
        wait_b(wb + 1);
        check("(b) wrong-tag write + matching read: read RRESP", r, OKAY);
        check("(b) wrong-tag write + matching read: write BRESP", bl_resp[wb], SLVERR);
        l_read(FAULT_INFO, v);   check("(b) FAULT_INFO {write, ptr 3, mem 5}", v, 32'h135);
        // (c) same cycle, the read has the wrong tag
        wb = ca_n;
        q_write(4'd9, tagp(0, HB), 8'd0, 0, 0);
        @(negedge clk);
        cpu_read(4'd9, tagp(9, HA), d, r, lat);
        wait_b(wb + 1);
        check("(c) wrong-tag read + matching write: read RRESP", r, SLVERR);
        check("(c) wrong-tag read + matching write: write BRESP", bl_resp[wb], OKAY);
        l_read(FAULT_INFO, v);   check("(c) FAULT_INFO {read, ptr 9, mem 5}", v, 32'h095);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT after (b) and (c)", v, 2);
        // (d) write one cycle before the read: lookups overlap, neither waits
        wb = ca_n;
        q_write(4'd10, tagp(0, HB), 8'd0, 0, 0);
        @(negedge clk); @(negedge clk);
        cpu_read(4'd10, tagp(5, HA), d, r, lat);
        wait_b(wb + 1);
        check("(d) write first: read RRESP", r, OKAY);
        check("(d) write first: read latency unchanged", lat, lat_checked);
        check("(d) write first: write BRESP", bl_resp[wb], OKAY);
        check("(d) write first: write latency unchanged", bl_cyc[wb] - ca_t[wb], lat_checked_w);
        // (e) read one cycle before the write
        wb = ca_n;
        q_write(4'd11, tagp(0, HB), 8'd0, 0, 0);       // offered next cycle
        cpu_read(4'd11, tagp(5, HA), d, r, lat);        // offered now
        wait_b(wb + 1);
        check("(e) read first: read RRESP", r, OKAY);
        check("(e) read first: read latency unchanged", lat, lat_checked);
        check("(e) read first: write BRESP", bl_resp[wb], OKAY);
        check("(e) read first: write latency unchanged", bl_cyc[wb] - ca_t[wb], lat_checked_w);
        l_read(FAULT_COUNT, v);  check("FAULT_COUNT still 2", v, 2);
        check_pairing(nbad);
        check("every W burst at the MIG belongs to its AW", nbad, 0);

        // ------------------------------------------------ 16-17. stress
        mig_lat = 2; mig_blat = 2;
        $display("[16] stress, report-only: 64 random writes (bypass bursts, matching, wrong-tag), random");
        $display("     W timing, random MIG AWREADY/WREADY stalls, random BREADY, 16 reads in between");
        l_write(CTRL, REPORT_ONLY);
        l_write(FAULT_COUNT, 32'h0);
        stress(1'b0);
        $display("[17] stress, enforce: the same mix; wrong-tag writes get SLVERR and never reach the MIG");
        l_write(CTRL, ENFORCE);
        l_write(FAULT_COUNT, 32'h0);
        stress(1'b1);
        mig_lat = 4; mig_blat = 4;

        // ------------------------------------------------ summary
        repeat (5) @(negedge clk);
        if (proto_err != 0) $display("  FAIL  %0d protocol violations (see PROTOCOL lines)", proto_err);
        $display("=== %0d checks, %0d failed, %0d protocol violations ===", checks, errors, proto_err);
        if (errors == 0 && proto_err == 0) $display("ALL TESTS PASSED");
        else                               $display("SOME TESTS FAILED");
        $finish;
    end

endmodule
`default_nettype wire
