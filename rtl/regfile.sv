// 32x32 register file, 2 read / 1 write
// x0 is hardwired to 0
// write-through: read returns the written value on a same-cycle write

module regfile (
  input logic clk,

  // read ports
  input logic [4:0] rs1_addr,
  input logic [4:0] rs2_addr,
  output logic [31:0] rs1_data,
  output logic [31:0] rs2_data,

  // write port
  input logic we,
  input logic [4:0] rd_addr,
  input logic [31:0] rd_data
);

  logic [31:0] regs [1:31];

  // write-through for both ports
  assign rs1_data = (rs1_addr == 5'd0) ? 32'd0 :
                    (we && rs1_addr == rd_addr) ? rd_data :
                    regs[rs1_addr];

  assign rs2_data = (rs2_addr == 5'd0) ? 32'd0 :
                    (we && rs2_addr == rd_addr) ? rd_data :
                    regs[rs2_addr];

  always_ff @(posedge clk) begin
    if (we && rd_addr != 5'd0)
      regs[rd_addr] <= rd_data;
  end

endmodule
