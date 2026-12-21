#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "$SCRIPT_DIR/../.." && pwd)"
ASSETS_DIR="$SCRIPT_DIR/assets"

TAG="latest"
ARCH="x86_64"
OUT_DIR="$REPO_ROOT/out"
CODEX_TARBALL=""
RG_TARBALL=""
CACERT_FILE=""
DO_VERIFY=0
GITHUB_OUTPUT_FILE=""

usage() {
  cat <<'EOF'
Usage: scripts/codex-centos7/build.sh [OPTIONS]

Download, audit, assemble, and package a self-contained CentOS 7.9-compatible
(static musl, zero glibc dependency) Codex CLI bundle.

Options:
  --tag TAG               Upstream openai/codex release tag (default: latest)
  --arch ARCH             Target Linux architecture: x86_64 | aarch64 (default: x86_64)
  --out-dir DIR           Output directory for .tar.gz and .sha256 (default: <repo>/out)
  --codex-tarball PATH    Use a pre-downloaded codex-package-*-musl.tar.gz (skip download)
  --rg-tarball PATH       Use a pre-downloaded ripgrep-*-musl.tar.gz if fallback is needed
  --cacert PATH           Use a pre-downloaded Mozilla cacert.pem (skip download)
  --verify                Run full extraction & end-to-end verification on the built tarball
  --github-output FILE    Write build metadata outputs (key=value) to FILE (e.g. $GITHUB_OUTPUT)
  -h, --help              Show this help message
EOF
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --tag)
      TAG="${2:?--tag requires a value}"
      shift 2
      ;;
    --arch)
      ARCH="${2:?--arch requires a value}"
      shift 2
      ;;
    --out-dir)
      OUT_DIR="${2:?--out-dir requires a value}"
      shift 2
      ;;
    --codex-tarball)
      CODEX_TARBALL="${2:?--codex-tarball requires a value}"
      shift 2
      ;;
    --rg-tarball)
      RG_TARBALL="${2:?--rg-tarball requires a value}"
      shift 2
      ;;
    --cacert)
      CACERT_FILE="${2:?--cacert requires a value}"
      shift 2
      ;;
    --verify)
      DO_VERIFY=1
      shift
      ;;
    --github-output)
      GITHUB_OUTPUT_FILE="${2:?--github-output requires a value}"
      shift 2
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

case "$ARCH" in
  x86_64|aarch64) ;;
  *)
    echo "error: unsupported --arch '$ARCH' (expected x86_64 or aarch64)" >&2
    exit 2
    ;;
esac

for cmd in curl tar readelf sha256sum python3; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "error: required tool not found in PATH: $cmd" >&2
    exit 1
  fi
done

WORK_DIR="$(mktemp -d "${TMPDIR:-/tmp}/codex-centos7-build.XXXXXX")"
trap 'rm -rf "$WORK_DIR"' EXIT

gh_api_get() {
  local url="$1"
  local out="$2"
  local token="${GH_TOKEN:-${GITHUB_TOKEN:-}}"
  local -a args=(
    -fsSL --retry 3 --retry-delay 2
    -H "Accept: application/vnd.github+json"
    -H "User-Agent: codex-centos7-builder"
  )
  if [ -n "$token" ]; then
    args+=(-H "Authorization: Bearer $token")
  fi
  curl "${args[@]}" -o "$out" "$url"
}

verify_sha256() {
  local file="$1"
  local expected="$2"
  expected="${expected#sha256:}"
  if [ -z "$expected" ]; then
    return 0
  fi
  local actual
  actual="$(sha256sum "$file" | awk '{print $1}')"
  if [ "$actual" != "$expected" ]; then
    echo "error: SHA-256 mismatch for $file" >&2
    echo "  expected: $expected" >&2
    echo "  actual:   $actual" >&2
    exit 1
  fi
  echo "[ok] Verified SHA-256: $(basename "$file") ($actual)"
}

RESOLVED_TAG="$TAG"
UPSTREAM_CODEX_SHA256=""

# 1. Obtain upstream codex-package musl archive
if [ -n "$CODEX_TARBALL" ]; then
  if [ ! -r "$CODEX_TARBALL" ]; then
    echo "error: --codex-tarball is not readable: $CODEX_TARBALL" >&2
    exit 1
  fi
  echo "[info] Using local codex tarball: $CODEX_TARBALL"
