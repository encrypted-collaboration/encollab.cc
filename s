#!/bin/sh
# encollab-server installer
#   curl -fsSL https://encollab.cc/s | sh
#   wget -qO- https://encollab.cc/s | sh
#
# Linux x86_64 and macOS Apple Silicon use this POSIX script.
# Windows Git Bash / MSYS / Cygwin hands off to the PowerShell installer.
#
# Environment:
#   ENCOLLAB_UPDATER     Set to no to skip updater installation
#   ENCOLLAB_VERSION          Pin a stable tag (vX.Y or vX.Y.Z)
#   ENCOLLAB_SYSTEM_INSTALL   yes/no; skip the root/system-service prompt
#   ENCOLLAB_DNS_NAMES        systemd --dns-names (default: localhost,127.0.0.1)
#   ENCOLLAB_BIND             systemd --bind (default: [::]:8443; IPv4 and IPv6)
#   ENCOLLAB_OVERWRITE_UNIT   1 to replace an existing systemd unit on upgrade
#   ENCOLLAB_PREFIX           User-mode install prefix (default: $HOME/.local)

set -eu

REPO="encrypted-collaboration/encollab"
API_RELEASES="https://api.github.com/repos/${REPO}/releases"
HTML_RELEASES="https://github.com/${REPO}/releases"
DOWNLOAD_BASE="https://github.com/${REPO}/releases/download"
USER_AGENT="encollab-install/1.0"
COMPONENT="server"
BIN_NAME="encollab-server"
SUMS_NAME="SHA256SUMS-server.txt"
PS1_URL="https://encollab.cc/s.ps1"
ARCHIVE_SUFFIX=""
PLATFORM=""

WORKDIR=""
HTTP_TOOL=""
TAG=""
ARCHIVE_NAME=""
BIN_SRC=""
EXTRACT_DIR=""
SYSTEM_INSTALL=0
DNS_NAMES="${ENCOLLAB_DNS_NAMES:-localhost,127.0.0.1}"
BIND_ADDR="${ENCOLLAB_BIND:-[::]:8443}"
OVERWRITE_UNIT="${ENCOLLAB_OVERWRITE_UNIT:-0}"
USER_PREFIX="${ENCOLLAB_PREFIX:-}"

cleanup() {
  if [ -n "${WORKDIR}" ] && [ -d "${WORKDIR}" ]; then
    rm -rf "${WORKDIR}"
  fi
}

die() {
  printf 'encollab-server install: %s\n' "$*" >&2
  exit 1
}

info() {
  printf '%s\n' "$*" >&2
}

have_cmd() {
  command -v "$1" >/dev/null 2>&1
}

can_prompt() {
  ( : </dev/tty ) 2>/dev/null
}

prompt_line() {
  _msg=$1
  _default=${2-}
  _ans=""
  if can_prompt; then
    printf '%s' "${_msg}" >/dev/tty
    IFS= read -r _ans </dev/tty || _ans=""
    if [ -z "${_ans}" ]; then
      _ans=${_default}
    fi
  else
    _ans=${_default}
  fi
  printf '%s\n' "${_ans}"
}

prompt_yes_no() {
  _msg=$1
  _default=$2
  _ans=$(prompt_line "${_msg}" "${_default}")
  case ${_ans} in
    y|Y|yes|YES|Yes) return 0 ;;
    n|N|no|NO|No) return 1 ;;
    *)
      case ${_default} in
        y|Y|yes|YES|Yes) return 0 ;;
        *) return 1 ;;
      esac
      ;;
  esac
}

detect_http_tool() {
  if have_cmd curl; then
    HTTP_TOOL=curl
  elif have_cmd wget; then
    HTTP_TOOL=wget
  else
    die "need curl or wget to download encollab releases"
  fi
}

http_get() {
  _url=$1
  if [ "${HTTP_TOOL}" = curl ]; then
    curl -fsSL -A "${USER_AGENT}" -H "Accept: application/vnd.github+json" "${_url}"
  else
    wget -qO- --header="User-Agent: ${USER_AGENT}" --header="Accept: application/vnd.github+json" "${_url}"
  fi
}

