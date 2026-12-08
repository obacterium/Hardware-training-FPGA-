`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// PS2Receiver —— PS/2 协议 11 位帧接收器（INTERFACE.md §5.2）
//
//   帧格式：起始(0) + 8bit 数据(LSB 先发) + 奇校验 + 停止(1)，共 11 位。
//   键盘产生的 PS2_CLK 频率约 10~16.7kHz；数据位在 CLK 高电平期间稳定，
//   接收端在 PS2_CLK 下降沿采样 DATA。
//   当起始位=0、停止位=1、data+parity 中 1 的个数为奇数（奇校验通过）时，
//   输出 scancode[7:0] + 单周期 valid 脉冲；否则丢弃该帧。
//////////////////////////////////////////////////////////////////////////////////

module PS2Receiver(
    input            CLK,         // 系统时钟（100MHz，用于边沿检测）
    input            RST,         // 高有效复位
    input            PS2_CLK,     // PS/2 时钟线
    input            PS2_DATA,    // PS/2 数据线
    output reg [7:0] scancode,
    output reg       valid        // 单周期脉冲：一帧完整接收且校验通过
    );

    // ---------- PS2_CLK 两拍同步 + 下降沿检测 ----------
    reg clk_s1 = 1'b1, clk_s2 = 1'b1, clk_s2_d = 1'b1;
    always @(posedge CLK) begin
        clk_s1   <= PS2_CLK;
        clk_s2   <= clk_s1;
        clk_s2_d <= clk_s2;
    end
    wire clk_fell = clk_s2_d & ~clk_s2;   // 下降沿

    // ---------- PS2_DATA 两拍同步（与 CLK 同步链对齐） ----------
    reg data_s1 = 1'b1, data_s2 = 1'b1;
    always @(posedge CLK) begin
        data_s1 <= PS2_DATA;
        data_s2 <= data_s1;
    end

    // ---------- 移位寄存器与位计数（声明提前，供失步超时块引用） ----------
    // 传输顺序：bit0=start, bit1..8=data(LSB 先发), bit9=parity, bit10=stop。
    // 前 10 个下降沿把 start..parity 移入 shift（shift <= {data_s2, shift[10:1]}）：
    //   shift[10]=parity, shift[9:2]={D7..D0}, shift[1]=start, shift[0]=0
    reg [3:0]  bitcnt = 4'd0;
    reg [10:0] shift  = 11'b0;

    // ---------- 失步自恢复：帧中 PS2_CLK 长时间无跳变（>200us）则复位状态机 ----------
    // （应对上游时钟毛刺/半帧中断导致的接收状态机卡死，bitcnt==0 的空闲期不计时）
    reg [14:0] idle_cnt = 15'd0;
    always @(posedge CLK) begin
        if (RST || clk_fell)                  idle_cnt <= 15'd0;
        else if (bitcnt != 4'd0 && clk_s2)    idle_cnt <= idle_cnt + 15'd1;
    end
    wire frame_timeout = (idle_cnt >= 15'd20_000);

    always @(posedge CLK) begin
        if (RST) begin
            bitcnt   <= 4'd0;
            shift    <= 11'b0;
            scancode <= 8'b0;
            valid    <= 1'b0;
        end else begin
            valid <= 1'b0;                       // 默认无脉冲
            if (frame_timeout) begin
                bitcnt <= 4'd0;                  // 失步自恢复
                shift  <= 11'b0;
            end else if (clk_fell) begin
                if (bitcnt == 4'd10) begin
                    // 此刻下降沿带来的是停止位（第 11 位）。
                    // 校验：start=shift[1]==0, stop=data_s2==1,
                    //       奇校验 = {D7..D0, parity} = shift[10:2] 中 1 的个数为奇数
                    bitcnt <= 4'd0;
                    if (shift[1] == 1'b0 && data_s2 == 1'b1 && (^shift[10:2]) == 1'b1) begin
                        scancode <= shift[9:2];  // {D7..D0} → 恢复原始扫描码
                        valid    <= 1'b1;
                    end
                    shift <= 11'b0;
                end else begin
                    shift  <= {data_s2, shift[10:1]};
                    bitcnt <= bitcnt + 1'b1;
                end
            end
        end
    end

endmodule
