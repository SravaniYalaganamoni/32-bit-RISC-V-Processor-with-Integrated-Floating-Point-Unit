// -----------------------------------------------------------------------------
// soc_top.v  ?  PicoRV32 + simple on-chip RAM + memory-mapped FPU accelerator
// Address map:
//   0x0000_0000 ... on-chip RAM (size param)
//   0x4000_0000 ... FPU.DATA_A   (RW)
//   0x4000_0004 ... FPU.DATA_B   (RW)
//   0x4000_0008 ... FPU.OP       (RW)  [2:0] 000:add 001:sub 010:mul 011:div
//   0x4000_000C ... FPU.CTRLSTAT (bit0: req W1C, bit1: ready RO, [6:2] fflags)
//   0x4000_0010 ... FPU.RESULT   (RO)
// -----------------------------------------------------------------------------

module soc_top #(
  parameter MEM_WORDS = 16384  // 64 KB (16384 * 4B)
)(
  input  wire        clk,
  input  wire        rst_n
);

  // ------------- PicoRV32 <-> memory bus -------------
  wire        mem_valid;
  wire        mem_instr;
  reg         mem_ready;
  wire [31:0] mem_addr;
  wire [31:0] mem_wdata;
  wire [3:0]  mem_wstrb;
  reg  [31:0] mem_rdata;

  // ------------- Instantiate CPU core -------------
  picorv32 #(
    .STACKADDR (32'h0000_8000)   // stack top inside our 64KB RAM
  ) u_cpu (
    .clk         (clk),
    .resetn      (rst_n),
    .mem_valid   (mem_valid),
    .mem_instr   (mem_instr),
    .mem_ready   (mem_ready),
    .mem_addr    (mem_addr),
    .mem_wdata   (mem_wdata),
    .mem_wstrb   (mem_wstrb),
    .mem_rdata   (mem_rdata),
    .irq         (32'b0),
    .eoi         ()
  );

  // ---------------------------------------------------------------------------
  //  RAM + FPU address decode
  // ---------------------------------------------------------------------------
  localparam FPU_BASE = 32'h4000_0000;

  // Select lines (declare only ONCE here)
  wire fpu_sel = (mem_addr[31:20] == FPU_BASE[31:20]); // 0x4000_0xxx
  wire ram_sel = ~fpu_sel;

  // ------------- On-chip RAM -------------
  wire        ram_ready;
  wire [31:0] ram_rdata;

  simple_ram #(.MEM_WORDS(MEM_WORDS)) u_ram (
    .clk    (clk),
    .rst_n  (rst_n),
    .valid  (mem_valid & ram_sel),
    .addr   (mem_addr),
    .wdata  (mem_wdata),
    .wstrb  (mem_wstrb),
    .ready  (ram_ready),
    .rdata  (ram_rdata)
  );

  // ---------------------------------------------------------------------------
  //  FPU accelerator (memory-mapped)
  // ---------------------------------------------------------------------------

  // FPU bus helper signals
  wire        fpu_access;
  wire        fpu_wen;
  wire        fpu_ren;
  wire [5:0]  fpu_addr_off;   // enough to represent 0x00..0x3C

  assign fpu_access   = mem_valid & fpu_sel;
  assign fpu_wen      = fpu_access & (|mem_wstrb);
  assign fpu_ren      = fpu_access & ~(|mem_wstrb);
  assign fpu_addr_off = {mem_addr[5:2], 2'b00};  // => 0x00,0x04,0x08,0x0C,0x10,...

  // FPU register bank
  reg  [31:0] fpu_a, fpu_b, fpu_result_reg;
  reg  [2:0]  fpu_op;
  reg         fpu_req, fpu_req_pulse;
  reg         fpu_ready_reg;
  wire        fpu_ready;
  wire [31:0] fpu_result;
  wire [4:0]  fpu_fflags;

  // handshake: pulse 'req' for one cycle when CTRL bit0 written as '1'
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fpu_req        <= 1'b0;
      fpu_req_pulse  <= 1'b0;
    end else begin
      fpu_req       <= 1'b0;         // default: no request
      fpu_req_pulse <= 1'b0;
      if (fpu_wen && (fpu_addr_off == 6'h0C) && mem_wdata[0]) begin
        fpu_req       <= 1'b1;
        fpu_req_pulse <= 1'b1;
      end
    end
  end

  // Instantiate compute unit
  fpu_single u_fpu (
    .clk    (clk),
    .rst_n  (rst_n),
    .req    (fpu_req),
    .a      (fpu_a),
    .b      (fpu_b),
    .op     (fpu_op),
    .ready  (fpu_ready),
    .y      (fpu_result),
    .fflags (fpu_fflags)
  );

  // Latch result & ready bit
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fpu_ready_reg  <= 1'b0;
      fpu_result_reg <= 32'h0;
    end else begin
      // clear ready on new request
      if (fpu_req_pulse) begin
        fpu_ready_reg <= 1'b0;
      end
      // capture when complete
      if (fpu_ready) begin
        fpu_ready_reg  <= 1'b1;
        fpu_result_reg <= fpu_result;
      end
    end
  end

  // FPU register writes
  always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
      fpu_a  <= 32'h0;
      fpu_b  <= 32'h0;
      fpu_op <= 3'b000;
    end else if (fpu_wen) begin
      case (fpu_addr_off)
        6'h00: fpu_a  <= mem_wdata;
        6'h04: fpu_b  <= mem_wdata;
        6'h08: fpu_op <= mem_wdata[2:0];
        default: ;
      endcase
    end
  end

  // FPU reads
  reg [31:0] fpu_rdata;
  always @(*) begin
    case (fpu_addr_off)
      6'h00: fpu_rdata = fpu_a;
      6'h04: fpu_rdata = fpu_b;
      6'h08: fpu_rdata = {29'b0, fpu_op};
      6'h0C: fpu_rdata = {25'b0, fpu_fflags, fpu_ready_reg, 1'b0}; // [6:2]=fflags [1]=ready [0]=req(W1C)
      6'h10: fpu_rdata = fpu_result_reg;
      default: fpu_rdata = 32'hDEAD_BEEF;
    endcase
  end

  // ------------- Bus Mux -------------
  always @(*) begin
    mem_ready = 1'b0;
    mem_rdata = 32'h0;
    if (fpu_access) begin
      mem_ready = 1'b1;     // zero-wait-state MMIO
      mem_rdata = fpu_rdata;
    end else begin
      mem_ready = ram_ready;
      mem_rdata = ram_rdata;
    end
  end

endmodule