http_get_file() {
  _url=$1
  _dest=$2
  if [ "${HTTP_TOOL}" = curl ]; then
    curl -fsSL -A "${USER_AGENT}" -o "${_dest}" "${_url}"
  else
    wget -qO "${_dest}" --header="User-Agent: ${USER_AGENT}" "${_url}"
  fi
}

is_stable_tag() {
  _t=$1
  case ${_t} in
    v*) ;;
    *) return 1 ;;
  esac
  _r=${_t#v}
  case ${_r} in
    ''|*[!0-9.]*) return 1 ;;
  esac
  case ${_r} in
    .*|*.|*..*) return 1 ;;
  esac
  _dots=$(printf '%s' "${_r}" | awk -F. '{print NF-1}')
  case ${_dots} in
    1|2) return 0 ;;
    *) return 1 ;;
  esac
}

normalize_tag() {
  _t=$1
  case ${_t} in
    v*) printf '%s\n' "${_t}" ;;
    *) printf 'v%s\n' "${_t}" ;;
  esac
}

version_key() {
  _t=$1
  _r=${_t#v}
  _maj=${_r%%.*}
  _rest=${_r#*.}
  _min=${_rest%%.*}
  case ${_rest} in
    *.*) _pat=${_rest#*.} ;;
    *) _pat=0 ;;
  esac
  printf '%010d %010d %010d %s\n' "${_maj}" "${_min}" "${_pat}" "${_t}"
}

pick_latest_tag() {
  _keys=""
  while IFS= read -r _cand || [ -n "${_cand}" ]; do
    [ -n "${_cand}" ] || continue
    if is_stable_tag "${_cand}"; then
      _keys="${_keys}$(version_key "${_cand}")
"
    fi
  done
  _best=$(printf '%s' "${_keys}" | awk 'NF {
    key = $1 " " $2 " " $3
    if (best == "" || key > bestkey) {
      bestkey = key
      best = $4
    }
  }
  END { print best }')
  if [ -z "${_best}" ]; then
    return 1
  fi
  printf '%s\n' "${_best}"
}

parse_api_tags() {
  _json_file=$1
  # GitHub release objects list tag_name before draft/prerelease.
  awk '
    {
      data = data $0
    }
    END {
      while (match(data, /"tag_name":[[:space:]]*"[^"]+"/)) {
        raw = substr(data, RSTART, RLENGTH)
        sub(/^"tag_name":[[:space:]]*"/, "", raw)
        sub(/"$/, "", raw)
        tag = raw
        rest = substr(data, RSTART + RLENGTH)
        if (match(rest, /"tag_name":/)) {
          chunk = substr(rest, 1, RSTART - 1)
          data = substr(rest, RSTART)
        } else {
          chunk = rest
          data = ""
        }
        draft = (chunk ~ /"draft":[[:space:]]*true/)
        pre = (chunk ~ /"prerelease":[[:space:]]*true/)
        if (!draft && !pre) {
          print tag
        }
      }
    }
  ' "${_json_file}"
}

parse_html_tags() {
  _html_file=$1
  sed -n 's|.*/releases/tag/\([^"<>[:space:]/?#]*\).*|\1|p' "${_html_file}" | awk 'NF && !seen[$0]++'
}

resolve_tag() {
  if [ -n "${ENCOLLAB_VERSION:-}" ]; then
    TAG=$(normalize_tag "${ENCOLLAB_VERSION}")
    if ! is_stable_tag "${TAG}"; then
      die "ENCOLLAB_VERSION='${ENCOLLAB_VERSION}' is not a stable tag (expected vX.Y or vX.Y.Z)"
    fi
    info "Using pinned release ${TAG}"
    return 0
  fi

  _api_file="${WORKDIR}/releases.json"
  _html_file="${WORKDIR}/releases.html"
  _tags_file="${WORKDIR}/tags.txt"
  : > "${_tags_file}"

  if [ "${ENCOLLAB_FORCE_HTML:-0}" != 1 ]; then
    if http_get "${API_RELEASES}?per_page=100" > "${_api_file}" 2>/dev/null; then
      if grep -q '"tag_name"' "${_api_file}" 2>/dev/null; then
        parse_api_tags "${_api_file}" > "${_tags_file}" || true
      fi
    fi
  fi

  if [ ! -s "${_tags_file}" ]; then
    info "GitHub Releases API unavailable or empty; falling back to the releases HTML page"
    http_get_file "${HTML_RELEASES}" "${_html_file}" || die "failed to fetch ${HTML_RELEASES}"
    parse_html_tags "${_html_file}" > "${_tags_file}" || true
  fi

  TAG=$(pick_latest_tag < "${_tags_file}") || die "no stable vX.Y or vX.Y.Z release found at ${HTML_RELEASES}"
  info "Latest stable release: ${TAG}"
}

is_windows_posix() {
  _os=$(uname -s 2>/dev/null || echo unknown)
  case ${_os} in
    MINGW*|MSYS*|CYGWIN*|Windows_NT) return 0 ;;
    Linux|Darwin) return 1 ;;
  esac
  case ${OS:-} in
    Windows_NT) return 0 ;;
  esac
  return 1
}

