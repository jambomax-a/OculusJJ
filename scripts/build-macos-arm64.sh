#!/usr/bin/env bash
# macOS ARM64 (Apple Silicon) テスト配布用パッケージングスクリプト
# 使用法: ./scripts/build-macos-arm64.sh [VERSION] [OUT_DIR]
# 例:     ./scripts/build-macos-arm64.sh 0.8.5 build/distributions

set -euo pipefail

VERSION="${1:-0.8.5}"
OUT_DIR="${2:-build/distributions}"
INPUT_DIR="build/macos-input"
STAGE_DIR="build/macos-stage"
DMG_SRC="${STAGE_DIR}/dmg-root"
JRE_DIR="${STAGE_DIR}/jre"
ICNS_PATH="${STAGE_DIR}/OculusJJ.icns"

# macOS jpackage の --app-version は先頭整数 >= 1 が必須のため正規化 (0.x.y や不正値は 1.0.0 にフォールバック)
APP_VERSION="$(printf '%s' "${VERSION}" | sed -E 's/^[vV]//; s/[^0-9.].*$//')"
if ! printf '%s' "${APP_VERSION}" | grep -Eq '^[1-9][0-9]*(\.[0-9]+){0,2}$'; then
    APP_VERSION="1.0.0"
fi

if [ ! -d "${INPUT_DIR}" ]; then
    echo "ERROR: ${INPUT_DIR} not found. Run './gradlew distMacCopyJARs' first." >&2
    exit 1
fi

MAIN_JAR="$(find "${INPUT_DIR}" -maxdepth 1 -type f \( -name 'OculusJJ-*.jar' -o -name 'oculusjj-*.jar' \) | sort | head -n 1)"
if [ -z "${MAIN_JAR}" ]; then
    echo "ERROR: Main application JAR not found in ${INPUT_DIR}." >&2
    ls -la "${INPUT_DIR}" >&2
    exit 1
fi
MAIN_JAR_NAME="$(basename "${MAIN_JAR}")"
echo "Using main JAR: ${MAIN_JAR_NAME} (app-version=${APP_VERSION}, archive-version=${VERSION})"

rm -rf "${STAGE_DIR}"
mkdir -p "${STAGE_DIR}" "${OUT_DIR}"

# JDK 検出
if [ -n "${JAVA_HOME:-}" ] && [ -x "${JAVA_HOME}/bin/jlink" ]; then
    JDK_HOME="${JAVA_HOME}"
else
    JDK_HOME="$(/usr/libexec/java_home -v 21)"
fi
echo "Using JDK_HOME: ${JDK_HOME}"

# アイコン (.icns) 生成 (失敗時はアイコンなしで続行)
ICON_ARGS=()
ICON_SRC_DIR="src/main/resources/icons"
if [ -f "${ICON_SRC_DIR}/app_icon_256.png" ] && command -v iconutil >/dev/null 2>&1; then
    ICONSET_DIR="${STAGE_DIR}/OculusJJ.iconset"
    mkdir -p "${ICONSET_DIR}"
    if [ -f "${ICON_SRC_DIR}/app_icon_16.png" ]; then cp "${ICON_SRC_DIR}/app_icon_16.png"  "${ICONSET_DIR}/icon_16x16.png"; fi
    if [ -f "${ICON_SRC_DIR}/app_icon_32.png" ]; then cp "${ICON_SRC_DIR}/app_icon_32.png"  "${ICONSET_DIR}/icon_16x16@2x.png"; fi
    if [ -f "${ICON_SRC_DIR}/app_icon_32.png" ]; then cp "${ICON_SRC_DIR}/app_icon_32.png"  "${ICONSET_DIR}/icon_32x32.png"; fi
    if [ -f "${ICON_SRC_DIR}/app_icon_64.png" ]; then cp "${ICON_SRC_DIR}/app_icon_64.png"  "${ICONSET_DIR}/icon_32x32@2x.png"; fi
    if [ -f "${ICON_SRC_DIR}/app_icon_128.png" ]; then cp "${ICON_SRC_DIR}/app_icon_128.png" "${ICONSET_DIR}/icon_128x128.png"; fi
    if [ -f "${ICON_SRC_DIR}/app_icon_256.png" ]; then cp "${ICON_SRC_DIR}/app_icon_256.png" "${ICONSET_DIR}/icon_128x128@2x.png"; fi
    if [ -f "${ICON_SRC_DIR}/app_icon_256.png" ]; then cp "${ICON_SRC_DIR}/app_icon_256.png" "${ICONSET_DIR}/icon_256x256.png"; fi
    if [ -f "${ICON_SRC_DIR}/app_icon_512.png" ]; then cp "${ICON_SRC_DIR}/app_icon_512.png" "${ICONSET_DIR}/icon_256x256@2x.png"; fi
    if [ -f "${ICON_SRC_DIR}/app_icon_512.png" ]; then cp "${ICON_SRC_DIR}/app_icon_512.png" "${ICONSET_DIR}/icon_512x512.png"; fi
    if iconutil -c icns "${ICONSET_DIR}" -o "${ICNS_PATH}"; then
        ICON_ARGS=(--icon "${ICNS_PATH}")
    else
        echo "WARNING: iconutil failed; continuing without custom icon." >&2
    fi
