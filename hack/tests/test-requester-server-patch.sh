#!/usr/bin/env bash
# Render the requester ReplicaSet and check the server patch the fma dual-pods controller applies.
set -euo pipefail
cd "$(dirname "$0")/../.."

fail() {
  echo "requester server patch: $*" >&2
  exit 1
}

render() {
  helm template test charts/llm-d-modelservice -f examples/values-requester.yaml \
    --show-only templates/decode-requester-replicaset.yaml "$@"
}

checks=0
for case in example sidecar no-model-volume; do
  args=()
  case "$case" in
    sidecar)
      args+=(--set 'decode.containers[1].name=sidecar' --set 'decode.containers[1].image=busybox'
        --set 'decode.containers[1].command[0]=sleep')
      ;;
    no-model-volume)
      args+=(--set 'decode.containers[0].mountModelVolume=false' --set 'decode.volumes=null')
      ;;
  esac
  rendered=$(render "${args[@]+"${args[@]}"}")
  annotations=$(printf '%s\n' "$rendered" | yq e '.spec.template.metadata.annotations' -)
  if printf '%s\n' "$annotations" | grep -q '^dual-pod\.llm-d\.ai/'; then
    fail "$case: uses dual-pod.llm-d.ai annotations, which the controller does not read"
  fi
  [[ "$(printf '%s\n' "$rendered" | yq e '.spec.template.metadata.annotations["dual-pods.llm-d.ai/admin-port"]' -)" == 8081 ]] \
    || fail "$case: missing dual-pods.llm-d.ai/admin-port"
  patch=$(printf '%s\n' "$rendered" | yq e '.spec.template.metadata.annotations["dual-pods.llm-d.ai/server-patch"]' -)
  [[ -n "$patch" && "$patch" != null ]] || fail "$case: missing dual-pods.llm-d.ai/server-patch"

  # The InferencePool selects the server-providing Pod, and the ReplicaSet must not.
  [[ "$(printf '%s\n' "$patch" | yq e '.metadata.labels["llm-d.ai/role"]' -)" == decode ]] \
    || fail "$case: server-providing Pod lacks llm-d.ai/role=decode"
  [[ "$(printf '%s\n' "$patch" | yq e '.metadata.labels["llm-d.ai/inference-serving"]' -)" == true ]] \
    || fail "$case: server-providing Pod lacks the modelArtifacts labels"
  [[ "$(printf '%s\n' "$patch" | yq e '.metadata.labels | has("app")' -)" == true &&
    "$(printf '%s\n' "$patch" | yq e '.metadata.labels.app' -)" == null ]] \
    || fail "$case: server-providing Pod keeps the ReplicaSet's app label"

  # The patch replaces the requester container with vLLM under the name inference-server.
  [[ "$(printf '%s\n' "$patch" | yq e '.spec.containers[0]["$patch"]' -)" == replace ]] \
    || fail "$case: containers are merged into the requester container instead of replacing it"
  [[ "$(printf '%s\n' "$patch" | yq e '.spec.containers[1].name' -)" == inference-server ]] \
    || fail "$case: first decode container is not named inference-server"
  [[ "$(printf '%s\n' "$patch" | yq e '.spec.containers[1].readinessProbe.httpGet.port' -)" == 8200 ]] \
    || fail "$case: inference-server has no readinessProbe on the vLLM port"
  if [[ "$case" == sidecar ]]; then
    [[ "$(printf '%s\n' "$patch" | yq e '.spec.containers[2].name' -)" == sidecar ]] \
      || fail "$case: additional decode containers lost their names"
  fi

  # Every volume the containers mount is defined in the patch.
  mounts=$(printf '%s\n' "$patch" | yq e '[.spec.containers[] | select(has("volumeMounts")) | .volumeMounts[].name] | unique | .[]' -)
  volumes=$(printf '%s\n' "$patch" | yq e '[.spec.volumes[]?.name] | .[]' -)
  for mount in $mounts; do
    printf '%s\n' "$volumes" | grep -qx "$mount" || fail "$case: volumeMount $mount has no volume"
  done
  if [[ "$case" == no-model-volume ]]; then
    [[ -z "$volumes" ]] || fail "$case: unexpected volumes: $volumes"
  else
    printf '%s\n' "$volumes" | grep -qx model-storage || fail "$case: model-storage volume missing"
  fi
  checks=$((checks + 1))
done
echo "$checks requester server patch checks passed"
