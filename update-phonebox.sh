#!/usr/bin/env bash
set -euo pipefail

REPO="ersinkoc/phonebox"
DEFAULT_GH_PROXY="https://gh-proxy.org"
DEFAULT_PORT=8765
DEFAULT_SERIAL="10.0.0.199:13579"
PACKAGE="net.oxog.phonebox.deskpanel"
ACTIVITY="${PACKAGE}/.MainActivity"
CONFIG_DIR="$HOME/Library/Application Support/PhoneBox"
AGENT_DIR="$CONFIG_DIR/app"
PLIST="$HOME/Library/LaunchAgents/net.oxog.phonebox.agent.plist"

TARGET="both"
VERSION_ARG=""
ZIP_PATH=""
APK_PATH=""
SERIAL="$DEFAULT_SERIAL"
SERIAL_SET=0
GH_PROXY="$DEFAULT_GH_PROXY"
DRY_RUN=0
TMP_DIR=""

usage() {
  cat <<'EOF'
Usage: update-phonebox.sh [options]

Update PhoneBox on both sides while keeping settings and app data:
  server  macOS PhoneBoxAgent (installed by setup.sh)
  client  PhoneBox APK on the Android speaker over ADB

With no --target, both server and client are updated (server first).

Options:
  -t, --target <server|s|client|c>
                        Which side to update. Omit to update both.
  -v, --version <x.y.z> Install this release instead of the latest (server and client)
  -z, --zip <path>      Server: install a local PhoneBoxAgent osx zip offline
  -n, --dry-run         Server: download and verify, change nothing
  -s, --serial <serial> Client: ADB serial to target (default: 10.0.0.199:13579)
  -a, --apk <path>      Client: install a local APK offline (no GitHub requests)
  -p, --gh-proxy <url|no>
                        Prefix added to GitHub URLs
                        (default: https://gh-proxy.org/; "no" disables it)
  -h, --help            Show this help

Server flow:
  1. Resolve the latest GitHub Release for this Mac (osx-arm64 or osx-x64).
  2. Download PhoneBoxAgent-<version>-<rid>.zip and SHA256SUMS-<version>.txt,
     and verify the zip's SHA-256.
  3. Stop PhoneBoxAgent and its launchd job, swap the app folder, and start it again.
  4. Read /api/info to confirm the running version.
  config.json and the other files in ~/Library/Application Support/PhoneBox are kept.

Client flow:
  1. Run "adb kill-server" and "adb start-server", then connect to the serial.
  2. Resolve the latest GitHub Release and download its APK plus checksum file.
  3. Verify the APK SHA-256 against SHA256SUMS.
  4. Run "adb install -r", restart PhoneBox, then read back version and process.
  The script never runs "adb uninstall" and never clears app data.
EOF
}

die() {
  printf 'error: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '    %s\n' "$1"
}

ok() {
  printf '    OK  %s\n' "$1"
}

caution() {
  printf '    !   %s\n' "$1"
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
    -t|--target)
      require_arg "$1" "$#"
      case "$2" in
        server|s) TARGET="server" ;;
        client|c) TARGET="client" ;;
        *) die "--target must be server|s or client|c" ;;
      esac
      shift 2
      ;;
    -v|--version)
      require_arg "$1" "$#"
      [ -n "$2" ] || { printf 'error: --version requires a non-empty value\n' >&2; exit 2; }
      VERSION_ARG="$2"
      shift 2
      ;;
    -z|--zip)
      require_arg "$1" "$#"
      [ -n "$2" ] || { printf 'error: --zip requires a non-empty value\n' >&2; exit 2; }
      ZIP_PATH="$2"
      shift 2
      ;;
    -s|--serial)
      require_arg "$1" "$#"
      [ -n "$2" ] || { printf 'error: --serial requires a non-empty value\n' >&2; exit 2; }
      SERIAL="$2"
      SERIAL_SET=1
      shift 2
      ;;
    -a|--apk)
      require_arg "$1" "$#"
      [ -n "$2" ] || { printf 'error: --apk requires a non-empty value\n' >&2; exit 2; }
      APK_PATH="$2"
      shift 2
      ;;
    -p|--gh-proxy)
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
    -n|--dry-run)
      DRY_RUN=1
      shift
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

if [ "$TARGET" = "client" ]; then
  [ -z "$ZIP_PATH" ] || die "--zip only applies to --target server"
  [ "$DRY_RUN" = 0 ] || die "--dry-run only applies to --target server"
fi
if [ "$TARGET" = "server" ]; then
  [ -z "$APK_PATH" ] || die "--apk only applies to --target client"
  [ "$SERIAL_SET" = 0 ] || die "--serial only applies to --target client"
