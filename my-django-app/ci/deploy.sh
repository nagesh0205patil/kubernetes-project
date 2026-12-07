#!/usr/bin/env bash
set -Eeuo pipefail
: "${KUBECONFIG_SECRET_ARN:?}" "${KUBECTL_VERSION:?}"
[[ "$KUBECTL_VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]]
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
umask 077
curl -fsSL "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/amd64/kubectl" -o "$TMP/kubectl"
curl -fsSL "https://dl.k8s.io/release/$KUBECTL_VERSION/bin/linux/amd64/kubectl.sha256" -o "$TMP/kubectl.sha256"
(cd "$TMP"; printf '%s  kubectl\n' "$(cat kubectl.sha256)" | sha256sum -c -)
chmod 700 "$TMP/kubectl"
export PATH="$TMP:$PATH" KUBECONFIG="$TMP/kubeconfig"
aws secretsmanager get-secret-value --secret-id "$KUBECONFIG_SECRET_ARN" --query SecretString --output text > "$KUBECONFIG"
NS=capstone-prod
IMAGE=$(cat image-uri.txt)
[[ "$IMAGE" =~ ^[0-9]{12}\.dkr\.ecr\.[a-z0-9-]+\.amazonaws\.com/[a-z0-9/_-]+@sha256:[a-f0-9]{64}$ ]]
JOB="migrate-${CODEBUILD_BUILD_NUMBER}"
sed -e "s|IMAGE_PLACEHOLDER|$IMAGE|g" -e "s|JOB_PLACEHOLDER|$JOB|g" k8s/migration-job.yaml | kubectl create -f -
kubectl -n "$NS" wait --for=condition=complete "job/$JOB" --timeout=300s || { kubectl -n "$NS" logs "job/$JOB" || true; exit 1; }
sed "s|IMAGE_PLACEHOLDER|$IMAGE|g" k8s/deployment.yaml | kubectl apply -f -
kubectl -n "$NS" rollout status deployment/backend --timeout=600s
