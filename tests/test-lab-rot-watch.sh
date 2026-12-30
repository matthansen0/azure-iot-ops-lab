#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/aio-watch-test.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

fixture="$work/repo"
mkdir -p "$fixture/docs" "$fixture/vm" "$fixture/tests"
cp "$repo_root/deploy.sh" "$repo_root/destroy.sh" "$repo_root/README.md" "$fixture/"
cp "$repo_root"/docs/*.md "$fixture/docs/"
cp "$repo_root/vm/cloud-init-aio.tmpl.yaml" "$fixture/vm/"
cp "$repo_root/tests/test-quickstart.sh" "$fixture/tests/"

mkdir "$work/link-bin"
cat > "$work/link-bin/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ " $* " != *' -w %{http_code} '* ]]; then
  exec "$TEST_REAL_CURL" "$@"
fi
url="${!#}"
printf '%s\n' "$url" >> "$TEST_CHECKED_URLS"
case "$url" in
  https://example.test/lab-rot-broken) printf 404 ;;
  *) printf 200 ;;
esac
EOF
chmod +x "$work/link-bin/curl"

awk '
  { sub(/\r$/, "") }
  /^      - name: Run static lab-rot checks$/ { target = 1; next }
  target && /^        run: \|$/ { capture = 1; next }
  capture && /^      - name:/ { exit }
  capture { sub(/^          /, ""); print; found = 1 }
  END { if (!found) exit 1 }
' "$repo_root/.github/workflows/lab-rot-watch.yml" > "$work/watch.sh"

run_watcher() (
  cd "$fixture"
  TEST_REAL_CURL="$(command -v curl)" TEST_CHECKED_URLS="$work/checked-urls.txt" \
    PATH="$work/link-bin:$PATH" GITHUB_OUTPUT="$work/github-output.txt" \
    bash "$work/watch.sh" > "$work/watch.log" 2>&1 || {
    cat "$work/watch.log" >&2
    fail "The static watcher failed to run."
  }
)

assert_no_simulator_findings() {
  if grep -Eq 'Remote manifest appears to use mutable image tag latest|Simulator manifest pin verification failed' "$fixture/findings.txt"; then
    fail "$1"
  fi
  grep -Fq 'Simulator manifest pin verification passed.' "$work/watch.log" ||
    fail "The watcher must validate the rendered simulator manifest."
}

bash "$fixture/tests/test-quickstart.sh" --export-applied-manifest "$work/rendered.yaml" ||
  fail "The simulator manifest must be exported."
grep -Fq 'image: mcr.microsoft.com/iotedge/opc-plc@sha256:fa926a6fc4a58d77abe034c8483d91e91aa768c5a50ea3f5d86e45b66d955486' "$work/rendered.yaml" ||
  fail "The exported simulator manifest must contain the pinned image."

printf '\n[IPv6 link](https://[2001:db8::1]/lab-rot).\n' >> "$fixture/README.md"
printf '\n[Broken link](https://example.test/lab-rot-broken).\n' >> "$fixture/docs/lab-guide.md"
run_watcher
grep -Fxq 'https://packages.microsoft.com/repos/azure-cli/' "$work/checked-urls.txt" ||
  fail "The watcher must check the APT repository URL without its printf escape."
if grep -Fq -e 'azure-cli/\nSuites' -e 'https://[a-zA-Z' "$work/checked-urls.txt"; then
  fail "The watcher must not probe printf suffixes or the OIDC validation regex."
fi
grep -Fxq 'https://[2001:db8::1]/lab-rot' "$work/checked-urls.txt" ||
  fail "The watcher must still probe links with a bracketed IPv6 host."
grep -Fxq 'Link check failed for https://example.test/lab-rot-broken (HTTP 404).' "$fixture/findings.txt" ||
  fail "The watcher must report a broken link in a supplemental guide."
assert_no_simulator_findings "The watcher must scan the successfully pinned simulator image."
if grep -Eq 'Azure CLI extension add (is not version-pinned|uses --upgrade|allows preview)' "$fixture/findings.txt"; then
  fail "The watcher must not flag an explicitly version-pinned extension upgrade."
fi
if grep -Fq 'apt-get install packages are not version-pinned' "$fixture/findings.txt"; then
  fail "The watcher must recognize the documented Ubuntu utility exceptions."
fi
if grep -Fq 'Quickstart checks failed' "$fixture/findings.txt"; then
  fail "The pinned quickstart must pass its contract and failure-path checks."
fi

sed 's/--name connectedk8s --version 1.11.6 --upgrade/--name connectedk8s --upgrade/' \
  "$repo_root/vm/cloud-init-aio.tmpl.yaml" > "$fixture/vm/cloud-init-aio.tmpl.yaml"
run_watcher
grep -Fq 'Azure CLI extension add is not version-pinned' "$fixture/findings.txt" ||
  fail "The watcher must report an unpinned extension."
assert_no_simulator_findings "An unpinned extension must not produce simulator findings."
grep -Fq 'Quickstart checks failed' "$fixture/findings.txt" ||
  fail "The watcher must report a failed quickstart check separately."
grep -Fq 'FAIL: An Azure CLI extension is not version-pinned.' "$work/watch.log" ||
  fail "The quickstart check must identify the unpinned extension."

sed 's/adrNamespaceName=/aioNamespaceName=/' \
  "$repo_root/vm/cloud-init-aio.tmpl.yaml" > "$fixture/vm/cloud-init-aio.tmpl.yaml"
run_watcher
assert_no_simulator_findings "A Bicep contract failure must not produce simulator findings."
grep -Fq 'Quickstart checks failed' "$fixture/findings.txt" ||
  fail "The watcher must report a Bicep contract failure separately."
grep -Fq 'FAIL: Unexpected Bicep parameter: aioNamespaceName' "$work/watch.log" ||
  fail "The quickstart check must identify the unexpected Bicep parameter."

zero_checksum=$(printf '%064d' 0)
sed -E "/sha256sum --check/s/[0-9a-f]{64}/$zero_checksum/" \
  "$repo_root/vm/cloud-init-aio.tmpl.yaml" > "$fixture/vm/cloud-init-aio.tmpl.yaml"
run_watcher
assert_no_simulator_findings "A Helm checksum failure must not produce simulator findings."
grep -Fq 'Quickstart checks failed' "$fixture/findings.txt" ||
  fail "The watcher must report a Helm checksum failure separately."
grep -Fq 'FAIL: The pinned Helm installer checksum does not match.' "$work/watch.log" ||
  fail "The quickstart check must identify the Helm checksum mismatch."

sed -e 's|mcr.microsoft.com/iotedge/opc-plc@sha256:fa926a6fc4a58d77abe034c8483d91e91aa768c5a50ea3f5d86e45b66d955486|mcr.microsoft.com/iotedge/opc-plc:latest|' \
  -e 's/--name connectedk8s --version 1.11.6 --upgrade/--name connectedk8s --upgrade --allow-preview True/' \
  -e 's/apt-get install -y curl/apt-get install -y unapproved-package curl/' \
  "$repo_root/vm/cloud-init-aio.tmpl.yaml" > "$work/unpinned.yaml"
mv "$work/unpinned.yaml" "$fixture/vm/cloud-init-aio.tmpl.yaml"

run_watcher
grep -Fq 'Simulator manifest pin verification failed' "$fixture/findings.txt" ||
  fail "The watcher must report an invalid simulator override."
grep -Fq 'Remote manifest appears to use mutable image tag latest' "$fixture/findings.txt" ||
  fail "The watcher must report the mutable upstream image when the override fails."
grep -Fq 'Azure CLI extension add is not version-pinned' "$fixture/findings.txt" ||
  fail "The watcher must report an unpinned extension."
grep -Fq 'Azure CLI extension add uses --upgrade' "$fixture/findings.txt" ||
  fail "The watcher must report an unpinned extension upgrade."
grep -Fq 'Azure CLI extension add allows preview' "$fixture/findings.txt" ||
  fail "The watcher must report preview-enabled extension installs."
grep -Fq 'apt-get install packages are not version-pinned: unapproved-package' "$fixture/findings.txt" ||
  fail "The watcher must report new unpinned Ubuntu packages."

if bash "$fixture/tests/test-quickstart.sh" --export-applied-manifest "$work/invalid-render.yaml" > "$work/invalid-render.log" 2>&1; then
  fail "An invalid simulator override must not be exported."
fi
[[ ! -e "$work/invalid-render.yaml" ]] ||
  fail "A failed simulator render must not produce an output manifest."

cp "$repo_root/vm/cloud-init-aio.tmpl.yaml" "$fixture/vm/cloud-init-aio.tmpl.yaml"
cat >> "$fixture/deploy.sh" <<'EOF'

remote_execution_examples() {
  curl -fsS "$URL" | bash
  wget -qO- "$URL" | INSTALL_OPTION="two words" sh -
  curl -fsS "$URL" | env OPTION=value bash
  curl -fsS "$URL" | bash; echo done
  curl -fsS "$URL" | sh&& echo done
  (curl -fsS "$URL" | bash)
  # curl -fsS "$URL" | bash
  curl -fsS "$URL" | grep bash
  curl -fsS "$URL" | bash-wrapper
}
EOF
run_watcher
[[ "$(grep -c 'Direct remote script execution detected' "$fixture/findings.txt")" == 6 ]] ||
  fail "The watcher must detect direct remote execution before shell operators without flagging comments or other commands."

awk '
  /^      - name: Create or update lab-rot issue$/ { target = 1; next }
  target && /^        run: \|$/ { capture = 1; next }
  capture && /^      - name:/ { exit }
  capture { sub(/^          /, ""); print; found = 1 }
  END { if (!found) exit 1 }
' "$repo_root/.github/workflows/lab-rot-watch.yml" > "$work/issue.sh"
mkdir "$work/bin"
cat > "$work/bin/gh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$1 $2" in
  'label create') : ;;
  'issue list') echo 17 ;;
  'issue view') printf '<!-- lab-rot-fingerprint: %s -->\n' "$FINGERPRINT" ;;
  'issue comment') printf '%s\n' "$*" > "$TEST_GH_COMMENT" ;;
  *) exit 1 ;;
esac
EOF
chmod +x "$work/bin/gh"
PATH="$work/bin:$PATH" FINGERPRINT=test-fingerprint TEST_GH_COMMENT="$work/comment.txt" bash "$work/issue.sh"
grep -Fq 'unchanged findings fingerprint test-fingerprint.' "$work/comment.txt" ||
  fail "A repeated finding comment must include its fingerprint."

echo "Lab-rot watcher checks passed."
