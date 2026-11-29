module soc_sim_top (
    input logic clk,
    reset,
    input logic [15:0] switches,
    input logic confirm_pressed,
    output logic [3:0] results,
    output logic result_updated
);
  palprime_soc dut (
      .clk,
      .reset,
      .switches,
      .confirm_pressed,
      .results,
      .result_updated
  );
  `define TRACE_CORE dut.core
  `include "sim/pipeline_trace.svh"
  `undef TRACE_CORE
endmodule
