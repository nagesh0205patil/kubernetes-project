#!/usr/bin/env bash

set -Eeuo pipefail
umask 022

SOURCE_BRANCH="${1:-${BUILD_SOURCEBRANCH:-}}"
TARGET_RELEASE_ID="${2:-}"

# Identify the environment from the Azure DevOps branch.
case "$SOURCE_BRANCH" in
    refs/heads/DEV|DEV)
        DEPLOY_ENV="dev"
        GUNICORN_SERVICE="gunicorn-dev.service"
        ;;
    refs/heads/QAT|QAT)
        DEPLOY_ENV="qat"
        GUNICORN_SERVICE="gunicorn-qat.service"
        ;;
    refs/heads/UAT|UAT)
        DEPLOY_ENV="uat"
        GUNICORN_SERVICE="gunicorn-uat.service"
        ;;
    refs/heads/CUG|CUG)
        DEPLOY_ENV="cug"
        GUNICORN_SERVICE="gunicorn-cug.service"
        ;;
    refs/heads/PROD|PROD)
        DEPLOY_ENV="prod"
        GUNICORN_SERVICE="gunicorn-prod.service"
        ;;
    *)
        echo "ERROR: Unsupported branch: $SOURCE_BRANCH"
        exit 1
        ;;
esac

APP_DIR="/var/www/django-app/env/${DEPLOY_ENV}"
RELEASES_DIR="${APP_DIR}/releases"
HEALTH_URL="http://127.0.0.1:8000/"

# Prevent a rollback from running while a deployment is in progress.
exec 9>"${APP_DIR}/.deploy.lock"
flock -w 300 9

switch_release() {
    local target="$1"
    local link="$2"
    local temp="${link}.tmp.$$"

    ln -s "$target" "$temp"
    mv -Tf "$temp" "$link"
}

echo "======================================"
echo "Django Application Rollback"
echo "======================================"
echo "Source Branch : ${SOURCE_BRANCH}"
echo "Environment   : ${DEPLOY_ENV}"
echo "Application   : ${APP_DIR}"
echo "======================================"

if [[ -n "$TARGET_RELEASE_ID" ]]; then
    [[ "$TARGET_RELEASE_ID" =~ ^[0-9]+$ ]] || {
        echo "ERROR: Release ID must contain only numbers."
        exit 1
    }
    TARGET_RELEASE="${RELEASES_DIR}/${TARGET_RELEASE_ID}"
else
    TARGET_RELEASE="$(readlink -f "${APP_DIR}/previous" 2>/dev/null || true)"
fi

if [[ -z "$TARGET_RELEASE" || ! -d "$TARGET_RELEASE" ]]; then
    echo "ERROR: No valid rollback release was found."
    exit 1
fi

CURRENT_RELEASE="$(readlink -f "${APP_DIR}/current" 2>/dev/null || true)"
if [[ "$TARGET_RELEASE" == "$CURRENT_RELEASE" ]]; then
    echo "ERROR: The requested release is already active."
    exit 1
fi

switch_release "$TARGET_RELEASE" "${APP_DIR}/current"

sudo systemctl daemon-reload
sudo systemctl restart "$GUNICORN_SERVICE"

if curl --fail --silent --show-error --retry 5 --retry-delay 2 --max-time 10 "$HEALTH_URL" \
        -o "${APP_DIR}/.health-response"; then
    echo "======================================"
    echo "Rollback completed successfully"
    echo "Environment: ${DEPLOY_ENV}"
    echo "Active release: ${TARGET_RELEASE}"
    echo "======================================"
else
    echo "ERROR: Rollback health check failed"

    if [[ -n "$CURRENT_RELEASE" && -d "$CURRENT_RELEASE" ]]; then
        switch_release "$CURRENT_RELEASE" "${APP_DIR}/current"
        sudo systemctl restart "$GUNICORN_SERVICE"
        echo "The previous active release was restored: $CURRENT_RELEASE"
    fi

    exit 1
fi
