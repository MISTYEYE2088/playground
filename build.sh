#!/usr/bin/env bash
#
# Build the self-contained LanguageTool HTTPS server tarball.
#
# Produces: dist/languagetool-server-<version>-linux-x64.tar.gz
#
# By default this prefers committed intermediates under vendor/ so CI does not
# need a C++ toolchain or the large upstream downloads:
#   vendor/fasttext              prebuilt linux-x64 binary
#   vendor/lid.176.ftz           compressed fastText language-id model (~1 MB)
#   vendor/languagetool-en-zh.tgz  pruned LanguageTool tree (en+zh + stubs)
#
# Set BUILD_FULL=1 to download the fat LanguageTool zip, build fastText from
# source if needed, and ship all language modules (needs ≥4 GB RAM on target).
#
# The JRE is NOT bundled (installed via apt on the target).
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOWNLOADS="${ROOT}/downloads"
BUILD="${ROOT}/build"
DIST="${ROOT}/dist"
VENDOR="${ROOT}/vendor"

LT_VERSION="6.6"
LT_ZIP="LanguageTool-${LT_VERSION}.zip"
LT_URL="https://languagetool.org/download/${LT_ZIP}"
LT_SHA256="53600506b399bb5ffe1e4c8dec794fd378212f14aaf38ccef9b6f89314d11631"

# Compressed model (~917 KB). The full lid.176.bin (~126 MB) is only used when
# vendor/ is missing and BUILD_FULL=1 requests it via FASTTEXT_MODEL=bin.
FASTTEXT_MODEL_URL="https://dl.fbaipublicfiles.com/fasttext/supervised-models/lid.176.ftz"
FASTTEXT_MODEL_SHA256="8f3472cfe8738a7b6099e8e999c3cbfae0dcd15696aac7d7738a8039db603e83"
FASTTEXT_MODEL_NAME="lid.176.ftz"
FASTTEXT_GIT="https://github.com/facebookresearch/fastText.git"
FASTTEXT_REF="v0.9.2"

# Default ship set matches install.sh --languages default.
BUNDLE_LANGUAGES="${BUNDLE_LANGUAGES:-en,zh}"
BUILD_FULL="${BUILD_FULL:-0}"

STAGE_NAME="languagetool-server"
OUT="${DIST}/languagetool-server-${LT_VERSION}-linux-x64.tar.gz"

log() { printf '\033[1;36m[build]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[build:error]\033[0m %s\n' "$*" >&2; exit 1; }

need() { command -v "$1" >/dev/null || die "missing host tool: $1"; }

need curl
need tar
need sha256sum
need unzip

mkdir -p "${DOWNLOADS}" "${DIST}" "${VENDOR}"
rm -rf "${BUILD}"
mkdir -p "${BUILD}"

verify_sha() { # file expected
  local got; got="$(sha256sum "$1" | awk '{print $1}')"
  [[ "${got}" == "$2" ]] || die "checksum mismatch for $1: got ${got}, want $2"
}

# ---------------------------------------------------------------------------
# 1. LanguageTool tree
# ---------------------------------------------------------------------------
LT_DIR="${BUILD}/languagetool"
VENDOR_LT="${VENDOR}/languagetool-en-zh.tgz"

if [[ "${BUILD_FULL}" != "1" && -f "${VENDOR_LT}" ]]; then
  log "Using vendored LanguageTool tree (${VENDOR_LT}) ..."
  mkdir -p "${LT_DIR}"
  tar -xzf "${VENDOR_LT}" -C "${LT_DIR}"
else
  need unzip
  if [[ ! -f "${DOWNLOADS}/${LT_ZIP}" ]]; then
    log "Downloading LanguageTool ${LT_VERSION} (~252 MB) ..."
    curl -fL --retry 3 -o "${DOWNLOADS}/${LT_ZIP}.part" "${LT_URL}"
    mv "${DOWNLOADS}/${LT_ZIP}.part" "${DOWNLOADS}/${LT_ZIP}"
  fi
  log "Verifying LanguageTool checksum ..."
  verify_sha "${DOWNLOADS}/${LT_ZIP}" "${LT_SHA256}"

  log "Unzipping LanguageTool ..."
  unzip -q -o "${DOWNLOADS}/${LT_ZIP}" -d "${BUILD}/lt-unzip"
  SRC="$(find "${BUILD}/lt-unzip" -maxdepth 1 -type d -name 'LanguageTool-*' | head -n1)"
  [[ -n "${SRC}" ]] || die "could not find unzipped LanguageTool directory"
  mv "${SRC}" "${LT_DIR}"

  if [[ "${BUILD_FULL}" != "1" ]]; then
    log "Pruning LanguageTool to ${BUNDLE_LANGUAGES} ..."
    "${ROOT}/deploy/prune-languages.sh" "${LT_DIR}" "${BUNDLE_LANGUAGES}"
    log "Refreshing vendored LanguageTool archive ..."
    tar -C "${LT_DIR}" -czf "${VENDOR_LT}.part" .
    mv "${VENDOR_LT}.part" "${VENDOR_LT}"
    log "Wrote ${VENDOR_LT} ($(du -h "${VENDOR_LT}" | cut -f1))"
  fi
