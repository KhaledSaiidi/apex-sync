"""Publish only the credential-free kubelogin configuration after verification."""

import sys
from pathlib import Path

import yaml


def publish(path, domain, api_subdomain):
    name, ca = sys.stdin.read().strip().splitlines()
    if not name or not ca or not path.is_file() or path.is_symlink():
        raise ValueError
    config = yaml.safe_load(path.read_text())

    context = f"oidc@{name}"
    expected = {
        "apiVersion": "v1",
        "kind": "Config",
        "clusters": [{
            "name": name,
            "cluster": {
                "server": f"https://{api_subdomain}.{domain}:6443",
                "certificate-authority-data": ca,
            },
        }],
        "users": [{
            "name": "oidc",
            "user": {
                "exec": {
                    "apiVersion": "client.authentication.k8s.io/v1",
                    "interactiveMode": "IfAvailable",
                    "command": "kubectl",
                    "args": [
                        "oidc-login",
                        "get-token",
                        f"--oidc-issuer-url=https://keycloak.{domain}/realms/oidc",
                        "--oidc-client-id=kubectl",
                        "--oidc-extra-scope=groups",
                        "--token-cache-storage=keyring",
                    ],
                },
            },
        }],
        "contexts": [{"name": context, "context": {"cluster": name, "user": "oidc"}}],
        "current-context": context,
    }
    if config != expected:
        raise ValueError
    sys.stdout.write(yaml.safe_dump(expected, sort_keys=False))


if __name__ == "__main__":
    try:
        publish(Path(sys.argv[1]), sys.argv[2], sys.argv[3])
    except (OSError, ValueError, TypeError, IndexError, KeyError, yaml.YAMLError):
        sys.exit("Refusing to publish a missing or unexpected OIDC kubeconfig.")
