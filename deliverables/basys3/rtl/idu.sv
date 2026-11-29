// MIMAS | 单路组合译码
// 顶层实例化两份 IDU，将 MIPS32 指令字转换为 ISU、ALU 和 LSU 使用的控制字段。

module idu (
    input logic [31:0] insn,
    output mips_pkg::decode_t d
);
  import mips_pkg::*;
  // 默认输出 BAD。译码项按各自的指令格式覆盖源寄存器、目的寄存器和立即数。
  always_comb begin
    d = '0;
    d.op = BAD;
    d.rs = insn[25:21];
    d.rt = insn[20:16];
    d.rd = insn[15:11];
    d.imm = {{16{insn[15]}}, insn[15:0]};
    case (insn[31:26])
      0:
      case (insn[5:0])
        0, 2, 3: begin
          d.shamt = 1;
          d.imm   = {27'b0, insn[10:6]};
          if (insn[25:21] == 0)
            case (insn[5:0])
              0: d.op = SLL;
              2: d.op = SRL;
              default: d.op = SRA;
            endcase
        end
        4: d.op = SLL;
        6: d.op = SRL;
        7: d.op = SRA;
        8: begin
          d.op = JR;
          d.rd = 0;
          d.rt = 0;
        end
        9: begin
          d.op = JALR;
          d.rt = 0;
        end
        32: d.op = ADD;
        33: d.op = ADDU;
        34: d.op = SUB;
        35: d.op = SUBU;
        36: d.op = AND_OP;
        37: d.op = OR_OP;
        38: d.op = XOR_OP;
        39: d.op = NOR_OP;
        42: d.op = SLT;
        43: d.op = SLTU;
        26: d.op = MODU;
        27: d.op = DIVU;
        default: ;
      endcase
      // 条件分支的偏移在这里完成符号扩展并左移两位，传给 ALU 的单位是字节。
      1, 4, 5, 6, 7: begin
        d.rd  = 0;
        d.imm = {{14{insn[15]}}, insn[15:0], 2'b0};
        case (insn[31:26])
          1: begin
            d.rt = 0;
            case (insn[20:16])
              0: d.op = BLTZ;
              1: d.op = BGEZ;
              16: begin
                d.op = BLTZAL;
                d.rd = 31;
              end
              17: begin
                d.op = BGEZAL;
                d.rd = 31;
              end
              default: ;
            endcase
          end
          4: d.op = BEQ;
          5: d.op = BNE;
          6: begin
            d.op = BLEZ;
            d.rt = 0;
          end
          7: begin
            d.op = BGTZ;
            d.rt = 0;
          end
        endcase
      end
      2, 3: begin
        if (insn[26]) begin
          d.op = JAL;
          d.rd = 31;
        end else begin
          d.op = J;
          d.rd = 0;
        end
        d.rs  = 0;
        d.rt  = 0;
        d.imm = {4'b0, insn[25:0], 2'b0};
      end
      8, 9, 10, 11, 12, 13, 14, 15: begin
        d.use_imm = 1;
        d.rd = insn[20:16];
        d.rt = 0;
        case (insn[31:26])
          8:  d.op = ADD;
          9:  d.op = ADDU;
          10: d.op = SLT;
          11: d.op = SLTU;
          12: d.op = AND_OP;
          13: d.op = OR_OP;
          14: d.op = XOR_OP;
          15: d.op = LUI;
        endcase
        if (insn[31:26] >= 12) d.imm = {16'b0, insn[15:0]};
      end
      // Load 写 rt，Store 将 rt 作为存储数据源。两者都用 rs 作为基址。
      32, 33, 35, 36, 37, 40, 41, 43: begin
        d.mem_op   = 1;
        d.store_op = insn[29];
        if (d.store_op) d.rd = 0;
        else begin
          d.rd = d.rt;
          d.rt = 0;
        end
        case (insn[31:26])
          32: d.op = LB;
          33: d.op = LH;
          35: d.op = LW;
          36: d.op = LBU;
          37: d.op = LHU;
          40: d.op = SB;
          41: d.op = SH;
          43: d.op = SW;
        endcase
      end
      default: ;
    endcase
    d.branch_op = (d.op >= BEQ && d.op <= JALR) || d.op == BLTZAL || d.op == BGEZAL;
    if (d.op == BAD) begin
      d.rd = 0;
      d.rs = 0;
      d.rt = 0;
    end
  end
endmodule
