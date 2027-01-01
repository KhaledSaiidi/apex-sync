#!/usr/bin/env bash
set -euo pipefail
umask 077

operation="$1"
artifacts="$2"
cluster="$3"
module="$PWD/../../modules/talos_libvirt"

fail() {
  echo "Talos preflight: $*" >&2
  exit 1
}

for tool in virsh sudo haproxy ansible-playbook; do
  command -v "$tool" >/dev/null || fail "Missing $tool."
done
virsh -c qemu:///system list --all >/dev/null || fail "Cannot access system libvirt."
sudo -n test -w /etc/haproxy/haproxy.cfg || fail "Noninteractive HAProxy write access is required."
pxe_parent=/var/lib/libvirt/pxe/apex-sync
while ! sudo -n test -d "$pxe_parent"; do
  [[ "$pxe_parent" != /var/lib/libvirt ]] || fail "Cannot access the libvirt directory."
  pxe_parent="$(dirname "$pxe_parent")"
done
sudo -n test -w "$pxe_parent" || fail "Cannot write to the PXE directory."
[[ "$operation" == bootstrap ]] || exit 0

for tool in ansible-galaxy kubectl curl sha256sum xsltproc python3; do
  command -v "$tool" >/dev/null || fail "Missing $tool."
done
[[ "$(uname -m)" == x86_64 && -c /dev/kvm ]] || fail "AMD64 with KVM is required."
virsh -c qemu:///system domcapabilities --virttype kvm --machine q35 >/dev/null ||
  fail "System libvirt cannot run KVM/Q35 guests."
bash "$module/scripts/find-ovmf.sh" >/dev/null
bash "$module/scripts/stage-pxe.sh" --check
# A fresh host or a previous cleanup can leave only global/defaults sections.
config="$(sudo -n cat /etc/haproxy/haproxy.cfg)"
if grep -Eq '^[[:space:]]*(frontend|listen)[[:space:]]' <<< "$config"; then
  sudo -n haproxy -c -f /etc/haproxy/haproxy.cfg >/dev/null || fail "Invalid HAProxy configuration."
fi

# The public ports are shared by the host. A private listener for a second
# deployment is fine, but never take over another cluster's public endpoints.
if [[ "$config" == *'# BEGIN APEX-SYNC KUBERNETES API'* ]]; then
  fail "The Kind API already owns TCP/6443. Complete Kind cleanup before starting Talos."
fi
if [[ "$config" == *'# BEGIN APEX-SYNC KIND PUBLIC GATEWAY '* ]]; then
  fail "Kind still owns the public gateway. Complete Kind cleanup before starting Talos."
fi
# Only the stock gateway block can be replaced. Preserve customized listeners.
if [[ "$config" == *'# BEGIN APEX-SYNC PUBLIC GATEWAY'* ]]; then
  gateway="$(sed -n '/^# BEGIN APEX-SYNC PUBLIC GATEWAY$/,/^# END APEX-SYNC PUBLIC GATEWAY$/p' <<< "$config")"
  packaged="$(sed -n '/^# BEGIN APEX-SYNC PUBLIC GATEWAY$/,/^# END APEX-SYNC PUBLIC GATEWAY$/p' "$PWD/../../../scripts/haproxy-public-gateway.cfg")"
  [[ "$gateway" == "$packaged" ]] || fail "The existing HAProxy gateway has custom settings."
fi
while IFS= read -r owner; do
  [[ "$owner" == "$cluster" ]] || fail "Another deployment owns the public HAProxy listeners."
done < <(sed -nE 's/^# BEGIN APEX-SYNC TALOS PUBLIC (GATEWAY|API) //p' <<< "$config")

storage="$TF_VAR_talos_storage_base_path"
[[ -d "$storage" ]] || fail "Create the configured libvirt storage base directory first."
cpu=0
memory=0
disk=0
for group in control_plane worker; do
  prefix="TF_VAR_talos_${group}_"
  count="${prefix}count"
  vcpus="${prefix}vcpus"
  ram="${prefix}memory_mib"
  root="${prefix}root_disk_gib"
  data_count="${prefix}data_disk_count"
  data_size="${prefix}data_disk_gib"
  for key in "$count" "$vcpus" "$ram" "$root" "$data_count" "$data_size"; do
    [[ "${!key}" =~ ^(0|[1-9][0-9]*)$ ]] || fail "Invalid capacity value for $key."
  done
  cpu=$((cpu + ${!count} * ${!vcpus}))
  memory=$((memory + ${!count} * ${!ram}))
  disk=$((disk + ${!count} * (${!root} + ${!data_count} * ${!data_size})))
done
host_cpu="$(nproc)"
host_memory="$(awk '/^MemAvailable:/ {print int($2/1024)}' /proc/meminfo)"
# Count the current deployment's running guests only once on a retry.
running="$(virsh -c qemu:///system list --name)"
while IFS= read -r guest; do
  [[ "$guest" =~ ^$cluster-(cp|worker)-[0-9]+$ ]] || continue
  used="$(LC_ALL=C virsh -c qemu:///system dominfo "$guest" | awk '/^Used memory:/ {print int($3/1024)}')"
  host_memory=$((host_memory + used))
done <<< "$running"
free_bytes="$(df -B1 --output=avail "$storage" | tail -1)"
# Account for already allocated QCOW2 blocks on a retry of this deployment.
pool="$storage/$cluster-talos"
if sudo -n test -d "$pool"; then
  allocated="$(sudo -n du -sx -B1 -- "$pool" | cut -f1)"
  free_bytes=$((free_bytes + allocated))
fi
echo "Talos capacity: $cpu vCPUs, $memory MiB RAM, $disk GiB virtual disks." >&2
(( cpu <= host_cpu )) || fail "Need $cpu vCPUs, host has $host_cpu."
(( memory < host_memory )) || fail "Need $memory MiB plus host overhead, host has $host_memory MiB available."
(( disk * 1024 ** 3 <= free_bytes )) || fail "Insufficient disk space for $disk GiB in $storage."

# Ansible uses this exact private binary, including on retries. Authenticate
# the file before executing it and publish only a fully verified download.
version="$TF_VAR_talos_version"
digest="$TF_VAR_talosctl_sha256"
[[ "$version" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && "$digest" =~ ^[a-f0-9]{64}$ ]] ||
  fail "Invalid talosctl version or SHA-256 pin."
state="$artifacts/machine-config"
[[ ! -L "$state" && ! -L "$state/talosctl" ]] || fail "Unexpected Talos client symlink."
install -d -m 0700 -- "$artifacts" "$state"
binary="$state/talosctl"
if [[ ! -f "$binary" ]]; then
  staged="$(mktemp "$state/.talosctl.XXXXXXXX")"
  trap 'rm -f -- "$staged"' EXIT
  curl -fsSL --retry 3 --connect-timeout 15 --max-time 300 --proto '=https' --proto-redir '=https' \
    -o "$staged" "https://github.com/siderolabs/talos/releases/download/$version/talosctl-linux-amd64"
  printf '%s  %s\n' "$digest" "$staged" | sha256sum --check --strict --status || fail "Bad talosctl checksum."
  chmod 0700 "$staged"
  mv -T -- "$staged" "$binary"
fi
printf '%s  %s\n' "$digest" "$binary" | sha256sum --check --strict --status ||
  fail "The cached talosctl does not match the configured checksum."
"$binary" version --client --short | grep -Fw -- "$version" >/dev/null ||
  fail "The cached talosctl does not report $version."
