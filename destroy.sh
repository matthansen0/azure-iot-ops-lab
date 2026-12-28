#!/usr/bin/env bash
set -euo pipefail
COMPUTE_RG="rg-aioCompute"
OPS_RG="rg-aioOps"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --compute-rg) COMPUTE_RG="$2"; shift 2;;
    --ops-rg) OPS_RG="$2"; shift 2;;
    *) echo "Unknown arg: $1"; exit 1;;
  esac
done

echo "==> Deleting resource groups (this removes AIO + VM infra)"
failed=0
for group in "$COMPUTE_RG" "$OPS_RG"; do
  if ! az group delete -n "$group" --yes --no-wait; then
    echo "ERROR: Could not request deletion of resource group $group." >&2
    failed=1
  fi
done
if (( failed )); then exit 1; fi

echo "Requested deletion. You can watch with: az group show -n $COMPUTE_RG; az group show -n $OPS_RG"
