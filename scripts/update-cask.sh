#!/usr/bin/env bash
# 发版后运行：取 GitHub Release 上实际发布的 Apple 芯片（arm64）与 Intel（x86_64）两个 Zip，
# 按它们的版本号与 SHA256 重新生成 Casks/msnip.rb（Homebrew 按用户的芯片自动选包）。
#
# 哈希必须取自用户实际会下载的那个文件：本机重新打包得到的 Zip 字节不同，用本机哈希会让所有 brew 用户安装失败。
#
# 用法：bash scripts/update-cask.sh [版本号] [--dir <目录>] [--notarized]
#   版本号        省略时读取 scripts/bundle.sh 中的 VERSION
#   --dir <目录>  不下载，直接用该目录下的两个 Zip；只能是与上传到 Release 的完全相同的文件（发版 workflow 用）
#   --notarized   发布包已经过 Apple 公证：不再生成清除隔离属性的 postflight
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CASK="$ROOT_DIR/Casks/msnip.rb"
REPO_URL="https://github.com/xy-tuoren/MSnip"

VERSION=""
LOCAL_DIR=""
NOTARIZED=0
while [ $# -gt 0 ]; do
    case "$1" in
        --dir)
            [ $# -ge 2 ] || { echo "❌ --dir 需要目录路径" >&2; exit 1; }
            LOCAL_DIR="$2"
            shift 2
            ;;
        --notarized) NOTARIZED=1; shift ;;
        -*) echo "❌ 未知参数: $1" >&2; exit 1 ;;
        *) VERSION="$1"; shift ;;
    esac
done
VERSION="${VERSION:-$(sed -n 's/^VERSION="\(.*\)"$/\1/p' "$ROOT_DIR/scripts/bundle.sh" | head -n 1)}"
if [[ ! "$VERSION" =~ ^[0-9]+(\.[0-9]+)*$ ]]; then
    echo "❌ 无效版本号: '$VERSION'" >&2
    exit 1
fi

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

# 取得某个架构的 Zip，核对包内版本号与 CPU 架构，输出其 SHA256。
# 注意：macOS 自带的 bash 3.2 在 $(...) 里不继承 set -e，所以每一步都显式 `|| return 1`
sha_for_arch() {
    local arch="$1"
    local name="MSnip-v${VERSION}-macOS-${arch}.zip"
    local zip="$TMP_DIR/$name"
    if [ -n "$LOCAL_DIR" ]; then
        [ -f "$LOCAL_DIR/$name" ] || { echo "❌ 找不到 $LOCAL_DIR/$name" >&2; return 1; }
        cp "$LOCAL_DIR/$name" "$zip" || return 1
        echo "==> 使用本地发布包: $name" >&2
    else
        local url="$REPO_URL/releases/download/v${VERSION}/$name"
        echo "==> 下载线上发布包: $url" >&2
        curl -fsSL --retry 5 --retry-all-errors --retry-delay 2 --proto '=https' -o "$zip" "$url" \
            || { echo "❌ 下载失败: $url" >&2; return 1; }
    fi

    local zip_version
    zip_version="$(unzip -p "$zip" "MSnip.app/Contents/Info.plist" 2>/dev/null \
        | plutil -extract CFBundleShortVersionString raw -o - - 2>/dev/null || true)"
    if [ "$zip_version" != "$VERSION" ]; then
        echo "❌ $name 内的 App 版本 '${zip_version:-无法读取}' 与目标版本 '$VERSION' 不一致，未修改 Cask" >&2
        return 1
    fi
    unzip -p "$zip" "MSnip.app/Contents/MacOS/MSnip" > "$TMP_DIR/bin-$arch" || { echo "❌ $name 中找不到 MSnip 可执行文件" >&2; return 1; }
    local bin_arch
    bin_arch="$(lipo -archs "$TMP_DIR/bin-$arch" 2>/dev/null || true)"
    if [ "$bin_arch" != "$arch" ]; then
        echo "❌ $name 内的可执行文件架构是 '${bin_arch:-无法读取}'，不是 ${arch}，未修改 Cask" >&2
        return 1
    fi

    local sha
    sha="$(shasum -a 256 "$zip" | awk '{print $1}')" || return 1
    [[ "$sha" =~ ^[0-9a-f]{64}$ ]] || { echo "❌ SHA256 计算失败: '$sha'" >&2; return 1; }
    echo "$sha"
}

SHA_ARM="$(sha_for_arch arm64)"
SHA_INTEL="$(sha_for_arch x86_64)"

POSTFLIGHT=""
if [ "$NOTARIZED" != "1" ]; then
    # 未公证的包从浏览器下载会带隔离标记；Homebrew 安装后顺手清除，用户首次打开不被 Gatekeeper 拦下
    # Homebrew 7 起旧的 postflight 块已弃用，改用声明式 postflight_steps（run 需声明可写路径）
    POSTFLIGHT='
  postflight_steps do
    run "/usr/bin/xattr",
        args:           ["-dr", "com.apple.quarantine", "{{appdir}}/MSnip.app"],
        writable_paths: ["MSnip.app"],
        writable_base:  :appdir
  end
'
fi

cat > "$TMP_DIR/msnip.rb" <<EOF
cask "msnip" do
  arch arm: "arm64", intel: "x86_64"

  version "$VERSION"
  sha256 arm:   "$SHA_ARM",
         intel: "$SHA_INTEL"

  url "$REPO_URL/releases/download/v#{version}/MSnip-v#{version}-macOS-#{arch}.zip"
  name "MSnip"
  name "麦截"
  desc "Screenshot, annotation, pinning, recording, OCR and translation tool"
  homepage "$REPO_URL"

  auto_updates true
  depends_on macos: :sonoma

  app "MSnip.app"
${POSTFLIGHT}
  zap trash: [
    "~/Library/Application Support/MSnip",
    "~/Library/Caches/top.xy.msnip",
    "~/Library/LaunchAgents/top.xy.msnip.launch.plist",
  ]
end
EOF

if command -v ruby > /dev/null && ! ruby -c "$TMP_DIR/msnip.rb" > /dev/null 2>&1; then
    echo "❌ 生成的 Cask 语法有误，未修改" >&2
    exit 1
fi
cat "$TMP_DIR/msnip.rb" > "$CASK"

echo "✅ 已更新 Casks/msnip.rb"
echo "  version:      $VERSION"
echo "  sha256 arm:   $SHA_ARM"
echo "  sha256 intel: $SHA_INTEL"
echo "  记得提交该文件；之后若重新上传了同名 Zip，需要再运行一次本脚本。"
