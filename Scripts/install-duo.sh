#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat <<'USAGE'
用法
  Scripts/install-duo.sh --team TEAM_ID --udid DEVICE_UDID [--register-device] [--launch]

需要支持 Duo 的 macOS 与完整 Xcode，当前选中的 iOS SDK 至少为 27.1。
在 Xcode 登录用于xiavis的 Apple 账号，用数据线连接 Duo，完成信任与开发者模式设置。
用 `xcrun devicectl list devices` 查 UDID，用 `xcodebuild -showdestinations -scheme XiaMingEr` 核对。
若使用免费的 Personal Team，描述文件有效期为 7 天，可用相同签名团队再次构建并安装。
--register-device 允许 Xcode 将这个 UDID 注册到指定开发团队。
--launch 在确认安装版本后打开xiavis。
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
cd -- "$project_root"

bundle_id="local.xiaminger.ios"
derived_data="$project_root/.build/device"
app_path="$derived_data/Build/Products/Debug-iphoneos/XiaMingEr.app"
provisioning=(-allowProvisioningUpdates)
if [[ "$register_device" == true ]]; then
    provisioning+=(-allowProvisioningDeviceRegistration)
fi

xcodebuild \
    -project XiaMingEr.xcodeproj \
    -scheme XiaMingEr \
    -configuration Debug \
    -destination "platform=iOS,id=$udid" \
    -derivedDataPath "$derived_data" \
    "${provisioning[@]}" \
    DEVELOPMENT_TEAM="$team" \
    build

app_info="$app_path/Info.plist"
[[ -f "$app_info" ]] || fail "构建完成后未找到xiavis的 App。"
built_bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$app_info")"
[[ "$built_bundle_id" == "$bundle_id" ]] || fail "包标识 $built_bundle_id 与xiavis的标识不符。"
/usr/bin/codesign --verify --strict "$app_path"

xcrun devicectl device install app --device "$udid" "$app_path"

verify_dir="$(mktemp -d "${TMPDIR:-/tmp}/xiaminger-install.XXXXXXXX")"
trap 'rm -r -- "$verify_dir"' EXIT
xcrun devicectl device info apps --device "$udid" --bundle-id "$bundle_id" --json-output "$verify_dir/installed.json" >/dev/null

installed_id="$(/usr/bin/plutil -extract result.apps.0.bundleIdentifier raw -o - "$verify_dir/installed.json")" || fail "Duo 未返回xiavis的安装记录。"
installed_version="$(/usr/bin/plutil -extract result.apps.0.version raw -o - "$verify_dir/installed.json")"
installed_build="$(/usr/bin/plutil -extract result.apps.0.bundleVersion raw -o - "$verify_dir/installed.json")"
built_version="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$app_info")"
built_number="$(/usr/bin/plutil -extract CFBundleVersion raw -o - "$app_info")"
[[ "$installed_id" == "$bundle_id" && "$installed_version" == "$built_version" && "$installed_build" == "$built_number" ]] \
    || fail "Duo 返回的 App 标识或版本与本次构建不符。"
printf 'Duo 已报告xiavis %s（构建 %s）安装完成。\n' "$installed_version" "$installed_build"

if [[ "$launch" == true ]]; then
    xcrun devicectl device process launch --device "$udid" "$bundle_id"
fi
