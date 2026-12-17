// Open-source (Yosys + nextpnr-ice40) replacements for the Lattice Radiant
// primitives and IP used by the VERA FPGA sources:
//   SP256K   -> SB_SPRAM256KA   (same block, Radiant port names)
//   pmi_dsp  -> SB_MAC16        (same block and parameters, Radiant name)
//   WARMBOOT -> SB_WARMBOOT     (FPGA reconfiguration from the SPI flash)
//   palette_ram, sprite_ram (Radiant IPX, PDP4K) -> inferred SB_RAM40_4K,
//            unregistered output ("noreg": data one clock after the address),
//            palette preloaded from source/palette_ram.mem, sprites zeroed.

module SP256K(
    input  wire        CK,
    input  wire [13:0] AD,
    input  wire [15:0] DI,
    output wire [15:0] DO,
    input  wire  [3:0] MASKWE,
    input  wire        WE,
    input  wire        CS,
    input  wire        STDBY,
    input  wire        SLEEP,
    input  wire        PWROFF_N);

    SB_SPRAM256KA spram(
        .CLOCK(CK), .ADDRESS(AD), .DATAIN(DI), .DATAOUT(DO),
        .MASKWREN(MASKWE), .WREN(WE), .CHIPSELECT(CS),
        .STANDBY(STDBY), .SLEEP(SLEEP), .POWEROFF(PWROFF_N));
endmodule

module WARMBOOT(
    input  wire BOOT,
    input  wire S1,
    input  wire S0);

    SB_WARMBOOT wb(.BOOT(BOOT), .S1(S1), .S0(S0));
endmodule

(* keep_hierarchy *)
module pmi_dsp(
    input  wire [15:0] A, B, C, D,
    output wire [31:0] O,
    input  wire        CLK, CE,
    input  wire        IRSTTOP, IRSTBOT, ORSTTOP, ORSTBOT,
    input  wire        AHOLD, BHOLD, CHOLD, DHOLD,
    input  wire        OHOLDTOP, OHOLDBOT, OLOADTOP, OLOADBOT,
    input  wire        ADDSUBTOP, ADDSUBBOT,
    output wire        CO,
    input  wire        CI, ACCUMCI,
    output wire        ACCUMCO,
    input  wire        SIGNEXTIN,
    output wire        SIGNEXTOUT);

    parameter [0:0] NEG_TRIGGER              = 1'b0;
    parameter [0:0] C_REG                    = 1'b0;
    parameter [0:0] A_REG                    = 1'b0;
    parameter [0:0] B_REG                    = 1'b0;
    parameter [0:0] D_REG                    = 1'b0;
    parameter [0:0] TOP_8x8_MULT_REG         = 1'b0;
    parameter [0:0] BOT_8x8_MULT_REG         = 1'b0;
    parameter [0:0] PIPELINE_16x16_MULT_REG1 = 1'b0;
    parameter [0:0] PIPELINE_16x16_MULT_REG2 = 1'b0;
    parameter [1:0] TOPOUTPUT_SELECT         = 2'b00;
    parameter [1:0] TOPADDSUB_LOWERINPUT     = 2'b00;
    parameter [0:0] TOPADDSUB_UPPERINPUT     = 1'b0;
    parameter [1:0] TOPADDSUB_CARRYSELECT    = 2'b00;
    parameter [1:0] BOTOUTPUT_SELECT         = 2'b00;
    parameter [1:0] BOTADDSUB_LOWERINPUT     = 2'b00;
    parameter [0:0] BOTADDSUB_UPPERINPUT     = 1'b0;
    parameter [1:0] BOTADDSUB_CARRYSELECT    = 2'b00;
    parameter [0:0] MODE_8x8                 = 1'b0;
    parameter [0:0] A_SIGNED                 = 1'b0;
    parameter [0:0] B_SIGNED                 = 1'b0;

    SB_MAC16 #(
        .NEG_TRIGGER(NEG_TRIGGER), .C_REG(C_REG), .A_REG(A_REG), .B_REG(B_REG), .D_REG(D_REG),
        .TOP_8x8_MULT_REG(TOP_8x8_MULT_REG), .BOT_8x8_MULT_REG(BOT_8x8_MULT_REG),
        .PIPELINE_16x16_MULT_REG1(PIPELINE_16x16_MULT_REG1),
        .PIPELINE_16x16_MULT_REG2(PIPELINE_16x16_MULT_REG2),
        .TOPOUTPUT_SELECT(TOPOUTPUT_SELECT), .TOPADDSUB_LOWERINPUT(TOPADDSUB_LOWERINPUT),
        .TOPADDSUB_UPPERINPUT(TOPADDSUB_UPPERINPUT), .TOPADDSUB_CARRYSELECT(TOPADDSUB_CARRYSELECT),
        .BOTOUTPUT_SELECT(BOTOUTPUT_SELECT), .BOTADDSUB_LOWERINPUT(BOTADDSUB_LOWERINPUT),
        .BOTADDSUB_UPPERINPUT(BOTADDSUB_UPPERINPUT), .BOTADDSUB_CARRYSELECT(BOTADDSUB_CARRYSELECT),
        .MODE_8x8(MODE_8x8), .A_SIGNED(A_SIGNED), .B_SIGNED(B_SIGNED)
    ) mac (
        .CLK(CLK), .CE(CE), .A(A), .B(B), .C(C), .D(D),
        .AHOLD(AHOLD), .BHOLD(BHOLD), .CHOLD(CHOLD), .DHOLD(DHOLD),
        .IRSTTOP(IRSTTOP), .IRSTBOT(IRSTBOT), .ORSTTOP(ORSTTOP), .ORSTBOT(ORSTBOT),
        .OLOADTOP(OLOADTOP), .OLOADBOT(OLOADBOT), .ADDSUBTOP(ADDSUBTOP), .ADDSUBBOT(ADDSUBBOT),
        .OHOLDTOP(OHOLDTOP), .OHOLDBOT(OHOLDBOT), .CI(CI), .ACCUMCI(ACCUMCI), .SIGNEXTIN(SIGNEXTIN),
        .O(O), .CO(CO), .ACCUMCO(ACCUMCO), .SIGNEXTOUT(SIGNEXTOUT));
