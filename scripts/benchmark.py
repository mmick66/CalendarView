#!/usr/bin/env python3
"""The parts of scripts/benchmark.sh that read and write JSON: picking the simulators, checking the
build settings, merging and printing runs, comparing them, and ranking a `sample` profile."""

import glob
import json
import math
import os
import platform
import plistlib
import re
import statistics
import subprocess
import sys
import time

FRAME_MS = {"120 Hz": 1000 / 120, "60 Hz": 1000 / 60}


# MARK: Simulators and build


def device_type(family):
    """Prints the smallest iPhone or the largest iPad, by screen area in points, that the newest iOS
    runtime supports, and that runtime."""
    runtimes = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "runtimes", "-j"]))["runtimes"]
    ios = [r for r in runtimes if r["platform"] == "iOS" and r["isAvailable"]]
    runtime = max(ios, key=lambda r: [int(p) for p in r["version"].split(".")])
    product = "iPhone" if family == "phone" else "iPad"
    types = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devicetypes", "-j"]))["devicetypes"]
    newness = {t["identifier"]: t.get("minRuntimeVersion", 0) for t in types}
    candidates = []
    for device in runtime["supportedDeviceTypes"]:
        if device["productFamily"] != product:
            continue
        screen = main_screen(os.path.join(device["bundlePath"], "Contents/Resources/capabilities.plist"))
        if screen:
            area = screen["width"] * screen["height"] / screen["scale"] ** 2
            # Smallest iPhone, largest iPad; on a tie the newest model, then the shortest name.
            key = (area if product == "iPhone" else -area, -newness.get(device["identifier"], 0), len(device["name"]))
            candidates.append((key, device["identifier"]))
    print(min(candidates)[1], runtime["identifier"])


def main_screen(path):
    def find(node):
        if isinstance(node, dict):
            if node.get("screenID") == 1 and "width" in node:
                return node
            nodes = node.values()
        elif isinstance(node, list):
            nodes = node
        else:
            return None
        for child in nodes:
            found = find(child)
            if found:
                return found
        return None

    try:
        with open(path, "rb") as file:
            return find(plistlib.load(file))
    except OSError:
        return None


def check_flags(log, record):
    """Prints the Swift flags each module of the benchmark build was compiled with, and fails unless
    the library and the tests were optimised.

    An incremental build logs the flags of the modules it compiled only, so the flags of each module's
    last compile are kept in `record`. Only this script builds into its DerivedData, always with the same settings.
    """
    flags = {}
    with open(log) as file:
        for line in file:
            if "swiftc " in line and "-module-name " in line:
                arguments = line.split()
                module = arguments[arguments.index("-module-name") + 1]
                wanted = ("-O", "-Onone", "-Osize", "-Ounchecked", "-whole-module-optimization", "-enable-testing")
                flags[module] = [a for a in arguments if a in wanted] + [
                    a for a in arguments if a.startswith("-D")]
    if os.path.exists(record):
        with open(record) as file:
            flags = {**json.load(file), **flags}
    with open(record, "w") as file:
        json.dump(flags, file)
    for module in ("KDCalendar", "KDCalendarTests"):
        if module not in flags:
            sys.exit(f"no compile flags recorded for {module}; delete .build/benchmark-DerivedData and run again")
        print(f"{module} compiled with {' '.join(sorted(set(flags[module])))}")
        if not {"-O", "-Osize", "-Ounchecked"} & set(flags[module]):
            sys.exit(f"{module} was not optimised")


def strip_checker(products):
    """Writes benchmark.xctestrun next to the build's xctestrun, without the Main Thread Checker."""
    source = next(p for p in glob.glob(os.path.join(products, "*.xctestrun")) if not p.endswith("/benchmark.xctestrun"))
    with open(source, "rb") as file:
        plist = plistlib.load(file)

    def strip(node):
        if isinstance(node, dict):
            for key, value in node.items():
                if key == "DYLD_INSERT_LIBRARIES" and isinstance(value, str):
                    node[key] = ":".join(p for p in value.split(":") if "libMainThreadChecker" not in p)
                else:
                    strip(value)
        elif isinstance(node, list):
            for value in node:
                strip(value)

    strip(plist)
    with open(os.path.join(products, "benchmark.xctestrun"), "wb") as file:
        plistlib.dump(plist, file)


# MARK: Runs


