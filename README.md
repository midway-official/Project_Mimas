# MIMAS

> Small in silicon, ambitious in architecture

MIMAS is a small out-of-order MIPS32 core.

实验讲义从 Verilator 实际仿真和一条 MIPS 加载指令开始，依次讲解指令格式、处理器架构、数据冒险与重命名、乱序执行、缓存、回文质数固件和 Vivado 上板。[13 页 PDF](reports/乱序处理器开题讲义.pdf) · [高清 PNG](reports/处理器架构图.png) · [矢量 SVG](reports/处理器架构图.svg)

## Vivado 交付工程

| 开发板 | 用 Vivado 2019.2 打开 | 已发布位流 |
|---|---|---|
| Basys 3 | [basys3.xpr](deliverables/basys3/basys3.xpr) | [basys3.bit](deliverables/basys3.bit) |
| EGO2-M | [ego2.xpr](deliverables/ego2/ego2.xpr) | [ego2.bit](deliverables/ego2.bit) |

复制对应开发板的整个工程文件夹即可在其他位置打开。每个工程自带 RTL、引脚约束、汇编源和 BRAM 初始化文件。工程内的 `soc.sv` 按 Vivado 文件集中的名称 `palprime.mem` 加载固件。命令行仿真使用根目录的 `rtl/` 和 `firmware/`。

处理器架构、两块板的布局布线结果和 40 个输入的 IPC 见[正式版交付报告](reports/README.md)。在项目根目录运行 `sha256sum -c reports/validation/deliverables.sha256` 可核对位流、工程和报告。

The SystemVerilog top is `mips32_core`. The core implements a little-endian
bare-metal integer subset, with a dual-width IFU/IDU, up to two allocations and
two out-of-order issues per cycle, and up to two in-order retirements per cycle.
The reset PC defaults to byte address zero. Only GPR zero is architecturally
hardwired to zero. Software should initialize its input registers.

## Datapath

- `rtl/ifu.sv` contains a 4 KiB direct-mapped I-cache. One 8-byte line holds
  two instructions. On a hit, the edge that transfers the current packet to
  the FIFO also reads the next line. With aligned sequential hits and an
  accepting FIFO this delivers two instructions every cycle. Backpressure
  holds the current PC and RAM outputs. A target in the upper half of a line
  produces one valid instruction. A refill uses two 32-bit bus reads.
- `rtl/fetch_fifo.sv` buffers four instructions between IFU and IDU. It stores
  the instruction word and PC and can enqueue or dequeue up to two entries
  per cycle.
- `rtl/idu.sv` decodes one instruction per instance. The core instantiates two.
- `rtl/isu.sv` implements two 32-entry RATs, bitmap free lists, 48 physical
  registers, 16 ROB entries and Tomasulo reservation stations sharing the
  ROB indices. Source tags wake on physical register writeback. A station can
  issue ahead of an older waiting instruction. Retirement releases the prior
  mapping. Same-packet RAW/WAW splits the packet. A branch can dispatch with
  its delay slot and wait for its sources in a reservation station.
- Two instances of `rtl/alu.sv` implement integer execution. Either lane can
  write any physical register. Each write port updates its own full-address
  LUTRAM copy, and one bit per physical tag selects the most recent copy.
  The LSU uses lane 0's operand read path and writes into either free write
  port, holding its response when both ports are occupied.
- `rtl/lsu.sv` issues memory operations at the ROB head. Its 4 KiB direct-mapped
  D-cache uses single-word lines, write-through and no write allocation.
  Both caches clear valid tags on reset by scanning tag RAM (512/1024 clocks).
  Code is assumed immutable during execution.

## Branches

The ISU predicts the direct target for J/JAL, taken for backward conditional
branches, and fall-through for forward branches and JR/JALR. Every branch
dispatches its PC + 4 delay slot before steering fetch. JAL/JALR write PC + 8.
Younger instructions may rename, issue and write physical registers while
multiple older branches remain unresolved. Each branch records the actual
next PC and misprediction in its own ROB entry on ALU completion.

Rename uses the speculative RAT. In-order retirement updates the committed
RAT and releases each prior physical mapping. When a misprediction reaches
retirement, the branch and exactly its delay slot may commit, together or on
separate cycles. A load/store in the delay slot runs at the ROB head. On its
retirement edge, recovery includes both lanes' commit updates, copies the
committed mappings and free tags into the speculative state, clears the younger
ROB and execution stages, flushes the fetch FIFO and redirects to the actual PC.
Wrong-path values in the physical file lose their mappings. A recycled tag
becomes unready on allocation until its new producer writes it.

All data memory requests start at the ROB head. The IFU also blocks instruction
refills from the MMIO page, including when a predicted jump targets a device.
An outstanding instruction refill from ordinary memory drains before the IFU
looks up the redirected address. Branches in a delay slot are outside the
supported instruction sequences.

## Instructions and fault handling

