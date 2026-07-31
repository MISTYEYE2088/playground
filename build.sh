#!/usr/bin/env bash
#
# Build the self-contained LanguageTool HTTPS server tarball.
#
# Produces: dist/languagetool-server-<version>-linux-x64.tar.gz containing
#   - LanguageTool 6.6 (fat: server jar + all language models)
#   - fastText binary (built here) + lid.176.bin language-id model
#   - install.sh / uninstall.sh / templates / README
#
# The JRE is NOT bundled (installed via apt on the target, per operator choice).
#
# Host build requirements: bash, curl, unzip, git, g++, make, tar, sha256sum.
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DOWNLOADS="${ROOT}/downloads"
BUILD="${ROOT}/build"
DIST="${ROOT}/dist"

LT_VERSION="6.6"
LT_ZIP="LanguageTool-${LT_VERSION}.zip"
LT_URL="https://languagetool.org/download/${LT_ZIP}"
LT_SHA256="53600506b399bb5ffe1e4c8dec794fd378212f14aaf38ccef9b6f89314d11631"

FASTTEXT_MODEL_URL="https://dl.fbaipublicfiles.com/fasttext/supervised-models/lid.176.bin"
FASTTEXT_MODEL_SHA256="7e69ec5451bc261cc7844e49e4792a85d7f09c06789ec800fc4a44aec362764e"
FASTTEXT_GIT="https://github.com/facebookresearch/fastText.git"
FASTTEXT_REF="v0.9.2"

STAGE_NAME="languagetool-server"
OUT="${DIST}/languagetool-server-${LT_VERSION}-linux-x64.tar.gz"

log() { printf '\033[1;36m[build]\033[0m %s\n' "$*"; }
die() { printf '\033[1;31m[build:error]\033[0m %s\n' "$*" >&2; exit 1; }

for t in curl unzip git g++ make tar sha256sum; do
  command -v "$t" >/dev/null || die "missing host tool: $t"
done

mkdir -p "${DOWNLOADS}" "${DIST}"
rm -rf "${BUILD}"
mkdir -p "${BUILD}"

verify_sha() { # file expected
  local got; got="$(sha256sum "$1" | awk '{print $1}')"
  [[ "${got}" == "$2" ]] || die "checksum mismatch for $1: got ${got}, want $2"
}

# ---------------------------------------------------------------------------
# 1. LanguageTool 6.6
# ---------------------------------------------------------------------------
if [[ ! -f "${DOWNLOADS}/${LT_ZIP}" ]]; then
  log "Downloading LanguageTool ${LT_VERSION} (~252 MB) ..."
  curl -fL --retry 3 -o "${DOWNLOADS}/${LT_ZIP}.part" "${LT_URL}"
  mv "${DOWNLOADS}/${LT_ZIP}.part" "${DOWNLOADS}/${LT_ZIP}"
fi
log "Verifying LanguageTool checksum ..."
verify_sha "${DOWNLOADS}/${LT_ZIP}" "${LT_SHA256}"

log "Unzipping LanguageTool ..."
unzip -q -o "${DOWNLOADS}/${LT_ZIP}" -d "${BUILD}/lt-unzip"
LT_DIR="$(find "${BUILD}/lt-unzip" -maxdepth 1 -type d -name 'LanguageTool-*' | head -n1)"
[[ -n "${LT_DIR}" ]] || die "could not find unzipped LanguageTool directory"
[[ -f "${LT_DIR}/languagetool-server.jar" ]] || die "languagetool-server.jar missing in ${LT_DIR}"

# ---------------------------------------------------------------------------
# 2. fastText model
# ---------------------------------------------------------------------------
if [[ ! -f "${DOWNLOADS}/lid.176.bin" ]]; then
  log "Downloading fastText model lid.176.bin (~131 MB) ..."
  curl -fL --retry 3 -o "${DOWNLOADS}/lid.176.bin.part" "${FASTTEXT_MODEL_URL}"
  mv "${DOWNLOADS}/lid.176.bin.part" "${DOWNLOADS}/lid.176.bin"
fi
log "Verifying fastText model checksum ..."
verify_sha "${DOWNLOADS}/lid.176.bin" "${FASTTEXT_MODEL_SHA256}"

# ---------------------------------------------------------------------------
# 3. fastText binary (built statically-ish for forward compatibility)
# ---------------------------------------------------------------------------
if [[ ! -x "${DOWNLOADS}/fasttext" ]]; then
  log "Building fastText ${FASTTEXT_REF} binary ..."
  rm -rf "${BUILD}/fastText-src"
  git clone --depth 1 --branch "${FASTTEXT_REF}" "${FASTTEXT_GIT}" "${BUILD}/fastText-src"
  # Force g++ (on some distros `c++` is clang without libstdc++ headers) and
  # force-include <cstdint>: fastText 0.9.2 predates GCC 13's stricter headers.
  # Static libstdc++/libgcc keeps the binary forward-compatible across distros.
  make -C "${BUILD}/fastText-src" -j"$(nproc)" CXX=g++ \
    CXXFLAGS="-pthread -std=c++11 -O3 -funroll-loops -static-libstdc++ -static-libgcc -include cstdint"
  cp "${BUILD}/fastText-src/fasttext" "${DOWNLOADS}/fasttext"
fi
log "fastText binary: $(file "${DOWNLOADS}/fasttext" | cut -d: -f2-)"

# ---------------------------------------------------------------------------
# 4. Assemble stage tree
# ---------------------------------------------------------------------------
STAGE="${BUILD}/${STAGE_NAME}"
log "Assembling bundle ..."
mkdir -p "${STAGE}/fasttext"
cp -a "${LT_DIR}" "${STAGE}/languagetool"
cp "${DOWNLOADS}/lid.176.bin" "${STAGE}/fasttext/lid.176.bin"
cp "${DOWNLOADS}/fasttext" "${STAGE}/fasttext/fasttext"
chmod +x "${STAGE}/fasttext/fasttext"
cp -a "${ROOT}/deploy/install.sh" "${STAGE}/install.sh"
cp -a "${ROOT}/deploy/uninstall.sh" "${STAGE}/uninstall.sh"
cp -a "${ROOT}/deploy/prune-languages.sh" "${STAGE}/prune-languages.sh"
cp -a "${ROOT}/deploy/templates" "${STAGE}/templates"
cp -a "${ROOT}/deploy/BUNDLE_README.md" "${STAGE}/README.md"
chmod +x "${STAGE}/install.sh" "${STAGE}/uninstall.sh" "${STAGE}/prune-languages.sh"
echo "LanguageTool ${LT_VERSION} + fastText lid.176 | linux-x64 | built $(date -u +%Y-%m-%dT%H:%M:%SZ)" > "${STAGE}/VERSION"

log "Generating SHA256SUMS ..."
( cd "${STAGE}" && find . -type f ! -name SHA256SUMS -print0 | sort -z | xargs -0 sha256sum > SHA256SUMS )

# ---------------------------------------------------------------------------
# 5. Tar it up
# ---------------------------------------------------------------------------
log "Creating ${OUT} ..."
rm -f "${OUT}"
tar -C "${BUILD}" -czf "${OUT}" "${STAGE_NAME}"
log "Done: ${OUT} ($(du -h "${OUT}" | cut -f1))"
