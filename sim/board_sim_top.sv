module board_sim_top (
    input logic clk, pressed,
    input logic [15:0] switches,
    output logic [7:0] basys_segments, ego_segments,
    output logic [3:0] basys_an, ego_com,
    output logic [1:0] cpu_clocks, resets, updates
);
  basys3_top basys(.CLK100MHZ(clk), .sw(switches), .btnc(pressed),
                   .seg(basys_segments[6:0]), .dp(basys_segments[7]), .an(basys_an));
  ego2_top ego(.CLK_E(clk), .switches_in(switches), .button_s0(!pressed),
               .seg(ego_segments), .com(ego_com));
  assign cpu_clocks = {basys.cpu_clk, ego.cpu_clk};
  assign resets = {basys.reset, ego.reset};
  assign updates = {basys.soc.result_updated, ego.soc.result_updated};
endmodule
