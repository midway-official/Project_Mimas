// MIMAS | 整数运算与分支解析
// 普通整数运算和分支在执行级完成。除法独立流水，每级生成 4 位商。

module alu (
    input logic clk, flush, div_start,
    input mips_pkg::rob_slot_t in_slot,
    input logic [5:0] in_dest,
    output logic div_reserved, div_done,
    output mips_pkg::rob_slot_t div_slot,
    output logic [5:0] div_dest,
    output logic [31:0] div_value,
    input mips_pkg::op_t op,
    input logic [31:0] a,
    b,
    imm,
    pc,
    input logic use_imm,
    shamt,
    output logic [31:0] value,
    next_pc
);
  import mips_pkg::*;
  logic [31:0] rhs, pc4;
  logic [4:0] amount;
  logic taken;

  function automatic logic [35:0] radix16_digit(input logic [35:0] partial,
                                                 input logic [31:0] divisor);
    logic [36:0] difference;
    logic [3:0] digit;
    for (int bit_idx = 3; bit_idx >= 0; bit_idx--) begin
      difference = {1'b0, partial} - ({5'b0, divisor} << bit_idx);
      digit[bit_idx] = !difference[36];
      if (!difference[36]) partial = difference[35:0];
    end
    return {partial[31:0], digit};
  endfunction

  logic [7:0] valid;
  logic [31:0] stream[0:8], remainder[0:8], divisor[0:8];
  typedef struct packed {
    rob_slot_t slot;
    logic [5:0] dest;
    logic modulo, zero_divisor;
  } div_meta_t;
  div_meta_t meta[0:8];
  assign stream[0] = a;
  assign remainder[0] = 0;
  assign divisor[0] = b;
  assign meta[0] = {in_slot, in_dest, op == MODU, b == 0};
  always_ff @(posedge clk)
    valid <= flush ? '0 : {valid[6:0], div_start};
  for (genvar s = 0; s < 8; s++) begin : divide
    wire [35:0] step = radix16_digit({remainder[s],stream[s][31:28]}, divisor[s]);
    always_ff @(posedge clk) begin
      // 高位保存尚未处理的被除数，低位依次移入已算出的商。
      stream[s+1] <= {stream[s][27:0],step[3:0]};
      remainder[s+1] <= step[35:4];
      divisor[s+1] <= divisor[s];
      meta[s+1] <= meta[s];
    end
  end
  // 普通指令发射后两拍写回。除法到达第六级时预留同一通道的写回时隙。
  assign div_reserved = valid[5];
  assign div_done = valid[7];
  assign div_slot = meta[8].slot;
  assign div_dest = meta[8].dest;
  assign div_value = meta[8].zero_divisor ? 0 : meta[8].modulo ? remainder[8] : stream[8];

  // 立即数运算用 imm 替换第二操作数。固定移位和可变移位都以 b 为待移位数据。
  // 加减结果统一保留低 32 位。
  always_comb begin
    rhs = use_imm ? imm : b;
    amount = shamt ? imm[4:0] : a[4:0];
    pc4 = pc + 4;
    next_pc = pc + 8;
    taken = 0;
    value = 0;
    case (op)
      ADD, ADDU: value = a + rhs;
      SUB, SUBU: value = a - rhs;
      AND_OP: value = a & rhs;
      OR_OP: value = a | rhs;
      XOR_OP: value = a ^ rhs;
      NOR_OP: value = ~(a | rhs);
      SLT: value = {31'b0, $signed(a) < $signed(rhs)};
      SLTU: value = {31'b0, a < rhs};
      SLL: value = b << amount;
      SRL: value = b >> amount;
      SRA: value = $signed(b) >>> amount;
      LUI: value = {imm[15:0], 16'b0};
      BEQ: taken = a == b;
      BNE: taken = a != b;
      BLEZ: taken = $signed(a) <= 0;
      BGTZ: taken = $signed(a) > 0;
      BLTZ, BLTZAL: taken = a[31];
      BGEZ, BGEZAL: taken = !a[31];
      J, JAL: next_pc = {pc4[31:28], imm[27:0]};
      JR, JALR: next_pc = a;
      default: value = 0;
    endcase
    // 普通条件分支的目标以 PC+4 为基址。链接指令保存 PC+8。
    if (taken) next_pc = pc4 + imm;
    if (op == JAL || op == JALR || op == BLTZAL || op == BGEZAL) value = pc + 8;
  end
endmodule
