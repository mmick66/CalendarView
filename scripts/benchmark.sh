#!/bin/bash
# Times KDCalendar on the paths a user waits on, in an optimised build, on the smallest iPhone and
# the largest iPad simulator, and compares runs. The workloads are Tests/KDCalendarTests/Benchmarks.swift,
# which the normal test run skips.
#
#   scripts/benchmark.sh run <label>      build, run every workload on both devices, write
#                                         .build/benchmarks/<label>.json and print the table
#   scripts/benchmark.sh build <folder>   build only, and keep a copy of the build in <folder>, for
#                                         `BENCHMARK_PRODUCTS=<folder> run` to time without building
#   scripts/benchmark.sh show <label>     print a run's table again
#   scripts/benchmark.sh compare <a> <b>  compare two sides, each 3+ runs pooled as a1,a2,a3; alternate
#                                         the sides' runs (A, B, A, B...) so drift favours neither
#   scripts/benchmark.sh noise <a1,a2,...> the run-to-run spread of each workload over some runs
#   scripts/benchmark.sh profile <workload>[,<workload>...] [phone|pad] [seconds]
#                                         run each workload in a loop under `sample` and rank where
#                                         its time goes (not a timing: the profiler slows it down)
#
# BENCHMARK_FILTER=<text> runs only the workloads whose names contain it; BENCHMARK_DEVICES="phone"
# runs on one device; BENCHMARK_MIN_IDLE=<percent> sets how idle the CPU must be before timing (75).
# BENCHMARK_PRODUCTS=<folder> makes `run` time the build kept there instead of building, so that two
# versions of the code can be timed in turn without rebuilding.
#
# The build is Release with ENABLE_TESTABILITY=YES (the tests use @testable import), checked below.
# The Main Thread Checker that xcodebuild injects into test runs is taken out, as it wraps every
# UIKit call. Each device gets its own simulator named after this checkout, booted only while it
# runs. The simulators are left in place for the next run.
set -euo pipefail

command="${1:-}"
root="$(git rev-parse --show-toplevel)"
cd "$root"
helper=(python3 "$root/scripts/benchmark.py")
out="$root/.build/benchmarks"
derived_data="$root/.build/benchmark-DerivedData"
mkdir -p "$out/raw" "$out/profile"

usage() {
    sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'
    exit 2
}

# Prints the udid of this checkout's simulator for `family` (phone or pad), creating it on first use.
simulator() {
    local family="$1" name="KDCalendar bench $1 $(basename "$root")"
    local udid
    udid="$(xcrun simctl list devices -j | python3 -c '
import json, sys
for devices in json.load(sys.stdin)["devices"].values():
    for device in devices:
        if device["name"] == sys.argv[1] and device.get("isAvailable", True):
            print(device["udid"]); sys.exit()
' "$name")"
    if [ -z "$udid" ]; then
        read -r type runtime < <("${helper[@]}" device-type "$family")
        udid="$(xcrun simctl create "$name" "$type" "$runtime")"
    fi
    echo "$udid"
}

# Builds the tests optimised and writes an xctestrun without the Main Thread Checker.
build() {
    echo "Building the tests: Release, ENABLE_TESTABILITY=YES"
    local destination="id=$(simulator phone)"
    if ! xcodebuild build-for-testing -scheme KDCalendar-Package -configuration Release ENABLE_TESTABILITY=YES \
        -destination "$destination" -derivedDataPath "$derived_data" >"$out/build.log" 2>&1; then
        tail -30 "$out/build.log"
        exit 1
    fi
    "${helper[@]}" check-flags "$out/build.log" "$derived_data/benchmark-flags.json" | tee "$out/configuration.txt"
    "${helper[@]}" strip-checker "$derived_data/Build/Products"
    cp "$out/configuration.txt" "$derived_data/configuration.txt"
}

# Boots the simulator and waits until the Mac is quiet: booting, shutting down and other apps can
# keep several cores busy for minutes. Waits for BENCHMARK_MIN_IDLE percent of the CPU (75 by
# default) to be idle over two seconds, at most five minutes, and prints what it found.
boot_and_settle() {
    local udid="$1" limit="${BENCHMARK_MIN_IDLE:-75}" started=$SECONDS idle
    xcrun simctl boot "$udid" 2>/dev/null || true
    xcrun simctl bootstatus "$udid" -b >/dev/null
    # The limit is in seconds of the clock: on a loaded Mac one reading of `top` can take minutes.
    while :; do
        idle="$(top -l 2 -s 2 -n 0 | awk '/CPU usage/ {idle = $7} END {sub("%", "", idle); print idle}')"
        if [ "${idle%.*}" -ge "$limit" ] || [ $((SECONDS - started)) -ge 300 ]; then
            break
        fi
        sleep 5
    done
    echo "CPU ${idle}% idle, load average $(load), after waiting $((SECONDS - started)) s"
}

