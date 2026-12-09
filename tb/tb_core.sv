// testbench for dual-issue core
// loads imem hex, runs until tohost write or timeout, dumps retire trace

module tb_core;

  // memory size: 2^ABITS words per bank (total 4MB imem, 4MB dmem)
  localparam ABITS = 19;
  localparam MEM_WORDS = 1 << ABITS;

  logic clk = 1'b0;
  logic rst_n = 1'b0;

  // instruction memory (banked even/odd for dual-issue fetch)
  logic [31:0] imem_even [0:MEM_WORDS-1];
  logic [31:0] imem_odd  [0:MEM_WORDS-1];
  logic [31:0] imem_addr, imem_rdata_lo, imem_rdata_hi;

  always_ff @(posedge clk) begin
    imem_rdata_lo <= imem_even[imem_addr[ABITS+2:3]];
    imem_rdata_hi <= imem_odd[imem_addr[ABITS+2:3]];
  end

  // data memory
  logic [31:0] dmem [0:2*MEM_WORDS-1];
  logic [31:0] dmem_addr, dmem_wdata, dmem_rdata;
  logic [3:0] dmem_we;


  /* MMIO address decode */

  // 0x9000_xxxx = MMIO region
  wire mmio_sel = (dmem_addr[31:16] == 16'h9000);
  wire [3:0] dmem_we_mem = mmio_sel ? 4'b0000 : dmem_we;

  // UART TX (small divider for fast simulation)
  logic uart_tx_pin;
  logic uart_ready;
  wire uart_wr = mmio_sel && (dmem_addr[3:2] == 2'd0) && (|dmem_we);

  uart_tx #(.CLKS_PER_BIT(4)) u_uart (
    .clk(clk),
    .rst_n(rst_n),
    .wr_en(uart_wr),
    .wr_data(dmem_wdata[7:0]),
    .ready(uart_ready),
    .tx(uart_tx_pin)
  );

  // MMIO read mux
  // 0x9000_0000: UART TX data (write-only)
  // 0x9000_0004: UART TX status (bit 0 = ready)
  logic [31:0] mmio_rdata;
  always_comb begin
    case (dmem_addr[3:2])
      2'd1:    mmio_rdata = {31'd0, uart_ready};  // status
      default: mmio_rdata = 32'd0;
    endcase
  end

  assign dmem_rdata = mmio_sel ? mmio_rdata : dmem[dmem_addr[ABITS+2:2]];

  always_ff @(posedge clk) begin
    if (dmem_we_mem[0]) dmem[dmem_addr[ABITS+2:2]][7:0] <= dmem_wdata[7:0];
    if (dmem_we_mem[1]) dmem[dmem_addr[ABITS+2:2]][15:8] <= dmem_wdata[15:8];
    if (dmem_we_mem[2]) dmem[dmem_addr[ABITS+2:2]][23:16] <= dmem_wdata[23:16];
    if (dmem_we_mem[3]) dmem[dmem_addr[ABITS+2:2]][31:24] <= dmem_wdata[31:24];
  end

  // log UART writes to stdout
  always @(posedge clk) begin
    if (uart_wr && rst_n)
      $write("%c", dmem_wdata[7:0]);
  end

  // lane 0 retire trace
  logic retire_valid;
  logic [31:0] retire_pc, retire_insn, retire_rd_data;
  logic [31:0] retire_mem_addr, retire_mem_data;
  logic [4:0] retire_rd;

  // lane 1 retire trace
  logic retire1_valid;
  logic [31:0] retire1_pc, retire1_insn, retire1_rd_data;
  logic [4:0] retire1_rd;

  // performance counters
  logic [31:0] cnt_cycle, cnt_instret, cnt_load_use, cnt_flush, cnt_fetch_empty;
  logic [31:0] cnt_dual, cnt_pair_hazard, cnt_div_stall;

  core u_core (
    .clk(clk),
    .rst_n(rst_n),
    .halt(1'b0),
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
    .retire1_valid(retire1_valid),
    .retire1_pc(retire1_pc),
    .retire1_insn(retire1_insn),
    .retire1_rd(retire1_rd),
    .retire1_rd_data(retire1_rd_data),
    .cnt_cycle(cnt_cycle),
    .cnt_instret(cnt_instret),
    .cnt_load_use(cnt_load_use),
    .cnt_flush(cnt_flush),
    .cnt_fetch_empty(cnt_fetch_empty),
    .cnt_dual(cnt_dual),
    .cnt_pair_hazard(cnt_pair_hazard),
    .cnt_div_stall(cnt_div_stall)
  );

  always #5 clk = ~clk;

  integer trace_fd;
  integer cycle;
  integer max_cycles;
  logic [31:0] tohost_addr;

  initial begin
    string hex_file, trace_file;
    if (!$value$plusargs("hex=%s", hex_file)) begin
      $display("ERROR: pass +hex=<file>");
      $finish;
    end
    if (!$value$plusargs("trace=%s", trace_file))
      trace_file = "rtl.trace";

    if (!$value$plusargs("max_cycles=%d", max_cycles))
      max_cycles = 100000;

    if (!$value$plusargs("tohost=%h", tohost_addr))
      tohost_addr = 32'h8001_0000;

    // load flat then split into even/odd banks, also init dmem
    begin
      logic [31:0] imem_flat [0:2*MEM_WORDS-1];
      $readmemh(hex_file, imem_flat);
      for (int i = 0; i < MEM_WORDS; i++) begin
        imem_even[i] = imem_flat[2*i];
        imem_odd[i] = imem_flat[2*i + 1];
      end
      for (int i = 0; i < 2*MEM_WORDS; i++)
        dmem[i] = imem_flat[i];
    end
    trace_fd = $fopen(trace_file, "w");

    // hold reset for 2 cycles
    @(posedge clk);
    @(posedge clk);
    rst_n = 1'b1;

    for (cycle = 0; cycle < max_cycles; cycle = cycle + 1) begin
      @(posedge clk);

      // lane 0 retires first
      if (retire_valid) begin
        $fwrite(trace_fd, "%08x %08x %02d %08x %08x %08x\n",
          retire_pc, retire_insn, retire_rd, retire_rd_data,
          retire_mem_addr, retire_mem_data);

        if (retire_mem_addr == tohost_addr) begin
          $display("tohost = %0d (cycle %0d)", retire_mem_data, cycle);
          break;
        end
      end

      // lane 1 retires second (ALU-only, no mem)
      if (retire1_valid) begin
        $fwrite(trace_fd, "%08x %08x %02d %08x %08x %08x\n",
          retire1_pc, retire1_insn, retire1_rd, retire1_rd_data,
          32'd0, 32'd0);
      end
    end

    if (cycle == max_cycles)
      $display("TIMEOUT: no tohost write after %0d cycles", max_cycles);

    // optional signature dump (pass +sig=file +sig_start=addr +sig_end=addr)
    begin
      string sig_file;
      int sig_start, sig_end, sig_fd;
      if ($value$plusargs("sig=%s", sig_file) &&
          $value$plusargs("sig_start=%h", sig_start) &&
          $value$plusargs("sig_end=%h", sig_end)) begin
        sig_fd = $fopen(sig_file, "w");
        for (int addr = sig_start; addr < sig_end; addr = addr + 4)
          $fwrite(sig_fd, "%08x\n", dmem[addr[ABITS+2:2]]);
        $fclose(sig_fd);
      end
    end

    // counter summary
    $display("--- counters ---");
    $display("  cycle=%0d instret=%0d load_use=%0d flush=%0d fetch_empty=%0d",
      cnt_cycle, cnt_instret, cnt_load_use, cnt_flush, cnt_fetch_empty);
    $display("  dual=%0d pair_hazard=%0d div_stall=%0d", cnt_dual, cnt_pair_hazard, cnt_div_stall);
    $display("  IPC=%0d.%02d", cnt_instret / cnt_cycle,
      (cnt_instret * 32'd100 / cnt_cycle) % 32'd100);

    $fclose(trace_fd);
    $finish;
  end

endmodule
