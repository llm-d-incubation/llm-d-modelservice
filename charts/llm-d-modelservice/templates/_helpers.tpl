{{/*
Expand the name of the chart.
*/}}
{{- define "llm-d-modelservice.name" -}}
{{- default .Chart.Name .Values.nameOverride | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create a default fully qualified app name.
We truncate at 55 chars because some Kubernetes name fields are limited to 63 (by the DNS naming spec).
If release name contains chart name it will be used as a full name.
We use 55 because we add up to 8 characters (`-prefill`)
*/}}
{{- define "llm-d-modelservice.fullname" -}}
{{- if .Values.fullnameOverride }}
{{- .Values.fullnameOverride | trunc 55 | trimSuffix "-" }}
{{- else }}
{{- $name := default .Chart.Name .Values.nameOverride }}
{{- if contains $name .Release.Name }}
{{- .Release.Name | trunc 55 | trimSuffix "-" }}
{{- else }}
{{- printf "%s-%s" .Release.Name $name | trunc 55 | trimSuffix "-" }}
{{- end }}
{{- end }}
{{- end }}

{{/*
Create chart name and version as used by the chart label.
Truncated to 63 characrters because Kubernetes label values are limited to this
*/}}
{{- define "llm-d-modelservice.chart" -}}
{{- printf "%s-%s" .Chart.Name .Chart.Version | replace "+" "_" | trunc 63 | trimSuffix "-" }}
{{- end }}

{{/*
Create common labels for the resources managed by this chart.
*/}}
{{- define "llm-d-modelservice.labels" -}}
helm.sh/chart: {{ include "llm-d-modelservice.chart" . }}
{{- if .Chart.AppVersion }}
app.kubernetes.io/version: {{ .Chart.AppVersion | quote }}
{{- end }}
app.kubernetes.io/managed-by: {{ .Release.Service }}
{{- end }}

{{/* Create sanitized model name (DNS compliant) */}}
{{- define "llm-d-modelservice.sanitizedModelName" -}}
  {{- $name := .Release.Name | lower | trim -}}
  {{- $name = regexReplaceAll "[^a-z0-9_.-]" $name "-" -}}
  {{- $name = regexReplaceAll "^[\\-._]+" $name "" -}}
  {{- $name = regexReplaceAll "[\\-._]+$" $name "" -}}
  {{- $name = regexReplaceAll "\\." $name "-" -}}

  {{- if gt (len $name) 63 -}}
    {{- $name = substr 0 63 $name -}}
  {{- end -}}

{{- $name -}}
{{- end }}

{{/* Create common labels shared by model role deployments/LWS */}}
{{- define "llm-d-modelservice.pdlabels" -}}
{{ .Values.modelArtifacts.labels | toYaml }}
{{- end }}

{{/* Create labels for the encode deployment/LWS */}}
{{- define "llm-d-modelservice.encodelabels" -}}
{{ include "llm-d-modelservice.pdlabels" . }}
llm-d.ai/role: encode
{{- end }}

{{/* Create labels for the prefill deployment/LWS */}}
{{- define "llm-d-modelservice.prefilllabels" -}}
{{ include "llm-d-modelservice.pdlabels" . }}
llm-d.ai/role: prefill
{{- end }}

{{/* Create labels for the decode deployment/LWS */}}
{{- define "llm-d-modelservice.decodelabels" -}}
{{ include "llm-d-modelservice.pdlabels" . }}
llm-d.ai/role: decode
{{- end }}

{{/* Create node affinity from acceleratorTypes in Values */}}
{{- define "llm-d-modelservice.acceleratorTypes" -}}
{{- if .labelKey }}
affinity:
  nodeAffinity:
    requiredDuringSchedulingIgnoredDuringExecution:
      nodeSelectorTerms:
        - matchExpressions:
          - key: {{ .labelKey }}
            operator: In
            {{- with .labelValues }}
            values:
            {{- toYaml . | nindent 14 }}
            {{- end }}
{{- end }}
{{- end }}
{{/*
"true" when the routing sidecar checks its targets against an InferencePool, else empty.
Context is helm root context or a dict with key Values
*/}}
{{- define "llm-d-modelservice.ssrfProtection" -}}
{{- if and .Values.decode.create .Values.routing.proxy.enabled .Values.routing.proxy.enableSSRFProtection -}}
{{- if .Values.requester.enable -}}
{{- fail "routing.proxy.enableSSRFProtection is not supported with requester.enable" -}}
{{- end -}}
true
{{- end -}}
{{- end }}

