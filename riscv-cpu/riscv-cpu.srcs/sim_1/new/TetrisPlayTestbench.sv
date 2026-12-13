`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// TetrisPlayTestbench —— 游戏场景化排查测试台（模拟键盘输入 + 屏幕文本帧 dump）
//
//   板级等效：CPU + 真实 CharFB + game.mem（不含 MMCM，pclk 用系统时钟）。
//   用途：以文本形式逐帧记录 80×30 屏幕内容，排查上板后的问题
//   （方向键/空格无反应、方块下落隐身、未触底即停、方块类型不变等）。
//
//   文本编码（每格一个字符）：
//     '.'     空格（黑）
//     0-9A-F  方块字符 0xDB，按其前景色编号（1=白 2=红 3=橙 4=黄 5=绿 6=青 7=蓝 8=紫 9=灰）
//     其它    可打印 ASCII 直接显示（标题/标签/数字）
//
//   场景：
//     S1 按键响应：RIGHT/LEFT/UP/DOWN/SPACE 逐个测试（x/y/rot 变化）；
//     S2 软降循环：持续 ↓，观察下落动画渲染与方块类型序列（连续 7+ 块）；
//     S3 空格重复流：模拟 PIC24 卡重复 0x29 时的行为。
//   运行时长较长（数分钟），请耐心等待；全部输出由运行脚本写入日志文件。
//////////////////////////////////////////////////////////////////////////////////

module TetrisPlayTestbench;
    localparam MEMFILE = "E:/experiments_and_reports/hardware_training/verilog/riscv-cpu/riscv-cpu.srcs/sources_1/new/mem/game.mem";
    localparam T_MS = 32'h00010000;   // 1ms 对应 100MHz 的 100_000 拍（用于等待）

    reg clk = 1'b0; always #5 clk = ~clk;    // 100MHz
    reg rst = 1'b1;
    reg [15:0] sw = 16'h8127;   // SW[15]=1（LED 归游戏）、SW[2:0]=111
    reg ps2_clk = 1'b1, ps2_data = 1'b1;
    wire cpu_clk, fb_we;
    wire [10:0] fb_addr;
    wire [3:0]  fb_be;
    wire [31:0] fb_din;
    wire [15:0] led;

    RedirectPipelineRiscV #(
        .CPU_CLOCK_INTERVAL(25), .DISPLAY_CLOCK_INTERVAL(1),
        .POR_CYCLES(200), .MEM_FILE(MEMFILE)
    ) dut (
        .CLK(clk), .RST(rst), .Go(1'b0), .IR1(1'b0), .IR2(1'b0), .IR3(1'b0),
        .DebugSel(sw[2:0]), .SW(sw), .PS2_CLK(ps2_clk), .PS2_DATA(ps2_data),
        .W1(), .W2(), .W3(), .LED(led),
        .SEG(), .AN(), .PC(), .IR(), .RDin(), .MDin(), .LedData(),
        .RegWrite(), .MemWrite(),
        .CPU_CLK(cpu_clk), .FB_WE(fb_we), .FB_ADDR(fb_addr), .FB_BE(fb_be), .FB_DIN(fb_din)
    );

    // 与 TetrisTop 相同的 CharFB 接法
    CharFB cfb (
        .clk_a(cpu_clk), .we_a(fb_we), .be_a(fb_be), .addr_a(fb_addr), .din_a(fb_din),
        .clk_b(clk), .addr_b(11'd0), .dout_b()
    );

    // ---------- 游戏状态（RAM 索引） ----------
    task state_line(input string tag);
        begin
            $display("[%0s] t=%0d mode=%0d piece=%0d rot=%0d x=%0d y=%0d score=%0d lines=%0d level=%0d drop_ms=%0d",
                     tag, dut.pipeline.mmio_periph.tick_ms,
                     dut.pipeline.memory_access.data_memory[64],
                     dut.pipeline.memory_access.data_memory[70],
                     dut.pipeline.memory_access.data_memory[71],
                     dut.pipeline.memory_access.data_memory[72],
                     dut.pipeline.memory_access.data_memory[73],
                     dut.pipeline.memory_access.data_memory[65],
                     dut.pipeline.memory_access.data_memory[66],
                     dut.pipeline.memory_access.data_memory[67],
                     dut.pipeline.memory_access.data_memory[68]);
        end
    endtask

    // ---------- 屏幕文本 dump（80×30，每格一字符） ----------
    reg [7:0] fb_ch [0:2399];
    reg [3:0] fb_fg [0:2399];
    task dump_screen(input string tag);
        integer w, r, c, idx;
        reg [31:0] word;
        reg [7:0]  ch;
        reg [3:0]  fg;
        reg [639:0] line;
        begin
            // 先把帧缓冲拍进本地数组（避免显示期间被 CPU 继续写）
            for (w = 0; w < 1200; w = w + 1) begin
                word = cfb.mem[w];
                fb_ch[2*w]     = word[7:0];
                fb_ch[2*w+1]   = word[23:16];
                fb_fg[2*w]     = word[15:12];
                fb_fg[2*w+1]   = word[31:28];
            end
            $display("==== SCREEN %0s ====", tag);
            for (r = 0; r < 30; r = r + 1) begin
                line = 640'h0;
                for (c = 0; c < 80; c = c + 1) begin
                    idx = r*80 + c;
                    ch = fb_ch[idx];
                    fg = fb_fg[idx];
                    // 注意：%0s 从最高字节开始显示，列 c 应放在 bit[639-8c -: 8]
                    if (ch == 8'h20)        line[632 - c*8 +: 8] = 8'h2E;   // '.'
                    else if (ch == 8'hDB) begin
                        if (fg < 4'd10) line[632 - c*8 +: 8] = 8'h30 + fg;
                        else            line[632 - c*8 +: 8] = 8'h37 + fg;  // 'A'..'F'
                    end
                    else if (ch >= 8'h21 && ch <= 8'h7E) line[632 - c*8 +: 8] = ch;
                    else line[632 - c*8 +: 8] = 8'h3F;                       // '?'
                end
                $display("%0d|%0s|", r, line);
            end
        end
    endtask

    // ---------- PS/2 位脉冲发送 ----------
    task automatic send_ps2(input [7:0] code);
        integer b;
        reg [8:0] par;
        begin
            par = code;
            par[8] = ~(^code);
            ps2_data = 1'b0;
            #20000; ps2_clk = 1'b0; #20000; ps2_clk = 1'b1; #20000;
            for (b = 0; b < 9; b = b + 1) begin
                ps2_data = par[b];
                #20000; ps2_clk = 1'b0; #20000; ps2_clk = 1'b1; #20000;
            end
            ps2_data = 1'b1;
            #20000; ps2_clk = 1'b0; #20000; ps2_clk = 1'b1; #20000;
        end
    endtask

    // 强制 TICK_MS（与 firmware_tb 同法）：帧等待只需推进 tick 并给足处理周期。
    // 2MHz CPU 下典型帧工作 2-4k 周期，6000 周期足够；不清行的场景无需 15k 全预算。
    reg [31:0] forced_tick = 32'd0;
    task wait_frames(input integer n);
        integer i;
        begin
            for (i = 0; i < n; i = i + 1) begin
                forced_tick = forced_tick + 32'd20;
                release dut.pipeline.mmio_periph.tick_ms;
                force dut.pipeline.mmio_periph.tick_ms = forced_tick;
                repeat (6000) @(posedge dut.pipeline.cpu_clock);   // 一帧的处理时间
            end
        end
    endtask

    integer i;
    initial begin : main
        #100;
        rst = 0;
        release dut.pipeline.mmio_periph.tick_ms;
        force dut.pipeline.mmio_periph.tick_ms = forced_tick;
        fork : w_led
            begin
                repeat (300000) @(posedge dut.pipeline.cpu_clock);
                $display("[FAIL] init LED 600D timeout");
                disable main;
            end
            begin
                wait (led == 16'h600d);
                disable w_led;
            end
        join
        $display("[INIT OK] 600D");
        state_line("boot");

        // ================= S1：按键响应 =================
        wait_frames(2);
        $display("---- S1: keys ----");
        send_ps2(8'hE0); send_ps2(8'h74);          // RIGHT
        wait_frames(2); state_line("S1 RIGHT");
        send_ps2(8'hE0); send_ps2(8'hF0); send_ps2(8'h74);   // RIGHT release
        wait_frames(1);
        send_ps2(8'hE0); send_ps2(8'h6B);          // LEFT
        wait_frames(2); state_line("S1 LEFT");
        send_ps2(8'hE0); send_ps2(8'hF0); send_ps2(8'h6B);
        wait_frames(1);
        send_ps2(8'hE0); send_ps2(8'h75);          // UP（旋转）
        wait_frames(2); state_line("S1 UP");
        send_ps2(8'hE0); send_ps2(8'hF0); send_ps2(8'h75);
        wait_frames(1);
        send_ps2(8'hE0); send_ps2(8'h72);          // DOWN（软降）
        wait_frames(2); state_line("S1 DOWN");
        send_ps2(8'hE0); send_ps2(8'hF0); send_ps2(8'h72);
        wait_frames(1);
        send_ps2(8'h29);                           // SPACE（硬降→落锁）
        wait_frames(3); state_line("S1 SPACE");
        send_ps2(8'hF0); send_ps2(8'h29);
        wait_frames(1);

        // ================= S2：软降观察下落动画 + 空格循环方块序列 =================
        $display("---- S2a: soft-drop fall animation (piece 1) ----");
        for (i = 0; i < 8; i = i + 1) begin
            send_ps2(8'hE0); send_ps2(8'h72);      // DOWN
            wait_frames(1);
            if (i % 2 == 0) dump_screen($sformatf("S2a-%0d", i));
        end
        send_ps2(8'hE0); send_ps2(8'hF0); send_ps2(8'h72);
        state_line("S2a end");

        $display("---- S2b: piece sequence via hard drop ----");
        for (i = 0; i < 6; i = i + 1) begin
            send_ps2(8'h29);                       // SPACE 硬降 → 落锁 → 出下一块
            wait_frames(2);
            send_ps2(8'hF0); send_ps2(8'h29);
            wait_frames(1);
            state_line($sformatf("S2b-%0d", i));
            if (i % 2 == 0) dump_screen($sformatf("S2b-%0d", i));
        end

        // ================= S3：空格重复流（模拟 PIC24 卡 0x29） =================
        $display("---- S3: space repeat stream ----");
        send_ps2(8'h2D);                       // R：重开（S2b 已把棋盘堆满）
        wait_frames(3);
        send_ps2(8'hF0); send_ps2(8'h2D);
        wait_frames(1);
        state_line("S3 restart");
        send_ps2(8'h29);
        wait_frames(1);
        for (i = 0; i < 6; i = i + 1) begin
            send_ps2(8'h29);                       // 重复流
            wait_frames(1);
        end
        state_line("S3 after repeats");
        send_ps2(8'hE0); send_ps2(8'h6B);          // 重复流期间按 LEFT
        wait_frames(2); state_line("S3 LEFT during repeats");
        send_ps2(8'hF0); send_ps2(8'h29);          // 释放空格
        wait_frames(1); state_line("S3 after release");
        dump_screen("S3-final");

        // ================= S2c：自然重力路径（无按键，大 tick 跳变驱动） =================
        $display("---- S2c: natural gravity ----");
        for (i = 0; i < 26; i = i + 1) begin
            forced_tick = forced_tick + 32'd1000;   // 每帧跳 1s：重力必触发（800ms 间隔）
            release dut.pipeline.mmio_periph.tick_ms;
            force dut.pipeline.mmio_periph.tick_ms = forced_tick;
            repeat (6000) @(posedge dut.pipeline.cpu_clock);
            if (i % 2 == 0) dump_screen($sformatf("S2c-%0d", i));
        end
        state_line("S2c end");

        // ================= S3b：0x29/F0 交替洪流（PIC24 卡按下/释放循环） =================
        $display("---- S3b: make/release flood ----");
        send_ps2(8'h2D); wait_frames(2); send_ps2(8'hF0); send_ps2(8'h2D); wait_frames(1);
        state_line("S3b restart");
        for (i = 0; i < 8; i = i + 1) begin
            send_ps2(8'h29); wait_frames(1);
            send_ps2(8'hF0); send_ps2(8'h29); wait_frames(1);
        end
        state_line("S3b flood end");
        dump_screen("S3b-final");

        $display("==== PLAY TB DONE ====");
        $finish;
    end
endmodule
