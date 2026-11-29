"""Measure committed firmware instructions and export a gem5 O3PipeView trace."""
import argparse
import csv
import os
import subprocess
import sys
import shutil
from tempfile import TemporaryDirectory
from collections import deque
from pathlib import Path

from assemble_mips import parse

ROOT = Path(__file__).resolve().parents[1]
STAGES = ("fetch", "dispatch", "issue", "complete", "retire")


def read_trace(path, samples):
    fifo = deque()
    slots = {}
    retired = []
    for line in path.read_text().splitlines():
        clock, event, *args = line.split()
        clock = int(clock)
        args = list(map(int, args))
        if event == "sample":
            samples[clock] = args
        elif event == "fetch":
            fifo.append((args[0], clock))
        elif event == "recover":
            slots.clear()
        elif event == "flush":
            fifo.clear()
        elif event == "dispatch":
            slot, pc = args
            fetch_pc, fetch_clock = fifo.popleft()
            assert pc == fetch_pc and slot not in slots
            slots[slot] = dict(pc=pc, fetch=fetch_clock, dispatch=clock)
        else:
            row = slots[args[0]]
            row[event] = clock
            if event == "issue":
                row["lane"] = args[1]
            if event == "retire":
                assert all(row[a] <= row[b] for a, b in zip(STAGES, STAGES[1:]))
                retired.append(slots.pop(args[0]))
    return retired


def compute_windows(rows, labels):
    begin = None
    for idx, row in enumerate(rows):
        if row["pc"] == 4 * labels["compute_start"]:
            assert begin is None
            begin = idx
        if begin is not None and row["pc"] == 4 * labels["show_result"]:
            yield rows[begin:idx]
            begin = None


def draw_window(path, rows, title):
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(figsize=(12, 6.5), constrained_layout=True)
    origin = rows[0]["fetch"]
    for y, row in enumerate(rows):
        ax.plot([row["fetch"] - origin, row["retire"] - origin], [y, y],
                color="#c4c9ce", linewidth=2, zorder=1)
    for key, marker, color in zip(STAGES, ("o", "s", "^", "D", "|"),
                                  ("#50758e", "#505060", "#bf5e24", "#148578", "#111111")):
        ax.scatter([r[key] - origin for r in rows], range(len(rows)),
                   label=key, marker=marker, color=color, s=37, zorder=2)
    ax.set_yticks(range(len(rows)), [f"{r['seq']:4}  {r['pc']:04x}  {r['asm']}" for r in rows],
                  fontfamily="monospace", fontsize=8)
    ax.invert_yaxis()
    ax.grid(axis="x", color="#ddd", lw=.6)
    ax.set_xlabel("CPU cycles from first FIFO enqueue shown")
    ax.set_title(title, loc="left")
    ax.legend(ncol=5, loc="lower right")
    fig.savefig(path, dpi=160)
    plt.close(fig)


def export_window(out, name, rows, tool, start, title):
    with (out / f"{name}.csv").open("w", newline="") as fh:
        writer = csv.DictWriter(fh, fieldnames=["seq", "pc", "asm", *STAGES, "lane"])
        writer.writeheader()
        writer.writerows(rows)
    trace = out / f"{name}.trace"
    with trace.open("w") as fh:
        for row in rows:
            fh.write(f"O3PipeView:fetch:{row['fetch']}:0x{row['pc']:04x}:0:{row['seq']}:{row['asm']}\n")
            # Decode and rename are combinational up to the dispatch edge.
            for stage in ("decode", "rename", *STAGES[1:]):
                clock = row["dispatch"] if stage in ("decode", "rename") else row[stage]
                fh.write(f"O3PipeView:{stage}:{clock}\n")
    subprocess.run([sys.executable, tool, "-c", "1", "--timestamps", "--only_committed",
                    "-o", out / f"{name}.pipeview.txt", trace], check=True)
    draw_window(out / f"{name}.png", rows[start:start+24], title)


def core_assembly(pcs, image):
    tool = shutil.which("llvm-mc") or shutil.which("llvm-mc-14")
    if not tool:
        raise RuntimeError("Install llvm-mc for MIPS disassembly of the core regression.")
    words = dict(tuple(int(x, 16) for x in line.split()) for line in image.read_text().splitlines())
    native, assembly = {}, {}
    for pc in sorted(set(pcs)):
        op = words[pc]
        if op >> 26 == 0 and op & 63 in (26, 27):
            name = "modu" if op & 63 == 26 else "divu"
            assembly[pc] = f"{name} ${op >> 11 & 31}, ${op >> 21 & 31}, ${op >> 16 & 31}"
        else:
            native[pc] = " ".join(f"0x{b:02x}" for b in op.to_bytes(4, "little"))
    disasm = subprocess.run([tool, "-triple=mipsel", "-disassemble"],
                            input="\n".join(native.values()) + "\n", text=True,
                            capture_output=True, check=True)
    lines = [" ".join(line.split()) for line in disasm.stdout.splitlines()
             if line.strip() and not line.strip().startswith(".")]
    if disasm.stderr or len(lines) != len(native):
        raise ValueError(f"Incomplete core disassembly: {disasm.stderr}")
    assembly.update(zip(native, lines))
    return assembly


