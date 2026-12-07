#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
TIER=${1:?frontend or backend}; API=${2:?https://private-api:6443}; CA=${3:?cluster CA file}; OUT=${4:?output path}
[[ "$TIER" == frontend || "$TIER" == backend ]]
[[ "$API" == https://* ]]
[[ ! -e "$OUT" ]]
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
USER="capstone-$TIER-ci"; CSR="$USER-$(date +%s)"
openssl req -new -newkey rsa:3072 -nodes -subj "/CN=$USER" -keyout "$TMP/client.key" -out "$TMP/client.csr"
cat <<EOF | kubectl create -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: $CSR
spec:
  request: $(base64 -w0 "$TMP/client.csr")
  signerName: kubernetes.io/kube-apiserver-client
  expirationSeconds: 604800
  usages: [client auth]
EOF
kubectl certificate approve "$CSR"
for i in $(seq 1 30); do
  kubectl get csr "$CSR" -o jsonpath='{.status.certificate}' | base64 -d > "$TMP/client.crt"
  [[ -s "$TMP/client.crt" ]] && break
  sleep 2
done
[[ -s "$TMP/client.crt" ]]
kubectl --kubeconfig="$OUT" config set-cluster capstone --server="$API" --certificate-authority="$CA" --embed-certs=true
kubectl --kubeconfig="$OUT" config set-credentials "$USER" --client-certificate="$TMP/client.crt" --client-key="$TMP/client.key" --embed-certs=true
kubectl --kubeconfig="$OUT" config set-context capstone --cluster=capstone --user="$USER" --namespace=capstone-prod
kubectl --kubeconfig="$OUT" config use-context capstone
chmod 600 "$OUT"
openssl x509 -in "$TMP/client.crt" -noout -enddate
echo 'Store output in AWS Secrets Manager, then securely delete local copy. Rotate before expiry.'
