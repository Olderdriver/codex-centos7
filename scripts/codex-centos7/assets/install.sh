#!/usr/bin/env bash
set -euo pipefail

SCRIPT_PATH="${BASH_SOURCE[0]}"
if command -v readlink >/dev/null 2>&1; then
  RESOLVED_PATH="$(readlink -f "$SCRIPT_PATH" 2>/dev/null || true)"
  if [ -n "$RESOLVED_PATH" ]; then
    SCRIPT_PATH="$RESOLVED_PATH"
  fi
fi
BUNDLE_DIR="$(cd "$(dirname "$SCRIPT_PATH")" && pwd)"

PREFIX="$HOME/.local/bin"
FORCE_CONFIG=0
FORCE_RG=0

usage() {
  cat <<'EOF'
Usage: ./install.sh [OPTIONS]

Install symlinks for the bundled codex (and static rg) without root privileges,
and initialize ~/.codex/config.toml (or $CODEX_HOME/config.toml) if missing.

Options:
  --prefix DIR     Target bin directory for symlinks (default: ~/.local/bin)
  --force-config   Overwrite existing config.toml (backs up previous file first)
  --force-rg       Replace existing regular rg binary in --prefix with bundled rg
  -h, --help       Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --prefix)
      if [ "$#" -lt 2 ]; then
        echo "error: --prefix requires a directory argument" >&2
        exit 2
      fi
      PREFIX="$2"
      shift 2
      ;;
    --force-config)
      FORCE_CONFIG=1
      shift
      ;;
    --force-rg)
      FORCE_RG=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

mkdir -p "$PREFIX"
ln -sfn "$BUNDLE_DIR/bin/codex" "$PREFIX/codex"
echo "[ok] Linked $PREFIX/codex -> $BUNDLE_DIR/bin/codex"

if [ ! -e "$PREFIX/rg" ] || [ -L "$PREFIX/rg" ] || [ "$FORCE_RG" = "1" ]; then
  ln -sfn "$BUNDLE_DIR/bin/rg" "$PREFIX/rg"
  echo "[ok] Linked $PREFIX/rg -> $BUNDLE_DIR/bin/rg"
else
  echo "[skip] $PREFIX/rg already exists as a regular file (pass --force-rg to replace)"
fi

TARGET_CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
TARGET_CONFIG="$TARGET_CODEX_HOME/config.toml"
mkdir -p "$TARGET_CODEX_HOME"

if [ ! -e "$TARGET_CONFIG" ]; then
  cp "$BUNDLE_DIR/config.toml.example" "$TARGET_CONFIG"
  echo "[ok] Initialized $TARGET_CONFIG"
elif [ "$FORCE_CONFIG" = "1" ]; then
  BACKUP="$TARGET_CONFIG.bak.$(date +%Y%m%d%H%M%S)"
  cp "$TARGET_CONFIG" "$BACKUP"
  cp "$BUNDLE_DIR/config.toml.example" "$TARGET_CONFIG"
  echo "[ok] Backed up previous config to $BACKUP and wrote $TARGET_CONFIG"
else
  echo "[keep] Existing $TARGET_CONFIG untouched (pass --force-config to overwrite)"
fi

case ":${PATH:-}:" in
  *":$PREFIX:"*)
    echo "[ok] $PREFIX is already in PATH"
    ;;
  *)
    echo ""
    echo "Add $PREFIX to your PATH (for example in ~/.bashrc):"
    echo "  export PATH=\"$PREFIX:\$PATH\""
    ;;
esac

echo ""
echo "Next steps:"
echo "  1) Run self-check:    $BUNDLE_DIR/check.sh"
echo "  2) Authenticate:      printenv OPENAI_API_KEY | codex login --with-api-key  (or: codex login --device-auth)"
echo "  3) Launch Codex CLI:  codex"
