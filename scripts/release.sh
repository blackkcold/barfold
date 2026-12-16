#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"

# shellcheck source=lib/app-config.sh
source "${PROJECT_DIR}/scripts/lib/app-config.sh"

MODE=""
for arg in "$@"; do
    case "$arg" in
        --adhoc|--signed)
            if [ -n "$MODE" ] && [ "$MODE" != "${arg#--}" ]; then
                echo "Conflicting release modes." >&2
                exit 2
            fi
            MODE="${arg#--}"
            ;;
        -h|--help)
            echo "Usage: scripts/release.sh [--adhoc | --signed]"
            echo "  --adhoc   Build a development zip only (no appcast)."
            echo "  --signed  Fixed-identity build + zip + EdDSA appcast."
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            exit 2
            ;;
    esac
done
MODE="${MODE:-signed}"

VERSION="$(tr -d '[:space:]' < version.txt)"
RELEASE_DIR="release/${VERSION}"
ZIP="${RELEASE_DIR}/${APP_NAME}-${VERSION}.zip"

SIGN_MODE=adhoc
if [ "$MODE" = signed ]; then SIGN_MODE=local; fi
REQUEST="$(python3 -B scripts/lib/candidate.py plan "$SIGN_MODE" release)"
if [ "$REQUEST" != reuse ]; then
    if [ "$MODE" = signed ]; then
        scripts/build.sh --local-signed
    else
        scripts/build.sh --adhoc
    fi
fi
if [ "$MODE" = "adhoc" ]; then
    python3 -B scripts/lib/candidate.py archive "$SIGN_MODE" release
    echo "✅ Development zip: ${ZIP}"
    echo "   No appcast was generated because this build is not fixed-identity signed."
    exit 0
fi

python3 -B scripts/lib/updates.py release "$REPO_SLUG" "$SIGNING_DIR"
echo "✅ Local artifacts verified. No tag or release was published."
echo "Feed: ${SU_FEED_URL}"
