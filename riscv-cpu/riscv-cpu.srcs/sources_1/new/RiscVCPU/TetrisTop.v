`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// TetrisTop —— 俄罗斯方块游戏顶层（初版，可直接综合烧录上板）
//
//   组成：
//     1. RedirectPipelineRiscV：重定向流水线 CPU（内含 MMIO 寄存器组、硬件键 FIFO、
//        帧缓冲写通道），程序装载 ../../mem/tetris.mem；
//     2. PixelClock：MMCM，100MHz → 25MHz 像素时钟；
//     3. VGA：字符模式 VGA 控制器（640×480@60Hz，80×30 字符帧缓冲）。
//
//   使用要点：
//     * CPU 主频 = 100MHz/(2×25) = 2MHz；
//     * 键盘经板载 USB-HID(PIC24) 的 PS/2 仿真接口输入（PS2_CLK=F4, PS2_DATA=B2）；
//     * SW[2:0]=111 数码管显示 MMIO SEG7 寄存器（分数，十六进制）；
//       SW[15]=1 时 16 个 LED 归游戏（分数低 16 位）；
//     * UART_TXD 仅因 XDC 含该引脚约束而保留端口，恒输出空闲电平；
//     * 游戏玩法与操作见 software/tetris/README.md。
//
//   综合注意：请保证 XDC 中与本顶层匹配的时钟约束生效
//   （用 TetrisTop 作顶层时保留 CLK100 两行、注释 CLK 两行，见约束文件头部说明）。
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
    output        UART_TXD,
    output [7:0]  SEG,
    output [7:0]  AN,
    output [15:0] LED
    );

    // ---------- VGA 链上电复位（约 100ms，等待 MMCM 锁定后链路稳定） ----------
    reg [23:0] por_cnt = 24'd0;
    wire por_active = (por_cnt < 24'd10_000_000);
    always @(posedge CLK100) begin
        if (por_active) por_cnt <= por_cnt + 1'b1;
    end
    wire vga_rst = por_active;

    // ---------- 像素时钟（MMCM：100MHz → 25MHz） ----------
    wire pclk;
    wire locked;
    PixelClock pixel_clk (
        .CLK100(CLK100), .RST(1'b0),
        .PCLK(pclk), .LOCKED(locked)
    );

    // ---------- CPU（2MHz，装载俄罗斯方块程序） ----------
    wire        cpu_clk;
    wire        fb_we;
    wire [10:0] fb_addr;
    wire [3:0]  fb_be;
    wire [31:0] fb_din;
    wire [7:0]  key_pop;
    wire        key_pop_valid;

    RedirectPipelineRiscV #(
        .CPU_CLOCK_INTERVAL(25),        // 100MHz/(2×25) = 2MHz
        .DISPLAY_CLOCK_INTERVAL(50_000),
        .POR_CYCLES(5_000_000),
        .MEM_FILE("../../mem/tetris.mem")   // 相对 stages/IF.v 所在目录解析
    ) cpu (
        .CLK(CLK100), .RST(RST), .Go(Go),
        .IR1(IR1), .IR2(IR2), .IR3(IR3),
        .DebugSel(SW[2:0]), .SW(SW),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .W1(), .W2(), .W3(), .LED(LED),
        .SEG(SEG), .AN(AN),
        .PC(), .IR(), .RDin(), .MDin(), .LedData(),
        .RegWrite(), .MemWrite(),
        .CPU_CLK(cpu_clk), .FB_WE(fb_we), .FB_ADDR(fb_addr),
        .FB_BE(fb_be), .FB_DIN(fb_din),
        .KEY_POP(key_pop), .KEY_POP_VALID(key_pop_valid)
    );

    // ---------- VGA 字符控制器（A 口：CPU 写帧缓冲；B 口：控制器按像素时钟读） ----------
    VGA vga (
        .pclk(pclk), .RST(vga_rst),
        .clk_a(cpu_clk), .we_a(fb_we), .be_a(fb_be), .addr_a(fb_addr), .din_a(fb_din),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
        .VGA_HS(VGA_HS), .VGA_VS(VGA_VS)
    );

    assign UART_TXD = 1'b1;   // 串口空闲电平（初版无板级日志器）
endmodule
