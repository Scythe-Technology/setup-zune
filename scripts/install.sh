#!/bin/sh
set -eu

REPO="Scythe-Technology/zune"
GITHUB="https://github.com"
VERSION_INPUT="${ZUNE_VERSION:-${1:-latest}}"

if [ -z "${HOME:-}" ] || [ ! -d "$HOME" ]; then
  echo "error: HOME is not set or does not exist" >&2
  exit 1
fi

if command -v curl >/dev/null 2>&1; then
  DOWNLOADER="curl"
elif command -v wget >/dev/null 2>&1; then
  DOWNLOADER="wget"
else
  echo "error: curl or wget is required" >&2
  exit 1
fi

extract_zip() {
  if command -v unzip >/dev/null 2>&1; then
    unzip -q -o "$1" -d "$2"
  elif command -v bsdtar >/dev/null 2>&1; then
    bsdtar -xf "$1" -C "$2"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -m zipfile -e "$1" "$2"
  else
    echo "error: unzip (or bsdtar/python3) is required" >&2
    exit 1
  fi
}

OS=$(uname -s | tr '[:upper:]' '[:lower:]')
ARCH=$(uname -m)

case "$ARCH" in
  x86_64|amd64) ARCH="x86_64" ;;
  aarch64|arm64) ARCH="aarch64" ;;
  riscv64) ARCH="riscv64" ;;
  ppc64le|powerpc64le) ARCH="powerpc64le" ;;
  *) echo "error: unsupported architecture: $ARCH" >&2; exit 1 ;;
esac

case "$OS" in
  linux)
    ZUNE_OS="linux"
    if [ -e "/lib/ld-musl-$ARCH.so.1" ] || (command -v ldd >/dev/null 2>&1 && ldd --version 2>&1 | grep -qi musl); then
      PLATFORM="linux-$ARCH-musl"
    else
      PLATFORM="linux-$ARCH-gnu"
    fi
    ;;
  darwin)
    ZUNE_OS="macos"
    PLATFORM="macos-$ARCH-none"
    ;;
  freebsd)
    ZUNE_OS="freebsd"
    PLATFORM="freebsd-$ARCH-none"
    ;;
  openbsd)
    ZUNE_OS="openbsd"
    PLATFORM="openbsd-$ARCH-none"
    ;;
  netbsd)
    ZUNE_OS="netbsd"
    PLATFORM="netbsd-$ARCH-none"
    ;;
  *)
    echo "error: unsupported OS: $OS" >&2
    exit 1
    ;;
esac

if [ -z "$VERSION_INPUT" ] || [ "$VERSION_INPUT" = "latest" ]; then
  if [ "$DOWNLOADER" = "curl" ]; then
    REDIRECT_URL=$(curl -fsS --retry 3 --retry-delay 2 -o /dev/null -w '%{redirect_url}' "$GITHUB/$REPO/releases/latest")
  else
    REDIRECT_URL=$(wget -S --spider "$GITHUB/$REPO/releases/latest" 2>&1 | sed -n 's/^[[:space:]]*[Ll]ocation:[[:space:]]*//p' | tr -d '\r' | head -n 1)
  fi
  TAG=${REDIRECT_URL##*/tag/}
  TAG=${TAG%%\?*}
  TAG=${TAG%%#*}
  if [ -z "$REDIRECT_URL" ] || [ -z "$TAG" ] || [ "$TAG" = "$REDIRECT_URL" ]; then
    echo "error: failed to resolve latest zune release" >&2
    exit 1
  fi
else
  case "$VERSION_INPUT" in
    *[!A-Za-z0-9._+-]*|*..*)
      echo "error: invalid version: $VERSION_INPUT" >&2
      exit 1
      ;;
    [0-9]*)
      TAG="v$VERSION_INPUT"
      ;;
    *)
      TAG="$VERSION_INPUT"
      ;;
  esac
fi

VER_NO_V=${TAG#v}
MAJOR=${VER_NO_V%%.*}
REST=${VER_NO_V#*.}
MINOR=${REST%%.*}
if [ "$MAJOR" = "0" ] && [ "$REST" != "$VER_NO_V" ] && [ "$MINOR" -lt 6 ] 2>/dev/null; then
  ASSET_NAME="zune-${VER_NO_V}-${ZUNE_OS}-${ARCH}.zip"
else
  ASSET_NAME="zune-${PLATFORM}.zip"
fi

DOWNLOAD_URL="$GITHUB/$REPO/releases/download/$TAG/$ASSET_NAME"

ZUNE_DIR="$HOME/.zune"
RUNTIME_DIR="$ZUNE_DIR/runtime"
mkdir -p "$ZUNE_DIR"

TMPZIP=$(mktemp "$ZUNE_DIR/.zune-zip.XXXXXX") || exit 1
TMPDIR=$(mktemp -d "$ZUNE_DIR/.runtime.XXXXXX") || exit 1
trap 'rm -rf "$TMPZIP" "$TMPDIR"' EXIT

echo "Installing zune $TAG ($PLATFORM)..."
if [ "$DOWNLOADER" = "curl" ]; then
  curl -fsSL --retry 3 --retry-delay 2 -o "$TMPZIP" "$DOWNLOAD_URL"
else
  wget -q -O "$TMPZIP" "$DOWNLOAD_URL"
fi

extract_zip "$TMPZIP" "$TMPDIR"

if [ ! -f "$TMPDIR/zune" ]; then
  echo "error: binary not found inside archive" >&2
  exit 1
fi

chmod +x "$TMPDIR/zune"
rm -rf "$RUNTIME_DIR"
mv "$TMPDIR" "$RUNTIME_DIR"

if [ -d "$HOME/.local/bin" ]; then
  ln -sfn "$RUNTIME_DIR/zune" "$HOME/.local/bin/zune"
fi

if [ -n "${GITHUB_PATH:-}" ]; then
  printf '%s\n' "$RUNTIME_DIR" >> "$GITHUB_PATH"
fi

if [ -n "${GITHUB_OUTPUT:-}" ]; then
  printf 'version=%s\n' "$TAG" >> "$GITHUB_OUTPUT"
  printf 'path=%s\n' "$RUNTIME_DIR" >> "$GITHUB_OUTPUT"
fi

echo "Installed zune $TAG ($PLATFORM) to $RUNTIME_DIR"
