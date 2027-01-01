#!/usr/bin/env bash
# App Store pictures from a simulated iPhone / iPad / Apple TV
# (.github/workflows/store-shots.yml). The app is built with
#   --dart-define=VESPER_CI_TOUR=true --dart-define=VESPER_STORE_SHOTS=true
# and walks its own screens with the demo playlist (CiTour._runStore in
# lib/services/ci_tour.dart). For each picture it writes the name into a file,
# says where in the log ("VesperTour: hand-over <file>") and waits until this
# script took it and removed the file: <out>/NN-<name>.png. Without that file
# the "VesperTour: shot <name>" lines are followed instead (a little late).
#   store_shots.sh <Runner.app> <iOS|tvOS> "<device names, first found>" <out> [seconds]
# Device names are separated by "|", e.g. "iPhone 17 Pro|iPhone 16 Pro".
set -u
app="${1:?Runner.app}"
os="${2:?iOS or tvOS}"
names="${3:?device names}"
out="${4:?output folder}"
limit="${5:-480}"
mkdir -p "$out"
[ -d "$app" ] || { echo "No app at $app"; exit 1; }
bundle="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$app/Info.plist")"

runtime="$(xcrun simctl list runtimes -j | jq -r --arg os "$os" \
  '[.runtimes[] | select(.platform == $os and .isAvailable)] | last | .identifier // empty')"
[ -n "$runtime" ] || { echo "No $os simulator runtime"; xcrun simctl list runtimes; exit 1; }
type=""
IFS='|' read -ra wanted <<< "$names"
for name in "${wanted[@]}"; do
  type="$(xcrun simctl list devicetypes -j | jq -r --arg n "$name" \
    '[.devicetypes[] | select(.name | startswith($n))] | first | .identifier // empty')"
  [ -n "$type" ] || continue
  udid="$(xcrun simctl create "Store $name" "$type" "$runtime" 2>/dev/null)" && break
  type=""
done
[ -n "$type" ] || { echo "None of: $names"; xcrun simctl list devicetypes; exit 1; }
echo "Device: $name ($type, $runtime)"

xcrun simctl boot "$udid"
xcrun simctl bootstatus "$udid" -b > /dev/null
# A tidy status bar, on the real time: the app's clock and its guide show it
# too. Apple TV has none.
status_bar() {
  [ "$os" = iOS ] || return 0
  xcrun simctl status_bar "$udid" override \
    --time "$(date -u +%Y-%m-%dT%H:%M:%S.000Z)" \
    --dataNetwork wifi --wifiMode active --wifiBars 3 --cellularMode active \
    --cellularBars 4 --batteryState discharging --batteryLevel 100
}
status_bar
# An iPad lies on its side when the Simulator lets us turn it; else it stands,
# and the app fills it either way.
case "$name" in iPad*)
  open -a Simulator --args -CurrentDeviceUDID "$udid"
  sleep 12
  osascript -e 'tell application "Simulator" to activate' -e 'delay 1' \
    -e 'tell application "System Events" to tell process "Simulator" to click menu item "Rotate Left" of menu "Device" of menu bar 1' \
    > /dev/null && echo "iPad turned on its side" || echo "iPad stays upright"
  sleep 3 ;;
esac
xcrun simctl install "$udid" "$app" || exit 1

want=""
log="$out/oslog.log"
: > "$log"
xcrun simctl spawn "$udid" log stream --style compact \
  --predicate 'process == "Runner"' > "$log" 2>&1 &
logpid=$!
sleep 2
xcrun simctl launch --terminate-running-process \
  --stdout="$PWD/$out/stdout.log" --stderr="$PWD/$out/stderr.log" "$udid" "$bundle"

n=0
start=$SECONDS
last=$SECONDS
while [ $((SECONDS - start)) -lt "$limit" ]; do
  [ -n "$want" ] || want="$(grep -o 'VesperTour: hand-over /.*' "$log" | head -1 | sed 's/^VesperTour: hand-over //')"
  next=""
  if [ -n "$want" ]; then
    [ -s "$want" ] && next="$(tr -cd 'A-Za-z0-9_-' < "$want")"
  else
    next="$(grep -o 'VesperTour: shot [A-Za-z0-9_-]*' "$log" | sed -n "$((n + 1))p" | awk '{print $3}')"
  fi
  if [ -n "$next" ]; then
    n=$((n + 1))
    file="$out/$(printf %02d $n)-$next.png"
    status_bar
    xcrun simctl io "$udid" screenshot --type=png "$file" > /dev/null 2>&1
    [ -z "$want" ] || rm -f "$want"
    echo "$next at $((SECONDS - start)) s: $(sips -g pixelWidth -g pixelHeight "$file" 2>/dev/null | awk '/pixel/{printf "%s ", $2}')"
    last=$SECONDS
    continue
  fi
  grep -q 'VesperTour: done' "$log" && break
  # Stuck: a picture shows where.
  if [ $((SECONDS - last)) -ge 60 ]; then
    xcrun simctl io "$udid" screenshot "$out/wait-$((SECONDS - start))s.png" > /dev/null 2>&1
    last=$SECONDS
  fi
  sleep 0.2
done
kill "$logpid" 2>/dev/null || true
grep -h "VesperTour:\|flutter:" "$log" > "$out/flutter.log" || true
rm -f "$log"
xcrun simctl shutdown "$udid" || true
echo "$n pictures"
[ "$n" -gt 0 ]
