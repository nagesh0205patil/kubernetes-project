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



sed "s|IMAGE_PLACEHOLDER|$IMAGE|g" k8s/deployment.yaml | kubectl apply -f -
kubectl -n "$NS" rollout status deployment/frontend --timeout=600s