find_powershell() {
  if have_cmd powershell.exe; then
    printf '%s\n' powershell.exe
  elif have_cmd pwsh.exe; then
    printf '%s\n' pwsh.exe
  elif have_cmd powershell; then
    printf '%s\n' powershell
  elif have_cmd pwsh; then
    printf '%s\n' pwsh
  else
    return 1
  fi
}

handoff_windows_powershell() {
  info "Windows Git Bash / MSYS / Cygwin detected."
  info "Handing off to the PowerShell installer:"
  info "  irm ${PS1_URL} | iex"
  _ps=$(find_powershell) || die "PowerShell was not found. Open PowerShell and run: irm ${PS1_URL} | iex"
  "${_ps}" -NoProfile -ExecutionPolicy Bypass -Command "irm ${PS1_URL} | iex"
}

darwin_arch() {
  _arch=$(uname -m 2>/dev/null || echo unknown)
  case ${_arch} in
    arm64|aarch64)
      printf '%s\n' aarch64
      ;;
    x86_64|amd64)
      if have_cmd sysctl && [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || echo 0)" = 1 ]; then
        printf '%s\n' aarch64
      else
        printf '%s\n' x86_64
      fi
      ;;
    *)
      printf '%s\n' "${_arch}"
      ;;
  esac
}

detect_platform() {
  PLATFORM=""
  ARCHIVE_SUFFIX=""
  _os=$(uname -s 2>/dev/null || echo unknown)
  case ${_os} in
    Linux)
      PLATFORM=linux
      _arch=$(uname -m 2>/dev/null || echo unknown)
      case ${_arch} in
        x86_64|amd64)
          ARCHIVE_SUFFIX="x86_64-linux-musl.tar.gz"
          ;;
        *)
          die "unsupported architecture '${_arch}'. Official Linux packages are currently published for x86_64-linux-musl only. See ${HTML_RELEASES}"
          ;;
      esac
      ;;
    Darwin)
      PLATFORM=darwin
      _arch=$(darwin_arch)
      case ${_arch} in
        aarch64)
          ARCHIVE_SUFFIX="aarch64-apple-darwin.tar.gz"
          ;;
        *)
          die "unsupported architecture '${_arch}'. Official macOS packages are published for Apple Silicon (aarch64-apple-darwin). See ${HTML_RELEASES}"
          ;;
      esac
      ;;
    *)
      die "unsupported OS '${_os}'. This installer supports Linux x86_64, macOS Apple Silicon, and Windows Git Bash. Download other platforms from ${HTML_RELEASES}"
      ;;
  esac
}

clear_macos_quarantine() {
  _path=$1
  if [ "${PLATFORM}" = darwin ] && have_cmd xattr; then
    xattr -d com.apple.quarantine "${_path}" >/dev/null 2>&1 || true
  fi
}

