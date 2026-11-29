#include "Vboard_sim_top.h"
#include <array>
#include <iostream>
#include <stdexcept>

int main() {
    Vboard_sim_top boards;
    unsigned cycles = 0, writes = 0, last_update = 0;
    boards.pressed = 0;
    boards.switches = 0;
    auto tick = [&]() {
        boards.clk = 0;
        boards.eval();
        boards.clk = 1;
        boards.eval();
        ++cycles;
        if (boards.cpu_clocks != ((cycles % 5 == 1 || cycles % 5 == 2) ? 3 : 0) ||
            boards.resets != (cycles < 1048575 ? 3 : 0))
            throw std::runtime_error("board clock or startup reset");
        if (boards.updates != 0 && boards.updates != 3)
            throw std::runtime_error("board results updated on different cycles");
        if (boards.updates && !last_update) ++writes;
        last_update = boards.updates;
    };
    auto run = [&](unsigned count) { while (count--) tick(); };
    auto check_display = [&](unsigned result) {
        unsigned visited = 0;
        for (unsigned cycle = 0; cycle < 65536; ++cycle) {
            tick();
            unsigned an = (~boards.basys_an) & 15;
            if (!an || (an & (an - 1))) throw std::runtime_error("Basys digit enable");
            unsigned digit = __builtin_ctz(an);
            unsigned glyph = (result & an) ? 0x06 : 0x3f;
            if (boards.ego_com != (1u << (3 - digit)) || boards.ego_segments != glyph ||
                boards.basys_segments != (glyph ^ 0xff))
                throw std::runtime_error("wrong digit order, polarity or segments");
            visited |= an;
        }
        if (visited != 15) throw std::runtime_error("incomplete scan");
    };

    run(1250000);
    check_display(0);
    // A short pulse must be ignored, including when the switches are changing.
    boards.switches = 3;
    boards.pressed = 1;
    run(500000);
    boards.pressed = 0;
    run(1100000);
    if (writes) throw std::runtime_error("button bounce was accepted");
    unsigned expected_writes = 0;
    for (auto test : {std::array<unsigned, 2>{17, 9}, {32183, 4}, {39293, 2}, {4079, 1}}) {
        boards.switches = test[0];
        boards.pressed = 1;
        run(999999);
        if (writes != expected_writes) throw std::runtime_error("early button acceptance");
        ++expected_writes;
        for (unsigned i = 0; i < 1500000 && writes < expected_writes; ++i) tick();
        if (writes != expected_writes) throw std::runtime_error("firmware result timeout");
        boards.switches = 0;
        check_display(test[1]);
        boards.pressed = 0;
        run(1100000);
        check_display(test[1]);
        if (writes != expected_writes) throw std::runtime_error("repeated button event");
        std::cout << "Both board pin scans passed, input=" << test[0] << " mask=" << test[1] << '\n';
    }
    std::cout << "Board simulation passed, 100 MHz cycles=" << cycles << '\n';
    boards.final();
}
