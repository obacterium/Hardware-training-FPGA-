# 俄罗斯方块游戏软件（RISC-V 汇编）

在自研 5 级流水线 RISC-V CPU（Nexys4 DDR）上运行的俄罗斯方块小游戏，纯 RV32I 汇编实现，
通过 PS/2 键盘操作、VGA 字符屏显示、SEG7/LED 显示分数。

## 一、游戏规则与操作

| 按键 | 功能 |
|------|------|
| A / 左方向键 | 方块左移一格 |
| D / 右方向键 | 方块右移一格 |
| W / 上方向键 | 顺时针旋转（带贴墙踢板 ±1/±2） |
| S / 下方向键 | 软降（立即下落一格） |
| SPACE | 硬降（直接落底锁定） |
| P | 暂停 / 恢复 |
| R | 重新开始 |

- 棋盘 20 行 × 10 列；七种方块 I/O/T/S/Z/J/L，出生点 (3,0)，随机抽取（硬件 LFSR & 7）。
- 每 500ms 自动下落一格（TICK_MS 节拍，初版固定速度，不随分数加速）。
- 每消一行 +10 分；分数同时显示在 VGA（4 位十六进制）、SEG7 数码管（SW[2:0]=111 时）与 LED（SW[15]=1）。
- 方块锁定后消行、生成下一块；新块出生处被占则游戏结束（GAME OVER，按 R 重开）。

## 二、目录结构（AGENTS.md 规范）

```
software/tetris/
├── stage0/tetris_tb.sv   游戏仿真测试台（xvlog/xelab/xsim 手工仿真）
├── stage1/game.s         游戏主程序（RARS 汇编，本目录唯一入口）
├── stage2/io.inc         MMIO 偏移 / 帧缓冲 / 数据 RAM 布局 / 常量 / 宏
└── stage3/build.ps1      ROM 构建脚本（RARS 汇编 → mem/tetris.mem）
```

生成物（不在本目录，避免污染工程）：`tmpdocs/tetris.hex`（中间文件）、
`riscv-cpu.srcs/sources_1/new/mem/tetris.mem`（2048 行 ROM 镜像，工程内存放）。

## 三、构建

```
cd software\tetris\stage3
.\build.ps1
```

脚本流程：RARS 1.6 汇编 `stage1/game.s`（文本段基址 0，已校验首字 00008137）→
导出 `.text` HexText → 补零到 2048 行 → 写入 `mem/tetris.mem`。

## 四、数据 RAM 布局（与 stage2/io.inc 一致）

| 地址 | 变量 | 说明 |
|------|------|------|
| 0x000 | G_BOARD | 棋盘 200 字节（0=空，1..7=色号） |
| 0x0E0 | CT_BASE | 色表 7 字节（I青 O黄 T紫 S绿 Z红 J蓝 L橙） |
| 0x100 | PT_BASE | 方块旋转表 7×4×4×2=224B，启动时生成旋转 1..3 |
| 0x200 | G_MODE | 0=运行 1=暂停 2=结束 |
| 0x204 | G_PIECE | 当前方块编号 0..6 |
| 0x208 | G_ROT | 旋转 0..3 |
| 0x20C | G_PX | 方块列坐标 |
| 0x210 | G_PY | 方块行坐标 |
| 0x214 | G_SCORE | 分数 |
| 0x218 | G_LINES | 消行数 |
| 0x21C | G_LASTMS | 上次下落节拍时间戳 |
| 0x220 | G_PEND | 本帧待处理动作（1左 2右 3旋转 4软降 5硬降） |
| 0x224 | K_PREFIX | PS/2 前缀（bit0=E0 bit1=F0） |
| 0x228 | G_TMP | 4 字节临时缓冲（分数转字符） |
| 0x8000 | 栈顶 | 栈向下生长（lui sp,0x8） |

## 五、本 CPU 的适配要点（重要）

这是**哈佛结构** CPU：指令 ROM 与数据 RAM 分离，`lw` 只能读数据 RAM，
**代码段里的数据常量无法被 load 读到**。因此：

1. 所有表格/字符串不放在 `.text`，全部在启动时由立即数写入数据 RAM；
   屏幕文字用 `txt2` 宏逐对写帧缓冲。
2. **`lui → 紧跟使用` 的旁路不可靠**（EX 段的 lui 计算值无意义）：
   - 基址一律用 `mmio_base` 宏（lui + 2 条 nop）；
   - `fb_cell/fb_pair` 把 `lui` 基址放在函数开头（与使用点间隔 ≥5 条）；
   - **禁用 `li` 大立即数与 `%hi/%lo` 宏**：RARS 1.6 在 `%hi/%lo` 展开时会丢弃宏体内
     nop，导致 lui+addi 背靠背。大立即数一律硬编码 `lui + nop + nop + addi`；
   - 本工程所有大立即数低 12 位 bit11=0，addi 无符号扩展安全。
3. **禁用 `call` 伪指令**（RARS 展开为 auipc+jalr 背靠背，jalr 的 rs1 不被冒险检测
   标记为使用，取到旧值跳飞）。一律用 `jal ra, 标号` + `jalr x0, ra, 0`；
   M 扩展 REMU/DIVU 亦未验证，游戏改用 `andi RNG,7` 与十六进制分数显示规避。
4. 软件在启动处执行 `csrrci zero, fflags, 1`：本 CPU 的 CSRRCI = 关中断（IE←0），
   游戏用轮询方式读键 FIFO，不使用中断。

## 六、仿真（手工 xvlog/xelab/xsim）

```
# 项目目录外的脚本（tmpdocs/run_tetris_sim.ps1）：
#   递归编译全部 RTL + stage0/tetris_tb.sv，加载 mem/tetris.mem，
#   注入 PS/2 按键帧（A / P / P / R），检查：
#     1. 帧缓冲被持续写入（渲染在工作）
#     2. 游戏从键 FIFO 弹出字节（键盘链路通）
#     3. P → 暂停(1)，再 P → 恢复(0)，R → 重开且模式复位(0)
```

## 七、上板

1. 顶层用 `RiscVCPU/TetrisTop.v`（CLK100 输入 + POR + PixelClock + CPU + VGA）。
2. XDC 中 `CLK100` 与 `CLK` 两对约束同时存在：**综合前请在 Vivado 里把
   `CLK`（E3）那对约束注释掉**，只保留 `CLK100`；否则双时钟引脚冲突。
3. Vivado GUI 中 Reload 工程后依次 Synthesis → Implementation → Generate Bitstream → 烧录
   （按 AGENTS.md 约定，这些流程由用户本人执行）。
4. 操作：SW[15]=1（LED 显示分数）、SW[2:0]=111（SEG7 显示分数），接好 PS/2 键盘与 VGA 后开机即玩。
