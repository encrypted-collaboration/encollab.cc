#!/bin/sh
# encollab-client installer
#   curl -fsSL https://encollab.cc/c | sh
#   wget -qO- https://encollab.cc/c | sh
#
# Linux x86_64 and macOS Apple Silicon use this POSIX script.
# Windows Git Bash / MSYS / Cygwin hands off to the PowerShell installer.
#
# Environment:
#   ENCOLLAB_UPDATER     Set to no to skip updater installation
#   ENCOLLAB_VERSION     Pin a stable tag (vX.Y or vX.Y.Z)
#   ENCOLLAB_PERSIST     systemd | launchd | crontab | rc | none
#   ENCOLLAB_SERVER_URL  Optional --server-url for persistent serve
#   ENCOLLAB_PREFIX      Install prefix (default: $HOME/.local)

set -eu

REPO="encrypted-collaboration/encollab"
API_RELEASES="https://api.github.com/repos/${REPO}/releases"
HTML_RELEASES="https://github.com/${REPO}/releases"
DOWNLOAD_BASE="https://github.com/${REPO}/releases/download"
USER_AGENT="encollab-install/1.0"
COMPONENT="client"
BIN_NAME="encollab-client"
SUMS_NAME="SHA256SUMS-client.txt"
PS1_URL="https://encollab.cc/c.ps1"
ARCHIVE_SUFFIX=""
PLATFORM=""

WORKDIR=""
HTTP_TOOL=""
TAG=""
ARCHIVE_NAME=""
BIN_SRC=""
EXTRACT_DIR=""
PREFIX=""
BIN_DST=""
DATA_DIR=""
SERVER_URL="${ENCOLLAB_SERVER_URL:-}"
PERSIST=""
RC_BEGIN="# >>> encollab-client >>>"
RC_END="# <<< encollab-client <<<"
PATH_BEGIN="# >>> encollab PATH >>>"
PATH_END="# <<< encollab PATH <<<"
CRON_MARK="# encollab-client"

cleanup() {
  if [ -n "${WORKDIR}" ] && [ -d "${WORKDIR}" ]; then
    rm -rf "${WORKDIR}"
  fi
}

die() {
  printf 'encollab-client install: %s\n' "$*" >&2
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

serve_args() {
  printf '%s serve --data-dir "%s" --bind 127.0.0.1:8080' "${BIN_DST}" "${DATA_DIR}"
  if [ -n "${SERVER_URL}" ]; then
    printf ' --server-url %s' "${SERVER_URL}"
  fi
}

client_running() {
  _pidfile="${DATA_DIR}/encollab-client.pid"
  if [ -f "${_pidfile}" ]; then
    _pid=$(cat "${_pidfile}" 2>/dev/null || true)
    if [ -n "${_pid}" ] && kill -0 "${_pid}" 2>/dev/null; then
      return 0
    fi
  fi
  if have_cmd pgrep; then
    if pgrep -u "$(id -u)" -f "${BIN_DST} serve" >/dev/null 2>&1; then
      return 0
    fi
  fi
  return 1
}

stop_client_if_running() {
  _pidfile="${DATA_DIR}/encollab-client.pid"
  if [ -f "${_pidfile}" ]; then
    _pid=$(cat "${_pidfile}" 2>/dev/null || true)
    if [ -n "${_pid}" ] && kill -0 "${_pid}" 2>/dev/null; then
      kill "${_pid}" 2>/dev/null || true
      sleep 1
    fi
    rm -f "${_pidfile}"
  fi
}

start_client_bg() {
  mkdir -p "${DATA_DIR}"
  if client_running; then
    info "encollab-client is already running"
    return 0
  fi
  _log="${DATA_DIR}/encollab-client.log"
  # shellcheck disable=SC2086
  if [ -n "${SERVER_URL}" ]; then
    nohup "${BIN_DST}" serve --data-dir "${DATA_DIR}" --bind 127.0.0.1:8080 --server-url "${SERVER_URL}" \
      >>"${_log}" 2>&1 &
  else
    nohup "${BIN_DST}" serve --data-dir "${DATA_DIR}" --bind 127.0.0.1:8080 \
      >>"${_log}" 2>&1 &
  fi
  printf '%s\n' "$!" > "${DATA_DIR}/encollab-client.pid"
  info "Started encollab-client in the background (Web UI: http://127.0.0.1:8080)"
}

replace_marked_block() {
  _file=$1
  _begin=$2
  _end=$3
  _block_file=$4
  _tmp="${WORKDIR}/rc.tmp"
  _dir=$(dirname "${_file}")
  mkdir -p "${_dir}"
  if [ -f "${_file}" ]; then
    awk -v begin="${_begin}" -v end="${_end}" '
      $0 == begin { skip=1; next }
      $0 == end { skip=0; next }
      skip != 1 { print }
    ' "${_file}" > "${_tmp}"
  else
    : > "${_tmp}"
  fi
  # Keep a trailing newline before the managed block.
  if [ -s "${_tmp}" ]; then
    printf '\n' >> "${_tmp}"
  fi
  cat "${_block_file}" >> "${_tmp}"
  mv "${_tmp}" "${_file}"
}

ensure_path_block() {
  _bindir=$(dirname "${BIN_DST}")
  case ":${PATH}:" in
    *:"${_bindir}":*) return 0 ;;
  esac

  _block="${WORKDIR}/path.block"
  cat > "${_block}" <<EOF
${PATH_BEGIN}
case ":\${PATH}:" in
  *:"${_bindir}":*) ;;
  *) export PATH="${_bindir}:\${PATH}" ;;
