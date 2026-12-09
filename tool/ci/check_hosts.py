#!/usr/bin/env python3
"""Fail on any network host that is not in tool/ci/allowed_hosts.txt.

check_hosts.py source            scans lib/ and the Android sources
check_hosts.py apk <file.apk>    scans every entry of the built APK

Run on every build, including after an upstream rebase: a new SDK, uploader or
updater shows up here as a new host. Forbidden entries fail even if allowlisted.
"""
import re
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
URL = re.compile(rb'(?:https?|wss?)://([A-Za-z0-9_-]+(?:\.[A-Za-z0-9_-]+)+)')
DART_URI = re.compile(rb"Uri\.https?\(\s*['\"]([A-Za-z0-9.-]+)")
FORBIDDEN = re.compile(
    r'openstrap\.site|firebase|crashlytics|app-measurement|google-analytics'
    r'|googletagmanager|sentry\.io|bugsnag|mixpanel|amplitude')
# Endpoint and removed-code strings that must not be in the APK in any form.
APK_FORBIDDEN_STRINGS = (
    'api.openai.com', 'auth.openai.com', 'api.anthropic.com',
    'world.openfoodfacts.org', 'discovery.meethue.com',
    '/health/upload', '/app/status', 'reports.openstrap.site', 'FIRMWARE FLASH',
    'firebaselogging', 'com/google/mlkit',
    # Stock Edge's broadcast actions: sharing them would collide at cutover.
    'wtf.openstrap.openstrap_edge.BUZZ_STRAP',
    'wtf.openstrap.openstrap_edge.DOUBLE_TAP',
    'wtf.openstrap.openstrap_edge.SYNC_COMPLETE',
)
# Hits from font name tables (maker and licence URLs, never contacted). Each is
# one exact string in one exact file, so the host stays rejected everywhere else.
FONT_JUNK = (
    # Two neighbouring records run together in the UTF-16 pass.
    ('www.jetbrains.comhttps',
     'packages/gpt_markdown/lib/fonts/JetBrainsMono-Regular.ttf'),
    # Mono label face: licence and maker URLs in the name table, run together.
    ('openfontlicense.orghttps',
     'assets/fonts/JetBrainsMono/JetBrainsMono-Medium.ttf'),
    ('www.jetbrains.comthis',
     'assets/fonts/JetBrainsMono/JetBrainsMono-Medium.ttf'),
    ('schibsted.comhttps',
     'assets/fonts/SchibstedGrotesk/SchibstedGrotesk-Variable.ttf'),
) + tuple(
    ('www.omnibus-type.com',
     f'assets/fonts/SairaExtraCondensed/SairaExtraCondensed-{w}.ttf')
    for w in ('Medium', 'Bold', 'ExtraBold'))


def is_font_junk(host, name):
    return any(host == h and name.endswith(f) for h, f in FONT_JUNK)

FORBIDDEN_DEPS = re.compile(r'^  (firebase_\w+|_flutterfire_internals|sentry\w*|ota_update|mobile_scanner):', re.M)


def hosts_in(data):
    return {h.decode().lower() for rx in (URL, DART_URI) for h in rx.findall(data)}


def main(argv):
    # "# source-only": a cut feature whose code stays in the tree. It must not
    # reach the built APK.
    lines = (ROOT / 'tool/ci/allowed_hosts.txt').read_text().splitlines()
    if argv[1] == 'apk':
        lines = [line for line in lines if 'source-only' not in line]
    allowed = {line.split('#')[0].strip() for line in lines} - {''}
    found = {}
    strings = {}
    if argv[1] == 'apk':
        # Any https:// form of a cut host fails the host check above. These
        # also fail with no scheme (Uri.https and friends). Brand names such as
        # intervals.icu stay in translated screen text, so they are not listed.
        needles = sorted(APK_FORBIDDEN_STRINGS)
        with zipfile.ZipFile(argv[2]) as apk:
            for name in apk.namelist():
                data = apk.read(name)
                for h in hosts_in(data):
                    if not is_font_junk(h, name):
                        found.setdefault(h, name)
                # Dart stores a string with any non-Latin-1 character as
                # UTF-16, at either byte alignment.
                for skew in (0, 1):
                    wide = data[skew:].decode('utf-16-le', 'ignore').encode()
                    for h in hosts_in(wide):
                        if not is_font_junk(h, name):
                            found.setdefault(h, name)
                low = data.lower()
                for n in needles:
                    if n.lower().encode() in low or n.lower().encode('utf-16-le') in low:
                        strings.setdefault(n, name)
    else:
        for base in ('lib', 'android/app/src'):
            for f in (ROOT / base).rglob('*'):
                if f.suffix in {'.dart', '.kt', '.java', '.xml', '.kts'} and 'l10n' not in f.parts:
                    for h in hosts_in(f.read_bytes()):
                        found.setdefault(h, str(f.relative_to(ROOT)))
    if not found:
        print('no hosts found at all: the scan is broken')
        return 1
    bad = {h: w for h, w in found.items() if h not in allowed or FORBIDDEN.search(h)}
    for h, where in sorted(bad.items()):
        print(f'::error::host not allowed: {h} (in {where})')
    for s, where in sorted(strings.items()):
        print(f'::error::cut string present: {s} (in {where})')
    deps = FORBIDDEN_DEPS.findall((ROOT / 'pubspec.lock').read_text()) if argv[1] == 'apk' else []
    for d in deps:
        print(f'::error::forbidden dependency in pubspec.lock: {d}')
    print(f'{len(found)} hosts seen, {len(bad)} rejected')
    return 1 if bad or deps or strings else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
