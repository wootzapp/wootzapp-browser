#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "${SCRIPT_DIR}/.." && pwd)"
BUILD_DIR="${SCRIPT_DIR}/build"
IMAGE_NAME="${CHROMIUM_IMAGE_NAME:-wootzapp/w8-core:local}"

if [ "$#" -ne 1 ]; then
  echo "Usage: $0 /path/to/chromium/src" >&2
  exit 2
fi

if ! CHROMIUM_SOURCE_DIR="$(cd -- "$1" 2>/dev/null && pwd)"; then
  echo "Chromium source directory does not exist: $1" >&2
  exit 1
fi

RELEASE_DIR="${CHROMIUM_SOURCE_DIR}/out/Release"
if [ ! -x "${RELEASE_DIR}/chrome" ]; then
  echo "Missing Release browser: ${RELEASE_DIR}/chrome" >&2
  echo "Build it with: autoninja -C out/Release chrome" >&2
  exit 1
fi

for command_name in docker rsync; do
  if ! command -v "${command_name}" >/dev/null 2>&1; then
    echo "Required command not found: ${command_name}" >&2
    exit 1
  fi
done

GN_BIN="$(command -v gn || true)"
if [ -z "${GN_BIN}" ] && [ -x "${CHROMIUM_SOURCE_DIR}/buildtools/linux64/gn" ]; then
  GN_BIN="${CHROMIUM_SOURCE_DIR}/buildtools/linux64/gn"
fi
if [ -z "${GN_BIN}" ]; then
  echo "gn was not found. Add depot_tools to PATH." >&2
  exit 1
fi

rm -rf -- "${BUILD_DIR}"
mkdir -p "${BUILD_DIR}"

echo "Staging Chromium runtime files from ${RELEASE_DIR}"
(
  cd "${CHROMIUM_SOURCE_DIR}"
  "${GN_BIN}" desc out/Release //chrome:chrome runtime_deps \
    | rsync -aR --files-from=- out/Release/ "${BUILD_DIR}/"
)

if [ ! -x "${BUILD_DIR}/chrome" ]; then
  echo "The staged payload does not contain an executable chrome binary." >&2
  exit 1
fi

"${BUILD_DIR}/chrome" --version
du -sh "${BUILD_DIR}"

VCS_REF="$(git -C "${REPO_ROOT}" rev-parse HEAD 2>/dev/null || echo unknown)"
docker build \
  --build-context "agent_browser=${REPO_ROOT}/agent-browser" \
  --build-arg "VCS_REF=${VCS_REF}" \
  --tag "${IMAGE_NAME}" \
  --file "${SCRIPT_DIR}/Dockerfile" \
  "${SCRIPT_DIR}"

docker image inspect "${IMAGE_NAME}" \
  --format 'Built {{.RepoTags}} ({{.Id}})'
docker run --rm --entrypoint agent-browser "${IMAGE_NAME}" --version
