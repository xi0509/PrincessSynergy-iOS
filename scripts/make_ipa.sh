#!/usr/bin/env bash
# =============================================================================
#  make_ipa.sh —— archive + 导出 ipa（只能在 macOS 上跑）
#
#  用法:
#     ./scripts/make_ipa.sh adhoc        TEAMID1234
#     ./scripts/make_ipa.sh appstore     TEAMID1234
#     ./scripts/make_ipa.sh development  TEAMID1234
#
#  环境变量:
#     TEAM_ID    开发者 Team ID（10 位），也可以用第 2 个参数传
#     CONFIG     Debug / Release，默认 Release
#     BUMP       "1" 时自动把 CURRENT_PROJECT_VERSION 加 1（每次上传 App Store 必须换 build 号）
#     SKIP_TESTS "1" 跳过 swiftc 语法自检
#
#  产物:
#     build/PrincessSynergy.xcarchive
#     build/ipa/PrincessSynergy.ipa
# =============================================================================
set -euo pipefail

MODE="${1:-adhoc}"
TEAM_ID="${2:-${TEAM_ID:-}}"
CONFIG="${CONFIG:-Release}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

say() { printf '\033[1;36m==>\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[错误]\033[0m %s\n' "$*" >&2; exit 1; }

# ---------- 0. 环境检查 ----------
[ "$(uname -s)" = "Darwin" ] || die "本脚本依赖 xcodebuild，只能在 macOS 上运行。Windows 请走 GitHub Actions（见 docs/install-and-sign.md 第 2 节）。"
command -v xcodebuild >/dev/null || die "找不到 xcodebuild，先装 Xcode 并执行 sudo xcode-select -s /Applications/Xcode.app"
[ -n "$TEAM_ID" ] || die "缺少 Team ID。用法: ./scripts/make_ipa.sh $MODE TEAMID1234"
[ -f "scripts/export-options/$MODE.plist" ] || die "没有 $MODE 对应的 ExportOptions，可选: adhoc / appstore / development"

PLIST="scripts/export-options/$MODE.plist"
[ -f "PrincessSynergy.xcodeproj/project.pbxproj" ] || { say "生成 Xcode 工程"; command -v xcodegen >/dev/null || die "需要 xcodegen：brew install xcodegen"; xcodegen generate; }

say "模式=$MODE  Team=$TEAM_ID  配置=$CONFIG"

# ---------- 1. 语法自检（没有 Xcode 也能查一半问题） ----------
if [ "${SKIP_TESTS:-0}" != "1" ]; then
    say "Swift 语法自检"
    fail=0
    for f in GameApp/*.swift; do
        swiftc -parse -sdk "$(xcrun --sdk iphoneos --show-sdk-path)" -target arm64-apple-ios15.0 "$f" 2>/tmp/ps-swift.err || {
            echo "  ✗ $f"; sed 's/^/    /' /tmp/ps-swift.err; fail=1;
        }
    done
    [ "$fail" = "0" ] || die "Swift 语法检查未通过"
    plutil -lint GameApp/Info.plist >/dev/null || die "Info.plist 格式有问题"
    say "语法自检通过"
fi

# ---------- 2. build 号自增 ----------
if [ "${BUMP:-0}" = "1" ]; then
    CUR=$(grep -m1 'CURRENT_PROJECT_VERSION:' project.yml | sed 's/[^0-9]//g')
    NEXT=$((CUR + 1))
    say "build 号 $CUR → $NEXT"
    sed -i '' "s/CURRENT_PROJECT_VERSION: \"$CUR\"/CURRENT_PROJECT_VERSION: \"$NEXT\"/" project.yml
    xcodegen generate >/dev/null 2>&1 || true
fi

# ---------- 3. archive ----------
mkdir -p build
rm -rf build/PrincessSynergy.xcarchive build/ipa
say "archive 中（首次会久一些）"
set +e
xcodebuild \
    -project PrincessSynergy.xcodeproj \
    -scheme PrincessSynergy \
    -configuration "$CONFIG" \
    -sdk iphoneos \
    -destination 'generic/platform=iOS' \
    -archivePath build/PrincessSynergy.xcarchive \
    -allowProvisioningUpdates \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    CODE_SIGN_STYLE=Automatic \
    archive 2>&1 | tee build/archive.log | tail -n 5
RC=${PIPESTATUS[0]}
set -e

if [ "$RC" != "0" ] || [ ! -d build/PrincessSynergy.xcarchive ]; then
    grep -m5 'error:' build/archive.log | sed 's/^/    /' || true
    die "archive 失败（exit $RC），完整日志 build/archive.log"
fi

# ---------- 4. export ----------
say "导出 ipa（$MODE）"
set +e
xcodebuild -exportArchive \
    -archivePath build/PrincessSynergy.xcarchive \
    -exportPath build/ipa \
    -exportOptionsPlist "$PLIST" \
    -allowProvisioningUpdates \
    -allowProvisioningDeviceRegistration \
    TEAM_ID="$TEAM_ID" 2>&1 | tee build/export.log | tail -n 5
RC=${PIPESTATUS[0]}
set -e
[ "$RC" = "0" ] || { grep -m5 'error:' build/export.log | sed 's/^/    /' || true; die "export 失败（exit $RC），完整日志 build/export.log"; }

IPA=$(ls build/ipa/*.ipa 2>/dev/null | head -1 || true)
if [ -n "$IPA" ]; then
    SIZE=$(du -h "$IPA" | cut -f1)
    say "完成: $IPA  ($SIZE)"
    [ "$MODE" = "appstore" ] || say "安装: AirDrop 到手机 / 或用 Sideloadly 直接拖进去"
else
    say "没有生成 ipa（appstore 模式 + destination=upload 时属于正常，已经直传 App Store Connect）"
fi
