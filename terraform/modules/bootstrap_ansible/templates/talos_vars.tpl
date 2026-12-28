cluster:
  kubeconfig:
    local_path: ${jsonencode(talos.kubeconfig_path)}

talos: ${jsonencode(talos)}
