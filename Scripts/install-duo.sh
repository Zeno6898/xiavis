#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'USAGE'
用法
  Scripts/install-duo.sh --team TEAM_ID --udid DEVICE_UDID [--register-device] [--launch]

使用当前 Git 提交中的 xiavis 完整版。需要 Xcode、iOS SDK 27.1 以上、Metal、XcodeGen、Rust stable 和 Python 3。
在 Xcode 登录用于 xiavis 的 Apple 账号，用数据线连接 Duo，完成信任与开发者模式设置。
用 `xcrun devicectl list devices` 查 UDID，并核对已安装版本的签名团队。
若使用免费的 Personal Team，描述文件有效期为 7 天，可用相同签名团队再次构建并安装。
--register-device 允许 Xcode 将这个 UDID 注册到指定开发团队。
--launch 在确认安装版本后打开 xiavis。
USAGE
}

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

team=""
udid=""
register_device=false
launch=false

while (( $# > 0 )); do
    case "$1" in
        --team)
            (( $# >= 2 )) || fail "请在 --team 后填写开发团队 ID。"
            team="$2"
            shift 2
            ;;
        --udid)
            (( $# >= 2 )) || fail "请在 --udid 后填写 Duo 的 UDID。"
            udid="$2"
            shift 2
            ;;
        --register-device)
            register_device=true
            shift
            ;;
        --launch)
            launch=true
            shift
            ;;
        --help|-h)
            usage
            exit 0
            ;;
        *)
            fail "无法识别的参数 $1。用 --help 查看用法。"
            ;;
    esac
done

[[ "$team" =~ ^[A-Z0-9]{10}$ ]] || fail "请用 --team 填写 10 位 Apple 开发团队 ID。"
[[ "$udid" =~ ^([[:xdigit:]]{8}-[[:xdigit:]]{16}|[[:xdigit:]]{40})$ ]] || fail "请用 --udid 填写 Duo 的硬件 UDID。"
[[ "$(uname -s)" == Darwin ]] || fail "直接安装需要运行完整 Xcode 的 Mac。"

sdk_version="$(xcrun --sdk iphoneos --show-sdk-version)" || fail "请打开完整 Xcode，完成首次配置并选中该 Xcode。"
[[ "$sdk_version" =~ ^([0-9]+)\.([0-9]+)(\.[0-9]+)?$ ]] || fail "读取到无法识别的 iOS SDK 版本 $sdk_version。"
sdk_major="${BASH_REMATCH[1]}"
sdk_minor="${BASH_REMATCH[2]}"
(( 10#$sdk_major > 27 || (10#$sdk_major == 27 && 10#$sdk_minor >= 1) )) || fail "Duo 需要 iOS SDK 27.1 或更新版本，当前为 $sdk_version。"

project_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)"
source "$project_root/Scripts/xiavis-build-common.sh"
for tool in xcodegen rustup cargo python3; do
    command -v "$tool" >/dev/null || fail "缺少构建工具 $tool。"
done
xcrun metal --version >/dev/null || fail "请先安装 Xcode 的 Metal 工具链。"
work="$(mktemp -d "${TMPDIR:-/tmp}/xiavis-install.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
revision="$(git -C "$project_root" rev-parse HEAD)"
unpack_xiavis_full "$project_root" "$work" "$revision"
cd -- "$work/UpstreamPoki"
version="$(cat native/ios-app/VERSION)"
build="${XIA_BUILD:-$(date -u +%s)}"
[[ "$build" =~ ^[0-9]+$ ]] || fail "XIA_BUILD 必须是构建号。"
prepare_xiavis_device full

bundle_id="local.xiaminger.ios"
derived_data="$work/device"
app_path="$derived_data/Build/Products/Debug-iphoneos/Poki.app"
provisioning=(-allowProvisioningUpdates)
if [[ "$register_device" == true ]]; then
    provisioning+=(-allowProvisioningDeviceRegistration)
fi

xcodebuild \
    -project native/ios-app/PokiExternal.xcodeproj \
    -scheme Poki \
    -configuration Debug \
    -destination "platform=iOS,id=$udid" \
    -derivedDataPath "$derived_data" \
    "${provisioning[@]}" \
    DEVELOPMENT_TEAM="$team" \
    POKI_BUNDLE_ID="$bundle_id" POKI_APP_GROUP="group.$bundle_id" \
    MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$build" \
    build

for app in "$app_path" "$app_path/PlugIns/PokiWidgets.appex"; do
    app_info="$app/Info.plist"
    expected_id="$bundle_id"
    if [[ "$app" != "$app_path" ]]; then expected_id+=".widgets"; fi
    [[ -f "$app_info" ]] || fail "未找到 xiavis 完整版或其小组件。"
    [[ "$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app_info")" == "$expected_id" &&
       "$(/usr/bin/plutil -extract PokiAppGroup raw -o - "$app_info")" == "group.$bundle_id" &&
       "$(/usr/bin/plutil -extract CFBundleDisplayName raw -o - "$app_info")" == xiavis &&
       "$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$app_info")" == "$version" &&
       "$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$app_info")" == "$build" ]] \
       || fail "包标识、共享组或版本与 xiavis 完整版不符。"
    /usr/bin/codesign --verify --strict "$app"
    /usr/bin/codesign -dvvv "$app" 2>&1 | grep -Fx "TeamIdentifier=$team" >/dev/null \
        || fail "实际签名团队与指定团队不符。"
done

xcrun devicectl device install app --device "$udid" "$app_path"

xcrun devicectl device info apps --device "$udid" --bundle-id "$bundle_id" --json-output "$work/installed.json" >/dev/null

installed_id="$(/usr/bin/plutil -extract result.apps.0.bundleIdentifier raw -o - "$work/installed.json")" || fail "Duo 未返回 xiavis 的安装记录。"
installed_version="$(/usr/bin/plutil -extract result.apps.0.version raw -o - "$work/installed.json")"
installed_build="$(/usr/bin/plutil -extract result.apps.0.bundleVersion raw -o - "$work/installed.json")"
[[ "$installed_id" == "$bundle_id" && "$installed_version" == "$version" && "$installed_build" == "$build" ]] \
    || fail "Duo 返回的 App 标识或版本与本次构建不符。"
printf 'Duo 已报告 xiavis %s（构建 %s）安装完成。\n' "$installed_version" "$installed_build"

if [[ "$launch" == true ]]; then
    xcrun devicectl device process launch --device "$udid" "$bundle_id"
fi
