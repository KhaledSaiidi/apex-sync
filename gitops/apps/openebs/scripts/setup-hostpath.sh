#!/bin/sh
set -eu

base_path="${OPENEBS_BASE_PATH:?missing OPENEBS_BASE_PATH}"
chown_requests_cpu="${OPENEBS_HOSTPATH_CHOWN_REQUESTS_CPU:?missing OPENEBS_HOSTPATH_CHOWN_REQUESTS_CPU}"
chown_requests_memory="${OPENEBS_HOSTPATH_CHOWN_REQUESTS_MEMORY:?missing OPENEBS_HOSTPATH_CHOWN_REQUESTS_MEMORY}"
chown_limits_cpu="${OPENEBS_HOSTPATH_CHOWN_LIMITS_CPU:?missing OPENEBS_HOSTPATH_CHOWN_LIMITS_CPU}"
chown_limits_memory="${OPENEBS_HOSTPATH_CHOWN_LIMITS_MEMORY:?missing OPENEBS_HOSTPATH_CHOWN_LIMITS_MEMORY}"

# Talos mounts a dedicated filesystem directly at the OpenEBS base path.
# Refuse a missing mount or a leftover directory on the parent filesystem.
path_type=DirectoryOrCreate
parent_mount=""
parent_volume=""
mount_check=""
case "$base_path" in
  /var/mnt/*)
    path_type=Directory
    parent_mount='            - name: mount-parent
              mountPath: /parent
              readOnly: true'
    parent_volume="        - name: mount-parent
          hostPath:
            path: ${base_path%/*}
            type: Directory"
    mount_check='test "$(stat -c %d /data)" != "$(stat -c %d /parent)" || exit 1'
    ;;
esac

nodes="$(kubectl get nodes -o custom-columns=NAME:.metadata.name --no-headers)"
[ -n "$nodes" ] || exit 1
while IFS= read -r node; do
  [ -n "$node" ] || continue

  cat <<EOF | kubectl apply -f -
apiVersion: batch/v1
kind: Job
metadata:
  name: openebs-hostpath-setup-$node
  namespace: openebs
  labels:
    app: openebs-hostpath-setup
spec:
  template:
    spec:
      restartPolicy: OnFailure
      nodeName: $node
      tolerations:
        - operator: Exists
      containers:
        - name: hostpath-setup
          image: docker.io/library/busybox:1.36.1
          resources:
            requests:
              cpu: "$chown_requests_cpu"
              memory: "$chown_requests_memory"
            limits:
              cpu: "$chown_limits_cpu"
              memory: "$chown_limits_memory"
          command:
            - sh
            - -c
            - |
              $mount_check
              chmod 0777 /data
          securityContext:
            runAsUser: 0
          volumeMounts:
            - name: openebs-data
              mountPath: /data
$parent_mount
      volumes:
        - name: openebs-data
          hostPath:
            path: "$base_path"
            type: $path_type
$parent_volume
EOF
done <<EOF
$nodes
EOF

kubectl wait --for=condition=complete job -l app=openebs-hostpath-setup -n openebs --timeout=1200s
kubectl delete job -n openebs -l app=openebs-hostpath-setup --ignore-not-found=true