ADD/U, SUB/U, ADDI/U, AND/OR/XOR/NOR, ANDI/ORI/XORI, SLT/U, SLTI/U,
LUI, SLL/SRL/SRA and their variable forms; BEQ/BNE/BLEZ/BGTZ/BLTZ/BGEZ,
BLTZAL/BGEZAL and J/JAL/JR/JALR; LB/LBU/LH/LHU/LW and SB/SH/SW.
The project-local `DIVU` and `MODU` instructions use SPECIAL function values
27 and 26. Both ALUs implement unsigned quotient and remainder with a
fully pipelined eight-stage radix-16 divider. Each stage produces four quotient
bits. Either lane can accept a division every cycle when issued. A zero divisor returns zero. The assembly NOP
is SLL zero,zero,0. Multiplication, branch-likely, unaligned merge
instructions, privileged operations and atomics are outside the subset.
Programs must use supported encodings, naturally aligned data accesses, and
addresses in the 22-bit region. Signed addition and subtraction keep the low
32 bits. The core does not provide architectural exceptions.

## Memory protocol

`requ_addr[21:0]` is a byte address in a 4 MiB space. External transactions
are aligned 32-bit words. Byte/halfword stores select little-endian lanes via
`requ_wstrb`. A transfer happens on a rising edge with valid and ready both
high. The producer holds valid and payload stable under backpressure. One
transaction may be outstanding. Every accepted request, including a write,
requires one response. The responder holds any early response until
`resp_ready`. Exclusive request is always zero; response exclusive data is
unused. Reset the bus responder with the core to discard outstanding work.

## Palindromic-Prime SoC

`rtl/soc.sv` connects the core to a 16 KiB, 32-bit synchronous BRAM initialized
from `firmware/palprime.mem`. The image is generated from `firmware/palprime.s`
by `scripts/assemble_mips.py`. The program reads the 16-bit value at MMIO
address `0x3ff000`; bit 16 reports the debounced confirm button. A store to
`0x3ff004` updates the four result bits. The entire `0x3ff000` page bypasses
the D-cache. The program and runtime data share the BRAM, and self-modifying
code is unsupported. The CPU runs from a BUFG-buffered divide-by-five clock
(20 MHz, high for 20 ns and low for 30 ns). Board I/O remains
on the 100 MHz oscillator.

The display reads `results[3:0]` from left to right as bases 2, 8, 10 and 16.
Each digit shows `1` only when the input is both prime and a palindrome in that
base. Press the center button after setting the switches. The Basys 3 and
EGO2-M wrappers normalize their different button and display polarities.

Run `bash scripts/test_soc.sh` to check 18 reference cases and both board tops
through the real divider, reset counter, debounce interval and digit pins.
Run `build/soc_sim/Vsoc_sim_top --exhaustive` afterwards to compare the
firmware's four result bits to a software oracle for all 65,536 inputs.
Use `vivado -mode batch -source scripts/build_board.tcl -tclargs basys3`
or replace `basys3` with `ego2` to implement a board top. Reports and bitstreams
are written under `build/board/<board>/`.

## Reproduction (WSL)

From the project root run `bash scripts/test.sh` for the sequential ISA
oracle, retirement and external-store comparisons, randomized bus stalls,
and checks for FIFO occupancy, branch hits, flushes during refills, dual
retirement, simultaneous dual-ALU division, and dual writeback to distinct
registers of the same parity. Division tests include divide-by-zero, full-width
quotients and remainders.
The same script runs `sim/ifu_test.sv` with Icarus Verilog. It checks 64
consecutive two-instruction transfers into the fetch FIFO after warming the
cache, then checks a redirect during a blocked refill, an upper-half target
and the packet held during FIFO backpressure.
The cycle trace shows the independent ADDIU passing an older ADDU waiting
for LW. RTL-independent test generation is in `sim/cases.py`.
`sim/recovery.s` exercises a younger misprediction resolving before an older
branch, reuse of squashed physical tags, MMIO delay slots, and a wrong-path
jump into the device page. The testbench checks the MMIO read sequence and
every external store against the sequential oracle, and replays all live
destinations over the committed RAT on every cycle.

After both test scripts, generate the pipeline diagrams with:

```bash
env -u LD_LIBRARY_PATH python3 scripts/profile_pipeline.py --gem5 sim/gem5-pipeview
```

The script uses Verilator timestamps, LLVM's MIPS disassembler and gem5
v23.0.1.0 O3PipeView. The plots show 24 committed instructions each. The
CSV and PipeView text contain the full measured windows. Fetch denotes FIFO
enqueue, decode and rename are sampled at dispatch. IPC counts delay slots
and spans first dispatch through last retirement, inclusive. The firmware
window starts at `compute_start` and ends before `show_result`, excluding
reset, button polling and display MMIO. The core regression uses its full ISA
trace and a deterministic bus with no injected stalls during execution.

For Vivado 2019.2 OOC implementation:

```bash
source /opt/xilinx/Vivado/2019.2/settings64.sh
mkdir -p build/reproduce
cd build/reproduce
vivado -mode batch -source ../../scripts/ooc.tcl -tclargs 20
```

The period is in ns. Use separate directories for 10 ns and 20 ns runs.
The script targets xc7a35tcpg236-1. Check post-route setup and hold in
`timing.rpt`, routing in `route.rpt`, and primitive usage in `utilization.rpt`.
The OOC clock covers internal synchronous paths; board I/O timing and pins
require a board wrapper.

