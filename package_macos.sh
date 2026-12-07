#!/usr/bin/env bash
# Package a local Qt 6 build of Nunchuk.app into a .dmg that opens on this Mac.
#
# Runs upstream's reproducible-builds/package_macos.sh (macdeployqt, HWI,
# rpath fixes, single-arch thinning), then re-signs the bundle ad-hoc:
# upstream's sign_macos.sh needs a Developer ID, and Apple Silicon refuses to
# load the frameworks macdeployqt rewrote until they are signed again.
#
# Usage: ./package_macos.sh [path/to/Nunchuk.app]
#   QT_ROOT     Qt 6.9.3 macOS kit (default: ~/Qt/6.9.3/macos)
#   OUTPUT_DIR  where upstream's payload goes (default: next to the app)
#   DMG         output image (default: next to the app)
# Requires create-dmg (brew install create-dmg).
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="${1:-${PROJECT_DIR}/build/Nunchuk.app}"
APP="$(cd "$(dirname "${APP}")" && pwd)/$(basename "${APP}")"
BUILD_DIR="$(dirname "${APP}")"
QT_ROOT="${QT_ROOT:-${HOME}/Qt/6.9.3/macos}"
ARCH="${ARCH:-$(uname -m)}"
OUTPUT_DIR="${OUTPUT_DIR:-${BUILD_DIR}/package}"
DMG="${DMG:-${BUILD_DIR}/Nunchuk-dev-macos.dmg}"

if [[ ! -x "${QT_ROOT}/bin/macdeployqt" ]]; then
  echo "error: ${QT_ROOT}/bin/macdeployqt not found. Set QT_ROOT to the Qt 6 macOS kit." >&2
  exit 1
fi
if ! command -v create-dmg >/dev/null 2>&1; then
  echo "error: create-dmg not found. Install: brew install create-dmg" >&2
  exit 1
fi
if [[ ! -x "${APP}/Contents/MacOS/Nunchuk" ]]; then
  echo "error: ${APP} is not a built Nunchuk.app." >&2
  exit 1
fi

work_dir="$(mktemp -d)"
trap 'rm -rf -- "${work_dir}"' EXIT

echo "==> Downloading the pinned HWI"
bash "${PROJECT_DIR}/reproducible-builds/download_hwi.sh" mac "${ARCH}" "${work_dir}/hwi"

echo "==> Running reproducible-builds/package_macos.sh"
mkdir -p "${OUTPUT_DIR}"
APP_PATH="${APP}" \
HWI_BINARY="${work_dir}/hwi" \
PROJECT_DIR="${PROJECT_DIR}" \
QT_ROOT="${QT_ROOT}" \
OUTPUT_DIR="${OUTPUT_DIR}" \
ARCH="${ARCH}" \
TAG="${TAG:-0.0.0-dev}" \
SOURCE_DATE_EPOCH="${SOURCE_DATE_EPOCH:-$(git -C "${PROJECT_DIR}" log -1 --pretty=%ct)}" \
  bash "${PROJECT_DIR}/reproducible-builds/package_macos.sh"

echo "==> Re-signing bundle (ad-hoc)"
codesign --force --deep --sign - "${APP}"
codesign --verify --deep --strict "${APP}"

echo "==> Checking for libraries loaded from outside the bundle"
# otool -L prints the file name, then for a dylib its own install name, then
# its LOAD dependencies. Only the dependencies matter.
leaks=""
while IFS= read -r -d '' file; do
  skip=1
  [[ "${file}" == *.dylib ]] && skip=2
  deps="$(otool -L "${file}" 2>/dev/null | tail -n +$((skip + 1)) | awk '{print $1}' \
    | grep -v -E '^(@|/System/Library/|/usr/lib/)' || true)"
  if [[ -n "${deps}" ]]; then
    leaks+="${file}:"$'\n'"${deps}"$'\n'
  fi
done < <(find "${APP}" -type f \( -name '*.dylib' -o -path '*/Contents/MacOS/*' \) -print0)
if [[ -n "${leaks}" ]]; then
  echo "error: the bundle still loads libraries from this machine:" >&2
  echo "${leaks}" >&2
  exit 1
fi

echo "==> Building ${DMG}"
rm -f "${DMG}"
# --skip-jenkins leaves Finder out: its window-layout step opened the mounted
# image and, while testing this script, the app ended up launched from it.
create-dmg \
  --volname "Nunchuk" \
  --skip-jenkins \
  --app-drop-link 400 180 \
  --no-internet-enable \
  "${DMG}" \
  "${APP}"

echo "==> Done: ${DMG}"
