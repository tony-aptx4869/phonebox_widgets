#!/usr/bin/env bash
set -euo pipefail

PACKAGE="net.oxog.phonebox.deskpanel"
ACTIVITY="${PACKAGE}/.MainActivity"
REPO="ersinkoc/phonebox"
DEFAULT_GH_PROXY="https://gh-proxy.org"

SERIAL=""
APK_PATH=""
GH_PROXY="$DEFAULT_GH_PROXY"
TMP_DIR=""

usage() {
  cat <<'EOF'
Usage: update-speaker-apk.sh [options]

Update PhoneBox on an Android speaker over ADB while keeping app data.

Options:
  --serial <serial>     ADB serial to target (default: the only attached device)
  --apk <path>          Install a local APK offline (no GitHub requests)
  --gh-proxy <url|no>   Prefix added to GitHub URLs
                        (default: https://gh-proxy.org/; "no" disables it)
  -h, --help            Show this help

Default flow:
  1. Resolve the latest GitHub Release and download its APK plus checksum file.
  2. Verify the APK SHA-256 against SHA256SUMS.
  3. Run "adb install -r", restart PhoneBox, then read back version and process.
  The script never runs "adb uninstall" and never clears app data.
EOF
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

cleanup() {
  if [ -n "${TMP_DIR:-}" ] && [ -d "$TMP_DIR" ]; then
    rm -rf -- "$TMP_DIR" || true
  fi
}
trap cleanup EXIT

require_arg() {
  if [ "$2" -lt 2 ]; then
    printf 'error: %s requires a value\n' "$1" >&2
    usage >&2
    exit 2
  fi
}

while [ "$#" -gt 0 ]; do
  case "$1" in
    --serial)
      require_arg "$1" "$#"
      [ -n "$2" ] || { printf 'error: --serial requires a non-empty value\n' >&2; exit 2; }
      SERIAL="$2"
      shift 2
      ;;
    --apk)
      require_arg "$1" "$#"
      [ -n "$2" ] || { printf 'error: --apk requires a non-empty value\n' >&2; exit 2; }
      APK_PATH="$2"
      shift 2
      ;;
    --gh-proxy)
      require_arg "$1" "$#"
      if [ "$2" = "no" ]; then
        GH_PROXY=""
      else
        case "$2" in
          http://*|https://*)
            GH_PROXY="${2%/}"
            ;;
          *)
            die "--gh-proxy must be an http(s) URL prefix or 'no'"
            ;;
        esac
      fi
      shift 2
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    --)
      shift
      [ "$#" -eq 0 ] || { printf 'error: unexpected argument: %s\n' "$1" >&2; exit 2; }
      ;;
    *)
      printf 'error: unknown argument: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

if [ -n "$APK_PATH" ]; then
  [ -f "$APK_PATH" ] || die "APK file not found: $APK_PATH"
  [ -r "$APK_PATH" ] || die "APK file not readable: $APK_PATH"
  [ -s "$APK_PATH" ] || die "APK file is empty: $APK_PATH"
fi

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

require_cmd adb

if command -v shasum >/dev/null 2>&1; then
  SHA_TOOL="shasum"
elif command -v sha256sum >/dev/null 2>&1; then
  SHA_TOOL="sha256sum"
else
  die "required command not found: shasum or sha256sum"
fi

if [ -z "$APK_PATH" ]; then
  require_cmd curl
  require_cmd jq
fi

sha256_of() {
  if [ "$SHA_TOOL" = "shasum" ]; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  else
    sha256sum "$1" | awk '{ print $1 }'
  fi
}

resolve_serial() {
  if [ -n "$SERIAL" ]; then
    case "$SERIAL" in
      *:*)
        local connect_output
        if ! connect_output="$(adb connect "$SERIAL" 2>&1)"; then
          [ -n "$connect_output" ] && printf '%s\n' "$connect_output" >&2
          die "adb connect failed for $SERIAL"
        fi
        ;;
    esac
  else
    local devices_output entries count
    adb start-server >/dev/null 2>&1 || true
    if ! devices_output="$(adb devices 2>&1)"; then
      printf '%s\n' "$devices_output" >&2
      die "adb devices failed"
    fi
    entries="$(printf '%s\n' "$devices_output" | awk '
      $1 == "List" && $2 == "of" { header = 1; next }
      header && NF >= 2 && $1 !~ /^\*/ { print $1 "\t" $2 }
    ')"
    count="$(printf '%s\n' "$entries" | awk 'NF { n++ } END { print n + 0 }')"
    if [ "$count" -eq 0 ]; then
      die "no ADB devices found; connect a device or pass --serial"
    fi
    if [ "$count" -gt 1 ]; then
      printf 'ADB devices:\n' >&2
      printf '%s\n' "$entries" | awk -F '\t' '{ printf "  %s (%s)\n", $1, $2 }' >&2
      die "multiple ADB devices found; choose one with --serial"
    fi
    SERIAL="$(printf '%s\n' "$entries" | awk -F '\t' 'NF { print $1; exit }')"
  fi

  local state
  state="$(adb -s "$SERIAL" get-state 2>/dev/null | tr -d '\r' || true)"
  if [ "$state" != "device" ]; then
    die "device $SERIAL is not ready (state: ${state:-unknown})"
  fi
}

