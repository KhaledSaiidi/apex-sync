locals {
  ansible_playbook     = "${local.repo_root}/ansible/playbooks/bootstrap.yml"
  ansible_requirements = "${local.repo_root}/ansible/requirements.yml"
  ansible_collections  = "${local.artifacts_dir}/ansible-collections"
  ansible_tmp          = "${local.artifacts_dir}/ansible-tmp"
  oidc_playbook        = "${local.repo_root}/ansible/playbooks/enable-talos-oidc.yml"
  platform_roles       = ["bootstrap_tooling", "kubernetes_api_proxy", "cilium_install", "argocd_install", "gitops_root_app"]
  ansible_environment = {
    ANSIBLE_COLLECTIONS_PATH   = local.ansible_collections
    ANSIBLE_LOCAL_TEMP         = local.ansible_tmp
    ANSIBLE_PYTHON_INTERPRETER = local.platform_config.ansible_python_interpreter
    APEX_SYNC_VARS             = local_file.ansible_vars.filename
  }
  ansible_sources = sort(concat(
    ["ansible.cfg", "ansible/playbooks/bootstrap.yml", "ansible/playbooks/bootstrap-talos.yml"],
    tolist(fileset(local.repo_root, "ansible/roles/talos_*/**")),
    flatten([for role in local.platform_roles : tolist(fileset(local.repo_root, "ansible/roles/${role}/**"))]),
  ))
}

resource "terraform_data" "artifacts" {
  input            = local.artifacts_dir
  triggers_replace = local.artifacts_dir

  lifecycle {
    precondition {
      condition     = local.custom_config.talos_worker_count > 0
      error_message = "Talos platform bootstrap needs at least one worker for Argo CD workloads."
    }

    precondition {
      condition     = local.custom_config.talos_control_plane_data_disk_count >= 1 && local.custom_config.talos_worker_data_disk_count >= 1
      error_message = "Talos OpenEBS requires at least one dedicated data disk per control-plane and worker VM."
    }
  }

  provisioner "local-exec" {
    command = "umask 077 && mkdir -p -- \"$APEX_SYNC_ARTIFACTS\" && chmod 0700 -- \"$APEX_SYNC_ARTIFACTS\""
    environment = {
      APEX_SYNC_ARTIFACTS = self.input
    }
  }
}

resource "local_file" "ansible_vars" {
  filename        = "${terraform_data.artifacts.output}/ansible-vars.yaml"
  file_permission = "0600"
  content = templatefile("${path.root}/../../modules/bootstrap_ansible/templates/talos_vars.tpl", {
    talos = local.talos_bootstrap
  })
}

resource "terraform_data" "ansible_collections" {
  triggers_replace = {
    path         = terraform_data.artifacts.output
    requirements = filesha256(local.ansible_requirements)
  }

  provisioner "local-exec" {
    command     = "umask 077 && mkdir -p -- \"$ANSIBLE_COLLECTIONS_PATH\" \"$ANSIBLE_LOCAL_TEMP\" && ansible-galaxy collection install -r \"$APEX_SYNC_REQUIREMENTS\" -p \"$ANSIBLE_COLLECTIONS_PATH\""
    working_dir = local.repo_root
    environment = {
      ANSIBLE_COLLECTIONS_PATH = local.ansible_collections
      ANSIBLE_LOCAL_TEMP       = local.ansible_tmp
      APEX_SYNC_REQUIREMENTS   = local.ansible_requirements
    }
  }
}

resource "terraform_data" "bootstrap_ansible" {
  triggers_replace = {
    sources       = sha256(join("", [for file in local.ansible_sources : filesha256("${local.repo_root}/${file}")]))
    talos_vars    = sha256(local_file.ansible_vars.content)
    platform_vars = sha256(local_sensitive_file.platform_vars.content)
    cilium        = sha256(local_file.cilium_values.content)
    argocd        = sha256(local_file.argocd_values.content)
    root_app      = sha256(local_file.argocd_root_app.content)
    collections   = terraform_data.ansible_collections.id
    interpreter   = local.platform_config.ansible_python_interpreter
  }

  provisioner "local-exec" {
    command     = "umask 077 && mkdir -p -- \"$ANSIBLE_LOCAL_TEMP\" && ansible-playbook --inventory 'localhost,' --connection local \"$APEX_SYNC_PLAYBOOK\" --extra-vars \"@$APEX_SYNC_VARS\" --extra-vars \"@$APEX_SYNC_PLATFORM_VARS\""
    working_dir = local.repo_root
    environment = merge(local.ansible_environment, {
      APEX_SYNC_PLAYBOOK      = local.ansible_playbook
      APEX_SYNC_PLATFORM_VARS = local_sensitive_file.platform_vars.filename
    })
  }
}

# A failed issuer check or partial OIDC rollout can be retried independently.
resource "terraform_data" "talos_oidc" {
  triggers_replace = {
    bootstrap = terraform_data.bootstrap_ansible.id
    playbook  = filesha256(local.oidc_playbook)
  }

  provisioner "local-exec" {
    command     = "umask 077 && ansible-playbook --inventory 'localhost,' --connection local \"$APEX_SYNC_PLAYBOOK\" --extra-vars \"@$APEX_SYNC_VARS\""
    working_dir = local.repo_root
    environment = merge(local.ansible_environment, {
      APEX_SYNC_PLAYBOOK = local.oidc_playbook
    })
  }
}

output "kubeconfig_path" {
  description = "Path to the verified private Talos admin kubeconfig on the bootstrap host."
  value       = local.kubeconfig_path
  depends_on  = [terraform_data.bootstrap_ansible]
}

output "oidc_kubeconfig_path" {
  description = "Credential-free kubectl OIDC configuration path after activation."
  value       = local.oidc_kubeconfig_path
  depends_on  = [terraform_data.talos_oidc]
}
