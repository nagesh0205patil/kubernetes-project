#!/usr/bin/env bash
set -Eeuo pipefail
umask 077
NS=capstone-prod
for name in django-secrets postgres-bootstrap postgres-tls; do
  if kubectl -n "$NS" get secret "$name" >/dev/null 2>&1; then
    echo "Secret $name exists. Refusing to overwrite; use coordinated rotation." >&2; exit 1
  fi
done
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
openssl rand -hex 48 | tr -d '\n' > "$TMP/django-key"
openssl rand -hex 32 | tr -d '\n' > "$TMP/db-password"
openssl rand -hex 32 | tr -d '\n' > "$TMP/postgres-password"
openssl req -x509 -newkey rsa:3072 -nodes -days 365 -subj '/CN=Capstone PostgreSQL CA' -keyout "$TMP/ca.key" -out "$TMP/ca.crt"
openssl req -new -newkey rsa:3072 -nodes -subj '/CN=postgresql.capstone-prod.svc.cluster.local' -keyout "$TMP/tls.key" -out "$TMP/server.csr"
printf '%s\n' 'subjectAltName=DNS:postgresql.capstone-prod.svc.cluster.local,DNS:postgresql.capstone-prod.svc,DNS:postgresql' 'extendedKeyUsage=serverAuth' > "$TMP/ext"
openssl x509 -req -in "$TMP/server.csr" -CA "$TMP/ca.crt" -CAkey "$TMP/ca.key" -CAcreateserial -days 180 -sha256 -extfile "$TMP/ext" -out "$TMP/tls.crt"
kubectl -n "$NS" create secret generic django-secrets --from-file=DJANGO_SECRET_KEY="$TMP/django-key" --from-file=DB_PASSWORD="$TMP/db-password"
kubectl -n "$NS" create secret generic postgres-bootstrap --from-file=password="$TMP/postgres-password"
kubectl -n "$NS" create secret tls postgres-tls --cert="$TMP/tls.crt" --key="$TMP/tls.key"
kubectl -n "$NS" create configmap postgres-ca --from-file=ca.crt="$TMP/ca.crt"
echo 'Created secrets and CA ConfigMap. CA private key discarded; plan coordinated CA and leaf rotation before expiry.'
