#!/usr/bin/env bash
# Copyright (C) 2026 VesperTV contributors
# SPDX-License-Identifier: GPL-3.0-only
#
# The App Store word check (check_binary.py) on what an iPhone / Apple TV
# build holds, without a Mac. The local check compiles for Android, where
# Platform.isIOS is a constant false: the compiler then drops Apple's own
# paths (V-Musik fed by a V-Musik server, MusicPlayer.serverOnly) and the
# check never reads them. This forces serverOnly on for the build, and the
# device test of the payment code (AppPurchase.required), and puts the files
# back afterwards, whatever happens. dev-notes/apple-platforms.md.
#
# Usage (Git Bash, from anywhere): tools/appstore/check_apple_path.sh
#   VESPER_PAYWALL=true  the build with the subscription in it. With SHOW=1
#                        too, its payment code is listed: proof that the
#                        check would see it in a free build.
set -u
cd "$(dirname "$0")/../.." || exit 2
F=lib/services/music/music_player.dart
P=lib/services/app_purchase.dart
B=$(mktemp)
BP=$(mktemp)
cp "$F" "$B"
cp "$P" "$BP"
restore() { cp "$B" "$F"; cp "$BP" "$P"; rm -f "$B" "$BP"; }
trap restore EXIT INT TERM
python -I - "$F" "$P" <<'PY' || exit 2
import re, sys
p = sys.argv[2]
t = open(p, encoding='utf-8', newline='').read()
if t.count('(isAppleTv || isIosTarget)') != 1:
    sys.exit('AppPurchase.required not found: update this script')
open(p, 'w', encoding='utf-8', newline='').write(
    t.replace('(isAppleTv || isIosTarget)', 'true'))
p = sys.argv[1]
t = open(p, encoding='utf-8').read()
t2, n = re.subn(r"static bool get serverOnly =>\s*!supported && Platform\.isIOS;",
                "static bool get serverOnly => !supported;", t)
if n != 1:
    sys.exit('serverOnly not found: update this script')
open(p, 'w', encoding='utf-8', newline='').write(t2)
PY
rm -rf build/aot_check
# One --dart-define each, in base64 (how `flutter assemble` takes them):
# -dDartDefines=a,b is cut at the comma and b is lost.
DEFINES=("--dart-define=$(printf 'VESPER_APPSTORE=true' | base64)")
[ "${VESPER_PAYWALL:-}" = "true" ] && DEFINES+=("--dart-define=$(printf 'VESPER_PAYWALL=true' | base64)")
flutter assemble --no-version-check -dTargetPlatform=android-arm64 \
  -dBuildMode=release -dTreeShakeIcons=false \
  "${DEFINES[@]}" \
  --output=build/aot_check android_aot_bundle_release_android-arm64 || exit 2
restore
trap - EXIT INT TERM
[ -n "${SHOW:-}" ] && unset VESPER_PAYWALL
python -I tools/appstore/check_binary.py build/aot_check/arm64-v8a/app.so
status=$?
# Hosts V-Musik's sign-in and sound use: not words check_binary reads.
python -I - <<'PY'
import sys
data = open('build/aot_check/arm64-v8a/app.so', 'rb').read()
if data.count(b'x-emby-token') == 0:
    print('warning: the Apple V-Musik path is not in this build (check the script)')
found = 0
for word in [b'accounts.google.com', b'googlevideo', b'WEB_REMIX']:
    if data.count(word):
        found = 1
        print(f'found {word.decode()} x{data.count(word)}')
sys.exit(found)
PY
[ $? -eq 0 ] || status=1
exit $status
