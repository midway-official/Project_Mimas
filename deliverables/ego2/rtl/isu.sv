// MIMAS | 重命名、乱序发射与顺序提交
// ROB 与 Tomasulo 保留站共享索引。最多分派和发射两条，每拍最多从队首提交两条。

module isu (
    input logic clk,
    reset,
    input logic [1:0] fvalid,
    input logic [31:0] fpc,
    input mips_pkg::decode_t d0,
    d1,
    output logic [1:0] consume,
    output logic redirect,
    output logic [31:0] target,
    output logic lstart,
    input logic lready,
    ldone,
    input logic [31:0] lresult,
    output mips_pkg::op_t lop,
    output logic [31:0] lbase,
    loffset,
    ldata,
    output logic lack
);
  import mips_pkg::*;
  // ROB 指针包含回绕位。live、issued、finished 分别记录已占用、已发射和已完成。
  localparam int N = ROB_ENTRIES, P = PHYS_REGS;
  localparam logic [P-1:0] RESET_FREE = {{(P-32){1'b1}}, 32'b0};
  rob_ptr_t head, tail;
  wire rob_ptr_t count = tail - head;
  wire rob_slot_t h = rob_slot_t'(head), t = rob_slot_t'(tail), t1 = t + 1'b1;
  logic [N-1:0] live, issued, finished, ra, rb, is_mem, is_branch;
  logic [31:0] pc[N], imm[N];
  op_t opcode[N];
  logic uim[N], shift_imm[N];
  // psa/psb 是源物理标签，pd 是新目的标签，stale 是提交时回收的旧标签。
  logic [5:0] psa[N], psb[N], pd[N], stale[N];
  logic [4:0] arch[ N];
  // RAT 保存架构寄存器的当前映射。free_map 表示可分配，phys_ready 表示可读取。
  logic [5:0] rat [32];
  logic [P-1:0] free_map, phys_ready;
  // 提交映射与推测映射共用物理寄存器堆。
  logic [5:0] committed_rat[32];
  logic [P-1:0] committed_free;
  logic [N-1:0] mispredicted;
  logic [31:0] actual_target[N];
  logic delay_slot, repair_after_slot;
  logic [31:0] slot_prediction, repair_target;

  function automatic logic [31:0] predict_after(input op_t op, input logic [31:0] addr, displacement);
    logic [31:0] base;
    base = addr + 4;
    case (op)
      J, JAL: return {base[31:28], displacement[27:0]};
      BEQ, BNE, BLEZ, BGTZ, BLTZ, BGEZ, BLTZAL, BGEZAL:
        return displacement[31] ? base + displacement : addr + 8;
      default: return addr + 8;
    endcase
  endfunction

  wire illegal_slot = delay_slot && d0.branch_op;
  wire branch0 = !delay_slot && d0.branch_op;
  wire illegal_slot1 = branch0 && d1.branch_op;
  wire [4:0] dst0 = illegal_slot ? 5'd0 : d0.rd;
  wire [4:0] dst1 = illegal_slot1 ? 5'd0 : d1.rd;
  wire rob_slot_t h1 = h + 1'b1;
  wire retire = live[h] && finished[h];
  // 延迟槽可能还在取指，也可能正等待队首访存完成。
  wire retire_second = retire && live[h1] && finished[h1] && !repair_after_slot;
  wire miss0 = retire && mispredicted[h];
  wire miss1 = retire_second && mispredicted[h1];
  wire recover = (repair_after_slot && retire) || (miss0 && retire_second);
  // 从两端挑空闲标签。同一标签只会在 free list 只剩一项时被两路选中。
  logic [5:0] first_free, last_free;
  always_comb begin
    first_free = 0;
    last_free = 0;
    for (int p = 1; p < P; p++) begin
      if (free_map[P-p]) first_free = 6'(P-p);
      if (free_map[p]) last_free = 6'(p);
    end
  end
  wire [5:0] alloc0 = dst0 == 0 ? 6'd0 : first_free;
  wire [5:0] alloc1 = dst1 == 0 ? 6'd0 : dst0 == 0 ? first_free : last_free;
  wire [31:0] prediction0 = predict_after(d0.op, fpc, d0.imm);
  wire steer_after0 = delay_slot && slot_prediction != fpc + 4;
  wire take0 = !recover && fvalid[0] && count < rob_ptr_t'(N) && (dst0 == 0 || alloc0 != 0);
  wire pair_conflict = dst0 != 0 && (dst0 == d1.rs || dst0 == d1.rt || dst0 == dst1);
  wire take1 = take0 && fvalid[1] && count < rob_ptr_t'(N-1) && !steer_after0 && !pair_conflict &&
               (dst1 == 0 || (alloc1 != 0 && alloc1 != alloc0));
  wire steer_pair = take1 && branch0 && prediction0 != fpc + 8;
  wire steer = (take0 && steer_after0) || steer_pair;
  assign consume = {1'b0, take0} + {1'b0, take1};

  // 两边并行挑选可发射的整数项。队首访存就绪时优先使用通道 0。
  logic [1:0] pick, div_reserved, div_done;
  logic [N-1:0] is_div;
  rob_slot_t selected[2];
  logic alu_ready;
  rob_slot_t first_alu, last_alu;
  wire issue_mem = live[h] && !issued[h] && is_mem[h] && ra[h] && rb[h] && lready;
  always_comb begin
    alu_ready = 0;
    first_alu = 0;
    last_alu = 0;
    for (int n = 0; n < N; n++) begin
      if (live[N-1-n] && !issued[N-1-n] && ra[N-1-n] && rb[N-1-n] && !is_mem[N-1-n])
        first_alu = rob_slot_t'(N-1-n);
      if (live[n] && !issued[n] && ra[n] && rb[n] && !is_mem[n]) begin
        alu_ready = 1;
        last_alu = rob_slot_t'(n);
      end
    end
    pick[0] = issue_mem || alu_ready;
    pick[1] = alu_ready && (issue_mem || first_alu != last_alu);
    selected[0] = issue_mem ? h : first_alu;
    selected[1] = last_alu;
    // 除法结果已预约写口时，本路仍能发射访存或下一条除法。
    if (div_reserved[0] && !issue_mem && !is_div[selected[0]]) pick[0] = 0;
    if (div_reserved[1] && !is_div[selected[1]]) pick[1] = 0;
  end
  logic [1:0] rd_valid, x_valid;
  rob_slot_t rd_id[2], x_id[2];
  logic [5:0] rd_a[2], rd_b[2];
  logic [31:0] xa[2], xb[2], xi[2], xp[2], value[2], npc[2];
  logic xu[2], xs[2], xm[2], xc[2];
  logic [5:0] xd[2];
  op_t xo[2];
  logic [1:0] wb, write_int, br;
  rob_slot_t complete_slot[2];
  logic [5:0] complete_dest[2];
  logic [31:0] complete_value[2];
  for (genvar k = 0; k < 2; k++) begin : lane
    wire divide = xo[k] == DIVU || xo[k] == MODU;
    rob_slot_t div_slot;
    logic [5:0] div_dest;
    logic [31:0] div_value;
    alu unit (
        .clk, .flush(reset || recover), .div_start(x_valid[k] && divide),
        .in_slot(x_id[k]), .in_dest(xd[k]),
        .div_reserved(div_reserved[k]), .div_done(div_done[k]),
        .div_slot, .div_dest, .div_value,
        .op(xo[k]),
        .a(xa[k]),
        .b(xb[k]),
        .imm(xi[k]),
        .pc(xp[k]),
        .use_imm(xu[k]),
        .shamt(xs[k]),
        .value(value[k]),
        .next_pc(npc[k])
    );
    assign br[k] = x_valid[k] && !recover && xc[k];
    assign wb[k] = !recover && (div_done[k] || (x_valid[k] && !xm[k] && !divide));
    assign complete_slot[k] = div_done[k] ? div_slot : x_id[k];
    assign complete_dest[k] = div_done[k] ? div_dest : xd[k];
    assign complete_value[k] = div_done[k] ? div_value : value[k];
    assign write_int[k] = wb[k] && complete_dest[k] != 0;
  end
  assign redirect = recover || steer;
  assign target = recover ? (repair_after_slot ? repair_target : actual_target[h]) :
                  steer_pair ? prediction0 : slot_prediction;
  assign lstart = x_valid[0] && xm[0];
  assign lop = xo[0];
  assign lbase = xa[0];
  assign loffset = xi[0];
  assign ldata = xb[0];
  // Load 使用任意空闲的写口。只有两个 ALU 同时写回时才需要等待。
  assign lack = ldone && (pd[h] == 0 || !(&write_int));
  wire load_write = lack && pd[h] != 0;
  logic [1:0] bank_we;
  wire [5:0] wb_id[2];
  wire [31:0] read_a[2][2], read_b[2][2];
  // 两份 LUTRAM 都覆盖所有物理标签，每份只需一个写口。
  // last_writer 记录该地址的最新副本，写口与物理号完全解耦。
  logic [P-1:0] last_writer;
  always_ff @(posedge clk) begin
    if (reset) last_writer <= '0;
    else begin
      if (bank_we[0]) last_writer[wb_id[0]] <= 0;
      if (bank_we[1]) last_writer[wb_id[1]] <= 1;
    end
  end
  for (genvar b = 0; b < 2; b++) begin : bank
    (* ram_style="distributed" *) logic [31:0] data[P];
    wire load_here = load_write && (b == 0 ? !write_int[0] : write_int[0]);
    assign bank_we[b] = write_int[b] || load_here;
    assign wb_id[b] = load_here ? pd[h] : complete_dest[b];
    always_ff @(posedge clk) begin
      if (bank_we[b]) data[wb_id[b]] <= load_here ? lresult : complete_value[b];
    end
    for (genvar k = 0; k < 2; k++) begin : reads
      assign read_a[b][k] = data[rd_a[k]];
      assign read_b[b][k] = data[rd_b[k]];
    end
  end
  // 先锁存发射项与源标签，再读物理寄存器并锁存执行级输入。
  for (genvar k = 0; k < 2; k++) begin : pipe
    always_ff @(posedge clk) begin
      rd_valid[k] <= !reset && !recover && pick[k];
      rd_id[k] <= selected[k];
      rd_a[k] <= psa[selected[k]];
      rd_b[k] <= psb[selected[k]];
      x_valid[k] <= !reset && !recover && rd_valid[k];
      x_id[k] <= rd_id[k];
      xd[k] <= pd[rd_id[k]];
      xa[k] <= rd_a[k] == 0 ? 0 : last_writer[rd_a[k]] ? read_a[1][k] : read_a[0][k];
      xb[k] <= rd_b[k] == 0 ? 0 : last_writer[rd_b[k]] ? read_b[1][k] : read_b[0][k];
      xi[k] <= imm[rd_id[k]];
      xp[k] <= pc[rd_id[k]];
      xo[k] <= opcode[rd_id[k]];
      xu[k] <= uim[rd_id[k]];
      xs[k] <= shift_imm[rd_id[k]];
      xm[k] <= is_mem[rd_id[k]];
      xc[k] <= is_branch[rd_id[k]];
    end
  end
  // 实际写入物理寄存器时广播标签，既唤醒保留站，也覆盖同拍入队的依赖。
  function automatic logic broadcast(input logic [5:0] id);
    return (bank_we[0] && wb_id[0] == id) || (bank_we[1] && wb_id[1] == id);
  endfunction
  wire [5:0] a0 = rat[d0.rs], b0 = rat[d0.rt], a1 = rat[d1.rs], b1 = rat[d1.rt];
  task automatic insert_entry(input rob_slot_t n, input decode_t d, input logic [31:0] addr,
                              input logic [5:0] a, b, dest, old, input logic bad_slot);
    begin
      live[n] <= 1;
      issued[n] <= 0;
      finished[n] <= 0;
      mispredicted[n] <= 0;
      pc[n] <= addr;
      imm[n] <= d.imm;
      opcode[n] <= bad_slot ? BAD : d.op;
      is_div[n] <= !bad_slot && (d.op == DIVU || d.op == MODU);
      is_branch[n] <= d.branch_op && !bad_slot;
      is_mem[n] <= d.mem_op;
      uim[n] <= d.use_imm;
      shift_imm[n] <= d.shamt;
      psa[n] <= a;
      psb[n] <= b;
      ra[n] <= phys_ready[a] || broadcast(a);
      rb[n] <= phys_ready[b] || broadcast(b);
      pd[n] <= dest;
      stale[n] <= old;
      arch[n] <= d.rd;
    end
  endtask
  // 恢复映射按程序顺序计入本拍提交的两条指令。
  logic [P-1:0] next_committed_free;
  wire commit_dst0 = retire && pd[h] != 0;
  wire commit_dst1 = retire_second && pd[h1] != 0;
  always_comb begin
    next_committed_free = committed_free;
    if (commit_dst0) begin
      next_committed_free[stale[h]] = 1;
      next_committed_free[pd[h]] = 0;
    end
    if (commit_dst1) begin
      next_committed_free[stale[h1]] = 1;
      next_committed_free[pd[h1]] = 0;
    end
  end
  for (genvar g = 0; g < 32; g++) begin : mappings
    wire [5:0] retired_mapping = commit_dst1 && arch[h1] == g ? pd[h1] :
                                 commit_dst0 && arch[h] == g ? pd[h] : committed_rat[g];
    always_ff @(posedge clk) begin
      if (reset) begin
        rat[g] <= 6'(g);
        committed_rat[g] <= 6'(g);
      end else begin
        committed_rat[g] <= retired_mapping;
        if (recover) rat[g] <= retired_mapping;
        else if (take1 && dst1 != 0 && dst1 == g) rat[g] <= alloc1;
        else if (take0 && dst0 != 0 && dst0 == g) rat[g] <= alloc0;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (reset) begin
      head <= 0;
      tail <= 0;
      live <= 0;
      issued <= 0;
      finished <= 0;
      repair_after_slot <= 0;
      delay_slot <= 0;
      free_map <= RESET_FREE;
      phys_ready <= '1;
      committed_free <= RESET_FREE;
    end else if (recover) begin
      // 延迟槽提交后，清除所有更年轻指令及其流水级有效位。
      head <= 0;
      tail <= 0;
      live <= 0;
      issued <= 0;
      finished <= 0;
      delay_slot <= 0;
      repair_after_slot <= 0;
      phys_ready <= '1;
      free_map <= next_committed_free;
      committed_free <= next_committed_free;
    end else begin
      committed_free <= next_committed_free;
      if (miss0 || miss1) begin
        repair_after_slot <= 1;
        repair_target <= miss1 ? actual_target[h1] : actual_target[h];
      end
      for (int n = 0; n < N; n++) begin
        if (broadcast(psa[n])) ra[n] <= 1;
        if (broadcast(psb[n])) rb[n] <= 1;
      end
      for (int k = 0; k < 2; k++) begin
        if (pick[k]) issued[selected[k]] <= 1;
        if (wb[k]) finished[complete_slot[k]] <= 1;
        if (br[k]) begin
          actual_target[x_id[k]] <= npc[k];
          mispredicted[x_id[k]] <= npc[k] != predict_after(xo[k], xp[k], xi[k]);
        end
        if (bank_we[k]) phys_ready[wb_id[k]] <= 1;
      end
      if (lack) finished[h] <= 1;

      // 先检查队首，第二条只能与第一条一起提交。回收的是旧映射。
      if (retire) begin
        if (pd[h] != 0) free_map[stale[h]] <= 1;
        live[h] <= 0;
        head <= head + (retire_second ? rob_ptr_t'(2) : rob_ptr_t'(1));
      end
      if (retire_second) begin
        if (pd[h1] != 0) free_map[stale[h1]] <= 1;
        live[h1] <= 0;
      end
      if (take0) begin
        insert_entry(t, d0, fpc, a0, b0, alloc0, rat[dst0], illegal_slot);
        if (dst0 != 0) begin
          free_map[alloc0] <= 0;
          phys_ready[alloc0] <= 0;
        end
        delay_slot <= take1 ? (d1.branch_op && !illegal_slot1) : branch0;
        if (take1 && d1.branch_op && !illegal_slot1)
          slot_prediction <= predict_after(d1.op, fpc + 4, d1.imm);
        else if (branch0) slot_prediction <= prediction0;
        if (take1) begin
          insert_entry(t1, d1, fpc + 4, a1, b1, alloc1, rat[dst1], illegal_slot1);
          if (dst1 != 0) begin
            free_map[alloc1] <= 0;
            phys_ready[alloc1] <= 0;
          end
        end
        tail <= tail + rob_ptr_t'(consume);
      end
    end
  end
endmodule