{{/* Create the init container for the routing proxy/sidecar for decode pods */}}
{{- define "llm-d-modelservice.routingProxy" -}}
{{- if or (not (hasKey .proxy "enabled")) (ne .proxy.enabled false) -}}
{{- $kvConnector := .proxy.connector | default "nixlv2" -}}
{{- if .proxy.kvConnector -}}
{{- $kvConnector = .proxy.kvConnector -}}
{{- end -}}
{{- $ssrfProtection := include "llm-d-modelservice.ssrfProtection" . -}}
{{- $tracing := and .Values.tracing .Values.tracing.enabled -}}
- name: routing-proxy
  args:
    - --port={{ default 8000 .servicePort }}
    - --model-server-port={{ default 8200 .proxy.targetPort }}
    - --kv-connector={{ $kvConnector }}
    {{- if .proxy.ecConnector }}
    - --ec-connector={{ .proxy.ecConnector }}
    {{- end }}
    {{- if hasKey .proxy "zapDevel" }}
    - --zap-devel={{ .proxy.zapDevel }}
    {{- end }}
    {{- if hasKey .proxy "zapEncoder" }}
    - --zap-encoder={{ .proxy.zapEncoder }}
    {{- end }}
    {{- if hasKey .proxy "zapLogLevel" }}
    - --zap-log-level={{ .proxy.zapLogLevel }}
    {{- end }}
    {{- if hasKey .proxy "zapStacktraceLevel" }}
    - --zap-stacktrace-level={{ .proxy.zapStacktraceLevel }}
    {{- end }}
    {{- if hasKey .proxy "zapTimeEncoding" }}
    - --zap-time-encoding={{ .proxy.zapTimeEncoding }}
    {{- end }}
    {{- if hasKey .proxy "secure" }}
    - --secure-proxy={{ .proxy.secure }}
    {{- end }}
    {{- if hasKey .proxy "prefillerUseTLS" }}
    - --prefiller-use-tls={{ .proxy.prefillerUseTLS }}
    {{- end }}
    {{- if hasKey .proxy "certPath" }}
    - --cert-path={{ .proxy.certPath }}
    {{- end }}
    {{- if $ssrfProtection }}
    - --enable-ssrf-protection=true
    - --inference-pool=$(POD_NAMESPACE)/{{ required "routing.proxy.inferencePool must be specified when routing.proxy.enableSSRFProtection is true" .proxy.inferencePool }}
    {{- end }}
  image: {{ required "routing.proxy.image must be specified" .proxy.image }}
  imagePullPolicy: {{ default "Always" .proxy.imagePullPolicy }}
{{- if or $ssrfProtection $tracing }}
  env:
{{- end }}
{{- if $ssrfProtection }}
    - name: POD_NAMESPACE
      valueFrom:
        fieldRef:
          fieldPath: metadata.namespace
{{- end }}
{{- if $tracing }}
    - name: OTEL_SERVICE_NAME
      value: {{ .Values.tracing.serviceNames.routingProxy | quote }}
    - name: OTEL_EXPORTER_OTLP_ENDPOINT
      value: {{ .Values.tracing.otlpEndpoint | quote }}
    - name: OTEL_TRACES_EXPORTER
      value: "otlp"
    - name: OTEL_TRACES_SAMPLER
      value: {{ .Values.tracing.sampling.sampler | quote }}
    - name: OTEL_TRACES_SAMPLER_ARG
      value: {{ .Values.tracing.sampling.samplerArg | quote }}
{{- end }}
  ports:
    - containerPort: {{ default 8000 .servicePort }}
      protocol: TCP
  {{- if .proxy.resources }}
  resources: {{- toYaml .proxy.resources | nindent 4 }}
  {{- else }}
  resources: {}
  {{- end }}
  restartPolicy: Always
  securityContext:
    allowPrivilegeEscalation: false
    runAsNonRoot: true
  {{- if $ssrfProtection }}
  volumeMounts:
    - name: sidecar-sa-token
      mountPath: /var/run/secrets/kubernetes.io/serviceaccount
      readOnly: true
  {{- end }}
{{- end }}
{{- end }}

{{/* Desired tensor parallelism --
- if tensor set, return it
- else return 1
*/}}
{{- define "llm-d-modelservice.tensorParallelism" -}}
{{- if and . .tensor -}}
{{ .tensor }}
{{- else -}}
1
{{- end -}}
{{- end }}

{{/*
Desired data parallelism --
- if data set, return it
- else if dataLocal and workers set, return dataLocal * workers
- else if dataLocal set, return dataLocal (w = 1)
- else return 1 (dpl = 1, w = 1)
*/}}
{{- define "llm-d-modelservice.dataParallelism" -}}
{{- if and . .data -}}
{{ .data }}
{{- else if and . .dataLocal .workers -}}
{{ mul .dataLocal .workers }}
{{- else if and . .dataLocal -}}
{{ .dataLocal }}
{{- else -}}
1
{{- end -}}
{{- end }}

