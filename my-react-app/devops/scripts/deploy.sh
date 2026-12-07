
#!/usr/bin/env bash

set -Eeuo pipefail
umask 022

ARTIFACT_DIR="${1:?Artifact directory required}"
RELEASE_ID="${2:?Release ID required}"
SOURCE_BRANCH="${3:-${BUILD_SOURCEBRANCH:-}}"


# ==========================================
# Identify deployment environment
# ==========================================

case "$SOURCE_BRANCH" in
    refs/heads/DEV|DEV)
        DEPLOY_ENV="dev"
        ;;
    refs/heads/QAT|QAT)
        DEPLOY_ENV="qat"
        ;;
    refs/heads/UAT|UAT)
        DEPLOY_ENV="uat"
        ;;
    refs/heads/CUG|CUG)
        DEPLOY_ENV="cug"
        ;;
    refs/heads/PROD|PROD)
        DEPLOY_ENV="prod"
        ;;
    *)
        echo "ERROR: Unsupported branch: $SOURCE_BRANCH"
        exit 1
        ;;
esac

# ==========================================
# Application configuration
# ==========================================

APP_DIR="/var/www/react-app/env/${DEPLOY_ENV}"
sudo mkdir -p ${APP_DIR}
sudo chown -R azureuser:www-data ${APP_DIR}

RELEASES_DIR="${APP_DIR}/releases"
NEW_RELEASE="${RELEASES_DIR}/${RELEASE_ID}"

HEALTH_URL="http://127.0.0.1"

[[ "$RELEASE_ID" =~ ^[0-9]+$ ]] || {
    echo "Invalid release ID"
    exit 1
}

# Validate application directory
if [[ ! -d "$APP_DIR" || ! -w "$APP_DIR" ]]; then
    echo "ERROR: Application directory missing or not writable"
    echo "Directory: $APP_DIR"
    exit 1
fi

# Prevent concurrent deployments
exec 9>"${APP_DIR}/.deploy.lock"
flock -w 300 9

echo "======================================"
echo "React Application Deployment"
echo "======================================"
echo "Source Branch : ${SOURCE_BRANCH}"
echo "Environment   : ${DEPLOY_ENV}"
echo "Release ID    : ${RELEASE_ID}"
echo "Application   : ${APP_DIR}"
echo "Artifact      : ${ARTIFACT_DIR}"
echo "======================================"

# Validate artifact
test -s "${ARTIFACT_DIR}/dist/index.html"

(
    cd "${ARTIFACT_DIR}"
    sha256sum --check SHA256SUMS
)

# Record current release
OLD_RELEASE="$(readlink -f "${APP_DIR}/current" || true)"

if [[ ! -d "$OLD_RELEASE" ]]; then
    OLD_RELEASE=""
fi

# Prepare immutable release directory
if [[ -e "$NEW_RELEASE" ]]; then
    echo "Release directory already exists"
    exit 1
fi

mkdir -p "$NEW_RELEASE"

cp -a "${ARTIFACT_DIR}/dist/." "$NEW_RELEASE/"

find "$NEW_RELEASE" -type d -exec chmod 755 {} +
find "$NEW_RELEASE" -type f -exec chmod 644 {} +

test -s "${NEW_RELEASE}/index.html"

# Atomically switch symbolic link
switch_release() {
    local target="$1"
    local link="$2"
    local temp="${link}.tmp.$$"

    ln -s "$target" "$temp"
    mv -Tf "$temp" "$link"
}

echo "Activating new release"

switch_release "$NEW_RELEASE" "${APP_DIR}/current"

# Validate deployed application
echo "Performing application health check"

if curl --fail --silent --show-error \
        --retry 3 \
        --max-time 10 \
        "${HEALTH_URL}/index.html" \
        -o "${APP_DIR}/.health-response" \
    && cmp -s "${APP_DIR}/.health-response" \
        "${NEW_RELEASE}/index.html"; then

    if [[ -n "$OLD_RELEASE" ]]; then
        switch_release "$OLD_RELEASE" "${APP_DIR}/previous"
    fi

    echo "======================================"
    echo "Deployment completed successfully"
    echo "Environment: ${DEPLOY_ENV}"
    echo "Active release: ${NEW_RELEASE}"
    echo "======================================"

else

    echo "Health check failed"

    if [[ -n "$OLD_RELEASE" ]]; then
        switch_release "$OLD_RELEASE" "${APP_DIR}/current"
        echo "Previous release restored"
    else
        echo "No previous release available"
        unlink "${APP_DIR}/current"
    fi

    exit 1
fi
