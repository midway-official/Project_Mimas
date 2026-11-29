// MIMAS | 共享类型与操作码
// 内部操作码供译码、调度和执行使用。其数值与 MIPS32 指令二进制编码无关。

package mips_pkg;
  localparam int ROB_ENTRIES = 16, PHYS_REGS = 48;
  typedef logic [$clog2(ROB_ENTRIES)-1:0] rob_slot_t;
  typedef logic [$clog2(ROB_ENTRIES):0] rob_ptr_t;
  localparam logic [9:0] MMIO_PAGE = 10'h3ff;
  // IDU 用 BEQ 至 JALR 的连续范围识别一组分支，链接条件分支另行判断。
  typedef enum logic [5:0] {
    BAD,
    ADD,
    ADDU,
    SUB,
    SUBU,
    DIVU,
    MODU,
    AND_OP,
    OR_OP,
    XOR_OP,
    NOR_OP,
    SLT,
    SLTU,
    SLL,
    SRL,
    SRA,
    LUI,
    BEQ,
    BNE,
    BLEZ,
    BGTZ,
    BLTZ,
    BGEZ,
    J,
    JAL,
    JR,
    JALR,
    LB,
    LBU,
    LH,
    LHU,
    LW,
    SB,
    SH,
    SW,
    BLTZAL,
    BGEZAL
  } op_t;
  // rs/rt/rd 是架构寄存器号。imm 按操作携带立即数、移位量或目标偏移。
  typedef struct packed {
    op_t op;
    logic [4:0] rs, rt, rd;
    logic [31:0] imm;
    logic use_imm, shamt, branch_op, mem_op, store_op;
  } decode_t;
endpackage
