`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// PS2Testbench 鈥斺?? PS/2 鎺ユ敹鍣? + 閿洏 FIFO 楠岃瘉锛堝懡浠よ xvlog/xelab/xsim 鍙窇锛?
//   瑕嗙洊锛?11 浣嶅抚鎺ユ敹銆佸鏍￠獙銆佷涪寮冨潖甯с?丗IFO 鍏ラ槦/寮瑰嚭/婧㈠嚭/娓呮孩鍑恒??
//////////////////////////////////////////////////////////////////////////////////

module PS2Testbench;

    localparam CLK_PERIOD = 10;    // 100MHz
    localparam PS2_HALF   = 20000; // PS/2 鍗婂懆鏈? 20us锛堢害 25kHz锛屽姞閫熶豢鐪燂級

    reg CLK = 1'b0;
    always #(CLK_PERIOD/2) CLK = ~CLK;

    reg RST = 1'b1;
    reg PS2_CLK = 1'b1;
    reg PS2_DATA = 1'b1;

    integer failures = 0;
    integer valid_count = 0;

    task fail(input string msg);
        begin
            failures = failures + 1;
            $display("  [FAIL] %0s", msg);
        end
    endtask

    // ============ DUT锛氶敭鐩樻帶鍒跺櫒锛堟帴鏀跺櫒 + FIFO锛? ============
    wire [7:0] scancode;
    wire       scancode_valid;
    wire [7:0] fifo_data;
    wire [4:0] fifo_count;
    wire       fifo_empty, fifo_full, fifo_overflow;
    reg        fifo_pop = 1'b0, overflow_clr = 1'b0;

    KeyController dut (
        .CLK(CLK), .RST(RST),
        .PS2_CLK(PS2_CLK), .PS2_DATA(PS2_DATA),
        .scancode(scancode), .scancode_valid(scancode_valid),
        .fifo_data(fifo_data), .fifo_count(fifo_count),
        .fifo_empty(fifo_empty), .fifo_full(fifo_full), .fifo_overflow(fifo_overflow),
        .fifo_pop(fifo_pop), .overflow_clr(overflow_clr)
    );

    always @(posedge CLK) if (scancode_valid) valid_count = valid_count + 1;

    // ============ 鐙珛 FIFO锛堢洿鎺ユ祴婧㈠嚭/涓嬫孩/娓呮孩鍑猴級 ============
    reg [7:0]  kf_din = 8'd0;
    reg        kf_wr = 1'b0, kf_rd = 1'b0, kf_oclr = 1'b0;
    wire [7:0] kf_dout;
    wire [4:0] kf_count;
    wire       kf_empty, kf_full, kf_ovf;
    KeyFIFO kf (
        .CLK(CLK), .RST(RST),
        .din(kf_din), .wr_en(kf_wr), .rd_en(kf_rd), .overflow_clr(kf_oclr),
        .dout(kf_dout), .count(kf_count), .empty(kf_empty), .full(kf_full), .overflow(kf_ovf)
    );

    // ============ 澶嶄綅 ============
    initial begin
        RST = 1'b1;
        repeat(10) @(posedge CLK);
        RST = 1'b0;
        repeat(5)  @(posedge CLK);

        $display("=== PS/2 receiver + FIFO integration ===");
        check_receive;

        $display("=== PS/2 parity error rejection ===");
        check_bad_parity;

        $display("=== KeyFIFO overflow / pop / clear ===");
        check_fifo;

        $display("================================================");
        if (failures == 0) $display("PASS: all PS2 checks passed.");
        else               $display("FAIL: %0d check(s) failed.", failures);
        $finish;
    end

    // ---- 鍙戦?佷竴甯э紙11 浣嶏細璧峰0 + 8bit LSB + 濂囨牎楠? + 鍋滄1锛? ----
    task send_frame(input [7:0] data);
        integer i;
        reg [10:0] frame;
        begin
            frame[0] = 1'b0;
            for (i = 0; i < 8; i = i + 1) frame[i+1] = data[i];
            frame[9]  = ~(^data);      // 濂囨牎楠?
            frame[10] = 1'b1;          // 鍋滄浣?

            PS2_CLK = 1'b1; PS2_DATA = 1'b1;   // 绌洪棽
            #(PS2_HALF*2);

            for (i = 0; i < 11; i = i + 1) begin
                PS2_DATA = frame[i];   // 鏃堕挓楂樻湡闂存斁鏁版嵁
                #(PS2_HALF);
                PS2_CLK = 1'b0;        // 涓嬮檷娌? 鈫? 鎺ユ敹鍣ㄩ噰鏍?
                #(PS2_HALF);
                PS2_CLK = 1'b1;        // 涓婂崌娌?
                #(PS2_HALF);
            end
            PS2_DATA = 1'b1;
            #(PS2_HALF*2);
        end
    endtask

    // ---- 鎺ユ敹闆嗘垚锛氬彂閫? 0x1C 涓? 0xF0锛屾鏌? FIFO ----
    task check_receive;
        begin
            send_frame(8'h1C);
            #(CLK_PERIOD*10);
            $display("  scancode=%h valid_count=%0d count=%0d empty=%b", scancode, valid_count, fifo_count, fifo_empty);
            if (scancode !== 8'h1C)  fail("received scancode != 0x1C");
            if (valid_count !== 1)   fail("valid pulse count after 1 frame");
            if (fifo_count !== 5'd1) fail("FIFO count after 1 frame");
            if (fifo_empty)          fail("FIFO empty after push");
            if (fifo_data !== 8'h1C) fail("FIFO head != 0x1C");

            send_frame(8'hF0);
            #(CLK_PERIOD*10);
            if (fifo_count !== 5'd2) fail("FIFO count after 2 frames");

            pulse_pop;
            #(CLK_PERIOD*2);
            if (fifo_data !== 8'hF0) fail("FIFO head after pop != 0xF0");
            if (fifo_count !== 5'd1) fail("FIFO count after pop");
        end
    endtask

    task pulse_pop;
        begin
            @(posedge CLK);
            fifo_pop = 1'b1;
            @(posedge CLK);
            fifo_pop = 1'b0;
        end
    endtask

    // ---- 鍧忔牎楠屽抚搴旇涓㈠純 ----
    task check_bad_parity;
    integer i;
    reg [10:0] frame;
    reg [7:0] data_byte;       // 新增：先把数据存进变量
    integer vc_before;         // 修改：before 是SV保留字，不能当变量名
    begin
        data_byte = 8'h1C;
        vc_before = valid_count;
        // 手工构造一帧：数据 0x1C，奇偶校验位故意取错：
        frame[0] = 1'b0;
        for (i = 0; i < 8; i = i + 1) frame[i+1] = data_byte[i];
        frame[9]  = (^data_byte);   // 故意给偶校验，正确应为 ~(^data_byte)
        frame[10] = 1'b1;

        PS2_CLK = 1'b1; PS2_DATA = 1'b1; #(PS2_HALF*2);
        for (i = 0; i < 11; i = i + 1) begin
            PS2_DATA = frame[i]; #(PS2_HALF);
            PS2_CLK = 1'b0;       #(PS2_HALF);
            PS2_CLK = 1'b1;       #(PS2_HALF);
        end
        PS2_DATA = 1'b1; #(PS2_HALF*2);
        #(CLK_PERIOD*10);
        if (valid_count !== vc_before) fail("bad-parity frame should be dropped");
        else $display("  bad-parity frame dropped (valid_count=%0d)", valid_count);
    end
endtask

    // ---- FIFO 婧㈠嚭 / 娓呮孩鍑? / 涓嬫孩 ----
    task check_fifo;
        integer i;
        begin
            // 鍘嬫弧 16 椤?
            for (i = 0; i < 16; i = i + 1) begin
                @(posedge CLK);
                kf_wr = 1'b1; kf_din = i[7:0];
            end
            @(posedge CLK); kf_wr = 1'b0;
            #1;
            if (kf_count !== 5'd16) fail("FIFO count after 16 pushes");
            if (!kf_full)           fail("FIFO full flag");

            // 绗? 17 娆″叆闃? 鈫? 涓㈠純骞剁疆婧㈠嚭
            @(posedge CLK);
            kf_wr = 1'b1; kf_din = 8'hAA;
            @(posedge CLK); kf_wr = 1'b0;
            #1;
            if (!kf_ovf)            fail("FIFO overflow flag");
            if (kf_count !== 5'd16) fail("FIFO count overflow (should stay 16)");

            // 娓呮孩鍑?
            @(posedge CLK); kf_oclr = 1'b1;
            @(posedge CLK); kf_oclr = 1'b0;
            #1;
            if (kf_ovf) fail("FIFO overflow clear");

            // 寮瑰嚭 16 椤? 鈫? 绌猴紱鍐嶅脊涓嶅簲涓嬫孩锛坈ount 淇濇寔 0锛?
            for (i = 0; i < 16; i = i + 1) begin
                @(posedge CLK);
                kf_rd = 1'b1;
            end
            @(posedge CLK); kf_rd = 1'b0;
            #1;
            if (!kf_empty)           fail("FIFO empty after 16 pops");
            // 涓嬫孩淇濇姢锛氱┖鏃? rd 涓嶆敼鍙樼姸鎬?
            @(posedge CLK); kf_rd = 1'b1;
            @(posedge CLK); kf_rd = 1'b0;
            #1;
            if (kf_count !== 5'd0)   fail("FIFO underflow protection");
        end
    endtask

endmodule