# Runs the benchmark suite on a booted simulator with the given TEST_RUNNER_ variables.
run_suite() {
    local udid="$1" status=0 result
    shift
    result="$(mktemp -d)/result.xcresult"
    env "$@" TEST_RUNNER_KDCALENDAR_BENCHMARK=1 xcodebuild test-without-building \
        -xctestrun "$derived_data/Build/Products/benchmark.xctestrun" -destination "id=$udid" \
        -resultBundlePath "$result" -only-testing:KDCalendarTests/BenchmarkTests || status=$?
    rm -rf "$(dirname "$result")"
    return $status
}

load() {
    sysctl -n vm.loadavg | awk '{print $2}'
}

case "$command" in
run)
    label="${2:-}"
    [ -n "$label" ] || usage
    echo "Machine: $(sysctl -n hw.model), $(sysctl -n hw.ncpu) cores, load average $(load) before the run"
    started=$(date +%s)
    if [ -n "${BENCHMARK_PRODUCTS:-}" ]; then
        derived_data="$(cd "$BENCHMARK_PRODUCTS" && pwd)"
        { cat "$derived_data/configuration.txt" && echo "Products built earlier, kept in $derived_data"; } \
            | tee "$out/configuration.txt"
    else
        build
    fi
    devices=(${BENCHMARK_DEVICES:-phone pad})
    : >"$out/conditions.txt"
    for family in "${devices[@]}"; do
        udid="$(simulator "$family")"
        conditions="$(boot_and_settle "$udid")"
        echo "Running on the $family simulator ($udid): $conditions" | tee -a "$out/conditions.txt"
        rm -f "$out/raw/$label.$family.json"
        if ! run_suite "$udid" TEST_RUNNER_KDCALENDAR_BENCHMARK_OUTPUT="$out/raw/$label.$family.json" \
            TEST_RUNNER_KDCALENDAR_BENCHMARK_FILTER="${BENCHMARK_FILTER:-}" >"$out/raw/$label.$family.log" 2>&1; then
            grep -E "✘|error:" "$out/raw/$label.$family.log" | tail -10 || true
            [ -f "$out/raw/$label.$family.json" ] || exit 1
        fi
        echo "  load average $(load) at the end" >>"$out/conditions.txt"
        xcrun simctl shutdown "$udid" 2>/dev/null || true
    done
    cat "$out/configuration.txt" "$out/conditions.txt" >"$out/raw/$label.build.txt"
    "${helper[@]}" merge "$out/$label.json" "$label" "$out/raw/$label.build.txt" \
        $(for family in "${devices[@]}"; do echo "$out/raw/$label.$family.json"; done)
    "${helper[@]}" show "$out/$label.json"
    echo "Wrote $out/$label.json in $(($(date +%s) - started)) s"
    ;;
build)
    [ -n "${2:-}" ] || usage
    build
    rm -rf "$2"
    mkdir -p "$(dirname "$2")"
    # A copy-on-write clone of the build folder, which takes no time or space on APFS.
    cp -cR "$derived_data" "$2"
    echo "Kept the build in $2"
    ;;
show)
    [ -n "${2:-}" ] || usage
    "${helper[@]}" show "$out/$2.json"
    ;;
compare)
    [ -n "${2:-}" ] && [ -n "${3:-}" ] || usage
    "${helper[@]}" compare "$out" "$2" "$3"
    ;;
noise)
    [ -n "${2:-}" ] || usage
    "${helper[@]}" noise "$out" "$2"
    ;;
profile)
    workloads="${2:-}"
    family="${3:-phone}"
    seconds="${4:-10}"
    [ -n "$workloads" ] || usage
    build
    udid="$(simulator "$family")"
    boot_and_settle "$udid"
    for workload in ${workloads//,/ }; do
        base="$out/profile/$workload.$family"
        rm -f "$base.json.pid"
        # The workload runs a few seconds longer than the sampling, which starts once it is warm.
        run_suite "$udid" TEST_RUNNER_KDCALENDAR_BENCHMARK_OUTPUT="$base.json" \
            TEST_RUNNER_KDCALENDAR_BENCHMARK_PROFILE="$workload" \
            TEST_RUNNER_KDCALENDAR_BENCHMARK_PROFILE_SECONDS=$((seconds + 4)) >"$base.log" 2>&1 &
        suite=$!
        for _ in $(seq 1 300); do
            [ -s "$base.json.pid" ] && break
            sleep 1
        done
        [ -s "$base.json.pid" ] || {
            echo "$workload did not start; see $base.log"
            exit 1
        }
        sleep 1
        sample "$(cat "$base.json.pid")" "$seconds" 1 -file "$base.sample.txt" >/dev/null
        wait $suite || true
        "${helper[@]}" profile "$base.sample.txt" "$root/Sources/KDCalendar" | tee "$base.profile.txt" || true
    done
    xcrun simctl shutdown "$udid" 2>/dev/null || true
    ;;
*)
    usage
    ;;
esac
