#!/usr/bin/env python3
"""The longest blocks of the main thread in a test run with SparkKit's main watchdog, and what
had the main thread during them.

    FLIMMER_MAIN_WATCHDOG=1 FLIMMER_MAIN_WATCHDOG_DIR=<dir> swift test --package-path Packages/SparkKit 2>&1 \\
        | perl -MTime::HiRes=time -ne 'BEGIN { $| = 1 } printf "%.3f %s", time, $_' > <dir>/run.log
    Tools/main-watchdog-report.py <dir>/main-watchdog-<pid>.log [<dir>/run.log] [--top 20] [--frames 14]

The watchdog (Packages/SparkKit/Tests/MainWatchdog/MainWatchdog.c) writes, for each block, the
main thread's stack every 50 ms of it and the block's length. A block is often many jobs queued
on the main queue one after the other, so each stack is put down to its owner: the test on the
stack (the outermost SparkKitTests frame) and the innermost frame of our own code, SparkKit (the
app's code: "app") or SparkKitTests ("test"). The run log is the test output with a wall-clock
time in front of every line (the perl line above); from it the report says how many tests were
running when the block began.

Prints the blocks, longest first, with the share of each owner, then the owners with the most
main-thread time over all blocks, and last the watchdog's aux probes (kept from block stall):
the longest stall of each pool probe (POOL, 0 high and 1 medium priority), of GCD's default
global queue (GCD), and how often the watchdog's own thread came late (SELFLAG). Reads only;
writes nothing.
"""
import re
import subprocess
import sys


def parse_watchdog(text):
    blocks, stacks, samples, every = {}, {}, {}, 50
    current = None
    for line in text.splitlines():
        if line.startswith("STACK "):
            m = re.match(r"STACK seq=(\d+) at=(\d+)ms", line)
            current = []
            stacks.setdefault(int(m.group(1)), []).append((int(m.group(2)), current))
        elif line.startswith("BLOCK "):
            m = re.match(r"BLOCK seq=(\d+) start=([\d.]+) ms=(\d+)", line)
            blocks[int(m.group(1))] = (float(m.group(2)), int(m.group(3)))
            current = None
        elif line.startswith("SAMPLE "):
            m = re.match(r"SAMPLE seq=(\d+) (.*)", line)
            samples[int(m.group(1))] = m.group(2)
            current = None
        elif line.startswith("START"):
            m = re.search(r"stacks-every=(\d+)ms", line)
            every = int(m.group(1)) if m else 250
            current = None
        elif current is not None and re.match(r"^\d+\s+\S", line):
            parts = line.split(None, 3)
            if len(parts) == 4:
                current.append((parts[1], parts[3].split(" + ")[0]))
    return blocks, stacks, samples, every


def parse_aux(text):
    """{'POOL 0': [(rel, ms)], 'POOL 1': [...], 'GCD': [...], 'SELFLAG': [...]} from the aux lines."""
    found = {}
    for line in text.splitlines():
        m = re.match(r"^(POOL) probe=(\d+) rel=([\d.]+) ms=(\d+)", line)
        if m:
            found.setdefault(f"POOL {m.group(2)}", []).append((float(m.group(3)), int(m.group(4))))
            continue
        m = re.match(r"^(GCD|SELFLAG) rel=([\d.]+) ms=(\d+)", line)
        if m:
            found.setdefault(m.group(1), []).append((float(m.group(2)), int(m.group(3))))
    return found


def parse_run(text):
    events = []
    for line in text.splitlines():
        m = re.match(r"^([\d.]+) .*?Test (\S+?\(.*?\)) (started|passed|failed|skipped)", line)
        if m:
            events.append((float(m.group(1)), m.group(3), m.group(2)))
    return events


def running_at(events, when):
    running = {}
    for time, kind, name in events:
        if time > when:
            break
        if kind == "started":
            running[name] = running.get(name, 0) + 1
        elif name in running:
            running[name] -= 1
            if running[name] <= 0:
                del running[name]
    return sorted(running)


def demangle(symbols, simplified):
    unique = sorted(set(symbols))
    if not unique:
        return {}
    command = ["xcrun", "swift-demangle"] + (["--simplified"] if simplified else [])
    try:
        out = subprocess.run(command, input="\n".join(unique), capture_output=True, text=True, check=True).stdout.splitlines()
    except (OSError, subprocess.CalledProcessError):
        return {s: s for s in unique}
    return dict(zip(unique, out)) if len(out) == len(unique) else {s: s for s in unique}


