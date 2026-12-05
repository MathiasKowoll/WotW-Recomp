#!/bin/bash
#
# Builds the macOS distribution of WotW Recomp (after DOOM-Recomp's build_installer.sh, MIT):
#
#   WotW-Recomp-macOS.dmg
#     Install WotW Recomp.app   installer wizard (Installer.swift) carrying
#       source/                   this project's source (git ls-files) - no game files
#       source/framework/         Recomp-Framework's source (git ls-files, without its submodules: DXVK comes prebuilt)
#       source/prebuilt/kosmickrisp   the KosmicKrisp Vulkan driver built from Mesa (make kosmickrisp)
#       source/prebuilt/dxvk      DXVK's d3d11.dll and dxgi.dll (make dxvk-win64) and d3d11warm.dll, Windows DLLs
#                                 built from open source with MinGW; the installer translates them
#     License.txt
#
# The installer builds the game on the user's Mac from their own copy of Ori and the Will of the Wisps, by running
# scripts/build.sh, which then compiles the game's shaders (scripts/compile_shaders.sh).
#
# Requirements: Xcode Command Line Tools (swiftc, git), build/kosmickrisp (make kosmickrisp, or make
# kosmickrisp-stage after a build) and dxvk/ (make dxvk-win64 dxvk/d3d11warm.dll).
# Usage: setup/macos/build_installer.sh [output dir]

set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SETUP="${ROOT}/setup/macos"
OUT="${1:-${ROOT}/build-macos-dist}"
STAGE="${OUT}/stage"
MIN_MACOS="26.0"   # the runtime and KosmicKrisp need a current macOS
FW="$(cd "${FW:-${ROOT}/../Recomp-Framework-wotw}" && pwd)"   # the framework checkout (the Makefile's FW)

APP_NAME="WotW Recomp"
INSTALLER="${STAGE}/dmg/Install ${APP_NAME}.app"
DMG="${OUT}/WotW-Recomp-macOS.dmg"
SRC="${INSTALLER}/Contents/Resources/source"

die() { echo "error: $*" >&2; exit 1; }

git -C "${ROOT}" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "run this from a git checkout"
git -C "${FW}" rev-parse --is-inside-work-tree >/dev/null 2>&1 || die "the framework (${FW}) is not a git checkout"
[[ -f "${ROOT}/build/kosmickrisp/kosmickrisp_icd.json" ]] || die "build/kosmickrisp is missing: run 'make kosmickrisp' first"
! otool -L "${ROOT}"/build/kosmickrisp/*.dylib | grep -Eq '^[[:space:]]+/(opt/homebrew|usr/local)/' ||
    die "build/kosmickrisp links Homebrew libraries: run 'make kosmickrisp-stage'"
for f in dxgi d3d11 d3d11warm; do [[ -f "${ROOT}/dxvk/$f.dll" ]] || die "dxvk/$f.dll is missing: run 'make dxvk-win64 dxvk/d3d11warm.dll'"; done
VERSION="$(git -C "${ROOT}" describe --tags --always 2>/dev/null || echo 0.1)"
VERSION="${VERSION#v}"

rm -rf "${STAGE}"
mkdir -p "${INSTALLER}/Contents/MacOS" "${SRC}/framework"

# Only tracked files: the repositories never contain game code or data.
copy_tracked() {   # <repo> <destination>
    (cd "$1" && git ls-files | while read -r f; do
        [[ -d "$f" || ! -e "$f" ]] && continue   # submodules (folders) and files deleted in the work tree
        mkdir -p "$2/$(dirname "$f")"
        cp -p "$f" "$2/$f"
    done)
}
copy_tracked "${ROOT}" "${SRC}"
copy_tracked "${FW}" "${SRC}/framework"
# Prebuilt open-source parts: the Vulkan driver (Mesa, MIT; the Khronos loader and SPIRV-Tools, Apache-2.0) and
# DXVK (zlib licence) with the warm-up module (this project's own code)
mkdir -p "${SRC}/prebuilt/dxvk"
cp -R "${ROOT}/build/kosmickrisp" "${SRC}/prebuilt/kosmickrisp"
cp "${ROOT}"/dxvk/{dxgi,d3d11,d3d11warm}.dll "${SRC}/prebuilt/dxvk/"
cp "${FW}/third_party/dxvk/LICENSE" "${SRC}/prebuilt/dxvk/LICENSE-dxvk" 2>/dev/null || true

sed -e "s/@VERSION@/${VERSION}/g" -e "s/@MIN_MACOS@/${MIN_MACOS}/g" "${SETUP}/InstallerInfo.plist" > "${INSTALLER}/Contents/Info.plist"
xcrun swiftc -O -swift-version 5 -target "arm64-apple-macos${MIN_MACOS}" "${SETUP}/Installer.swift" -o "${INSTALLER}/Contents/MacOS/installer"
[[ -f "${SETUP}/WelcomeImage.png" ]] && cp "${SETUP}/WelcomeImage.png" "${INSTALLER}/Contents/Resources/"
# The installer's icon, from docs/logo.png when the project has one (256 x 256; the game's own art is not shipped)
if [[ -f "${ROOT}/docs/logo.png" ]]; then
    ICONSET="${STAGE}/AppIcon.iconset"
    rm -rf "${ICONSET}" && mkdir -p "${ICONSET}"
    for size in 16 32 128 256; do
        sips -z "${size}" "${size}" "${ROOT}/docs/logo.png" --out "${ICONSET}/icon_${size}x${size}.png" >/dev/null
        [[ ${size} -le 128 ]] && sips -z $((size * 2)) $((size * 2)) "${ROOT}/docs/logo.png" --out "${ICONSET}/icon_${size}x${size}@2x.png" >/dev/null
    done
    iconutil -c icns "${ICONSET}" -o "${INSTALLER}/Contents/Resources/AppIcon.icns"
fi

# Ad hoc signature: Apple Silicon only runs signed code. Distribution outside this Mac
# needs a Developer ID signature and notarization; set SIGN_ID to use one.
SIGN_ID="${SIGN_ID:--}"
SIGN_OPTS=()
[[ "${SIGN_ID}" != "-" ]] && SIGN_OPTS=(--options runtime --timestamp)
# Notarization checks every Mach-O in the DMG, the prebuilt libraries in source/ too, so they are signed first. The
# build signs its own copies again (ad hoc) when it puts them in the app.
if [[ "${SIGN_ID}" != "-" ]]; then
    for lib in "${SRC}"/prebuilt/*/*.dylib; do codesign --force --sign "${SIGN_ID}" "${SIGN_OPTS[@]}" "${lib}"; done
fi
codesign --force --sign "${SIGN_ID}" "${SIGN_OPTS[@]+"${SIGN_OPTS[@]}"}" "${INSTALLER}"

[[ -f "${ROOT}/LICENSE" ]] && cp "${ROOT}/LICENSE" "${STAGE}/dmg/License.txt"
rm -f "${DMG}"
hdiutil create -volname "${APP_NAME}" -srcfolder "${STAGE}/dmg" -ov -format UDZO "${DMG}" >/dev/null
[[ "${SIGN_ID}" != "-" ]] && codesign --sign "${SIGN_ID}" --timestamp "${DMG}"
echo "Created ${DMG}"
# With SIGN_ID set, notarize and staple it:
#   xcrun notarytool submit "${DMG}" --keychain-profile <profile> --wait && xcrun stapler staple "${DMG}"
