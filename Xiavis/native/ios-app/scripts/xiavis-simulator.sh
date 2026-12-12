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

# Compile only xiavis's focused suites. Select them once so new tests cannot
# disappear behind a second, stale xcodebuild -only-testing list.
python3 - <<'PYCODE'
import json
from pathlib import Path
import subprocess
import tempfile

project = Path("native/ios-app/project-base.yml")
text = project.read_text(encoding="utf-8")
for target in ("PokiTests", "PokiUITests"):
    directory = project.parent / target
    files = sorted(directory.rglob("Xia*Tests.swift"))
    if not files:
        raise SystemExit(f"No xiavis tests found in {directory}")
    if target == "PokiTests":
        # The composer and local chat tests share the launch, pairing and
        # automation doubles with the upstream AppModel suite. Keep just the
        # shared declarations in this generated project, without adding the
        # independent upstream tests to xiavis's focused run.
        source = (directory / "AppModelTests.swift").read_text(encoding="utf-8")
        support, boundary, _ = source.partition("@MainActor\nfinal class AppModelTests: XCTestCase")
        if not boundary or "XCTestCase" in support or any(
            f"final class {name}:" not in support
            for name in ("FakeLauncher", "FakePairing", "FakeAutomation")
        ):
            raise SystemExit("Review the shared AppModel test fixtures")
        fixtures = project.parent / "GeneratedTestSupport" / "AppModelFixtures.swift"
        fixtures.parent.mkdir(exist_ok=True)
        fixtures.write_text(support, encoding="utf-8")
        files.append(fixtures)
        files.extend(directory / name for name in (
            "ProbeTests.swift", "LoopbackMonitorTests.swift", "HistoryTunnelWaitTests.swift",
            "HistoryAppNameLookupTests.swift", "IsolatedTestStorage.swift",
            "InstalledAppFreshnessTests.swift", "AppIconFallbackTests.swift", "ComposerReturnTests.swift",
        ))
    if not all(path.is_file() for path in files):
        raise SystemExit("Missing a focused test source")
    names = [path.relative_to(project.parent).as_posix() for path in files]
    old = f"sources: [{target}]"
    if text.count(old) != 1:
        raise SystemExit("Could not select xiavis's focused test sources: " + old)
    text = text.replace(old, "sources: " + json.dumps(names))
    print(f"{target}: {', '.join(names)}", flush=True)
# Keep the tracked spec unchanged, also when a build fails.
if text.count("\nname: Poki\n") != 1:
    raise SystemExit("Unexpected xiavis base project")
with tempfile.NamedTemporaryFile(mode="w", suffix=".yml", dir=project.parent) as spec:
    spec.write(text.replace("\nname: Poki\n", "\nname: PokiExternal\n"))
    spec.flush()
    subprocess.run(["xcodegen", "generate", "--spec", spec.name], check=True)
PYCODE

device=""
cleanup() {
  [[ -n "$device" ]] || return 0
  xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  xcrun simctl delete "$device" >/dev/null 2>&1 || true
  device=""
}
trap cleanup EXIT
# bootstatus can exit successfully even after a failed first-boot migration.
# launchd can still respond briefly while the failed device shuts down.
# Have bootstatus start the device itself so it watches the whole boot.
for attempt in 1 2 3; do
  if [[ -z "$device" ]]; then
    device=$(xcrun simctl create "xiavis smoke test $attempt" "$device_type" "$runtime")
  fi
  boot_log="$RUNNER_TEMP/xiavis-boot-$attempt.log"
  if xcrun simctl bootstatus "$device" -b 2>&1 | tee "$boot_log" \
    && ! grep -Eq 'Data Migration Failed|Status=3, isTerminal=YES' "$boot_log" \
    && xcrun simctl spawn "$device" launchctl list >/dev/null; then
    break
  fi
  if [[ "$attempt" == 3 ]]; then
    echo "::error::Duo simulator failed to boot after a restart and a fresh device"
    exit 1
  elif [[ "$attempt" == 1 ]]; then
    echo "::warning::Duo simulator did not finish booting. Restarting the test device."
    xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
  else
    echo "::warning::Duo simulator did not finish booting. Trying a fresh device."
    cleanup
  fi
done
bash native/ios-app/scripts/inprocess-sim/duo-panel-shot.sh "$device"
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
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- CODE_SIGN_STYLE=Manual \
  DEVELOPMENT_TEAM= PROVISIONING_PROFILE_SPECIFIER= \
  POKI_BUNDLE_ID="$XIA_BUNDLE_ID" POKI_APP_GROUP="$XIA_APP_GROUP"
if [[ "${XIAVIS_SIM_ONLY:-false}" != true ]]; then
  printf 'Duo simulator: focused unit and UI tests passed (%s)\n' "$runtime" >> "$RUNNER_TEMP/xia-senses-artifacts/BUILD.txt"
fi
