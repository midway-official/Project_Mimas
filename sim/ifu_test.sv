module ifu_test;
  logic clk = 0, reset = 1, redirect = 0, drain = 1, grant = 1;
  logic [31:0] target = 0;
  wire [1:0] valid, pushed, out_valid;
  wire [31:0] pc, i0, i1, out_pc, out_i0, out_i1;
  wire [21:0] addr;
  wire req, rr;
  logic rv = 0;
  logic [31:0] data;
  wire [1:0] popped = drain && !redirect ? (out_valid[1] ? 2 : {1'b0, out_valid[0]}) : 0;
  ifu fetch(.clk, .reset, .redirect, .target, .consume(pushed), .valid,
            .pc, .i0, .i1, .req, .addr, .grant, .rv, .data, .rr);
  fetch_fifo fifo(.clk, .reset, .flush(redirect), .in_valid(valid), .in_pc(pc),
                  .in_i0(i0), .in_i1(i1), .pushed, .popped, .out_valid, .out_pc,
                  .out_i0, .out_i1);

  function automatic logic [31:0] word(input logic [31:0] address);
    return 32'h12345678 ^ address;
  endfunction

  logic [31:0] expected_in = 0, expected_out = 0;
  integer requests = 0;
  always @(posedge clk) begin
    rv <= req && grant;
    if (req && grant) begin
      requests <= requests + 1;
      data <= word({10'b0, addr});
    end
    if (rv && !rr) $fatal(1, "unconsumed refill");
    if (redirect) begin
      if (pushed != 0) $fatal(1, "old path entered FIFO on redirect");
      expected_in <= target;
      expected_out <= target;
    end else begin
      if (pushed != 0) begin
        if (pc !== expected_in || i0 !== word(expected_in) ||
            (pushed == 2 && i1 !== word(expected_in + 4))) $fatal(1, "IFU PC/data");
        expected_in <= expected_in + 4 * pushed;
      end
      if (popped != 0) begin
        if (out_pc !== expected_out || out_i0 !== word(expected_out) ||
            (popped == 2 && out_i1 !== word(expected_out + 4))) $fatal(1, "FIFO PC/data");
        expected_out <= expected_out + 4 * popped;
      end
    end
  end

  task automatic tick;
    #2 clk = 1;
    #2 clk = 0;
    #1;
  endtask
  task automatic jump(input logic [31:0] address);
    redirect = 1;
    target = address;
    tick();
    redirect = 0;
    #1;
  endtask

  integer reads_before;
  initial begin
    tick();
    reset = 0;
    while (expected_in < 512) tick();
    if (requests != 128) $fatal(1, "cold fill count");
    jump(0);
    reads_before = requests;
    for (int n = 0; n < 64; n++) begin
      if (pushed !== 2 || pc !== 8*n) $fatal(1, "warm-stream bubble at group %0d", n);
      tick();
    end
    if (requests != reads_before) $fatal(1, "unexpected warm refill");
    // Let the final packet retire from the FIFO and launch a cold miss.
    tick();
    grant = 0;
    jump(12);
    repeat (3) begin
      if (!req || addr != 512) $fatal(1, "redirect changed pending request");
      tick();
    end
    grant = 1;
    while (!valid[0]) tick();
    if (pc != 12 || pushed != 1) $fatal(1, "high-half redirect");
    tick();
    if (pc != 16 || pushed != 2) $fatal(1, "high-half continuation");
    if (requests != reads_before + 2) $fatal(1, "redirect failed to drain refill");
    drain = 0;
    while (pushed != 0) tick();
    repeat (5) begin
      if (pc !== expected_in || valid !== 2'b11 || pushed != 0 ||
          i0 !== word(pc) || i1 !== word(pc + 4)) $fatal(1, "stalled packet changed");
      tick();
    end
    drain = 1;
    tick();
    repeat (8) begin
      if (pushed != 2) $fatal(1, "bubble after backpressure");
      tick();
    end
    $display("IFU PASS: 64 consecutive FIFO handshakes, 128 instructions, 0 warm refill reads");
    $finish;
  end
  initial #20000 $fatal(1, "IFU timeout");
endmodule