{{/*
Desired data local parallelism --
- if dataLocal set, return it
- else if data and workers set, return data / workers
- else if data set, return data (w = 1)
- else return 1 (dp = 1, w = 1)
*/}}
{{- define "llm-d-modelservice.dataLocalParallelism" -}}
{{- if and . .dataLocal -}}
{{ .dataLocal }}
{{- else if and . .data .workers -}}
{{ $result :=  div (int .data) (int .workers) }}
{{- if ne (int .data) (mul $result .workers) -}}
{{- fail "parallelism.data must be a multiple of parallelism.workers" -}}
{{- else -}}
{{ $result }}
{{- end -}}
{{- else if and . .data -}}
{{ .data }}
{{- else -}}
1
{{- end -}}
{{- end }}

{{/*
Desired number of workers --
- if workers set, return it
- else if data and dataLocal set, return data / dataLocal
- else return 1 (dp = 1, dpl = 1)
*/}}
{{- define "llm-d-modelservice.numWorkers" -}}
{{- if and . .workers -}}
{{ .workers }}
{{- else if and . .data .dataLocal -}}
{{ $result :=  div (int .data) (int .dataLocal) }}
{{- if ne (int .data) (mul $result .dataLocal) -}}
{{- fail "parallelism.data must be a multiple of parallelism.dataLocal" -}}
{{- else -}}
{{ $result }}
{{- end -}}
{{- else -}}
1
{{- end -}}
{{- end }}

{{/*
Required number of GPU per worker -- dpl * tp
*/}}
{{- define "llm-d-modelservice.numGpuPerWorker" -}}
{{ mul  (include "llm-d-modelservice.dataLocalParallelism" .) (include "llm-d-modelservice.tensorParallelism" .) }}
{{- end }}

{{/*
Port on which vllm container should listen.
Context is helm root context plus key "role"
*/}}
{{- define "llm-d-modelservice.vllmPort" -}}
{{- if or (ne .role "decode") (eq .Values.routing.proxy.enabled false) }}
{{- .Values.routing.servicePort }}
{{- else }}
{{- .Values.routing.proxy.targetPort }}
{{- end }}
{{- end }}

{{/* Get accelerator resource name based on type */}}
{{- define "llm-d-modelservice.acceleratorResource" -}}
{{- $acceleratorType := include "llm-d-modelservice.acceleratorType" . -}}
{{- if and .container .container.image (contains "llm-d-inference-sim" .container.image) -}}
{{/* No resource name for llm-d-inference-sim */}}
{{- else if eq $acceleratorType "cpu" -}}
{{/* No resource name for CPU */}}
{{- else if hasKey .Values.accelerator.resources $acceleratorType -}}
{{- index .Values.accelerator.resources $acceleratorType -}}
{{- else -}}
nvidia.com/gpu
{{- end -}}
{{- end }}

{{/*
Get accelerator environment variables based on type.
Filter out any that are
*/}}
{{- define "llm-d-modelservice.acceleratorEnv" -}}
{{- $acceleratorType := include "llm-d-modelservice.acceleratorType" . -}}
{{- if and (ne $acceleratorType "cpu") (hasKey .Values.accelerator.env $acceleratorType) -}}
{{- $envVars := index .Values.accelerator.env $acceleratorType -}}
{{- $userNames := list -}}
{{- range (default (list) .container.env) -}}
  {{- $userNames = append $userNames .name -}}
{{- end -}}
{{- range $envVars }}
{{- if not (has .name $userNames) }}
- name: {{ .name }}
  value: {{ .value | quote }}
{{- end }}
{{- end -}}
{{- end -}}
{{- end }}

{{/* Check for accelerator resource mismatch and return warning message if any */}}
{{- define "llm-d-modelservice.acceleratorWarning" -}}
{{- $numGpus := int (include "llm-d-modelservice.numGpuPerWorker" .parallelism) -}}
{{- $acceleratorResource := include "llm-d-modelservice.acceleratorResource" . -}}
{{- if and (ge $numGpus 1) (ne $acceleratorResource "") }}
{{- if and .resources .resources.limits (hasKey .resources.limits $acceleratorResource) }}
{{- $userValue := int (index .resources.limits $acceleratorResource) }}
{{- if ne $userValue $numGpus }}
{{- printf "Accelerator mismatch: %s is set to %d but parallelism calculates %d. Using %d." $acceleratorResource $userValue $numGpus $userValue }}
{{- end }}
{{- end }}
{{- end }}
{{- end }}

