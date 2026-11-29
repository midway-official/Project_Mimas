module sim_top(input logic clk,reset,requ_ready,resp_valid,input logic [31:0] resp_rdata,
  output logic requ_valid,requ_type,requ_exdat,resp_ready,
  output logic [21:0] requ_addr, output logic [31:0] requ_wdata,
  output logic [3:0] requ_wstrb, output logic commit,dual,branches,branch_wait,violation,ooo,
  output logic flush, recover, flush_during_refill, prefetch_during_branch,
  output logic [1:0] branch_commits, misses,
  output logic wrong_writeback, nested_branches, younger_branch_first,
  output logic killed_load, killed_store, delay_load, delay_store, device_prediction,
  output logic [mips_pkg::PHYS_REGS-1:0] squashed_tags, allocated_tags,
  output logic rob_full, tags_exhausted, retire_wrap,
  output logic [2:0] queued,
  output logic [1:0] pushed, popped,
  output logic [1:0] issue_valid, output logic [31:0] issue_pc0,issue_pc1,
  output logic commit_second, same_parity_wb, wb_collision, lsu_wait, lsu_with_alu,
  output logic dual_div, output logic [1:0] issue_div,
  output logic [31:0] commit_pc,commit_value,commit_pc1,commit_value1,
  output logic [4:0] commit_rd,commit_rd1);
  mips32_core dut(.resp_exdat(1'b0),.*);
  import mips_pkg::*;
  wire rob_slot_t h=dut.backend.h;
  wire [5:0] dest=dut.backend.pd[h];
  wire rob_slot_t h1=dut.backend.h1;
  wire [5:0] dest1=dut.backend.pd[h1];
  wire [5:0] write0=dut.backend.wb_id[0], write1=dut.backend.wb_id[1];
  assign issue_valid=dut.backend.pick;
  assign issue_pc0=dut.backend.pc[dut.backend.selected[0]];
  assign issue_pc1=dut.backend.pc[dut.backend.selected[1]];
  assign commit=dut.backend.retire;
  assign commit_second=dut.backend.retire_second;
  assign commit_pc=dut.backend.pc[h];
  assign commit_pc1=dut.backend.pc[h1];
  assign commit_rd=dest==0 ? 0 : dut.backend.arch[h];
  assign commit_rd1=dest1==0 ? 0 : dut.backend.arch[h1];
  assign commit_value=dut.backend.last_writer[dest] ? dut.backend.bank[1].data[dest] :
                                                       dut.backend.bank[0].data[dest];
  assign commit_value1=dut.backend.last_writer[dest1] ? dut.backend.bank[1].data[dest1] :
                                                         dut.backend.bank[0].data[dest1];
  assign dual=&dut.backend.pick;
  assign same_parity_wb=(&dut.backend.bank_we) && write0[0]==write1[0];
  assign wb_collision=(&dut.backend.bank_we) && write0==write1;
  assign lsu_wait=dut.done && !dut.ack;
  assign lsu_with_alu=dut.backend.load_write && (|dut.backend.write_int);
  assign dual_div=dut.backend.x_valid[0] && dut.backend.x_valid[1] &&
    (dut.backend.xo[0]==mips_pkg::DIVU || dut.backend.xo[0]==mips_pkg::MODU) &&
    (dut.backend.xo[1]==mips_pkg::DIVU || dut.backend.xo[1]==mips_pkg::MODU);
  assign issue_div[0]=dut.backend.pick[0] &&
    (dut.backend.opcode[dut.backend.selected[0]]==mips_pkg::DIVU ||
     dut.backend.opcode[dut.backend.selected[0]]==mips_pkg::MODU);
  assign issue_div[1]=dut.backend.pick[1] &&
    (dut.backend.opcode[dut.backend.selected[1]]==mips_pkg::DIVU ||
     dut.backend.opcode[dut.backend.selected[1]]==mips_pkg::MODU);
  assign branch_commits={1'b0,commit && dut.backend.is_branch[h]} +
                        {1'b0,commit_second && dut.backend.is_branch[h1]};
  assign misses={1'b0,dut.backend.miss0}+{1'b0,dut.backend.miss1};
  assign branches=branch_commits!=0;
  assign flush=dut.redirect;
  assign recover=dut.backend.recover;
  assign device_prediction=flush && !recover && dut.backend.target[21:12]==mips_pkg::MMIO_PAGE;
  assign flush_during_refill=flush && (dut.ireq || dut.irr);
  assign queued=dut.instruction_buffer.used;
  assign pushed=dut.fetch_pushed;
  assign popped=dut.consume;
  assign branch_wait=dut.backend.take0 && dut.backend.branch0 &&
                     (!dut.backend.phys_ready[dut.backend.rat[dut.d0.rs]] ||
                      !dut.backend.phys_ready[dut.backend.rat[dut.d0.rt]]);
  wire [ROB_ENTRIES-1:0] active_branches=dut.backend.live & dut.backend.is_branch;
  assign rob_full=dut.backend.count==rob_ptr_t'(ROB_ENTRIES);
  assign tags_exhausted=dut.backend.free_map=='0;
  assign retire_wrap=commit_second && (&h);
  assign nested_branches=$countones(active_branches)>1;
  assign prefetch_during_branch=(|(active_branches & ~dut.backend.finished)) && popped!=0;
  // Replay the live ROB in program order over the committed map on every cycle.
  logic [5:0] replay[32];
  logic [PHYS_REGS-1:0] free_committed, free_spec;
  always_comb begin
    violation=dut.backend.count > rob_ptr_t'(ROB_ENTRIES);
    wrong_writeback=0;
    younger_branch_first=0;
    killed_load=0;
    killed_store=0;
    squashed_tags=0;
    allocated_tags=0;
    if (dut.backend.take0 && dut.backend.alloc0!=0) allocated_tags[dut.backend.alloc0]=1;
    if (dut.backend.take1 && dut.backend.alloc1!=0) allocated_tags[dut.backend.alloc1]=1;
    free_committed='1;
    for (int g=0; g<32; g++) begin
      replay[g]=dut.backend.committed_rat[g];
      if (!free_committed[replay[g]] || replay[g]>=6'(PHYS_REGS)) violation=1;
      free_committed[replay[g]]=0;
    end
    free_spec=free_committed;
    for (int age=0; age<ROB_ENTRIES; age++) begin
      rob_slot_t slot;
      slot=h+rob_slot_t'(age);
      if (dut.backend.live[slot] != (age < int'(dut.backend.count))) violation=1;
      if (active_branches[slot] && !dut.backend.finished[slot])
        for (int later=age+1; later<ROB_ENTRIES; later++) begin
          rob_slot_t young;
          young=h+rob_slot_t'(later);
          if (active_branches[young] && dut.backend.finished[young] && dut.backend.mispredicted[young])
            younger_branch_first=1;
        end
      if (recover && dut.backend.live[slot] && age >= (commit_second ? 2 : 1)) begin
        if (dut.backend.pd[slot]!=0) squashed_tags[dut.backend.pd[slot]]=1;
        if (dut.backend.opcode[slot]==mips_pkg::LW) killed_load=1;
        if (dut.backend.opcode[slot]==mips_pkg::SW) killed_store=1;
      end
      if (dut.backend.live[slot] && dut.backend.pd[slot]!=0) begin
        if (replay[dut.backend.arch[slot]]!=dut.backend.stale[slot] ||
            !free_spec[dut.backend.pd[slot]]) violation=1;
        replay[dut.backend.arch[slot]]=dut.backend.pd[slot];
        free_spec[dut.backend.pd[slot]]=0;
        if (recover && age >= (commit_second ? 2 : 1) && dut.backend.finished[slot])
          wrong_writeback=1;
      end
    end
    for (int g=0; g<32; g++) if (replay[g]!=dut.backend.rat[g]) violation=1;
    if (free_spec!=dut.backend.free_map || free_committed!=dut.backend.committed_free)
      violation=1;
    if (dut.backend.lstart && dut.backend.x_id[0]!=h) violation=1;
    if (dut.ireq && dut.ia[21:12]==mips_pkg::MMIO_PAGE) violation=1;
    if (recover && (popped!=0 || !flush)) violation=1;
  end
  assign delay_load=recover && dut.backend.repair_after_slot && dut.backend.opcode[h]==mips_pkg::LW;
  assign delay_store=recover && dut.backend.repair_after_slot && dut.backend.opcode[h]==mips_pkg::SW;
  // An older, unissued station remains in the ROB when a younger one issues.
  always_comb begin
    ooo=0;
    for(int age=0;age<ROB_ENTRIES;age++) begin
      rob_slot_t slot;
      slot=h+rob_slot_t'(age);
      for(int k=0;k<2;k++)
        if(dut.backend.pick[k] &&
           rob_slot_t'(dut.backend.selected[k]-h)>rob_slot_t'(age) &&
           dut.backend.live[slot] && !dut.backend.issued[slot] &&
           !(dut.backend.pick[0] && dut.backend.selected[0]==slot) &&
           !(dut.backend.pick[1] && dut.backend.selected[1]==slot))
          ooo=1;
    end
  end
  `define TRACE_CORE dut
  `include "sim/pipeline_trace.svh"
  `undef TRACE_CORE
endmodule
