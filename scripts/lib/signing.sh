#!/bin/bash
# Code-signing helpers shared by build.sh and release.sh.
#
# The fixed identity lives in a throwaway keychain built from the exported .p12
# for the duration of one build. Nothing is installed into the login keychain,
# and any failure to restore or dispose of it stops the build.

# All seven code objects in the public v0.4.0 ZIP use this leaf requirement.
# A replacement certificate with the same display name is not an upgrade.
BARFOLD_LEAF="b7854ce0a4a5d53a5a1b0d0f0839ea94e8910c41"

BARFOLD_KEYCHAIN=""
BARFOLD_KEYCHAIN_ID=""
BARFOLD_SEARCH_LIST=""
BARFOLD_RESTORE_PENDING=0
BARFOLD_ORIGINAL_KEYCHAINS=()

barfold_signing_material_available() {
    local path
    [ -d "$SIGNING_DIR" ] && [ ! -L "$SIGNING_DIR" ] &&
        [ "$(stat -f '%u:%Lp' "$SIGNING_DIR")" = "$UID:700" ] || return 1
    for path in "$SIGNING_DIR/BarFold.p12" "$SIGNING_DIR/BarFold.p12.password"; do
        [ -s "$path" ] && [ -f "$path" ] && [ ! -L "$path" ] &&
            [ "$(stat -f '%u:%Lp:%l' "$path")" = "$UID:600:1" ] || return 1
    done
}

# `security list-keychains` prints one indented, quoted path per line.
barfold_capture_keychains() {
    BARFOLD_ORIGINAL_KEYCHAINS=()
    local line pattern='^[[:space:]]*"([^"]+)"[[:space:]]*$'
    BARFOLD_SEARCH_LIST="$(security list-keychains -d user)" || return 1
    while IFS= read -r line; do
        [[ "$line" =~ $pattern ]] || return 1
        BARFOLD_ORIGINAL_KEYCHAINS+=("${BASH_REMATCH[1]}")
    done <<< "$BARFOLD_SEARCH_LIST"
    [ "${#BARFOLD_ORIGINAL_KEYCHAINS[@]}" -gt 0 ]
}

# Feed a single command to security's stdin. The shell builtin never forwards
# a password to execve. Do not echo the transcript, including on errors.
barfold_security_private() {
    local verb="$1" arg output
    shift
    for arg in "$@"; do
        case "$arg" in *[[:cntrl:]]*|*\"*|*\\*) echo "Invalid signing input." >&2; return 1;; esac
    done
    if ! output="$({ builtin printf '%s' "$verb"; builtin printf ' "%s"' "$@"; builtin printf '\n'; } |
        security -i 2>&1)" || [[ "$output" =~ returned[[:space:]]+[^0] || "$output" == *"security: "* ]]; then
        echo "❌ security $verb failed." >&2
        return 1
    fi
}

