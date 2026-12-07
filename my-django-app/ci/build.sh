#!/usr/bin/env bash
set -Eeuo pipefail
: "${ECR_REGION:?}" "${ECR_REPOSITORY:?}" "${ECR_REGISTRY_ID:?}" "${CODEBUILD_RESOLVED_SOURCE_VERSION:?}"
REGISTRY="${ECR_REGISTRY_ID}.dkr.ecr.${ECR_REGION}.amazonaws.com"
TAG="${CODEBUILD_RESOLVED_SOURCE_VERSION:0:12}-${CODEBUILD_BUILD_NUMBER}"
URI="$REGISTRY/$ECR_REPOSITORY"
aws ecr get-login-password --region "$ECR_REGION" | docker login --username AWS --password-stdin "$REGISTRY"
docker build --pull -t "$URI:$TAG" .
docker run --rm -e DJANGO_SECRET_KEY=ci-only-placeholder "$URI:$TAG" python manage.py test
docker push "$URI:$TAG"
DIGEST=$(aws ecr describe-images --region "$ECR_REGION" --registry-id "$ECR_REGISTRY_ID" --repository-name "$ECR_REPOSITORY" --image-ids imageTag="$TAG" --query 'imageDetails[0].imageDigest' --output text)
[[ "$DIGEST" =~ ^sha256:[a-f0-9]{64}$ ]]
printf '%s@%s\n' "$URI" "$DIGEST" > image-uri.txt
