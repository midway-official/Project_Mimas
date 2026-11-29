#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 scripts/assemble_mips.py firmware/palprime.s firmware/palprime.mem
mkdir -p build
rm -f build/soc_sim/Vsoc_sim_top__ALL.a
verilator --cc --exe --build -j 2 --Mdir build/soc_sim --top-module soc_sim_top \
  rtl/mips_pkg.sv rtl/ifu.sv rtl/fetch_fifo.sv rtl/idu.sv rtl/alu.sv rtl/lsu.sv \
  rtl/isu.sv rtl/mips32_core.sv rtl/soc.sv sim/soc_sim_top.sv "$PWD/sim/soc_main.cpp"
env -u LD_LIBRARY_PATH build/soc_sim/Vsoc_sim_top
rm -f build/board_sim/Vboard_sim_top__ALL.a
verilator --cc --exe --build -j 2 --Mdir build/board_sim --top-module board_sim_top \
  rtl/mips_pkg.sv rtl/ifu.sv rtl/fetch_fifo.sv rtl/idu.sv rtl/alu.sv rtl/lsu.sv \
  rtl/isu.sv rtl/mips32_core.sv rtl/soc.sv rtl/board.sv sim/board_sim_top.sv "$PWD/sim/board_main.cpp"
env -u LD_LIBRARY_PATH build/board_sim/Vboard_sim_top
