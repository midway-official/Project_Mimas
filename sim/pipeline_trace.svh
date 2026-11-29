  // A line records events on the same rising CPU edge, before state updates.
  integer trace_fd = 0;
  integer cycle = 0;
  string trace_path;
  initial begin
    if ($value$plusargs("pipeline=%s", trace_path)) trace_fd = $fopen(trace_path, "w");
  end
  always @(posedge clk) begin
    cycle <= cycle + 1;
    if (trace_fd != 0 && !reset) begin
      $fdisplay(trace_fd, "%0d sample %0d %0d %0d %0d %0d %0d %0d", cycle,
                `TRACE_CORE.instruction_buffer.used, `TRACE_CORE.consume,
                `TRACE_CORE.ireq || `TRACE_CORE.irr, `TRACE_CORE.backend.recover,
                `TRACE_CORE.backend.steer, `TRACE_CORE.fetch_pushed,
                `TRACE_CORE.backend.pair_conflict && `TRACE_CORE.consume == 1 &&
                `TRACE_CORE.fvalid[1] && !`TRACE_CORE.backend.steer_after0);
      for (int k = 0; k < 2; k++) begin
        if (k == 0 ? `TRACE_CORE.backend.retire : `TRACE_CORE.backend.retire_second)
          $fdisplay(trace_fd, "%0d retire %0d", cycle, `TRACE_CORE.backend.h + mips_pkg::rob_slot_t'(k));
        if (`TRACE_CORE.backend.wb[k])
          $fdisplay(trace_fd, "%0d complete %0d", cycle, `TRACE_CORE.backend.complete_slot[k]);
        if (!`TRACE_CORE.backend.recover && `TRACE_CORE.backend.pick[k])
          $fdisplay(trace_fd, "%0d issue %0d %0d", cycle, `TRACE_CORE.backend.selected[k], k);
      end
      if (`TRACE_CORE.ack)
        $fdisplay(trace_fd, "%0d complete %0d", cycle, `TRACE_CORE.backend.h);
      for (int k = 0; k < 2; k++) begin
        if (k < int'(`TRACE_CORE.consume))
          $fdisplay(trace_fd, "%0d dispatch %0d %0d", cycle, `TRACE_CORE.backend.t + mips_pkg::rob_slot_t'(k), `TRACE_CORE.pc + 4*k);
      end
      if (`TRACE_CORE.backend.recover) $fdisplay(trace_fd, "%0d recover", cycle);
      if (`TRACE_CORE.redirect) $fdisplay(trace_fd, "%0d flush", cycle);
      for (int k = 0; k < 2; k++) begin
        if (k < int'(`TRACE_CORE.fetch_pushed))
          $fdisplay(trace_fd, "%0d fetch %0d", cycle, `TRACE_CORE.fetch_pc + 4*k);
      end
    end
  end
  final if (trace_fd != 0) $fclose(trace_fd);
