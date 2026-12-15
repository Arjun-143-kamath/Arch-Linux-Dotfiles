#!/usr/bin/env bash
# Update the user's LastWave and Millida AppImages from their latest stable
# GitHub releases. Default mode is non-destructive; pass --apply to install.
set -Eeuo pipefail

MODE="dry-run"
case "${1:-}" in
    ""|--dry-run) MODE="dry-run" ;;
    --apply) MODE="apply" ;;
    --help|-h)
        cat <<'HELP'
Usage: update-appimages.sh [--dry-run|--apply]

  --dry-run  (default) Inspect releases and print planned actions. No changes.
  --apply             Download, verify, back up, and install available updates.
HELP
        exit 0
        ;;
    *)
        echo "Unknown option: $1" >&2
        echo "Usage: $0 [--dry-run|--apply]" >&2
        exit 2
        ;;
esac
if (($# > 1)); then
    echo "Use at most one option: --dry-run or --apply." >&2
    exit 2
fi

readonly LASTWAVE_REPO="Clash-Projects/LastWave-Desktop"
readonly MILLIDA_REPO="millida/launcher"
readonly LASTWAVE_TARGET="$HOME/.local/bin/apps/lastwave_1.5.0_x86_64.AppImage"
readonly MILLIDA_TARGET="$HOME/Applications/Millida-Launcher-2.20.AppImage"
readonly MILLIDA_ROOT="$HOME/Applications/squashfs-root"

ACTIVE_STAGE=""
cleanup_stage() {
    if [[ -n "$ACTIVE_STAGE" && -d "$ACTIVE_STAGE" ]]; then
        rm -rf -- "$ACTIVE_STAGE"
    fi
}
trap cleanup_stage EXIT

say() { printf '\n[%s] %s\n' "$MODE" "$*"; }
die() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

require_command() {
    command -v "$1" >/dev/null 2>&1 || die "Required command not found: $1"
}

for cmd in curl python3 sha256sum stat od tr mktemp cp mv chmod pgrep awk tail date rm mkdir uname id; do
    require_command "$cmd"
done

[[ "$(uname -m)" == "x86_64" ]] || die "This updater is configured for x86_64 AppImages; detected $(uname -m)."

[[ -d "$(dirname "$LASTWAVE_TARGET")" ]] || die "LastWave directory is missing: $(dirname "$LASTWAVE_TARGET")"
[[ -d "$(dirname "$MILLIDA_TARGET")" ]] || die "Millida directory is missing: $(dirname "$MILLIDA_TARGET")"
[[ -f "$LASTWAVE_TARGET" && ! -L "$LASTWAVE_TARGET" ]] || die "Expected regular LastWave AppImage not found: $LASTWAVE_TARGET"
[[ -f "$MILLIDA_TARGET" && ! -L "$MILLIDA_TARGET" ]] || die "Expected regular Millida AppImage not found: $MILLIDA_TARGET"
[[ -d "$MILLIDA_ROOT" && -x "$MILLIDA_ROOT/AppRun" ]] || die "Millida extraction is missing or incomplete: $MILLIDA_ROOT"

# Fetch the GitHub latest-stable-release API response and select exactly one
# matching x86_64 AppImage asset with a published SHA-256 digest.
get_release_metadata() {
    local repo="$1"
    local asset_pattern="$2"
    local response

    response="$(curl -fsSL --retry 2 --retry-delay 1 --connect-timeout 15 --max-time 90 \
        -H 'Accept: application/vnd.github+json' \
        -H 'X-GitHub-Api-Version: 2022-11-28' \
        "https://api.github.com/repos/${repo}/releases/latest")" \
        || die "Could not retrieve the latest stable release for ${repo}."

    python3 -c '
import json, re, sys
repo, pattern = sys.argv[1:3]
try:
    release = json.load(sys.stdin)
except Exception as exc:
    raise SystemExit(f"Could not parse GitHub release response: {exc}")
if release.get("draft") or release.get("prerelease"):
    raise SystemExit("GitHub latest-release endpoint returned a draft or prerelease; refusing it.")
matches = [a for a in release.get("assets", []) if re.fullmatch(pattern, a.get("name", ""))]
if len(matches) != 1:
    raise SystemExit(f"Expected exactly one matching AppImage asset for {repo}; found {len(matches)}.")
a = matches[0]
digest = a.get("digest", "")
if not re.fullmatch(r"sha256:[0-9a-fA-F]{64}", digest):
    raise SystemExit("The selected release asset has no valid published SHA-256 digest.")
size = a.get("size")
if not isinstance(size, int) or size <= 0:
    raise SystemExit("The selected release asset has an invalid size.")
url = a.get("browser_download_url", "")
expected_prefix = f"https://github.com/{repo}/releases/download/"
if not url.startswith(expected_prefix):
    raise SystemExit("The selected asset URL is not the expected official GitHub release URL.")
print("\t".join([release["tag_name"], a["name"], str(size), digest.split(":", 1)[1].lower(), url]))
' "$repo" "$asset_pattern" <<<"$response"
}

read_metadata() {
    local metadata="$1"
    IFS=$'\t' read -r RELEASE_TAG RELEASE_ASSET RELEASE_SIZE RELEASE_SHA RELEASE_URL <<<"$metadata"
    [[ -n "$RELEASE_TAG" && -n "$RELEASE_ASSET" && -n "$RELEASE_SIZE" && -n "$RELEASE_SHA" && -n "$RELEASE_URL" ]] \
        || die "Incomplete release metadata received from GitHub."
}

file_sha256() {
    sha256sum -- "$1" | awk '{print $1}'
}

# Return success when a process command line contains this exact application path.
is_running() {
    local app_path="$1"
    pgrep -u "$(id -u)" -f -- "$app_path" >/dev/null 2>&1
}

next_backup_path() {
    local original="$1"
    local candidate="${original}.previous"
    local stamp suffix=0
    if [[ ! -e "$candidate" && ! -L "$candidate" ]]; then
        printf '%s\n' "$candidate"
        return 0
    fi
    stamp="$(date '+%Y%m%d-%H%M%S')"
    candidate="${original}.previous.${stamp}"
    while [[ -e "$candidate" || -L "$candidate" ]]; do
        ((suffix += 1))
        candidate="${original}.previous.${stamp}.${suffix}"
    done
    printf '%s\n' "$candidate"
}

verify_download() {
    local file="$1" expected_size="$2" expected_sha="$3"
    local actual_size actual_sha magic
    actual_size="$(stat -c '%s' -- "$file")"
    [[ "$actual_size" == "$expected_size" ]] \
        || die "Downloaded size mismatch: expected ${expected_size}, received ${actual_size}."
    actual_sha="$(file_sha256 "$file")"
    [[ "$actual_sha" == "$expected_sha" ]] \
        || die "SHA-256 mismatch for downloaded asset; refusing to install it."
    magic="$(od -An -tx1 -N4 -- "$file" | tr -d ' \n')"
    [[ "$magic" == "7f454c46" ]] || die "Downloaded file is not an ELF AppImage; refusing to install it."
}

update_lastwave() {
    local tag="$1" asset="$2" size="$3" sha="$4" url="$5"
    local target="$LASTWAVE_TARGET" target_dir stage download backup current_sha

    current_sha="$(file_sha256 "$target")"
    say "LastWave: latest stable is ${tag} (${asset})."
    printf '  Target:          %s\n' "$target"
    printf '  Installed SHA:   %s\n' "$current_sha"
    printf '  Release SHA:     %s\n' "$sha"

    if [[ "$current_sha" == "$sha" ]]; then
        say "LastWave is already current; no action needed."
        return 0
    fi
    if is_running "$target"; then
        say "LastWave appears to be running; it will be skipped to avoid replacing an in-use application."
        return 0
    fi

    if [[ "$MODE" == "dry-run" ]]; then
        backup="$(next_backup_path "$target")"
        say "PLAN: download ${url} to a temporary file."
        say "PLAN: verify its ${size}-byte size, published SHA-256, and ELF header."
        say "PLAN: preserve the current AppImage as ${backup}."
        say "PLAN: atomically replace ${target}; the desktop entry will remain unchanged."
        return 0
    fi

    target_dir="$(dirname "$target")"
    stage="$(mktemp -d "${target_dir}/.lastwave-update.XXXXXX")"
    ACTIVE_STAGE="$stage"
    download="${stage}/${asset}"
    if ! curl -fL --retry 2 --retry-delay 1 --connect-timeout 15 --max-time 0 "$url" -o "$download"; then
        rm -rf -- "$stage"
        ACTIVE_STAGE=""
        die "LastWave download failed. Existing installation was not changed."
    fi
    verify_download "$download" "$size" "$sha"
    chmod 755 -- "$download"
    backup="$(next_backup_path "$target")"
    cp -a --reflink=auto -- "$target" "$backup"
    mv -fT -- "$download" "$target"
    rm -rf -- "$stage"
    ACTIVE_STAGE=""
    say "LastWave updated to ${tag}. Backup: ${backup}"
}

update_millida() {
    local tag="$1" asset="$2" size="$3" sha="$4" url="$5"
    local target="$MILLIDA_TARGET" root="$MILLIDA_ROOT" app_dir stage download extract_dir new_root
    local current_sha image_backup root_backup failed_root

    current_sha="$(file_sha256 "$target")"
    say "Millida: latest stable is ${tag} (${asset})."
    printf '  AppImage:        %s\n' "$target"
    printf '  Extraction:      %s\n' "$root"
    printf '  Installed SHA:   %s\n' "$current_sha"
    printf '  Release SHA:     %s\n' "$sha"

    if [[ "$current_sha" == "$sha" ]]; then
        say "Millida AppImage is already current. Its extracted application will be left untouched."
        return 0
    fi
    if is_running "$root"; then
        say "Millida appears to be running; it will be skipped to avoid replacing files in use."
        return 0
    fi

    image_backup="$(next_backup_path "$target")"
    root_backup="$(next_backup_path "$root")"
    if [[ "$MODE" == "dry-run" ]]; then
        say "PLAN: download ${url} to a temporary directory."
        say "PLAN: verify its ${size}-byte size, published SHA-256, and ELF header."
        say "PLAN: extract the verified AppImage into a temporary directory and validate AppRun."
        say "PLAN: preserve the current AppImage as ${image_backup}."
        say "PLAN: preserve the current extracted directory as ${root_backup}."
        say "PLAN: replace both the AppImage and ${root}; keep Millida-Launcher.sh and its desktop entry unchanged."
        return 0
    fi

    app_dir="$(dirname "$target")"
    stage="$(mktemp -d "${app_dir}/.millida-update.XXXXXX")"
    ACTIVE_STAGE="$stage"
    download="${stage}/${asset}"
    extract_dir="${stage}/extract"
    mkdir -p -- "$extract_dir"

    if ! curl -fL --retry 2 --retry-delay 1 --connect-timeout 15 --max-time 0 "$url" -o "$download"; then
        rm -rf -- "$stage"
        ACTIVE_STAGE=""
        die "Millida download failed. Existing installation was not changed."
    fi
    verify_download "$download" "$size" "$sha"
    chmod 755 -- "$download"

    if ! (cd "$extract_dir" && "$download" --appimage-extract >"${stage}/extract.log" 2>&1); then
        echo "Millida extraction failed; diagnostic output follows:" >&2
        tail -n 40 "${stage}/extract.log" >&2 || true
        rm -rf -- "$stage"
        ACTIVE_STAGE=""
        die "Millida extraction failed. Existing installation was not changed."
    fi
    new_root="${extract_dir}/squashfs-root"
    [[ -d "$new_root" && -x "$new_root/AppRun" ]] || {
        rm -rf -- "$stage"
        ACTIVE_STAGE=""
        die "Extracted Millida AppImage does not contain an executable AppRun. Existing installation was not changed."
    }

    # Preserve the old AppImage before switching either installed component.
    cp -a --reflink=auto -- "$target" "$image_backup"

    # Rename the old extraction aside, publish the new extraction, then swap
    # the AppImage. If publishing fails, restore the old extraction.
    mv -T -- "$root" "$root_backup"
    if ! mv -T -- "$new_root" "$root"; then
        if ! mv -T -- "$root_backup" "$root"; then
            echo "CRITICAL: Could not restore Millida extraction from ${root_backup}." >&2
        fi
        rm -rf -- "$stage"
        ACTIVE_STAGE=""
        die "Could not install new Millida extraction. The old AppImage remains in place."
    fi

    if ! mv -fT -- "$download" "$target"; then
        failed_root="${stage}/failed-squashfs-root"
        mv -T -- "$root" "$failed_root" || true
        if ! mv -T -- "$root_backup" "$root"; then
            echo "CRITICAL: Could not restore Millida extraction from ${root_backup}." >&2
        fi
        rm -rf -- "$stage"
        ACTIVE_STAGE=""
        die "Could not replace Millida AppImage. The old AppImage remains in place; extraction rollback was attempted."
    fi

    rm -rf -- "$stage"
    ACTIVE_STAGE=""
    say "Millida updated to ${tag}. AppImage backup: ${image_backup}. Extraction backup: ${root_backup}"
}

say "Checking official latest stable GitHub releases for x86_64."

LASTWAVE_META="$(get_release_metadata "$LASTWAVE_REPO" '^LastWave_.*_amd64\.AppImage$')" \
    || die "Could not identify a verified LastWave release asset."
read_metadata "$LASTWAVE_META"
update_lastwave "$RELEASE_TAG" "$RELEASE_ASSET" "$RELEASE_SIZE" "$RELEASE_SHA" "$RELEASE_URL"

MILLIDA_META="$(get_release_metadata "$MILLIDA_REPO" '^Millida-Launcher_.*_amd64\.AppImage$')" \
    || die "Could not identify a verified Millida release asset."
read_metadata "$MILLIDA_META"
update_millida "$RELEASE_TAG" "$RELEASE_ASSET" "$RELEASE_SIZE" "$RELEASE_SHA" "$RELEASE_URL"

if [[ "$MODE" == "dry-run" ]]; then
    say "Preview complete. No files were downloaded, extracted, backed up, replaced, or deleted."
else
    say "AppImage update check complete."
fi