fi

# jlink で最小 JRE を構築 (DICOMweb / HTTPS / HTTP サーバー用モジュール含む)
"${JDK_HOME}/bin/jlink" \
    --module-path "${JDK_HOME}/jmods" \
    --add-modules java.base,java.desktop,java.logging,java.xml,java.sql,java.security.jgss,java.naming,java.datatransfer,java.prefs,java.scripting,java.management,java.net.http,jdk.httpserver,jdk.crypto.ec,jdk.unsupported,jdk.unsupported.desktop \
    --output "${JRE_DIR}" \
    --compress=zip-6 \
    --strip-debug \
    --no-man-pages \
    --no-header-files

# jpackage で .app バンドルを生成
"${JDK_HOME}/bin/jpackage" \
    --type app-image \
    --name OculusJJ \
    --app-version "${APP_VERSION}" \
    --input "${INPUT_DIR}" \
    --main-jar "${MAIN_JAR_NAME}" \
    --main-class com.oculus.jj.OculusJJApp \
    --runtime-image "${JRE_DIR}" \
    --dest "${STAGE_DIR}" \
    --mac-package-identifier com.oculus.jj \
    ${ICON_ARGS[@]+"${ICON_ARGS[@]}"} \
    --java-options "-Xmx8g" \
    --java-options "-Xdock:name=OculusJJ" \
    --java-options "--add-opens=java.desktop/javax.imageio.stream=ALL-UNNAMED" \
    --java-options "--add-opens=java.base/java.io=ALL-UNNAMED" \
    --java-options "--enable-native-access=ALL-UNNAMED"

APP_PATH="${STAGE_DIR}/OculusJJ.app"
if [ ! -d "${APP_PATH}" ]; then
    echo "ERROR: Expected app bundle not found at ${APP_PATH}" >&2
    exit 1
fi

# Finder 上の表示バージョンは元のプレリリース番号 (例: 0.8.5) を保持する
if [ -x /usr/libexec/PlistBuddy ] && [ -f "${APP_PATH}/Contents/Info.plist" ]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION#v}" "${APP_PATH}/Contents/Info.plist" || true
fi

# Apple Silicon では ad-hoc 署名が必須 (未署名バイナリは OS に強制終了される)
codesign --force --deep --sign - "${APP_PATH}"

# 未公証テストビルド用の初回起動手順メモを同梱
cat > "${STAGE_DIR}/README-macOS.txt" << 'README_EOF'
OculusJJ macOS (Apple Silicon / arm64) - Experimental Test Build
================================================================

This is an unsigned/unnotarized test build for Apple Silicon Macs (M1/M2/M3/M4).
Java installation is NOT required (JRE 21 is bundled inside OculusJJ.app).

How to install & launch for the first time:
1. Drag OculusJJ.app into the Applications folder.
2. Because this test build is not notarized by Apple, macOS Gatekeeper may block
   the first launch. If blocked, run this command once in Terminal:

       xattr -cr /Applications/OculusJJ.app

   Alternatively: System Settings -> Privacy & Security -> scroll down -> "Open Anyway".

Japanese / 日本語:
1. OculusJJ.app を「アプリケーション」フォルダにドラッグ＆ドロップします。
2. 未公証のテスト版のため初回起動時に「開発元を確認できない」等の警告が出た場合は、
   ターミナルで以下を1回実行してから起動してください:

       xattr -cr /Applications/OculusJJ.app

   （または「システム設定」→「プライバシーとセキュリティ」→「このまま開く」）

Please report back:
- Does the app launch?
- Can you import & open CT/MRI images?
- Does scrolling / WL/WW adjustment work smoothly?
- Does 3D Viewer (CPU / GPU) open without crashing?
README_EOF

# DMG 作成
mkdir -p "${DMG_SRC}"
cp -R "${APP_PATH}" "${DMG_SRC}/OculusJJ.app"
ln -s /Applications "${DMG_SRC}/Applications"
cp "${STAGE_DIR}/README-macOS.txt" "${DMG_SRC}/README-macOS.txt"

DMG_OUT="${OUT_DIR}/OculusJJ-${VERSION}-macos-arm64.dmg"
ZIP_OUT="${OUT_DIR}/OculusJJ-${VERSION}-macos-arm64.zip"
rm -f "${DMG_OUT}" "${ZIP_OUT}"

dmg_ok=0
for attempt in 1 2 3; do
    if hdiutil create \
        -volname "OculusJJ ${VERSION}" \
        -srcfolder "${DMG_SRC}" \
        -ov \
        -format UDZO \
        "${DMG_OUT}"; then
        dmg_ok=1
        break
    fi
    echo "WARNING: hdiutil create attempt ${attempt} failed; retrying in 3s..." >&2
    rm -f "${DMG_OUT}"
    sleep 3
done
if [ "${dmg_ok}" -ne 1 ]; then
    echo "ERROR: hdiutil create failed after 3 attempts." >&2
    exit 1
fi

# .app 単体 ZIP も作成
ditto -c -k --keepParent "${APP_PATH}" "${ZIP_OUT}"

echo "Created macOS ARM64 test archives:"
ls -lh "${DMG_OUT}" "${ZIP_OUT}"
