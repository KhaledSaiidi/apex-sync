resource "kind_cluster" "default" {
  name            = var.cluster_name
  node_image      = var.node_image
  wait_for_ready  = false
  kubeconfig_path = var.kubeconfig_path

  kind_config {
    kind        = "Cluster"
    api_version = "kind.x-k8s.io/v1alpha4"

    networking {
      disable_default_cni = true
      kube_proxy_mode     = "none"
    }

    dynamic "node" {
      for_each = range(var.control_plane_count)

      content {
        role = "control-plane"

        # Each API server must present the public hostname through HAProxy.
        kubeadm_config_patches = [
          <<-YAML
          kind: ClusterConfiguration
          apiServer:
            certSANs:
              - ${var.kubernetes_api_dns_name}
          YAML
        ]
      }
    }

    dynamic "node" {
      for_each = range(var.worker_count)

      content {
        role = "worker"
      }
    }
  }
}
