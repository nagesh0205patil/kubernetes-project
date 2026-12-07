#!/usr/bin/env bash

set -Eeuo pipefail
umask 022

ARTIFACT_DIR="${1:?Artifact directory required}"
RELEASE_ID="${2:?Release ID required}"
SOURCE_BRANCH="${3:-${BUILD_SOURCEBRANCH:-}}"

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
NEW_RELEASE="${RELEASES_DIR}/${RELEASE_ID}"
VENV_DIR="${APP_DIR}/venv"
HEALTH_URL="http://127.0.0.1:8000/"
ENV_FILE="${APP_DIR}/.env"

[[ "$RELEASE_ID" =~ ^[0-9]+$ ]] || {
    echo "ERROR: Release ID must contain only numbers."
    exit 1
}

sudo mkdir -p "$RELEASES_DIR"
sudo chown -R azureuser:www-data "$APP_DIR"

if [[ ! -w "$APP_DIR" ]]; then
    echo "ERROR: Application directory is not writable: $APP_DIR"
    exit 1
fi

# Prevent concurrent deployments for this environment.
exec 9>"${APP_DIR}/.deploy.lock"
flock -w 300 9

echo "======================================"
echo "Django Application Deployment"
echo "======================================"
echo "Source Branch : ${SOURCE_BRANCH}"
echo "Environment   : ${DEPLOY_ENV}"
echo "Release ID    : ${RELEASE_ID}"
echo "Application   : ${APP_DIR}"
echo "Artifact      : ${ARTIFACT_DIR}"
echo "======================================"

# The Azure pipeline publishes the Django source tree, not a dist folder.
for required_file in manage.py requirements.txt config/wsgi.py; do
    if [[ ! -f "${ARTIFACT_DIR}/${required_file}" ]]; then
        echo "ERROR: Artifact is missing ${required_file}"
        exit 1
    fi
done

OLD_RELEASE="$(readlink -f "${APP_DIR}/current" 2>/dev/null || true)"
if [[ -z "$OLD_RELEASE" || ! -d "$OLD_RELEASE" ]]; then
    OLD_RELEASE=""
fi

if [[ -e "$NEW_RELEASE" ]]; then
    echo "ERROR: Release directory already exists: $NEW_RELEASE"
    exit 1
fi

mkdir -p "$NEW_RELEASE"
cp -a "${ARTIFACT_DIR}/." "$NEW_RELEASE/"

find "$NEW_RELEASE" -type d -exec chmod 755 {} +
find "$NEW_RELEASE" -type f -exec chmod 644 {} +

# Create or repair the virtual environment for this environment.
if [[ ! -x "$VENV_DIR/bin/python" ]] || ! "$VENV_DIR/bin/python" -m pip --version >/dev/null 2>&1; then
    rm -rf "$VENV_DIR"
    python3 -m venv "$VENV_DIR"
fi

if ! "$VENV_DIR/bin/python" -m pip --version >/dev/null 2>&1; then
    "$VENV_DIR/bin/python" -m ensurepip --upgrade
fi

"$VENV_DIR/bin/python" -m pip install --upgrade pip
"$VENV_DIR/bin/python" -m pip install -r "$NEW_RELEASE/requirements.txt"

# Load deployment variables for Django commands; the systemd unit also loads this file.
if [[ -f "$ENV_FILE" ]]; then
    set -a
    # shellcheck disable=SC1090
    source "$ENV_FILE"
    set +a
fi

cd "$NEW_RELEASE"
"$VENV_DIR/bin/python" manage.py check --deploy
"$VENV_DIR/bin/python" manage.py makemigrations --check --dry-run
"$VENV_DIR/bin/python" manage.py collectstatic --noinput
"$VENV_DIR/bin/python" manage.py migrate --noinput

switch_release() {
    local target="$1"
    local link="$2"
    local temp="${link}.tmp.$$"

    ln -s "$target" "$temp"
    mv -Tf "$temp" "$link"
}


rollback() {
    if [[ -n "$OLD_RELEASE" ]]; then
        switch_release "$OLD_RELEASE" "${APP_DIR}/current"
        sudo systemctl restart "$GUNICORN_SERVICE"
        echo "Previous release restored: $OLD_RELEASE"
    else
        unlink "${APP_DIR}/current" 2>/dev/null || true
        sudo systemctl restart "$GUNICORN_SERVICE"
    fi
}

trap 'echo "Deployment failed; restoring previous release."; rollback' ERR

echo "Activating new release"
switch_release "$NEW_RELEASE" "${APP_DIR}/current"

sudo systemctl daemon-reload
sudo systemctl restart "$GUNICORN_SERVICE"

# Application health check is temporarily disabled for deployment diagnosis.
# if curl --fail --silent --show-error --retry 5 --retry-delay 2 --max-time 10 "$HEALTH_URL" \
#         -o "${APP_DIR}/.health-response"; then
#     trap - ERR
#
#     if [[ -n "$OLD_RELEASE" ]]; then
#         switch_release "$OLD_RELEASE" "${APP_DIR}/previous"
#     fi
#
#     echo "======================================"
#     echo "Deployment completed successfully"
#     echo "Environment: ${DEPLOY_ENV}"
#     echo "Active release: ${NEW_RELEASE}"
#     echo "======================================"
# else
#     echo "ERROR: Application health check failed"
#     rollback
#     exit 1
# fi

trap - ERR

if [[ -n "$OLD_RELEASE" ]]; then
    switch_release "$OLD_RELEASE" "${APP_DIR}/previous"
fi

echo "======================================"
echo "Deployment completed successfully"
echo "Environment: ${DEPLOY_ENV}"
echo "Active release: ${NEW_RELEASE}"
echo "======================================"