{{/* Model workload container resources */}}
{{- define "llm-d-modelservice.resources" -}}
{{- $limits := dict }}
{{- if and .resources .resources.limits }}
  {{- $limits = deepCopy .resources.limits }}
{{- end }}
{{- $requests := dict }}
{{- if and .resources .resources.requests }}
  {{- $requests = deepCopy .resources.requests }}
{{- end }}
{{- $draEnabled := eq (include "llm-d-modelservice.draEnabled" .) "true" -}}
resources:
{{- if $draEnabled -}}
  {{- /* DRA mode: pass through user-defined limits/requests as-is, add claims */}}
  {{- /* Users should not include accelerator resources in limits when DRA is enabled */}}
  limits:
    {{- toYaml $limits | nindent 4 }}
  requests:
    {{- toYaml $requests | nindent 4 }}
{{- else -}}
  {{- /* Device Plugin mode: existing logic */}}
  {{- $numGpus := int (include "llm-d-modelservice.numGpuPerWorker" .parallelism) -}}
  {{- $acceleratorResource := include "llm-d-modelservice.acceleratorResource" . -}}
  {{- if and (ge (int $numGpus) 1) (ne $acceleratorResource "") }}
    {{- /* Respect user's explicit accelerator setting; only auto-fill if not set */}}
    {{- /* This allows TPUs where tensor_parallelism != num_accelerators (e.g., TP=8 needs 4 TPUs) */}}
    {{- if not (hasKey $limits $acceleratorResource) }}
      {{- $limits = mergeOverwrite $limits (dict $acceleratorResource (toString $numGpus)) }}
    {{- end }}
  {{- end }}
  {{- if and (ge (int $numGpus) 1) (ne $acceleratorResource "") }}
    {{- /* Respect user's explicit accelerator setting; only auto-fill if not set */}}
    {{- if not (hasKey $requests $acceleratorResource) }}
      {{- $requests = mergeOverwrite $requests (dict $acceleratorResource (toString $numGpus)) }}
    {{- end }}
  {{- end }}
  limits:
    {{- toYaml $limits | nindent 4 }}
  requests:
    {{- toYaml $requests | nindent 4 }}
{{- end -}}
{{- $claimList := include "llm-d-modelservice.resourceClaimsBase" . | fromYamlArray -}}
{{- if $claimList }}
  claims:
  {{- $containerClaims := list -}}
  {{- range $claimList -}}
    {{- $containerClaims = append $containerClaims (dict "name" .name) -}}
  {{- end }}
    {{- toYaml $containerClaims | nindent 4 }}
{{- end }}
{{- end }}

{{/* prefill name */}}
{{- define "llm-d-modelservice.prefillName" -}}
{{ include "llm-d-modelservice.fullname" . }}-prefill
{{- end }}

{{/* decode name */}}
{{- define "llm-d-modelservice.decodeName" -}}
{{ include "llm-d-modelservice.fullname" . }}-decode
{{- end }}

{{/* encode name */}}
{{- define "llm-d-modelservice.encodeName" -}}
{{ include "llm-d-modelservice.fullname" . }}-encode
{{- end }}

{{/* Model workload service account name */}}
{{- define "llm-d-modelservice.pdServiceAccountName" -}}
{{- if or .Values.serviceAccountOverride -}}
{{ .Values.serviceAccountOverride }}
{{- else -}}
{{ include "llm-d-modelservice.fullname" . }}
{{- end -}}
{{- end }}

{{/*
Volumes for model workload containers based on model artifact prefix
Context is .Values.modelArtifacts
*/}}
{{- define "llm-d-modelservice.mountModelVolumeVolumes" -}}
{{- $parsedArtifacts := regexSplit "://" .uri -1 -}}
{{- $protocol := first $parsedArtifacts -}}
{{- $path := last $parsedArtifacts -}}
{{- if eq $protocol "hf" -}}
- name: model-storage
  emptyDir:
    sizeLimit: {{ default "0" .size }}
{{/* supports pvc or pvc+hf prefixes */}}
{{- else if hasPrefix "pvc" $protocol }}
{{- $parsedArtifacts := regexSplit "/" $path -1 -}}
{{- $claim := first $parsedArtifacts -}}
- name: model-storage
  persistentVolumeClaim:
    claimName: {{ $claim }}
    readOnly: {{ .readOnly }}
{{- else if eq $protocol "oci" }}
- name: model-storage
  image:
    reference: {{ first (regexSplit "::" $path 2) }}
    pullPolicy: {{ required "modelArtifacts.imagePullPolicy must be specified for oci:// artifacts" .imagePullPolicy }}
{{- end }}
{{- end }}

