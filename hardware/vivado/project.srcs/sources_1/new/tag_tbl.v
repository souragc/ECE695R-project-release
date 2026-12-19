`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// Company: 
// Engineer: 
// 
// Create Date: 12/06/2026 07:45:55 PM
// Design Name: 
// Module Name: tag_tbl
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
module tag_tbl(
        input  wire aclk,
        input wire [17:0] a_addr,
        output reg [3:0] a_dout,
        input wire b_en,
        input wire b_we,
        input wire [17:0] b_addr,
        input wire [3:0] b_din,
        output reg [3:0] b_dout
    );
        (* ram_style = "block" *)
        reg [3:0] tbl [262143:0];
        
        reg [3:0] a_out_hop;
        reg [3:0] b_out_hop;

        always @ (posedge aclk)
        begin
            a_out_hop <= tbl[a_addr];
            a_dout <= a_out_hop;
        end
        
        always @ (posedge aclk)
        begin
            b_dout <= b_out_hop;
            if (b_en)
            begin
                if (b_we)
                    tbl[b_addr] <= b_din;
                else
                    b_out_hop <= tbl[b_addr];
            end
        end
endmodule
`default_nettype wire