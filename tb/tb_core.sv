// testbench for scalar core
// loads imem hex, runs until tohost write or timeout, dumps retire trace

module tb_core;

  logic clk = 1'b0;
  logic rst_n = 1'b0;

  // instruction memory (banked even/odd for dual-issue fetch)
  logic [31:0] imem_even [0:4095];
  logic [31:0] imem_odd  [0:4095];
  logic [31:0] imem_addr, imem_rdata_lo, imem_rdata_hi;

  always_ff @(posedge clk) begin
    imem_rdata_lo <= imem_even[imem_addr[14:3]];
    imem_rdata_hi <= imem_odd[imem_addr[14:3]];
  end

  // data memory
  logic [31:0] dmem [0:8191];
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [3:0] dmem_we;

  // combinational read so MEM stage gets data in the same cycle
  assign dmem_rdata = dmem[dmem_addr[14:2]];

  always_ff @(posedge clk) begin
    if (dmem_we[0]) dmem[dmem_addr[14:2]][7:0] <= dmem_wdata[7:0];
    if (dmem_we[1]) dmem[dmem_addr[14:2]][15:8] <= dmem_wdata[15:8];
    if (dmem_we[2]) dmem[dmem_addr[14:2]][23:16] <= dmem_wdata[23:16];
    if (dmem_we[3]) dmem[dmem_addr[14:2]][31:24] <= dmem_wdata[31:24];
  end

  // retire trace
  logic retire_valid;
  logic [31:0] retire_pc, retire_insn, retire_rd_data;
  logic [31:0] retire_mem_addr, retire_mem_data;
  logic [4:0] retire_rd;

  // performance counters
  logic [31:0] cnt_cycle, cnt_instret, cnt_load_use, cnt_flush, cnt_fetch_empty;

  core u_core (
    .clk(clk),
    .rst_n(rst_n),
    .imem_addr(imem_addr),
    .imem_rdata_lo(imem_rdata_lo),
    .imem_rdata_hi(imem_rdata_hi),
    .dmem_addr(dmem_addr),
    .dmem_wdata(dmem_wdata),
    .dmem_we(dmem_we),
    .dmem_rdata(dmem_rdata),
    .retire_valid(retire_valid),
    .retire_pc(retire_pc),
    .retire_insn(retire_insn),
    .retire_rd(retire_rd),
    .retire_rd_data(retire_rd_data),
    .retire_mem_addr(retire_mem_addr),
    .retire_mem_data(retire_mem_data),
    .cnt_cycle(cnt_cycle),
    .cnt_instret(cnt_instret),
    .cnt_load_use(cnt_load_use),
    .cnt_flush(cnt_flush),
    .cnt_fetch_empty(cnt_fetch_empty)
  );

  localparam TOHOST = 32'h8001_0000;

  always #5 clk = ~clk;

  integer trace_fd;
  integer cycle;

  initial begin
    string hex_file, trace_file;
    if (!$value$plusargs("hex=%s", hex_file)) begin
      $display("ERROR: pass +hex=<file>");
      $finish;
    end
    if (!$value$plusargs("trace=%s", trace_file))
      trace_file = "rtl.trace";

    // load flat then split into even/odd banks
    begin
      logic [31:0] imem_flat [0:8191];
      $readmemh(hex_file, imem_flat);
      for (int i = 0; i < 4096; i++) begin
        imem_even[i] = imem_flat[2*i];
        imem_odd[i] = imem_flat[2*i + 1];
      end
    end
    trace_fd = $fopen(trace_file, "w");

    // hold reset for 2 cycles
    @(posedge clk);
    @(posedge clk);
    rst_n = 1'b1;

    for (cycle = 0; cycle < 100000; cycle = cycle + 1) begin
      @(posedge clk);
      if (retire_valid) begin
        $fwrite(trace_fd, "%08x %08x %02d %08x %08x %08x\n",
          retire_pc, retire_insn, retire_rd, retire_rd_data,
          retire_mem_addr, retire_mem_data);

        // stop on tohost write
        if (retire_mem_addr == TOHOST) begin
          $display("tohost written at cycle %0d", cycle);
          break;
        end
      end
    end

    if (cycle == 100000)
      $display("TIMEOUT: no tohost write after %0d cycles", cycle);

    // counter summary and invariant check
    $display("--- counters ---");
    $display("  cycle=%0d instret=%0d load_use=%0d flush=%0d fetch_empty=%0d",
      cnt_cycle, cnt_instret, cnt_load_use, cnt_flush, cnt_fetch_empty);
    if (cnt_cycle == cnt_instret + cnt_load_use + cnt_flush + cnt_fetch_empty)
      $display("  counter sum OK");
    else
      $display("  ERROR: counter sum mismatch (cycle != instret + lost)");

    $fclose(trace_fd);
    $finish;
  end

endmodule