esac
${PATH_END}
EOF

  _updated=0
  for _rc in "${HOME}/.bashrc" "${HOME}/.zshrc" "${HOME}/.profile"; do
    if [ -f "${_rc}" ] || [ "${_rc}" = "${HOME}/.profile" ]; then
      replace_marked_block "${_rc}" "${PATH_BEGIN}" "${PATH_END}" "${_block}"
      _updated=1
    fi
  done
  case ${SHELL:-} in
    */zsh)
      if [ ! -f "${HOME}/.zshrc" ]; then
        replace_marked_block "${HOME}/.zshrc" "${PATH_BEGIN}" "${PATH_END}" "${_block}"
        _updated=1
      fi
      ;;
    */bash)
      if [ ! -f "${HOME}/.bashrc" ]; then
        replace_marked_block "${HOME}/.bashrc" "${PATH_BEGIN}" "${PATH_END}" "${_block}"
        _updated=1
      fi
      ;;
  esac
  if [ "${_updated}" -eq 1 ]; then
    info "Added ${_bindir} to PATH in your shell startup files"
  fi
}

install_binary() {
  PREFIX=${ENCOLLAB_PREFIX:-"${HOME}/.local"}
  BIN_DST="${PREFIX}/bin/${BIN_NAME}"
  if [ "${PLATFORM}" = darwin ]; then
    DATA_DIR="${HOME}/Library/Application Support/encollab"
  else
    DATA_DIR="${HOME}/.local/share/encollab"
  fi
  mkdir -p "${PREFIX}/bin" "${DATA_DIR}"

  if [ "$PLATFORM" = darwin ]; then
    for _job in cc.encollab.client-update cc.encollab.client; do
      _file="$HOME/Library/LaunchAgents/$_job.plist"
      if [ -f "$_file" ]; then
        grep -Fq 'Managed by encollab.cc/c' "$_file" || die "existing custom LaunchAgent at $_file"
        _target="gui/$(id -u)/$_job"
        if launchctl print "$_target" >/dev/null 2>&1; then
          launchctl bootout "$_target" || die "cannot unload $_job"
        fi
        mv "$_file" "$WORKDIR/$_job.plist"
      fi
    done
  fi
  if client_running; then
    info "Stopping running encollab-client before upgrade"
    if have_cmd systemctl && systemctl --user is-active --quiet encollab-client.service 2>/dev/null; then
      systemctl --user stop encollab-client.service || true
    fi
    stop_client_if_running
  fi

  cp "${BIN_SRC}" "${BIN_DST}"
  chmod 0755 "${BIN_DST}"
  clear_macos_quarantine "${BIN_DST}"
  info "Installed ${BIN_NAME} ${TAG} to ${BIN_DST}"
  ensure_path_block
}

user_systemd_available() {
  have_cmd systemctl || return 1
  systemctl --user show-environment >/dev/null 2>&1
}

