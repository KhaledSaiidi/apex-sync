"""Local Talos lifecycle checks shared by the four bootstrap roles."""

import fcntl
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

import yaml


class BootstrapError(Exception):
    pass


class ProbeUnavailable(BootstrapError):
    pass


def run(arguments, description):
    try:
        result = subprocess.run(arguments, capture_output=True, text=True, timeout=25, check=False)
    except subprocess.TimeoutExpired:
        raise ProbeUnavailable(f"Timed out while {description}.") from None
    if result.returncode:
        # Some Talos commands can include machine configuration in diagnostics.
        raise ProbeUnavailable(f"Failed while {description} (exit {result.returncode}).")
    return result.stdout


def wait_for(description, probe, timeout=600):
    deadline = time.monotonic() + timeout
    last_error = ""
    while True:
        try:
            result = probe()
            if result:
                return result
        except ProbeUnavailable as error:
            last_error = f" {error}"
        if time.monotonic() >= deadline:
            raise BootstrapError(f"Timed out waiting for {description}.{last_error}")
        time.sleep(5)


def read_resource_stream(text):
    decoder = json.JSONDecoder()
    resources = []
    while text := text.lstrip():
        resource, end = decoder.raw_decode(text)
        resources.append(resource)
        text = text[end:]
    return resources


def publish_private(path, content):
    if path.is_file() and path.read_bytes() == content:
        path.chmod(0o600)
        return False
    with tempfile.TemporaryDirectory(dir=path.parent) as directory:
        staged = Path(directory) / path.name
        with staged.open("wb") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.replace(staged, path)
        parent = os.open(path.parent, os.O_RDONLY | os.O_DIRECTORY)
        try:
            os.fsync(parent)
        finally:
            os.close(parent)
    return True


def persistent_documents(config):
    # UnattendedInstallConfig is a first-boot instruction and may be consumed.
    return [doc for doc in yaml.safe_load_all(config) if doc and doc.get("kind") != "UnattendedInstallConfig"]


