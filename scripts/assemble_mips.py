#!/usr/bin/env python3
"""Assemble the small MIPS32 subset used by firmware/palprime.s."""
from pathlib import Path
import re
import sys

REGISTERS = {
    "zero": 0, "at": 1, "v0": 2, "v1": 3,
    "a0": 4, "a1": 5, "a2": 6, "a3": 7,
    "t0": 8, "t1": 9, "t2": 10, "t3": 11,
    "t4": 12, "t5": 13, "t6": 14, "t7": 15,
    "s0": 16, "s1": 17, "s2": 18, "s3": 19,
    "s4": 20, "s5": 21, "s6": 22, "s7": 23,
    "t8": 24, "t9": 25, "k0": 26, "k1": 27,
    "gp": 28, "sp": 29, "fp": 30, "ra": 31,
}
R_FUNCTS = {
    "sll": 0, "srl": 2, "sllv": 4, "srlv": 6, "jr": 8,
    "addu": 33, "subu": 35, "and": 36, "or": 37, "xor": 38,
    "sltu": 43, "modu": 26, "divu": 27,
}
I_OPS = {
    "beq": 4, "bne": 5, "addiu": 9, "sltiu": 11,
    "andi": 12, "ori": 13, "lui": 15, "lw": 35, "sw": 43,
}


def reg(token):
    token = token.strip().lower().lstrip("$")
    if token.isdigit():
        value = int(token)
    else:
        value = REGISTERS[token]
    if not 0 <= value < 32:
        raise ValueError(f"invalid register {token}")
    return value


def number(token):
    return int(token, 0)


def parse(path):
    instructions = []
    labels = {}
    for line_no, raw in enumerate(path.read_text().splitlines(), 1):
        line = raw.split("#", 1)[0].strip()
        if not line or line.startswith("."):
            continue
        while ":" in line:
            label, line = line.split(":", 1)
            labels[label.strip()] = len(instructions)
            line = line.strip()
            if not line:
                break
        if line:
            instructions.append((line_no, line))
    return instructions, labels


def encode(line, pc, labels):
    mnemonic, _, operand_text = line.partition(" ")
    args = [part.strip() for part in operand_text.split(",")]
    if mnemonic in R_FUNCTS:
        fn = R_FUNCTS[mnemonic]
        if mnemonic == "jr":
            return reg(args[0]) << 21 | fn
        if mnemonic in ("sll", "srl"):
            rd, rt, shift = reg(args[0]), reg(args[1]), number(args[2])
            return rt << 16 | rd << 11 | shift << 6 | fn
        if mnemonic in ("sllv", "srlv"):
            rd, rt, rs = reg(args[0]), reg(args[1]), reg(args[2])
        else:
            rd, rs, rt = reg(args[0]), reg(args[1]), reg(args[2])
        return rs << 21 | rt << 16 | rd << 11 | fn
    if mnemonic in ("j", "jal"):
        address = labels[args[0]] * 4 if args[0] in labels else number(args[0])
        if address & 3 or address >> 28 != (pc * 4 + 4) >> 28:
            raise ValueError(f"jump target out of range or unaligned: {args[0]}")
        return (2 if mnemonic == "j" else 3) << 26 | ((address >> 2) & 0x3ffffff)
    if mnemonic in I_OPS:
        op = I_OPS[mnemonic]
        if mnemonic in ("beq", "bne"):
            rs, rt = reg(args[0]), reg(args[1])
            offset = labels[args[2]] - pc - 1
            return op << 26 | rs << 21 | rt << 16 | (offset & 0xffff)
        if mnemonic in ("lw", "sw"):
            rt = reg(args[0])
            match = re.fullmatch(r"(-?(?:0x[0-9a-fA-F]+|[0-9]+))\((\$?[a-zA-Z0-9]+)\)", args[1])
            if not match:
                raise ValueError(f"invalid memory operand {args[1]}")
            immediate, rs = number(match.group(1)), reg(match.group(2))
        elif mnemonic == "lui":
            rt, rs, immediate = reg(args[0]), 0, number(args[1])
        else:
            rt, rs, immediate = reg(args[0]), reg(args[1]), number(args[2])
        return op << 26 | rs << 21 | rt << 16 | (immediate & 0xffff)
    raise ValueError(f"unsupported instruction: {line}")


def main():
    source = Path(sys.argv[1])
    destination = Path(sys.argv[2])
    depth = int(sys.argv[3], 0) if len(sys.argv) > 3 else 4096
    instructions, labels = parse(source)
    words = [encode(line, pc, labels) for pc, (_, line) in enumerate(instructions)]
    if len(words) > depth:
        raise SystemExit(f"program has {len(words)} words, BRAM depth is {depth}")
    destination.parent.mkdir(parents=True, exist_ok=True)
    destination.write_text("".join(f"{word:08x}\n" for word in words + [0] * (depth - len(words))))
    print(f"assembled {len(words)} instructions into {destination} ({depth} words)")


if __name__ == "__main__":
    main()