sha256_file() {
  _f=$1
  if have_cmd sha256sum; then
    sha256sum "${_f}" | awk '{print tolower($1)}'
  elif have_cmd shasum; then
    shasum -a 256 "${_f}" | awk '{print tolower($1)}'
  else
    die "need sha256sum or shasum -a 256 to verify the download"
  fi
}

lookup_checksum() {
  _name=$1
  _sums=$2
  awk -v name="${_name}" '
    {
      fn=$2
      sub(/^\*/, "", fn)
      if (fn == name) {
        print tolower($1)
        exit
      }
    }
  ' "${_sums}"
}

# Read only the envelope already authenticated by the bootstrap verifier.
signed_field() {
  if [ "$PLATFORM" = darwin ] && /usr/bin/plutil -extract payload raw -o - "$WORKDIR/up" > "$WORKDIR/payload.b64" 2>/dev/null; then
    /usr/bin/base64 -D < "$WORKDIR/payload.b64" > "$WORKDIR/payload.json" || return 1
    /usr/bin/plutil -extract "channels.stable.$1.$UPDATE_ARCH.$2" raw -o - "$WORKDIR/payload.json"
  elif have_cmd jq; then
    jq -er --arg product "$1" --arg key "$2" --arg arch "$UPDATE_ARCH" \
      '.payload | @base64d | fromjson | .channels.stable[$product][$arch][$key]' "$WORKDIR/up"
  elif have_cmd python3; then
    python3 -I -c 'import base64,json,sys
payload=json.loads(base64.b64decode(json.load(open(sys.argv[1]))["payload"]))
print(payload["channels"]["stable"][sys.argv[2]][sys.argv[4]][sys.argv[3]])' "$WORKDIR/up" "$1" "$2" "$UPDATE_ARCH"
  else
    die "install jq or python3 to read the signed release manifest"
  fi
}

prepare_release() {
  INSTALL_UPDATER=no
  if [ -n "${ENCOLLAB_VERSION:-}" ]; then
    resolve_tag
    return
  fi
  # Authenticate the verifier before executing it, independently of /up.
  UPDATE_ARCH=${ARCHIVE_SUFFIX%.tar.gz}
  case "$UPDATE_ARCH" in
    x86_64-linux-musl) _pin=dfb7473cacbe13e5ac30861a2e8de99bb92dbf7cb41e02959d308ce2dea6b0e8 ;;
    aarch64-apple-darwin) _pin=3a5ae76b199dec57cfaf1b862cb5560eb9d85a6c5e103c4641917f928d45107a ;;
    *) die "no trusted updater for $UPDATE_ARCH" ;;
  esac
  _bootstrap="https://github.com/encrypted-collaboration/updater/releases/download/v0.1.2/encollab-updater-$UPDATE_ARCH"
  http_get_file https://encollab.cc/up "$WORKDIR/up" || die "signed manifest download failed"
  http_get_file "$_bootstrap" "$WORKDIR/updater" || die "verifier download failed"
  [ "$(sha256_file "$WORKDIR/updater")" = "$_pin" ] || die "verifier checksum mismatch"
  chmod 0700 "$WORKDIR/updater"
  "$WORKDIR/updater" --verify "$WORKDIR/up" >&2 || die "invalid signed manifest"
  TAG=$(signed_field "$COMPONENT" version) || die "missing signed $COMPONENT release"
  is_stable_tag "$TAG" || die "invalid stable version"
  case ${ENCOLLAB_UPDATER:-yes} in
    no|false|0) return 0 ;;
  esac
  _hash=$(signed_field updater sha256) || die "missing signed updater hash"
  if [ "$_hash" != "$_pin" ]; then
    _asset=$(signed_field updater url) || die "missing signed updater URL"
    http_get_file "$_asset" "$WORKDIR/updater" || die "updater download failed"
    [ "$(sha256_file "$WORKDIR/updater")" = "$_hash" ] || die "updater checksum mismatch"
  fi
  INSTALL_UPDATER=yes
}

