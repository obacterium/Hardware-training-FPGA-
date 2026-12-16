`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// TetrisTestbench —— 俄罗斯方块游戏软件仿真测试台
//
//   验证内容：
//     1. 上电复位后游戏自动运行，持续向字符帧缓冲写入（渲染在工作）；
//     2. 向 PS/2 引脚注入按键帧，游戏能从键 FIFO 弹出字节（键盘链路通）；
//     3. 按 P → 模式变"暂停"；再按 P → 恢复"运行"；按 R → 重开且模式复位。
//
//   说明：
//     * 直接例化 RedirectPipelineRiscV（不含 MMCM），CPU_CLOCK_INTERVAL=1 加速仿真；
//     * 模式字位于数据 RAM 0x200（G_MODE，见 stage2/io.inc）→ 字索引 128；
//     * PS/2 帧按 11 位注入（起始0 + 8 数据 LSB 先 + 奇校验 + 停止1），
//       数据在 CLK 双沿均保持稳定，兼容上升/下降沿采样的接收器。
//     * 渲染每帧约 4000 CPU 周期，每个检查点等待 20000 周期（约 5 帧），
//       保证按键在下一个轮询帧内被处理。
//////////////////////////////////////////////////////////////////////////////////

module TetrisTestbench;

    localparam MEMFILE = "E:/experiments_and_reports/hardware_training/verilog/riscv-cpu/riscv-cpu.srcs/sources_1/new/mem/tetris.mem";

    // ---------- 时钟与板级输入 ----------
    reg         CLK = 1'b0;
    reg         RST = 1'b1;
    reg         Go  = 1'b0;
    reg         IR1 = 1'b0, IR2 = 1'b0, IR3 = 1'b0;
    reg  [2:0]  DebugSel = 3'b111;     // 数码管显示 SEG7 寄存器
    reg  [15:0] SW = 16'h8000;         // SW[15]=1 → LED 归游戏（MMIO LED 寄存器）
    reg         PS2_CLK = 1'b1;
    reg         PS2_DATA = 1'b1;

    // ---------- DUT 输出 ----------
    wire        W1, W2, W3;
    wire [15:0] LED;
    wire [7:0]  SEG, AN;
    wire [31:0] PC, IR, RDin, MDin, LedData;
    wire        RegWrite, MemWrite;
    wire        CPU_CLK, FB_WE, KEY_POP_VALID;
    wire [10:0] FB_ADDR;
    wire [3:0]  FB_BE;
    wire [31:0] FB_DIN;
    wire [7:0]  KEY_POP;

    RedirectPipelineRiscV #(
        .CPU_CLOCK_INTERVAL(1),        // cpu_clk = CLK/2 = 50MHz（加速仿真）
        .DISPLAY_CLOCK_INTERVAL(1),
        .POR_CYCLES(200),
        .MEM_FILE(MEMFILE)
    ) dut (
        .CLK(CLK), .RST(RST), .Go(Go),
        .IR1(IR1), .IR2(IR2), .IR3(IR3),
        .DebugSel(DebugSel), .SW(SW),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .W1(W1), .W2(W2), .W3(W3), .LED(LED),
        .SEG(SEG), .AN(AN), .PC(PC), .IR(IR),
        .RDin(RDin), .MDin(MDin), .LedData(LedData),
        .RegWrite(RegWrite), .MemWrite(MemWrite),
        .CPU_CLK(CPU_CLK), .FB_WE(FB_WE), .FB_ADDR(FB_ADDR),
        .FB_BE(FB_BE), .FB_DIN(FB_DIN),
        .KEY_POP(KEY_POP), .KEY_POP_VALID(KEY_POP_VALID)
    );

    always #5 CLK = ~CLK;              // 100MHz

    // ---------- PS/2 帧发送 ----------
    task automatic ps2_send(input [7:0] code);
        integer i;
        reg [10:0] frame;
        reg        parity;
        begin
            parity = ~(^code);                 // 奇校验
            frame = {1'b1, parity, code[7], code[6], code[5], code[4],
                     code[3], code[2], code[1], code[0], 1'b0};
            for (i = 0; i < 11; i = i + 1) begin
                PS2_DATA = frame[i];
                #400 PS2_CLK = 1'b0;           // 数据跨双沿稳定
                #400 PS2_CLK = 1'b1;
                #200;
            end
            PS2_DATA = 1'b1;
        end
    endtask

    // ---------- 事件计数 ----------
    integer fb_writes = 0;
    integer key_pops  = 0;
    always @(posedge CPU_CLK) begin
        if (FB_WE)        fb_writes = fb_writes + 1;
        if (KEY_POP_VALID) key_pops = key_pops + 1;
    end

    // ---------- 游戏模式字（数据 RAM 0x200 → 字 128，见 stage2/io.inc 的 G_MODE）----------
    function automatic [31:0] game_mode;
        begin
            game_mode = dut.pipeline.memory_access.data_memory[128];
        end
    endfunction

    // ---------- 检查 ----------
    integer errors = 0;
    task automatic check(input integer cond, input string msg);
        begin
            if (!cond) begin
                errors = errors + 1;
                $display("[FAIL] %s", msg);
            end else begin
                $display("[PASS] %s", msg);
            end
        end
    endtask

    initial begin
        $display("===== Tetris 游戏仿真 =====");
        RST = 1'b1;
        repeat (8) @(posedge CLK);
        RST = 1'b0;
        wait (dut.pipeline.por_active === 1'b0);

        // 1) 初始化 + 渲染（等待约 5 帧，覆盖清屏/建表/出生/首帧渲染）
        repeat (20000) @(posedge CPU_CLK);
        check(fb_writes > 100, "帧缓冲已被游戏写入（渲染在工作）");
        check(game_mode() == 0, "初始模式 = 运行(0)");

        // 2) 注入 A(0x1C 左移) → 游戏应从键 FIFO 弹出字节
        ps2_send(8'h1C);
        repeat (20000) @(posedge CPU_CLK);
        check(key_pops > 0, "游戏从键 FIFO 弹出了字节（键盘链路通）");

        // 3) P → 暂停
        ps2_send(8'h4D);
        repeat (20000) @(posedge CPU_CLK);
        check(game_mode() == 1, "按 P 后模式 = 暂停(1)");

        // 4) 再按 P → 恢复
        ps2_send(8'h4D);
        repeat (20000) @(posedge CPU_CLK);
        check(game_mode() == 0, "再按 P 后模式 = 运行(0)");

        // 5) R → 重开（模式复位，棋盘清空）
        ps2_send(8'h2D);
        repeat (20000) @(posedge CPU_CLK);
        check(game_mode() == 0, "按 R 后模式 = 运行(0)");

        $display("===== 失败数: %0d =====", errors);
        if (errors == 0) $display("TETRIS SIM PASS");
        else             $display("TETRIS SIM FAIL");
        $finish;
    end
endmodule
