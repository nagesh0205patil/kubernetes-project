
#!/usr/bin/env bash

set -Eeuo pipefail
umask 022

# ==========================================
# Identify deployment environment
# ==========================================

SOURCE_BRANCH="${1:-${BUILD_SOURCEBRANCH:-}}"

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
RELEASES_DIR="${APP_DIR}/releases"

CURRENT_LINK="${APP_DIR}/current"
PREVIOUS_LINK="${APP_DIR}/previous"

HEALTH_URL="${HEALTH_URL:-http://127.0.0.1}"

# ==========================================
# Validate application directory
# ==========================================

if [[ ! -d "$APP_DIR" || ! -w "$APP_DIR" ]]; then
    echo "ERROR: Application directory missing or not writable"
    echo "Directory: $APP_DIR"
    exit 1
fi

# Prevent concurrent deployment or rollback

exec 9>"${APP_DIR}/.deploy.lock"
flock -w 300 9

echo "======================================"
echo "React Application Rollback"
echo "======================================"
echo "Source Branch : ${SOURCE_BRANCH}"
echo "Environment   : ${DEPLOY_ENV}"
echo "Application   : ${APP_DIR}"
echo "Health URL    : ${HEALTH_URL}"
echo "======================================"

# ==========================================
# Validate symbolic links
# ==========================================

if [[ ! -L "$CURRENT_LINK" ]]; then
    echo "ERROR: Current release link not found"
    exit 1
fi

if [[ ! -L "$PREVIOUS_LINK" ]]; then
    echo "ERROR: Previous release link not found"
    echo "Rollback is not available"
    exit 1
fi

CURRENT_RELEASE="$(readlink -f "$CURRENT_LINK")"
PREVIOUS_RELEASE="$(readlink -f "$PREVIOUS_LINK")"

# Ensure release paths belong to this environment

case "$CURRENT_RELEASE" in
    "${RELEASES_DIR}/"*) ;;
    *)
        echo "ERROR: Invalid current release path"
        exit 1
        ;;
esac

case "$PREVIOUS_RELEASE" in
    "${RELEASES_DIR}/"*) ;;
    *)
        echo "ERROR: Invalid previous release path"
        exit 1
        ;;
esac

# Validate release files

if [[ ! -s "${CURRENT_RELEASE}/index.html" ]]; then
    echo "ERROR: Current release is invalid"
    exit 1
fi

if [[ ! -s "${PREVIOUS_RELEASE}/index.html" ]]; then
    echo "ERROR: Previous release is invalid"
    exit 1
fi

if [[ "$CURRENT_RELEASE" == "$PREVIOUS_RELEASE" ]]; then
    echo "ERROR: Current and previous releases are identical"
    exit 1
fi

echo "Current Release  : ${CURRENT_RELEASE}"
echo "Previous Release : ${PREVIOUS_RELEASE}"

# ==========================================
# Atomic symbolic link switching
# ==========================================

switch_release() {
    local target="$1"
    local link="$2"
    local temp="${link}.tmp.$$"

    ln -s "$target" "$temp"
    mv -Tf "$temp" "$link"
}

# ==========================================
# Application health check
# ==========================================

health_check() {
    local release="$1"

    curl --fail --silent --show-error \
        --retry 3 \
        --max-time 10 \
        "${HEALTH_URL}/index.html" \
        -o "${APP_DIR}/.health-response" \
    && cmp -s "${APP_DIR}/.health-response" \
        "${release}/index.html"
}

# ==========================================
# Execute rollback
# ==========================================

echo "Starting rollback..."

switch_release "$PREVIOUS_RELEASE" "$CURRENT_LINK"

echo "Previous release activated"
echo "Performing application health check"

if health_check "$PREVIOUS_RELEASE"; then

    if ! switch_release "$CURRENT_RELEASE" "$PREVIOUS_LINK"; then

        echo "ERROR: Failed to update previous release link"

        switch_release "$CURRENT_RELEASE" "$CURRENT_LINK"

        exit 1
    fi

    echo "======================================"
    echo "Rollback completed successfully"
    echo "Environment     : ${DEPLOY_ENV}"
    echo "Active Release  : ${PREVIOUS_RELEASE}"
    echo "Previous Release: ${CURRENT_RELEASE}"
    echo "======================================"

else

    echo "ERROR: Rollback health check failed"
    echo "Restoring original release"

    switch_release "$CURRENT_RELEASE" "$CURRENT_LINK"

    if health_check "$CURRENT_RELEASE"; then
        echo "Original release restored and verified"
    else
        echo "CRITICAL: Original release health check failed"
        echo "Manual intervention required"
    fi

    exit 1
fi

exit 0