TEST = re.compile(r"\bSparkKitTests\.")
APP = re.compile(r"\bSparkKit\.")
TEST_FUNCTION = re.compile(r"SparkKitTests\.(\w+)\.(\w+)\(")


def owner(stack, full, short):
    """(test function or '-', innermost own frame, 'app' | 'test' | 'system')."""
    inner, kind, test = None, "system", "-"
    for _, sym in stack:
        name = full.get(sym, sym)
        if inner is None and (TEST.search(name) or APP.search(name)) and "TestfMp" not in sym:
            inner, kind = short.get(sym, sym), ("test" if TEST.search(name) else "app")
        m = TEST_FUNCTION.search(name)
        if m and m.group(1).endswith("Tests") and "TestfMp" not in sym:
            test = f"{m.group(1)}.{m.group(2)}"
    if inner is None and stack:
        inner = short.get(stack[0][1], stack[0][1])
    return test, (inner or "-")[:150], kind


def main(argv):
    args = [a for a in argv if not a.startswith("--")]
    top = int(argv[argv.index("--top") + 1]) if "--top" in argv else 20
    frames = int(argv[argv.index("--frames") + 1]) if "--frames" in argv else 14
    for flag in ("--top", "--frames"):
        if flag in argv:
            args.remove(argv[argv.index(flag) + 1])
    if not args:
        print(__doc__, file=sys.stderr)
        return 64
    log = open(args[0], encoding="utf-8", errors="replace").read()
    blocks, stacks, samples, every = parse_watchdog(log)
    events = parse_run(open(args[1], encoding="utf-8", errors="replace").read()) if len(args) > 1 else []
    symbols = [sym for seq in stacks for _, st in stacks[seq] for _, sym in st]
    full, short = demangle(symbols, False), demangle(symbols, True)
    longest = sorted(blocks.items(), key=lambda kv: -kv[1][1])[:top]
    print(f"{len(blocks)} blocks; stacks every {every} ms of a block. The {len(longest)} longest:\n")
    totals = {}
    for seq, (_, ms) in blocks.items():
        for _, st in stacks.get(seq, []):
            key = owner(st, full, short)
            totals[key] = totals.get(key, 0) + every
    for rank, (seq, (start, ms)) in enumerate(longest, 1):
        print(f"## {rank}. {ms} ms (seq {seq}, start {start:.3f})")
        if events:
            print(f"- tests running at its start: {len(running_at(events, start))}")
        if seq in samples:
            print(f"- sample: {samples[seq]}")
        shares, first = {}, {}
        for _, st in stacks.get(seq, []):
            key = owner(st, full, short)
            shares[key] = shares.get(key, 0) + every
            first.setdefault(key, st)
        for (test, inner, kind), share in sorted(shares.items(), key=lambda kv: -kv[1]):
            print(f"- ~{share} ms  [{kind}]  {test}  —  {inner}")
        if shares:
            main_key = max(shares, key=shares.get)
            print(f"- stack of the largest share:")
            for image, sym in first[main_key][:frames]:
                print(f"    {image:<22} {short.get(sym, sym)[:170]}")
        print()
    print(f"## Owners with the most main-thread time in blocks (stacks × {every} ms)\n")
    for (test, inner, kind), share in sorted(totals.items(), key=lambda kv: -kv[1])[:top]:
        print(f"- ~{share} ms  [{kind}]  {test}  —  {inner}")
    aux = parse_aux(log)
    if aux:
        print("\n## Off the main thread (aux probes: stalls of 250 ms or more; SELFLAG 150 ms or more)\n")
        names = {"POOL 0": "pool, high", "POOL 1": "pool, medium", "GCD": "GCD default queue", "SELFLAG": "the watchdog itself late"}
        for key in ("POOL 0", "POOL 1", "GCD", "SELFLAG"):
            stalls = aux.get(key, [])
            if stalls:
                rel, ms = max(stalls, key=lambda s: s[1])
                print(f"- {names[key]}: {len(stalls)}, longest {ms} ms at rel {rel:.3f}")
            else:
                print(f"- {names[key]}: none")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