def merge(output, label, configuration, raws):
    def git(*args):
        return subprocess.run(["git", *args], capture_output=True, text=True).stdout.strip()

    devices = []
    for raw in raws:
        with open(raw) as file:
            devices.append(json.load(file))
    with open(configuration) as file:
        build = file.read().strip().splitlines()
    run = {
        "label": label,
        "date": time.strftime("%Y-%m-%dT%H:%M:%S%z"),
        "commit": git("rev-parse", "--short", "HEAD"),
        "uncommittedChanges": git("status", "--porcelain", "--", "Sources", "Tests", "Package.swift"),
        "host": f"{subprocess.check_output(['sysctl', '-n', 'hw.model'], text=True).strip()}, "
        f"{os.cpu_count()} cores, macOS {platform.mac_ver()[0]}",
        "build": build,
        "devices": devices,
    }
    with open(output, "w") as file:
        json.dump(run, file, indent=1)


def summary(samples):
    ordered = sorted(samples)
    q1, q3 = (statistics.quantiles(ordered, n=4)[i] for i in (0, 2)) if len(ordered) > 1 else (ordered[0],) * 2
    median = statistics.median(ordered)
    return {"median": median, "min": ordered[0], "max": ordered[-1], "n": len(ordered),
            "iqr%": 100 * (q3 - q1) / median if median else 0}


def show(path):
    with open(path) as file:
        run = json.load(file)
    print(f"{run['label']}: commit {run['commit']}{' with uncommitted changes' if run['uncommittedChanges'] else ''},"
          f" {run['date']}, {run['host']}")
    for line in run["build"]:
        print(f"  {line}")
    for device in run["devices"]:
        screen = device["screen"]
        print(f"\n{device['device']} ({device['model']}), iOS {device['systemVersion']}, screen "
              f"{screen['width']:.0f}x{screen['height']:.0f} pt @{screen['scale']:.0f}x, calendar "
              f"{device['calendarFrame']['width']:.0f}x{device['calendarFrame']['height']:.0f} pt, optimised: "
              f"{device['isOptimized']}")
        print(f"  {'workload':38} {'median':>8} {'min':>8} {'max':>8} {'n':>4} {'IQR':>5}  {'work per sample':28}"
              f" {'err':>3}  share of a frame, median / max")
        for workload in device["workloads"]:
            if not workload["samples"]:
                continue
            s = summary(workload["samples"])
            work = sorted(workload["work"])
            work_text = f"{statistics.median(work):g}" + (f" ({work[0]}-{work[-1]})" if work[0] != work[-1] else "")
            frame = ""
            if workload["name"].startswith("paging"):
                frame = "  ".join(f"{s['median'] / ms:4.0%} / {s['max'] / ms:4.0%} at {hz}"
                                  for hz, ms in FRAME_MS.items())
            print(f"  {workload['name']:38} {s['median']:8.3f} {s['min']:8.3f} {s['max']:8.3f} {s['n']:4} "
                  f"{s['iqr%']:4.0f}%  {work_text + ' ' + workload['workUnit']:28.28} {workload['errors']:3}  {frame}")
        notes = {w["name"]: w["notes"] for w in device["workloads"] if w["notes"]}
        for name, note in notes.items():
            print(f"  note {name}: {note}")
    print("\nTimes in ms. IQR is the interquartile range as a share of the median. A frame is 8.33 ms at 120 Hz and"
          " 16.7 ms at 60 Hz on a device; these are simulator times on the Mac, not device times.")


# MARK: Compare


def rank_sum_p(a, b):
    """Two-sided p-value of the Mann-Whitney U test, normal approximation with a tie correction."""
    values = sorted([(v, 0) for v in a] + [(v, 1) for v in b])
    ranks = [0.0] * len(values)
    ties = 0.0
    i = 0
    while i < len(values):
        j = i
        while j + 1 < len(values) and values[j + 1][0] == values[i][0]:
            j += 1
        for k in range(i, j + 1):
            ranks[k] = (i + j) / 2 + 1
        t = j - i + 1
        ties += t ** 3 - t
        i = j + 1
    n1, n2 = len(a), len(b)
    r1 = sum(r for r, (_, side) in zip(ranks, values) if side == 0)
    u = r1 - n1 * (n1 + 1) / 2
    n = n1 + n2
    sigma = math.sqrt(n1 * n2 / 12 * ((n + 1) - ties / (n * (n - 1))))
    if sigma == 0:
        return 1.0
    z = (abs(u - n1 * n2 / 2) - 0.5) / sigma
    return math.erfc(max(z, 0) / math.sqrt(2))


def load_side(directory, labels):
    """The samples of each device and workload, pooled over the runs, and each run's median."""
    pooled = {}
    for label in labels.split(","):
        with open(os.path.join(directory, f"{label}.json")) as file:
            run = json.load(file)
        for device in run["devices"]:
            for workload in device["workloads"]:
                if not workload["samples"]:
                    continue
                entry = pooled.setdefault((device["device"], workload["name"]), {"samples": [], "medians": []})
                entry["samples"] += workload["samples"]
                entry["medians"].append(statistics.median(workload["samples"]))
    return pooled


