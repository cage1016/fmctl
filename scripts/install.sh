#!/bin/sh
set -eu

REPO="cage1016/fmctl"
INSTALL_DIR="${FMCTL_INSTALL_DIR:-$HOME/.local/bin}"
VERSION="${FMCTL_VERSION:-latest}"

if [ "$(uname -s)" != "Darwin" ]; then
  echo "Error: fmctl only supports macOS (Darwin)." >&2
  exit 1
fi

if [ "$VERSION" = "latest" ]; then
  TAG="$(curl -fsSL -H "Accept: application/vnd.github+json" "https://api.github.com/repos/${REPO}/releases/latest" \
    | sed -n 's/.*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  if [ -z "$TAG" ]; then
    echo "Error: Could not resolve latest release tag from https://github.com/${REPO}/releases" >&2
    exit 1
  fi
else
  case "$VERSION" in
    v*) TAG="$VERSION" ;;
    *)  TAG="v$VERSION" ;;
  esac
fi

ARCHIVE="fmctl-${TAG}-macos-universal.tar.gz"
BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "Downloading fmctl ${TAG}..."
curl -fsSL "${BASE_URL}/${ARCHIVE}" -o "${TMP_DIR}/${ARCHIVE}"
curl -fsSL "${BASE_URL}/checksums.txt" -o "${TMP_DIR}/checksums.txt"

EXPECTED_SHA="$(awk -v file="$ARCHIVE" '$2 == file { print $1 }' "${TMP_DIR}/checksums.txt")"
if [ -z "$EXPECTED_SHA" ]; then
  echo "Error: Could not find checksum for ${ARCHIVE} in checksums.txt" >&2
  exit 1
fi

ACTUAL_SHA="$(shasum -a 256 "${TMP_DIR}/${ARCHIVE}" | awk '{ print $1 }')"
if [ "$EXPECTED_SHA" != "$ACTUAL_SHA" ]; then
  echo "Error: Checksum mismatch for ${ARCHIVE}" >&2
  echo "  expected: ${EXPECTED_SHA}" >&2
  echo "  actual:   ${ACTUAL_SHA}" >&2
  exit 1
fi

tar -xzf "${TMP_DIR}/${ARCHIVE}" -C "${TMP_DIR}"
mkdir -p "${INSTALL_DIR}"
install -m 755 "${TMP_DIR}/fmctl" "${INSTALL_DIR}/fmctl"

echo "Installed $("${INSTALL_DIR}/fmctl" --version) to ${INSTALL_DIR}/fmctl"

case ":${PATH}:" in
  *":${INSTALL_DIR}:"*) ;;
  *)
    echo ""
    echo "Note: ${INSTALL_DIR} is not in your PATH. Add it to your shell profile:"
    echo "  export PATH=\"${INSTALL_DIR}:\$PATH\""
    ;;
esac
