#!/usr/bin/env python3
"""The vendored supreme_overlay must match run-solo 588cce23 byte for byte.

overlay_manifest.txt holds run-solo's git blob ids. The one allowed edit: the
pubspec SDK floor, because this app is pinned to an older Flutter.
"""
import hashlib
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
# The only permitted difference, exactly one line of one file:
PUBSPEC = 'packages/supreme_overlay/pubspec.yaml'
UPSTREAM_LINE = b'  sdk: ^3.13.0\n'
OUR_LINE = b'  sdk: ^3.11.4\n'


def blob(data):
    return hashlib.sha1(b'blob %d\0' % len(data) + data).hexdigest()


def main():
    want = dict(reversed(line.split(maxsplit=1)) for line in
                (ROOT / 'tool/ci/overlay_manifest.txt').read_text().splitlines())
    bad = []
    for path, sha in want.items():
        f = ROOT / path
        data = f.read_bytes() if f.is_file() else b''
        if path == PUBSPEC and data.count(OUR_LINE) == 1:
            data = data.replace(OUR_LINE, UPSTREAM_LINE)
        if blob(data) != sha:
            bad.append(path)
    extra = [str(f.relative_to(ROOT)) for f in (ROOT / 'packages/supreme_overlay/lib').rglob('*')
             if f.is_file() and str(f.relative_to(ROOT)) not in want]
    for path in bad + extra:
        print(f'::error::differs from run-solo 588cce23: {path}')
    print(f'{len(want)} files checked, {len(bad) + len(extra)} differ')
    return 1 if bad or extra else 0


if __name__ == '__main__':
    sys.exit(main())
