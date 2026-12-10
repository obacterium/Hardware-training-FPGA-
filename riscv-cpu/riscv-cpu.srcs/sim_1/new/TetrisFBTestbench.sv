`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// TetrisFBTestbench —— 游戏帧缓冲写通道集成回归（CPU + 真实 CharFB + game.mem）
//
//   覆盖（板级等效，不例化 MMCM/PixelClock，pclk 用系统时钟代替）：
//     1. 内核 FB_WE/FB_ADDR/FB_BE/FB_DIN 写通道：基址相减、字节使能、写时序；
//     2. game.mem 上电初始化（LED=600D）与首帧渲染；
//     3. 回归锚点：标题 "FALLING BLOCKS" 必须落在 word 43（row 1, col 6）
//        ——即 0xFFFF_10AC 的字索引 43，而非漏减基址时的 1067。
//
//   运行时长：约 1.3M CPU 周期（50MHz 仿真下数分钟），请耐心等待。
//   注意：MEMFILE 为绝对路径，工程移动后请同步修改（同 PipeliningTestbench 约定）。
//////////////////////////////////////////////////////////////////////////////////

module TetrisFBTestbench;
    localparam MEMFILE = "E:/experiments_and_reports/hardware_training/verilog/riscv-cpu/riscv-cpu.srcs/sources_1/new/mem/game.mem";

    reg clk = 1'b0; always #5 clk = ~clk;    // 100MHz
    reg rst = 1'b1;
    reg [15:0] sw = 16'h8127;   // SW[15]=1（LED 归游戏）、SW[2:0]=111（SEG7 寄存器）
    wire cpu_clk, fb_we;
    wire [10:0] fb_addr;
    wire [3:0]  fb_be;
    wire [31:0] fb_din;
    wire [15:0] led;

    RedirectPipelineRiscV #(
        .CPU_CLOCK_INTERVAL(1), .DISPLAY_CLOCK_INTERVAL(1),
        .POR_CYCLES(200), .MEM_FILE(MEMFILE)
    ) dut (
        .CLK(clk), .RST(rst), .Go(1'b0), .IR1(1'b0), .IR2(1'b0), .IR3(1'b0),
        .DebugSel(sw[2:0]), .SW(sw), .PS2_CLK(1'b1), .PS2_DATA(1'b1),
        .W1(), .W2(), .W3(), .LED(led),
        .SEG(), .AN(), .PC(), .IR(), .RDin(), .MDin(), .LedData(),
        .RegWrite(), .MemWrite(),
        .CPU_CLK(cpu_clk), .FB_WE(fb_we), .FB_ADDR(fb_addr), .FB_BE(fb_be), .FB_DIN(fb_din)
    );

    // 与 TetrisTop 完全相同的 CharFB 接法（B 口供功能读回）
    reg [10:0] rd_addr = 11'd0;
    wire [31:0] rd_word;
    CharFB cfb (
        .clk_a(cpu_clk), .we_a(fb_we), .be_a(fb_be), .addr_a(fb_addr), .din_a(fb_din),
        .clk_b(clk), .addr_b(rd_addr), .dout_b(rd_word)
    );

    integer fb_writes = 0;
    always @(posedge cpu_clk) if (fb_we) fb_writes <= fb_writes + 1;

    integer failures = 0;
    task fail(input string msg);
        begin
            failures = failures + 1;
            $display("  [FAIL] %0s", msg);
        end
    endtask

    // 功能读回：两个时钟后取 dout_b
    task read_word(input [10:0] a, output [31:0] d);
        begin
            rd_addr = a;
            @(posedge clk); @(posedge clk);
            d = rd_word;
        end
    endtask

    integer i;
    reg [31:0] got;
    initial begin : main
        #100;
        rst = 0;

        // 1) 上电初始化完成（游戏置 LED=600D）
        fork : w_led
            begin
                repeat (300000) @(posedge dut.pipeline.cpu_clock);
                fail("init LED 600D timeout");
                disable main;
            end
            begin
                wait (led == 16'h600d);
                disable w_led;
            end
        join
        if (failures == 0) $display("  init OK: LED=600D, fb_writes=%0d", fb_writes);

        // 2) 等首帧渲染（tick 过 16ms 帧边界）
        repeat (1300000) @(posedge dut.pipeline.cpu_clock);

        // 3) 回归锚点：标题在 word 43（row1 col6）
        read_word(11'd43, got);
        if (got !== 32'h10411046) begin
            fail("title word43 expected 10411046 (F A)");
            $display("    got %08h", got);
        end
        read_word(11'd49, got);
        if (got !== 32'h1053104B) begin
            fail("title word49 expected 1053104B (K S)");
            $display("    got %08h", got);
        end
        // 低位区域不应有内容（漏减基址时标题会落到 word 1067+）
        read_word(11'd1067, got);
        if (got !== 32'h00000000) begin
            fail("word1067 should be empty (base-offset regression)");
            $display("    got %08h", got);
        end

        // 4) 结果
        if (failures == 0) $display("PASS: Tetris framebuffer write path and first frame");
        else $display("FAIL: %0d check(s) failed. Full dump:", failures);
        if (failures != 0) begin
            for (i = 0; i < 1200; i = i + 1) begin
                if (cfb.mem[i] !== 32'h00000000)
                    $display("  W%04d %08h", i, cfb.mem[i]);
            end
        end
        $finish;
    end
endmodule