def measure_supply(name, rows, samples):
    start, end = rows[0]["dispatch"], rows[-1]["retire"]
    window = [samples[c] for c in range(start, end + 1)]
    # The four dispatch-cycle columns partition the window. Refill and steer
    # counters can overlap those columns, since fetch runs ahead of dispatch.
    return dict(program=name, cycles=len(window), retired=len(rows),
                fifo_empty_no_dispatch=sum(q == 0 for q, *_ in window),
                fifo_nonempty_no_dispatch=sum(q > 0 and n == 0 for q, n, *_ in window),
                single_dispatch=sum(row[1] == 1 for row in window),
                dual_dispatch=sum(row[1] == 2 for row in window),
                icache_refill_cycles=sum(row[2] for row in window),
                recoveries=sum(row[3] for row in window),
                prediction_redirects=sum(row[4] for row in window),
                single_fetch_packets=sum(row[5] == 1 for row in window),
                double_fetch_packets=sum(row[5] == 2 for row in window),
                single_dispatch_with_pair_conflict=sum(row[6] for row in window))


def profile_core(out, tmp, tool, supply):
    directory = ROOT / "build/cases/main"
    events = tmp / "core.events"
    run = subprocess.run([ROOT / "build/sim/Vsim_top", directory, "7", "--profile",
                          f"+pipeline={events}"], cwd=ROOT, capture_output=True, text=True, check=True)
    (out / "core-ipc.txt").write_text(run.stdout)
    pcs = [int(line.split()[0], 16) for line in (directory / "trace").read_text().splitlines()]
    samples = {}
    rows = read_trace(events, samples)[:len(pcs)]  # The final edge may also retire the synthetic halt loop.
    assert [r["pc"] for r in rows] == pcs
    cycles = rows[-1]["retire"] - rows[0]["dispatch"] + 1
    assert f"{len(pcs)} instructions / {cycles} CPU cycles" in run.stdout
    asm = core_assembly(pcs, directory / "image")
    for seq, row in enumerate(rows, 1):
        row.update(seq=seq, asm=asm[row["pc"]])
    start = pcs.index(0x10, pcs.index(0x10) + 1)
    export_window(out, "core", rows, tool, start, "MIMAS  |  Core regression, second load-use iteration")
    supply.append(measure_supply("core", rows, samples))


def profile_firmware(out, tmp, tool, supply):
    instructions, labels = parse(ROOT / "firmware/palprime.s")
    metrics = []
    for value in (3, 17, 313, 585, 65521):
        events = tmp / f"{value}.events"
        subprocess.run([ROOT / "build/soc_sim/Vsoc_sim_top", "--profile", str(value),
                        f"+pipeline={events}"], cwd=ROOT, check=True)
        samples = {}
        windows = list(compute_windows(read_trace(events, samples), labels))
        assert len(windows) == 2
        assert [r["pc"] for r in windows[0]] == [r["pc"] for r in windows[1]]
        for state, rows in zip(("first", "warm"), windows):
            for seq, row in enumerate(rows, 1):
                row.update(seq=seq, asm=instructions[row["pc"] // 4][1])
            cycles = rows[-1]["retire"] - rows[0]["dispatch"] + 1
            supply.append(measure_supply(f"{value}-{state}", rows, samples))
            assert all(r["asm"].split()[0] not in ("lw", "sw") for r in rows)
            divisions = [r for r in rows if r["asm"].split()[0] in ("divu", "modu")]
            assert all(r["complete"] - r["issue"] == 10 for r in divisions)
            metrics.append((value, state, len(rows), cycles, f"{len(rows) / cycles:.4f}",
                            len(divisions), sum(r["asm"].split()[0] in ("beq", "bne", "j", "jr", "jal")
                                                for r in rows)))
            if (value, state) != (313, "warm"):
                continue
            start = next(i for i, r in enumerate(rows) if r["pc"] == 4 * labels["prime_loop"])
            export_window(out, "313-warm", rows, tool, start, "MIMAS  |  Input 313, warm prime loop")
    with (out / "ipc.csv").open("w", newline="") as fh:
        writer = csv.writer(fh)
        writer.writerow(("input", "cache", "retired", "cpu_cycles", "ipc", "div_mod", "control"))
        writer.writerows(metrics)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--gem5", type=Path, required=True, help="gem5 source directory")
    parser.add_argument("--out", type=Path, default=ROOT / "build/pipeline")
    args = parser.parse_args()
    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    tool = args.gem5.resolve() / "util/o3-pipeview.py"
    with TemporaryDirectory(prefix="mimas-profile-") as directory:
        tmp = Path(directory)
        os.environ.setdefault("MPLCONFIGDIR", str(tmp / "matplotlib"))
        supply = []
        profile_firmware(out, tmp, tool, supply)
        profile_core(out, tmp, tool, supply)
        with (out / "supply.csv").open("w", newline="") as fh:
            writer = csv.DictWriter(fh, fieldnames=list(supply[0]))
            writer.writeheader()
            writer.writerows(supply)


if __name__ == "__main__":
    main()