VERSION_NAME=""
VERSION_CODE=""
read_versions() {
  local dump
  dump="$(adb -s "$SERIAL" shell dumpsys package "$PACKAGE" 2>/dev/null | tr -d '\r' || true)"
  VERSION_NAME="$(printf '%s\n' "$dump" | awk -F= '
    /versionName=/ { gsub(/[[:space:]]/, "", $2); print $2; exit }
  ')"
  VERSION_CODE="$(printf '%s\n' "$dump" | awk -F= '
    /versionCode=/ { split($2, a, " "); print a[1]; exit }
  ')"
}

fetch_url() {
  local url="$1"
  if [ -n "$GH_PROXY" ]; then
    printf '%s/%s\n' "${GH_PROXY%/}" "$url"
  else
    printf '%s\n' "$url"
  fi
}

TARGET_VERSION=""
TARGET_APK_NAME=""
TARGET_SUMS_NAME=""
TARGET_APK_URL=""
TARGET_SUMS_URL=""
fetch_latest_release() {
  local api_url release_json tag
  api_url="$(fetch_url "https://api.github.com/repos/${REPO}/releases/latest")"
  if ! release_json="$(curl -fsSL --connect-timeout 15 --max-time 60 \
      -H 'Accept: application/vnd.github+json' \
      -H 'User-Agent: phonebox-update-speaker-apk' \
      "$api_url")"; then
    die "failed to fetch latest release: $api_url (use --apk for offline mode, or --gh-proxy no to disable the prefix)"
  fi
  tag="$(printf '%s' "$release_json" | jq -r '.tag_name // empty' 2>/dev/null || true)"
  [ -n "$tag" ] || die "latest release response has no tag_name"
  TARGET_VERSION="${tag#v}"
  case "$TARGET_VERSION" in
    ""|*[!0-9A-Za-z._-]*)
      die "unexpected release tag: $tag"
      ;;
  esac
  TARGET_APK_NAME="PhoneBox-${TARGET_VERSION}.apk"
  TARGET_SUMS_NAME="SHA256SUMS-${TARGET_VERSION}.txt"
  TARGET_APK_URL="$(printf '%s' "$release_json" | jq -r --arg name "$TARGET_APK_NAME" \
    '[.assets[]? | select(.name == $name) | .browser_download_url][0] // empty' 2>/dev/null || true)"
  TARGET_SUMS_URL="$(printf '%s' "$release_json" | jq -r --arg name "$TARGET_SUMS_NAME" \
    '[.assets[]? | select(.name == $name) | .browser_download_url][0] // empty' 2>/dev/null || true)"
  [ -n "$TARGET_APK_URL" ] || die "release $tag has no asset $TARGET_APK_NAME"
  [ -n "$TARGET_SUMS_URL" ] || die "release $tag has no asset $TARGET_SUMS_NAME"
}

download_file() {
  local url="$1" output="$2" wrapped
  wrapped="$(fetch_url "$url")"
  if ! curl -fsSL --retry 2 --retry-delay 1 --connect-timeout 15 --max-time 300 \
      -o "$output" "$wrapped"; then
    die "failed to download $wrapped"
  fi
}

verify_checksum() {
  local file="$1" sums_file="$2" file_name="$3"
  local expected actual
  expected="$(awk -v file="$file_name" '
    {
      sub(/\r$/, "")
      name = $2
      sub(/^\*/, "", name)
      if (name == file) { print tolower($1); exit }
    }
  ' "$sums_file")"
  [ -n "$expected" ] || die "no SHA-256 entry for $file_name in checksum file"
  if [ "${#expected}" -ne 64 ]; then
    die "invalid SHA-256 entry for $file_name"
  fi
  case "$expected" in
    *[!0-9a-f]*) die "invalid SHA-256 entry for $file_name" ;;
  esac
  if ! actual="$(sha256_of "$file")"; then
    die "failed to compute SHA-256 for $file_name"
  fi
  actual="$(printf '%s' "$actual" | tr 'A-F' 'a-f')"
  if [ "$actual" != "$expected" ]; then
    die "SHA-256 mismatch for $file_name: expected $expected, got $actual"
  fi
  APK_SHA256="$actual"
}

resolve_serial

read_versions
BEFORE_VERSION="$VERSION_NAME"
BEFORE_CODE="$VERSION_CODE"

printf 'Device: %s\n' "$SERIAL"
if [ -n "$BEFORE_VERSION" ]; then
  printf 'Installed PhoneBox: %s (versionCode %s)\n' "$BEFORE_VERSION" "${BEFORE_CODE:-unknown}"
