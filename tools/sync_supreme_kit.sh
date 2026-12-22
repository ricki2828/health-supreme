#!/usr/bin/env bash
# Copies packages/supreme_kit from a run-solo checkout, its source. Change the kit there, then
# run this; never edit the copy. SOURCE_SHA records the commit that was copied.
# One line differs from the source: the Dart floor, because Health builds on an older Flutter
# (FLUTTER_VERSION in .github/workflows/ci.yml) than Run does.
# Usage: tools/sync_supreme_kit.sh <run-solo checkout>
set -euo pipefail
src="${1:?usage: tools/sync_supreme_kit.sh <run-solo checkout>}"
top="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
kit=packages/supreme_kit
[ -f "$src/$kit/pubspec.yaml" ] || { echo "no $kit in $src" >&2; exit 1; }
# Only a committed kit: SOURCE_SHA must name exactly these files.
dirty="$(git -C "$src" status --porcelain -- "$kit")"
[ -z "$dirty" ] || { echo "uncommitted kit files in $src:" >&2; echo "$dirty" >&2; exit 1; }
rsync -a --delete --exclude .dart_tool --exclude build --exclude __pycache__ --exclude SOURCE_SHA \
  "$src/$kit/" "$top/$kit/"
git -C "$src" log -1 --format=%H -- "$kit" > "$top/$kit/SOURCE_SHA"
sed -i -E 's/^  sdk: \^3\.[0-9]+\.[0-9]+$/  sdk: ^3.11.4/' "$top/$kit/pubspec.yaml"
grep -qx '  sdk: ^3.11.4' "$top/$kit/pubspec.yaml" || { echo "Dart floor not set in $kit/pubspec.yaml" >&2; exit 1; }
echo "supreme_kit <- $(cat "$top/$kit/SOURCE_SHA")"
