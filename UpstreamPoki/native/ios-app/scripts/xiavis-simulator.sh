#!/usr/bin/env bash
set -euo pipefail

# Run from UpstreamPoki, on a Mac with Xcode selected.
runtime_and_type=$(xcrun simctl list --json | python3 -c '
import json, sys
data = json.load(sys.stdin)
duo = next((device["identifier"] for device in data["devicetypes"] if device["name"] == "iPhone Duo"), "")
ios = [runtime for runtime in data["runtimes"]
       if runtime.get("isAvailable") and runtime["identifier"].startswith("com.apple.CoreSimulator.SimRuntime.iOS-")
       and tuple(map(int, runtime["version"].split(".")[:2])) >= (27, 1)]
if duo and ios:
    def version(runtime):
        return tuple(map(int, runtime["version"].split(".")))
    for runtime in sorted(ios, key=version, reverse=True):
        supported = runtime.get("supportedDeviceTypes", [])
        if not supported or any(device["identifier"] == duo for device in supported):
            print(runtime["identifier"], duo)
            break
')
if [[ -z "$runtime_and_type" ]]; then
  echo "::warning::This runner has no available iPhone Duo simulator runtime."
  if [[ "${XIAVIS_SIM_ONLY:-false}" == true ]]; then exit 1; fi
  printf 'Duo simulator: NOT RUN (no compatible runtime)\n' >> "$RUNNER_TEMP/xia-senses-artifacts/BUILD.txt"
  exit 0
fi
read -r runtime device_type <<< "$runtime_and_type"

rustup target add --toolchain stable aarch64-apple-ios-sim
if [[ ! -s native/launcher/target/aarch64-apple-ios-sim/release/libpoki_launcher.a ]]; then
  native/launcher/fetch-idevice.sh
  cargo +stable build --release --locked --target aarch64-apple-ios-sim --manifest-path native/launcher/Cargo.toml
fi
native/codex-voice/build.sh build aarch64-apple-ios-sim
printf 'libraries=true\n' >> "$GITHUB_OUTPUT"

# Compile only xiavis's focused suites. Other legacy Poki tests still target upstream-only services.
python3 - <<'PYCODE'
from pathlib import Path

project = Path("native/ios-app/project-base.yml")
text = project.read_text(encoding="utf-8")
sources = {
    "sources: [PokiTests]": (
        "sources: [PokiTests/ProbeTests.swift, PokiTests/LoopbackMonitorTests.swift, "
        "PokiTests/XiaTravelTests.swift, PokiTests/XiaInvitationTests.swift, "
        "PokiTests/XiaOriginalAccessTests.swift, "
        "PokiTests/XiaHistoryIntegrationTests.swift, "
        "PokiTests/HistoryTunnelWaitTests.swift, "
        "PokiTests/HistoryAppNameLookupTests.swift, "
        "PokiTests/IsolatedTestStorage.swift, PokiTests/XiaRelayStatusTests.swift]"
    ),
    "sources: [PokiUITests]": "sources: [PokiUITests/XiavisTodayNavigationUITests.swift, PokiUITests/XiaTodayDetailsUITests.swift]",
}
for old, new in sources.items():
    if text.count(old) != 1:
        raise SystemExit("Could not select xiavis's focused test sources: " + old)
    text = text.replace(old, new)
project.write_text(text, encoding="utf-8")
PYCODE
xcodegen generate --spec native/ios-app/project-external.yml

device=$(xcrun simctl create "xiavis smoke test" "$device_type" "$runtime")
cleanup() {
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device" >/dev/null 2>&1 || true
}
trap cleanup EXIT
xcrun simctl boot "$device"
xcrun simctl bootstatus "$device" -b
build_dir="$RUNNER_TEMP/xiavis-simulator-build"
xcodebuild -quiet build \
  -project native/ios-app/PokiExternal.xcodeproj -scheme Poki -configuration Debug \
  -destination "id=$device" -derivedDataPath "$build_dir" \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  POKI_BUNDLE_ID="$XIA_BUNDLE_ID" POKI_APP_GROUP="$XIA_APP_GROUP"
app="$build_dir/Build/Products/Debug-iphonesimulator/Poki.app"
xcrun simctl install "$device" "$app"
xcrun simctl launch --terminate-running-process "$device" "$XIA_BUNDLE_ID"
xcrun simctl io "$device" screenshot --display=1 "$RUNNER_TEMP/xiavis-duo.png"
xcrun simctl spawn "$device" launchctl list | grep -F -- "$XIA_BUNDLE_ID" >/dev/null
printf 'screen=true\n' >> "$GITHUB_OUTPUT"

xcrun simctl terminate "$device" "$XIA_BUNDLE_ID"
xcodebuild test \
  -project native/ios-app/PokiExternal.xcodeproj -scheme Poki -configuration Debug \
  -destination "id=$device" -derivedDataPath "$build_dir" \
  -parallel-testing-enabled NO \
  -only-testing:PokiTests/ProbeTests -only-testing:PokiTests/LoopbackMonitorTests -only-testing:PokiTests/XiaTravelTests \
  -only-testing:PokiTests/XiaInvitationTests -only-testing:PokiTests/XiaRelayStatusTests \
  -only-testing:PokiTests/XiaOriginalAccessTests \
  -only-testing:PokiTests/XiaHistoryIntegrationTests \
  -only-testing:PokiTests/HistoryTunnelWaitTests \
  -only-testing:PokiTests/HistoryAppNameLookupTests \
  -only-testing:PokiUITests/XiavisTodayNavigationUITests -only-testing:PokiUITests/XiaTodayDetailsUITests \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  POKI_BUNDLE_ID="$XIA_BUNDLE_ID" POKI_APP_GROUP="$XIA_APP_GROUP"
