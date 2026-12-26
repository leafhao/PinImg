#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
repo=${GITHUB_REPOSITORY:?Run from the release workflow}
sha=${GITHUB_SHA:?Missing source commit}
[[ "$(git rev-parse HEAD)" == "$sha" ]]
version=$(/usr/libexec/PlistBuddy -c Print:CFBundleShortVersionString Resources/Info.plist)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]
tag="v$version"
# Preserve all prior downloads, even when two pushes use the same app version.
if git rev-parse --verify --quiet "refs/tags/$tag" >/dev/null &&
   [[ "$(git rev-list -n 1 "$tag")" != "$sha" ]]; then
  tag="$tag-build.${sha:0:12}"
fi
dmg=PinImg-Universal.dmg
(cd .build && shasum -a 256 -c "$dmg.sha256")
if git rev-parse --verify --quiet "refs/tags/$tag" >/dev/null; then
  [[ "$(git rev-list -n 1 "$tag")" == "$sha" ]]
  if gh release view "$tag" -R "$repo" --json isDraft,assets \
      --jq 'select(.isDraft == false) | .assets[].name' | grep -Fxq "$dmg"; then
    echo "$tag is already published"
    exit 0
  fi
fi
latest=false
if [[ "$(gh api "repos/$repo/commits/main" --jq .sha)" == "$sha" ]]; then
  latest=true
fi
cat > .build/release.md <<EOF
适用于 **macOS 14 及以上**，Apple 芯片和 Intel Mac 共用一个安装包。

1. 下载 [PinImg-Universal.dmg](https://github.com/$repo/releases/download/$tag/$dmg)。
2. 打开磁盘映像，将 PinImg 拖入 Applications（应用程序）。更新前请先保存贴图并退出旧版。
3. 从「应用程序」启动，点击菜单栏图钉。首次截图时按系统提示授予屏幕录制权限。

此包使用临时签名，未进行 Apple 公证。如果 macOS 提示无法验证开发者，请先确认下载来源与校验值，再参阅 [Apple 官方说明](https://support.apple.com/zh-cn/102445)。

**SHA-256** · \`$(cut -d ' ' -f 1 ".build/$dmg.sha256")\`

[查看本次构建的源码](https://github.com/$repo/tree/$sha)
EOF
gh release create "$tag" -R "$repo" --target "$sha" --latest="$latest" \
  --title "PinImg $tag" --notes-file .build/release.md ".build/$dmg" ".build/$dmg.sha256"
