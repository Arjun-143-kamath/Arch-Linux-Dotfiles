#!/usr/bin/env bash

set -euo pipefail

# ============================================================
# ARK Native Screensaver Installer
# ============================================================

REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE_DIR="$REPO_DIR/external/omarchy-screensaver"
PREFIX="$HOME/.local"

DRY_RUN=false

case "${1:-}" in
"")
  ;;
--dry-run)
  DRY_RUN=true
  ;;
*)
  echo "ERROR: Unknown option: $1" >&2
  echo "Usage: $0 [--dry-run]" >&2
  exit 1
  ;;
esac

info() {
  printf '\n\033[1;34m==> %s\033[0m\n' "$1"
}

error() {
  printf '\n\033[1;31mERROR: %s\033[0m\n' "$1" >&2
  exit 1
}

# ============================================================
# VALIDATE SOURCE
# ============================================================

if [[ ! -d "$SOURCE_DIR" ]]; then
  error "Screensaver source not found: $SOURCE_DIR"
fi

SOURCE_REAL_PATH="$(cd -- "$SOURCE_DIR" && pwd -P)"

SOURCE_GIT_ROOT="$(
  git -C "$SOURCE_DIR" rev-parse --show-toplevel 2>/dev/null || true
)"

if [[ "$SOURCE_GIT_ROOT" != "$SOURCE_REAL_PATH" ]]; then
  error "Screensaver submodule is not initialized correctly.
Run: git -C \"$REPO_DIR\" submodule update --init --recursive"
fi

SCREENSAVER_COMMIT="$(git -C "$SOURCE_DIR" rev-parse HEAD)"

# ============================================================
# DRY RUN
# ============================================================

if [[ "$DRY_RUN" == true ]]; then
  info "Screensaver build preview"

  echo "  Source: $SOURCE_DIR"
  echo "  Commit: $SCREENSAVER_COMMIT"
  echo "  Prefix: $PREFIX"

  echo
  echo "  Required build dependencies:"
  echo "    rust, pkgconf, libxkbcommon, base-devel"

  echo
  echo "[DRY-RUN] Would execute:"
  echo "  make -C \"$SOURCE_DIR\" install PREFIX=\"$PREFIX\""

  exit 0
fi

# ============================================================
# VALIDATE BUILD DEPENDENCIES
# ============================================================

info "Checking build dependencies"

for command_name in make cargo rustc pkg-config; do
  if ! command -v "$command_name" >/dev/null 2>&1; then
    error "Required command not found: $command_name"
  fi

  echo "  ✓ $command_name"
done

if ! pkg-config --exists xkbcommon; then
  error "libxkbcommon development files are unavailable."
fi

echo "  ✓ xkbcommon"

# ============================================================
# BUILD AND INSTALL
# ============================================================

info "Building native screensaver"

echo "  Source: $SOURCE_DIR"
echo "  Commit: $SCREENSAVER_COMMIT"
echo "  Prefix: $PREFIX"

make -C "$SOURCE_DIR" install PREFIX="$PREFIX"

# ============================================================
# VERIFY INSTALLATION
# ============================================================

INSTALLED_BINARY="$PREFIX/bin/omarchy-launch-screensaver"

if [[ ! -x "$INSTALLED_BINARY" ]]; then
  error "Build finished, but the executable was not installed."
fi

info "Screensaver installed successfully"

echo "  Executable: $INSTALLED_BINARY"
echo "  Version: $("$INSTALLED_BINARY" --help | head -n 1)"
