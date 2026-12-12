#!/usr/bin/env bash
# Usage: bash Scripts/build-xiavis.sh full|lab [--check]
# A disposable build directory keeps private source and existing Xcode projects untouched.
set -euo pipefail
edition=${1:-full}
mode=${2:-build}
case "$edition" in
  full) version=0.3.1; bundle=local.xiaminger.ios; scheme=xiaminger; display=xiavis ;;
  lab) version=0.5.4; bundle=local.xiaminger.ios.beta; scheme=xiavisbeta; display='xiavis Lab' ;;
  *) echo "Choose full or lab" >&2; exit 2 ;;
esac
[[ "$mode" == --check || "$mode" == build ]] && [[ $# -le 2 ]] || exit 2
root="$(cd "$(dirname "$0")/.." && pwd)"
if [[ "$mode" == build ]]; then
  [[ "$(uname -s)" == Darwin ]] || { echo 'An unsigned device build needs Xcode on macOS.' >&2; exit 1; }
  for tool in xcodegen xcodebuild xcrun rustup cargo ditto shasum; do command -v "$tool" >/dev/null || { echo "Missing $tool" >&2; exit 1; }; done
  sdk="$(xcrun --sdk iphoneos --show-sdk-version)"
  python3 -c 'import sys; sys.exit(0 if tuple(map(int,sys.argv[1].split(".")[:2])) >= (27,1) else "Select Xcode with iPhoneOS 27.1 or later")' "$sdk"
  xcrun metal --version >/dev/null
fi
work="$(mktemp -d "${TMPDIR:-/tmp}/xiavis.XXXXXXXX")"
trap 'rm -rf "$work"' EXIT
if [[ "$edition" == lab ]]; then
  git clone -q --depth 1 --branch app-0.5.4-beta.1 https://github.com/JosssphZhou/poki.git "$work/src"
  python3 "$root/PokiHistoryPreview/prepare.py" "$work/src"
  suites='ForegroundHistoryTests|PerformanceContractTests|LookDoTests'
else
  mkdir "$work/src"
  git -C "$root" archive HEAD:UpstreamPoki | tar xf - -C "$work/src"
  suites='MemoryPagesTests|XiaAccessTests'
  swift test --package-path "$root"
fi
cd "$work/src"
swift test --package-path native/ios/PokiCore --filter "$suites"
for dir in Poki PokiTests PokiUITests; do
  find "native/ios-app/$dir" -type f -name '*.swift' -print0 | xargs -0 swiftc -frontend -parse -enable-bare-slash-regex
done
if [[ "$mode" == --check ]]; then
  echo "Source checks passed for $edition. No iOS package was built."
  exit 0
fi

export RUSTUP_TOOLCHAIN=stable
rustup target add aarch64-apple-ios
native/launcher/fetch-idevice.sh
cargo build --release --locked --target aarch64-apple-ios --manifest-path native/launcher/Cargo.toml
native/codex-voice/build.sh build aarch64-apple-ios
if [[ "$edition" == full ]]; then python3 native/ios-app/scripts/brand-xiavis.py; fi
native/ios-app/scripts/make-assets.sh
xcodegen generate --spec native/ios-app/project-external.yml
build="${XIA_BUILD:-$(date -u +%s)}"
[[ "$build" =~ ^[0-9]+$ ]] || { echo 'XIA_BUILD must be a number.' >&2; exit 2; }
xcodebuild -quiet build -project native/ios-app/PokiExternal.xcodeproj -scheme Poki \
  -configuration Release -destination 'generic/platform=iOS' -derivedDataPath "$work/release" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY='' ARCHS=arm64 \
  POKI_BUNDLE_ID="$bundle" POKI_APP_GROUP="group.$bundle" MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build"
app="$work/release/Build/Products/Release-iphoneos/Poki.app"
python3 - "$app" "$bundle" "$scheme" "$display" <<'PY'
import pathlib, plistlib, sys
app = pathlib.Path(sys.argv[1])
bundle, scheme, display = sys.argv[2:]
for folder, identifier in [(app, bundle), (app / "PlugIns/PokiWidgets.appex", bundle + ".widgets")]:
    info = plistlib.loads((folder / "Info.plist").read_bytes())
    if info["CFBundleIdentifier"] != identifier or info["PokiAppGroup"] != "group." + bundle:
        raise SystemExit("Unexpected bundle or group")
    if not (folder / info["CFBundleExecutable"]).is_file() or any((folder / part).exists() for part in ("embedded.mobileprovision", "_CodeSignature")):
        raise SystemExit("Expected an unsigned executable")
    if folder == app and (info["CFBundleDisplayName"] != display or
                          {s for x in info["CFBundleURLTypes"] for s in x["CFBundleURLSchemes"]} != {scheme}):
        raise SystemExit("Unexpected display name or URL scheme")
PY
ipa="xiavis-$edition-unsigned.ipa"
native/ios-app/scripts/package-app.sh "$app" external "$work/package/$ipa" "$version" "$build"
python3 native/ios-app/scripts/export-signing.py "$app" external "$work/package/signing"
cd "$work/package"
shasum -a 256 "$ipa" > SHA256SUMS
shasum -a 256 -c SHA256SUMS
printf 'Source %s\nEdition %s\nSDK %s\nVersion %s (%s)\n' "$(git -C "$root" rev-parse HEAD)" "$edition" "$sdk" "$version" "$build" > BUILD.txt
xcodebuild -version >> BUILD.txt
out="$root/build/xiavis-$edition-$build"
mkdir -p "$root/build"
mkdir "$out"
ditto "$work/package" "$out"
echo "Unsigned device build: $out"