{{/*
VolumeMount for a model workload container
Supplies model-storage mount if mountModelVolume: true for the container
*/}}
{{- define "llm-d-modelservice.mountModelVolumeVolumeMounts" -}}
{{- if or .container.volumeMounts .container.mountModelVolume }}
volumeMounts:
{{- end }}
{{- /* user supplied volume mount in values */}}
{{- with .container.volumeMounts }}
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- /* what we add if mounModelVolume is true */}}
{{- if .container.mountModelVolume }}
  - name: model-storage
    mountPath: {{ .Values.modelArtifacts.mountPath }}
{{- /* OCI always readOnly; PVC variants use modelArtifacts.readOnly */}}
{{- $parsedArtifacts := regexSplit "://" .Values.modelArtifacts.uri -1 -}}
{{- $protocol := first $parsedArtifacts -}}
{{- if eq $protocol "oci" }}
    readOnly: true
{{- else if hasPrefix "pvc" $protocol }}
    readOnly: {{ .Values.modelArtifacts.readOnly }}
{{- end -}}
{{- end }}
{{- end }}

{{/* Service account token volume that only the routing sidecar mounts */}}
{{- define "llm-d-modelservice.sidecarTokenVolume" -}}
- name: sidecar-sa-token
  projected:
    sources:
      - serviceAccountToken:
          path: token
          expirationSeconds: 3600
      - configMap:
          name: kube-root-ca.crt
          items:
            - key: ca.crt
              path: ca.crt
{{- end }}

{{/*
Volume list items for the pods of a pdSpec: the user supplied pdSpec.volumes plus
the model-storage volume when at least one container has mountModelVolume: true and
the routing sidecar's service account token for decode pods with SSRF protection.
Renders nothing when there are no volumes.
context is a dict with keys pdSpec, Values and optionally role
*/}}
{{- define "llm-d-modelservice.pdVolumes" -}}
{{- $items := list }}
{{- with .pdSpec.volumes }}
{{- $items = append $items (toYaml .) }}
{{- end }}
{{- $hasModelVolume := false }}
{{- range .pdSpec.containers }}
{{- if .mountModelVolume }}
{{- $hasModelVolume = true }}
{{- end }}
{{- end }}
{{- if $hasModelVolume }}
{{- $items = append $items (include "llm-d-modelservice.mountModelVolumeVolumes" .Values.modelArtifacts | trim) }}
{{- end }}
{{- if and (eq (default "" .role) "decode") (include "llm-d-modelservice.ssrfProtection" .) }}
{{- $items = append $items (include "llm-d-modelservice.sidecarTokenVolume" .) }}
{{- end }}
{{- join "\n" $items }}
{{- end }}

{{/*
Pod elements of deployment/lws spec template
context is a pdSpec
*/}}
{{- define "llm-d-modelservice.modelPod" -}}
  {{- with .pdSpec.extraConfig }}
    {{ include "common.tplvalues.render" ( dict "value" . "context" $ ) | nindent 2 }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.imagePullSecrets instead */ -}}
  {{- with .pdSpec.imagePullSecrets }}
  imagePullSecrets:
    {{- toYaml . | nindent 2 }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.scheulerName instead */ -}}
  {{- if or .pdSpec.schedulerName .Values.schedulerName }}
  schedulerName: {{ .pdSpec.schedulerName | default .Values.schedulerName }}
  {{- end }}
  {{- if and .pdSpec.priorityClassName (ne (.pdSpec.priorityClassName | lower) "none") }}
  priorityClassName: {{ .pdSpec.priorityClassName }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.securityContext instead */ -}}
  {{- with .pdSpec.podSecurityContext }}
  securityContext:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  serviceAccountName: {{ include "llm-d-modelservice.pdServiceAccountName" . }}
  {{- /* All roles share the service account that may list pods, so keep its token out of the model servers */}}
  {{- if and (include "llm-d-modelservice.ssrfProtection" .) (not (hasKey (default dict .pdSpec.extraConfig) "automountServiceAccountToken")) }}
  automountServiceAccountToken: false
  {{- end }}
  {{- with .pdSpec.acceleratorTypes }}
  {{- include "llm-d-modelservice.acceleratorTypes" . | nindent 2 }}
  {{- end -}}
  {{- /* define volume for the pd pod. Create a volume depending on the model artifact uri type */}}
  volumes:
  {{- with include "llm-d-modelservice.pdVolumes" . }}
    {{- . | nindent 4 }}
  {{- end -}}
  {{- /* Add resourceClaims for DRA (new and old API) */}}
  {{- include "llm-d-modelservice.podResourceClaims" . | nindent 2 }}
{{- end }}

