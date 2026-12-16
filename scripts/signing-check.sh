#!/bin/bash
set -euo pipefail

PROJECT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$PROJECT_DIR"

# shellcheck source=lib/app-config.sh
source "${PROJECT_DIR}/scripts/lib/app-config.sh"
source "${PROJECT_DIR}/scripts/lib/signing.sh"

VERSION="$(tr -d '[:space:]' < version.txt)"
APP="${PROJECT_DIR}/release/${VERSION}/${APP_NAME}.app"
EXPECT_ADHOC=0
for arg in "$@"; do
    case "$arg" in
        --adhoc) EXPECT_ADHOC=1 ;;
        -h|--help)
            echo "Usage: scripts/signing-check.sh [--adhoc] [path/to/BarFold.app]"
            exit 0
            ;;
        -*) echo "Unknown option: $arg" >&2; exit 2 ;;
        *)
            APP="$arg"
            ;;
    esac
done

if [ ! -d "$APP" ]; then
    echo "❌ App bundle not found: $APP" >&2
    exit 1
fi

echo "🔎 Checking $APP"
python3 - "$APP" "$VERSION" "$BUNDLE_ID" "$SU_FEED_URL" "$SU_PUBLIC_ED_KEY" "$EXPECT_ADHOC" <<'PY'
import base64, plistlib, sys
from pathlib import Path

path, version, identifier, feed, expected_key, adhoc = sys.argv[1:]
app = Path(path)
contents = app / "Contents"
if app.is_symlink() or any(p.is_symlink() for p in (contents, contents / "Info.plist",
        contents / "Resources", contents / "Resources/version.txt", contents / "Frameworks",
        contents / "MacOS", contents / "Helpers")):
    sys.exit("Unexpected symlink in app bundle")
info = plistlib.loads((contents / "Info.plist").read_bytes())
for name, expected in {"CFBundleIdentifier": identifier, "CFBundleExecutable": "BarFold",
                       "CFBundleVersion": version, "CFBundleShortVersionString": version}.items():
    if info.get(name) != expected:
        sys.exit("Incorrect " + name)
if (contents / "Resources/version.txt").read_text().strip() != version:
    sys.exit("CLI resource version mismatch")
if adhoc == "0":
    key = info.get("SUPublicEDKey", "")
    if not key or (expected_key and key != expected_key) or len(base64.b64decode(key, validate=True)) != 32:
        sys.exit("Missing or mismatched Sparkle public key")
    if (info.get("SUFeedURL") != feed or not feed.startswith("https://")
            or info.get("SUVerifyUpdateBeforeExtraction") is not True or info.get("SURequireSignedFeed") is not True):
        sys.exit("Unexpected Sparkle update policy")
PY
barfold_has_framework_path "$APP/Contents/MacOS/$APP_NAME" || {
    echo "❌ Missing Sparkle runtime path." >&2
    exit 1
}
barfold_verify_signatures "$APP" "$EXPECT_ADHOC"
echo "✅ Signature checks passed."