else
  if [ "$TAG" = "latest" ]; then
    API_URL="https://api.github.com/repos/openai/codex/releases/latest"
  else
    API_URL="https://api.github.com/repos/openai/codex/releases/tags/$TAG"
  fi
  echo "[info] Fetching release metadata from $API_URL"
  gh_api_get "$API_URL" "$WORK_DIR/codex_release.json"

  ASSET_NAME="codex-package-${ARCH}-unknown-linux-musl.tar.gz"
  read -r RESOLVED_TAG CODEX_URL UPSTREAM_CODEX_SHA256 < <(
    python3 - "$WORK_DIR/codex_release.json" "$ASSET_NAME" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
target = sys.argv[2]
tag = data["tag_name"]
for asset in data.get("assets", []):
    if asset.get("name") == target:
        print(tag, asset["browser_download_url"], asset.get("digest", ""))
        sys.exit(0)
raise SystemExit(f"error: asset {target!r} not found in release {tag!r}")
PY
  )

  CODEX_TARBALL="$WORK_DIR/$ASSET_NAME"
  echo "[info] Downloading $ASSET_NAME ($RESOLVED_TAG)..."
  curl -fsSL --retry 3 --retry-delay 3 -o "$CODEX_TARBALL" "$CODEX_URL"
  verify_sha256 "$CODEX_TARBALL" "$UPSTREAM_CODEX_SHA256"
fi

# 2. Obtain fresh Mozilla CA bundle
if [ -n "$CACERT_FILE" ]; then
  if [ ! -r "$CACERT_FILE" ] || [ ! -s "$CACERT_FILE" ]; then
    echo "error: --cacert is not readable or empty: $CACERT_FILE" >&2
    exit 1
  fi
  echo "[info] Using local CA bundle: $CACERT_FILE"
else
  CACERT_FILE="$WORK_DIR/cacert.pem"
  echo "[info] Downloading Mozilla CA bundle from https://curl.se/ca/cacert.pem..."
  curl -fsSL --retry 3 --retry-delay 2 -o "$CACERT_FILE" "https://curl.se/ca/cacert.pem"
  if ! grep -q "BEGIN CERTIFICATE" "$CACERT_FILE"; then
    echo "error: downloaded cacert.pem does not appear to contain PEM certificates" >&2
    exit 1
  fi
fi

# 3. Extract upstream codex-package and determine version
UNPACK_DIR="$WORK_DIR/unpack_codex"
mkdir -p "$UNPACK_DIR"
tar -xzf "$CODEX_TARBALL" -C "$UNPACK_DIR"

if [ ! -f "$UNPACK_DIR/codex-package.json" ] || [ ! -x "$UNPACK_DIR/bin/codex" ]; then
  echo "error: unexpected codex-package archive layout (missing codex-package.json or bin/codex)" >&2
  exit 1
fi

CODEX_VERSION="$(python3 - "$UNPACK_DIR/codex-package.json" "$RESOLVED_TAG" <<'PY'
import json, sys
pkg = json.load(open(sys.argv[1], encoding="utf-8"))
ver = pkg.get("version")
if not ver:
    tag = sys.argv[2]
    ver = tag.removeprefix("rust-v").removeprefix("v")
print(ver)
PY
)"
if [ "$RESOLVED_TAG" = "latest" ]; then
  RESOLVED_TAG="rust-v${CODEX_VERSION}"
fi

BUNDLE_NAME="codex-centos7-${ARCH}-v${CODEX_VERSION}"
BUNDLE_DIR="$WORK_DIR/stage/$BUNDLE_NAME"
echo "[info] Assembling bundle: $BUNDLE_NAME (upstream tag: $RESOLVED_TAG)"

