`timescale 1ns / 1ps

module BubblePipelineingRiscV #(
    parameter integer CPU_CLOCK_INTERVAL = 1_000_000,
    parameter integer DISPLAY_CLOCK_INTERVAL = 50_000,   // 数码管扫描 1kHz，整轮刷新 125Hz
    parameter integer POR_CYCLES = 5_000_000,
    parameter [31:0] INT_ADDR_1 = 32'h000000AC,
    parameter [31:0] INT_ADDR_2 = 32'h000001AC,
    parameter [31:0] INT_ADDR_3 = 32'h000002BC,
    parameter MEM_FILE = "../../mem/SimpleSingleCycleRiscV.mem"
    )(
    input         CLK,
    input         RST,
    input         Go,
    input         IR1,
    input         IR2,
    input         IR3,
    input  [2:0]  DebugSel,
    input  [15:0] SW,
    input         PS2_CLK,
    input         PS2_DATA,
    output        W1,
    output        W2,
    output        W3,
    output [15:0] LED,
    output [7:0]  SEG,
    output [7:0]  AN,
    output [31:0] PC,
    output [31:0] IR,
    output [31:0] RDin,
    output [31:0] MDin,
    output [31:0] LedData,
    output        RegWrite,
    output        MemWrite,
    output        CPU_CLK,
    output        FB_WE,
    output [10:0] FB_ADDR,
    output [3:0]  FB_BE,
    output [31:0] FB_DIN,
    output [7:0]  KEY_POP,
    output        KEY_POP_VALID
    );

    PipelineRiscVCore #(
        .CPU_CLOCK_INTERVAL(CPU_CLOCK_INTERVAL),
        .DISPLAY_CLOCK_INTERVAL(DISPLAY_CLOCK_INTERVAL),
        .POR_CYCLES(POR_CYCLES),
        .ENABLE_REDIRECT(0),
        .INT_ADDR_1(INT_ADDR_1), .INT_ADDR_2(INT_ADDR_2), .INT_ADDR_3(INT_ADDR_3),
        .MEM_FILE(MEM_FILE)
    ) pipeline (
        .CLK(CLK), .RST(RST), .Go(Go), .IR1(IR1), .IR2(IR2), .IR3(IR3),
        .DebugSel(DebugSel), .SW(SW), .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .W1(W1), .W2(W2), .W3(W3), .LED(LED),
        .SEG(SEG), .AN(AN), .PC(PC), .IR(IR),
        .RDin(RDin), .MDin(MDin), .LedData(LedData),
        .RegWrite(RegWrite), .MemWrite(MemWrite),
        .CPU_CLK(CPU_CLK), .FB_WE(FB_WE), .FB_ADDR(FB_ADDR), .FB_BE(FB_BE), .FB_DIN(FB_DIN),
        .KEY_POP(KEY_POP), .KEY_POP_VALID(KEY_POP_VALID)
    );
endmodule
