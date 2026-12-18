#!/usr/bin/env bash
# Render DRA releases and check the ResourceClaimTemplate names the pods refer to.
set -euo pipefail
cd "$(dirname "$0")/../.."

fail() {
  echo "DRA claim templates: $*" >&2
  exit 1
}

render() {
  local release=$1
  shift
  helm template "$release" charts/llm-d-modelservice --set accelerator.dra=true \
    --set prefill.replicas=1 --set encode.create=true --set encode.replicas=1 "$@"
}

templates() {
  yq e 'select(.kind == "ResourceClaimTemplate") | .metadata.name' - | sed '/^---$/d' | sort -u
}

references() {
  yq e '.. | select(has("resourceClaimTemplateName")) | .resourceClaimTemplateName' - | sed '/^---$/d' | sort -u
}

checks=0
for multinode in false true; do
  alpha=$(render alpha --set "multinode=$multinode")
  beta=$(render beta --set "multinode=$multinode")
  alpha_templates=$(printf '%s\n' "$alpha" | templates)
  beta_templates=$(printf '%s\n' "$beta" | templates)

  # One template per role, and every pod refers to a template of its own release.
  [[ "$(printf '%s\n' "$alpha_templates" | grep -c .)" == 3 ]] \
    || fail "multinode=$multinode: expected 3 templates, got: $alpha_templates"
  [[ "$alpha_templates" == "$(printf '%s\n' "$alpha" | references)" ]] \
    || fail "multinode=$multinode: pods refer to templates that are not rendered"

  # Releases in one namespace must not claim the same object.
  shared=$(comm -12 <(printf '%s\n' "$alpha_templates") <(printf '%s\n' "$beta_templates"))
  [[ -z "$shared" ]] || fail "multinode=$multinode: releases alpha and beta both create: $shared"
  checks=$((checks + 1))
done

# A template that the chart does not create keeps the name the user has to provide.
external=$(render alpha --set accelerator.resourceClaimTemplates.nvidia=null)
[[ -z "$(printf '%s\n' "$external" | templates)" ]] || fail "external template: chart still renders one"
[[ "$(printf '%s\n' "$external" | references)" == \
  "$(printf '%s\n' nvidia-decode-claim-template nvidia-encode-claim-template nvidia-prefill-claim-template)" ]] \
  || fail "external template: referenced names changed"
checks=$((checks + 1))
echo "$checks DRA claim template checks passed"