{{/*
Container elements of deployment/lws spec template
context is a dict with helm root context plus:
   key - "container"; value - container spec
   key - "role"; value - "decode", "prefill", or "encode"
   key - "parallelism"; value - $.Values.decode.parallelism
*/}}
{{- define "llm-d-modelservice.container" -}}
- name: {{ default "vllm" .container.name }}
  image: {{ required "image of container is required" .container.image }}
  {{- with .container.extraConfig }}
    {{ include "common.tplvalues.render" ( dict "value" . "context" $ ) | nindent 2 }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.securityContext instead */ -}}
  {{- with .container.securityContext }}
  securityContext:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.imagePullPolicy instead */ -}}
  {{- with .container.imagePullPolicy }}
  imagePullPolicy: {{ . }}
  {{- end }}
  {{- /* handle command and args */}}
  {{- include "llm-d-modelservice.command" . | nindent 2 }}
  {{- /* insert user's env for this container */}}
  env:
  {{- with .container.env }}
    {{- include "common.tplvalues.render" ( dict "value" . "context" $ ) | nindent 2 }}
  {{- end }}
  {{- (include "llm-d-modelservice.parallelismEnv" .) | nindent 2 }}
  {{- /* insert envs based on what modelArtifact prefix */}}
  {{- (include "llm-d-modelservice.hfEnv" .) | nindent 2 }}
  {{- /* Add accelerator-specific environment variables */}}
  {{- $acceleratorEnv := include "llm-d-modelservice.acceleratorEnv" . }}
  {{- if $acceleratorEnv }}{{ $acceleratorEnv | nindent 2 }}{{- end }}
  {{- /* Add tracing environment variables */}}
  {{- (include "llm-d-modelservice.tracingEnv" .) | nindent 2 }}
  {{- with .container.ports }}
  ports:
    {{- include "common.tplvalues.render" ( dict "value" . "context" $ ) | nindent 2 }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.livenessProbe instead */ -}}
  {{- with .container.livenessProbe }}
  livenessProbe:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.readinessProbe instead */ -}}
  {{- with .container.readinessProbe }}
  readinessProbe:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.startupProbe instead */ -}}
  {{- with .container.startupProbe }}
  startupProbe:
    {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- (include "llm-d-modelservice.resources" (dict "resources" .container.resources "parallelism" .parallelism "container" .container "Values" .Values "role" .role "pdSpec" .pdSpec "Release" .Release "Chart" .Chart)) | nindent 2 }}
  {{- include "llm-d-modelservice.mountModelVolumeVolumeMounts" (dict "container" .container "Values" .Values) | nindent 2 }}
  {{- /* DEPRECATED; use extraConfig.workingDir instead */ -}}
  {{- with .container.workingDir }}
  workingDir: {{ . }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.stdin instead */ -}}
  {{- with .container.stdin }}
  stdin: {{ . }}
  {{- end }}
  {{- /* DEPRECATED; use extraConfig.tty instead */ -}}
  {{- with .container.tty }}
  tty: {{ . }}
  {{- end }}
{{- end }} {{- /* define "llm-d-modelservice.container" */}}

{{- define "llm-d-modelservice.argsByProtocol" -}}
{{- $parsedArtifacts := regexSplit "://" .Values.modelArtifacts.uri -1 -}}
{{- $protocol := first $parsedArtifacts -}}
{{- $other := last $parsedArtifacts -}}
{{- if eq $protocol "hf" -}}
{{- /* $other is the the model */}}
  {{- if .modelArg }}
  - --model
  {{- end }}
  - {{ include "common.tplvalues.render" ( dict "value" $other "context" $ ) }}
{{- else if eq $protocol "pvc" }}
{{- /* $other is the PVC claim and the path to the model */}}
{{- $claimpath := regexSplit "/" $other 2 -}}
{{- $path := last $claimpath -}}
  {{- if .modelArg }}
  - --model
  {{- end }}
  - {{ .Values.modelArtifacts.mountPath }}/{{ $path }}
{{- else if eq $protocol "pvc+hf" }}
{{- $claimpath := regexSplit "/" $other -1 -}}
{{- $length := len $claimpath }}
{{- $namespace := index $claimpath (sub $length 2) -}}
{{- $modelID := last $claimpath -}}
  {{- if .modelArg }}
  - --model
  {{- end }}
  - {{ $namespace }}/{{ $modelID }}
{{- else if eq $protocol "oci" }}
{{- /* $other is the image reference, optionally followed by ::/path/to/model inside the image */}}
{{- $modelPath := "" }}
{{- if contains "::" $other }}
{{- $modelPath = last (regexSplit "::" $other 2) | trimPrefix "/" }}
{{- end }}
  {{- if .modelArg }}
  - --model
  {{- end }}
  - {{ trimSuffix "/" (printf "%s/%s" .Values.modelArtifacts.mountPath $modelPath) }}
{{- end }}
{{- end }} {{- /* define "llm-d-modelservice.argsByProtocol" */}}