barfold_open_signing_keychain() {
    if ! barfold_signing_material_available; then
        echo "❌ Signing material missing: ${SIGNING_DIR}/BarFold.p12" >&2
        echo "   Create it with scripts/setup-signing.sh, or use --adhoc." >&2
        return 1
    fi

    # create-keychain itself can change the user's search list.
    set +x
    local workdir password temporary directory_id imported_id
    # Keep the directory descriptor open until the signing subshell's EXIT trap
    # has restored the search list. This also serializes separate checkouts.
    exec 9< "$SIGNING_DIR" || return 1
    python3 -c 'import fcntl, sys
try:
    fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    sys.exit("Another build is using the signing directory.")' || return 1
    barfold_capture_keychains || { echo "Cannot snapshot keychain search list." >&2; return 1; }
    password="$(cat "${SIGNING_DIR}/BarFold.p12.password")" || return 1
    temporary="$(openssl rand -hex 24)" || return 1
    [ -n "$password" ] && [ -n "$temporary" ] || return 1
    workdir="$(mktemp -d "${TMPDIR:-/tmp}/barfold-sign.XXXXXX")" || return 1
    directory_id="$(stat -f '%d:%i:%u:%Lp' "$workdir")" || return 1
    [[ ! -L "$workdir" && "$directory_id" == *":$UID:700" ]] || return 1
    BARFOLD_KEYCHAIN="${workdir}/barfold-sign.keychain-db"
    BARFOLD_RESTORE_PENDING=1
    barfold_security_private create-keychain -p "$temporary" "$BARFOLD_KEYCHAIN" || return 1
    [ -f "$BARFOLD_KEYCHAIN" ] && [ ! -L "$BARFOLD_KEYCHAIN" ] || return 1
    BARFOLD_KEYCHAIN_ID="$(stat -f '%d:%i' "$BARFOLD_KEYCHAIN")" || return 1
    security set-keychain-settings -lut 600 "$BARFOLD_KEYCHAIN" || return 1
    barfold_security_private unlock-keychain -p "$temporary" "$BARFOLD_KEYCHAIN" || return 1
    barfold_security_private import "${SIGNING_DIR}/BarFold.p12" -k "$BARFOLD_KEYCHAIN" \
        -P "$password" -T /usr/bin/codesign -T /usr/bin/security || return 1
    barfold_security_private set-key-partition-list -S apple-tool:,apple:,codesign: \
        -s -k "$temporary" "$BARFOLD_KEYCHAIN" || return 1
    # --keychain restricts identity lookup, but chain construction still uses
    # the user search list. Only add our entry if the original is unchanged.
    barfold_check_search_list include || { echo "Cannot verify temporary signing search path." >&2; return 1; }
    # -v filters on system trust, not on the identity pinned by our published app.
    # Import may atomically replace the database. Bind the final file only after
    # checking the same private directory, single link and pinned identity.
    [ ! -L "$BARFOLD_KEYCHAIN" ] && [ -f "$BARFOLD_KEYCHAIN" ] || return 1
    imported_id="$(stat -f '%d:%i' "$BARFOLD_KEYCHAIN")" || return 1
    security find-identity -p codesigning "$BARFOLD_KEYCHAIN" |
        grep -iF "$BARFOLD_LEAF \"$SIGN_IDENTITY\"" >/dev/null ||
        { echo "Fixed BarFold signing identity not found; do not regenerate it." >&2; return 1; }
    [ ! -L "$workdir" ] && [ "$(stat -f '%d:%i:%u:%Lp' "$workdir")" = "$directory_id" ] &&
        [ ! -L "$BARFOLD_KEYCHAIN" ] && [ -f "$BARFOLD_KEYCHAIN" ] &&
        [ "$(stat -f '%d:%i:%u:%l' "$BARFOLD_KEYCHAIN")" = "$imported_id:$UID:1" ] || return 1
    BARFOLD_KEYCHAIN_ID="$imported_id"
}

barfold_check_search_list() {
    local current line pattern='^[[:space:]]*"([^"]+)"[[:space:]]*$' index=0 found=0 path
    current="$(security list-keychains -d user)" || return 1
    if [ "$current" = "$BARFOLD_SEARCH_LIST" ]; then
        [ "$1" = restore ] && return 0
        security list-keychains -d user -s "$BARFOLD_KEYCHAIN" "${BARFOLD_ORIGINAL_KEYCHAINS[@]}" || return 1
        current="$(security list-keychains -d user)" || return 1
    fi
    # Never roll back a concurrent change made by another app or by the user.
    while IFS= read -r line; do
        [[ "$line" =~ $pattern ]] || return 1
        path="${BASH_REMATCH[1]}"
        if [ "$path" = "$BARFOLD_KEYCHAIN" ] || [ "$path" -ef "$BARFOLD_KEYCHAIN" ]; then
            found=$((found + 1))
        else
            [ "$path" = "${BARFOLD_ORIGINAL_KEYCHAINS[$index]:-}" ] || return 1
            index=$((index + 1))
        fi
    done <<< "$current"
    [ "$found" = 1 ] && [ "$index" = "${#BARFOLD_ORIGINAL_KEYCHAINS[@]}" ] || return 1
    [ "$1" = include ] && return 0
    security list-keychains -d user -s "${BARFOLD_ORIGINAL_KEYCHAINS[@]}" || return 1
    current="$(security list-keychains -d user)" && [ "$current" = "$BARFOLD_SEARCH_LIST" ]
}

