#!/usr/bin/env bash
# Run one duration-balanced slice of the test suite: test_shard.sh <index> <total>.
#
# Every *_test.dart under test/ belongs to exactly one slice, assigned by
# longest-processing-time-first (LPT) bin packing using recorded timings in
# .github/scripts/test_timings.json (unlisted/new files default to 4 s and are
# still deterministically assigned by sorted path).
#
# Inside a slice the files still run one at a time (--concurrency=1): the suite
# uses sqflite_common_ffi against real database files and parallel workers on
# ONE machine race on them. Separate CI jobs are separate machines.
set -euo pipefail

index="$1"
total="$2"

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
timings_file="$script_dir/test_timings.json"

# Listed into a variable first, so a failed `find` or `sort` fails the slice
# (set -e, pipefail). Feeding the loop straight from the pipeline would let a
# half-read test tree pass with some of its files never run.
all="$(find test -name '*_test.dart' | LC_ALL=C sort)"

read -r -d '' PY_BINPACK <<'PY' || true
import json, os, sys

index = int(sys.argv[1])
total = int(sys.argv[2])
timings_path = sys.argv[3]

if not (0 <= index < total):
    raise SystemExit(f"invalid shard index {index} for total {total}")

all_files = [line.strip() for line in sys.stdin if line.strip()]
if not all_files:
    raise SystemExit("no *_test.dart files found under test/")

timings = {}
if os.path.isfile(timings_path):
    with open(timings_path) as fh:
        timings = json.load(fh)

default_s = 4
# Deterministic LPT: heaviest first, tie-break by path.
weighted = sorted(all_files, key=lambda p: (-float(timings.get(p, default_s)), p))
loads = [0.0] * total
buckets = [[] for _ in range(total)]

for path in weighted:
    # Smallest current load, tie-break by lowest shard index.
    target = min(range(total), key=lambda i: (loads[i], i))
    buckets[target].append(path)
    loads[target] += float(timings.get(path, default_s))

for path in sorted(buckets[index]):
    print(path)
PY

mapfile -t files < <(python3 -c "$PY_BINPACK" "$index" "$total" "$timings_file" <<<"$all")

total_count="$(printf '%s\n' "$all" | sed '/^$/d' | wc -l)"
if [ "${#files[@]}" -eq 0 ]; then
  echo "slice $index of $total holds no test files" >&2
  exit 1
fi

echo "slice $index of $total: ${#files[@]} of $total_count test files"
if [ "${TEST_SHARD_LIST_ONLY:-}" = 1 ]; then
  printf '%s\n' "${files[@]}"
  exit 0
fi
flutter test --concurrency=1 --reporter=expanded --dart-define=HS_CLOUD_FEATURES=true "${files[@]}"
