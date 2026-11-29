#include "Vsoc_sim_top.h"
#include <cstdint>
#include <iostream>
#include <string>
#include <vector>

struct Case {
    uint16_t value;
    const char* name;
};

static bool prime(uint16_t value) {
    if (value < 2) return false;
    for (uint32_t divisor = 2; divisor <= value / divisor; ++divisor)
        if (value % divisor == 0) return false;
    return true;
}

static bool palindrome(uint16_t value, uint32_t base) {
    uint32_t remaining = value;
    uint32_t reversed = 0;
    do {
        reversed = reversed * base + remaining % base;
        remaining /= base;
    } while (remaining != 0);
    return reversed == value;
}

static uint8_t expected(uint16_t value) {
    static constexpr uint32_t bases[] = {2, 8, 10, 16};
    uint8_t result = 0;
    if (!prime(value)) return result;
    for (unsigned i = 0; i < 4; ++i)
        if (palindrome(value, bases[i])) result |= uint8_t(1u << (3 - i));
    return result;
}

static void tick(Vsoc_sim_top& dut) {
    dut.clk = 0;
    dut.eval();
    dut.clk = 1;
    dut.eval();
}

int main(int argc, char** argv) {
    Verilated::commandArgs(argc, argv);
    Vsoc_sim_top dut;
    dut.switches = 0;
    dut.confirm_pressed = 0;
    dut.reset = 1;
    for (int cycle = 0; cycle < 1100; ++cycle) tick(dut);
    dut.reset = 0;
    for (int cycle = 0; cycle < 5000; ++cycle) tick(dut);

    std::vector<Case> cases = {
        {0, "zero"}, {1, "one"}, {2, "two"}, {3, "three"},
        {11, "eleven"}, {17, "seventeen"}, {23, "twenty-three"},
        {101, "one hundred one"}, {131, "one hundred thirty-one"},
        {257, "two hundred fifty-seven"}, {313, "three hundred thirteen"},
        {585, "composite palindrome"}, {65521, "large prime"},
        {65535, "maximum composite"}, {31727, "binary palindrome prime"},
        {32183, "octal palindrome prime"}, {39293, "decimal palindrome prime"},
        {4079, "hexadecimal palindrome prime"},
    };

    const bool exhaustive = argc > 1 && std::string(argv[1]) == "--exhaustive";
    if (exhaustive) {
        cases.clear();
        for (unsigned value = 0; value <= 65535; ++value)
            cases.push_back({uint16_t(value), "exhaustive"});
    } else if (argc > 1 && std::string(argv[1]) == "--profile") {
        if (argc < 3) return 2;
        const auto value = std::stoul(argv[2]);
        if (value > 65535) return 2;
        cases = {{uint16_t(value), "cold"}, {uint16_t(value), "warm"}};
    }

    unsigned write_count = 0;
    for (const Case& test : cases) {
        dut.switches = test.value;
        dut.confirm_pressed = 1;
        bool updated = false;
        for (int cycle = 0; cycle < 200000; ++cycle) {
            tick(dut);
            if (dut.result_updated) {
                updated = true;
                ++write_count;
                const uint8_t got = dut.results;
                const uint8_t want = expected(test.value);
                if (got != want) {
                    std::cerr << test.name << " input=" << test.value
                              << " got=0x" << std::hex << unsigned(got)
                              << " expected=0x" << unsigned(want) << std::dec << '\n';
                    return 1;
                }
                break;
            }
        }
        if (!updated) {
            std::cerr << "firmware timeout on " << test.name << '\n';
            return 1;
        }

        dut.confirm_pressed = 0;
        for (int cycle = 0; cycle < 100; ++cycle) tick(dut);
        if (!exhaustive)
            std::cout << test.name << " input=" << test.value
                      << " result=0x" << std::hex << unsigned(dut.results)
                      << std::dec << '\n';
    }
    std::cout << "SoC cases passed: " << write_count << '\n';
    dut.final();
    return 0;
}
