// MIMAS | 取指 FIFO
// 连接 IFU 和双路 IDU。缓存四条指令及其 PC，支持同拍入队和出队。

module fetch_fifo (
    input logic clk,
    reset,
    flush,
    input logic [1:0] in_valid,
    input logic [31:0] in_pc,
    in_i0,
    in_i1,
    output logic [1:0] pushed,
    input logic [1:0] popped,
    output logic [1:0] out_valid,
    output logic [31:0] out_pc,
    out_i0,
    out_i1
);
  // 指针多保留一位区分满与空，低两位用于访问四个物理槽。
  logic [2:0] head, tail;
  wire [2:0] used = tail - head;
  wire [1:0] next_head = head[1:0] + 2'd1;
  wire [1:0] next_tail = tail[1:0] + 2'd1;
  logic [63:0] entries[4];

  // 按完整取指包入队。空间只看拍初占用量，避免让后端反压跨过 FIFO。
  assign pushed = flush ? 2'd0 :
                  in_valid[1] && used <= 2 ? 2'd2 :
                  !in_valid[1] && in_valid[0] && used < 4 ? 2'd1 : 2'd0;
  assign out_valid = {used >= 2, used != 0};
  assign {out_pc, out_i0} = entries[head[1:0]];
  assign out_i1 = entries[next_head][31:0];

  // 接收延迟槽后的预测转向和 ROB 的误预测恢复都会清空剩余槽。
  // 清指针即可清空 FIFO，槽内旧数据由有效位屏蔽。
  always_ff @(posedge clk) begin
    if (reset || flush) begin
      head <= 0;
      tail <= 0;
    end else begin
      head <= head + {1'b0, popped};
      tail <= tail + {1'b0, pushed};
      if (pushed != 0) entries[tail[1:0]] <= {in_pc, in_i0};
      if (pushed == 2) entries[next_tail] <= {in_pc + 32'd4, in_i1};
    end
  end
endmodule
