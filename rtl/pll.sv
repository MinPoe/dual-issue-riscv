// PLL wrapper for DE1-SoC (Cyclone V)
// 50 MHz in, 50 MHz out - adjust multiply/divide for timing closure

module pll (
  input  logic refclk,
  output logic outclk,
  output logic locked
);

  wire [4:0] clk;

  altpll #(
    .intended_device_family("Cyclone V"),
    .lpm_type("altpll"),
    .operation_mode("NORMAL"),
    .inclk0_input_frequency(20000), // 50 MHz = 20000 ps
    .clk0_divide_by(1),
    .clk0_multiply_by(1),
    .clk0_duty_cycle(50),
    .clk0_phase_shift("0")
  ) u_pll (
    .inclk({1'b0, refclk}),
    .clk(clk),
    .locked(locked)
  );

  assign outclk = clk[0];

endmodule