fi
[[ -f "${LT_DIR}/languagetool-server.jar" ]] || die "languagetool-server.jar missing in ${LT_DIR}"

# ---------------------------------------------------------------------------
# 2. fastText language-id model
# ---------------------------------------------------------------------------
if [[ -f "${VENDOR}/${FASTTEXT_MODEL_NAME}" ]]; then
  log "Using vendored ${FASTTEXT_MODEL_NAME}"
  cp -a "${VENDOR}/${FASTTEXT_MODEL_NAME}" "${DOWNLOADS}/${FASTTEXT_MODEL_NAME}"
elif [[ ! -f "${DOWNLOADS}/${FASTTEXT_MODEL_NAME}" ]]; then
  log "Downloading ${FASTTEXT_MODEL_NAME} ..."
  curl -fL --retry 3 -o "${DOWNLOADS}/${FASTTEXT_MODEL_NAME}.part" "${FASTTEXT_MODEL_URL}"
  mv "${DOWNLOADS}/${FASTTEXT_MODEL_NAME}.part" "${DOWNLOADS}/${FASTTEXT_MODEL_NAME}"
  cp -a "${DOWNLOADS}/${FASTTEXT_MODEL_NAME}" "${VENDOR}/${FASTTEXT_MODEL_NAME}"
fi
log "Verifying ${FASTTEXT_MODEL_NAME} checksum ..."
verify_sha "${DOWNLOADS}/${FASTTEXT_MODEL_NAME}" "${FASTTEXT_MODEL_SHA256}"

# ---------------------------------------------------------------------------
# 3. fastText binary
# ---------------------------------------------------------------------------
if [[ -x "${VENDOR}/fasttext" ]]; then
  log "Using vendored fasttext binary"
  cp -a "${VENDOR}/fasttext" "${DOWNLOADS}/fasttext"
elif [[ ! -x "${DOWNLOADS}/fasttext" ]]; then
  need git
  need g++
  need make
  log "Building fastText ${FASTTEXT_REF} binary ..."
  rm -rf "${BUILD}/fastText-src"
  git clone --depth 1 --branch "${FASTTEXT_REF}" "${FASTTEXT_GIT}" "${BUILD}/fastText-src"
  make -C "${BUILD}/fastText-src" -j"$(nproc)" CXX=g++ \
    CXXFLAGS="-pthread -std=c++11 -O3 -funroll-loops -static-libstdc++ -static-libgcc -include cstdint"
  cp "${BUILD}/fastText-src/fasttext" "${DOWNLOADS}/fasttext"
  cp -a "${DOWNLOADS}/fasttext" "${VENDOR}/fasttext"
fi
chmod +x "${DOWNLOADS}/fasttext"
log "fastText binary: $(file "${DOWNLOADS}/fasttext" | cut -d: -f2-)"

# ---------------------------------------------------------------------------
# 4. Assemble stage tree
# ---------------------------------------------------------------------------
STAGE="${BUILD}/${STAGE_NAME}"
log "Assembling bundle ..."
mkdir -p "${STAGE}/fasttext"
cp -a "${LT_DIR}" "${STAGE}/languagetool"
# If we used a vendored (already pruned) tree, ensure ENABLED_LANGUAGES is set.
if [[ ! -f "${STAGE}/languagetool/ENABLED_LANGUAGES" && "${BUILD_FULL}" != "1" ]]; then
  "${ROOT}/deploy/prune-languages.sh" "${STAGE}/languagetool" "${BUNDLE_LANGUAGES}" || true
fi
cp "${DOWNLOADS}/${FASTTEXT_MODEL_NAME}" "${STAGE}/fasttext/${FASTTEXT_MODEL_NAME}"
cp "${DOWNLOADS}/fasttext" "${STAGE}/fasttext/fasttext"
chmod +x "${STAGE}/fasttext/fasttext"
cp -a "${ROOT}/deploy/install.sh" "${STAGE}/install.sh"
cp -a "${ROOT}/deploy/uninstall.sh" "${STAGE}/uninstall.sh"
cp -a "${ROOT}/deploy/prune-languages.sh" "${STAGE}/prune-languages.sh"
cp -a "${ROOT}/deploy/templates" "${STAGE}/templates"
cp -a "${ROOT}/deploy/BUNDLE_README.md" "${STAGE}/README.md"
chmod +x "${STAGE}/install.sh" "${STAGE}/uninstall.sh" "${STAGE}/prune-languages.sh"
echo "LanguageTool ${LT_VERSION} (langs=${BUNDLE_LANGUAGES}) + fastText ${FASTTEXT_MODEL_NAME} | linux-x64 | built $(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${STAGE}/VERSION"

log "Generating SHA256SUMS ..."
( cd "${STAGE}" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS )

# ---------------------------------------------------------------------------
# 5. Tar it up
# ---------------------------------------------------------------------------
log "Creating ${OUT} ..."
rm -f "${OUT}"
tar -C "${BUILD}" -czf "${OUT}" "${STAGE_NAME}"
log "Done: ${OUT} ($(du -h "${OUT}" | cut -f1))"