mkdir -p "$BUNDLE_DIR/bin" "$BUNDLE_DIR/package" "$BUNDLE_DIR/certs"
cp -a "$UNPACK_DIR"/* "$BUNDLE_DIR/package/"

# Remove desktop voice runtime if present (dynamically linked against modern glibc, unusable on CentOS 7.9).
if [ -d "$BUNDLE_DIR/package/codex-resources/voice" ]; then
  echo "[info] Stripping incompatible desktop voice runtime (package/codex-resources/voice)"
  rm -rf "$BUNDLE_DIR/package/codex-resources/voice"
fi

# 4. Ensure bundled ripgrep (package/codex-path/rg) exists and is purely static musl
is_static_elf() {
  local bin="$1"
  [ -x "$bin" ] || return 1
  if readelf -l "$bin" 2>/dev/null | grep -q 'INTERP'; then
    return 1
  fi
  if readelf -d "$bin" 2>/dev/null | grep -q '(NEEDED)'; then
    return 1
  fi
  return 0
}

BUNDLED_RG="$BUNDLE_DIR/package/codex-path/rg"
if is_static_elf "$BUNDLED_RG"; then
  echo "[ok] Bundled package/codex-path/rg is already static musl"
else
  echo "[warn] Bundled rg missing or dynamically linked; replacing with static BurntSushi/ripgrep musl build"
  mkdir -p "$BUNDLE_DIR/package/codex-path"
  if [ -z "$RG_TARBALL" ]; then
    gh_api_get "https://api.github.com/repos/BurntSushi/ripgrep/releases/latest" "$WORK_DIR/rg_release.json"
    read -r RG_TAG RG_URL RG_DIGEST < <(
      python3 - "$WORK_DIR/rg_release.json" "$ARCH" <<'PY'
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
arch = sys.argv[2]
suffix = f"-{arch}-unknown-linux-musl.tar.gz"
for asset in data.get("assets", []):
    name = asset.get("name", "")
    if name.startswith("ripgrep-") and name.endswith(suffix):
        print(data["tag_name"], asset["browser_download_url"], asset.get("digest", ""))
        sys.exit(0)
raise SystemExit(f"error: no musl ripgrep archive found for {arch}")
PY
    )
    RG_TARBALL="$WORK_DIR/ripgrep-${RG_TAG}-${ARCH}-musl.tar.gz"
    curl -fsSL --retry 3 --retry-delay 2 -o "$RG_TARBALL" "$RG_URL"
    verify_sha256 "$RG_TARBALL" "$RG_DIGEST"
  fi
  mkdir -p "$WORK_DIR/unpack_rg"
  tar -xzf "$RG_TARBALL" -C "$WORK_DIR/unpack_rg"
  EXTRACTED_RG="$(find "$WORK_DIR/unpack_rg" -type f -name rg | sed -n 1p)"
  if [ -z "$EXTRACTED_RG" ] || ! is_static_elf "$EXTRACTED_RG"; then
    echo "error: fallback ripgrep binary is missing or not statically linked" >&2
    exit 1
  fi
  cp "$EXTRACTED_RG" "$BUNDLED_RG"
  chmod 755 "$BUNDLED_RG"
  echo "[ok] Installed static musl fallback ripgrep into package/codex-path/rg"
fi

HOST_ARCH="$(uname -m)"
if [ "$HOST_ARCH" = "$ARCH" ]; then
  RG_VERSION="$("$BUNDLED_RG" --version | sed -n 1p)"
else
  RG_VERSION="ripgrep (static musl ${ARCH})"
fi

# 5. Copy CA bundle, wrapper scripts, templates, and relative symlinks
cp "$CACERT_FILE" "$BUNDLE_DIR/certs/cacert.pem"
chmod 644 "$BUNDLE_DIR/certs/cacert.pem"

cp "$ASSETS_DIR/bin/codex" "$BUNDLE_DIR/bin/codex"
cp "$ASSETS_DIR/env.sh" "$BUNDLE_DIR/env.sh"
cp "$ASSETS_DIR/install.sh" "$BUNDLE_DIR/install.sh"

python3 - "$ASSETS_DIR" "$BUNDLE_DIR" "$CODEX_VERSION" "$ARCH" "$RG_VERSION" "$BUNDLE_NAME" <<'PY'
import pathlib, sys
assets_dir = pathlib.Path(sys.argv[1])
bundle_dir = pathlib.Path(sys.argv[2])
replacements = {
    "{{CODEX_VERSION}}": sys.argv[3],
    "{{ARCH}}": sys.argv[4],
    "{{RG_VERSION}}": sys.argv[5],
    "{{BUNDLE_NAME}}": sys.argv[6],
}
for rel in ("check.sh", "config.toml.example", "README.md"):
    text = (assets_dir / rel).read_text(encoding="utf-8")
    for key, val in replacements.items():
        text = text.replace(key, val)
    (bundle_dir / rel).write_text(text, encoding="utf-8", newline="\n")
PY

chmod 755 "$BUNDLE_DIR/bin/codex" "$BUNDLE_DIR/install.sh" "$BUNDLE_DIR/check.sh"
chmod 644 "$BUNDLE_DIR/env.sh" "$BUNDLE_DIR/config.toml.example" "$BUNDLE_DIR/README.md"

ln -s ../package/codex-path/rg "$BUNDLE_DIR/bin/rg"
ln -s bin/codex "$BUNDLE_DIR/codex"

# 6. Syntax-check shell scripts & enforce strict zero-dynamic-ELF audit across entire bundle
bash -n "$BUNDLE_DIR/bin/codex" "$BUNDLE_DIR/env.sh" "$BUNDLE_DIR/install.sh" "$BUNDLE_DIR/check.sh"
echo "[ok] Shell syntax checks passed"

python3 - "$BUNDLE_DIR" "$ARCH" <<'PY'
import os, subprocess, sys
root, arch = sys.argv[1], sys.argv[2]
expected_machine = {
    "x86_64": "Advanced Micro Devices X86-64",
    "aarch64": "AArch64",
}[arch]

elfs = []
for dirpath, _, filenames in os.walk(root):
    for fn in sorted(filenames):
        p = os.path.join(dirpath, fn)
        if os.path.islink(p) or not os.path.isfile(p):
            continue
        with open(p, "rb") as f:
            if f.read(4) == b"\x7fELF":
                elfs.append(p)

if not elfs:
    raise SystemExit("error: no ELF binaries found in staged bundle")

print(f"[info] Auditing {len(elfs)} ELF binaries for static musl compliance ({arch}):")
for p in elfs:
    rel = os.path.relpath(p, root)
    hdr = subprocess.check_output(["readelf", "-h", p], text=True)
    if expected_machine not in hdr:
        raise SystemExit(f"error: {rel} machine arch does not match {expected_machine}")
    phdrs = subprocess.check_output(["readelf", "-l", p], text=True)
    if "INTERP" in phdrs:
        raise SystemExit(f"error: {rel} has PT_INTERP (dynamically linked)")
    dyn = subprocess.check_output(["readelf", "-d", p], text=True)
    if "(NEEDED)" in dyn:
        raise SystemExit(f"error: {rel} has NEEDED shared library dependencies")
    print(f"  [STATIC OK] {rel}")
PY

# 7. Generate internal MANIFEST.sha256 and pack archive
(cd "$BUNDLE_DIR" && find . -type f ! -name 'MANIFEST.sha256' | LC_ALL=C sort | sed 's|^\./||' | xargs sha256sum > MANIFEST.sha256)

mkdir -p "$OUT_DIR"
OUT_TAR="$OUT_DIR/${BUNDLE_NAME}.tar.gz"
OUT_SHA="$OUT_DIR/${BUNDLE_NAME}.tar.gz.sha256"

echo "[info] Packing $OUT_TAR..."
if command -v pigz >/dev/null 2>&1; then
  tar -C "$WORK_DIR/stage" -cf - "$BUNDLE_NAME" | pigz -6 > "$OUT_TAR"
else
  tar -C "$WORK_DIR/stage" -czf "$OUT_TAR" "$BUNDLE_NAME"
fi
(cd "$OUT_DIR" && sha256sum "${BUNDLE_NAME}.tar.gz" > "${BUNDLE_NAME}.tar.gz.sha256")

TARBALL_SHA256="$(awk '{print $1}' "$OUT_SHA")"
TARBALL_SIZE="$(du -h "$OUT_TAR" | awk '{print $1}')"
echo "[ok] Built $OUT_TAR ($TARBALL_SIZE, sha256=$TARBALL_SHA256)"

# 8. Optional end-to-end verification
if [ "$DO_VERIFY" = "1" ]; then
  echo ""
  echo "=== Running End-to-End Verification ==="
  VERIFY_DIR="$WORK_DIR/verify e2e"
  mkdir -p "$VERIFY_DIR"
  (cd "$OUT_DIR" && sha256sum -c "${BUNDLE_NAME}.tar.gz.sha256")
  tar -xzf "$OUT_TAR" -C "$VERIFY_DIR"
  EXTRACTED="$VERIFY_DIR/$BUNDLE_NAME"
  (cd "$EXTRACTED" && sha256sum -c MANIFEST.sha256)

  if [ "$HOST_ARCH" = "$ARCH" ]; then
    "$EXTRACTED/check.sh"

    HOME_A="$VERIFY_DIR/home_a"
    mkdir -p "$HOME_A"
    VER_OUT="$(env -u SSL_CERT_FILE CODEX_HOME="$HOME_A" "$EXTRACTED/codex" --version)"
    echo "[ok] --version: $VER_OUT"
    test ! -e "$HOME_A/config.toml"

    DOC_OUT="$(env -u SSL_CERT_FILE CODEX_HOME="$HOME_A" TERM=xterm-256color "$EXTRACTED/codex" doctor 2>&1 || true)"
    test -f "$HOME_A/config.toml"
    echo "$DOC_OUT" | grep -q "cacert.pem"
    echo "$DOC_OUT" | grep -q "filesystem sandbox.*unrestricted"
    echo "[ok] Auto-init config.toml, bundled CA, and unrestricted sandbox verified"

    bash -c 'set -euo pipefail; source "$1/env.sh"; command -v codex >/dev/null; command -v rg >/dev/null; codex --version >/dev/null' _ "$EXTRACTED"
    echo "[ok] env.sh verified"

    HOME_B="$VERIFY_DIR/home_b"
    PREFIX_B="$VERIFY_DIR/prefix bin"
    mkdir -p "$HOME_B"
    CODEX_HOME="$HOME_B" "$EXTRACTED/install.sh" --prefix "$PREFIX_B"
    "$PREFIX_B/codex" --version >/dev/null
    "$PREFIX_B/rg" --version >/dev/null

    EXEC_OUT="$(env -u SSL_CERT_FILE -u CODEX_API_KEY -u OPENAI_API_KEY CODEX_HOME="$HOME_B" timeout 5 "$PREFIX_B/codex" --strict-config exec --skip-git-repo-check "ping" 2>&1 || true)"
    if echo "$EXEC_OUT" | grep -qi "Error loading config.toml"; then
      echo "error: --strict-config rejected config.toml.example:" >&2
      echo "$EXEC_OUT" >&2
      exit 1
    fi
    echo "[ok] install.sh and --strict-config validation passed"

    SYS_CA_OUT="$(env -u SSL_CERT_FILE CODEX_USE_SYSTEM_CA=1 CODEX_HOME="$HOME_A" TERM=xterm-256color "$EXTRACTED/codex" doctor 2>&1 || true)"
    if echo "$SYS_CA_OUT" | grep -q "cacert.pem"; then
      echo "error: CODEX_USE_SYSTEM_CA=1 still injected bundled cacert.pem" >&2
      exit 1
    fi
    echo "[ok] CODEX_USE_SYSTEM_CA=1 opt-out verified"
  else
    echo "[info] Host arch ($HOST_ARCH) != target arch ($ARCH); skipped native execution smoke tests (static ELF & manifest checks passed)"
  fi
  echo "=== End-to-End Verification PASSED ==="
fi

# 9. Emit GitHub Actions outputs if requested
if [ -n "$GITHUB_OUTPUT_FILE" ]; then
  {
    echo "codex_tag=$RESOLVED_TAG"
    echo "codex_version=$CODEX_VERSION"
    echo "arch=$ARCH"
    echo "bundle_name=$BUNDLE_NAME"
    echo "tarball_path=$OUT_TAR"
    echo "sha256_path=$OUT_SHA"
    echo "tarball_sha256=$TARBALL_SHA256"
    echo "tarball_size=$TARBALL_SIZE"
    echo "rg_version=$RG_VERSION"
  } >> "$GITHUB_OUTPUT_FILE"
fi