barfold_close_signing_keychain() {
    local locked=0
    if [ -n "$BARFOLD_KEYCHAIN_ID" ] && [ ! -L "$BARFOLD_KEYCHAIN" ] &&
       [ -f "$BARFOLD_KEYCHAIN" ] && [ "$(stat -f '%d:%i:%l' "$BARFOLD_KEYCHAIN")" = "$BARFOLD_KEYCHAIN_ID:1" ] &&
       security lock-keychain "$BARFOLD_KEYCHAIN"; then
        locked=1
    fi
    if [ "$BARFOLD_RESTORE_PENDING" -eq 1 ]; then
        if ! barfold_check_search_list restore; then
            echo "❌ Search list not restored. Stop; inspect the private keychain: $BARFOLD_KEYCHAIN" >&2
            return 1
        fi
        BARFOLD_RESTORE_PENDING=0
    fi
    if [ -n "$BARFOLD_KEYCHAIN" ] && { [ -e "$BARFOLD_KEYCHAIN" ] || [ -L "$BARFOLD_KEYCHAIN" ]; }; then
        if [ "$locked" != 1 ] || [ -L "$BARFOLD_KEYCHAIN" ] || [ ! -f "$BARFOLD_KEYCHAIN" ] ||
           [ "$(stat -f '%d:%i:%l' "$BARFOLD_KEYCHAIN")" != "$BARFOLD_KEYCHAIN_ID:1" ] ||
           ! security delete-keychain "$BARFOLD_KEYCHAIN" || [ -e "$BARFOLD_KEYCHAIN" ]; then
            echo "❌ Temporary keychain not safely disposed: $BARFOLD_KEYCHAIN" >&2
            return 1
        fi
    fi
    BARFOLD_KEYCHAIN=""
    BARFOLD_KEYCHAIN_ID=""
}

barfold_codesign() {
    local identity="$1"
    shift
    if [ "$identity" = - ]; then
        codesign --force --sign - "$@"
    else
        codesign --force --sign "$BARFOLD_LEAF" --keychain "${BARFOLD_KEYCHAIN:?}" "$@"
    fi
}

# Both passes use this list, children before containers.
barfold_targets() {
    local app="$1" target
    local framework="$app/Contents/Frameworks/Sparkle.framework"
    local dir="$framework/Versions/B"
    BARFOLD_TARGETS=("$dir/XPCServices/Downloader.xpc" "$dir/XPCServices/Installer.xpc"
        "$dir/Updater.app" "$dir/Autoupdate" "$framework" "$app/Contents/Helpers/barfold" "$app")
    for target in "${BARFOLD_TARGETS[@]}" "$dir/Sparkle" "$app/Contents/MacOS/$APP_NAME"; do
        if [ ! -x "$target" ] || [ -L "$target" ]; then
            echo "❌ Missing or unsafe code component: $target" >&2
            return 1
        fi
    done
}

barfold_sign_app() {
    local app="$1" identity="$2" target
    barfold_targets "$app" || return 1
    for target in "${BARFOLD_TARGETS[@]}"; do
        case "$target" in
            */Versions/B/*) barfold_codesign "$identity" --preserve-metadata=entitlements "$target" ;;
            *) barfold_codesign "$identity" "$target" ;;
        esac || return 1
    done
}

barfold_verify_signatures() {
    local app="$1" adhoc="$2" target info authority
    barfold_targets "$app" || return 1
    for target in "${BARFOLD_TARGETS[@]}"; do
        info="$(codesign -dv --verbose=4 "$target" 2>&1)" || return 1
        if [ "$adhoc" = 1 ]; then
            grep -qx 'Signature=adhoc' <<< "$info" && continue
        else
            authority="$(sed -n 's/^Authority=//p' <<< "$info" | head -1)"
            if [ "$authority" = "$SIGN_IDENTITY" ] && ! grep -qx 'Signature=adhoc' <<< "$info"; then
                codesign --verify --strict -R="certificate leaf = H\"$BARFOLD_LEAF\"" "$target" || return 1
                continue
            fi
        fi
        echo "❌ Unexpected signing identity: $target" >&2
        return 1
    done
    codesign --verify --deep --strict "$app"
}

barfold_has_framework_path() {
    otool -l "$1" | awk '
        $1 == "cmd" { rpath = ($2 == "LC_RPATH") }
        rpath && $1 == "path" && $2 == "@executable_path/../Frameworks" { found = 1 }
        END { exit !found }
    '
}

# Copies Sparkle into Contents/Frameworks with ditto so the framework's
# Versions/Current symlinks survive, then adds the rpath the bundle needs.
barfold_embed_sparkle() {
    local bin_dir="$1"
    local app="$2"
    local framework="${bin_dir}/Sparkle.framework"

    if [ ! -d "$framework" ]; then
        echo "❌ Sparkle.framework not found in ${bin_dir}." >&2
        return 1
    fi

    mkdir -p "${app}/Contents/Frameworks"
    ditto "$framework" "${app}/Contents/Frameworks/Sparkle.framework"
    local executable="$app/Contents/MacOS/$APP_NAME"
    if ! barfold_has_framework_path "$executable"; then
        install_name_tool -add_rpath "@executable_path/../Frameworks" "$executable" || return 1
        barfold_has_framework_path "$executable" || { echo "Sparkle runtime path missing." >&2; return 1; }
    fi
}
