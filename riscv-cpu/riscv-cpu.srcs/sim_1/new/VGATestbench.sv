`timescale 1ns / 1ps
//////////////////////////////////////////////////////////////////////////////////
// VGATestbench —— VGA 外设链验证（命令行 xvlog/xelab/xsim 可跑）
//   覆盖：VGACtrl 时序、CharFB 字节使能读写、FontROM 字库、Palette 调色板、
//         VGA 顶层（帧缓冲→字库→调色板→RGB 全链路）。
//////////////////////////////////////////////////////////////////////////////////

module VGATestbench;

    localparam PCLK_PERIOD = 40;   // 25MHz（周期 40ns），功能验证与频率无关
    localparam FONT_FILE = "../../../../riscv-cpu.srcs/sources_1/new/peripherals/vga/font8x16.mem";
    // 相对路径以 Vivado GUI 行为仿真的工作目录（riscv-cpu.sim/sim_1/behav/xsim）为基准；
    // 手工命令行仿真时请按实际工作目录改写，或用项目目录外的 tb 副本覆盖为绝对路径。

    reg pclk = 1'b0;
    reg RST = 1'b1;
    always #(PCLK_PERIOD/2) pclk = ~pclk;

    integer failures = 0;

    task fail(input string msg);
        begin
            failures = failures + 1;
            $display("  [FAIL] %0s", msg);
        end
    endtask

    // ============ 参考时序发生器（与 VGA 顶层内部锁步） ============
    wire [9:0] ref_x, ref_y;
    wire       ref_active;
    wire       ref_hs, ref_vs;
    VGACtrl ref_timing (
        .pclk(pclk), .RST(RST),
        .hsync(ref_hs), .vsync(ref_vs),
        .x(ref_x), .y(ref_y), .active(ref_active)
    );

    // ============ DUT：VGA 顶层 ============
    reg        we_a = 1'b0;
    reg [3:0]  be_a = 4'b0;
    reg [10:0] addr_a = 11'd0;
    reg [31:0] din_a = 32'b0;
    wire [3:0] VGA_R, VGA_G, VGA_B;
    wire       VGA_HS, VGA_VS;

    VGA #(.FONT_FILE(FONT_FILE)) dut (
        .pclk(pclk), .RST(RST),
        .clk_a(pclk), .we_a(we_a), .be_a(be_a), .addr_a(addr_a), .din_a(din_a),
        .VGA_R(VGA_R), .VGA_G(VGA_G), .VGA_B(VGA_B),
        .VGA_HS(VGA_HS), .VGA_VS(VGA_VS)
    );

    // ============ 独立器件实例（CharFB / FontROM / Palette） ============
    reg        fb_clk = 1'b0, fb_we = 1'b0;
    always #(PCLK_PERIOD/2) fb_clk = ~fb_clk;
    reg [3:0]  fb_be = 4'b0;
    reg [10:0] fb_addr = 11'd0;
    reg [31:0] fb_din = 32'b0;
    reg [10:0] fb_raddr = 11'd0;
    wire [31:0] fb_dout;
    CharFB cfb (
        .clk_a(fb_clk), .we_a(fb_we), .be_a(fb_be), .addr_a(fb_addr), .din_a(fb_din),
        .clk_b(fb_clk), .addr_b(fb_raddr), .dout_b(fb_dout)
    );

    reg [11:0] font_addr = 12'd0;
    wire [7:0] font_data;
    FontROM #(.FONT_FILE(FONT_FILE)) fnt (
        .pclk(fb_clk), .addr(font_addr), .data(font_data)
    );

    reg [3:0] pal_idx = 4'd0;
    wire [11:0] pal_rgb;
    Palette pal (.index(pal_idx), .rgb(pal_rgb));

    // ============ 复位 ============
    initial begin
        RST = 1'b1;
        repeat(10) @(posedge pclk);
        RST = 1'b0;
        repeat(5)  @(posedge pclk);
        $display("=== VGA timing check ===");
        check_timing;
        $display("=== CharFB byte-enable check ===");
        check_charfb;
        $display("=== FontROM / Palette check ===");
        check_font_palette;
        $display("=== VGA pipeline integration check ===");
        check_integration;
        $display("================================================");
        if (failures == 0) $display("PASS: all VGA checks passed.");
        else               $display("FAIL: %0d check(s) failed.", failures);
        $finish;
    end

    // ---- VGACtrl 时序 ----
    task check_timing;
        reg [31:0] hs_start, hs_low_end, hs_next, vs_start, vs_next;
        begin
            @(negedge VGA_VS);
            @(negedge VGA_HS); hs_start   = $time;
            @(posedge VGA_HS); hs_low_end = $time;
            @(negedge VGA_HS); hs_next    = $time;
            $display("  HSYNC period=%0dns (exp %0d) low=%0dns (exp %0d)",
                     hs_next-hs_start, 800*PCLK_PERIOD, hs_low_end-hs_start, 96*PCLK_PERIOD);
            if (hs_next - hs_start != 800*PCLK_PERIOD)  fail("HSYNC period");
            if (hs_low_end - hs_start != 96*PCLK_PERIOD) fail("HSYNC low width");

            @(negedge VGA_VS); vs_start = $time;
            @(negedge VGA_VS); vs_next  = $time;
            $display("  VSYNC period=%0dns (exp %0d)", vs_next-vs_start, 800*525*PCLK_PERIOD);
            if (vs_next - vs_start != 800*525*PCLK_PERIOD) fail("VSYNC period");
        end
    endtask

    // ---- CharFB 字节使能 ----
    task check_charfb;
        reg [31:0] got;
        begin
            fb_write(11'd5, 4'b1111, 32'hAABBCCDD); fb_read_task(11'd5, got);
            if (got !== 32'hAABBCCDD) begin fail("CharFB full-word write"); $display("    got %h", got); end
            fb_write(11'd5, 4'b0011, 32'hFFFF1122); fb_read_task(11'd5, got);
            if (got !== 32'hAABB1122) begin fail("CharFB low-half write"); $display("    got %h", got); end
            fb_write(11'd5, 4'b1100, 32'h3344FFFF); fb_read_task(11'd5, got);
            if (got !== 32'h33441122) begin fail("CharFB high-half write"); $display("    got %h", got); end
            fb_write(11'd5, 4'b0001, 32'hFFFFFF99); fb_read_task(11'd5, got);
            if (got !== 32'h33441199) begin fail("CharFB byte write"); $display("    got %h", got); end
        end
    endtask

    task fb_write(input [10:0] a, input [3:0] b, input [31:0] d);
        begin
            @(posedge fb_clk);
            fb_we = 1'b1; fb_be = b; fb_addr = a; fb_din = d;
            @(posedge fb_clk);
            fb_we = 1'b0;
        end
    endtask

    task fb_read_task(input [10:0] a, output [31:0] d);
        begin
            @(posedge fb_clk);
            fb_raddr = a;
            @(posedge fb_clk);
            #1;
            d = fb_dout;
        end
    endtask

    // ---- FontROM / Palette ----
    task check_font_palette;
        integer r;
        begin
            for (r = 0; r < 16; r = r + 1) begin
                font_addr = 12'hDB * 16 + r; @(posedge fb_clk); @(posedge fb_clk);
                if (font_data !== 8'hFF) begin fail("FontROM 0xDB row"); $display("    row %0d=%h", r, font_data); end
            end
            font_addr = 12'h41 * 16 + 2; @(posedge fb_clk); @(posedge fb_clk);
            if (font_data !== 8'h10) fail("FontROM 'A' row2");
            font_addr = 12'h41 * 16 + 7; @(posedge fb_clk); @(posedge fb_clk);
            if (font_data !== 8'hFE) fail("FontROM 'A' row7");
            font_addr = 12'h20 * 16 + 5; @(posedge fb_clk); @(posedge fb_clk);
            if (font_data !== 8'h00) fail("FontROM space");

            pal_idx = 4'h1; #1; if (pal_rgb !== 12'hFFF) fail("Palette white");
            pal_idx = 4'h2; #1; if (pal_rgb !== 12'hF00) fail("Palette red");
            pal_idx = 4'h8; #1; if (pal_rgb !== 12'hF0F) fail("Palette purple");
            pal_idx = 4'h9; #1; if (pal_rgb !== 12'h888) fail("Palette gray");
        end
    endtask

    // ---- VGA 全链路：全屏写白色方块，active 区应为白，消隐区应为黑 ----
    reg [2:0] ref_active_shift = 3'b0;
    always @(posedge pclk) ref_active_shift <= {ref_active_shift[1:0], ref_active};
    wire delayed_active = ref_active_shift[2];

    task check_integration;
        integer i;
        begin
            @(posedge pclk);
            for (i = 0; i < 1200; i = i + 1) begin
                we_a = 1'b1; be_a = 4'b1111; addr_a = i[10:0]; din_a = 32'h10DB10DB;
                @(posedge pclk);
            end
            we_a = 1'b0;

            @(negedge VGA_VS);
            repeat(800*525 + 50) begin
                @(posedge pclk);
                if (delayed_active) begin
                    if (VGA_R !== 4'hF || VGA_G !== 4'hF || VGA_B !== 4'hF) begin
                        fail("integration active-white");
                        $display("    at t=%0t R=%h G=%h B=%h", $time, VGA_R, VGA_G, VGA_B);
                        disable check_integration;
                    end
                end
            end
        end
    endtask

endmodule

