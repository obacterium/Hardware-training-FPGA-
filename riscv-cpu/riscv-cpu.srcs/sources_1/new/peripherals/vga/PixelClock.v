`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// PixelClock —— 100MHz → 25.175MHz 像素时钟（INTERFACE.md §4.1）
//
//   直接例化 7 系列 MMCME2_BASE：
//     VCO  = 100MHz × CLKFBOUT_MULT_F / DIVCLK_DIVIDE = 100 × 10.07 / 1 = 1007 MHz
//     PCLK = VCO / CLKOUT0_DIVIDE_F = 1007 / 40 = 25.175 MHz
//
//   注意：
//     * MMCM 分数倍频精度由器件决定（约 0.125 步进），25.175MHz 为最接近值；
//     * 如需 Vivado 保证的精确 25.175MHz，建议用 Clocking Wizard(clk_wiz) 由 100MHz
//       生成，再把本模块体替换为 clk_wiz_0 的例化（端口保持不变即可）；
//     * 若综合/DRC 对分数倍频报错，可退而改用 25MHz：CLKFBOUT_MULT_F=10.0、
//       CLKOUT0_DIVIDE_F=40.0（INTERFACE.md §4.1 允许资源受限时退用 25MHz）。
//////////////////////////////////////////////////////////////////////////////////

module PixelClock(
    input  CLK100,    // 100MHz 板级时钟
    input  RST,       // 高有效复位
    output PCLK,      // 25.175MHz 像素时钟（经 BUFG）
    output LOCKED     // 时钟锁定指示
    );

    wire clkfb;
    wire pclk_unbuf;

    MMCME2_BASE #(
        .CLKIN1_PERIOD(10.000),
        .CLKFBOUT_MULT_F(10.070),
        .DIVCLK_DIVIDE(1),
        .CLKOUT0_DIVIDE_F(40.000),
        .CLKOUT0_PHASE(0.0),
        .CLKOUT0_DUTY_CYCLE(0.5),
        .CLKIN1_USE_MMCM("TRUE"),
        .BANDWIDTH("OPTIMIZED")
    ) mmcm_inst (
        .CLKIN1(CLK100),
        .CLKFBIN(clkfb),
        .CLKFBOUT(clkfb),
        .CLKOUT0(pclk_unbuf),
        .LOCKED(LOCKED),
        .PWRDWN(1'b0),
        .RST(RST)
    );

    BUFG bufg_pclk (
        .I(pclk_unbuf),
        .O(PCLK)
    );

endmodule
