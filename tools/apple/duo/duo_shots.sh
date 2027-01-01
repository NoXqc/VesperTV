#!/usr/bin/env bash
# Pictures of the app on a simulated iPhone Duo, closed, open and turned
# (.github/workflows/duo-shots.yml, dev-notes/ios.md "iPhone Duo").
#   duo_shots.sh <Runner.app> <out> [seconds]
# The app is built with --dart-define=VESPER_CI_TOUR=true
# --dart-define=VESPER_DUO_SHOTS=true and walks its own screens
# (CiTour._runDuo). It asks for a pose in /tmp/vesper-duo/pose (duo_pose.m
# does it) and for a picture as store_shots.sh explains. A Duo has two
# screens and simctl takes the one it started with, so both are taken:
# NN-<name>-<width>x<height>.png; the one that is off is dropped.
set -u
app="${1:?Runner.app}"
out="${2:?output folder}"
limit="${3:-1500}"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out"
[ -d "$app" ] || { echo "No app at $app"; exit 1; }
bundle="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")"
echo "App built with $(/usr/libexec/PlistBuddy -c 'Print DTSDKName' "$app/Info.plist"), $(xcodebuild -version | tr '\n' ' ')"

# The phone itself: the newest iOS that has one.
udid="$(xcrun simctl list devices available -j | jq -r \
  '[.devices | to_entries | sort_by(.key) | reverse[] | .value[] | select(.name == "iPhone Duo")] | first | .udid // empty')"
if [ -z "$udid" ]; then
  type="$(xcrun simctl list devicetypes -j | jq -r '[.devicetypes[] | select(.name == "iPhone Duo")] | first | .identifier // empty')"
  for m in 3 2 1; do
    [ -n "$udid" ] || udid="$(xcrun simctl create "Vesper Duo" "$type" "com.apple.CoreSimulator.SimRuntime.iOS-27-$m" 2>/dev/null)"
  done
fi
[ -n "$udid" ] || { echo "No iPhone Duo simulator"; xcrun simctl list devicetypes | grep iPhone; xcrun simctl list runtimes; exit 1; }
xcrun simctl list devices | grep -B30 "$udid" | grep -E "^--|$udid" | tail -2
echo "iPhone Duo: $udid"
xcrun simctl boot "$udid" 2>/dev/null || true
xcrun simctl bootstatus "$udid" -b > /dev/null
{ xcrun simctl help; xcrun simctl help ui; xcrun simctl help io; } > "$out/simctl-help.txt" 2>&1
xcrun simctl io "$udid" enumerate > "$out/displays.txt" 2>&1

# "<uuid> <width> <height>" for each of its own screens, the outer one first.
displays() {
  xcrun simctl io "$udid" enumerate 2>/dev/null | python3 -I -c '
import re, sys
found = []
for port in re.split(r"\n(?=Port:)", sys.stdin.read()):
    uuid = re.search(r"UUID: ([0-9A-Fa-f-]{36})", port)
    w, h = (re.search(r"Default %s: (\d+)" % d, port) for d in ("width", "height"))
    if uuid and w and h and int(w[1]) and "Display class: 0" in port:
        found.append((int(w[1]) * int(h[1]), uuid[1], w[1], h[1]))
for _, uuid, w, h in sorted(found): print(uuid, w, h)'
}
displays | tee "$out/screens.txt"

# The program that opens, closes and turns it, inside the simulator.
rm -rf /tmp/vesper-duo && mkdir -p /tmp/vesper-duo && chmod 777 /tmp/vesper-duo
tool="$(mktemp -d)/duo_pose"
xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=18.0 \
  -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  -fobjc-arc -framework Foundation -Wl,-adhoc_codesign -o "$tool" "$here/duo_pose.m" || exit 1
xcrun simctl spawn "$udid" "$tool" > "$out/duopose.log" 2>&1 &
posepid=$!
for _ in $(seq 1 30); do [ -f /tmp/vesper-duo/ready ] && break; sleep 1; done
[ -f /tmp/vesper-duo/ready ] || { echo "::error::duo_pose didn't start"; cat "$out/duopose.log"; exit 1; }

xcrun simctl install "$udid" "$app" || exit 1
log="$out/oslog.log"
: > "$log"
xcrun simctl spawn "$udid" log stream --style compact --predicate 'process == "Runner"' > "$log" 2>&1 &
logpid=$!
sleep 2
xcrun simctl launch --terminate-running-process "$udid" "$bundle"

n=0
want=""
start=$SECONDS
last=$SECONDS
shoot() {
  local uuid w h file jobs=""
  # Both screens at once: one after the other took 6 s, and the player's bars
  # go after 4.
  while read -r uuid w h; do
    xcrun simctl io "$udid" screenshot --type=png --display="$uuid" \
      "$out/$1-${w}x${h}.png" < /dev/null > /dev/null 2>&1 &
    jobs="$jobs $!"
  done < "$out/screens.txt"
  [ -z "$jobs" ] || wait $jobs
  while read -r uuid w h; do
    file="$out/$1-${w}x${h}.png"
    # Off = one flat black picture: 54 KB (outer), 106 KB (inner).
    [ -f "$file" ] && [ "$(stat -f %z "$file")" -lt 110000 ] && rm -f "$file"
  done < "$out/screens.txt"
  [ -s "$out/screens.txt" ] || xcrun simctl io "$udid" screenshot --type=png "$out/$1.png" > /dev/null 2>&1
}
while [ $((SECONDS - start)) -lt "$limit" ]; do
  [ -n "$want" ] || want="$(grep -o 'VesperTour: hand-over /.*' "$log" | head -1 | sed 's/^VesperTour: hand-over //')"
  if [ -n "$want" ] && [ -s "$want" ]; then
    next="$(tr -cd 'A-Za-z0-9_-' < "$want")"
    n=$((n + 1))
    shoot "$(printf %02d $n)-$next"
    rm -f "$want"
    echo "$next at $((SECONDS - start)) s"
    last=$SECONDS
    continue
  fi
  grep -q 'VesperTour: done' "$log" && break
  if [ $((SECONDS - last)) -ge 60 ]; then
    shoot "wait-$((SECONDS - start))s"
    last=$SECONDS
  fi
  sleep 0.2
done
touch /tmp/vesper-duo/stop
kill "$logpid" 2>/dev/null || true
grep -h "VesperTour:\|flutter:" "$log" > "$out/flutter.log" || true
grep -h "VesperTour: size" "$log" | sed 's/.*VesperTour: //' | tee "$out/sizes.txt"
rm -f "$log"
for _ in $(seq 1 30); do kill -0 "$posepid" 2>/dev/null || break; sleep 1; done
kill "$posepid" 2>/dev/null || true
sort "$out/duopose.log" | uniq -c
xcrun simctl shutdown "$udid" || true
echo "$n pictures"
[ "$n" -gt 0 ]