download_and_verify() {
  ARCHIVE_NAME="encollab-${COMPONENT}-${TAG}-${ARCHIVE_SUFFIX}"
  _archive_url="${DOWNLOAD_BASE}/${TAG}/${ARCHIVE_NAME}"
  _sums_url="${DOWNLOAD_BASE}/${TAG}/${SUMS_NAME}"
  _archive_path="${WORKDIR}/${ARCHIVE_NAME}"
  _sums_path="${WORKDIR}/${SUMS_NAME}"

  if [ -f "$WORKDIR/up" ]; then
    _archive_url=$(signed_field "$COMPONENT" url) || die "missing signed archive URL"
    _expected=$(signed_field "$COMPONENT" sha256) || die "missing signed archive hash"
  else
    info "Downloading ${SUMS_NAME}"
    http_get_file "${_sums_url}" "${_sums_path}" || die "failed to download ${_sums_url}"

    _expected=$(lookup_checksum "${ARCHIVE_NAME}" "${_sums_path}")
    if [ -z "${_expected}" ]; then
      if [ "${PLATFORM}" = darwin ]; then
        die "macOS archive ${ARCHIVE_NAME} is not in release ${TAG} yet. Apple Silicon packages are published as encollab-${COMPONENT}-<tag>-aarch64-apple-darwin.tar.gz after a tagged release that includes them. See ${HTML_RELEASES}"
      fi
      die "checksum for ${ARCHIVE_NAME} not found in ${SUMS_NAME}"
    fi
  fi

  info "Downloading ${ARCHIVE_NAME}"
  if ! http_get_file "${_archive_url}" "${_archive_path}"; then
    if [ "${PLATFORM}" = darwin ]; then
      die "macOS archive ${ARCHIVE_NAME} is not in release ${TAG} yet. Apple Silicon packages are published as encollab-${COMPONENT}-<tag>-aarch64-apple-darwin.tar.gz after a tagged release that includes them. See ${HTML_RELEASES}"
    fi
    die "failed to download ${_archive_url}"
  fi

  _actual=$(sha256_file "${_archive_path}")
  if [ "${_actual}" != "${_expected}" ]; then
    die "SHA-256 mismatch for ${ARCHIVE_NAME}: expected ${_expected}, got ${_actual}"
  fi
  info "SHA-256 verified: ${_actual}"

  EXTRACT_DIR="${WORKDIR}/extract"
  mkdir -p "${EXTRACT_DIR}"
  tar -xzf "${_archive_path}" -C "${EXTRACT_DIR}" || die "failed to extract ${ARCHIVE_NAME}"
  if [ -f "${EXTRACT_DIR}/${BIN_NAME}" ]; then
    BIN_SRC="${EXTRACT_DIR}/${BIN_NAME}"
  else
    die "archive ${ARCHIVE_NAME} did not contain ${BIN_NAME}"
  fi
  chmod 0755 "${BIN_SRC}"
  clear_macos_quarantine "${BIN_SRC}"
}

as_root() {
  if [ "$(id -u)" -eq 0 ]; then
    "$@"
  elif have_cmd sudo; then
    sudo "$@"
  elif have_cmd doas; then
    doas "$@"
  else
    die "root privileges required (sudo or doas not found)"
  fi
}

have_root_helper() {
  if [ "$(id -u)" -eq 0 ]; then
    return 0
  fi
  if have_cmd sudo || have_cmd doas; then
    return 0
  fi
  return 1
}

system_systemd_available() {
  have_cmd systemctl || return 1
  [ -d /run/systemd/system ]
}

ensure_user_prefix() {
  if [ -z "${USER_PREFIX}" ]; then
    USER_PREFIX="${HOME}/.local"
  fi
}

