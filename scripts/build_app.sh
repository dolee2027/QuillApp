#!/bin/bash
# Build Quill (SwiftPM target QuietWrite) and assemble build/Quill.app (ad-hoc signed).
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

APP_NAME="Quill"
PRODUCT_NAME="QuietWrite"
EXEC_NAME="Quill"
BUNDLE_ID="com.quillapp.app"
BUILD_DIR="$ROOT/build"
APP_DIR="$BUILD_DIR/$APP_NAME.app"

# 版本号集中在仓库根目录 VERSION：第一行为版本号，第二行为构建号。
if [ ! -f "$ROOT/VERSION" ]; then
  echo "error: VERSION file not found" >&2
  exit 1
fi
VERSION="$(sed -n '1p' "$ROOT/VERSION" | tr -d '[:space:]')"
BUILD_NUMBER="$(sed -n '2p' "$ROOT/VERSION" | tr -d '[:space:]')"
BUILD_NUMBER="${BUILD_NUMBER:-1}"
if [ -z "$VERSION" ]; then
  echo "error: VERSION file is empty" >&2
  exit 1
fi

# 默认产出 Universal（arm64 + x86_64）：Intel Mac 无法运行 arm64 应用，
# 因此优先用 Xcode 的单次多架构构建；没有完整 Xcode 时退化为两次单架构构建 + lipo 合成。
echo "==> swift build (release, universal: arm64 + x86_64)"
mkdir -p "$BUILD_DIR"
BIN_PATH=""
BUILD_MODE=""
if swift build -c release --disable-sandbox --arch arm64 --arch x86_64 >"$BUILD_DIR/universal-build.log" 2>&1; then
  BIN_DIR="$(swift build -c release --disable-sandbox --arch arm64 --arch x86_64 --show-bin-path)"
  BIN_PATH="$BIN_DIR/$PRODUCT_NAME"
  BUILD_MODE="universal (single build)"
elif swift build -c release --disable-sandbox --triple x86_64-apple-macosx >"$BUILD_DIR/x86_64-build.log" 2>&1; then
  echo "    warning: multi-arch build unavailable, building arm64 + x86_64 separately and merging" >&2
  swift build -c release --disable-sandbox
  ARM_DIR="$(swift build -c release --disable-sandbox --show-bin-path)"
  X86_DIR="$(swift build -c release --disable-sandbox --triple x86_64-apple-macosx --show-bin-path)"
  mkdir -p "$BUILD_DIR/universal"
  lipo -create "$ARM_DIR/$PRODUCT_NAME" "$X86_DIR/$PRODUCT_NAME" -output "$BUILD_DIR/universal/$PRODUCT_NAME"
  BIN_PATH="$BUILD_DIR/universal/$PRODUCT_NAME"
  BUILD_MODE="universal (lipo)"
else
  echo "    warning: universal build unavailable, falling back to native architecture" >&2
  swift build -c release --disable-sandbox
  BIN_DIR="$(swift build -c release --disable-sandbox --show-bin-path)"
  BIN_PATH="$BIN_DIR/$PRODUCT_NAME"
  BUILD_MODE="native only"
fi

if [ ! -f "$BIN_PATH" ]; then
  echo "error: executable not found at $BIN_PATH" >&2
  exit 1
fi
echo "    version $VERSION (build $BUILD_NUMBER) · $BUILD_MODE"
lipo -info "$BIN_PATH" || true

echo "==> assembling $APP_DIR"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_PATH" "$APP_DIR/Contents/MacOS/$EXEC_NAME"

echo "==> generating icon"
rm -rf "$BUILD_DIR/AppIcon.iconset"
swift "$ROOT/scripts/make_icon.swift" "$BUILD_DIR/AppIcon.iconset" >/dev/null
if command -v iconutil >/dev/null 2>&1; then
  iconutil -c icns "$BUILD_DIR/AppIcon.iconset" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
  echo "    AppIcon.icns created"
else
  echo "    warning: iconutil not available, skipping icns" >&2
fi

cat > "$APP_DIR/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key><string>zh_CN</string>
  <key>CFBundleDisplayName</key><string>${APP_NAME}</string>
  <key>CFBundleName</key><string>${APP_NAME}</string>
  <key>CFBundleExecutable</key><string>${EXEC_NAME}</string>
  <key>CFBundleIdentifier</key><string>${BUNDLE_ID}</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>${VERSION}</string>
  <key>CFBundleVersion</key><string>${BUILD_NUMBER}</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundleLocalizations</key><array><string>zh_CN</string><string>en</string></array>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.productivity</string>
  <key>NSHumanReadableCopyright</key><string>Quill (QuillApp writing software) · Copyright 2026 Quill contributors · Apache License 2.0 · Brand marks only; see TRADEMARK.md</string>
  <key>NSMicrophoneUsageDescription</key><string>Quill 使用麦克风进行语音输入，把您的口述转为文字填入 AI 对话框，不录音留存。</string>
  <key>NSSpeechRecognitionUsageDescription</key><string>Quill 使用语音识别把您的口述转为文字，仅用于 AI 对话框的语音输入。</string>
  <key>UTExportedTypeDeclarations</key>
  <array>
    <dict>
      <key>UTTypeIdentifier</key><string>com.quillapp.work</string>
      <key>UTTypeDescription</key><string>Quill 工程包</string>
      <key>UTTypeConformsTo</key><array><string>com.apple.package</string><string>public.composite-content</string></array>
      <key>UTTypeTagSpecification</key>
      <dict>
        <key>public.filename-extension</key><array><string>qwproj</string></array>
      </dict>
    </dict>
  </array>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Quill 工程包</string>
      <key>CFBundleTypeRole</key><string>Editor</string>
      <key>LSHandlerRank</key><string>Owner</string>
      <key>LSTypeIsPackage</key><true/>
      <key>LSItemContentTypes</key><array><string>com.quillapp.work</string></array>
      <key>CFBundleTypeExtensions</key><array><string>qwproj</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

