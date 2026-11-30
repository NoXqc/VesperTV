#!/bin/bash
# DIAGNOSTIC (claude/ios-build-fix): stands in for xcrun on PATH while
# `flutter build ios` runs, so the xcodebuild Flutter starts keeps its full
# output and result bundle (Flutter's plain run hides both). Everything else
# goes straight to the real xcrun.
log="$GITHUB_WORKSPACE/xcodebuild-raw.log"
if [ "$1" = "xcodebuild" ] && [[ " $* " == *" -resultBundlePath "* ]]; then
  echo "=== xcodebuild $*" >> "$log"
  /usr/bin/xcrun "$@" >> "$log" 2>&1
  code=$?
  args=("$@")
  for i in "${!args[@]}"; do
    if [ "${args[$i]}" = "-resultBundlePath" ]; then
      rm -rf "$RUNNER_TEMP/flutter.xcresult"
      cp -R "${args[$((i + 1))]}" "$RUNNER_TEMP/flutter.xcresult" 2>/dev/null
    fi
  done
  echo "=== xcodebuild exit $code" >> "$log"
  # Flutter reads the output: give it back.
  cat "$log"
  exit $code
fi
exec /usr/bin/xcrun "$@"
