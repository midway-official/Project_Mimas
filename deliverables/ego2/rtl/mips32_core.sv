// MIMAS | 整核与访存总线仲裁
// IFU → 取指 FIFO → 双路 IDU → ISU。ISU 管理双 ALU 和单 LSU 的执行资源。

module mips32_core #(
    parameter logic [31:0] RESET_PC = 0
) (
    input logic clk,
    reset,
    // 22 位字节地址空间。每次传输对齐到 32 位字，写字节由 requ_wstrb 指定。
    output logic requ_valid,
    output logic [21:0] requ_addr,
    output logic requ_type,
    output logic [31:0] requ_wdata,
    output logic [3:0] requ_wstrb,
    output logic requ_exdat,
    input logic requ_ready,
    // 所有请求均对应一次响应，读写共享一条响应通道。
    input logic resp_valid,
    input logic [31:0] resp_rdata,
    input logic resp_exdat,
    output logic resp_ready
);
  import mips_pkg::*;
  logic [31:0] pc, i0, i1, target, base, offset, store_value, load_result;
  decode_t d0, d1;
  logic [1:0] fvalid, consume, fetch_valid, fetch_pushed;
  logic [31:0] fetch_pc, fetch_i0, fetch_i1;
  logic redirect, start, ready, done, ack;
  op_t mem_op;
  logic ireq, dreq, igrant, dgrant, irv, drv, irr, drr, wr;
  logic [21:0] ia, da;
  logic [31:0] wd;
  logic [ 3:0] strb;
  ifu #(
      .RESET_PC(RESET_PC)
  ) fetch (
      .clk,
      .reset,
      .redirect,
      .target,
      .consume(fetch_pushed),
      .valid(fetch_valid),
      .pc(fetch_pc),
      .i0(fetch_i0),
      .i1(fetch_i1),
      .req(ireq),
      .addr(ia),
      .grant(igrant),
      .rv(irv),
      .data(resp_rdata),
      .rr(irr)
  );
  fetch_fifo instruction_buffer (
      .clk,
      .reset,
      .flush(redirect),
      .in_valid(fetch_valid),
      .in_pc(fetch_pc),
      .in_i0(fetch_i0),
      .in_i1(fetch_i1),
      .pushed(fetch_pushed),
      .popped(consume),
      .out_valid(fvalid),
      .out_pc(pc),
      .out_i0(i0),
      .out_i1(i1)
  );
  idu dec0 (
      .insn(i0),
      .d(d0)
  );
  idu dec1 (
      .insn(i1),
      .d(d1)
  );
  isu backend (
      .clk,
      .reset,
      .fvalid,
      .fpc(pc),
      .d0,
      .d1,
      .consume,
      .redirect,
      .target,
      .lstart(start),
      .lready(ready),
      .ldone(done),
      .lresult(load_result),
      .lop(mem_op),
      .lbase(base),
      .loffset(offset),
      .ldata(store_value),
      .lack(ack)
  );
  lsu memory (
      .clk,
      .reset,
      .start,
      .op(mem_op),
      .base,
      .offset,
      .store_value,
      .ack,
      .ready,
      .done,
      .result(load_result),
      .req(dreq),
      .addr(da),
      .write_req(wr),
      .wd,
      .strb,
      .grant(dgrant),
      .rv(drv),
      .data(resp_rdata),
      .rr(drr)
  );
  // 空闲时优先选择 LSU。选中后锁定来源直到响应握手，限制总线最多一个未完成事务。
  // 反压期间请求地址和写入字段由已选客户端保持稳定。
  typedef enum logic [1:0] {
    IDLE,
    REQUEST,
    RESPONSE
  } bus_state_t;
  bus_state_t state;
  logic data_owner;
  always_ff @(posedge clk) begin
    if (reset) begin
      state <= IDLE;
      data_owner <= 0;
    end else
      case (state)
        IDLE:
        if (dreq || ireq) begin
          data_owner <= dreq;
          state <= REQUEST;
        end
        REQUEST:  if (requ_valid && requ_ready) state <= RESPONSE;
        RESPONSE: if (resp_valid && resp_ready) state <= IDLE;
        default:  state <= IDLE;
      endcase
  end
  assign requ_valid = state == REQUEST;
  assign requ_addr = data_owner ? da : ia;
  assign requ_type = data_owner && wr;
  assign requ_wdata = data_owner ? wd : 0;
  assign requ_wstrb = data_owner ? strb : 0;
  assign requ_exdat = 0;
  assign dgrant = requ_valid && requ_ready && data_owner;
  assign igrant = requ_valid && requ_ready && !data_owner;
  assign drv = state == RESPONSE && data_owner && resp_valid;
  assign irv = state == RESPONSE && !data_owner && resp_valid;
  assign resp_ready = state == RESPONSE && (data_owner ? drr : irr);
endmodule
