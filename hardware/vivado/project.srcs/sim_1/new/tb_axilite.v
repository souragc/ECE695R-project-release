`timescale 1ns / 1ps
// Self-checking testbench for the Tag Engine control port: axilite + tag_tbl,
// wired the same way as inside tag_engine (port B of the table on axilite).
//
// Run it with tb_axilite as the simulation top. It prints one line per check
// and a summary; "ALL TESTS PASSED" at the end means every check passed.
// A watchdog stops the simulation if a handshake never completes (a hang).
//
// Inputs are driven on the falling clock edge and outputs are checked on the
// falling edge, so nothing races with the rising edge where the DUT updates.

`default_nettype none
module tb_axilite;

    localparam integer ADDR_W = 21;
    localparam integer DATA_W = 32;

    localparam [ADDR_W-1:0] CTRL        = 21'h00_0000;
    localparam [ADDR_W-1:0] FAULT_COUNT = 21'h00_0004;
    localparam [ADDR_W-1:0] FAULT_ADDR  = 21'h00_0008;
    localparam [ADDR_W-1:0] FAULT_INFO  = 21'h00_000C;
    localparam [ADDR_W-1:0] RETAG_BASE  = 21'h00_0010;
    localparam [ADDR_W-1:0] RETAG_LEN   = 21'h00_0014;   // removed from the RTL; only used to check it is ignored
    localparam [ADDR_W-1:0] RETAG_TAG   = 21'h00_0018;   // [22:4] length, [3:0] tag; a write starts the retag
    localparam [ADDR_W-1:0] RETAG_CHUNK = 21'h00_001C;   // same, but the first granule gets 15 (chunk header)
    localparam [ADDR_W-1:0] LFSR        = 21'h00_0020;
    localparam [ADDR_W-1:0] WINDOW      = 21'h10_0000;   // bit 20 set

    // fixed values on the fault inputs, so register reads have something to return
    localparam [15:0] T_FAULT_COUNT = 16'h1234;
    localparam [31:0] T_FAULT_ADDR  = 32'hDEAD_BEEF;
    localparam [8:0]  T_FAULT_INFO  = 9'h1A5;

    // ---------------------------------------------------------------- clock, reset
    reg clk = 0;
    always #3 clk = ~clk;          // 6 ns, about the 166 MHz ui_clk
    reg aresetn = 0;

    integer cycle = 0;
    always @(posedge clk) cycle <= cycle + 1;

    // ---------------------------------------------------------------- AXI-Lite master signals
    reg  [ADDR_W-1:0] awaddr  = 0;
    reg               awvalid = 0;
    wire              awready;
    reg  [DATA_W-1:0] wdata   = 0;
    reg  [3:0]        wstrb   = 0;
    reg               wvalid  = 0;
    wire              wready;
    wire [1:0]        bresp;
    wire              bvalid;
    reg               bready  = 0;
    reg  [ADDR_W-1:0] araddr  = 0;
    reg               arvalid = 0;
    wire              arready;
    wire [DATA_W-1:0] rdata;
    wire [1:0]        rresp;
    wire              rvalid;
    reg               rready  = 0;

    // ---------------------------------------------------------------- DUT
    wire        tbl_en, tbl_we;
    wire [17:0] tbl_addr;
    wire [3:0]  tbl_din, tbl_dout;
    wire        check_en, fault_mode, fault_clr;
    wire [3:0]  a_dout_unused;

    axilite #(
        .C_S_AXI_DATA_WIDTH(DATA_W),
        .C_S_AXI_ADDR_WIDTH(ADDR_W)
    ) dut (
        .tbl_en(tbl_en),
        .tbl_we(tbl_we),
        .tbl_addr(tbl_addr),
        .tbl_din(tbl_din),
        .tbl_dout(tbl_dout),
        .check_en(check_en),
        .fault_mode(fault_mode),
        .fault_count(T_FAULT_COUNT),
        .fault_addr(T_FAULT_ADDR),
        .fault_info(T_FAULT_INFO),
        .fault_clr(fault_clr),
        .S_AXI_ACLK(clk),
        .S_AXI_ARESETN(aresetn),
        .S_AXI_AWADDR(awaddr),
        .S_AXI_AWPROT(3'b000),
        .S_AXI_AWVALID(awvalid),
        .S_AXI_AWREADY(awready),
        .S_AXI_WDATA(wdata),
        .S_AXI_WSTRB(wstrb),
        .S_AXI_WVALID(wvalid),
        .S_AXI_WREADY(wready),
        .S_AXI_BRESP(bresp),
        .S_AXI_BVALID(bvalid),
        .S_AXI_BREADY(bready),
        .S_AXI_ARADDR(araddr),
        .S_AXI_ARPROT(3'b000),
        .S_AXI_ARVALID(arvalid),
        .S_AXI_ARREADY(arready),
        .S_AXI_RDATA(rdata),
        .S_AXI_RRESP(rresp),
        .S_AXI_RVALID(rvalid),
        .S_AXI_RREADY(rready)
    );

    tag_tbl tbl (
        .aclk(clk),
        .a_addr(18'd0),
        .a_dout(a_dout_unused),
        .b_en(tbl_en),
        .b_we(tbl_we),
        .b_addr(tbl_addr),
        .b_din(tbl_din),
        .b_dout(tbl_dout)
    );

    // ---------------------------------------------------------------- bookkeeping
    integer checks = 0;
    integer errors = 0;
    integer clr_pulses = 0;
    always @(posedge clk) if (aresetn && fault_clr) clr_pulses <= clr_pulses + 1;

    task check(input [8*64-1:0] what, input [31:0] got, input [31:0] exp);
        begin
            checks = checks + 1;
            if (got === exp)
                $display("  ok    %0s: 0x%08h", what, got);
            else begin
                errors = errors + 1;
                $display("  FAIL  %0s: got 0x%08h, expected 0x%08h   (t=%0t ns)", what, got, exp, $time);
            end
        end
    endtask

    // watchdog: a handshake that never completes would otherwise run forever
    integer wait_cycles;
    integer wd_limit = 100;
    task tick_or_hang(input [8*64-1:0] what);
        begin
            @(negedge clk);
            wait_cycles = wait_cycles + 1;
            if (wait_cycles > wd_limit) begin
                $display("  HANG  waiting for %0s for %0d cycles (t=%0t ns)", what, wd_limit, $time);
                $display("SIMULATION STOPPED: %0d errors before the hang", errors + 1);
                $finish;
            end
        end
    endtask

    // ---------------------------------------------------------------- AXI-Lite write
    // AW and W are offered together, as SmartConnect does. Returns BRESP.
    // b_lat = cycles from the AW/W handshake to BVALID (only differences are meaningful).
    reg aw_done, w_done;
    integer t_hs, b_lat;
    task axi_write(input [ADDR_W-1:0] addr, input [DATA_W-1:0] data, output [1:0] resp);
        begin
            @(negedge clk);
            awaddr = addr;  awvalid = 1;
            wdata  = data;  wstrb   = 4'hF;  wvalid = 1;
            bready = 1;
            aw_done = 0;  w_done = 0;  wait_cycles = 0;
            while (!(aw_done && w_done)) begin
                // a ready seen now completes its handshake at the next rising edge
                if (awvalid && awready) aw_done = 1;
                if (wvalid  && wready)  w_done  = 1;
                tick_or_hang("AWREADY/WREADY");
                if (aw_done) awvalid = 0;
                if (w_done)  wvalid  = 0;
            end
            t_hs = cycle;
            wait_cycles = 0;
            while (!bvalid) tick_or_hang("BVALID");
            b_lat = cycle - t_hs;
            resp = bresp;
            @(negedge clk);   // B handshake happened at the rising edge before this
            bready = 0;
        end
    endtask

    // ---------------------------------------------------------------- AXI-Lite read
    // Returns RDATA, RRESP and the latency: clock cycles from the AR handshake
    // to the cycle where RVALID is first seen (register read = 1).
    integer t_ar;
    task axi_read(input [ADDR_W-1:0] addr, output [DATA_W-1:0] data,
                  output [1:0] resp, output integer latency);
        begin
            @(negedge clk);
            araddr = addr;  arvalid = 1;  rready = 1;
            wait_cycles = 0;
            while (!arready) tick_or_hang("ARREADY");
            t_ar = cycle;                       // handshake at the next rising edge
            @(negedge clk);
            arvalid = 0;
            wait_cycles = 0;
            while (!rvalid) tick_or_hang("RVALID");
            latency = cycle - t_ar;
            data = rdata;
            resp = rresp;
            @(negedge clk);   // R handshake happened at the rising edge before this
            rready = 0;
        end
    endtask

    // ---------------------------------------------------------------- tests
    reg [31:0] d;
    reg [1:0]  r;
    integer    lat, lat_reg, lat_win;
    integer    i, clr_before, mism, extra;

    // ---------------------------------------------------------------- retag helpers
    // HEAP = CPU address of granule 0; TAGGED = the same with pointer tag 5 in [30:27]
    localparam [31:0] HEAP = 32'h8400_0000, TAGGED = 32'hAC00_0000;

    // retag: writes BASE, then len | tag to 0x18 (start). extra = how many cycles later B
    // came back for the start write than for the plain BASE write.
    integer ref_lat;
    task retag(input [31:0] base, input [31:0] len, input [3:0] tag, output integer extra);
        begin
            axi_write(RETAG_BASE, base, r);  ref_lat = b_lat;
            axi_write(RETAG_TAG,  len | tag, r);
            check("BRESP of TAG write", r, 2'b00);
            extra = b_lat - ref_lat;
        end
    endtask

    // retag_chunk: same as retag, but starts through 0x1C
    task retag_chunk(input [31:0] base, input [31:0] len, input [3:0] tag, output integer extra);
        begin
            axi_write(RETAG_BASE, base, r);  ref_lat = b_lat;
            axi_write(RETAG_CHUNK, len | tag, r);
            check("BRESP of CHUNK write", r, 2'b00);
            extra = b_lat - ref_lat;
        end
    endtask

    task fill(input integer g0, input integer g1, input [3:0] v);
        integer g;
        for (g = g0; g <= g1; g = g + 1) axi_write(WINDOW + 4*g, v, r);
    endtask

    // counts granules in g0..g1 that don't hold v (prints the first few)
    task expect_range(input integer g0, input integer g1, input [3:0] v, output integer bad);
        integer g;
        begin
            bad = 0;
            for (g = g0; g <= g1; g = g + 1) begin
                axi_read(WINDOW + 4*g, d, r, lat);
                if (d !== {28'h0, v}) begin
                    if (bad < 5) $display("  FAIL  granule %0d: got 0x%0h, expected 0x%0h", g, d, v);
                    bad = bad + 1;
                end
            end
        end
    endtask

    // ---------------------------------------------------------------- LFSR model
    // Copy of the SW tag_gen in taglib.h: one advance = 4 Galois steps (mask 0xB400),
    // repeat until the low nibble is neither 0 nor 15.
    reg [15:0] m_state;
    integer    k;
    task model_tag(output [3:0] t);
        begin
            t = 0;
            while (t == 0 || t == 15) begin
                for (k = 0; k < 4; k = k + 1)
                    m_state = (m_state >> 1) ^ (m_state[0] ? 16'hB400 : 16'h0);
                t = m_state[3:0];
            end
        end
    endtask

    // reads LFSR n times and compares with the model; returns the number of mismatches
    reg [3:0] t_exp;
    task lfsr_run(input integer n, output integer bad);
        integer j;
        begin
            bad = 0;
            for (j = 0; j < n; j = j + 1) begin
                model_tag(t_exp);
                axi_read(LFSR, d, r, lat);
                if (d !== {28'h0, t_exp}) begin
                    if (bad < 5)
                        $display("  FAIL  tag %0d: got 0x%0h, expected 0x%0h", j, d, t_exp);
                    bad = bad + 1;
                end
            end
        end
    endtask

    // counts cycles where a read of LFSR is offered but held back by the lfsr_ok gate
    integer gate_stalls = 0;
    always @(posedge clk)
        if (aresetn && arvalid && araddr == LFSR && !arready && !rvalid && !dut.lfsr_ok)
            gate_stalls <= gate_stalls + 1;


    initial begin
        $display("=== tb_axilite: control port + tag table ===");
        repeat (5) @(negedge clk);
        aresetn = 1;
        repeat (3) @(negedge clk);

        // ------------------------------------------------ 1. CTRL register
        $display("[1] CTRL write / read back / output bits");
        check("check_en after reset", check_en, 0);
        check("fault_mode after reset", fault_mode, 0);
        axi_write(CTRL, 32'h0000_0003, r);
        check("BRESP of CTRL write", r, 2'b00);
        axi_read(CTRL, d, r, lat_reg);
        check("CTRL read back", d, 32'h0000_0003);
        check("RRESP of CTRL read", r, 2'b00);
        check("check_en", check_en, 1);
        check("fault_mode", fault_mode, 1);
        axi_write(CTRL, 32'h0000_0001, r);
        check("check_en after CTRL=1", check_en, 1);
        check("fault_mode after CTRL=1", fault_mode, 0);

        // ------------------------------------------------ 2. fault registers
        $display("[2] fault registers return the fault_* inputs");
        axi_read(FAULT_COUNT, d, r, lat);  check("FAULT_COUNT", d, {16'h0, T_FAULT_COUNT});
        axi_read(FAULT_ADDR,  d, r, lat);  check("FAULT_ADDR",  d, T_FAULT_ADDR);
        axi_read(FAULT_INFO,  d, r, lat);  check("FAULT_INFO",  d, {23'h0, T_FAULT_INFO});
        axi_read(21'h00_0010, d, r, lat);  check("unused register 0x10 reads 0", d, 0);

        // ------------------------------------------------ 3. fault_clr pulse
        $display("[3] fault_clr: one pulse per FAULT_COUNT write, none otherwise");
        clr_before = clr_pulses;
        axi_write(FAULT_COUNT, 32'h0, r);
        repeat (2) @(negedge clk);
        check("pulses after FAULT_COUNT write", clr_pulses - clr_before, 1);
        clr_before = clr_pulses;
        axi_write(CTRL, 32'h0000_0001, r);
        axi_write(FAULT_ADDR, 32'h0, r);
        axi_write(WINDOW + 4*1, 32'h3, r);
        repeat (2) @(negedge clk);
        check("pulses after CTRL/FAULT_ADDR/window writes", clr_pulses - clr_before, 0);

        // ------------------------------------------------ 4. tag window round trip
        $display("[4] tag window: write, read back, latency");
        axi_write(WINDOW + 4*5, 32'h7, r);
        check("BRESP of window write", r, 2'b00);
        axi_read(WINDOW + 4*5, d, r, lat_win);
        check("granule 5", d, 32'h7);
        check("RRESP of window read", r, 2'b00);
        axi_write(WINDOW + 4*5, 32'hFFFF_FFF9, r);     // only bits [3:0] are stored
        axi_read(WINDOW + 4*5, d, r, lat);
        check("granule 5 keeps only bits [3:0]", d, 32'h9);
        axi_write(WINDOW + 4*0, 32'hA, r);
        axi_write(WINDOW + 4*262143, 32'hB, r);
        axi_read(WINDOW + 4*0, d, r, lat);       check("first granule (0)", d, 32'hA);
        axi_read(WINDOW + 4*262143, d, r, lat);  check("last granule (262143)", d, 32'hB);
        $display("  info  read latency: register %0d cycles, window %0d cycles", lat_reg, lat_win);
        // 3 = tbl_* input register (timing fix, Dec 7) + 2 BRAM output stages
        check("window read is 3 cycles slower", lat_win - lat_reg, 3);

        // ------------------------------------------------ 5. regions don't leak
        $display("[5] CTRL and the tag window don't affect each other");
        axi_write(CTRL, 32'h0000_0002, r);              // register index 0 ...
        axi_write(WINDOW + 4*0, 32'h4, r);              // ... and granule 0 share addr[19:2] = 0
        axi_read(CTRL, d, r, lat);         check("CTRL after granule-0 write", d, 32'h2);
        axi_write(CTRL, 32'h0000_0003, r);
        axi_read(WINDOW + 4*0, d, r, lat); check("granule 0 after CTRL write", d, 32'h4);

        // ------------------------------------------------ 6. back-to-back reads
        $display("[6] back-to-back reads of different kinds");
        axi_write(WINDOW + 4*6, 32'hC, r);
        axi_read(WINDOW + 4*6, d, r, lat);  check("window read",            d, 32'hC);
        axi_read(CTRL,         d, r, lat);  check("then register read",     d, 32'h3);
        axi_read(WINDOW + 4*5, d, r, lat);  check("then window read again", d, 32'h9);
        axi_read(FAULT_ADDR,   d, r, lat);  check("then register read",     d, T_FAULT_ADDR);

        // ------------------------------------------------ 7. read guard
        // A second read address arrives while the first read is still in flight and its
        // answer has not been taken (RREADY low). The slave must not accept it until the
        // first answer is gone, and both answers must come back correct and in order.
        $display("[7] second read address while a window read is in flight");
        @(negedge clk);
        araddr = WINDOW + 4*6;  arvalid = 1;  rready = 0;
        wait_cycles = 0;
        while (!arready) tick_or_hang("ARREADY (first read)");
        @(negedge clk);
        araddr = CTRL;          arvalid = 1;  // offered at once, while the first is in flight
        mism = 0;
        for (i = 0; i < 8; i = i + 1) begin   // RREADY stays low: answer 1 must stay put
            if (arready) mism = mism + 1;
            @(negedge clk);
        end
        check("ARREADY stayed low while busy", mism, 0);
        check("first answer waits on the bus", rvalid, 1);
        check("first answer data", rdata, 32'hC);
        rready = 1;                            // take answer 1
        @(negedge clk);
        rready = 0;
        wait_cycles = 0;
        while (!arready) tick_or_hang("ARREADY (second read)");
        @(negedge clk);
        arvalid = 0;  rready = 1;
        wait_cycles = 0;
        while (!rvalid) tick_or_hang("RVALID (second read)");
        check("second answer data", rdata, 32'h3);
        @(negedge clk);
        rready = 0;

        // ------------------------------------------------ 8. pattern across the table
        $display("[8] pattern over 4096 granules spread across the whole table");
        for (i = 0; i < 4096; i = i + 1)
            axi_write(WINDOW + 4*(i*64 + (i % 64)), (i ^ (i >> 4)) & 4'hF, r);
        mism = 0;
        for (i = 0; i < 4096; i = i + 1) begin
            axi_read(WINDOW + 4*(i*64 + (i % 64)), d, r, lat);
            if (d !== ((i ^ (i >> 4)) & 4'hF)) begin
                if (mism < 5)
                    $display("  FAIL  granule %0d: got 0x%0h, expected 0x%0h",
                             i*64 + (i % 64), d, (i ^ (i >> 4)) & 4'hF);
                mism = mism + 1;
            end
        end
        check("pattern mismatches", mism, 0);

        // ------------------------------------------------ 9. LFSR
        // Runs after [8], which read and wrote window granules whose [5:2] = 8 (same index
        // bits as 0x20): the reset sequence below also proves those didn't touch the LFSR.
        $display("[9] LFSR at 0x20 matches the SW tag_gen");
        m_state = 16'hACE1;
        lfsr_run(50, mism);   check("50 tags after reset", mism, 0);
        axi_write(LFSR, 32'h1234, r);
        check("BRESP of seed write", r, 2'b00);
        m_state = 16'h1234;
        lfsr_run(20, mism);   check("20 tags after seed 0x1234", mism, 0);
        axi_write(LFSR, 32'h0, r);
        m_state = 16'hACE1;
        lfsr_run(20, mism);   check("20 tags after seed 0 (= 0xACE1)", mism, 0);
        axi_read(CTRL, d, r, lat);  check("CTRL still readable", d, 32'h3);

        // back-to-back: ARVALID never drops and RREADY stays high, so a new read of 0x20
        // is offered right after each answer, possibly before the next tag is ready
        $display("  back-to-back reads of 0x20");
        @(negedge clk);
        araddr = LFSR;  arvalid = 1;  rready = 1;
        mism = 0;  i = 0;  clr_before = 0;          // i = AR handshakes, clr_before = R beats
        wait_cycles = 0;
        while (clr_before < 30) begin
            if (rvalid) begin
                model_tag(t_exp);
                if (rdata !== {28'h0, t_exp}) begin
                    if (mism < 5) $display("  FAIL  b2b tag %0d: got 0x%0h, expected 0x%0h",
                                           clr_before, rdata, t_exp);
                    mism = mism + 1;
                end
                clr_before = clr_before + 1;
                wait_cycles = 0;
            end
            if (arvalid && arready) i = i + 1;
            tick_or_hang("back-to-back LFSR reads");
            if (i == 30) arvalid = 0;
        end
        rready = 0;
        check("30 back-to-back tags", mism, 0);
        $display("  info  the lfsr_ok gate held a read of 0x20 for %0d cycles", gate_stalls);

        // ------------------------------------------------ 10. retag engine
        $display("[10] retag engine: range, neighbours, B held until done");
        // 64 granules (1 KB) at granule 100, given with a tagged base address
        fill(99, 164, 4'h5);
        retag(TAGGED + 100*16, 64*16, 4'h9, extra);
        expect_range(100, 163, 4'h9, mism);  check("granules 100-163 = 9", mism, 0);
        expect_range(99, 99, 4'h5, mism);    check("granule 99 untouched", mism, 0);
        expect_range(164, 164, 4'h5, mism);  check("granule 164 untouched", mism, 0);
        check("B held 64 + 1 cycles longer", extra, 65);

        $display("  LEN = 16 (one granule)");
        fill(199, 201, 4'h5);
        retag(HEAP + 200*16, 16, 4'h3, extra);
        expect_range(200, 200, 4'h3, mism);  check("granule 200 = 3", mism, 0);
        expect_range(199, 199, 4'h5, mism);  check("granule 199 untouched", mism, 0);
        expect_range(201, 201, 4'h5, mism);  check("granule 201 untouched", mism, 0);
        check("B held 1 + 1 cycles longer", extra, 2);

        $display("  LEN = 0 (nothing written, B still comes back; old LEN register 0x14 ignored)");
        fill(210, 210, 4'h5);
        axi_write(RETAG_LEN, 64*16, r);
        retag(HEAP + 210*16, 0, 4'h7, extra);
        expect_range(210, 210, 4'h5, mism);  check("granule 210 untouched", mism, 0);
        check("B held 1 cycle longer", extra, 1);

        $display("  chunk retag (0x1C): first granule 15, the rest the tag");
        fill(219, 224, 4'h5);
        retag_chunk(TAGGED + 220*16, 4*16, 4'h6, extra);
        expect_range(220, 220, 4'hF, mism);  check("granule 220 = 15", mism, 0);
        expect_range(221, 223, 4'h6, mism);  check("granules 221-223 = 6", mism, 0);
        expect_range(219, 219, 4'h5, mism);  check("granule 219 untouched", mism, 0);
        expect_range(224, 224, 4'h5, mism);  check("granule 224 untouched", mism, 0);
        check("B held 4 + 1 cycles longer", extra, 5);

        $display("  chunk retag, LEN = 16 (header only)");
        fill(229, 231, 4'h5);
        retag_chunk(HEAP + 230*16, 16, 4'h6, extra);
        expect_range(230, 230, 4'hF, mism);  check("granule 230 = 15", mism, 0);
        expect_range(229, 229, 4'h5, mism);  check("granule 229 untouched", mism, 0);
        expect_range(231, 231, 4'h5, mism);  check("granule 231 untouched", mism, 0);
        check("B held 1 + 1 cycles longer", extra, 2);

        $display("  chunk retag, LEN = 0, then a plain retag (no 15 may leak into it)");
        fill(240, 240, 4'h5);
        retag_chunk(HEAP + 240*16, 0, 4'h6, extra);
        expect_range(240, 240, 4'h5, mism);  check("granule 240 untouched", mism, 0);
        check("B held 1 cycle longer", extra, 1);
        fill(250, 253, 4'h5);
        retag(HEAP + 250*16, 3*16, 4'h2, extra);
        expect_range(250, 252, 4'h2, mism);  check("granules 250-252 = 2 (no 15)", mism, 0);
        expect_range(253, 253, 4'h5, mism);  check("granule 253 untouched", mism, 0);

        $display("  plain retag right after a chunk retag");
        fill(260, 265, 4'h5);
        retag_chunk(HEAP + 260*16, 2*16, 4'h8, extra);
        retag(HEAP + 262*16, 3*16, 4'h4, extra);
        expect_range(260, 260, 4'hF, mism);  check("granule 260 = 15", mism, 0);
        expect_range(261, 261, 4'h8, mism);  check("granule 261 = 8", mism, 0);
        expect_range(262, 264, 4'h4, mism);  check("granules 262-264 = 4 (no 15)", mism, 0);

        $display("  normal writes after a retag");
        axi_write(CTRL, 32'h1, r);  ref_lat = b_lat;
        axi_write(CTRL, 32'h3, r);
        check("CTRL write B latency unchanged", b_lat, ref_lat);
        axi_write(WINDOW + 4*300, 32'hD, r);
        expect_range(300, 300, 4'hD, mism);  check("window write still works", mism, 0);

        $display("  whole table (LEN = 4 MB = 262144 granules)");
        wd_limit = 300000;
        retag(HEAP, 32'h40_0000, 4'hE, extra);
        wd_limit = 100;
        check("B held 262144 + 1 cycles longer", extra, 262145);
        mism = 0;
        expect_range(0, 1, 4'hE, i);            mism = mism + i;
        expect_range(131072, 131072, 4'hE, i);  mism = mism + i;
        expect_range(262142, 262143, 4'hE, i);  mism = mism + i;
        expect_range(100, 100, 4'hE, i);        mism = mism + i;
        check("granules 0, 1, 100, 131072, 262142, 262143 = E", mism, 0);
        axi_read(LFSR, d, r, lat);  model_tag(t_exp);
        check("LFSR sequence unaffected", d, {28'h0, t_exp});

        // ------------------------------------------------ summary
        $display("=== %0d checks, %0d failed ===", checks, errors);
        if (errors == 0) $display("ALL TESTS PASSED");
        else             $display("SOME TESTS FAILED");
        $finish;
    end

endmodule
`default_nettype wire