else
  printf 'Installed PhoneBox: not found\n'
fi

EXPECTED_VERSION=""
APK_SHA256=""

if [ -z "$APK_PATH" ]; then
  fetch_latest_release

  if [ -n "$BEFORE_VERSION" ] && [ "$BEFORE_VERSION" = "$TARGET_VERSION" ]; then
    printf 'PhoneBox %s is already installed; nothing to do.\n' "$TARGET_VERSION"
    exit 0
  fi

  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/phonebox-apk.XXXXXX")"
  sums_file="$TMP_DIR/$TARGET_SUMS_NAME"
  apk_file="$TMP_DIR/$TARGET_APK_NAME"

  printf 'Release: %s\n' "$TARGET_VERSION"
  if [ -n "$GH_PROXY" ]; then
    printf 'Downloading %s and %s via %s\n' "$TARGET_APK_NAME" "$TARGET_SUMS_NAME" "$GH_PROXY"
  else
    printf 'Downloading %s and %s without GitHub URL prefix\n' "$TARGET_APK_NAME" "$TARGET_SUMS_NAME"
  fi
  download_file "$TARGET_SUMS_URL" "$sums_file"
  download_file "$TARGET_APK_URL" "$apk_file"
  verify_checksum "$apk_file" "$sums_file" "$TARGET_APK_NAME"

  EXPECTED_VERSION="$TARGET_VERSION"
  APK_LABEL="$TARGET_APK_NAME"
  printf 'SHA-256 verified: %s\n' "$APK_SHA256"
else
  apk_file="$APK_PATH"
  APK_LABEL="$APK_PATH"
  if ! APK_SHA256="$(sha256_of "$apk_file")"; then
    die "failed to compute SHA-256 for $APK_PATH"
  fi
  APK_SHA256="$(printf '%s' "$APK_SHA256" | tr 'A-F' 'a-f')"
  printf 'Using local APK: %s (sha256 %s)\n' "$APK_LABEL" "$APK_SHA256"
fi

printf 'Installing on %s ...\n' "$SERIAL"
install_rc=0
install_output="$(adb -s "$SERIAL" install -r "$apk_file" 2>&1)" || install_rc=$?
install_output="$(printf '%s\n' "$install_output" | tr -d '\r')"
if [ -n "$install_output" ]; then
  printf '%s\n' "$install_output"
fi
if [ "$install_rc" -ne 0 ] || ! printf '%s\n' "$install_output" | grep -qx 'Success'; then
  case "$install_output" in
    *INSTALL_FAILED_UPDATE_INCOMPATIBLE*|*INSTALL_PARSE_FAILED_INCONSISTENT_CERTIFICATES*)
      die "installation failed: signing certificate is incompatible with the installed app; nothing was uninstalled or cleared"
      ;;
  esac
  die "adb install failed (exit $install_rc)"
fi

adb -s "$SERIAL" shell am force-stop "$PACKAGE" >/dev/null 2>&1 || true
start_rc=0
start_output="$(adb -s "$SERIAL" shell am start -W -n "$ACTIVITY" 2>&1)" || start_rc=$?
start_output="$(printf '%s\n' "$start_output" | tr -d '\r')"
if [ -n "$start_output" ]; then
  printf '%s\n' "$start_output"
fi
if [ "$start_rc" -ne 0 ] || ! printf '%s\n' "$start_output" | grep -qx 'Status: ok'; then
  die "PhoneBox was installed, but the activity failed to start"
fi

pid="$(adb -s "$SERIAL" shell pidof "$PACKAGE" 2>/dev/null | tr -d '\r' | awk '{ print $1; exit }' || true)"
if [ -z "$pid" ]; then
  pid="$(adb -s "$SERIAL" shell ps -A 2>/dev/null | tr -d '\r' | awk -v p="$PACKAGE" 'index($0, p) { print $2; exit }' || true)"
fi
[ -n "$pid" ] || die "PhoneBox was installed and started, but its process is not running"

read_versions
AFTER_VERSION="$VERSION_NAME"
AFTER_CODE="$VERSION_CODE"
[ -n "$AFTER_VERSION" ] || die "PhoneBox was installed, but its version could not be read back"
if [ -n "$EXPECTED_VERSION" ] && [ "$AFTER_VERSION" != "$EXPECTED_VERSION" ]; then
  die "version mismatch after install: expected $EXPECTED_VERSION, got $AFTER_VERSION"
fi

printf 'PhoneBox version: %s -> %s (versionCode %s) on %s\n' \
  "${BEFORE_VERSION:-not installed}" "$AFTER_VERSION" "${AFTER_CODE:-unknown}" "$SERIAL"
printf 'APK: %s\nSHA-256: %s\n' "$APK_LABEL" "$APK_SHA256"