install_user_mode() {
  ensure_user_prefix
  _bindir="${USER_PREFIX}/bin"
  if [ "${PLATFORM}" = darwin ]; then
    _datadir="${HOME}/Library/Application Support/encollab-server"
  else
    _datadir="${HOME}/.local/share/encollab/server"
  fi
  mkdir -p "${_bindir}" "${_datadir}"
  if [ "$INSTALL_UPDATER" = yes ]; then
    install -m 0755 "$WORKDIR/updater" "$_bindir/encollab-updater"
  fi
  cp "${BIN_SRC}" "${_bindir}/${BIN_NAME}"
  chmod 0755 "${_bindir}/${BIN_NAME}"
  clear_macos_quarantine "${_bindir}/${BIN_NAME}"
  info ""
  info "Installed ${BIN_NAME} ${TAG} to ${_bindir}/${BIN_NAME}"
  case ":${PATH}:" in
    *:"${_bindir}":*) ;;
    *)
      info "Add ${_bindir} to PATH, for example:"
      info "  export PATH=\"${_bindir}:\$PATH\""
      ;;
  esac
  info ""
  info "Run the server as this user:"
  info "  ${_bindir}/${BIN_NAME} serve \\"
  info "    --data-dir \"${_datadir}\" \\"
  info "    --bind ${BIND_ADDR} \\"
  info "    --dns-names ${DNS_NAMES}"
  info ""
  info "Then create the Owner invite:"
  info "  ${_bindir}/${BIN_NAME} admin --data-dir \"${_datadir}\" invite-create --role owner --uses 1"
  info ""
  info "The default bind [::]:8443 listens on IPv4 and IPv6. Open TCP and UDP ${BIND_ADDR##*:} (or 443)."
  info "TCP carries HTTP/2; UDP carries QUIC/HTTP/3. Do not terminate TLS at a reverse proxy in front of encollab-server."
}

write_unit_file() {
  _unit_dst=$1
  _port=${BIND_ADDR##*:}
  _caps=""
  case ${_port} in
    ''|*[!0-9]*) ;;
    *)
      if [ "${_port}" -lt 1024 ]; then
        _caps="CapabilityBoundingSet=CAP_NET_BIND_SERVICE
AmbientCapabilities=CAP_NET_BIND_SERVICE"
      else
        _caps="CapabilityBoundingSet="
      fi
      ;;
  esac
  if [ -z "${_caps}" ]; then
    _caps="CapabilityBoundingSet="
  fi

  _tmp_unit="${WORKDIR}/encollab-server.service"
  if [ -f "${EXTRACT_DIR}/encollab-server.service" ]; then
    # Rewrite bind/dns from the packaged unit so upgrades stay aligned with upstream.
    awk -v bind="${BIND_ADDR}" -v dns="${DNS_NAMES}" -v caps="${_caps}" '
      {
        gsub(/--bind 0\.0\.0\.0:8443/, "--bind " bind)
        gsub(/--bind \[::\]:8443/, "--bind " bind)
        gsub(/--dns-names localhost,127\.0\.0\.1/, "--dns-names " dns)
        if ($0 ~ /^CapabilityBoundingSet=/ && caps ~ /CAP_NET_BIND_SERVICE/) {
          print "CapabilityBoundingSet=CAP_NET_BIND_SERVICE"
          print "AmbientCapabilities=CAP_NET_BIND_SERVICE"
          next
        }
        print
      }
    ' "${EXTRACT_DIR}/encollab-server.service" > "${_tmp_unit}"
  else
    cat > "${_tmp_unit}" <<EOF
[Unit]
Description=encollab Zero-Knowledge E2EE Server
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=encollab
Group=encollab
ExecStart=/usr/local/bin/encollab-server serve \\
  --data-dir /var/lib/encollab \\
  --bind ${BIND_ADDR} \\
  --dns-names ${DNS_NAMES}
Restart=on-failure
RestartSec=3

# Hardening
StateDirectory=encollab
StateDirectoryMode=0700
NoNewPrivileges=true
PrivateTmp=true
ProtectSystem=strict
ProtectHome=true
ProtectKernelTunables=true
ProtectKernelModules=true
ProtectControlGroups=true
RestrictSUIDSGID=true
LockPersonality=true
${_caps}

