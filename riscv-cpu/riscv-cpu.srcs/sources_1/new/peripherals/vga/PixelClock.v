`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// PixelClock —— 100MHz → 25MHz 像素时钟（INTERFACE.md §4.1 允许的降级方案）
//
//   直接例化 7 系列 MMCME2_BASE：
//     VCO  = 100MHz × CLKFBOUT_MULT_F / DIVCLK_DIVIDE = 100 × 10 / 1 = 1000 MHz
//     PCLK = VCO / CLKOUT0_DIVIDE_F = 1000 / 40 = 25.000 MHz
//   800×525 时序下帧率 = 25MHz / 420000 = 59.52Hz（标称 60Hz，显示器兼容）。
//
//   说明：
//     * 标准 25.175MHz 需要 10.07 倍频，MMCM 分数倍频只有 .125 步进、无法表示，
//       原实现参数非法（CLKIN1_USE_MMCM 亦不存在于 MMCME2_BASE）；
//     * 如需精确 25.175MHz，请改用 Clocking Wizard(clk_wiz) 生成，
//       再把本模块体替换为 clk_wiz_0 的例化（端口保持不变即可）。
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
        .CLKFBOUT_MULT_F(10.000),   // VCO = 100MHz × 10 = 1000MHz（整数倍频，必合法）
        .DIVCLK_DIVIDE(1),
        .CLKOUT0_DIVIDE_F(40.000),  // 1000 / 40 = 25.000MHz
        .CLKOUT0_PHASE(0.0),
        .CLKOUT0_DUTY_CYCLE(0.5),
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