write_user_unit() {
  _unit_dir="${HOME}/.config/systemd/user"
  _unit="${_unit_dir}/encollab-client.service"
  mkdir -p "${_unit_dir}"
  _exec="${BIN_DST} serve --data-dir \"${DATA_DIR}\" --bind 127.0.0.1:8080"
  if [ -n "${SERVER_URL}" ]; then
    _exec="${_exec} --server-url ${SERVER_URL}"
  fi
  cat > "${_unit}" <<EOF
[Unit]
Description=encollab local E2EE client
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
ExecStart=${_exec}
Restart=on-failure
RestartSec=3

[Install]
WantedBy=default.target
EOF
  info "Wrote ${_unit}"
}

setup_systemd() {
  write_user_unit
  if user_systemd_available; then
    systemctl --user daemon-reload
    systemctl --user enable --now encollab-client.service
    install_updates
    info "Enabled and started user service encollab-client.service"
    info "Status: systemctl --user status encollab-client.service"
    if have_cmd loginctl; then
      loginctl enable-linger "$(id -un)" >/dev/null 2>&1 || \
        info "Note: run 'loginctl enable-linger $(id -un)' so the user service starts at boot without a login session."
    fi
  else
    info "systemd --user is not available in this session."
    info "The unit was installed at ~/.config/systemd/user/encollab-client.service"
    info "On a systemd user session: systemctl --user enable --now encollab-client.service"
    start_client_bg
  fi
}

setup_crontab() {
  if ! have_cmd crontab; then
    die "crontab is not installed; choose another persistence method"
  fi
  _line="@reboot \"${BIN_DST}\" serve --data-dir \"${DATA_DIR}\" --bind 127.0.0.1:8080"
  if [ -n "${SERVER_URL}" ]; then
    _line="${_line} --server-url ${SERVER_URL}"
  fi
  _line="${_line} ${CRON_MARK}"
  _tmp="${WORKDIR}/crontab"
  crontab -l 2>/dev/null | grep -v "${CRON_MARK}" > "${_tmp}" || true
  printf '%s\n' "${_line}" >> "${_tmp}"
  crontab "${_tmp}"
  info "Installed idempotent @reboot crontab entry"
  start_client_bg
}

setup_rc() {
  _block="${WORKDIR}/client.block"
  _server_line=""
  if [ -n "${SERVER_URL}" ]; then
    _server_line=" --server-url \"${SERVER_URL}\""
  fi
  cat > "${_block}" <<EOF
${RC_BEGIN}
if [ -x "${BIN_DST}" ]; then
  _encollab_pidfile="${DATA_DIR}/encollab-client.pid"
  _encollab_running=0
  if [ -f "\${_encollab_pidfile}" ]; then
    _encollab_pid=\$(cat "\${_encollab_pidfile}" 2>/dev/null || true)
    if [ -n "\${_encollab_pid}" ] && kill -0 "\${_encollab_pid}" 2>/dev/null; then
      _encollab_running=1
    fi
  fi
  if [ "\${_encollab_running}" -eq 0 ]; then
    mkdir -p "${DATA_DIR}"
    nohup "${BIN_DST}" serve --data-dir "${DATA_DIR}" --bind 127.0.0.1:8080${_server_line} \\
      >>"${DATA_DIR}/encollab-client.log" 2>&1 &
    printf '%s\\n' "\$!" > "\${_encollab_pidfile}"
  fi
  unset _encollab_pidfile _encollab_running _encollab_pid
fi
${RC_END}
EOF

  for _rc in "${HOME}/.bashrc" "${HOME}/.zshrc" "${HOME}/.profile"; do
    if [ -f "${_rc}" ] || [ "${_rc}" = "${HOME}/.profile" ]; then
      replace_marked_block "${_rc}" "${RC_BEGIN}" "${RC_END}" "${_block}"
    fi
  done
  case ${SHELL:-} in
    */zsh)
      replace_marked_block "${HOME}/.zshrc" "${RC_BEGIN}" "${RC_END}" "${_block}"
      ;;
    */bash)
      replace_marked_block "${HOME}/.bashrc" "${RC_BEGIN}" "${RC_END}" "${_block}"
      ;;
  esac
  info "Installed idempotent shell RC block to start encollab-client"
  start_client_bg
}