{{- define "llm-d-modelservice.vllmServeModelCommand" -}}
{{- /* override command and set model and --port arguments */}}
command: ["vllm", "serve"]
args:
{{- (include "llm-d-modelservice.argsByProtocol" .) }}
  - --port
  - {{ (include "llm-d-modelservice.vllmPort" .) | quote }}
  {{- $tensorParallelism := int (include "llm-d-modelservice.tensorParallelism" .parallelism) -}}
  {{- if gt (int $tensorParallelism) 1 }}
  - --tensor-parallel-size
  - {{ $tensorParallelism | quote }}
  {{- end }}
  {{- $dataParallelism := int (include "llm-d-modelservice.dataParallelism" .parallelism) -}}
  {{- if gt (int $dataParallelism) 1 }}
  - --data-parallel-size
  - {{ $dataParallelism | quote }}
  {{- end }}
  {{- $dataLocalParallelism := int (include "llm-d-modelservice.dataLocalParallelism" .parallelism) -}}
  {{- if gt (int $dataLocalParallelism) 1 }}
  - --data-parallel-size-local
  - {{ $dataLocalParallelism | quote }}
  {{- end }}
  - --served-model-name
  - {{ .Values.modelArtifacts.name | quote }}
{{- /* Add tracing args */}}
{{- (include "llm-d-modelservice.vllmTracingArgs" .) | nindent 2 }}
{{- with .container.args }}
  {{ toYaml . | nindent 2 }}
{{- end }}
{{- end }} {{- /* define "llm-d-modelservice.vllmServeModelCommand" */}}

{{- define "llm-d-modelservice.imageDefaultModelCommand" -}}
{{- /* no command needed, set --model and --port arguments */}}
args:
{{- (include "llm-d-modelservice.argsByProtocol" (merge . (dict "modelArg" true))) }}
  - --port
  - {{ (include "llm-d-modelservice.vllmPort" .) | quote }}
  {{- $tensorParallelism := int (include "llm-d-modelservice.tensorParallelism" .parallelism) -}}
  {{- if gt (int $tensorParallelism) 1 }}
  - --tensor-parallel-size
  - {{ $tensorParallelism | quote }}
  {{- end }}
  {{- $dataParallelism := int (include "llm-d-modelservice.dataParallelism" .parallelism) -}}
  {{- if gt (int $dataParallelism) 1 }}
  - --data-parallel-size
  - {{ $dataParallelism | quote }}
  {{- end }}
  {{- $dataLocalParallelism := int (include "llm-d-modelservice.dataLocalParallelism" .parallelism) -}}
  {{- if gt (int $dataLocalParallelism) 1 }}
  - --data-parallel-size-local
  - {{ $dataLocalParallelism | quote }}
  {{- end }}
  - --served-model-name
  - {{ .Values.modelArtifacts.name | quote }}
{{- /* Add tracing args */}}
{{- (include "llm-d-modelservice.vllmTracingArgs" .) | nindent 2 }}
{{- with .container.args }}
  {{ toYaml . | nindent 2 }}
{{- end }}
{{- end }} {{- /* define "llm-d-modelservice.imageDefaultModelCommand" */}}

{{- define "llm-d-modelservice.customModelCommand" -}}
{{- /* use provided command and args (fail if no command) */}}
{{- if not .container.command }}
{{- fail "When .container.modelCommand not set or `custom`, a `command` is required." }}
{{- else }}
{{- with .container.command }}
command:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .container.args }}
args:
  {{- toYaml . | nindent 2 }}
{{- end }}
{{- end }}
{{- end }} {{- /* define "llm-d-modelservice.modelCommandCustom" */}}

