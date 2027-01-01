# Talos libvirt VMs

This module manages local AMD64 QEMU/KVM guests, QCOW2 disks, the NAT network, and PXE boot files. Blank guests fall back to network boot and reach Talos maintenance mode. The installed disk takes priority on later boots. The module returns node and release metadata for the Talos Ansible play described in [iteration 3](../../../docs/talos-bootstrap-plan.md#iteration-3--port-the-talos-bootstrap-play-and-make-retries-safe).

The caller configures `dmacvicar/libvirt` with `uri = "qemu:///system"` on the same machine that runs Terraform. That host needs KVM/libvirt, a matching AMD64 OVMF CODE and VARS pair, a packaged AMD64 iPXE EFI binary, `xsltproc`, Bash, `jq`, `curl`, and `sha256sum`. The Terraform account needs permission to manage the local libvirt connection and noninteractive `sudo` to stage and remove PXE files. Give each deployment on a host a distinct name and IPv4 subnet.

## Input and output mapping

The [Talos root stack](../../stack/talos/main.tf) groups the scalar values in [override-config/talos.yaml](../../../override-config/talos.yaml) into these Terraform inputs.

| Input | Values |
| --- | --- |
| `deployment_name`, `storage_base_path` | The cluster name and `talos_storage_base_path`. The pool lives at `<storage_base_path>/<deployment_name>-talos`. |
| `release` | `talos_version` and `talos_kubernetes_version`, the two PXE asset SHA-256 digests, `talosctl_sha256`, and `talos_installer_sha256`. |
| `network` | `talos_network_cidr` and `{ first, last }` ranges for `control_plane`, `worker`, `dhcp`, and `load_balancer`. Offsets are inclusive. Host offset `1` is the bridge and TFTP server. |
| `node_groups` | `control_plane` and `worker` entries with the corresponding `count`, `vcpus`, `memory_mib`, `root_disk_gib`, `data_disk_count`, and `data_disk_gib` settings. |

`control_plane_nodes` and `worker_nodes` are ordered by reserved slot. Each entry identifies the domain, reserved IP and MAC, and the volume ID, serial, and stable guest path for the root and first data disks. The module returns a null data disk when the count is zero. The platform stack requires a data disk on each VM for OpenEBS. `network` returns the bridge address and reserved load-balancer endpoints. `release` returns the installer image reference and matching `talosctl` download and digest. The release defaults in the YAML use Talos `v1.15.0` and Kubernetes `1.36.4`. Update the version and corresponding digests together. [Talos release assets](https://github.com/siderolabs/talos/releases/tag/v1.15.0) · [Talos Kubernetes support matrix](https://docs.siderolabs.com/talos/v1.15/getting-started/support-matrix)

The network reserves each group's full address range up front. Changing the active VM count within the reserved ranges leaves the network definition stable. Changing the ranges themselves can replace the network with the pinned libvirt provider, so review those plans with the affected VMs in mind. PXE asset updates stage verified downloads before switching the boot script, and each deployment has its own PXE directory under `/var/lib/libvirt/pxe/apex-sync/`.

The VM, DHCP, and iPXE design was adapted from [OpenStack-Talos-Control](../../../../OpenStack-Talos-Control/terraform/talos-cluster-bootstrap/talos-k8s-infra.tf) at `ae66376e34eec1195e80d0ee74c0a60759574504`. [Libvirt provider source](https://github.com/dmacvicar/terraform-provider-libvirt/tree/v0.8.3) · [Talos PXE boot](https://docs.siderolabs.com/talos/v1.15/platform-specific-installations/bare-metal-platforms/pxe)
