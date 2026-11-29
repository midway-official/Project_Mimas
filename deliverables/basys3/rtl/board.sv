module board_io_filter #(
    parameter BUTTON_ACTIVE_LOW = 1'b0
) (
    input logic clk,
    reset,
    input logic [15:0] switches_async,
    input logic button_async,
    output logic [15:0] switches,
    output logic confirm_pressed
);
  (* ASYNC_REG = "TRUE" *) logic [15:0] switches_meta, switches_sync;
  (* ASYNC_REG = "TRUE" *) logic button_meta, button_sync;
  logic button_stable;
  logic [19:0] debounce_count;

  assign confirm_pressed = BUTTON_ACTIVE_LOW ? !button_stable : button_stable;

  always_ff @(posedge clk) begin
    if (reset) begin
      switches_meta <= 0;
      switches_sync <= 0;
      switches <= 0;
      button_meta <= BUTTON_ACTIVE_LOW;
      button_sync <= BUTTON_ACTIVE_LOW;
      button_stable <= BUTTON_ACTIVE_LOW;
      debounce_count <= 0;
    end else begin
      switches_meta <= switches_async;
      switches_sync <= switches_meta;
      button_meta <= button_async;
      button_sync <= button_meta;
      if (button_sync == button_stable) begin
        debounce_count <= 0;
      end else if (debounce_count == 20'd999999) begin
        button_stable <= button_sync;
        if (button_sync != BUTTON_ACTIVE_LOW) switches <= switches_sync;
        debounce_count <= 0;
      end else begin
        debounce_count <= debounce_count + 1'b1;
      end
    end
  end
endmodule

module board_display (
    input logic clk,
    input logic [3:0] results,
    output logic [7:0] segments,
    output logic [3:0] digit_enable
);
  logic [15:0] refresh_count = 0;
  logic [1:0] digit;
  logic [6:0] glyph;

  always_ff @(posedge clk) refresh_count <= refresh_count + 1'b1;

  always_comb begin
    digit = refresh_count[15:14];
    digit_enable = 4'b0000;
    digit_enable[digit] = 1'b1;
    if (results[digit]) glyph = 7'b0000110;
    else glyph = 7'b0111111;
    segments = {1'b0, glyph};
  end
endmodule

module board_cpu_clock (
    input logic clk,
    output logic cpu_clk
);
  (* shreg_extract = "no" *) logic [4:0] phase = 5'b01100;

  // 五级环形分频产生 20 MHz，连续两拍高、三拍低，上电复位期间保持运行。
  always_ff @(posedge clk) phase <= {phase[3:0], phase[4]};

`ifdef VERILATOR
  assign cpu_clk = phase[4];
`else
  BUFG global_buffer (
      .I(phase[4]),
      .O(cpu_clk)
  );
`endif
endmodule

module basys3_top (
    input logic CLK100MHZ,
    input logic [15:0] sw,
    input logic btnc,
    output logic [6:0] seg,
    output logic dp,
    output logic [3:0] an
);
  logic [19:0] startup_count = 0;
  wire reset = !(&startup_count);
  logic cpu_clk;
  logic [15:0] switches;
  logic confirm_pressed;
  logic [3:0] results;
  logic [7:0] segments;
  logic [3:0] digit_enable;

  always_ff @(posedge CLK100MHZ) begin
    if (!(&startup_count)) startup_count <= startup_count + 1'b1;
  end

  board_cpu_clock cpu_clock (
      .clk(CLK100MHZ),
      .cpu_clk
  );

  board_io_filter #(
      .BUTTON_ACTIVE_LOW(1'b0)
  ) inputs (
      .clk(CLK100MHZ),
      .reset,
      .switches_async(sw),
      .button_async(btnc),
      .switches,
      .confirm_pressed
  );

  palprime_soc soc (
      .clk(cpu_clk),
      .reset,
      .switches,
      .confirm_pressed,
      .results,
      .result_updated()
  );

  board_display display (
      .clk(CLK100MHZ),
      .results,
      .segments,
      .digit_enable
  );

  assign seg = ~segments[6:0];
  assign dp = ~segments[7];
  assign an = ~digit_enable;
endmodule

module ego2_top (
    input logic CLK_E,
    input logic [15:0] switches_in,
    input logic button_s0,
    output logic [7:0] seg,
    output logic [3:0] com
);
  logic [19:0] startup_count = 0;
  wire reset = !(&startup_count);
  logic cpu_clk;
  logic [15:0] switches;
  logic confirm_pressed;
  logic [3:0] results;
  logic [7:0] segments;
  logic [3:0] digit_enable;

  always_ff @(posedge CLK_E) begin
    if (!(&startup_count)) startup_count <= startup_count + 1'b1;
  end

  board_cpu_clock cpu_clock (
      .clk(CLK_E),
      .cpu_clk
  );

  board_io_filter #(
      .BUTTON_ACTIVE_LOW(1'b1)
  ) inputs (
      .clk(CLK_E),
      .reset,
      .switches_async(switches_in),
      .button_async(button_s0),
      .switches,
      .confirm_pressed
  );

  palprime_soc soc (
      .clk(cpu_clk),
      .reset,
      .switches,
      .confirm_pressed,
      .results,
      .result_updated()
  );

  board_display display (
      .clk(CLK_E),
      .results,
      .segments,
      .digit_enable
  );

  assign seg = segments;
  // 数码管从左至右为 SEG5 到 SEG8，SEG8 接 COM4。
  assign com = {digit_enable[0], digit_enable[1], digit_enable[2], digit_enable[3]};
endmodule
