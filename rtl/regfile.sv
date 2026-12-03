// 32x32 register file, 4 read / 2 write
// x0 is hardwired to 0
// write-through: read returns the written value on a same-cycle write
// port A has priority over port B on same-address write

module regfile (
  input logic clk,

  // read ports (lane 0)
  input logic [4:0] rs1a_addr,
  input logic [4:0] rs2a_addr,
  output logic [31:0] rs1a_data,
  output logic [31:0] rs2a_data,

  // read ports (lane 1)
  input logic [4:0] rs1b_addr,
  input logic [4:0] rs2b_addr,
  output logic [31:0] rs1b_data,
  output logic [31:0] rs2b_data,

  // write port A (lane 0, higher priority)
  input logic we_a,
  input logic [4:0] rd_a_addr,
  input logic [31:0] rd_a_data,

  // write port B (lane 1)
  input logic we_b,
  input logic [4:0] rd_b_addr,
  input logic [31:0] rd_b_data
);

  logic [31:0] regs [1:31];

  // write-through helper: check both write ports, A has priority
  function automatic logic [31:0] read_port(
    input logic [4:0] addr
  );
    if (addr == 5'd0)
      return 32'd0;
    else if (we_a && addr == rd_a_addr)
      return rd_a_data;
    else if (we_b && addr == rd_b_addr)
      return rd_b_data;
    else
      return regs[addr];
  endfunction

  assign rs1a_data = read_port(rs1a_addr);
  assign rs2a_data = read_port(rs2a_addr);
  assign rs1b_data = read_port(rs1b_addr);
  assign rs2b_data = read_port(rs2b_addr);

  always_ff @(posedge clk) begin
    // port A wins on same-address write
    if (we_b && rd_b_addr != 5'd0)
      regs[rd_b_addr] <= rd_b_data;

    if (we_a && rd_a_addr != 5'd0)
      regs[rd_a_addr] <= rd_a_data;
  end

endmodule
