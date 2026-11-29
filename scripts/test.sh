#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
iverilog -g2012 -s ifu_test -o build/ifu_test.vvp \
  rtl/mips_pkg.sv rtl/ifu.sv rtl/fetch_fifo.sv sim/ifu_test.sv
vvp build/ifu_test.vvp
verilator --cc --exe --build -j 2 --Mdir build/div_test --top-module alu \
  rtl/mips_pkg.sv rtl/alu.sv "$PWD/sim/divider_test.cpp"
env -u LD_LIBRARY_PATH build/div_test/Valu
python3 sim/cases.py build/cases
# Verilator 4 can switch between split and amalgamated objects as RTL grows.
rm -f build/sim/Vsim_top__ALL.a
verilator --cc --exe --build -j 2 --Mdir build/sim --top-module sim_top \
  rtl/mips_pkg.sv rtl/ifu.sv rtl/fetch_fifo.sv rtl/idu.sv rtl/alu.sv rtl/lsu.sv rtl/isu.sv \
  rtl/mips32_core.sv sim/sim_top.sv "$PWD/sim/main.cpp"
for seed in $(seq 1 20); do
  env -u LD_LIBRARY_PATH build/sim/Vsim_top build/cases/main "$seed"
done
env -u LD_LIBRARY_PATH build/sim/Vsim_top build/cases/divdual 7
env -u LD_LIBRARY_PATH build/sim/Vsim_top build/cases/capacity 7
for seed in 1 7 20; do
  env -u LD_LIBRARY_PATH build/sim/Vsim_top build/cases/recovery "$seed"
done
