#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/aio-deploy-test.XXXXXXXX")"
trap 'rm -rf -- "$work"' EXIT

fail() { echo "FAIL: $*" >&2; exit 1; }

mkdir "$work/bin"
printf 'ssh-rsa test\n' > "$work/test.pub"
cat > "$work/bin/curl" <<'EOF'
#!/usr/bin/env bash
if [[ "${TEST_IP_FAILURE:-}" == "yes" ]]; then exit 22; fi
printf '%s\n' "${TEST_IP:-203.0.113.10}"
EOF
cat > "$work/bin/az" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$TEST_AZ_COMMANDS"
if [[ "${1:-} ${2:-}" == "group delete" ]]; then
  case "${TEST_DELETE_FAILURE:-}" in "$4"|both) exit 1 ;; esac
fi
if [[ "${1:-} ${2:-} ${3:-}" == "network public-ip show" && "$*" == *"--query ipAddress"* ]]; then
  echo 203.0.113.20
elif [[ "${1:-} ${2:-}" == "vm create" ]]; then
  while [[ $# -gt 0 ]]; do
    if [[ "$1" == "--custom-data" ]]; then
      cp "$2" "$TEST_CLOUD_INIT"
      exit 0
    fi
    shift
  done
  exit 1
fi
EOF
chmod +x "$work/bin/curl" "$work/bin/az"
export TEST_AZ_COMMANDS="$work/az-commands.txt"
export TEST_CLOUD_INIT="$work/cloud-init.yaml"

run_deploy() (
  cd "$work"
  PATH="$work/bin:$PATH" bash "$repo_root/deploy.sh" \
    --subscription test-sub --storage-account teststorage --vm-name customvm \
    --ssh-public-key "$work/test.pub"
)

run_deploy > "$work/output.txt"
grep -Fq 'network vnet create -g rg-aioCompute -n customvm-vnet' "$TEST_AZ_COMMANDS" ||
  fail "Network resource names must follow the selected VM name."
grep -Fq -- '--source-address-prefixes 203.0.113.10/32' "$TEST_AZ_COMMANDS" ||
  fail "SSH must be restricted to the detected IPv4 address."
grep -Fq 'SUBSCRIPTION=test-sub' "$TEST_CLOUD_INIT" ||
  fail "The cloud-init template must be rendered from outside the repository."
if grep '^vm create ' "$TEST_AZ_COMMANDS" | grep -q -- '--public-ip-sku'; then
  fail "VM creation must not specify a public IP SKU when using an existing NIC."
fi
grep -Fq 'azureuser@203.0.113.20' "$work/output.txt" ||
  fail "The deployment must report the VM public IP."

for bad_ip in invalid 256.1.1.1; do
  rm -f -- "$TEST_AZ_COMMANDS"
  if TEST_IP="$bad_ip" run_deploy > "$work/error.txt" 2>&1; then
    fail "An invalid public IP must stop deployment."
  fi
  [[ ! -e "$TEST_AZ_COMMANDS" ]] || fail "An invalid public IP must fail before Azure operations."
done
if TEST_IP_FAILURE=yes run_deploy > "$work/error.txt" 2>&1; then
  fail "A failed public IP lookup must stop deployment."
fi
[[ ! -e "$TEST_AZ_COMMANDS" ]] || fail "A failed IP lookup must fail before Azure operations."

for failure in compute-rg ops-rg both; do
  : > "$TEST_AZ_COMMANDS"
  if PATH="$work/bin:$PATH" TEST_DELETE_FAILURE="$failure" bash "$repo_root/destroy.sh" \
    --compute-rg compute-rg --ops-rg ops-rg > "$work/destroy.log" 2>&1; then
    fail "Cleanup must return nonzero when deletion fails for $failure."
  fi
  for group in compute-rg ops-rg; do
    grep -Fxq "group delete -n $group --yes --no-wait" "$TEST_AZ_COMMANDS" ||
      fail "Cleanup must still request deletion of $group when $failure fails."
    if [[ "$failure" == "$group" || "$failure" == both ]]; then
      grep -Fq "ERROR: Could not request deletion of resource group $group." "$work/destroy.log" ||
        fail "Cleanup must report which resource group failed: $group."
    fi
  done
  if grep -Fq 'Requested deletion.' "$work/destroy.log"; then
    fail "A failed deletion must not be reported as successfully requested."
  fi
done

echo "Deployment preflight, rendering, and cleanup failure checks passed."