choose_persist() {
  if [ -n "${ENCOLLAB_PERSIST:-}" ]; then
    PERSIST=${ENCOLLAB_PERSIST}
    if [ "${PLATFORM}" = darwin ]; then
      case ${PERSIST} in
        systemd)
          die "ENCOLLAB_PERSIST=systemd is Linux-only. On macOS use launchd, crontab, rc, or none"
          ;;
      esac
    fi
    return 0
  fi
  if ! can_prompt; then
    info "No TTY attached; installing the client binary only."
    if [ "${PLATFORM}" = darwin ]; then
      info "Re-run with ENCOLLAB_PERSIST=launchd|crontab|rc|none to configure persistence."
    else
      info "Re-run with ENCOLLAB_PERSIST=systemd|crontab|rc|none to configure persistence."
    fi
    PERSIST=none
    return 0
  fi

  info ""
  info "How should encollab-client stay running?"
  if [ "${PLATFORM}" = darwin ]; then
    info "  1) User crontab (@reboot)"
    info "  2) Shell RC script (~/.bashrc / ~/.zshrc / ~/.profile)"
    info "  3) None / manual (install binary only)"
    info "  4) LaunchAgent at login (daily updates unless disabled)"
    _choice=$(prompt_line "Choose [1-4] (default 4): " "4")
    case ${_choice} in
      4|launchd) PERSIST=launchd ;;
      1|crontab|cron) PERSIST="crontab" ;;
      2|rc|shell) PERSIST=rc ;;
      3|none|manual|"") PERSIST=none ;;
      *)
        info "Unrecognized choice '${_choice}'; installing binary only."
        PERSIST=none
        ;;
    esac
    return 0
  fi

  info "  1) User systemd service (~/.config/systemd/user/encollab-client.service)"
  info "  2) User crontab (@reboot)"
  info "  3) Shell RC script (~/.bashrc / ~/.zshrc / ~/.profile)"
  info "  4) None / manual (install binary only)"
  _default=4
  if user_systemd_available; then
    _default=1
  fi
  _choice=$(prompt_line "Choose [1-4] (default ${_default}): " "${_default}")
  case ${_choice} in
    1|systemd) PERSIST=systemd ;;
    2|crontab|cron) PERSIST="crontab" ;;
    3|rc|shell) PERSIST=rc ;;
    4|none|manual|"") PERSIST=none ;;
    *)
      info "Unrecognized choice '${_choice}'; installing binary only."
      PERSIST=none
      ;;
  esac
}

maybe_ask_server_url() {
  if [ "${PERSIST}" = none ]; then
    return 0
  fi
  if [ -n "${SERVER_URL}" ]; then
    return 0
  fi
  if can_prompt; then
    SERVER_URL=$(prompt_line "Default server URL (optional, e.g. https://your.server.example:8443): " "")
  fi
}

# Write each argument as a separate plist string, including paths with spaces.
load_agent() {
  _label=$1
  _policy=$2
  shift 2
  _agents="$HOME/Library/LaunchAgents"
  _plist="$_agents/$_label.plist"
  mkdir -p "$_agents"
  {
    printf '%s\n' '<?xml version="1.0" encoding="UTF-8"?>' '<!-- Managed by encollab.cc/c -->' '<plist version="1.0"><dict>'
    printf '<key>Label</key><string>%s</string>\n' "$_label"
    printf '%s\n' "$_policy" '<key>ProgramArguments</key><array>'
    for _arg do
      printf '<string>'
      printf '%s\n' "$_arg" | sed 's/&/\&amp;/g; s/</\&lt;/g; s/>/\&gt;/g' | tr -d '\n'
      printf '</string>\n'
    done
    printf '%s\n' '</array></dict></plist>'
  } > "$WORKDIR/agent.plist"
  plutil -lint "$WORKDIR/agent.plist" >/dev/null || die "invalid $_label plist"
  install -m 0600 "$WORKDIR/agent.plist" "$_plist"
  launchctl bootstrap "gui/$(id -u)" "$_plist" || die "cannot load $_label in this login session"
}