{{/*
Container elements of deployment/lws spec template
context is a dict with helm root context plus:
   key - "container"; value - container spec
   key - "role"; value - "decode", "prefill", or "encode"
   key - "parallelism"; value - $.Values.decode.parallelism
*/}}
{{- define "llm-d-modelservice.command" -}}
{{- $modelCommand := default "custom" .container.modelCommand -}}
{{- if eq $modelCommand "vllmServe" }}
{{- include "llm-d-modelservice.vllmServeModelCommand" . }}
{{- else if eq $modelCommand "imageDefault" }}
{{- include "llm-d-modelservice.imageDefaultModelCommand" . }}
{{- else if eq $modelCommand "custom" }}
{{- include "llm-d-modelservice.customModelCommand" . }}
{{- else }}
{{- fail ".container.modelCommand is not as expected. Valid values are `vllmServe`, `imageDefault` and `custom`." }}
{{- end }}
{{- end }} {{- /* define "llm-d-modelservice.command" */}}

{{- define "llm-d-modelservice.hfEnv" -}}
{{- $parsedArtifacts := regexSplit "://" .Values.modelArtifacts.uri -1 -}}
{{- $protocol := first $parsedArtifacts -}}
{{- $other := last $parsedArtifacts -}}
{{- if contains "hf" $protocol }}
{{- if eq $protocol "hf" }}
{{- if .container.mountModelVolume }}
- name: HF_HOME
  value: {{ .Values.modelArtifacts.mountPath }}
{{- end }}
{{- end }}
{{- if eq $protocol "pvc+hf" }}
{{- $claimpath := regexSplit "/" $other -1 -}}
{{- $length := len $claimpath }}
{{- $start := 1 }}
{{- $end := sub $length 2 }}
{{- $middle := slice $claimpath $start $end }}
{{- $hfhubcache := join "/" $middle }}
{{- if .container.mountModelVolume }}
- name: HF_HUB_CACHE
  value: {{ trimSuffix "/" .Values.modelArtifacts.mountPath }}/{{ $hfhubcache }}
{{- end }}
{{- end }}
{{- end }}
{{- with .Values.modelArtifacts.authSecretName }}
- name: HF_TOKEN
  valueFrom:
    secretKeyRef:
      name: {{ . }}
      key: HF_TOKEN
{{- end }}
{{- end }} {{- /* define "llm-d-modelservice.hfEnv" */}}

{{- define "llm-d-modelservice.parallelismEnv" -}}
- name: DP_SIZE
  value: {{ include "llm-d-modelservice.dataParallelism" .parallelism | quote }}
- name: TP_SIZE
  value: {{ include "llm-d-modelservice.tensorParallelism" .parallelism | quote }}
- name: DP_SIZE_LOCAL
  value: {{ include "llm-d-modelservice.dataLocalParallelism" .parallelism | quote }}
{{- end }} {{- /* define "llm-d-modelservice.parallelismEnv" */}}

{{/*
OpenTelemetry tracing environment variables for vLLM containers
Requires: .Values.tracing, .role
Returns: YAML list of environment variables if tracing is enabled, empty otherwise
*/}}
{{- define "llm-d-modelservice.tracingEnv" -}}
{{- if and .Values.tracing .Values.tracing.enabled }}
{{- $serviceName := "" }}
{{- if eq .role "decode" }}
  {{- $serviceName = .Values.tracing.serviceNames.vllmDecode }}
{{- else if eq .role "prefill" }}
  {{- $serviceName = .Values.tracing.serviceNames.vllmPrefill }}
{{- else if eq .role "encode" }}
  {{- $serviceName = .Values.tracing.serviceNames.vllmEncode }}
{{- end }}
- name: OTEL_SERVICE_NAME
  value: {{ $serviceName | quote }}
- name: OTEL_EXPORTER_OTLP_ENDPOINT
  value: {{ .Values.tracing.otlpEndpoint | quote }}
- name: OTEL_TRACES_EXPORTER
  value: "otlp"
- name: OTEL_TRACES_SAMPLER
  value: {{ .Values.tracing.sampling.sampler | quote }}
- name: OTEL_TRACES_SAMPLER_ARG
  value: {{ .Values.tracing.sampling.samplerArg | quote }}
{{- end }}
{{- end }} {{- /* define "llm-d-modelservice.tracingEnv" */}}

{{/*
vLLM tracing command-line arguments
Requires: .Values.tracing
Returns: YAML list of vLLM args (--otlp-traces-endpoint, --collect-detailed-traces) if tracing is enabled
*/}}
{{- define "llm-d-modelservice.vllmTracingArgs" -}}
{{- if and .Values.tracing .Values.tracing.enabled }}
- --otlp-traces-endpoint
- {{ .Values.tracing.otlpEndpoint | quote }}
- --collect-detailed-traces
- {{ .Values.tracing.vllm.collectDetailedTraces | quote }}
{{- end }}
{{- end }} {{- /* define "llm-d-modelservice.vllmTracingArgs" */}}
