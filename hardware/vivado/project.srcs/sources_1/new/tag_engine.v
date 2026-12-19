`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12/06/2026 04:25:37 PM
// Design Name: 
// Module Name: tag_engine
// Project Name: 
// Target Devices: 
// Tool Versions: 
// Description: 
// 
// Dependencies: 
// 
// Revision:
// Revision 0.01 - File Created
// Additional Comments:
// 
//////////////////////////////////////////////////////////////////////////////////

`default_nettype none
module tag_engine #
    (
		parameter integer C_S_AXI_DATA_WIDTH	= 32,
		parameter integer C_S_AXI_ADDR_WIDTH	= 21
	) (
        input  wire aclk,
        input  wire aresetn,
        input wire [3:0] s_axi_awid,
        input wire [31:0] s_axi_awaddr,
        input wire [7:0] s_axi_awlen,
        input wire [2:0] s_axi_awsize,
        input wire [1:0] s_axi_awburst,
        input wire s_axi_awlock,
        input wire [3:0] s_axi_awcache,
        input wire [2:0] s_axi_awprot,
        input wire [3:0] s_axi_awqos,
        input wire s_axi_awvalid,
        output reg s_axi_awready,
        input wire [63:0] s_axi_wdata,
        input wire [7:0] s_axi_wstrb,
        input wire s_axi_wlast,
        input wire s_axi_wvalid,
        output reg s_axi_wready,
        input wire s_axi_bready,
        output wire [3:0] s_axi_bid,
        output wire [1:0] s_axi_bresp,
        output wire s_axi_bvalid,
        input wire [3:0] s_axi_arid,
        input wire [31:0] s_axi_araddr,
        input wire [7:0] s_axi_arlen,
        input wire [2:0] s_axi_arsize,
        input wire [1:0] s_axi_arburst,
        input wire s_axi_arlock,
        input wire [3:0] s_axi_arcache,
        input wire [2:0] s_axi_arprot,
        input wire [3:0] s_axi_arqos,
        input wire s_axi_arvalid,
        output reg s_axi_arready,
        input wire s_axi_rready,
        output wire [3:0] s_axi_rid,
        output wire [63:0] s_axi_rdata,
        output wire [1:0] s_axi_rresp,
        output wire s_axi_rlast,
        output wire s_axi_rvalid,
        output wire [3:0] m_axi_awid,
        output wire [31:0] m_axi_awaddr,
        output wire [7:0] m_axi_awlen,
        output wire [2:0] m_axi_awsize,
        output wire [1:0] m_axi_awburst,
        output wire m_axi_awlock,
        output wire [3:0] m_axi_awcache,
        output wire [2:0] m_axi_awprot,
        output wire [3:0] m_axi_awqos,
        output reg m_axi_awvalid,
        input wire m_axi_awready,
        output wire [63:0] m_axi_wdata,
        output wire [7:0] m_axi_wstrb,
        output wire m_axi_wlast,
        output reg m_axi_wvalid,
        input wire m_axi_wready,
        output wire m_axi_bready,
        input wire [3:0] m_axi_bid,
        input wire [1:0] m_axi_bresp,
        input wire m_axi_bvalid,
        output wire [3:0] m_axi_arid,
        output wire [31:0] m_axi_araddr,
        output wire [7:0] m_axi_arlen,
        output wire [2:0] m_axi_arsize,
        output wire [1:0] m_axi_arburst,
        output wire m_axi_arlock,
        output wire [3:0] m_axi_arcache,
        output wire [2:0] m_axi_arprot,
        output wire [3:0] m_axi_arqos,
        output reg m_axi_arvalid,
        input wire m_axi_arready,
        output wire m_axi_rready,
        input wire [3:0] m_axi_rid,
        input wire [63:0] m_axi_rdata,
        input wire [1:0] m_axi_rresp,
        input wire m_axi_rlast,
        input wire m_axi_rvalid,
        
        // axi lite interface inputs
		input wire [C_S_AXI_ADDR_WIDTH-1 : 0] s_axil_awaddr,
		input wire [2 : 0] s_axil_awprot,
		input wire  s_axil_awvalid,
		output wire  s_axil_awready,
		input wire [C_S_AXI_DATA_WIDTH-1 : 0] s_axil_wdata,
		input wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] s_axil_wstrb,
		input wire  s_axil_wvalid,
		output wire  s_axil_wready,
		output wire [1 : 0] s_axil_bresp,
		output wire  s_axil_bvalid,
		input wire  s_axil_bready,
		input wire [C_S_AXI_ADDR_WIDTH-1 : 0] s_axil_araddr,
		input wire [2 : 0] s_axil_arprot,
		input wire  s_axil_arvalid,
		output wire  s_axil_arready,
		output wire [C_S_AXI_DATA_WIDTH-1 : 0] s_axil_rdata,
		output wire [1 : 0] s_axil_rresp,
		output wire  s_axil_rvalid,
		input wire  s_axil_rready
);
        localparam [2:0] IDLE = 3'd0,
                         WAIT = 3'd1,
                         CMP = 3'd2,
                         FWD = 3'd3,
                         DRAIN = 3'd4,
                         RESP = 3'd5,
                         EAT = 3'd6;
        
        reg [2:0] state;
        reg [3:0] resp_id;
        reg [3:0] resp_id_w;

        reg [2:0] state_w;
        
        assign m_axi_awid = s_axi_awid;
        assign m_axi_awaddr = {s_axi_awaddr[31], 4'b0000, s_axi_awaddr[26:0]};
        assign m_axi_awlen = s_axi_awlen;
        assign m_axi_awsize = s_axi_awsize;
        assign m_axi_awburst = s_axi_awburst;
        assign m_axi_awlock = s_axi_awlock;
        assign m_axi_awcache = s_axi_awcache;
        assign m_axi_awprot = s_axi_awprot;
        assign m_axi_awqos = s_axi_awqos;
        // assign m_axi_awvalid = s_axi_awvalid;
        // assign s_axi_awready = m_axi_awready;
        assign m_axi_wdata = s_axi_wdata;
        assign m_axi_wstrb = s_axi_wstrb;
        assign m_axi_wlast = s_axi_wlast;
        // assign m_axi_wvalid = s_axi_wvalid;
        // assign s_axi_wready = m_axi_wready;
        assign m_axi_bready = state_w == RESP ? 1'b0 : s_axi_bready;
        assign s_axi_bid = state_w == RESP ? resp_id_w : m_axi_bid;
        assign s_axi_bresp = state_w == RESP ? 2'b10 : m_axi_bresp;
        assign s_axi_bvalid = state_w == RESP ? 1'b1 : m_axi_bvalid;
        assign m_axi_arid = s_axi_arid;
        assign m_axi_araddr = {s_axi_araddr[31], 4'b0000, s_axi_araddr[26:0]};
        assign m_axi_arlen = s_axi_arlen;
        assign m_axi_arsize = s_axi_arsize;
        assign m_axi_arburst = s_axi_arburst;
        assign m_axi_arlock = s_axi_arlock;
        assign m_axi_arcache = s_axi_arcache;
        assign m_axi_arprot = s_axi_arprot;
        assign m_axi_arqos = s_axi_arqos;
//        assign m_axi_arvalid = s_axi_arvalid;
//        assign s_axi_arready = m_axi_arready;
        assign m_axi_rready = state == RESP ? 1'b0 : s_axi_rready;
        assign s_axi_rid = state == RESP ? resp_id : m_axi_rid;
        assign s_axi_rdata = state == RESP ? 64'd0 : m_axi_rdata;
        assign s_axi_rresp = state == RESP ? 2'b10 : m_axi_rresp;
        assign s_axi_rlast = state == RESP ? 1'b1 : m_axi_rlast;
        assign s_axi_rvalid = state == RESP ? 1'b1 : m_axi_rvalid;
        
        
        // inputs needed for the table
        wire tbl_en;
        wire tbl_we;
        wire [17:0] tbl_addr;
        wire [3:0] tbl_din;
        wire [3:0] tbl_dout;
        wire [3:0] mem_tag;
        wire ar_fire;
        wire r_done;
        wire aw_fire;
        wire b_done;
        wire w_done;
        assign ar_fire = m_axi_arvalid & m_axi_arready;
        assign r_done = m_axi_rvalid & m_axi_rready & m_axi_rlast;
        assign aw_fire = m_axi_awvalid & m_axi_awready;
        assign b_done = m_axi_bvalid & m_axi_bready;
        assign w_done = m_axi_wvalid & m_axi_wready & m_axi_wlast;
        
        // fault related
        wire check_en;
        wire fault_mode;
        reg [15:0] fault_count;
        reg [31:0] fault_addr;
        reg [8:0] fault_info;
        wire fault_clr;
        reg [3:0] outstanding;
        reg [3:0] outstanding_w;

        wire [3:0] w_credit;
        wire w_pass;
        reg [3:0] aw_fwd;
        reg [3:0] w_fwd;
        assign w_credit = aw_fwd - w_fwd;
        assign w_pass = (!w_credit[3] && w_credit != 0) | (w_credit == 0 & m_axi_awvalid);
        
        wire is_heap;
        wire checked;
        wire tag_ok;
        wire [3:0] ptr_tag;
        wire drained = outstanding == 4'b0;
        assign is_heap = (s_axi_araddr[31] == 1'b1) & (s_axi_araddr[26:22] == 5'b10000);
        assign checked = s_axi_arvalid & check_en & is_heap;
        assign ptr_tag = s_axi_araddr[30:27];
        assign tag_ok = mem_tag == ptr_tag;

        wire is_heap_w;
        wire checked_w;
        wire tag_ok_w;
        wire [3:0] ptr_tag_w;
        wire drained_w = outstanding_w == 4'b0;
        assign is_heap_w = (s_axi_awaddr[31] == 1'b1) & (s_axi_awaddr[26:22] == 5'b10000);
        assign checked_w = s_axi_awvalid & check_en & is_heap_w;
        assign ptr_tag_w = s_axi_awaddr[30:27];
        assign tag_ok_w = mem_tag == ptr_tag_w;

        wire start_r;
        wire start_w;
        assign start_r = (state == IDLE) & checked;
        assign start_w = (state_w == IDLE) & checked_w & !start_r;

        wire [17:0] a_addr;
        assign a_addr = start_w ? s_axi_awaddr[21:4] : s_axi_araddr[21:4];
        
        axilite #(
            .C_S_AXI_DATA_WIDTH(C_S_AXI_DATA_WIDTH),
            .C_S_AXI_ADDR_WIDTH(C_S_AXI_ADDR_WIDTH)
        )
           lite(
            .S_AXI_ACLK(aclk),
            .S_AXI_ARESETN(aresetn),
            .S_AXI_AWADDR(s_axil_awaddr),
		    .S_AXI_AWPROT(s_axil_awprot),
		    .S_AXI_AWVALID(s_axil_awvalid),
		    .S_AXI_AWREADY(s_axil_awready),
		    .S_AXI_WDATA(s_axil_wdata),
		    .S_AXI_WSTRB(s_axil_wstrb),
		    .S_AXI_WVALID(s_axil_wvalid),
		    .S_AXI_WREADY(s_axil_wready),
		    .S_AXI_BRESP(s_axil_bresp),
		    .S_AXI_BVALID(s_axil_bvalid),
		    .S_AXI_BREADY(s_axil_bready),
		    .S_AXI_ARADDR(s_axil_araddr),
		    .S_AXI_ARPROT(s_axil_arprot),
		    .S_AXI_ARVALID(s_axil_arvalid),
		    .S_AXI_ARREADY(s_axil_arready),
		    .S_AXI_RDATA(s_axil_rdata),
		    .S_AXI_RRESP(s_axil_rresp),
		    .S_AXI_RVALID(s_axil_rvalid),
		    .S_AXI_RREADY(s_axil_rready),
		    .tbl_en(tbl_en),
            .tbl_we(tbl_we),
            .tbl_addr(tbl_addr),
            .tbl_din(tbl_din),
            .tbl_dout(tbl_dout),
            .check_en(check_en),
            .fault_mode(fault_mode),
            .fault_count(fault_count),
            .fault_addr(fault_addr),
            .fault_info(fault_info),
            .fault_clr(fault_clr)
        );
        
        tag_tbl tbl(
            .aclk(aclk),
            .b_en(tbl_en),
            .b_we(tbl_we),
            .b_addr(tbl_addr),
            .b_din(tbl_din),
            .b_dout(tbl_dout),
            .a_addr(a_addr),
            .a_dout(mem_tag)
        );

        // Read checker
        always @(posedge aclk)
        begin
        if (!aresetn)
        begin
            fault_count <= 16'b0;
            fault_addr <= 32'b0;
            fault_info <= 9'b0;
            outstanding <= 4'b0;
        end else
            begin
                if (ar_fire && !r_done)
                    outstanding <= outstanding + 1;
                else if (r_done && !ar_fire)
                    outstanding <= outstanding - 1;
                
                if (fault_clr)
                    fault_count <= 16'h0;
                else if (state == CMP && !tag_ok)
                begin
                    if (fault_count != 16'hFFFF)
                        fault_count <= fault_count + 1;
                    fault_addr <= s_axi_araddr;
                    fault_info <= {1'b0, ptr_tag, mem_tag};
                end
                else if (state_w == CMP && !tag_ok_w)
                begin
                    if (fault_count != 16'hFFFF)
                        fault_count <= fault_count + 1;
                    fault_addr <= s_axi_awaddr;
                    fault_info <= {1'b1, ptr_tag_w, mem_tag};
                end
            end
        end
        
        always @(posedge aclk)
        begin
            if (!aresetn)
                begin
                    state <= IDLE;
                end
            else case (state)
                IDLE: begin
                    if (checked)
                        state <= WAIT;
                      end
                WAIT:
                    state <= CMP;
                CMP: begin
                    if (tag_ok || fault_mode)
                        state <= FWD;
                    else
                        state <= DRAIN;
                    end
                FWD: begin
                    if (m_axi_arvalid && m_axi_arready)
                        state <= IDLE;
                    end
                DRAIN: begin
                    if (drained)
                        begin
                            state <= RESP;
                            resp_id <= s_axi_arid;
                        end
                       end
                RESP: begin
                    if (s_axi_rready)
                        state <= IDLE;
                    end
                default:
                    state <= IDLE;
                endcase
        end
        
        always @(*)
        begin
            m_axi_arvalid = 1'b0;
            s_axi_arready = 1'b0;
            case (state)
                IDLE: begin
                    if (!checked)
                    begin
                        m_axi_arvalid = s_axi_arvalid;
                        s_axi_arready = m_axi_arready;
                    end
                   end
                FWD: begin
                    m_axi_arvalid = 1'b1;
                    s_axi_arready = m_axi_arready;
                    end
                DRAIN: begin
                    s_axi_arready = drained;
                    end
            endcase
        end


        // Write checker
        always @(posedge aclk)
        begin
        if (!aresetn)
        begin
            outstanding_w <= 4'b0;
        end else
            begin
                if (aw_fire && !b_done)
                    outstanding_w <= outstanding_w + 1;
                else if (b_done && !aw_fire)
                    outstanding_w <= outstanding_w - 1;
            end
        end

        always @(posedge aclk)
        begin
            if (!aresetn)
            begin
                aw_fwd <= 4'b0;
                w_fwd <= 4'b0;
            end else
            begin
                if (aw_fire)
                    aw_fwd <= aw_fwd + 1;
                if (w_done)
                    w_fwd <= w_fwd + 1;
            end
        end

        always @(posedge aclk)
        begin
            if (!aresetn)
                begin
                    state_w <= IDLE;
                end
            else 
            begin
                    case (state_w)
                    IDLE: begin
                        if (start_w)
                            state_w <= WAIT;
                        end
                    WAIT:
                        state_w <= CMP;
                    CMP: begin
                        if (tag_ok_w || fault_mode)
                            state_w <= FWD;
                        else
                            state_w <= DRAIN;
                        end
                    FWD: begin
                        if (m_axi_awvalid && m_axi_awready)
                            state_w <= IDLE;
                        end
                    DRAIN: begin
                        if (drained_w)
                            begin
                                state_w <= EAT;
                                resp_id_w <= s_axi_awid;
                            end
                        end
                    EAT: begin
                        if (s_axi_wvalid & s_axi_wlast)
                            state_w <= RESP;
                    end
                    RESP: begin
                        if (s_axi_bready)
                            state_w <= IDLE;
                        end
                default:
                        state_w <= IDLE;
                endcase
            end
        end

        always @(*)
        begin
            m_axi_awvalid = 1'b0;
            s_axi_awready = 1'b0;
            case (state_w)
                IDLE: begin
                    if (!checked_w)
                    begin
                        m_axi_awvalid = s_axi_awvalid;
                        s_axi_awready = m_axi_awready;
                    end
                   end
                FWD: begin
                    m_axi_awvalid = 1'b1;
                    s_axi_awready = m_axi_awready;
                    end
                DRAIN: begin
                    s_axi_awready = drained_w;
                    end
            endcase
        end

        always @(*)
        begin
            m_axi_wvalid = 1'b0;
            s_axi_wready = 1'b0;
            if (state_w == EAT)
            begin
                s_axi_wready = 1'b1;
                m_axi_wvalid = 1'b0;
            end
            else if (w_pass)
            begin
                m_axi_wvalid = s_axi_wvalid;
                s_axi_wready = m_axi_wready;
            end
        end
        
endmodule
`default_nettype wire