setup_launchd() {
  [ "$PLATFORM" = darwin ] || die "launchd requires macOS"
  set -- "$BIN_DST" serve --data-dir "$DATA_DIR" --bind 127.0.0.1:8080
  if [ -n "$SERVER_URL" ]; then set -- "$@" --server-url "$SERVER_URL"; fi
  load_agent cc.encollab.client '<key>RunAtLoad</key><true/>' "$@"
  if [ "$INSTALL_UPDATER" = yes ]; then
    _base="$HOME/Library/Application Support/encollab-client-update"
    mkdir -p "$_base"
    install -m 0755 "$WORKDIR/updater" "$_base/updater"
    if [ ! -f "$_base/config.toml" ]; then
      "$_base/updater" init "$_base/config.toml" client "$BIN_DST"
    fi
    load_agent cc.encollab.client-update '<key>StartInterval</key><integer>86400</integer>' "$_base/updater" "$_base/config.toml"
    info "Enabled daily client updates with launchd."
  fi
}

apply_persist() {
  if [ "${PLATFORM}" = darwin ] && [ "${PERSIST}" = systemd ]; then
    die "ENCOLLAB_PERSIST=systemd is Linux-only. On macOS use launchd, crontab, rc, or none"
  fi
  case ${PERSIST} in
    launchd) setup_launchd ;;
    systemd) setup_systemd ;;
    crontab|cron) setup_crontab ;;
    rc|shell) setup_rc ;;
    none|manual|"")
      info ""
      info "Run the client with:"
      info "  $(serve_args)"
      info "Then open http://127.0.0.1:8080"
      ;;
    *)
      die "unknown ENCOLLAB_PERSIST='${PERSIST}' (use systemd, launchd, crontab, rc, or none)"
      ;;
  esac
}

usage() {
  cat <<EOF
encollab-client installer

Usage:
  curl -fsSL https://encollab.cc/c | sh
  wget -qO- https://encollab.cc/c | sh

Linux x86_64 and macOS Apple Silicon use this script.
Windows Git Bash hands off to: irm https://encollab.cc/c.ps1 | iex

Environment:
  ENCOLLAB_UPDATER     Set to no to skip updater installation
  ENCOLLAB_VERSION     Pin a stable release tag (vX.Y or vX.Y.Z)
  ENCOLLAB_PERSIST     systemd | launchd | crontab | rc | none
  ENCOLLAB_SERVER_URL  Optional default server URL
  ENCOLLAB_PREFIX      Install prefix (default: \$HOME/.local)
EOF
}

install_updates() {
  [ "$INSTALL_UPDATER" = yes ] || return 0
  _base="$HOME/.local/share/encollab-client-update"
  _units="$HOME/.config/systemd/user"
  _name="encollab-client-update"
  _file="$WORKDIR/updater"
  install -d -m 0755 "$_base" "$_units"
  install -m 0755 "$_file" "$_base/updater"
  if ! test -e "$_base/config.toml"; then
    "$_base/updater" init "$_base/config.toml" client "$BIN_DST"
  fi
  cat > "$WORKDIR/update.service" <<'UNIT'
[Unit]
Description=Update Encollab client
After=network-online.target

[Service]
Type=oneshot
TimeoutStartSec=45min
ExecStart="%h/.local/share/encollab-client-update/updater" "%h/.local/share/encollab-client-update/config.toml"
UNIT
  cat > "$WORKDIR/update.timer" <<'UNIT'
[Unit]
Description=Daily Encollab client updates

[Timer]
OnCalendar=daily
RandomizedDelaySec=1h
Persistent=true

[Install]
WantedBy=timers.target
UNIT
  for _ext in service timer; do
    install -m 0644 "$WORKDIR/update.$_ext" "$_units/$_name.$_ext"
  done
  systemctl --user daemon-reload
  systemctl --user enable --now "$_name.timer"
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
  install_binary
  choose_persist
  maybe_ask_server_url
  apply_persist
  if [ "$INSTALL_UPDATER" = yes ] && [ "$PERSIST" != launchd ] && { [ "$PERSIST" != systemd ] || ! user_systemd_available; }; then
    install -m 0755 "$WORKDIR/updater" "$PREFIX/bin/encollab-updater"
  fi

  info ""
  info "Open http://127.0.0.1:8080 to register or unlock."
  info "Git hosting needs the host 'git' command on PATH."
}

main "$@"
