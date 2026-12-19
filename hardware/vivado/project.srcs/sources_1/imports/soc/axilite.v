
`timescale 1 ns / 1 ps

// Register map
// 0x00	0	CTRL
// 0x04	1	FAULT_COUNT
// 0x08	2	FAULT_ADDR
// 0x0C	3	FAULT_INFO
// 0x10	4	RETAG_BASE   heap address of the first granule ([21:4] used)
// 0x18	6	RETAG_START  [22:4] len in bytes, [3:0] tag; starts a retag, B held until done
// 0x1C	7	RETAG_CHUNK  same, but the first granule gets 15 (chunk header)
// 0x20	8	LFSR

	module axilite #
	(
		// Users to add parameters here

		// User parameters ends
		// Do not modify the parameters beyond this line

		// Width of S_AXI data bus
		parameter integer C_S_AXI_DATA_WIDTH	= 32,
		// Width of S_AXI address bus
		parameter integer C_S_AXI_ADDR_WIDTH	= 21
	)
	(
		// Users to add ports here
        output reg tbl_en,
        output reg tbl_we,
        output reg [17:0] tbl_addr,
        output reg [3:0] tbl_din,
        input wire [3:0] tbl_dout,
        
        output wire check_en,
        output wire fault_mode,
        input wire [15:0] fault_count,
        input wire [31:0] fault_addr,
        input wire [8:0] fault_info,
        output wire fault_clr,
		// User ports ends
		// Do not modify the ports beyond this line

		// Global Clock Signal
		input wire  S_AXI_ACLK,
		// Global Reset Signal. This Signal is Active LOW
		input wire  S_AXI_ARESETN,
		// Write address (issued by master, acceped by Slave)
		input wire [C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_AWADDR,
		// Write channel Protection type. This signal indicates the
    		// privilege and security level of the transaction, and whether
    		// the transaction is a data access or an instruction access.
		input wire [2 : 0] S_AXI_AWPROT,
		// Write address valid. This signal indicates that the master signaling
    		// valid write address and control information.
		input wire  S_AXI_AWVALID,
		// Write address ready. This signal indicates that the slave is ready
    		// to accept an address and associated control signals.
		output wire  S_AXI_AWREADY,
		// Write data (issued by master, acceped by Slave) 
		input wire [C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_WDATA,
		// Write strobes. This signal indicates which byte lanes hold
    		// valid data. There is one write strobe bit for each eight
    		// bits of the write data bus.    
		input wire [(C_S_AXI_DATA_WIDTH/8)-1 : 0] S_AXI_WSTRB,
		// Write valid. This signal indicates that valid write
    		// data and strobes are available.
		input wire  S_AXI_WVALID,
		// Write ready. This signal indicates that the slave
    		// can accept the write data.
		output wire  S_AXI_WREADY,
		// Write response. This signal indicates the status
    		// of the write transaction.
		output wire [1 : 0] S_AXI_BRESP,
		// Write response valid. This signal indicates that the channel
    		// is signaling a valid write response.
		output wire  S_AXI_BVALID,
		// Response ready. This signal indicates that the master
    		// can accept a write response.
		input wire  S_AXI_BREADY,
		// Read address (issued by master, acceped by Slave)
		input wire [C_S_AXI_ADDR_WIDTH-1 : 0] S_AXI_ARADDR,
		// Protection type. This signal indicates the privilege
    		// and security level of the transaction, and whether the
    		// transaction is a data access or an instruction access.
		input wire [2 : 0] S_AXI_ARPROT,
		// Read address valid. This signal indicates that the channel
    		// is signaling valid read address and control information.
		input wire  S_AXI_ARVALID,
		// Read address ready. This signal indicates that the slave is
    		// ready to accept an address and associated control signals.
		output wire  S_AXI_ARREADY,
		// Read data (issued by slave)
		output wire [C_S_AXI_DATA_WIDTH-1 : 0] S_AXI_RDATA,
		// Read response. This signal indicates the status of the
    		// read transfer.
		output wire [1 : 0] S_AXI_RRESP,
		// Read valid. This signal indicates that the channel is
    		// signaling the required read data.
		output wire  S_AXI_RVALID,
		// Read ready. This signal indicates that the master can
    		// accept the read data and response information.
		input wire  S_AXI_RREADY
	);

	// AXI4LITE signals
	reg [C_S_AXI_ADDR_WIDTH-1 : 0] 	axi_awaddr;
	reg  	axi_awready;
	reg  	axi_wready;
	reg [1 : 0] 	axi_bresp;
	reg  	axi_bvalid;
	reg [C_S_AXI_ADDR_WIDTH-1 : 0] 	axi_araddr;
	reg  	axi_arready;
	reg [C_S_AXI_DATA_WIDTH-1 : 0] 	axi_rdata;
	reg [1 : 0] 	axi_rresp;
	reg  	axi_rvalid;

	localparam integer ADDR_LSB = (C_S_AXI_DATA_WIDTH/32) + 1;
	localparam integer OPT_MEM_ADDR_BITS = 3;
	//----------------------------------------------
	//-- Signals for user logic register space example
	//------------------------------------------------
	reg [C_S_AXI_DATA_WIDTH-1:0]	ctrl;
	wire	 slv_reg_rden;
	wire	 slv_reg_wren;
	reg [C_S_AXI_DATA_WIDTH-1:0]	 reg_data_out;
	integer	 byte_index;
	reg	 aw_en;
	reg [2:0] shift;
	
	// tbl related operations
	wire window_write_en;
	wire window_read_en;
	
	assign window_write_en = axi_awaddr[20];
	assign window_read_en = axi_araddr[20];	
	
	assign check_en = ctrl[0];
	assign fault_mode = ctrl[1];

	// I/O Connections assignments

	assign S_AXI_AWREADY	= axi_awready;
	assign S_AXI_WREADY	= axi_wready;
	assign S_AXI_BRESP	= axi_bresp;
	assign S_AXI_BVALID	= axi_bvalid;
	assign S_AXI_ARREADY	= axi_arready;
	assign S_AXI_RDATA	= axi_rdata;
	assign S_AXI_RRESP	= axi_rresp;
	assign S_AXI_RVALID	= axi_rvalid;

	// lfsr
	reg [15:0] lfsr_state;
	wire [15:0] lfsr_next;
	reg lfsr_ok;
	wire lfsr_rd = slv_reg_rden & !window_read_en & (axi_araddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB] == 8);
	wire lfsr_wr = slv_reg_wren & !window_write_en & (axi_awaddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB] == 8);
	wire [15:0] s0;
	wire [15:0] s1;
	wire [15:0] s2;

	assign s0 = (lfsr_state >> 1) ^ (lfsr_state[0] ? 16'hB400 : 16'h0);
	assign s1 = (s0 >> 1) ^ (s0[0] ? 16'hB400 : 16'h0);
	assign s2 = (s1 >> 1) ^ (s1[0] ? 16'hB400 : 16'h0);
	assign lfsr_next = (s2 >> 1) ^ (s2[0] ? 16'hB400 : 16'h0);
	
	always @(posedge S_AXI_ACLK) begin
		if ( S_AXI_ARESETN == 1'b0 )
		begin
			lfsr_state <= 16'hACE1;
			lfsr_ok <= 1'b0;
		end else if (lfsr_wr)
		begin
			lfsr_state <= (S_AXI_WDATA[15:0] == 0) ? 16'hACE1 : S_AXI_WDATA[15:0];
			lfsr_ok <= 1'b0;
		end else if (lfsr_rd)
		begin
			lfsr_ok <= 1'b0;
		end else if (!lfsr_ok)
		begin
			lfsr_ok <= (lfsr_next[3:0] != 0) && (lfsr_next[3:0] != 15);
			lfsr_state <= lfsr_next;
		end
	end

	// retag engine
	reg [C_S_AXI_DATA_WIDTH-1:0]	retag_base;
	reg [3:0] retag_tag; 
	wire retag_start;
	reg retag_busy;
	reg [17:0] retag_cur;
	reg [18:0] retag_left;
	reg b_pending;
	reg retag_hdr;
	assign retag_start = slv_reg_wren & !window_write_en & ((axi_awaddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB] == 6) | (axi_awaddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB] == 7));
	
	always @(posedge S_AXI_ACLK) begin
		if ( S_AXI_ARESETN == 1'b0 )
			retag_busy <= 0;
		else if (retag_start)
		begin
			retag_cur <= retag_base[21:4];
			retag_left <= S_AXI_WDATA[22:4];
			retag_busy <= (S_AXI_WDATA[22:4] != 0);
			retag_tag <= S_AXI_WDATA[3:0];
			retag_hdr <= (axi_awaddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB] == 7);
		end else if (retag_busy)
		begin
			retag_hdr <= 1'b0;
			retag_cur <= retag_cur + 1;
			retag_left <= retag_left - 1;
			if (retag_left == 19'b1)
				retag_busy <= 1'b0;
		end
	end

	always @( posedge S_AXI_ACLK )
	begin
	  if ( S_AXI_ARESETN == 1'b0 )
	    begin
	      axi_awready <= 1'b0;
	      aw_en <= 1'b1;
	    end 
	  else
	    begin    
	      if (~axi_awready && S_AXI_AWVALID && S_AXI_WVALID && aw_en)
	        begin
	          axi_awready <= 1'b1;
	          aw_en <= 1'b0;
	        end
	        else if (S_AXI_BREADY && axi_bvalid)
	            begin
	              aw_en <= 1'b1;
	              axi_awready <= 1'b0;
	            end
	      else           
	        begin
	          axi_awready <= 1'b0;
	        end
	    end 
	end       

	always @( posedge S_AXI_ACLK )
	begin
	  if ( S_AXI_ARESETN == 1'b0 )
	    begin
	      axi_awaddr <= 0;
	    end 
	  else
	    begin    
	      if (~axi_awready && S_AXI_AWVALID && S_AXI_WVALID && aw_en)
	        begin
	          axi_awaddr <= S_AXI_AWADDR;
	        end
	    end 
	end       

	always @( posedge S_AXI_ACLK )
	begin
	  if ( S_AXI_ARESETN == 1'b0 )
	    begin
	      axi_wready <= 1'b0;
	    end 
	  else
	    begin    
	      if (~axi_wready && S_AXI_WVALID && S_AXI_AWVALID && aw_en )
	        begin
	          axi_wready <= 1'b1;
	        end
	      else
	        begin
	          axi_wready <= 1'b0;
	        end
	    end 
	end       

	assign slv_reg_wren = axi_wready && S_AXI_WVALID && axi_awready && S_AXI_AWVALID;
	
	always @(posedge S_AXI_ACLK) begin
		if ( S_AXI_ARESETN == 1'b0 )
		begin
			tbl_we <= 1'b0;
			tbl_en <= 1'b0;
		end else if (retag_busy)
		begin
			tbl_we <= 1'b1;
			tbl_en <= 1'b1;
			tbl_addr <= retag_cur;
			if (retag_hdr)
			begin
				tbl_din <= 4'd15;
			end
			else
				tbl_din <= retag_tag;
		end
		else begin
			tbl_we <= slv_reg_wren & window_write_en;
			tbl_en <= (slv_reg_wren & window_write_en) | (slv_reg_rden & window_read_en) ;
			tbl_addr <= (slv_reg_wren & window_write_en) ? axi_awaddr[19:2] : axi_araddr[19:2];
			tbl_din <= S_AXI_WDATA[3:0];
		end
	end
	
	assign fault_clr = slv_reg_wren & !window_write_en & (axi_awaddr[ADDR_LSB+OPT_MEM_ADDR_BITS : ADDR_LSB] == 1);

	always @( posedge S_AXI_ACLK )
	begin
	  if ( S_AXI_ARESETN == 1'b0 )
	    begin
	      ctrl <= 0;
		  retag_base <= 0;
	    end
	  else begin
	    if (slv_reg_wren)
	      begin
	      if (!window_write_en)
	      begin
	        case ( axi_awaddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB] )
	          4'h0:
	            for ( byte_index = 0; byte_index <= (C_S_AXI_DATA_WIDTH/8)-1; byte_index = byte_index+1 )
	              if ( S_AXI_WSTRB[byte_index] == 1 ) begin
	                ctrl[(byte_index*8) +: 8] <= S_AXI_WDATA[(byte_index*8) +: 8];
	              end
			  4'h4:
	            for ( byte_index = 0; byte_index <= (C_S_AXI_DATA_WIDTH/8)-1; byte_index = byte_index+1 )
	              if ( S_AXI_WSTRB[byte_index] == 1 ) begin
	                retag_base[(byte_index*8) +: 8] <= S_AXI_WDATA[(byte_index*8) +: 8];
	              end
	          default : begin
	                    end
	        endcase
	      end
	      end
	  end
	end    

	always @( posedge S_AXI_ACLK )
	begin
	  if ( S_AXI_ARESETN == 1'b0 )
	    begin
	      axi_bvalid  <= 0;
	      axi_bresp   <= 2'b0;
		  b_pending <= 1'b0;
	    end 
	  else
	    begin    
	      if (axi_awready && S_AXI_AWVALID && ~axi_bvalid && axi_wready && S_AXI_WVALID)
	        begin
				if (retag_start)
					b_pending <= 1'b1;
				else
				begin
					axi_bvalid <= 1'b1;
					axi_bresp  <= 2'b0; // 'OKAY' response 
				end
	        end                   // work error responses in future
	      else if (b_pending && !retag_busy)
		  begin
			axi_bvalid <= 1'b1;
			b_pending <= 1'b0;
		  end
	      else  begin
	          if (S_AXI_BREADY && axi_bvalid) 
	            begin
	              axi_bvalid <= 1'b0; 
	            end  
	        end
	    end
	end   

	always @( posedge S_AXI_ACLK )
	begin
	  if ( S_AXI_ARESETN == 1'b0 )
	    begin
	      axi_arready <= 1'b0;
	      axi_araddr  <= 21'b0;
	    end 
	  else
	    begin    
	      if (~axi_arready && S_AXI_ARVALID && !shift[0] && !shift[1] && !shift[2] && !axi_rvalid && !(S_AXI_ARADDR[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB] == 8 && !S_AXI_ARADDR[20] && !lfsr_ok) && !retag_busy)
	        begin
	          axi_arready <= 1'b1;
	          axi_araddr  <= S_AXI_ARADDR;
	        end
	      else
	        begin
	          axi_arready <= 1'b0;
	        end
	    end 
	end       
 
	always @( posedge S_AXI_ACLK )
	begin
	  if ( S_AXI_ARESETN == 1'b0 )
	    begin
	      axi_rvalid <= 0;
	      axi_rresp  <= 0;
	    end 
	  else
	    begin    
	      if (axi_arready && S_AXI_ARVALID && ~axi_rvalid && !window_read_en)
	        begin
	          axi_rvalid <= 1'b1;
	          axi_rresp  <= 2'b0; // 'OKAY' response
	        end
	      else if (shift[2])
	         axi_rvalid <= 1'b1;    
	      else if (axi_rvalid && S_AXI_RREADY)
	        begin
	          axi_rvalid <= 1'b0;
	        end                
	    end
	end    

	assign slv_reg_rden = axi_arready & S_AXI_ARVALID & ~axi_rvalid;
	
	always @( posedge S_AXI_ACLK )
	begin
	   if (S_AXI_ARESETN == 1'b0)
	       shift <= 3'b000;
	   else
	       shift <= {shift[1], shift[0], slv_reg_rden & window_read_en};
	end
	
	always @(*)
	begin
	      case ( axi_araddr[ADDR_LSB+OPT_MEM_ADDR_BITS:ADDR_LSB] )
	        4'h0:
	           reg_data_out <= ctrl;
	        4'h1:
	           reg_data_out <= fault_count;
	        4'h2:
	           reg_data_out <= fault_addr;
	        4'h3:
	           reg_data_out <= fault_info;
			4'h8: 
			   reg_data_out <= {28'b0, lfsr_state[3:0]};
	        default : reg_data_out <= 0;
	      endcase
	end

	always @( posedge S_AXI_ACLK )
	begin
	  if ( S_AXI_ARESETN == 1'b0 )
	    begin
	      axi_rdata  <= 0;
	    end 
	  else
	    begin    
	      if (slv_reg_rden && !window_read_en)
	          axi_rdata <= reg_data_out;
	      else if (shift[2])
	          axi_rdata <= tbl_dout;   
	    end
	end
	
	endmodule