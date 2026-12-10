`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// TetrisTop —— 俄罗斯方块游戏顶层（可直接综合/烧录上板游玩）
//
//   组成：
//     1. RedirectPipelineRiscV（重定向流水线 CPU：MMIO 寄存器组 + 硬件键盘 FIFO
//        + 帧缓冲写通道，程序装载 mem/game.mem）；
//     2. PixelClock（MMCM：100MHz → 25MHz 像素时钟）；
//     3. VGA 字符控制器（640×480@60Hz，80×30 字符帧缓冲）。
//
//   要点：
//     * CPU 主频 = 100MHz/(2×25) = 2MHz（游戏约 60Hz 逻辑帧，帧预算见 software/tetris/README.md）；
//     * 帧缓冲窗口 0xFFFF_1000~0xFFFF_1FFF 与 MMIO 寄存器区（0xFFFF_0000~0xFFFF_0FFF）互斥译码；
//     * 键盘经板载 PIC24 的 PS/2 仿真接口输入，请使用"保守 Boot 键盘"（如 CHERRY KC100，
//       选型注意见 README §8.1）；
//     * SW[2:0]=111 数码管显示 MMIO SEG7 寄存器（分数/等级）；SW[15]=1 时 LED 归游戏控制。
//////////////////////////////////////////////////////////////////////////////////

module TetrisTop(
    input         CLK100,
    input         RST,
    input         Go,
    input         IR1,
    input         IR2,
    input         IR3,
    input  [15:0] SW,
    input         PS2_CLK,
    input         PS2_DATA,
    output [3:0]  VGA_R,
    output [3:0]  VGA_G,
    output [3:0]  VGA_B,
    output        VGA_HS,
    output        VGA_VS,
    output [7:0]  SEG,
    output [7:0]  AN,
    output [15:0] LED
    );

    // ---------- 上电复位（VGA 链约 100ms；CPU 侧 POR 由内核自理） ----------
    reg [23:0] por_cnt = 24'd0;
    wire por_active = (por_cnt < 24'd10_000_000);
    always @(posedge CLK100) begin
        if (por_active) por_cnt <= por_cnt + 1'b1;
    end
    wire vga_rst = por_active;

    // ---------- 像素时钟（MMCM：100MHz → 25MHz，800×525 下 59.52Hz 帧率） ----------
    wire pclk;
    wire locked;
    PixelClock pixel_clk (
        .CLK100(CLK100), .RST(1'b0),
        .PCLK(pclk), .LOCKED(locked)
    );

    // ---------- CPU（含 MMIO + 键盘 FIFO + 帧缓冲写通道） ----------
    wire        cpu_clk;
    wire        fb_we;
    wire [10:0] fb_addr;
    wire [3:0]  fb_be;
    wire [31:0] fb_din;

    RedirectPipelineRiscV #(
        .CPU_CLOCK_INTERVAL(25),       // 2MHz
        .DISPLAY_CLOCK_INTERVAL(50_000),
        .POR_CYCLES(5_000_000),
        .MEM_FILE("../../mem/game.mem")   // 相对 stages/IF.v 所在目录解析
    ) cpu (
        .CLK(CLK100), .RST(RST), .Go(Go),
        .IR1(IR1), .IR2(IR2), .IR3(IR3),
        .DebugSel(SW[2:0]), .SW(SW),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .W1(), .W2(), .W3(), .LED(LED),
        .SEG(SEG), .AN(AN),
        .PC(), .IR(), .RDin(), .MDin(), .LedData(),
        .RegWrite(), .MemWrite(),
        .CPU_CLK(cpu_clk), .FB_WE(fb_we), .FB_ADDR(fb_addr), .FB_BE(fb_be), .FB_DIN(fb_din)
    );

    // ---------- VGA 字符控制器（帧缓冲 A 口接 CPU 写通道） ----------
    VGA vga (
        .pclk(pclk), .RST(vga_rst),
        .clk_a(cpu_clk), .we_a(fb_we), .be_a(fb_be), .addr_a(fb_addr), .din_a(fb_din),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
        .VGA_HS(VGA_HS), .VGA_VS(VGA_VS)
    );

endmodule
