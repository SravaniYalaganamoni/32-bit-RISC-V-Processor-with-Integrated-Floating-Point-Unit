`timescale 1ns/1ps

module tb_soc;

  reg clk = 0;
  reg rst_n = 0;

  // instantiate DUT
  soc_top #(.MEM_WORDS(16384)) dut (
    .clk   (clk),
    .rst_n (rst_n)
  );

  // 100 MHz clock
  always #5 clk = ~clk;

  // --------------------------------------------------------------------------
  // Simple tasks to drive PicoRV32 memory bus "from outside"
  // NOTE: We are directly driving DUT's mem_* signals here to test the
  //       memory-mapped FPU path, independent of CPU execution.
  // --------------------------------------------------------------------------
  // For this, we must temporarily make mem_* ports visible.
  // Easiest way: in picorv32, these signals are already I/O of the core,
  // but inside soc_top they're wires. So here we'll *force* them via hierarchy.
  //
  // However, to keep things simple and synthesizable, we instead use
  // hierarchical force/release in the testbench.

  task bus_write;
    input [31:0] addr;
    input [31:0] data;
    integer i;
  begin
    // drive as data access
    force dut.mem_addr  = addr;
    force dut.mem_wdata = data;
    force dut.mem_wstrb = 4'b1111;
    force dut.mem_valid = 1'b1;
    force dut.mem_instr = 1'b0;

    // wait until ready
    @(posedge clk);
    while (dut.mem_ready !== 1'b1) begin
      @(posedge clk);
    end

    // deassert
    force dut.mem_valid = 1'b0;
    force dut.mem_wstrb = 4'b0000;
    @(posedge clk);

    // release so CPU could use later if needed
    release dut.mem_addr;
    release dut.mem_wdata;
    release dut.mem_wstrb;
    release dut.mem_valid;
    release dut.mem_instr;
  end
  endtask


  task bus_read;
    input  [31:0] addr;
    output [31:0] data;
  begin
    force dut.mem_addr  = addr;
    force dut.mem_wdata = 32'h0000_0000;
    force dut.mem_wstrb = 4'b0000;
    force dut.mem_valid = 1'b1;
    force dut.mem_instr = 1'b0;

    @(posedge clk);
    while (dut.mem_ready !== 1'b1) begin
      @(posedge clk);
    end

    data = dut.mem_rdata;

    force dut.mem_valid = 1'b0;
    @(posedge clk);

    release dut.mem_addr;
    release dut.mem_wdata;
    release dut.mem_wstrb;
    release dut.mem_valid;
    release dut.mem_instr;
  end
  endtask

  // --------------------------------------------------------------------------
  // Test sequence: exercise FPU add/sub/mul
  // FPU addresses (from soc_top):
  //   0x4000_0000 : DATA_A
  //   0x4000_0004 : DATA_B
  //   0x4000_0008 : OP       (000 add, 001 sub, 010 mul, 011 div)
  //   0x4000_000C : CTRL/STATUS (bit0=req W1C, bit1=ready RO, [6:2]=fflags)
  //   0x4000_0010 : RESULT
  // --------------------------------------------------------------------------

  localparam ADDR_FPU_A   = 32'h4000_0000;
  localparam ADDR_FPU_B   = 32'h4000_0004;
  localparam ADDR_FPU_OP  = 32'h4000_0008;
  localparam ADDR_FPU_CTL = 32'h4000_000C;
  localparam ADDR_FPU_RES = 32'h4000_0010;

  reg [31:0] rdata;

  initial begin
    // waveform
    $dumpfile("tb_soc.vcd");
    $dumpvars(0, tb_soc);

    // reset sequence
    rst_n = 0;
    repeat (10) @(posedge clk);
    rst_n = 1;
    repeat (5) @(posedge clk);

    // ---------------- Test 1: ADD (10 + 3) ----------------
    $display("TEST 1: FPU ADD (10 + 3)");
    bus_write(ADDR_FPU_A, 32'd10);
    bus_write(ADDR_FPU_B, 32'd3);
    bus_write(ADDR_FPU_OP, 32'd0);        // op = 000 (add)
    bus_write(ADDR_FPU_CTL, 32'h1);       // bit0=req

    // wait a few cycles for FPU to finish (in our fpu_single it's 1-cycle)
    repeat (5) @(posedge clk);

    bus_read(ADDR_FPU_RES, rdata);
    $display("  Result = %0d (0x%08h)", rdata, rdata);

    bus_read(ADDR_FPU_CTL, rdata);
    $display("  CTRL/STATUS = 0x%08h", rdata);

    // ---------------- Test 2: SUB (10 - 15) ----------------
    $display("TEST 2: FPU SUB (10 - 15)");
    bus_write(ADDR_FPU_A, 32'd10);
    bus_write(ADDR_FPU_B, 32'd15);
    bus_write(ADDR_FPU_OP, 32'd1);        // op = 001 (sub)
    bus_write(ADDR_FPU_CTL, 32'h1);       // req

    repeat (5) @(posedge clk);

    bus_read(ADDR_FPU_RES, rdata);
    $display("  Result = %0d (0x%08h)", $signed(rdata), rdata);

    // ---------------- Test 3: MUL (7 * 6) ----------------
    $display("TEST 3: FPU MUL (7 * 6)");
    bus_write(ADDR_FPU_A, 32'd7);
    bus_write(ADDR_FPU_B, 32'd6);
    bus_write(ADDR_FPU_OP, 32'd2);        // op = 010 (mul)
    bus_write(ADDR_FPU_CTL, 32'h1);       // req

    repeat (5) @(posedge clk);

    bus_read(ADDR_FPU_RES, rdata);
    $display("  Result = %0d (0x%08h)", rdata, rdata);

    // ---------------- Test 4: DIV (20 / 4) ----------------
    $display("TEST 4: FPU DIV (20 / 4)");
    bus_write(ADDR_FPU_A, 32'd20);
    bus_write(ADDR_FPU_B, 32'd4);
    bus_write(ADDR_FPU_OP, 32'd3);        // op = 011 (div)
    bus_write(ADDR_FPU_CTL, 32'h1);       // req

    repeat (5) @(posedge clk);

    bus_read(ADDR_FPU_RES, rdata);
    $display("  Result = %0d (0x%08h)", rdata, rdata);

    // ---------------- Test 5: DIV by zero (20 / 0) ----------------
    $display("TEST 5: FPU DIV (20 / 0)");
    bus_write(ADDR_FPU_A, 32'd20);
    bus_write(ADDR_FPU_B, 32'd0);
    bus_write(ADDR_FPU_OP, 32'd3);        // op = 011 (div)
    bus_write(ADDR_FPU_CTL, 32'h1);       // req

    repeat (5) @(posedge clk);

    bus_read(ADDR_FPU_RES, rdata);
    $display("  Result = %0d (0x%08h)", rdata, rdata);
    bus_read(ADDR_FPU_CTL, rdata);
    $display("  CTRL/STATUS (DZ flag in [6:2]) = 0x%08h", rdata);

    $display("All tests done.");
    repeat (20) @(posedge clk);
    $finish;
  end

endmodule

