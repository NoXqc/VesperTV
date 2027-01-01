#!/usr/bin/env bash
# Does duo_pose.m fold and turn a simulated iPhone Duo? The home screen in each
# pose, both screens, on every iOS that has the phone:  duo_probe.sh <out>
set -u
out="${1:?output folder}"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$out"
tool="$(mktemp -d)/duo_pose"
xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=18.0 \
  -isysroot "$(xcrun --sdk iphonesimulator --show-sdk-path)" \
  -fobjc-arc -framework Foundation -Wl,-adhoc_codesign -o "$tool" "$here/duo_pose.m" || exit 1
xcrun simctl list devices available -j | jq -r '.devices | to_entries[] | .key as $os | .value[]
  | select(.name == "iPhone Duo") | "\($os | sub(".*iOS-"; "")) \(.udid)"' | tee "$out/phones.txt"
while read -r os udid; do
  echo "== iOS $os"
  xcrun simctl boot "$udid" < /dev/null; xcrun simctl bootstatus "$udid" -b < /dev/null > /dev/null
  rm -rf /tmp/vesper-duo && mkdir -p /tmp/vesper-duo && chmod 777 /tmp/vesper-duo
  xcrun simctl spawn "$udid" "$tool" < /dev/null > "$out/$os-duopose.log" 2>&1 &
  for _ in $(seq 1 30); do [ -f /tmp/vesper-duo/ready ] && break; sleep 1; done
  xcrun simctl launch "$udid" com.apple.Preferences < /dev/null
  sleep 6
  n=0
  for pose in "closed portrait" "open portrait" "open landscape" "half landscape" "closed portrait"; do
    n=$((n + 1))
    echo "$pose" | tr -d '\n' > /tmp/vesper-duo/pose
    for _ in $(seq 1 60); do [ -f /tmp/vesper-duo/pose ] || break; sleep 0.25; done
    sleep 2
    for d in $(xcrun simctl io "$udid" enumerate < /dev/null | python3 -I -c '
import re, sys
for port in re.split(r"\n(?=Port:)", sys.stdin.read()):
    u = re.search(r"UUID: ([0-9A-Fa-f-]{36})", port); w = re.search(r"Default width: (\d+)", port)
    if u and w and "Display class: 0" in port: print(u[1] + ":" + w[1])'); do
      xcrun simctl io "$udid" screenshot --type=png --display="${d%%:*}" "$out/$os-$n-${pose// /-}-${d##*:}.png" < /dev/null > /dev/null 2>&1
    done
  done
  touch /tmp/vesper-duo/stop
  sleep 2
  cat "$out/$os-duopose.log"
  xcrun simctl shutdown "$udid" < /dev/null
done < "$out/phones.txt"
ls -l "$out" | awk '{print $5, $9}'
