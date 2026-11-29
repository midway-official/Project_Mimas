// MIMAS 回文质数 SoC，运行内存使用同步 BRAM，MMIO 绕过数据缓存。
module palprime_soc #(
    parameter INIT_FILE = "firmware/palprime.mem"
) (
    input logic clk,
    reset,
    input logic [15:0] switches,
    input logic confirm_pressed,
    output logic [3:0] results,
    output logic result_updated
);
  logic req_valid, req_write, req_exdat, req_ready;
  logic [21:0] req_addr;
  logic [31:0] req_wdata, resp_rdata;
  logic [3:0] req_wstrb;
  logic resp_valid, resp_exdat, resp_ready;

  assign resp_exdat = 0;

  mips32_core core (
      .clk,
      .reset,
      .requ_valid(req_valid),
      .requ_addr(req_addr),
      .requ_type(req_write),
      .requ_wdata(req_wdata),
      .requ_wstrb(req_wstrb),
      .requ_exdat(req_exdat),
      .requ_ready(req_ready),
      .resp_valid,
      .resp_rdata,
      .resp_exdat,
      .resp_ready
  );

  bram_mmio #(
      .INIT_FILE(INIT_FILE)
  ) memory (
      .clk,
      .reset,
      .req_valid,
      .req_addr,
      .req_write,
      .req_wdata,
      .req_wstrb,
      .req_ready,
      .resp_valid,
      .resp_rdata,
      .resp_ready,
      .switches,
      .confirm_pressed,
      .results,
      .result_updated
  );
endmodule

module bram_mmio #(
    parameter INIT_FILE = "firmware/palprime.mem"
) (
    input logic clk,
    reset,
    input logic req_valid,
    input logic [21:0] req_addr,
    input logic req_write,
    input logic [31:0] req_wdata,
    input logic [3:0] req_wstrb,
    output logic req_ready,
    output logic resp_valid,
    output logic [31:0] resp_rdata,
    input logic resp_ready,
    input logic [15:0] switches,
    input logic confirm_pressed,
    output logic [3:0] results,
    output logic result_updated
);
  localparam logic [21:0] INPUT_ADDR = 22'h3ff000;
  localparam logic [21:0] RESULT_ADDR = 22'h3ff004;

  (* ram_style = "block" *) logic [31:0] memory [4096];
  logic [31:0] response_word;
  logic [31:0] bram_rdata;
  logic response_from_bram;
  logic busy;

  initial $readmemh(INIT_FILE, memory);

  assign req_ready = !busy;
  assign resp_valid = busy;
  assign resp_rdata = response_from_bram ? bram_rdata : response_word;

  // 读寄存器直接连接存储阵列输出，以便综合器推断块 RAM。
  always_ff @(posedge clk) begin
    if (!reset && req_valid && req_ready && req_addr < 22'h004000) begin
      if (req_write) begin
        for (int lane = 0; lane < 4; lane++) begin
          if (req_wstrb[lane])
            memory[req_addr[13:2]][lane*8+:8] <= req_wdata[lane*8+:8];
        end
      end else begin
        bram_rdata <= memory[req_addr[13:2]];
      end
    end
  end

  always_ff @(posedge clk) begin
    if (reset) begin
      busy <= 0;
      response_word <= 0;
      response_from_bram <= 0;
      results <= 0;
      result_updated <= 0;
    end else begin
      result_updated <= 0;
      if (!busy) begin
        if (req_valid && req_ready) begin
          busy <= 1;
          response_from_bram <= req_addr < 22'h004000 && !req_write;
          if (req_addr >= 22'h004000) begin
            if (req_addr == INPUT_ADDR && !req_write) begin
              response_word <= {15'b0, confirm_pressed, switches};
            end else if (req_addr == RESULT_ADDR) begin
              if (req_write && req_wstrb[0]) begin
                results <= req_wdata[3:0];
                result_updated <= 1;
              end
              response_word <= 0;
            end else begin
              response_word <= 0;
            end
          end else begin
            response_word <= 0;
          end
        end
      end else if (resp_ready) begin
        busy <= 0;
      end
    end
  end
endmodule