[Install]
WantedBy=multi-user.target
EOF
  fi
  as_root cp "${_tmp_unit}" "${_unit_dst}"
  as_root chmod 0644 "${_unit_dst}"
}

install_system_mode() {
  _bin_dst="/usr/local/bin/${BIN_NAME}"
  _unit_dst="/etc/systemd/system/encollab-server.service"
  _data_dir="/var/lib/encollab"
  _svc_user="encollab"

  if can_prompt && [ -z "${ENCOLLAB_DNS_NAMES:-}" ]; then
    DNS_NAMES=$(prompt_line "Server DNS names (comma-separated) [${DNS_NAMES}]: " "${DNS_NAMES}")
  fi
  if can_prompt && [ -z "${ENCOLLAB_BIND:-}" ]; then
    BIND_ADDR=$(prompt_line "Bind address [${BIND_ADDR}]: " "${BIND_ADDR}")
  fi

  info "Installing ${BIN_NAME} ${TAG} system-wide (root privileges required)"

  if system_systemd_available && [ -f "${EXTRACT_DIR}/install-server.sh" ]; then
    if [ "${OVERWRITE_UNIT}" = 1 ]; then
      as_root sh "${EXTRACT_DIR}/install-server.sh" \
        --dns-names "${DNS_NAMES}" --bind "${BIND_ADDR}" --overwrite-unit
    else
      as_root sh "${EXTRACT_DIR}/install-server.sh" \
        --dns-names "${DNS_NAMES}" --bind "${BIND_ADDR}"
    fi
    return 0
  fi

  if system_systemd_available && systemctl is-active --quiet encollab-server 2>/dev/null; then
    as_root systemctl stop encollab-server
  fi

  if ! id "${_svc_user}" >/dev/null 2>&1; then
    _nologin=$(command -v nologin || echo /usr/sbin/nologin)
    as_root useradd --system --home "${_data_dir}" --shell "${_nologin}" "${_svc_user}"
  fi

  as_root mkdir -p /usr/local/bin
  as_root cp "${BIN_SRC}" "${_bin_dst}"
  as_root chmod 0755 "${_bin_dst}"
  as_root mkdir -p "${_data_dir}"
  as_root chown "${_svc_user}:${_svc_user}" "${_data_dir}"
  as_root chmod 0700 "${_data_dir}"

  if [ -d /etc/systemd/system ]; then
    if [ ! -f "${_unit_dst}" ] || [ "${OVERWRITE_UNIT}" = 1 ]; then
      write_unit_file "${_unit_dst}"
    else
      info "Keeping existing ${_unit_dst} (set ENCOLLAB_OVERWRITE_UNIT=1 to replace)."
    fi
  fi

  if system_systemd_available; then
    as_root systemctl daemon-reload
    as_root systemctl enable --now encollab-server
    info ""
    info "encollab-server installed and running."
    info "  Service status: sudo systemctl status encollab-server"
    info "  Follow logs:    sudo journalctl -u encollab-server -f"
  else
    info ""
    info "systemd is not running in this environment. Binary installed to ${_bin_dst}."
    info "Start it with:"
    info "  sudo -u ${_svc_user} ${_bin_dst} serve --data-dir ${_data_dir} --bind ${BIND_ADDR} --dns-names ${DNS_NAMES}"
  fi

  info ""
  info "Create the initial Owner invite (run as '${_svc_user}' to keep data permissions intact):"
  info "  sudo -u ${_svc_user} ${_bin_dst} admin --data-dir ${_data_dir} invite-create --role owner --uses 1"
  info "The default bind [::]:8443 listens on IPv4 and IPv6. Open TCP and UDP ${BIND_ADDR##*:} (or 443)."
  info "TCP carries HTTP/2; UDP carries QUIC/HTTP/3. Do not terminate TLS at a reverse proxy in front of encollab-server."
}