fi
if [ "$DRY_RUN" = 1 ] && [ "$TARGET" != "server" ]; then
  die "--dry-run requires --target server"
fi

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "required command not found: $1"
}

if command -v shasum >/dev/null 2>&1; then
  SHA_TOOL="shasum"
elif command -v sha256sum >/dev/null 2>&1; then
  SHA_TOOL="sha256sum"
else
  die "required command not found: shasum or sha256sum"
fi

sha256_of() {
  if [ "$SHA_TOOL" = "shasum" ]; then
    shasum -a 256 "$1" | awk '{ print $1 }'
  else
    sha256sum "$1" | awk '{ print $1 }'
  fi
}

fetch_url() {
  local url="$1"
  if [ -n "$GH_PROXY" ]; then
    printf '%s/%s\n' "${GH_PROXY%/}" "$url"
  else
    printf '%s\n' "$url"
  fi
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
  CHECKSUM_SHA256="$actual"
}

ensure_tmp_dir() {
  if [ -z "$TMP_DIR" ]; then
    TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/phonebox-update.XXXXXX")"
  fi
}

# ---------------------------------------------------------------------------
# Server (macOS PhoneBoxAgent)
# ---------------------------------------------------------------------------

current_port() {
  local port=""
  if [ -r "$CONFIG_DIR/running-port" ]; then
    port="$(tr -cd '0-9' < "$CONFIG_DIR/running-port" 2>/dev/null || true)"
  fi
  [ -n "$port" ] || port="$DEFAULT_PORT"
  printf '%s' "$port"
}

api_info() {
  local port
  port="$(current_port)"
  curl -fsS --max-time 2 "http://127.0.0.1:${port}/api/info" 2>/dev/null || true
}

version_from_info() {
  printf '%s' "$1" | sed -n 's/.*"version"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1
}

current_version() {
  version_from_info "$(api_info)"
}

fetch_latest_version() {
  local api_url release_json tag
  api_url="$(fetch_url "https://api.github.com/repos/${REPO}/releases/latest")"
  if ! release_json="$(curl -fsSL --connect-timeout 15 --max-time 60 \
      -H 'Accept: application/vnd.github+json' \
      -H 'User-Agent: phonebox-update-macos' \
      "$api_url")"; then
    die "failed to fetch latest release: $api_url (use --version, --zip, or --gh-proxy no)"
  fi
  tag="$(printf '%s' "$release_json" | sed -n 's/.*"tag_name"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' | head -n 1)"
  [ -n "$tag" ] || die "latest release response has no tag_name"
  printf '%s' "${tag#v}"
}

unzip_to() {
  local archive="$1" dest="$2"
  mkdir -p "$dest"
  if command -v unzip >/dev/null 2>&1; then
    unzip -q -o "$archive" -d "$dest"
  elif command -v bsdtar >/dev/null 2>&1; then
    bsdtar -xf "$archive" -C "$dest"
  elif command -v python3 >/dev/null 2>&1; then
    python3 -I -c 'import sys, zipfile; zipfile.ZipFile(sys.argv[1]).extractall(sys.argv[2])' "$archive" "$dest"
  else
    die "cannot unpack the download: install unzip, bsdtar, or python3"
  fi
}

designated() {
  codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p'
}

wait_for_agent() {
  local i=0 info version
  while [ "$i" -lt 30 ]; do
    sleep 0.7
    info="$(api_info)"
    if [ -n "$info" ]; then
      version="$(version_from_info "$info")"
      if [ -n "$version" ]; then
        AFTER_VERSION="$version"
        return 0
      fi
    fi
    i=$((i + 1))
  done
  return 1
}

