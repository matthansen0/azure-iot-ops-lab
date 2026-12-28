#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/aio-bootstrap-test.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

template="$repo_root/vm/cloud-init-aio.tmpl.yaml"
key_url="$(grep -oE 'https://packages\.microsoft\.com/keys/microsoft\.asc' "$template")"
k3s_url="$(grep -oE 'https://raw\.githubusercontent\.com/k3s-io/k3s/[0-9a-f]{40}/install\.sh' "$template")"
curl --fail --location --silent --show-error --retry 3 --connect-timeout 10 --max-time 120 \
  "$key_url" --output "$work/key"
curl --fail --location --silent --show-error --retry 3 --connect-timeout 10 --max-time 120 \
  "$k3s_url" --output "$work/k3s-installer"

awk '
  /^      # Azure CLI$/ { capture = 1 }
  /^      log "Login with your Azure user account/ { exit }
  capture { sub(/^      /, ""); print; found = 1 }
  END { if (!found) exit 1 }
' "$template" | sed "s|/etc/apt|$work/apt|g" > "$work/azure-cli.sh"
awk '
  /^      # K3s$/ { capture = 1 }
  /^      export KUBECONFIG=/ { exit }
  capture { sub(/^      /, ""); print; found = 1 }
  END { if (!found) exit 1 }
' "$template" | sed "s|/etc/rancher/k3s/k3s.yaml|$work/k3s.yaml|g" > "$work/k3s.sh"

mkdir -p "$work/bin" "$work/apt/sources.list.d"
cat > "$work/bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
url="" output=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    https://*) url="$1"; shift ;;
    --output) output="$2"; shift 2 ;;
    *) shift ;;
  esac
done
[[ "${TEST_DOWNLOAD_FAILURE:-}" != yes ]] || exit 22
case "$url" in
  */microsoft.asc) cp "$TEST_KEY" "$output" ;;
  */install.sh) cp "$TEST_K3S" "$output" ;;
  *) exit 1 ;;
esac
EOF
cat > "$work/bin/gpg" <<'EOF'
#!/usr/bin/env bash
cat
EOF
cat > "$work/bin/dpkg" <<'EOF'
#!/usr/bin/env bash
echo amd64
EOF
cat > "$work/bin/apt-get" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$TEST_APT_COMMANDS"
EOF
cat > "$work/bin/az" <<'EOF'
#!/usr/bin/env bash
:
EOF
cat > "$work/bin/sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$INSTALL_K3S_VERSION $INSTALL_K3S_EXEC" > "$TEST_K3S_EXECUTION"
EOF
chmod +x "$work/bin/"*
export TEST_KEY="$work/key" TEST_K3S="$work/k3s-installer"
export TEST_APT_COMMANDS="$work/apt-commands" TEST_K3S_EXECUTION="$work/k3s-execution"

run_section() {
  PATH="$work/bin:$PATH" TMPDIR="$work" bash -euo pipefail -c '
    log() { :; }
    cleanup() {
      for file in "${AZURE_KEY:-}" "${K3S_INSTALLER:-}"; do
        if [[ -n "$file" ]]; then rm -f -- "$file"; fi
      done
    }
    trap cleanup EXIT
    source "$1"
  ' _ "$1"
}

run_section "$work/azure-cli.sh"
grep -Fxq 'install -y azure-cli=2.94.1-1~noble' "$TEST_APT_COMMANDS" ||
  fail "Azure CLI installation must select the pinned package."
cmp "$TEST_KEY" "$work/apt/keyrings/microsoft.gpg" ||
  fail "The verified Microsoft key must configure the package repository."
run_section "$work/k3s.sh"
grep -Fxq 'v1.37.4+k3s1 --write-kubeconfig-mode=644' "$TEST_K3S_EXECUTION" ||
  fail "K3s must install the pinned release with the expected options."

printf 'invalid\n' > "$work/invalid"
export TEST_KEY="$work/invalid"
rm -f -- "$TEST_APT_COMMANDS"
if run_section "$work/azure-cli.sh" > "$work/error.log" 2>&1; then
  fail "An invalid package signing key must stop installation."
fi
[[ ! -e "$TEST_APT_COMMANDS" ]] || fail "An invalid signing key must not install packages."
export TEST_KEY="$work/key" TEST_K3S="$work/invalid"
rm -f -- "$TEST_K3S_EXECUTION"
if run_section "$work/k3s.sh" > "$work/error.log" 2>&1; then
  fail "An invalid K3s installer must stop installation."
fi
[[ ! -e "$TEST_K3S_EXECUTION" ]] || fail "An invalid K3s installer must not execute."
export TEST_K3S="$work/k3s-installer" TEST_DOWNLOAD_FAILURE=yes
if run_section "$work/azure-cli.sh" > "$work/error.log" 2>&1; then
  fail "A failed signing key download must stop installation."
fi
[[ ! -e "$TEST_APT_COMMANDS" ]] || fail "A failed key download must not install packages."
if run_section "$work/k3s.sh" > "$work/error.log" 2>&1; then
  fail "A failed installer download must stop installation."
fi
[[ ! -e "$TEST_K3S_EXECUTION" ]] || fail "A failed download must not execute the installer."

echo "Bootstrap pin and failure-path checks passed."
