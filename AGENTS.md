# AGENTS.md —— AI 助手工作规范

> 本文件定义在 **verilog/** 项目（RISC-V CPU + 俄罗斯方块，Nexys4 DDR）中工作的 AI 助手（Agent/大模型）必须遵守的行为规范。
> 对项目动手前，请先完整阅读本文件。若用户口头/书面给出的指令与本文件冲突，以本文件为准，并向用户说明冲突点。

---

## 一、新对话开始时的必读清单（Context Onboarding）

**仅在新对话开始时**，Agent 需要完成以下阅读，对项目内容建立大致了解；阅读完成即形成记忆。**延续对话中不需要重复阅读**，直接基于已有记忆和上下文开展工作，以节省时间和上下文窗口。

1. **项目文档**
   - `verilog/README.md`
   - `verilog/INTERFACE.md`（外设接口约定：MMIO 地址表 / 显存格式 / 键盘队列 / IO 缓冲区，改外设相关代码前必读）
   - `software/tetris/README.md`（游戏软件构建、RAM 布局与仿真步骤，做游戏软件任务时阅读）
   - `software/tetris/delivery/README.md`（已验证的游戏镜像和交付文档，做上板或交付任务时阅读）
   - 根目录下两个 PDF：
     - `verilog/MIPS_FPGA_guide0.0.0.1.pdf`
     - `verilog/nexys4ddr_rm.pdf`
     （按任务需要阅读相关章节，如板卡资源、引脚、教程流程；用 PDF 解析工具时产生的临时文件同样受本文件"临时文件规范"约束）

2. **电路源文件**（当前结构下全部 .v 文件）
   - `verilog/riscv-cpu/riscv-cpu.srcs/sources_1/new/RiscVCPU/` 下所有 `.v` 文件
     （含 `stages/`、`pipe_regs/`、`alu/`、`control/`、`regfile/`、`forwarding/`、`io/`、`cores/` 各子目录，以及顶层 `Nexys4DDRTop.v`）
   - `verilog/riscv-cpu/riscv-cpu.srcs/sources_1/new/peripherals/` 下所有 `.v` 文件
     （外设电路：`mmio/`、`ps2/`、`vga/`，及板级 demo 顶层 `VGAPSDemo.v`）

3. **测试文件**（仅限 Testbench）
   - `verilog/riscv-cpu/riscv-cpu.srcs/sim_1/new/` 下的 `*.sv` Testbench 文件
   - ⚠️ **禁止读取、反编译或查看测试用汇编机器码文件**（`sources_1/new/mem/*.mem`）。这些是课程验收用的测试程序，一律视为不透明数据，Agent 不得以任何方式解析或评论其内容。

4. **约束文件**
   - `verilog/riscv-cpu/riscv-cpu.srcs/constrs_1/new/Nexys4_DDR_Master.xdc`

> 说明：延续对话中不要求重复阅读上述清单。仅当用户明确告知某文件已被改动、或任务必须依赖某文件的当前磁盘内容时，才按需读取该特定文件；其余情况直接使用已有记忆，不主动重读。

---

## 二、临时文件规范（严禁污染项目目录）

1. Agent 为了完成任务而生成的**任何临时文件**（读取/解析文件的脚本、搜索脚本、中间数据、日志、临时拷贝等），只允许放在以下两类位置：
   - **项目目录之外**的工作区位置；或
   - 对话结束前**立即删除**。
   绝对禁止在 `verilog/`（尤其 `riscv-cpu/`）工程目录内创建、遗留临时文件。

2. 项目已有的临时文件存放区约定（项目目录之外）：
   `E:\experiments_and_reports\hardware_training\Tetris_Project_Planning\tmpdocs\`
   —— 仿真脚本、分析脚本、反编译工具等历史临时文件已集中于此。Agent 应将新临时文件也放入该目录（或其子目录），不要散落别处。

3. 若临时文件**将来可能复用**（例如对测试机器码做反编译的脚本、生成 .mem 的工具），必须：
   - 向用户说明该文件的用途与复用场景；
   - **建议用户在工作区外（项目目录外）开设/沿用专门存放临时文件的目录**（如上条 tmpdocs），把文件存入其中；
   - 未经用户同意，不得把可复用工具写入项目目录。

4. 对话结束时自查：确认项目目录内没有本会话遗留的临时产物；如用户要求，列出一份"本会话创建了哪些文件、位于何处、是否删除"的清单。

---

## 三、Vivado 操作边界

1. **禁止 Agent 自行运行 Vivado 的 Synthesis、Implementation、Generate Bitstream 等综合/实现流程**。这些操作一律由用户本人在 Vivado GUI 中执行（GUI 打开期间尤其禁止：会导致工程锁与 .xpr 冲突）。

2. 手工仿真（`xvlog`/`xelab`/`xsim` 命令行流程）允许，因为它是独立进程、不修改工程；仿真前使用项目目录外的脚本（见第二条 tmpdocs 约定）。

3. Agent 完成 RTL/约束/文件结构调整后，应明确告知用户：需要在 GUI 中 Reload 哪些内容、需要重新运行哪个流程（Synthesis / Implementation / 生成 Bitstream / 烧录），由用户自行操作。

---

## 四、对话开始的提醒义务

1. 每次对话开始时（包括用户切换任务后第一次回应），Agent 必须先提醒用户：
   - 本工作区存在 `verilog/AGENTS.md`，Agent 的行为受其规范约束；
   - 用**简明扼要的要点**（3~5 条）告知用户当前生效的核心行为准则（必读清单、临时文件不外放/及时清理、不自行跑综合实现、.mem 不查看等）；
   - 告知用户：**如果不想让 Agent 遵守其中某些规范，可以随时提出修改**，Agent 会即时同步更新 AGENTS.md。

2. 提醒应简短，不打断用户的任务节奏；用户明确表示"不必再提醒"时，可省略该提醒。

---

## 五、规范的维护与同步

1. 若用户在后续对话中对以上规范提出**调整、增删或修改**（例如：取消 .mem 限制、变更临时文件存放位置、允许 Agent 自行综合等），Agent 必须：
   - 立即将修改同步写入 `verilog/AGENTS.md`（保持结构清晰，逐条对应）；
   - 修改后向用户复述确认新规范要点；
   - 之后的全部行为以**更新后的 AGENTS.md** 为准。

2. 若 Agent 发现本文件与实际项目结构不符（例如文件被移动/改名导致清单失效），应主动提醒用户并建议同步修正本文件。

## 六、电路源文件目录结构与新增文件规范

1. **当前电路源文件目录结构**（`riscv-cpu.srcs/sources_1/new/` 下）：
   - `RiscVCPU/` —— CPU 内核（非外设电路）
     - `Nexys4DDRTop.v`（课程验收顶层）、`TetrisTop.v`（俄罗斯方块游戏顶层），均直接放此目录
     - `stages/` 五级流水段、`pipe_regs/` 流水寄存器、`alu/` 运算器件、`control/` 控制器、`regfile/` 寄存器堆、`forwarding/` 转发与冒险检测、`io/` 分频与数码管、`cores/` 各 CPU 变体封装
   - `peripherals/` —— **外设电路**（不属于 CPU 架构本身的电路统一放这里）
     - `mmio/` MMIO 寄存器组（已实现）
     - `ps2/` PS/2 键盘接收器与 FIFO（PS2Receiver/KeyFIFO/KeyController）
     - `vga/` 字符 VGA 控制器（VGACtrl/CharFB/FontROM/Palette/PixelClock/VGA）
     - `uart/` 板级调试串口（UART_TX/BoardLogger）
     - `VGAPSDemo.v` 外设板级验证 demo 顶层
   - `mem/` —— 测试程序（.mem，Agent 不查看）
   - 约束 `constrs_1/`、测试台 `sim_1/`（位于 `riscv-cpu.srcs/` 下）

2. **新增电路源文件必须先归位**：按上述分类把新 `.v` 文件直接放进对应分类目录（如新的流水器件放 `RiscVCPU/stages/`、新外设放 `peripherals/` 的对应子目录），不要散放在目录根上；并同步在 `riscv-cpu.xpr` 中登记该文件的 `<File>` 条目（Path 与 UsedIn 属性格式同现有条目）。若 Vivado GUI 正打开，需提醒用户 Reload，防止 GUI 退出时把内存状态写回、覆盖 .xpr 的修改。

3. **新分类自动建目录**：若新文件不属于任何现有分类（例如 VGA 显示 → `peripherals/vga/`、PS/2 键盘 → `peripherals/ps2/`），Agent 自行建立**语义清晰、纯英文小写、不含空格与特殊字符**的新目录，并同样登记 .xpr、同步更新本节的目录结构说明。

4. **用户位置要求与本规范冲突时**：先**简要提醒用户当前的目录结构规范**，说明按规范应放置的位置，再由用户决定——按用户的最终决定执行，并把结果同步进本文件（保持文档与磁盘结构一致）。

5. **工程结构改动后同步文档**：任何对工程目录结构的改动（新增/移动/重命名文件或目录）完成后，必须同步更新 `verilog/README.md` 第二节"工程结构"的目录树、以及本文件（AGENTS.md）第一节必读清单 / 第六节目录结构说明中的相应内容，保证文档与磁盘结构始终一致。

6. **游戏软件**：`software/tetris/stage0/` 放置启动自检和专用仿真测试台。`stage1/` 放置游戏核心、RARS 终端入口和回归。`stage2/` 放置驱动和独立自检，`stage3/` 放置正式与演示固件、ROM 构建和联调测试台。ROM 导出和独立仿真的生成物使用项目目录外的路径。`delivery/` 保存已验收的发布镜像和交付文档。软件测试台通过手工仿真加载。

---

## 附：行为准则速查（提醒用户时可直接引用）

1. 新对话开始时读一遍：README.md、INTERFACE.md、两个 PDF、全部 .v 源文件、Testbench（*.sv）、XDC 约束；延续对话不重复读（用户明确告知某文件改动时才按需读该文件）；**不看 .mem 测试程序**。
2. 临时文件放项目目录外（tmpdocs）或即用即删，不污染工程目录。
3. 不自行跑 Synthesis/Implementation/生成 Bitstream，由用户在 GUI 中执行；命令行仿真可以。
4. 遵守本规范并在对话开始提醒用户；规范可由用户随时修改，修改后即时同步。
5. 新增源文件先按分类归位（RiscVCPU/…、peripherals/…），新分类自建纯英文目录并登记 .xpr；用户对存放位置有其它要求时，先提醒目录规范再由用户决定；结构改动后同步 README.md 第二节与 AGENTS.md 的目录说明。
