// MIMAS | 取指与 L1 指令缓存
// 4 KiB 直接映射 I$，每行 8 字节。ISU 在接收延迟槽或恢复时重定向取指。

module ifu #(
    parameter logic [31:0] RESET_PC = 0
) (
    input logic clk,
    reset,
    redirect,
    input logic [31:0] target,
    input logic [1:0] consume,
    output logic [1:0] valid,
    output logic [31:0] pc,
    i0,
    i1,
    output logic req,
    output logic [21:0] addr,
    input logic grant,
    input logic rv,
    input logic [31:0] data,
    output logic rr
);
  typedef enum logic [2:0] {
    CLEAR,
    LOOK,
    DELIVER,
    REQ,
    RESP
  } state_t;
  state_t state;
  (* ram_style="block" *) logic [63:0] lines[512];
  (* ram_style="block" *) logic [10:0] tags[512];
  logic [10:0] tag_q;
  logic [63:0] pair_q;
  logic [8:0] scrub;
  logic [21:3] fill;
  logic beat;
  logic [31:0] low;
  // PC 为字节地址。命中缓存行的高 32 位时只输出一条，越界或未对齐时送出 BAD 编码。
  // 错误路径的跳转也可能指向设备。MMIO 页禁止发起取指总线事务。
  wire invalid_pc = |pc[31:22] || |pc[1:0] || pc[21:12] == mips_pkg::MMIO_PAGE;
  wire hit = tag_q == {1'b1, pc[21:12]};
  assign valid = state == DELIVER && (hit || invalid_pc) ?
                 (pc[2] || invalid_pc ? 2'b01 : 2'b11) : 0;
  assign i0 = invalid_pc ? 32'hffffffff : pc[2] ? pair_q[63:32] : pair_q[31:0];
  assign i1 = pair_q[63:32];
  assign req = state == REQ;
  assign rr = state == RESP;
  assign addr = {fill, beat, 2'b00};
  wire advance = state == DELIVER && consume != 0;
  wire [31:0] next_pc = pc + {28'b0, consume, 2'b00};
  wire [31:0] lookup_pc = redirect ? target : advance ? next_pc : pc;
  always_ff @(posedge clk) begin
    // 接收当前包的同一拍读取下一行。反压时保持 RAM 输出与 PC 配对。
    if (state == LOOK || (state == DELIVER && (advance || redirect))) begin
      pair_q <= lines[lookup_pc[11:3]];
      tag_q  <= tags[lookup_pc[11:3]];
    end
    // 复位逐拍清除标签有效位。两个总线响应都到达后才安装整条缓存行。
    if (state == CLEAR) tags[scrub] <= 0;
    else if (state == RESP && rv && beat) begin
      tags[fill[11:3]]  <= {1'b1, fill[21:12]};
      lines[fill[11:3]] <= {data, low};
    end
    if (reset) begin
      state <= CLEAR;
      scrub <= 0;
      pc <= RESET_PC;
    end else begin
      case (state)
        CLEAR: begin
          scrub <= scrub + 1'b1;
          if (&scrub) state <= LOOK;
        end
        LOOK: state <= DELIVER;
        DELIVER: begin
          if (!redirect && !invalid_pc && !hit) begin
            state <= REQ;
            fill  <= pc[21:3];
            beat  <= 0;
          end
          if (advance) pc <= next_pc;
        end
        REQ: if (grant) state <= RESP;
        RESP:
        if (rv) begin
          if (beat) state <= LOOK;
          else begin
            low   <= data;
            beat  <= 1;
            state <= REQ;
          end
        end
        default: state <= LOOK;
      endcase
      // 重定向立即更新 PC。已启动的 refill 保持原地址并完成握手，随后用新 PC 查缓存。
      if (redirect) pc <= target;
    end
  end
endmodule
