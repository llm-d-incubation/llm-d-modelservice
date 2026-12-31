#!/usr/bin/env bash
# Render the routing sidecar with and without SSRF protection and check who gets the token.
set -euo pipefail
cd "$(dirname "$0")/../.."

fail() {
  echo "sidecar SSRF protection: $*" >&2
  exit 1
}

render() {
  helm template test charts/llm-d-modelservice --set prefill.replicas=1 --set encode.create=true "$@"
}

query() {
  printf '%s\n' "$rendered" | yq e "$1" - | sed '/^---$/d'
}

on=(--set routing.proxy.enableSSRFProtection=true --set routing.proxy.inferencePool=my-pool)
workloads='select(.kind == "Deployment" or .kind == "LeaderWorkerSet") | (.spec.template // .spec.leaderWorkerTemplate.workerTemplate).spec'
token=/var/run/secrets/kubernetes.io/serviceaccount
checks=0

for multinode in false true; do
  rendered=$(render --set "multinode=$multinode")
  if printf '%s\n' "$rendered" | grep -Eq 'ssrf|inference-pool|kind: Role|automountServiceAccountToken|sidecar-sa-token'; then
    fail "multinode=$multinode: default render mentions SSRF protection"
  fi

  rendered=$(render --set "multinode=$multinode" "${on[@]}")
  sidecar="$workloads | .initContainers[]? | select(.name == \"routing-proxy\")"
  args=$(query "$sidecar | .args[]")
  for arg in --enable-ssrf-protection=true '--inference-pool=$(POD_NAMESPACE)/my-pool'; do
    printf '%s\n' "$args" | grep -Fxq -- "$arg" || fail "multinode=$multinode: sidecar lacks $arg"
  done

  [[ "$(query "$sidecar | .env[] | select(.name == \"POD_NAMESPACE\") | .valueFrom.fieldRef.fieldPath")" == metadata.namespace ]] \
    || fail "multinode=$multinode: sidecar lacks POD_NAMESPACE"

  # The service account of the pods may read the pool and its pods, and nothing else.
  [[ "$(query 'select(.kind == "Role") | .rules[] | .resources[0] + ":" + (.verbs | join(","))' | sort | xargs)" == \
    "inferencepools:list,watch pods:list,watch" ]] || fail "multinode=$multinode: unexpected Role rules"
  [[ "$(query 'select(.kind == "RoleBinding") | .subjects[].name')" == "$(query "$workloads | .serviceAccountName" | sort -u)" ]] \
    || fail "multinode=$multinode: RoleBinding does not match the pods' service account"

  # Only the sidecar mounts a token.
  [[ "$(query "$workloads | .automountServiceAccountToken" | xargs)" == "false false false" ]] \
    || fail "multinode=$multinode: a role still automounts the token"
  [[ "$(query "$workloads | (.initContainers[]?, .containers[]) | select(.volumeMounts[]?.mountPath == \"$token\") | .name")" == routing-proxy ]] \
    || fail "multinode=$multinode: the token is not mounted in the sidecar only"
  [[ "$(query "$workloads | .volumes[]? | select(.projected.sources[]?.serviceAccountToken) | .name")" == \
    "$(query "$sidecar | .volumeMounts[].name")" ]] || fail "multinode=$multinode: the token volume is missing"
  checks=$((checks + 1))
done

for bad in "--set routing.proxy.inferencePool=" "--set requester.enable=true"; do
  # shellcheck disable=SC2086
  if render "${on[@]}" $bad >/dev/null 2>&1; then
    fail "rendering with $bad should fail"
  fi
  checks=$((checks + 1))
done
echo "$checks sidecar SSRF protection checks passed"
