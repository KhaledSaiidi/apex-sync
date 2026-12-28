#!/usr/bin/env bash
set -euo pipefail

# Keep firmware code and NVRAM templates from the same package and size.
for firmware_dir in /usr/share/OVMF /usr/share/edk2/ovmf; do
  for suffix in _4M ""; do
    code="$firmware_dir/OVMF_CODE$suffix.fd"
    vars="$firmware_dir/OVMF_VARS$suffix.fd"
    if [[ -r "$code" && -r "$vars" ]]; then
      jq -n --arg code "$code" --arg vars "$vars" '{code: $code, vars: $vars}'
      exit 0
    fi
  done
done

echo "Install a matching non-Secure Boot AMD64 OVMF CODE and VARS pair." >&2
exit 1
