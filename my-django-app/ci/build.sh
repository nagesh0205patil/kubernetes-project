#!/usr/bin/env bash
set -Eeuo pipefail
: "${AWS_DEFAULT_REGION:?}" "${ECR_REPOSITORY:?}" "${CODEBUILD_RESOLVED_SOURCE_VERSION:?}"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
REGISTRY="$ACCOUNT_ID.dkr.ecr.$AWS_DEFAULT_REGION.amazonaws.com"
TAG="${CODEBUILD_RESOLVED_SOURCE_VERSION:0:12}-${CODEBUILD_BUILD_NUMBER}"
URI="$REGISTRY/$ECR_REPOSITORY"
aws ecr get-login-password | docker login --username AWS --password-stdin "$REGISTRY"
docker build --pull -t "$URI:$TAG" .
docker run --rm -e DJANGO_SECRET_KEY=ci-only-placeholder "$URI:$TAG" python manage.py test
docker push "$URI:$TAG"
DIGEST=$(aws ecr describe-images --repository-name "$ECR_REPOSITORY" --image-ids imageTag="$TAG" --query 'imageDetails[0].imageDigest' --output text)
[[ "$DIGEST" =~ ^sha256:[a-f0-9]{64}$ ]]
printf '%s@%s\n' "$URI" "$DIGEST" > image-uri.txt