class TalosBootstrap:
    def __init__(self, handoff):
        self.control_plane = handoff["control_plane"]
        self.workers = handoff["workers"]
        self.nodes = self.control_plane + self.workers
        self.seed = self.control_plane[0]
        self.control_plane_ips = ",".join(node["ip"] for node in self.control_plane)
        self.cluster_name = handoff["cluster_name"]
        self.api_url = f'https://{handoff["api_host"]}:{handoff["api_port"]}'
        self.api_dns = handoff["public_api_dns_name"]
        self.api_host = handoff["api_host"]
        self.release = handoff["release"]
        self.state = Path(handoff["state_dir"])
        self.kubeconfig = Path(handoff["kubeconfig_path"])
        self.talosctl = str(self.state / "talosctl")
        self.talosconfig = self.state / "talosconfig"
        self.secrets = self.state / "secrets.yaml"
        self.requested = self.state / "etcd-bootstrap-requested"
        self.initialized = self.state / "etcd-initialized"
        self.oidc_patch = self.state / "oidc-requested"
        self.oidc_issuer = handoff["oidc_issuer_url"]
        self.changed = False

    def talos(self, arguments, description, node=None, insecure=False):
        options = []
        if node:
            options = ["--nodes", node["ip"]]
            if insecure:
                options.append("--insecure")
            else:
                endpoints = node["ip"] if node in self.control_plane else self.control_plane_ips
                options += ["--endpoints", endpoints, "--talosconfig", str(self.talosconfig)]
        return run([self.talosctl, *arguments, *options], description)

    def resources(self, node, resource_type, resource_id=None, insecure=False):
        arguments = ["get", resource_type]
        if resource_id:
            arguments.append(resource_id)
        response = self.talos(
            [*arguments, "--output", "json"], f'reading {resource_type} on {node["name"]}', node, insecure
        )
        return read_resource_stream(response)

    def spec(self, node, resource_type, resource_id, insecure=False):
        resources = self.resources(node, resource_type, resource_id, insecure)
        if len(resources) != 1:
            raise ProbeUnavailable(f'{node["name"]} has no unique {resource_id} resource.')
        return resources[0]["spec"]

    def verify_identity(self, node, identity):
        if identity.get("uuid", "").lower() != node["domain_id"].lower():
            raise BootstrapError(f'{node["name"]} does not report the libvirt VM UUID in its handoff.')

    def disk(self, node, role, insecure=False):
        serial = node[role]["serial"]
        matching = [
            entry for entry in self.resources(node, "Disks.block.talos.dev", insecure=insecure)
            if entry["spec"].get("serial") == serial
        ]
        if not matching:
            raise ProbeUnavailable(f'{node["name"]} has not reported its expected {role} serial.')
        if len(matching) != 1 or matching[0]["spec"].get("readonly"):
            raise BootstrapError(f'{node["name"]} does not have one writable {role} with its expected serial.')
        return matching[0]

    def fresh(self, node):
        status = self.spec(node, "MachineStatuses.runtime.talos.dev", "machine", insecure=True)
        if status["stage"] != "maintenance":
            return False
        self.verify_identity(node, self.spec(node, "SystemInformations.hardware.talos.dev", "systeminformation", True))
        discovery = self.spec(node, "DiscoveredVolumesStatuses.block.talos.dev", "discovered-volumes-status", True)
        if not discovery.get("ready"):
            return False
        volumes = [entry["spec"] for entry in self.resources(node, "DiscoveredVolumes.block.talos.dev", insecure=True)]
        for role in ("root_disk", "data_disk"):
            disk = self.disk(node, role, insecure=True)
            disk_id = disk["metadata"]["id"]
            device_path = disk["spec"]["dev_path"]
            disk_volume = next((volume for volume in volumes if volume.get("dev_path") == device_path), None)
            if not disk_volume or disk_volume.get("type") != "disk":
                return False
            if any(disk_volume.get(key) for key in ("name", "uuid", "label", "partition_uuid")) or any(
                volume.get("parent") == disk_id or volume.get("parent_dev_path") == device_path for volume in volumes
            ):
                raise BootstrapError(f'{node["name"]} has existing data on its {role}. Recover it before retrying.')
        return True

    def config_path(self, node):
        return self.state / f'{node["name"]}.yaml'

    def configure(self):
        client_version = self.talos(["version", "--client", "--short"], "checking the Talos client version")
        if not shutil.which("kubectl") or self.release["talos_version"] not in client_version.split():
            raise BootstrapError("Install kubectl and provide the pinned talosctl before bootstrapping Talos.")
        if not self.secrets.exists():
            if self.talosconfig.exists() or self.kubeconfig.exists() or any(self.state.glob("*.yaml")) or any(
                self.state.glob("*-installed")
            ) or self.requested.exists() or self.initialized.exists() or self.oidc_patch.exists():
                raise BootstrapError("Talos cluster secrets are missing. Restore the original secrets.yaml before retrying.")
            for node in self.nodes:
                wait_for(f'{node["name"]} to prove it is a fresh VM before generating cluster secrets', lambda: self.fresh(node))
            with tempfile.TemporaryDirectory(dir=self.state) as directory:
                secrets = Path(directory) / "secrets.yaml"
                self.talos(["gen", "secrets", "--output-file", str(secrets)], "generating Talos cluster secrets")
                self.changed |= publish_private(self.secrets, secrets.read_bytes())
        self.secrets.chmod(0o600)

        common = [
            "gen", "config", self.cluster_name, self.api_url, "--with-secrets", str(self.secrets),
            "--talos-version", self.release["talos_version"], "--kubernetes-version", self.release["kubernetes_version"],
            "--additional-sans", f"{self.api_host},{self.api_dns}", "--install-image", self.release["installer_image"],
            "--with-docs=false", "--with-examples=false",
        ]
        with tempfile.TemporaryDirectory(dir=self.state) as directory:
            directory = Path(directory)
            if not self.talosconfig.exists():
                staged = directory / "talosconfig"
                self.talos([*common, "--output-types", "talosconfig", "--output", str(staged)], "generating talosconfig")
                self.talos(["config", "endpoint", *self.control_plane_ips.split(","), "--talosconfig", str(staged)], "setting Talos endpoints")
                self.changed |= publish_private(self.talosconfig, staged.read_bytes())
            self.talosconfig.chmod(0o600)
            for node in self.nodes:
                patch_path = directory / f'{node["name"]}-patch.yaml'
                patch_path.write_text(yaml.safe_dump_all(self.config_patch(node)))
                staged = directory / f'{node["name"]}.yaml'
                role = "controlplane" if node in self.control_plane else "worker"
                self.talos([
                    *common, "--output-types", role, "--output", str(staged),
                    "--config-patch", f"@{patch_path}",
                ], f'rendering {node["name"]} machine configuration')
                self.changed |= publish_private(self.config_path(node), staged.read_bytes())

    def config_patch(self, node):
        root_serial = node["root_disk"]["serial"]
        data_serial = node["data_disk"]["serial"]
        if not data_serial or data_serial == root_serial:
            raise BootstrapError(f'{node["name"]} needs a distinct OpenEBS data disk.')
        patch = [
            {"kind": "HostnameConfig", "hostname": node["name"], "auto": "off"},
            {"kind": "KubePrismConfig", "port": 7445},
            {
                "kind": "UnattendedInstallConfig", "reboot": True,
                "provisioning": {"wipe": False, "diskSelector": {"match": f'disk.serial == {json.dumps(root_serial)}'}},
            },
            {
                "kind": "UserVolumeConfig", "name": "openebs",
                "provisioning": {
                    "diskSelector": {"match": f'disk.serial == {json.dumps(data_serial)}'},
                    "minSize": "1GiB",
                },
            },
        ]
        if node in self.control_plane:
            patch += [{"kind": kind, "$patch": "delete"} for kind in ("KubeFlannelCNIConfig", "KubeProxyConfig")]
        return [{"apiVersion": "v1alpha1", **document} for document in patch]

    def installed(self, node):
        identity = self.spec(node, "SystemInformations.hardware.talos.dev", "systeminformation")
        self.verify_identity(node, identity)
        status = self.spec(node, "MachineStatuses.runtime.talos.dev", "machine")
        if status["stage"] != "running":
            return False
        disk = self.disk(node, "root_disk")
        system_disk = self.spec(node, "SystemDisks.block.talos.dev", "system-disk")
        if system_disk.get("diskID") != disk["metadata"]["id"]:
            raise BootstrapError(f'{node["name"]} is using a different system disk than the intended root disk.')
        self.config_state(node)
        return True

    def oidc_document(self):
        return {
            "apiVersion": "v1alpha1",
            "kind": "KubeAuthenticationConfig",
            "configuration": {
                "apiVersion": "apiserver.config.k8s.io/v1",
                "kind": "AuthenticationConfiguration",
                "anonymous": {
                    "enabled": True,
                    "conditions": [{"path": path} for path in ("/livez", "/readyz", "/healthz")],
                },
                "jwt": [{
                    "issuer": {"url": self.oidc_issuer, "audiences": ["kubectl"]},
                    "claimMappings": {
                        "username": {"claim": "email", "prefix": "oidc:"},
                        "groups": {"claim": "groups", "prefix": "oidc:"},
                    },
                }],
            },
        }

    def config_state(self, node):
        config = self.spec(node, "MachineConfigs.config.talos.dev", "persistent")
        current = persistent_documents(config)
        base = self.config_path(node)
        if current == persistent_documents(base.read_text()):
            return "base"

        # A retry can encounter either side of a previously requested OIDC
        # change. Compare the entire config, including all unrelated documents.
        if node in self.control_plane and self.oidc_patch.exists():
            if yaml.safe_load(self.oidc_patch.read_text()) != self.oidc_document():
                raise BootstrapError("The saved OIDC request differs from the configured issuer.")
            expected = self.talos(
                ["machineconfig", "patch", str(base), "--patch", f"@{self.oidc_patch}"],
                f'rendering the expected OIDC configuration for {node["name"]}',
            )
            if current == persistent_documents(expected):
                return "oidc"
        raise BootstrapError(f'{node["name"]} has a different persisted machine config. Review the change before retrying.')

    def ensure_installed(self, node):
        marker = self.state / f'{node["name"]}-installed'

        def probe():
            try:
                return "installed" if self.installed(node) else None
            except ProbeUnavailable:
                return "fresh" if self.fresh(node) else None

        if wait_for(f'{node["name"]} to report an authenticated install or a blank maintenance disk', probe) == "fresh":
            if marker.exists():
                raise BootstrapError(f'{node["name"]} was already installed and now reports maintenance mode. Recover it before retrying.')
            try:
                self.talos(["apply-config", "--file", str(self.config_path(node))], f'installing {node["name"]}', node, True)
            except ProbeUnavailable:
                # The server may have accepted the config before the connection closed.
                # Wait for authenticated state and let the next run probe again.
                pass
            wait_for(f'{node["name"]} to reboot and authenticate with its persisted config', lambda: self.installed(node), timeout=900)
            self.changed = True
        self.changed |= publish_private(marker, f'{node["domain_id"]}\n'.encode())

    def install_control_plane(self):
        for node in self.control_plane:
            self.ensure_installed(node)

    def etcd_state(self):
        statuses = [self.spec(node, "EtcdMembershipStatuses.etcd.talos.dev", "etcd") for node in self.control_plane]
        if any(status.get("phase") == "member" for status in statuses):
            return "member"
        if all(status.get("phase") == "joining" and not status.get("memberID") and not status.get("error") for status in statuses):
            for node in self.control_plane:
                for resource_type in ("EtcdBootstrapRequests.etcd.talos.dev", "EtcdLaunchSpecs.etcd.talos.dev"):
                    if self.resources(node, resource_type):
                        return None
            return "uninitialized"
        return None

    def kubectl(self, path, *arguments):
        return run(["kubectl", "--kubeconfig", str(path), "--request-timeout=10s", *arguments], "querying the Kubernetes API")

    def kubeconfig_ready(self, path):
        config = yaml.safe_load(path.read_text())
        if len(config["clusters"]) != 1 or config["clusters"][0]["cluster"]["server"] != self.api_url:
            raise BootstrapError("The Talos kubeconfig does not target the configured private API endpoint.")
        self.kubectl(path, "get", "--raw=/readyz")
        return True

    def bootstrap(self):
        state = wait_for("observable etcd membership on the control-plane nodes", self.etcd_state)
        if state == "uninitialized" and not self.requested.exists() and not self.initialized.exists():
            self.changed |= publish_private(self.requested, f'{self.seed["domain_id"]}\n'.encode())
            try:
                self.talos(["bootstrap"], "sending the first etcd bootstrap request", self.seed)
            except ProbeUnavailable:
                pass
        # A request may already be in progress even if the previous command lost
        # its response. An ambiguous outcome never authorizes another bootstrap.
        wait_for(
            "an etcd member after bootstrap (inspect the existing request and etcd state before recovery)",
            lambda: self.etcd_state() == "member",
        )
        self.changed |= publish_private(self.initialized, b"initialized\n")
        if self.kubeconfig.exists():
            try:
                if self.kubeconfig_ready(self.kubeconfig):
                    self.kubeconfig.chmod(0o600)
                    return
            except ProbeUnavailable:
                pass
        with tempfile.TemporaryDirectory(dir=self.kubeconfig.parent) as directory:
            staged = Path(directory) / "kubeconfig"

            def fetch():
                self.talos(["kubeconfig", "--merge=false", "--force", str(staged)], "fetching the admin kubeconfig", self.seed)
                return True

            wait_for("the admin kubeconfig", fetch)
            wait_for("the Kubernetes API via the private listener", lambda: self.kubeconfig_ready(staged))
            self.changed |= publish_private(self.kubeconfig, staged.read_bytes())

    def admin_ready(self, node):
        # Probe this API server directly so another healthy HAProxy backend
        # cannot mask a failed rollout. Also check the private admin endpoint.
        direct_server = f'--server=https://{node["ip"]}:6443'
        self.kubectl(self.kubeconfig, direct_server, "get", "--raw=/readyz")
        self.kubectl(self.kubeconfig, direct_server, "get", "node", node["name"], "-o", "name")
        self.kubectl(self.kubeconfig, "get", "node", node["name"], "-o", "name")
        return True

    def enable_oidc(self):
        if not self.oidc_issuer.startswith("https://"):
            raise BootstrapError("The Kubernetes OIDC issuer must use HTTPS.")
        if self.oidc_patch.exists() and yaml.safe_load(self.oidc_patch.read_text()) != self.oidc_document():
            raise BootstrapError("The saved OIDC request differs from the configured issuer.")

        for node in self.control_plane:
            if not self.installed(node):
                raise BootstrapError(f'{node["name"]} is not running.')
            wait_for(f'admin access on {node["name"]}', lambda: self.admin_ready(node))

        # Record the exact requested change before the first RPC. If a response
        # is lost, the next run checks persisted state before sending another.
        self.changed |= publish_private(self.oidc_patch, yaml.safe_dump(self.oidc_document()).encode())
        for node in self.control_plane:
            if self.config_state(node) == "base":
                self.talos(
                    ["patch", "machineconfig", "--mode=no-reboot", "--patch", f"@{self.oidc_patch}"],
                    f'enabling OIDC on {node["name"]}', node,
                )
                self.changed = True
            wait_for(
                f'OIDC configuration on {node["name"]}',
                lambda: self.config_state(node) == "oidc",
            )
            wait_for(f'admin access after OIDC on {node["name"]}', lambda: self.admin_ready(node))

    def install_workers(self):
        for node in self.workers:
            self.ensure_installed(node)
        for node in self.nodes:
            wait_for(f'{node["name"]} to register with Kubernetes', lambda: self.registered(node))
            wait_for(f'{node["name"]} to mount the OpenEBS data disk', lambda: self.openebs_ready(node))

    def openebs_ready(self, node):
        disk = self.disk(node, "data_disk")
        volume = self.spec(node, "VolumeStatuses.block.talos.dev", "u-openebs")
        if volume["phase"] == "failed":
            raise BootstrapError(f'{node["name"]} failed to provision its OpenEBS volume.')
        if volume["phase"] != "ready":
            return False
        if volume.get("parentID") != disk["metadata"]["id"]:
            raise BootstrapError(f'{node["name"]} has an OpenEBS volume on the wrong disk.')
        # A formatted partition can be ready before the mount is available.
        self.talos(["df", "u-openebs"], f'checking the OpenEBS mount on {node["name"]}', node)
        return True

    def registered(self, node):
        result = json.loads(self.kubectl(self.kubeconfig, "get", "node", node["name"], "-o", "json"))
        status = result["status"]
        uuid = status.get("nodeInfo", {}).get("systemUUID")
        if not uuid:
            return False
        self.verify_identity(node, {"uuid": uuid})
        return any(
            address["type"] == "InternalIP" and address["address"] == node["ip"]
            for address in status.get("addresses", [])
        )


def main():
    os.umask(0o077)
    bootstrap = TalosBootstrap(json.load(sys.stdin))
    phases = {
        "configure": bootstrap.configure,
        "control-plane": bootstrap.install_control_plane,
        "bootstrap": bootstrap.bootstrap,
        "workers": bootstrap.install_workers,
        "oidc": bootstrap.enable_oidc,
    }
    with (bootstrap.state / ".bootstrap.lock").open("a") as lock:
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            raise BootstrapError("Another Talos bootstrap task is using this deployment directory.") from None
        phases[sys.argv[1]]()
    print("changed" if bootstrap.changed else "ok")


if __name__ == "__main__":
    try:
        main()
    except BootstrapError as error:
        sys.exit(str(error))
    except (OSError, KeyError, TypeError, ValueError, yaml.YAMLError):
        sys.exit("Talos bootstrap received invalid or unreadable deployment data. Check the local artifacts and node state.")
