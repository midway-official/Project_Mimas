// MIMAS | 顺序访存与 L1 数据缓存
// 仅接收 ROB 队首的访存操作。D$ 采用直接映射、写直达和写不分配。

module lsu (
    input logic clk,
    reset,
    start,
    input mips_pkg::op_t op,
    input logic [31:0] base,
    offset,
    store_value,
    input logic ack,
    output logic ready,
    done,
    output logic [31:0] result,
    output logic req,
    output logic [21:0] addr,
    output logic write_req,
    output logic [31:0] wd,
    output logic [3:0] strb,
    input logic grant,
    input logic rv,
    input logic [31:0] data,
    output logic rr
);
  import mips_pkg::*;
  typedef enum logic [2:0] {
    CLEAR,
    IDLE,
    LOOK,
    CHECK,
    REQ,
    RESP,
    FINISH
  } state_t;
  state_t state;
  // 1024 行，每行一个 32 位字，共 4 KiB。一次读响应即可填充整行。
  (* ram_style="block" *) logic [31:0] words[1024];
  (* ram_style="block" *) logic [10:0] tags[1024];
  logic [9:0] scrub;
  logic [31:0] ea, sv, word_q, read_word, shifted;
  logic [10:0] tag_q;
  op_t saved;
  wire [9:0] idx = ea[11:2];
  wire hit = tag_q == {1'b1, ea[21:12]};
  wire uncached = ea[21:12] == mips_pkg::MMIO_PAGE;
  wire store = saved == SB || saved == SH || saved == SW;
  // IDLE 可接受 start。FINISH 保持结果，直到 ISU 通过 ack 接收。
  assign ready = state == IDLE;
  assign done = state == FINISH;
  assign req = state == REQ;
  assign rr = state == RESP;
  // 总线地址按字对齐。写数据与字节使能按有效地址低两位左移，遵循小端字节顺序。
  assign addr = {ea[21:2], 2'b00};
  assign write_req = store;
  assign wd = sv << {ea[1:0], 3'b0};
  assign strb = !store ? 4'b0 :
                (saved == SB ? 4'b0001 : saved == SH ? 4'b0011 : 4'b1111) << ea[1:0];
  // 取出目标字节或半字，再按 LB/LH 与 LBU/LHU 的要求扩展。
  always_comb begin
    shifted = read_word >> {ea[1:0], 3'b0};
    case (saved)
      LB: result = {{24{shifted[7]}}, shifted[7:0]};
      LBU: result = {24'b0, shifted[7:0]};
      LH: result = {{16{shifted[15]}}, shifted[15:0]};
      LHU: result = {16'b0, shifted[15:0]};
      default: result = read_word;
    endcase
  end
  // Load 缺失在响应时装入整行。Store 无论命中与否都走总线，只有命中才更新缓存。
  wire fill = state == RESP && rv && !store && !uncached;
  wire update_hit = state == RESP && rv && store && hit && !uncached;
  always_ff @(posedge clk) begin
    if (state == LOOK && !uncached) begin
      word_q <= words[idx];
      tag_q  <= tags[idx];
    end
    if (state == CLEAR) tags[scrub] <= 0;
    else if (fill) tags[idx] <= {1'b1, ea[21:12]};
    for (int k = 0; k < 4; k++) begin
      if (fill || (update_hit && strb[k])) words[idx][k*8+:8] <= fill ? data[k*8+:8] : wd[k*8+:8];
    end
    if (reset) begin
      state <= CLEAR;
      scrub <= 0;

    end else
      case (state)
        CLEAR: begin
          scrub <= scrub + 1'b1;
          if (&scrub) state <= IDLE;
        end
        IDLE:
        if (start) begin
          ea <= base + offset;
          sv <= store_value;
          saved <= op;

          state <= LOOK;
        end
        LOOK: state <= uncached ? REQ : CHECK;
        CHECK:
        if (hit && !store) begin
          read_word <= word_q;
          state <= FINISH;
        end else state <= REQ;
        REQ: if (grant) state <= RESP;
        RESP:
        if (rv) begin
          read_word <= data;
          state <= FINISH;
        end
        FINISH: if (ack) state <= IDLE;
        default: state <= IDLE;
      endcase
  end
endmodule