endmodule

module palette_ram(
    input  wire        rst_i,
    input  wire        wr_clk_i,
    input  wire        rd_clk_i,
    input  wire        wr_clk_en_i,
    input  wire        rd_en_i,
    input  wire        rd_clk_en_i,
    input  wire        wr_en_i,
    input  wire  [1:0] ben_i,
    input  wire [15:0] wr_data_i,
    input  wire  [7:0] wr_addr_i,
    input  wire  [7:0] rd_addr_i,
    output reg  [15:0] rd_data_o);

    reg [15:0] mem[0:255];
    initial $readmemh("palette_ram.mem", mem);

    always @(posedge wr_clk_i) begin
        if (wr_en_i && wr_clk_en_i) begin
            if (ben_i[1]) mem[wr_addr_i][15:8] <= wr_data_i[15:8];
            if (ben_i[0]) mem[wr_addr_i][7:0]  <= wr_data_i[7:0];
        end
    end

    always @(posedge rd_clk_i)
        if (rd_en_i && rd_clk_en_i) rd_data_o <= mem[rd_addr_i];
endmodule

module sprite_ram(
    input  wire        rst_i,
    input  wire        wr_clk_i,
    input  wire        rd_clk_i,
    input  wire        wr_clk_en_i,
    input  wire        rd_en_i,
    input  wire        rd_clk_en_i,
    input  wire        wr_en_i,
    input  wire  [3:0] ben_i,
    input  wire [31:0] wr_data_i,
    input  wire  [7:0] wr_addr_i,
    input  wire  [7:0] rd_addr_i,
    output reg  [31:0] rd_data_o);

    reg [31:0] mem[0:255];
    integer i;
    initial for (i = 0; i < 256; i = i + 1) mem[i] = 32'd0;

    always @(posedge wr_clk_i) begin
        if (wr_en_i && wr_clk_en_i) begin
            if (ben_i[3]) mem[wr_addr_i][31:24] <= wr_data_i[31:24];
            if (ben_i[2]) mem[wr_addr_i][23:16] <= wr_data_i[23:16];
            if (ben_i[1]) mem[wr_addr_i][15:8]  <= wr_data_i[15:8];
            if (ben_i[0]) mem[wr_addr_i][7:0]   <= wr_data_i[7:0];
        end
    end

    always @(posedge rd_clk_i)
        if (rd_en_i && rd_clk_en_i) rd_data_o <= mem[rd_addr_i];
endmodule