choose_install_mode() {
  if [ "${PLATFORM}" = darwin ]; then
    if [ -n "${ENCOLLAB_SYSTEM_INSTALL:-}" ]; then
      case ${ENCOLLAB_SYSTEM_INSTALL} in
        y|Y|yes|YES|Yes|1|true|TRUE)
          info "systemd system install is Linux-only. Installing encollab-server for the current macOS user."
          ;;
      esac
    fi
    SYSTEM_INSTALL=0
    return 0
  fi

  _want=""
  if [ -n "${ENCOLLAB_SYSTEM_INSTALL:-}" ]; then
    _want=${ENCOLLAB_SYSTEM_INSTALL}
  elif can_prompt; then
    if prompt_yes_no "Install encollab-server as a system service with root privileges? [y/N] " "n"; then
      _want=yes
    else
      _want=no
    fi
  else
    info "No TTY attached; installing encollab-server for the current user."
    info "Re-run with ENCOLLAB_SYSTEM_INSTALL=yes to install the systemd service."
    _want=no
  fi

  case ${_want} in
    y|Y|yes|YES|Yes|1|true|TRUE)
      if have_root_helper; then
        SYSTEM_INSTALL=1
      else
        info "Root privileges are not available (need to be root, or have sudo/doas)."
        info "Falling back to a user install."
        SYSTEM_INSTALL=0
      fi
      ;;
    *)
      SYSTEM_INSTALL=0
      ;;
  esac
}

usage() {
  cat <<EOF
encollab-server installer

Usage:
  curl -fsSL https://encollab.cc/s | sh
  wget -qO- https://encollab.cc/s | sh

Linux x86_64 and macOS Apple Silicon use this script.
Windows Git Bash hands off to: irm https://encollab.cc/s.ps1 | iex

Environment:
  ENCOLLAB_UPDATER         Set to no to skip updater installation
  ENCOLLAB_VERSION         Pin a stable release tag (vX.Y or vX.Y.Z)
  ENCOLLAB_SYSTEM_INSTALL  yes/no
  ENCOLLAB_DNS_NAMES       default localhost,127.0.0.1
  ENCOLLAB_BIND            default [::]:8443 (IPv4 and IPv6)
  ENCOLLAB_OVERWRITE_UNIT  1 to replace an existing systemd unit
EOF
}

install_updates() {
  [ "$INSTALL_UPDATER" = yes ] || return 0
  _base="/var/lib/encollab-server-update"
  _units="/etc/systemd/system"
  _name="encollab-server-update"
  _file="$WORKDIR/updater"
  as_root install -d -m 0755 "$_base" "$_units"
  as_root install -m 0755 "$_file" "$_base/updater"
  if ! as_root test -e "$_base/config.toml"; then
    as_root "$_base/updater" init "$_base/config.toml" server "/usr/local/bin/encollab-server"
  fi
  cat > "$WORKDIR/update.service" <<'UNIT'
[Unit]
Description=Update Encollab server
After=network-online.target

[Service]
Type=oneshot
TimeoutStartSec=45min
ExecStart="/var/lib/encollab-server-update/updater" "/var/lib/encollab-server-update/config.toml"
UNIT
  cat > "$WORKDIR/update.timer" <<'UNIT'
[Unit]
Description=Daily Encollab server updates

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
  for _ext in service timer; do
    as_root install -m 0644 "$WORKDIR/update.$_ext" "$_units/$_name.$_ext"
  done
  as_root systemctl daemon-reload
  as_root systemctl enable --now "$_name.timer"
}

main() {
  case ${1:-} in
    -h|--help)
      usage
      exit 0
      ;;
  esac

  if is_windows_posix; then
    handoff_windows_powershell
    exit 0
  fi

  trap cleanup EXIT
  WORKDIR=$(mktemp -d) || die "cannot create private installer directory"

  detect_http_tool
  detect_platform
  prepare_release
  download_and_verify
  choose_install_mode
  if [ "${SYSTEM_INSTALL}" -eq 1 ]; then
    install_system_mode
    if system_systemd_available; then
      install_updates
    elif [ "$INSTALL_UPDATER" = yes ]; then
      as_root install -m 0755 "$WORKDIR/updater" /usr/local/bin/encollab-updater
    fi
  else
    install_user_mode
  fi
}

main "$@"
