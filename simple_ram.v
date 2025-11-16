// -----------------------------------------------------------------------------
// simple_ram.v ? single-ported synchronous RAM for PicoRV32 bus
//  - 32-bit data, byte write enables
//  - one-cycle read latency (ready asserted next cycle)
//  - AW is fixed for 64KB (16384 words) => 2^14
// -----------------------------------------------------------------------------

module simple_ram #(
  parameter MEM_WORDS = 16384  // must match 2^AW
)(
  input  wire        clk,
  input  wire        rst_n,
  input  wire        valid,
  input  wire [31:0] addr,
  input  wire [31:0] wdata,
  input  wire [3:0]  wstrb,
  output wire        ready,
  output wire [31:0] rdata
);

  // address width for 16384 words = 2^14
  localparam AW = 14;

  // memory array
  reg [31:0] mem [0:MEM_WORDS-1];

  // internal regs for outputs
  reg        ready_reg;
  reg [31:0] rdata_reg;
  reg        valid_q;

  // temp write data
  reg [31:0] w;

  // word index (word-aligned)
  wire [AW-1:0] word_index = addr[AW+1:2];

  // main process
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      ready_reg <= 1'b0;
      rdata_reg <= 32'h0;
      valid_q   <= 1'b0;
    end else begin
      // ----------------- WRITE -----------------
      if (valid && |wstrb) begin
        w = mem[word_index];
        if (wstrb[0]) w[ 7: 0] = wdata[ 7: 0];
        if (wstrb[1]) w[15: 8] = wdata[15: 8];
        if (wstrb[2]) w[23:16] = wdata[23:16];
        if (wstrb[3]) w[31:24] = wdata[31:24];
        mem[word_index] <= w;
      end

      // ----------------- READ + READY (1-cycle latency) -----------------
      valid_q   <= valid;
      ready_reg <= valid_q;

      if (valid) begin
        rdata_reg <= mem[word_index];
      end
    end
  end

  assign ready = ready_reg;
  assign rdata = rdata_reg;

  // Optional program preload:
  // initial $readmemh("prog.hex", mem);

endmodule