update_server() {
  if [ "$(uname -s)" != "Darwin" ]; then
    die "the server target is for macOS only"
  fi
  if [ "$(id -u)" = "0" ]; then
    die "do not run as root or with sudo: PhoneBox runs as your user and settings belong to your account"
  fi

  if [ -n "$ZIP_PATH" ]; then
    [ -f "$ZIP_PATH" ] || die "zip file not found: $ZIP_PATH"
    [ -r "$ZIP_PATH" ] || die "zip file not readable: $ZIP_PATH"
    [ -s "$ZIP_PATH" ] || die "zip file is empty: $ZIP_PATH"
  fi

  require_cmd curl
  require_cmd pkill
  require_cmd pgrep

  local RID ARCH PORT BEFORE_VERSION TARGET_VERSION EXPECTED_VERSION
  local ZIP_SHA256 SOURCE_LABEL ZIP_FILE
  if command -v sysctl >/dev/null 2>&1 && [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = "1" ]; then
    RID="osx-arm64"
    ARCH="arm64"
  else
    RID="osx-x64"
    ARCH="x64"
  fi

  PORT="$(current_port)"
  BEFORE_VERSION="$(current_version)"

  printf 'Target: macOS %s (%s)\n' "$ARCH" "$RID"
  if [ -n "$BEFORE_VERSION" ]; then
    printf 'Installed PhoneBox: %s\n' "$BEFORE_VERSION"
  else
    printf 'Installed PhoneBox: not answering on port %s (version unknown)\n' "$PORT"
  fi

  TARGET_VERSION=""
  EXPECTED_VERSION=""
  ZIP_SHA256=""
  SOURCE_LABEL=""

  if [ -z "$ZIP_PATH" ]; then
    if [ -n "$VERSION_ARG" ]; then
      TARGET_VERSION="${VERSION_ARG#v}"
    else
      TARGET_VERSION="$(fetch_latest_version)"
    fi
    case "$TARGET_VERSION" in
      ""|*[!0-9A-Za-z._-]*)
        die "unexpected release version: $TARGET_VERSION"
        ;;
    esac
    printf '%s' "$TARGET_VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' \
      || die "expected version like 0.13.3, got: $TARGET_VERSION"

    if [ -n "$BEFORE_VERSION" ] && [ "$BEFORE_VERSION" = "$TARGET_VERSION" ]; then
      printf 'PhoneBox %s is already installed; nothing to do.\n' "$TARGET_VERSION"
      return 0
    fi

    local SUMS_NAME ZIP_NAME SUMS_FILE BASE_URL
    ensure_tmp_dir
    SUMS_NAME="SHA256SUMS-${TARGET_VERSION}.txt"
    ZIP_NAME="PhoneBoxAgent-${TARGET_VERSION}-${RID}.zip"
    SUMS_FILE="$TMP_DIR/$SUMS_NAME"
    ZIP_FILE="$TMP_DIR/$ZIP_NAME"
    BASE_URL="https://github.com/${REPO}/releases/download/v${TARGET_VERSION}"

    printf 'Release: %s\n' "$TARGET_VERSION"
    if [ -n "$GH_PROXY" ]; then
      info "Downloading $ZIP_NAME and $SUMS_NAME via $GH_PROXY"
    else
      info "Downloading $ZIP_NAME and $SUMS_NAME without GitHub URL prefix"
    fi
    download_file "$BASE_URL/$SUMS_NAME" "$SUMS_FILE"
    download_file "$BASE_URL/$ZIP_NAME" "$ZIP_FILE"
    verify_checksum "$ZIP_FILE" "$SUMS_FILE" "$ZIP_NAME"
    ZIP_SHA256="$CHECKSUM_SHA256"
    ok "SHA-256 verified: $ZIP_SHA256"

    EXPECTED_VERSION="$TARGET_VERSION"
    SOURCE_LABEL="$ZIP_NAME"
  else
    ensure_tmp_dir
    ZIP_FILE="$ZIP_PATH"
    SOURCE_LABEL="$ZIP_PATH"
    if ! ZIP_SHA256="$(sha256_of "$ZIP_FILE")"; then
      die "failed to compute SHA-256 for $ZIP_PATH"
    fi
    ZIP_SHA256="$(printf '%s' "$ZIP_SHA256" | tr 'A-F' 'a-f')"
    printf 'Using local zip: %s (sha256 %s)\n' "$SOURCE_LABEL" "$ZIP_SHA256"
  fi

  printf 'Unpacking and checking the agent ...\n'
  local AGENT_STAGE
  AGENT_STAGE="$TMP_DIR/agent"
  unzip_to "$ZIP_FILE" "$AGENT_STAGE"
  [ -f "$AGENT_STAGE/PhoneBoxAgent" ] || die "zip has no PhoneBoxAgent at its root"
  chmod +x "$AGENT_STAGE/PhoneBoxAgent"
  xattr -dr com.apple.quarantine "$AGENT_STAGE" 2>/dev/null || true
  if ! codesign --verify "$AGENT_STAGE/PhoneBoxAgent" >/dev/null 2>&1; then
    codesign --force --sign - "$AGENT_STAGE/PhoneBoxAgent" >/dev/null 2>&1 || true
  fi

  local out APP_DIR_TO_INSTALL
  out=""
  if ! out="$("$AGENT_STAGE/PhoneBoxAgent" --print-install-dir 2>&1)"; then
    die "this system cannot run the PhoneBox $RID build: $out"
  fi
  APP_DIR_TO_INSTALL="$(printf '%s\n' "$out" | tail -n 1)"
  case "$APP_DIR_TO_INSTALL" in
    /*/PhoneBox/app) ;;
    *) die "unexpected install folder from the agent: $APP_DIR_TO_INSTALL" ;;
  esac

  if [ -x "$APP_DIR_TO_INSTALL/PhoneBoxAgent" ]; then
    info "Found an existing install in $APP_DIR_TO_INSTALL: it will be replaced; settings stay."
    if [ "$(designated "$APP_DIR_TO_INSTALL/PhoneBoxAgent")" != "$(designated "$AGENT_STAGE/PhoneBoxAgent")" ]; then
      caution "If you allowed PhoneBoxAgent under Accessibility, macOS may ask you to allow it once more."
    fi
  else
    caution "No existing install in $APP_DIR_TO_INSTALL; a fresh copy will be installed."
  fi

  if [ "$DRY_RUN" = 1 ]; then
    printf 'Dry run finished\n'
    info "Would stop PhoneBoxAgent and install PhoneBox ${EXPECTED_VERSION:-(local zip)} to $APP_DIR_TO_INSTALL (settings stay)."
    if [ -f "$PLIST" ]; then
      info "Would restart PhoneBoxAgent with $PLIST."
    else
      info 'Would start PhoneBoxAgent directly (no launchd agent found).'
    fi
    info 'Nothing was changed.'
    return 0
  fi

  local INSTALL_PARENT
  INSTALL_PARENT="$(dirname "$APP_DIR_TO_INSTALL")"
  mkdir -p "$INSTALL_PARENT"
  if [ -d "$APP_DIR_TO_INSTALL" ] && [ ! -w "$APP_DIR_TO_INSTALL" ]; then
    die "cannot write to $APP_DIR_TO_INSTALL"
  fi
  if [ ! -w "$INSTALL_PARENT" ]; then
    die "cannot write to $INSTALL_PARENT"
  fi

  rm -rf "$APP_DIR_TO_INSTALL.new" "$APP_DIR_TO_INSTALL.old"
  cp -R "$AGENT_STAGE" "$APP_DIR_TO_INSTALL.new"

  printf 'Stopping PhoneBoxAgent ...\n'
  if [ -f "$PLIST" ]; then
    launchctl unload "$PLIST" 2>/dev/null || true
  fi
  pkill -x PhoneBoxAgent 2>/dev/null || true
  local i=0
  while pgrep -x PhoneBoxAgent >/dev/null 2>&1 && [ "$i" -lt 40 ]; do
    sleep 0.25
    i=$((i + 1))
  done
  if pgrep -x PhoneBoxAgent >/dev/null 2>&1; then
    rm -rf "$APP_DIR_TO_INSTALL.new"
    die "PhoneBoxAgent did not stop; nothing was replaced"
  fi

  if [ -d "$APP_DIR_TO_INSTALL" ]; then
    mv "$APP_DIR_TO_INSTALL" "$APP_DIR_TO_INSTALL.old" || die "could not move the old install aside"
  fi
  if ! mv "$APP_DIR_TO_INSTALL.new" "$APP_DIR_TO_INSTALL"; then
    if [ -d "$APP_DIR_TO_INSTALL.old" ]; then
      mv "$APP_DIR_TO_INSTALL.old" "$APP_DIR_TO_INSTALL" || true
    fi
    die "installing failed; the previous version was restored"
  fi
  rm -rf "$APP_DIR_TO_INSTALL.old"
  ok "PhoneBox ${EXPECTED_VERSION:-installed} installed to $APP_DIR_TO_INSTALL"

  printf 'Starting PhoneBoxAgent ...\n'
  if [ -f "$PLIST" ]; then
    if ! launchctl load "$PLIST" >/dev/null 2>&1; then
      caution "launchctl load failed; starting PhoneBoxAgent directly."
      nohup "$APP_DIR_TO_INSTALL/PhoneBoxAgent" >/dev/null 2>&1 &
      disown 2>/dev/null || true
    fi
  else
    nohup "$APP_DIR_TO_INSTALL/PhoneBoxAgent" >/dev/null 2>&1 &
    disown 2>/dev/null || true
  fi

  AFTER_VERSION=""
  if ! wait_for_agent; then
    if pgrep -x PhoneBoxAgent >/dev/null 2>&1; then
      die "PhoneBoxAgent is running but did not answer at http://127.0.0.1:$(current_port)/api/info; log: $CONFIG_DIR/agent.log"
    fi
    die "PhoneBoxAgent is not running; log: $CONFIG_DIR/agent.log"
  fi
  if [ -n "$EXPECTED_VERSION" ] && [ "$AFTER_VERSION" != "$EXPECTED_VERSION" ]; then
    die "version mismatch after install: expected $EXPECTED_VERSION, got $AFTER_VERSION"
  fi

  PORT="$(current_port)"
  printf 'PhoneBox version: %s -> %s on macOS %s\n' \
    "${BEFORE_VERSION:-unknown}" "$AFTER_VERSION" "$ARCH"
  printf 'Package: %s\nSHA-256: %s\n' "$SOURCE_LABEL" "$ZIP_SHA256"
  printf 'Settings: kept in %s\nSettings page: http://127.0.0.1:%s\n' "$CONFIG_DIR" "$PORT"
}

# ---------------------------------------------------------------------------
# Client (Android speaker APK over ADB)
# ---------------------------------------------------------------------------

resolve_serial() {
  local connect_output state
  adb kill-server >/dev/null 2>&1 || die "adb kill-server failed"
  adb start-server >/dev/null 2>&1 || die "adb start-server failed"

  case "$SERIAL" in
    *:*)
      if ! connect_output="$(adb connect "$SERIAL" 2>&1)"; then
        [ -n "$connect_output" ] && printf '%s\n' "$connect_output" >&2
        die "adb connect failed for $SERIAL"
      fi
      [ -z "$connect_output" ] || printf '%s\n' "$connect_output"
      ;;
  esac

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

update_client() {
  if [ -n "$APK_PATH" ]; then
    [ -f "$APK_PATH" ] || die "APK file not found: $APK_PATH"
    [ -r "$APK_PATH" ] || die "APK file not readable: $APK_PATH"
    [ -s "$APK_PATH" ] || die "APK file is empty: $APK_PATH"
  fi

  require_cmd adb
  if [ -z "$APK_PATH" ]; then
    require_cmd curl
    if [ -z "$VERSION_ARG" ]; then
      require_cmd jq
    fi
  fi

  local TARGET_VERSION TARGET_APK_NAME TARGET_SUMS_NAME TARGET_APK_URL TARGET_SUMS_URL BASE_URL
  local BEFORE_VERSION BEFORE_CODE AFTER_VERSION AFTER_CODE
  local EXPECTED_VERSION APK_SHA256 APK_LABEL
  local apk_file sums_file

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
    if [ -n "$VERSION_ARG" ]; then
      TARGET_VERSION="${VERSION_ARG#v}"
      case "$TARGET_VERSION" in
        ""|*[!0-9A-Za-z._-]*)
          die "unexpected release version: $TARGET_VERSION"
          ;;
      esac
      printf '%s' "$TARGET_VERSION" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$' \
        || die "expected version like 0.13.3, got: $TARGET_VERSION"
      TARGET_APK_NAME="PhoneBox-${TARGET_VERSION}.apk"
      TARGET_SUMS_NAME="SHA256SUMS-${TARGET_VERSION}.txt"
      BASE_URL="https://github.com/${REPO}/releases/download/v${TARGET_VERSION}"
      TARGET_APK_URL="$BASE_URL/$TARGET_APK_NAME"
      TARGET_SUMS_URL="$BASE_URL/$TARGET_SUMS_NAME"
    else
      fetch_latest_release
    fi

    if [ -n "$BEFORE_VERSION" ] && [ "$BEFORE_VERSION" = "$TARGET_VERSION" ]; then
      printf 'PhoneBox %s is already installed; nothing to do.\n' "$TARGET_VERSION"
      return 0
    fi

    ensure_tmp_dir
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
    APK_SHA256="$CHECKSUM_SHA256"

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
  local install_rc=0 install_output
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
  local start_rc=0 start_output
  start_output="$(adb -s "$SERIAL" shell am start -W -n "$ACTIVITY" 2>&1)" || start_rc=$?
  start_output="$(printf '%s\n' "$start_output" | tr -d '\r')"
  if [ -n "$start_output" ]; then
    printf '%s\n' "$start_output"
  fi
  if [ "$start_rc" -ne 0 ] || ! printf '%s\n' "$start_output" | grep -qx 'Status: ok'; then
    die "PhoneBox was installed, but the activity failed to start"
  fi

  local pid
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
}

if [ "$TARGET" = "server" ] || [ "$TARGET" = "both" ]; then
  update_server
fi
if [ "$TARGET" = "client" ] || [ "$TARGET" = "both" ]; then
  update_client
fi
