locals {
  ansible_playbook = "${local.repo_root}/ansible/playbooks/bootstrap.yml"
  talos_sources = sort(concat(
    ["ansible.cfg", "ansible/playbooks/bootstrap.yml", "ansible/playbooks/bootstrap-talos.yml"],
    tolist(fileset(local.repo_root, "ansible/roles/talos_*/**")),
  ))
}

resource "terraform_data" "artifacts" {
  input            = local.artifacts_dir
  triggers_replace = local.artifacts_dir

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

resource "terraform_data" "bootstrap_ansible" {
  triggers_replace = {
    sources = sha256(join("", [for file in local.talos_sources : filesha256("${local.repo_root}/${file}")]))
    vars    = sha256(local_file.ansible_vars.content)
  }

  provisioner "local-exec" {
    command     = "umask 077 && mkdir -p -- \"$ANSIBLE_LOCAL_TEMP\" && ansible-playbook --inventory 'localhost,' --connection local \"$APEX_SYNC_PLAYBOOK\" --extra-vars \"@$APEX_SYNC_VARS\""
    working_dir = local.repo_root
    environment = {
      ANSIBLE_LOCAL_TEMP = "${local.artifacts_dir}/ansible-tmp"
      APEX_SYNC_PLAYBOOK = local.ansible_playbook
      APEX_SYNC_VARS     = local_file.ansible_vars.filename
    }
  }
}

output "kubeconfig_path" {
  description = "Path to the verified private Talos admin kubeconfig on the bootstrap host."
  value       = local.kubeconfig_path
  depends_on  = [terraform_data.bootstrap_ansible]
}
