#!/usr/bin/env bash
set -euo pipefail

ipxe_binary=""
for candidate in \
  /usr/lib/ipxe/ipxe-amd64.efi \
  /usr/lib/ipxe/ipxe.efi \
  /usr/share/ipxe/ipxe-x86_64.efi \
  /usr/share/ipxe/ipxe.efi; do
  if [[ -r "$candidate" ]]; then
    ipxe_binary="$candidate"
    break
  fi
done

if [[ -z "$ipxe_binary" ]]; then
  echo "Install the host's AMD64 iPXE EFI package before staging Talos boot files." >&2
  exit 1
fi

if [[ "${1:-}" == --check ]]; then
  exit 0
fi

work_dir="$(mktemp -d)"
trap 'rm -rf -- "$work_dir"' EXIT

(
  cd -- "$work_dir"
  for asset in vmlinuz-amd64 initramfs-amd64.xz; do
    curl --fail --silent --show-error --location --retry 3 --connect-timeout 15 --max-time 600 \
      --proto '=https' --proto-redir '=https' --output "$asset" "$RELEASE_URL/$asset"
  done

  printf '%s  %s\n' "$KERNEL_SHA256" vmlinuz-amd64 "$INITRAMFS_SHA256" initramfs-amd64.xz |
    sha256sum --check --strict -
  printf '%s\n' "$IPXE_SCRIPT" > talos.ipxe
)

release_dir="$PXE_DIR/releases/$BOOT_REVISION"
sudo -n install -d -m 0755 -- "$release_dir"
if [[ ! -d /var/lib/libvirt/qemu/nvram ]]; then
  sudo -n install -d -m 0755 -- /var/lib/libvirt/qemu/nvram
fi

publish_asset() {
  local source="$1" destination="$2"
  sudo -n install -m 0644 -- "$source" "$destination.next"
  sudo -n mv -fT -- "$destination.next" "$destination"
}

# Publish the script last so a boot already in progress can finish fetching
# a consistent kernel and initramfs from its release directory.
publish_asset "$work_dir/vmlinuz-amd64" "$release_dir/vmlinuz-amd64"
publish_asset "$work_dir/initramfs-amd64.xz" "$release_dir/initramfs-amd64.xz"
publish_asset "$ipxe_binary" "$PXE_DIR/ipxe.efi"
publish_asset "$work_dir/talos.ipxe" "$PXE_DIR/talos.ipxe"
