#include "Valu.h"
#include <array>
#include <cstdint>
#include <iostream>
#include <random>
#include <stdexcept>

struct Expected {
    bool valid = false;
    uint32_t value = 0, slot = 0, dest = 0;
};

int main() {
    Valu alu;
    std::mt19937 rng(20);
    std::array<Expected, 8> pipe{};
    unsigned checked = 0;
    for (unsigned i = 0; i < 512; ++i) {
        alu.flush = i % 61 == 0;
        alu.div_start = i < 500 && i % 19 != 0;
        alu.a = rng();
        alu.b = i % 17 == 0 ? 0 : i % 3 == 0 ? 1 + rng() % 65535 : rng();
        alu.op = i % 2 == 0 ? 5 : 6;  // mips_pkg::DIVU / MODU
        alu.in_slot = i % 16;
        alu.in_dest = 1 + i % 47;
        alu.clk = 0;
        alu.eval();
        const uint32_t result = alu.b == 0 ? 0 :
                                alu.op == 5 ? alu.a / alu.b : alu.a % alu.b;
        if (alu.flush) pipe = {};
        else {
            for (int s = 7; s > 0; --s) pipe[s] = pipe[s-1];
            pipe[0] = {bool(alu.div_start), result, alu.in_slot, alu.in_dest};
        }
        alu.clk = 1;
        alu.eval();
        const auto &out = pipe.back();
        if (alu.div_reserved != pipe[5].valid || alu.div_done != out.valid ||
            (out.valid && (alu.div_value != out.value || alu.div_slot != out.slot ||
                           alu.div_dest != out.dest)))
            throw std::runtime_error("divider validity, result or tag mismatch");
        checked += out.valid;
    }
    std::cout << "Divider pipeline passed: " << checked << " results after bubbles and flushes\n";
}