MINIMUM_RUNS = 3


def spread(medians):
    """The range of the run medians as a share of their median, in percent."""
    return 100 * (max(medians) - min(medians)) / statistics.median(medians)


def compare(directory, first, second):
    a, b = load_side(directory, first), load_side(directory, second)
    print(f"A = {first}, B = {second}. Change is B's median against A's, over the pooled samples; negative is faster.")
    print(f"A change clears the noise when each side has at least {MINIMUM_RUNS} runs, the ranges of the run medians")
    print("do not overlap, the change is larger than the spread of A's run medians, and the rank-sum p < 0.01.")
    print("Samples within one run are not independent of the run's conditions, so one run a side decides nothing.\n")
    device = None
    for key in sorted(set(a) & set(b)):
        if key[0] != device:
            device = key[0]
            print(f"{device}\n  {'workload':38} {'A median':>9} {'B median':>9} {'change':>8} {'p':>8}  "
                  f"{'A run medians':>17} {'B run medians':>17}  verdict")
        x, y = a[key], b[key]
        ma, mb = statistics.median(x["samples"]), statistics.median(y["samples"])
        change = (mb - ma) / ma * 100
        p = rank_sum_p(x["samples"], y["samples"])
        if min(len(x["medians"]), len(y["medians"])) < MINIMUM_RUNS:
            verdict = f"needs {MINIMUM_RUNS}+ runs a side"
        else:
            separated = max(x["medians"]) < min(y["medians"]) or max(y["medians"]) < min(x["medians"])
            clears = separated and abs(change) > spread(x["medians"]) and p < 0.01
            verdict = ("slower" if change > 0 else "faster") if clears else "within noise"

        def span(m):
            return f"{min(m):.3f}-{max(m):.3f}" if len(m) > 1 else f"{m[0]:.3f}"

        print(f"  {key[1]:38} {ma:9.3f} {mb:9.3f} {change:+7.1f}% {p:8.1e}  {span(x['medians']):>17} "
              f"{span(y['medians']):>17}  {verdict}")


def noise(directory, labels):
    """The run-to-run noise floor of each workload: the spread of its run medians over the runs."""
    runs = load_side(directory, labels)
    print(f"Run-to-run spread over {labels}: (max - min) / median of the run medians; the noise floor a change")
    print("must clear.\n")
    device = None
    for key in sorted(runs):
        if key[0] != device:
            device = key[0]
            print(f"{device}\n  {'workload':38} {'median of medians':>17} {'run medians':>17} {'spread':>7}")
        medians = runs[key]["medians"]
        print(f"  {key[1]:38} {statistics.median(medians):17.3f} "
              f"{min(medians):8.3f}-{max(medians):<8.3f} {spread(medians):6.1f}%")


# MARK: Profile

LINE = re.compile(r"^(?P<lead>[ +!:|]*)(?P<count>\d+) (?P<rest>.*)$")
HARNESS = re.compile(r"Benchmark|CountingCalendarView|HostedCalendar|ClosureCounter|SelectionBox")


class Node:
    def __init__(self, count, symbol, library, location, column):
        self.count, self.symbol, self.library, self.location, self.column = count, symbol, library, location, column
        self.children = []


def parse_main_thread(path):
    """The main thread's call tree from `sample` output."""
    with open(path) as file:
        lines = file.read().split("Call graph:")[1].split("Total number in stack")[0].splitlines()
    root, stack, in_main = None, [], False
    for line in lines:
        match = LINE.match(line.strip("\n")[4:]) if line.startswith("    ") else None
        if not match:
            continue
        column = len(match["lead"])
        rest = match["rest"]
        if column == 0:
            in_main = "com.apple.main-thread" in rest or "Main Thread" in rest
            if in_main:
                root = Node(int(match["count"]), "main thread", "", "", -1)
                stack = [root]
            continue
        if not in_main:
            continue
        library = re.search(r"\(in ([^)]+)\)", rest)
        symbol = rest.split("  (in ")[0].strip()
        location = re.search(r"\]\s+(\S+:\d+)\s*$", rest)
        node = Node(int(match["count"]), symbol, library[1] if library else "?", location[1] if location else "", column)
        while stack[-1].column >= column:
            stack.pop()
        stack[-1].children.append(node)
        stack.append(node)
    return root


