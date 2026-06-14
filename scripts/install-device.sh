#!/usr/bin/env bash
# 编译 LocalDouyin 并安装到已连接的 iPhone。
#
# 用法:
#   ./scripts/install-device.sh              # 编译 + 安装
#   ./scripts/install-device.sh --launch     # 编译 + 安装 + 启动
#   ./scripts/install-device.sh --device ID  # 指定设备 UDID
#   DEVICE_ID=xxx ./scripts/install-device.sh
#
# 环境变量:
#   DEVICE_ID   设备 UDID（可选，默认自动选第一台已配对真机）
#   CONFIG      Debug | Release（默认 Debug）
#   SCHEME      Xcode scheme（默认 LocalDouyin）

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SCHEME="${SCHEME:-LocalDouyin}"
CONFIG="${CONFIG:-Debug}"
BUNDLE_ID="com.qitengfei.LocalDouyin"
LAUNCH=false
DEVICE_ID="${DEVICE_ID:-}"

usage() {
    sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --launch) LAUNCH=true; shift ;;
        --device)
            [[ $# -ge 2 ]] || { echo "错误: --device 需要 UDID 参数" >&2; exit 1; }
            DEVICE_ID="$2"
            shift 2
            ;;
        -h | --help)
            usage
            exit 0
            ;;
        *)
            echo "未知参数: $1" >&2
            usage
            exit 1
            ;;
    esac
done

detect_device() {
    if [[ -n "$DEVICE_ID" ]]; then
        return 0
    fi

    local line
    line="$(
        xcodebuild -project "$ROOT/LocalDouyin.xcodeproj" -scheme "$SCHEME" -showdestinations 2>/dev/null \
            | grep 'platform:iOS,' \
            | grep -v 'Simulator' \
            | grep -v 'placeholder' \
            | head -n 1 \
            || true
    )"

    if [[ -z "$line" ]]; then
        echo "错误: 未找到已连接的真机。请用 USB 连接 iPhone 并在手机上信任此电脑。" >&2
        exit 1
    fi

    DEVICE_ID="$(sed -n 's/.*id:\([^,}]*\).*/\1/p' <<< "$line" | tr -d ' ')"
    local name
    name="$(sed -n 's/.*name:\([^,}]*\).*/\1/p' <<< "$line" | tr -d ' ')"

    if [[ -z "$DEVICE_ID" ]]; then
        echo "错误: 无法解析设备 ID" >&2
        exit 1
    fi

    echo ">> 已选设备: ${name:-未知} ($DEVICE_ID)"
}

build_app() {
    local derived_data
    derived_data="$(mktemp -d "${TMPDIR:-/tmp}/LocalDouyinDerived.XXXXXX")"
    # shellcheck disable=SC2064
    trap "rm -rf '$derived_data'" EXIT

    echo ">> 正在编译 ($CONFIG) ..."
    xcodebuild \
        -project "$ROOT/LocalDouyin.xcodeproj" \
        -scheme "$SCHEME" \
        -configuration "$CONFIG" \
        -destination "id=$DEVICE_ID" \
        -derivedDataPath "$derived_data" \
        -allowProvisioningUpdates \
        build

    APP_PATH="$derived_data/Build/Products/${CONFIG}-iphoneos/LocalDouyin.app"

    if [[ ! -d "$APP_PATH" ]]; then
        echo "错误: 未找到编译产物: $APP_PATH" >&2
        exit 1
    fi

    echo ">> 编译完成: $APP_PATH"

    echo ">> 正在安装到设备 ..."
    xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH"

    # 安装完成后再删 DerivedData（install 需要读取 .app）
    rm -rf "$derived_data"
    trap - EXIT
}

launch_app() {
    echo ">> 正在启动 $BUNDLE_ID ..."
    xcrun devicectl device process launch --device "$DEVICE_ID" "$BUNDLE_ID"
}

main() {
    cd "$ROOT"
    detect_device
    build_app
    echo ">> 安装成功 ($BUNDLE_ID)"

    if $LAUNCH; then
        launch_app
        echo ">> 已启动"
    else
        echo ">> 提示: 首次安装若无法打开，请到 设置 → 通用 → VPN与设备管理 信任开发者证书"
        echo ">> 加 --launch 可自动启动 App"
    fi
}

main
