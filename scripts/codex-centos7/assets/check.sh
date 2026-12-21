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
EXPECTED_ARCH="{{ARCH}}"

RUN_DOCTOR=0
if [ "${1:-}" = "--doctor" ]; then
  RUN_DOCTOR=1
fi

FAILS=0

echo "=== Host Environment ==="
OS_NAME="$(uname -s)"
ARCH_NAME="$(uname -m)"
KERNEL_VER="$(uname -r)"
echo "OS/Arch/Kernel: $OS_NAME / $ARCH_NAME / $KERNEL_VER"
if [ -r /etc/redhat-release ]; then
  echo "Release:        $(cat /etc/redhat-release)"
elif [ -r /etc/os-release ]; then
  echo "Release:        $(grep -m1 '^PRETTY_NAME=' /etc/os-release | cut -d= -f2- | tr -d '"')"
fi
if command -v ldd >/dev/null 2>&1; then
  echo "Host ldd:       $(ldd --version 2>&1 | head -n 1 || true)"
fi

if [ "$OS_NAME" != "Linux" ] || [ "$ARCH_NAME" != "$EXPECTED_ARCH" ]; then
  echo "[FAIL] This bundle targets Linux $EXPECTED_ARCH (detected: $OS_NAME $ARCH_NAME)"
  FAILS=$((FAILS + 1))
else
  echo "[OK] Target platform matches Linux $EXPECTED_ARCH"
fi

echo ""
echo "=== Bundled Static Binary Audit ==="
BINARIES=(
  "package/bin/codex"
  "package/bin/codex-code-mode-host"
  "package/bin/codex-exec-server"
  "package/codex-path/rg"
  "package/codex-resources/bwrap"
)

for rel in "${BINARIES[@]}"; do
  full="$BUNDLE_DIR/$rel"
  if [ ! -e "$full" ]; then
    # bwrap or helper binaries may be absent on some releases; only codex and rg are strictly required.
    case "$rel" in
      package/bin/codex|package/codex-path/rg)
        echo "[FAIL] Required binary missing: $rel"
        FAILS=$((FAILS + 1))
        ;;
      *)
        echo "[INFO] Optional helper not present: $rel"
        ;;
    esac
    continue
  fi
  if [ ! -x "$full" ]; then
    echo "[FAIL] Binary is not executable: $rel"
    FAILS=$((FAILS + 1))
    continue
  fi

  STATIC_OK=1
  if command -v readelf >/dev/null 2>&1; then
    if readelf -l "$full" 2>/dev/null | grep -q 'INTERP'; then
      echo "[FAIL] Dynamic interpreter found in $rel"
      STATIC_OK=0
    elif readelf -d "$full" 2>/dev/null | grep -q '(NEEDED)'; then
      echo "[FAIL] Dynamic shared library dependency found in $rel"
      STATIC_OK=0
    fi
  elif command -v ldd >/dev/null 2>&1; then
    LDD_OUT="$(ldd "$full" 2>&1 || true)"
    case "$LDD_OUT" in
      *"not a dynamic executable"*|*"statically linked"*)
        ;;
      *)
        # glibc 2.17 ldd prints only linux-vdso.so.1 for static-pie executables.
        NON_VDSO="$(echo "$LDD_OUT" | grep -Ev '^[[:space:]]*(linux-vdso\.so\.1|$)' || true)"
        if [ -n "$NON_VDSO" ]; then
          echo "[FAIL] Unexpected dynamic dependency in $rel: $NON_VDSO"
          STATIC_OK=0
        fi
        ;;
    esac
  fi

  if [ "$STATIC_OK" = "1" ]; then
    echo "[OK] $rel (static musl, zero glibc dependency)"
  else
    FAILS=$((FAILS + 1))
  fi
done

echo ""
echo "=== Bundled CA & Metadata ==="
if [ -r "$BUNDLE_DIR/certs/cacert.pem" ] && [ -s "$BUNDLE_DIR/certs/cacert.pem" ]; then
  echo "[OK] certs/cacert.pem present"
else
  echo "[FAIL] certs/cacert.pem missing or empty"
  FAILS=$((FAILS + 1))
fi

if [ -r "$BUNDLE_DIR/package/codex-package.json" ]; then
  echo "[OK] package/codex-package.json present"
else
  echo "[FAIL] package/codex-package.json missing"
  FAILS=$((FAILS + 1))
fi

echo ""
echo "=== Execution Smoke Test ==="
CODEX_RAW="$("$BUNDLE_DIR/bin/codex" --version 2>&1 || true)"
CODEX_VER="$(echo "$CODEX_RAW" | grep -m1 '^codex-cli ' || true)"
if [ -n "$CODEX_VER" ]; then
  echo "[OK] codex --version -> $CODEX_VER"
else
  echo "[FAIL] codex --version failed: $CODEX_RAW"
  FAILS=$((FAILS + 1))
fi

RG_VER="$("$BUNDLE_DIR/bin/rg" --version 2>&1 | head -n 1 || true)"
if echo "$RG_VER" | grep -q '^ripgrep '; then
  echo "[OK] rg --version    -> $RG_VER"
else
  echo "[FAIL] rg --version failed: $RG_VER"
  FAILS=$((FAILS + 1))
fi

echo ""
echo "=== Config & Kernel 3.x Check ==="
TARGET_CODEX_HOME="${CODEX_HOME:-$HOME/.codex}"
TARGET_CONFIG="$TARGET_CODEX_HOME/config.toml"
if [ -r "$TARGET_CONFIG" ]; then
  echo "[INFO] Active config: $TARGET_CONFIG"
  case "$KERNEL_VER" in
    3.*)
      if grep -Eq '^[[:space:]]*sandbox_mode[[:space:]]*=[[:space:]]*"danger-full-access"' "$TARGET_CONFIG"; then
        echo "[OK] Kernel 3.x detected and sandbox_mode = \"danger-full-access\" is configured"
      else
        echo "[WARN] Kernel 3.x detected, but sandbox_mode = \"danger-full-access\" not found in $TARGET_CONFIG"
      fi
      ;;
  esac
else
  echo "[INFO] $TARGET_CONFIG does not exist yet (will be auto-initialized on first codex run or via ./install.sh)"
fi

if [ "$RUN_DOCTOR" = "1" ]; then
  echo ""
  echo "=== codex doctor --summary ==="
  "$BUNDLE_DIR/bin/codex" doctor --summary || true
fi

echo ""
if [ "$FAILS" -eq 0 ]; then
  echo "ALL CHECKS PASSED."
  exit 0
else
  echo "CHECKS FAILED ($FAILS error(s))." >&2
  exit 1
fi