def owner(node, sources):
    """`KDCalendar` for the library's own code, `harness` for the benchmark's, else the binary."""
    if node.library == "KDCalendarTests":
        if HARNESS.search(node.symbol) or node.location.startswith("Benchmarks.swift"):
            return "harness"
        return "KDCalendar"
    return node.library


def function_name(symbol):
    name = re.sub(r"^(@objc |specialized |merged |outlined |\$defer )+", "", symbol)
    return re.sub(r"^(closure #\d+ in )+", "closure in ", name)


def profile(path, sources_dir):
    sources = {os.path.basename(p) for p in glob.glob(os.path.join(sources_dir, "*.swift"))}
    main = parse_main_thread(path)
    timed = []

    def find_timed(node):
        if function_name(node.symbol).startswith("BenchmarkRunner.Clock.time"):
            timed.append(node)
            return
        for child in node.children:
            find_timed(child)

    find_timed(main)
    total = sum(n.count for n in timed)
    if not total:
        sys.exit("no samples inside BenchmarkRunner.Clock.time")
    print(f"{path}\n{total} samples of the main thread inside the timed region, of {main.count} on the thread\n")

    self_by_owner, self_by_symbol, inclusive_own, boundary, charged = {}, {}, {}, {}, {}

    def walk(node, own_ancestor, seen, nearest=None):
        own = owner(node, sources)
        if own == "KDCalendar":
            nearest = function_name(node.symbol)
        charge = charged.setdefault(nearest or "(UIKit, no KDCalendar frame above)", [0, 0])
        charge[0 if own == "KDCalendar" else 1] += node.count - sum(c.count for c in node.children)
        self_count = node.count - sum(c.count for c in node.children)
        bucket = own if own in ("KDCalendar", "harness") else (f"{own} (called by KDCalendar)" if own_ancestor
                                                                 else f"{own} (UIKit's own work)")
        self_by_owner[bucket] = self_by_owner.get(bucket, 0) + self_count
        label = f"{function_name(node.symbol)}  [{own}]"
        self_by_symbol[label] = self_by_symbol.get(label, 0) + self_count
        name = function_name(node.symbol)
        if own == "KDCalendar" and name not in seen:
            inclusive_own[name] = inclusive_own.get(name, 0) + node.count
            seen = seen | {name}
        for child in node.children:
            if own == "KDCalendar" and owner(child, sources) not in ("KDCalendar", "harness"):
                edge = f"{name} -> {function_name(child.symbol)} [{child.library}]"
                boundary[edge] = boundary.get(edge, 0) + child.count
            walk(child, own_ancestor or own == "KDCalendar", seen, nearest)

    for node in timed:
        for child in node.children:
            walk(child, False, frozenset())

    def table(title, counts, limit):
        print(title)
        for key, count in sorted(counts.items(), key=lambda item: -item[1])[:limit]:
            print(f"  {100 * count / total:5.1f}%  {key}")
        print()

    groups = {"KDCalendar's own code": "KDCalendar", "system code called by KDCalendar": "called by KDCalendar",
              "UIKit's own work (no KDCalendar frame above it)": "UIKit's own work", "benchmark harness": "harness"}
    print("Self time split:")
    for title, marker in groups.items():
        share = sum(c for key, c in self_by_owner.items() if key == marker or key.endswith(f"({marker})"))
        print(f"  {100 * share / total:5.1f}%  {title}")
    print()
    table("Self time by owner:", self_by_owner, 12)
    print("Time charged to the nearest KDCalendar frame: its own code and the system code it calls, without")
    print("the KDCalendar functions it calls (total, own code, system code):")
    for name, (own_count, system_count) in sorted(charged.items(), key=lambda item: -sum(item[1]))[:15]:
        print(f"  {100 * (own_count + system_count) / total:5.1f}%  ({100 * own_count / total:4.1f}% own, "
              f"{100 * system_count / total:4.1f}% system)  {name}")
    print()
    table("KDCalendar functions, inclusive (each counted once per stack):", inclusive_own, 15)
    table("Calls from KDCalendar code into the system, inclusive:", boundary, 15)
    table("Self time by function:", self_by_symbol, 15)


def main():
    command, args = sys.argv[1], sys.argv[2:]
    {
        "device-type": lambda: device_type(*args),
        "check-flags": lambda: check_flags(*args),
        "strip-checker": lambda: strip_checker(*args),
        "merge": lambda: merge(args[0], args[1], args[2], args[3:]),
        "show": lambda: show(*args),
        "compare": lambda: compare(*args),
        "noise": lambda: noise(*args),
        "profile": lambda: profile(*args),
    }[command]()


if __name__ == "__main__":
    main()
