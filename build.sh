#!/usr/bin/env bash
#
# build.sh —— 一条命令出 dylib + deb
#
#   ./build.sh                 # 自动挑编译链（macOS xcrun > zig > Theos）
#   ./build.sh --rootless      # 无根越狱布局（/var/jb/usr/lib/TweakInject）
#   VERSION=1.0.1 ./build.sh   # 指定版本号
#
set -euo pipefail
cd "$(dirname "$0")"

VERSION="${VERSION:-1.0.0}"
OUT="${OUT:-dist}"
MIN_IOS="15.0"

SRC=(YGMain.m YGBlurManager.m YGSettingsInjector.m)
FRAMEWORKS=(-framework UIKit -framework Foundation -framework CoreImage -framework QuartzCore)

ROOTLESS=0
for arg in "$@"; do
    case "$arg" in
        --rootless) ROOTLESS=1 ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        *) echo "未知参数: $arg"; exit 2 ;;
    esac
done

mkdir -p "$OUT"
DYLIB="$OUT/DouyinBlur.dylib"
rm -f "$DYLIB"

# ---------------------------------------------------------------- 编译

compile_xcrun() {
    echo "==> 编译链: Xcode / xcrun"
    local sdk
    sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
    xcrun --sdk iphoneos clang \
        -dynamiclib \
        -arch arm64 -arch arm64e \
        -miphoneos-version-min="$MIN_IOS" \
        -isysroot "$sdk" \
        -fobjc-arc -O2 -fmodules \
        "${FRAMEWORKS[@]}" \
        -install_name "/usr/lib/TweakInject/DouyinBlur.dylib" \
        -o "$DYLIB" "${SRC[@]}"
}

compile_zig() {
    echo "==> 编译链: zig (arm64 only)"
    zig cc -target aarch64-ios \
        -isysroot "$IOS_SDK" \
        -miphoneos-version-min="$MIN_IOS" \
        -dynamiclib -fobjc-arc -O2 \
        "${FRAMEWORKS[@]}" \
        -o "$DYLIB" "${SRC[@]}"
}

compile_theos() {
    echo "==> 编译链: Theos"
    make clean >/dev/null 2>&1 || true
    make package FINALPACKAGE=1
    local deb
    deb="$(ls -t packages/*.deb | head -1)"
    cp "$deb" "$OUT/"
    echo "==> Theos 已直接出包: $OUT/$(basename "$deb")"
}

if command -v xcrun >/dev/null 2>&1 && xcrun --sdk iphoneos --show-sdk-path >/dev/null 2>&1; then
    compile_xcrun
elif command -v zig >/dev/null 2>&1 && [ -n "${IOS_SDK:-}" ]; then
    compile_zig
elif [ -n "${THEOS:-}" ] && [ -d "${THEOS}" ] && command -v make >/dev/null 2>&1; then
    compile_theos
    echo
    echo "deb: $OUT/$(ls -t "$OUT"/*.deb | head -1 | xargs basename)"
    exit 0
else
    cat <<'EOF'
没有找到 iOS 编译链。三条路，任选一条：

1) macOS（最稳）
   xcode-select --install && ./build.sh

2) Linux / WSL + Theos
   bash <(curl -fsSL https://raw.githubusercontent.com/theos/theos/master/bin/install-theos)
   export THEOS=$HOME/theos && ./build.sh

3) Linux + zig + iPhoneOS SDK
   装 zig，解压一份 iPhoneOS*.sdk，
   export IOS_SDK=/path/to/iPhoneOS16.5.sdk && ./build.sh
EOF
    exit 1
fi

[ -f "$DYLIB" ] || { echo "编译失败：没有产出 $DYLIB"; exit 1; }

# ---------------------------------------------------------------- 签名

if command -v ldid >/dev/null 2>&1; then
    echo "==> ldid 签名"
    ldid -S"$DYLIB"
elif command -v codesign >/dev/null 2>&1; then
    echo "==> codesign ad-hoc 签名"
    codesign -f -s - "$DYLIB" >/dev/null 2>&1 || true
else
    echo "==> 跳过签名（越狱 / TrollStore 注入时不需要，Amfi 已放行）"
fi

# ---------------------------------------------------------------- 打包

echo "==> 打 deb"
if [ "$ROOTLESS" = "1" ]; then
    python3 tools/mkdeb.py build "$DYLIB" --out "$OUT" --version "$VERSION" --rootless
else
    python3 tools/mkdeb.py build "$DYLIB" --out "$OUT" --version "$VERSION"
fi

echo
echo "产物："
ls -la "$OUT"