echo "==> codesign (ad-hoc)"
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "==> verifying Info.plist keys after build"
if command -v /usr/libexec/PlistBuddy >/dev/null 2>&1; then
  for key in CFBundleIdentifier CFBundleDisplayName CFBundleExecutable \
             CFBundleShortVersionString CFBundleVersion CFBundleLocalizations \
             NSMicrophoneUsageDescription NSSpeechRecognitionUsageDescription \
             NSHumanReadableCopyright; do
    value="$(/usr/libexec/PlistBuddy -c "Print :$key" "$APP_DIR/Contents/Info.plist" 2>/dev/null || true)"
    if [ -z "$value" ]; then
      echo "error: Info.plist missing or empty key: $key" >&2
      exit 1
    fi
  done
  echo "    Info.plist keys OK (bundle id / version / microphone / speech / copyright)"
else
  echo "    warning: PlistBuddy unavailable, skipped Info.plist key check" >&2
fi

echo "==> release hygiene check (no user data or API keys in app bundle)"
if find "$APP_DIR" \( -name 'settings.json' -o -name '*.key' -o -name '.env*' \
    -o -name '*.qwproj' -o -name '*.qwdoc.json' \) -print -quit | grep -q .; then
  echo "error: sensitive or user data file found in $APP_DIR; aborting" >&2
  exit 1
fi

# 仓库级检查：敏感文件名（已跟踪 + 未跟踪但未忽略）与文件内容中的密钥样式。
if [ -d "$ROOT/.git" ] && command -v git >/dev/null 2>&1; then
  SENSITIVE_NAME_RE='(^|/)(settings\.json|\.env(\..*)?|[^/]*\.(key|pem|p12|mobileprovision))$|(^|/)[^/]*\.(qwproj|qwdoc\.json)$'
  KEY_CONTENT_RE='sk-[A-Za-z0-9_-]{24,}|sk-ant-[A-Za-z0-9_-]{24,}|ghp_[A-Za-z0-9]{30,}|github_pat_[A-Za-z0-9_]{40,}|AKIA[0-9A-Z]{16}|AIza[0-9A-Za-z_-]{30,}|xox[baprs]-[A-Za-z0-9-]{20,}|-----BEGIN [A-Z ]*PRIVATE KEY-----'

  tracked="$(git -C "$ROOT" ls-files | grep -E "$SENSITIVE_NAME_RE" || true)"
  if [ -n "$tracked" ]; then
    echo "error: sensitive file is tracked by git; remove before release:" >&2
    echo "$tracked" >&2
    exit 1
  fi

  # 首次提交前最容易漏：未被忽略、但还没 add 的敏感文件。
  untracked_sensitive=""
  while IFS= read -r -d '' entry; do
    path="${entry:3}"
    if printf '%s' "$path" | grep -qE "$SENSITIVE_NAME_RE"; then
      untracked_sensitive="$untracked_sensitive$path"$'\n'
    fi
  done < <(git -C "$ROOT" status --porcelain -z --untracked-files=all)
  if [ -n "$untracked_sensitive" ]; then
    echo "error: untracked (but not ignored) sensitive file would be committed; add to .gitignore or remove:" >&2
    printf '%s' "$untracked_sensitive" >&2
    exit 1
  fi

  # 内容扫描：已跟踪文件 + 待提交的新文件里是否混入了真实密钥。
  scan_list="$(mktemp -t quill-hygiene)"
  { git -C "$ROOT" ls-files -z; \
    git -C "$ROOT" status --porcelain -z --untracked-files=all | tr '\0' '\n' | sed 's/^...//' | tr '\n' '\0'; } >"$scan_list"
  content_hits=""
  if [ -s "$scan_list" ]; then
    content_hits="$(xargs -0 grep -nEI "$KEY_CONTENT_RE" <"$scan_list" 2>/dev/null | head -20 || true)"
  fi
  rm -f "$scan_list"
  if [ -n "$content_hits" ]; then
    echo "error: possible API key / secret found in files to be committed; aborting:" >&2
    echo "$content_hits" >&2
    exit 1
  fi

  echo "    repository clean: no sensitive filenames, no key-like strings in tracked or pending files"
  echo "    tip: run 'git status --ignored' to double-check ignored local files before publishing"
fi
echo "    clean: API keys are stored in macOS Keychain (service com.quietwrite.app), never bundled"

echo "==> verifying architectures"
APP_EXEC="$APP_DIR/Contents/MacOS/$EXEC_NAME"
arch_list="$(lipo -archs "$APP_EXEC" 2>/dev/null || true)"
echo "    $APP_EXEC: ${arch_list:-unknown}"
case "$arch_list" in
  *arm64*x86_64*|*x86_64*arm64*) echo "    universal binary OK (Apple silicon + Intel)" ;;
  *) echo "    warning: not a universal binary; Intel Macs cannot run this build" >&2 ;;
esac

echo "==> done: $APP_DIR"
