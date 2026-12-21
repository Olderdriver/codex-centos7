# Source this file to add the bundled codex and rg to PATH in the current shell:
#   source ./env.sh

if [ -n "${BASH_SOURCE[0]:-}" ]; then
  _CODEX_ENV_SCRIPT="${BASH_SOURCE[0]}"
elif [ -n "${ZSH_VERSION:-}" ]; then
  _CODEX_ENV_SCRIPT="${(%):-%N}"
else
  _CODEX_ENV_SCRIPT="$0"
fi

if command -v readlink >/dev/null 2>&1; then
  _CODEX_ENV_RESOLVED="$(readlink -f "$_CODEX_ENV_SCRIPT" 2>/dev/null || true)"
  if [ -n "$_CODEX_ENV_RESOLVED" ]; then
    _CODEX_ENV_SCRIPT="$_CODEX_ENV_RESOLVED"
  fi
fi

_CODEX_BUNDLE_DIR="$(cd "$(dirname "$_CODEX_ENV_SCRIPT")" && pwd)"
_CODEX_BIN_DIR="$_CODEX_BUNDLE_DIR/bin"

case ":${PATH:-}:" in
  *":$_CODEX_BIN_DIR:"*) ;;
  *) export PATH="$_CODEX_BIN_DIR${PATH:+:$PATH}" ;;
esac

unset _CODEX_ENV_SCRIPT _CODEX_ENV_RESOLVED _CODEX_BUNDLE_DIR _CODEX_BIN_DIR
