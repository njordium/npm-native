#!/usr/bin/env bash
# =============================================================================
#  Nginx Proxy Manager — Native Linux Installer v1.3.9 (Debian / Ubuntu / Alpine)
#  No Docker  |  SQLite  |  Systemd / OpenRC  |  Team Njordium
#  Script Authors: Kim Haverblad & Tommy Jansson
#
#  v1.3.15 — NPM_HIDE_SERVER=yes also removes X-Powered-By from backends.
#
#  v1.3.14 — verify reports NPM_HIDE_SERVER also when off or not applied.
#
#  v1.3.13 — NPM_HIDE_SERVER=yes: no Server header (headers-more; built
#    from source + apt hook on nginx.org), no "nginx" on error pages.
#
#  v1.3.12 — frontend built from upstream yarn.lock (no pnpm upgrade):
#    Tabler 1.8 clipped the proxy host row menu; same UI as Docker now.
#
#  v1.3.11 — certbot venv: upgrade dependencies too (old urllib3/certifi/idna
#    with CVEs); minimatch override ^11.0.8 (archiver, 2 advisories);
#    certbot version read from its own line (not python3.14 path).
#
#  v1.3.10 — CDN ranges no longer trusted for X-Real-IP (upstream #6081),
#    NPM_CDN_REAL_IP=yes keeps them; tar override ^8.1.8 (#6132);
#    fix SIGPIPE abort in the backup inventory; Alpine stream.conf not reported.
#
#  v1.3.9 — pnpm 12: deny agent skills from @tanstack/react-table, explicit
#    store when /tmp is another fs, drop unused uuid override (WARNs);
#    remove a stale /usr/local pnpm that shadowed the new one.
#
#  v1.3.8 — --update keeps a locally changed logrotate "rotate N".
#
#  v1.3.7 — self-update uses git pull when run from a clone (no more
#    replaced file, mode change or .bak files in the clone).
#
#  v1.3.6 — drop deprecated @types/country-flag-icons stub (pnpm WARN).
#
#  v1.3.5 — NPM 2.17: proxy-variables.conf ($forward_host), backend peer
#    secret for the login rate limit, HSTS patch only on old templates,
#    $hsts_header kept (#6059). nginx/certbot upgraded on --update; verify
#    warns on nginx below stable (nginx2root) and certbot behind PyPI.
#
#  v1.3.4 — certs deleted in NPM are moved out of certbot (npm-certbot-prune,
#    also before each certbot.timer run), so certbot stops renewing them.
#
#  v1.3.3 — certbot deploy hook reloads nginx after renewals (upstream #5943);
#    HSTS Sub-domains per host (#5947). Verify: served certs, rejected host
#    configs (.err), Node.js security release.
#
#  v1.3.2 — nginx temp/cache dirs chowned recursively to the worker user:
#    subdirs left by www-data broke large uploads (500) after the switch to
#    nginx.org. Leftover temp files and the /tmp pnpm store are removed;
#    /data/nginx/temp no longer world-writable. Verify checks all of it.
#
#  v1.3.1 — Ubuntu: nginx.org by default when it has the current stable build;
#    warn when nginx.org is behind. NPM unit backups go to /var/backups.
#
#  v1.3.0 — Debian: nginx from nginx.org (stable) by default; existing OS nginx
#    is switched after a prompt. Ubuntu opt-in. NPM_NGINX_SOURCE=auto|nginx.org|distro.
#
#  v1.2.1 — Verify: skip certs deleted in NPM (leftover certbot files).
#
#  v1.2.0 — Alpine Linux support (apk, OpenRC, musl).
#
#  v1.1.28 — Verify: time sync passes in containers when the host syncs the clock.
#
#  v1.1.27 — Offer to update the installer when main has a newer version
#    (skip with --no-self-update or NPM_SELF_UPDATE=false).
#
#  v1.1.26 — NPM 2.16.0 support:
#    * react-intl pinned to ~10.1.0 only when upstream is below v10.
#    * Locales compiled from the release (locale-compile); download is fallback.
#    * Streams: include log-stream.conf (log_format "stream" was undefined).
#    * Warn about nginx.conf lines/files dropped by the rewrite.
#    * "clear" no longer aborts when TERM is unset.
#
#  v1.1.25 — tsconfig parser + pnpm store efficiency:
#    Two long-standing problems surfaced by reading a full verbose install
#    log end to end.
#
#    * The tsconfig.json JSONC parser stripped // line comments but
#      deliberately not /* block comments */, because a naive regex would
#      corrupt glob patterns such as **/*.test.ts. Upstream's tsconfig.json
#      carries a "/* Bundler mode */" comment on line 15, so the parse failed
#      on EVERY run and the patch silently fell through to its last-resort
#      branch, deleting the test files from the source tree instead of adding
#      exclude entries. The regex for // comments had the mirror-image flaw:
#      it would have eaten any https:// URL inside a string value. Replaced
#      with a small string-aware scanner that only treats // and /* as comment
#      markers when they appear outside a double-quoted string, so globs,
#      URLs and escaped quotes all survive.
#
#    * The unconditional "pnpm store prune --force" before the frontend
#      install was pruning the store pnpm had just chosen for the freshly
#      cloned tree. With no node_modules present yet every entry counted as
#      unreferenced, so the prune emptied the store and the install that
#      followed re-downloaded all ~354 packages every single time. Observed
#      as "reused 0, downloaded 354" for the frontend against "reused 330,
#      downloaded 37" for the backend in the same run. The prune only ever
#      existed to clear a corrupted store, and the build-retry path already
#      does exactly that when a build actually fails, so the unconditional
#      copy is removed and the targeted one kept.
# =============================================================================
set -Eeuo pipefail
IFS=$'\n\t'

# ERR trap — point at the line and command that tripped set -e.
# Without this, a `grep` with no match deep inside a heredoc dies silently.
trap 'rc=$?; echo -e "\n[ERR] line ${LINENO}: ${BASH_COMMAND} (rc=${rc})" >&2' ERR

# v1.2.0: Alpine needs python3 and GNU userland (mktemp with suffix, grep -P,
# stat -c, find -printf, date -d, sort -V); BusyBox lacks them. Runs first.
if grep -qs '^ID=alpine' /etc/os-release \
    && ! { command -v python3 && mktemp --version | grep -q GNU && grep -V | grep -q GNU; } &>/dev/null; then
    [[ $EUID -ne 0 ]] && { echo "FATAL: This script must be run as root." >&2; exit 1; }
    apk add --no-cache -q bash python3 coreutils findutils grep sed gawk iproute2 procps util-linux curl >/dev/null \
        || { echo "FATAL: apk could not install base tools (bash python3 coreutils grep ...)" >&2; exit 1; }
fi

# ---------------------------------------------------------------------------
# User-tunable settings
# ---------------------------------------------------------------------------
# NPM_VERSION: auto-resolved to latest GitHub release unless overridden.
# The resolved version is shown in the splash and confirmed before install.
SCRIPT_VERSION="1.3.15"          # installer script version
NPM_VERSION="${NPM_VERSION:-}"   # empty = auto-detect latest
NODE_MAJOR="${NODE_MAJOR:-22}"
NPM_HOME="${NPM_HOME:-/opt/nginx-proxy-manager}"
NPM_DATA="${NPM_DATA:-/data}"
NPM_TMP="/tmp/npm-build"
# Validate paths — unsafe characters would break sed substitution in nginx.conf
[[ "${NPM_HOME}" =~ [^a-zA-Z0-9/_.-] ]] && { echo "FATAL: NPM_HOME contains unsafe characters: ${NPM_HOME}" >&2; exit 1; }
[[ "${NPM_DATA}" =~ [^a-zA-Z0-9/_.-] ]] && { echo "FATAL: NPM_DATA contains unsafe characters: ${NPM_DATA}" >&2; exit 1; }
NPM_SERVICE="nginx-proxy-manager"
ADMIN_PORT=81
LE_RELOAD_HOOK="/etc/letsencrypt/renewal-hooks/deploy/npm-reload-nginx"
# v1.3.5: secret the admin nginx sends with X-NPM-Peer-Addr (NPM 2.17 rate limit)
PEER_SECRET_ENV="/etc/nginx/npm-peer-secret.env"
PEER_SECRET_CONF="/etc/nginx/npm-peer-secret.conf"
LE_PRUNE="/usr/local/sbin/npm-certbot-prune"
# v1.3.0: nginx source on Debian/Ubuntu. auto = nginx.org on fresh Debian installs;
# an existing distro nginx is switched after a prompt (kept when non-interactive).
# Ubuntu keeps its own package under auto for now.
# nginx.org = always use/switch to nginx.org, distro = always the OS package.
NPM_NGINX_SOURCE="${NPM_NGINX_SOURCE:-auto}"
# v1.3.10: yes = trust NPM's CDN ranges (ip_ranges.conf) for X-Real-IP (upstream #6081)
NPM_CDN_REAL_IP="${NPM_CDN_REAL_IP:-no}"
# v1.3.13: yes = no Server header, no "nginx" on nginx's error pages.
# Unset = keep the current state on --update; no = remove.
NPM_HIDE_SERVER="${NPM_HIDE_SERVER:-}"
HIDE_CONF="/etc/nginx/npm-hide-server.conf"
HM_TOOL="/usr/local/sbin/npm-headers-more"
HM_APT="/etc/apt/apt.conf.d/80npm-headers-more"
HM_DIR="/usr/local/lib/npm-native"
INSTALL_MODE=""   # fresh | update | verify  (set by mode selection below)
VERBOSE=false     # true = show all step output, false = quiet (main steps only)

# Secure temp files — mktemp prevents symlink attacks in /tmp
_VITE_PATCH=$(mktemp /tmp/npm-vite-patch.XXXXXX.py)
_TSCONFIG_PATCH=$(mktemp /tmp/npm-tsconfig-patch.XXXXXX.py)
_BUILD_LOG=$(mktemp /tmp/npm-build-output.XXXXXX.log)
# On failure, copy the build log somewhere durable so the user can inspect it
# after the temp file is wiped. The trailing rm -f always runs.
_tmp_cleanup() {
    local rc=$?
    if [[ ${rc} -ne 0 && -s "${_BUILD_LOG:-}" ]]; then
        cp "${_BUILD_LOG}" /var/log/npm-build-failed.log 2>/dev/null \
            && echo "[!] Full build log preserved at /var/log/npm-build-failed.log" >&2
    fi
    rm -f "${_VITE_PATCH:-}" "${_TSCONFIG_PATCH:-}" "${_BUILD_LOG:-}" "${_OLD_NGINX_CONF:-}"
    # v1.3.2: no build tree / pnpm store left in /tmp after a failed run
    if [[ ${rc} -ne 0 && "${INSTALL_MODE:-}" =~ ^(fresh|update)$ ]]; then
        rm -rf "${NPM_TMP:-/nonexistent}" /tmp/.pnpm-store
    fi
}
trap _tmp_cleanup EXIT

# ---------------------------------------------------------------------------
# Function decomposition (table of contents)
# ---------------------------------------------------------------------------
# The body is sectioned into named functions; each is defined and called
# immediately so the top-to-bottom imperative flow is preserved. Variable
# scope is unchanged — bash functions inherit shell variables unless they
# use `local`. To run just one phase for debugging, comment out the call
# (the line that bare-names the function after its `}` close marker).
#
#   _resolve_npm_version
#   _show_splash_and_preflight
#   _select_install_mode
#   _select_verbosity
#   _run_verify_mode
#   _prepare_for_install
#   _maybe_upgrade_system
#   _step1_install_deps
#   _step1b_certbot_venv
#   _step2_install_node
#   _step3_clone_source
#   _step4_build_frontend
#   _step5_install_backend
#   _step6_seed_data
#   _step6_seed_data_continued_db
#   _step6b_configure_nginx
#   _step6c_logrotate
#   _step7_systemd_service
#   _step7b_wait_for_service
#   _finalize
# ---------------------------------------------------------------------------

# ---------------------------------------------------------------------------
# ANSI colours
# ---------------------------------------------------------------------------
RED='\033[0;31m';   GREEN='\033[0;32m';  YELLOW='\033[1;33m'
CYAN='\033[0;36m';  BLUE='\033[0;34m';   MAGENTA='\033[0;35m'
BOLD='\033[1m';     DIM='\033[2m';        NC='\033[0m'

# ---------------------------------------------------------------------------
# UTF-8 / ASCII glyph selection (v1.1.12)
# ---------------------------------------------------------------------------
# Some operators run this script over an SSH session whose remote LANG is
# C or POSIX, or in an LXC / serial console without UTF-8 font support.
# In those terminals Unicode bytes render as `?` and the dashboards are
# unreadable. Two-step fix:
#   1. If a UTF-8 locale is installed, switch LC_ALL to it.
#   2. Detect whether the active locale claims UTF-8 — if not, use ASCII
#      fallbacks for every decorative glyph.
# Override the auto-detection with NPM_USE_UTF8=true|false.
NPM_USE_UTF8="${NPM_USE_UTF8:-auto}"
if [[ "${NPM_USE_UTF8}" == "auto" ]]; then
    # Detect (don't force). If the operator's environment is POSIX/C the
    # terminal almost certainly can't render Unicode either — switching the
    # locale would still leave question marks. Default to ASCII unless the
    # active locale explicitly says UTF-8. Override with NPM_USE_UTF8=true.
    case "${LC_ALL:-${LANG:-}}" in
        *.UTF-8|*.utf-8|*.UTF8|*.utf8) NPM_USE_UTF8=true ;;
        *) NPM_USE_UTF8=false ;;
    esac
fi

if ${NPM_USE_UTF8}; then
    G_DASH="\xe2\x80\x94"  ; G_DOT="\xc2\xb7"      ; G_BULLET="\xe2\x80\xa2"
    G_OK_DOT="\xe2\x97\x8f" ; G_NF_DOT="\xe2\x97\x8b"
    G_ARROW="\xe2\x86\x92"  ; G_STEP="\xc2\xbb"     ; G_ARROW_HEAVY="\xe2\x9e\x9c"
    G_CHECK="\xe2\x9c\x93"  ; G_CROSS="\xe2\x9c\x97" ; G_WARN_SYM="\xe2\x9a\xa0"
    G_HBAR="\xe2\x94\x80"   ; G_HBAR2="\xe2\x95\x90" ; G_HBAR_HEAVY="\xe2\x94\x81"
    G_VBAR1="\xe2\x94\x82"  ; G_VBAR2="\xe2\x95\x91"
    G_TL1="\xe2\x94\x8c"    ; G_TR1="\xe2\x94\x90"
    G_BL1="\xe2\x94\x94"    ; G_BR1="\xe2\x94\x98"
    G_TL2="\xe2\x95\x94"    ; G_TR2="\xe2\x95\x97"
    G_BL2="\xe2\x95\x9a"    ; G_BR2="\xe2\x95\x9d"
    G_SPIN_CHARS='\xe2\xa0\x8b\xe2\xa0\x99\xe2\xa0\xb9\xe2\xa0\xb8\xe2\xa0\xbc\xe2\xa0\xb4\xe2\xa0\xa6\xe2\xa0\xa7\xe2\xa0\x87\xe2\xa0\x8f'
    # Re-interpret the backslash escapes
    G_DASH=$(printf '%b' "${G_DASH}")             ; G_DOT=$(printf '%b' "${G_DOT}")
    G_BULLET=$(printf '%b' "${G_BULLET}")
    G_OK_DOT=$(printf '%b' "${G_OK_DOT}")          ; G_NF_DOT=$(printf '%b' "${G_NF_DOT}")
    G_ARROW=$(printf '%b' "${G_ARROW}")            ; G_STEP=$(printf '%b' "${G_STEP}")
    G_ARROW_HEAVY=$(printf '%b' "${G_ARROW_HEAVY}")
    G_CHECK=$(printf '%b' "${G_CHECK}")            ; G_CROSS=$(printf '%b' "${G_CROSS}")
    G_WARN_SYM=$(printf '%b' "${G_WARN_SYM}")
    G_HBAR=$(printf '%b' "${G_HBAR}")              ; G_HBAR2=$(printf '%b' "${G_HBAR2}")
    G_HBAR_HEAVY=$(printf '%b' "${G_HBAR_HEAVY}")
    G_VBAR1=$(printf '%b' "${G_VBAR1}")            ; G_VBAR2=$(printf '%b' "${G_VBAR2}")
    G_TL1=$(printf '%b' "${G_TL1}")                ; G_TR1=$(printf '%b' "${G_TR1}")
    G_BL1=$(printf '%b' "${G_BL1}")                ; G_BR1=$(printf '%b' "${G_BR1}")
    G_TL2=$(printf '%b' "${G_TL2}")                ; G_TR2=$(printf '%b' "${G_TR2}")
    G_BL2=$(printf '%b' "${G_BL2}")                ; G_BR2=$(printf '%b' "${G_BR2}")
    G_SPIN_CHARS=$(printf '%b' "${G_SPIN_CHARS}")
else
    G_DASH="-"     ; G_DOT="|"     ; G_BULLET="*"
    G_OK_DOT="*"   ; G_NF_DOT="o"
    G_ARROW="->"   ; G_STEP=">"    ; G_ARROW_HEAVY=">"
    G_CHECK="OK"   ; G_CROSS="X"   ; G_WARN_SYM="!"
    G_HBAR="-"     ; G_HBAR2="="   ; G_HBAR_HEAVY="="
    G_VBAR1="|"    ; G_VBAR2="|"
    G_TL1="+"      ; G_TR1="+"     ; G_BL1="+"   ; G_BR1="+"
    G_TL2="+"      ; G_TR2="+"     ; G_BL2="+"   ; G_BR2="+"
    G_SPIN_CHARS='|/-\'
fi

TS()     { date '+%Y-%m-%d %H:%M:%S'; }
log()    { echo -e "${GREEN}[${G_CHECK}]${NC} $(TS) $*"; }
warn()   { echo -e "${YELLOW}[!]${NC} $(TS) $*"; }
die()    { echo -e "\n${RED}[${G_CROSS}] FATAL:${NC} $(TS) $*\n" >&2; exit 1; }
banner() { echo -e "\n${BOLD}${CYAN}${G_HBAR_HEAVY}${G_HBAR_HEAVY}${G_HBAR_HEAVY}  $*  ${G_HBAR_HEAVY}${G_HBAR_HEAVY}${G_HBAR_HEAVY}${NC}\n"; }
# info(): visible only in verbose mode
info()   { ${VERBOSE} && echo -e "${CYAN}[${G_ARROW}]${NC} $(TS) $*" || true; }
# step(): always visible — shows top-level progress
step()   { echo -e "${BOLD}${CYAN}[${G_STEP}]${NC} $(TS) ${BOLD}$*${NC}"; }
# vrun(): run a command, suppressing output unless verbose
vrun()   { if ${VERBOSE}; then "$@"; else "$@" &>/dev/null; fi; }
# _infoline(): print one info line in the existing-install summary.
# Deliberately no box/border — clean plain output with emoji bullet.
# label is fixed-width via printf (pure ASCII, locale-safe).
_infoline() {
    # _infoline <status_color> <bullet> <label> <value>
    local _col="$1" _bul="$2" _lbl="$3" _val="$4"
    printf "  %b%s%b  %-10s  %s\n" "${_col}" "${_bul}" "${NC}" "${_lbl}" "${_val}"
}

# _pnpm_install_with_retry: wrap pnpm install/upgrade calls with exponential
# backoff retry. A single metadata fetch timeout (e.g. ERR_PNPM_META_FETCH_FAIL)
# on registry.npmjs.org no longer kills the install. 3 attempts, 15s/30s/60s
# backoff. The wrapped command's real exit code is surfaced on final failure.
# NOTE: uses the `cmd || _rc=$?` idiom because `if cmd; then; fi` consumes the
# failing exit code (bash sets $? to 0 after a not-taken if-then branch).
_pnpm_install_with_retry() {
    local _attempts=3
    local _backoff=15
    local _attempt _rc
    for _attempt in $(seq 1 ${_attempts}); do
        _rc=0
        "$@" || _rc=$?
        if [[ ${_rc} -eq 0 ]]; then
            [[ ${_attempt} -gt 1 ]] && log "pnpm install succeeded on retry attempt ${_attempt}"
            return 0
        fi
        if [[ ${_attempt} -lt ${_attempts} ]]; then
            warn "pnpm install failed (attempt ${_attempt}/${_attempts}, rc=${_rc}). Retrying in ${_backoff}s..."
            sleep ${_backoff}
            _backoff=$(( _backoff * 2 ))
        else
            warn "pnpm install exhausted ${_attempts} attempts (rc=${_rc}). Last error above."
            warn "If this persists: check /etc/resolv.conf, try a different registry via npm_config_registry, or re-run with --verbose for full output."
            return ${_rc}
        fi
    done
}

# ---------------------------------------------------------------------------
# v1.2.0: OS family + init system helpers (debian = apt/systemd, alpine = apk/OpenRC)
# ---------------------------------------------------------------------------
_OS_FAMILY="debian"
grep -qs '^ID=alpine' /etc/os-release && _OS_FAMILY="alpine"
_is_alpine() { [[ "${_OS_FAMILY}" == "alpine" ]]; }

if _is_alpine; then
    NGINX_USER="nginx"
    NGINX_MODULES_GLOB="/etc/nginx/modules/*.conf"
    NGINX_PID="/run/nginx/nginx.pid"
    NPM_UNIT="/etc/init.d/${NPM_SERVICE}"
else
    NGINX_USER="www-data"
    NGINX_MODULES_GLOB="/etc/nginx/modules-enabled/*.conf"
    NGINX_PID="/run/nginx.pid"
    NPM_UNIT="/etc/systemd/system/${NPM_SERVICE}.service"
fi

_svc_active()  { if _is_alpine; then rc-service "$1" status &>/dev/null; else systemctl is-active --quiet "$1" 2>/dev/null; fi; }
_svc_enabled() { if _is_alpine; then rc-update show default 2>/dev/null | grep -qw "$1"; else systemctl is-enabled --quiet "$1" 2>/dev/null; fi; }
_svc_enable()  { if _is_alpine; then rc-update add "$1" default &>/dev/null; else systemctl enable "$1" &>/dev/null; fi; }
_svc()         { if _is_alpine; then rc-service "$2" "$1" </dev/null &>/dev/null; else systemctl "$1" "$2" </dev/null &>/dev/null; fi; }
_svc_hint()    { if _is_alpine; then echo "rc-service $2 $1"; else echo "systemctl $1 $2"; fi; }
_log_hint()    { if _is_alpine; then echo "tail -n 40 /var/log/${NPM_SERVICE}.log"; else echo "journalctl -u ${NPM_SERVICE} -n 40 --no-pager"; fi; }
# v1.3.5: apk -u upgrades listed packages, like apt-get install does
_pkg_install() { if _is_alpine; then vrun apk add --no-cache -u "$@"; else vrun apt-get install -y --no-install-recommends "$@"; fi; }
# _ver_lt a b: true when version a < b
_ver_lt()      { [[ "$1" != "$2" && "$(printf '%s\n' "$1" "$2" | sort -V | head -1)" == "$1" ]]; }
_host_ip()     { ip -4 -o addr show scope global 2>/dev/null | awk '{sub(/\/.*/,"",$4); print $4; exit}'; }
_nginx_stable_ver() {
    curl -fsSL --max-time 10 https://nginx.org/en/download.html 2>/dev/null \
        | grep -oP 'Stable version.*?nginx-\K[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true
}
# v1.3.0: true when the installed nginx package comes from nginx.org
_nginx_is_org() { dpkg-query -W -f='${Maintainer}' nginx 2>/dev/null | grep -qi 'nginx packaging'; }
# v1.3.2: dirs the nginx workers write to (compiled-in temp paths + ours)
_nginx_worker_dirs() {
    { nginx -V 2>&1 | grep -oE -- '--http-[a-z-]+-temp-path=[^ ]+' | cut -d= -f2
      printf '%s\n' /var/lib/nginx/body /var/lib/nginx/cache/public /var/lib/nginx/cache/private
    } | sort -u || true
}
_nginx_worker_user() {
    local u
    u=$(awk '$1=="user"{sub(/;$/,"",$2); print $2; exit}' /etc/nginx/nginx.conf 2>/dev/null || true)
    echo "${u:-${NGINX_USER}}"
}
# v1.3.13: NPM_HIDE_SERVER. headers-more clears the Server header; sub_filter
# drops the "nginx" line from nginx's own error pages. nginx.org has no
# headers-more package: built from source, rebuilt by an apt hook on upgrades.
_hide_off() { sed -i 's|^more_clear_headers|#more_clear_headers|' "${HIDE_CONF}" 2>/dev/null || true; }
_setup_hide_server() {
    [[ -z "${NPM_HIDE_SERVER}" && -f "${HIDE_CONF}" ]] && NPM_HIDE_SERVER=yes
    if [[ "${NPM_HIDE_SERVER}" != yes ]]; then
        [[ -f "${HIDE_CONF}" ]] && info "NPM_HIDE_SERVER=${NPM_HIDE_SERVER:-no}: Server header shown again"
        rm -f "${HIDE_CONF}" "${HM_TOOL}" "${HM_APT}" /etc/nginx/modules-enabled/50-npm-headers-more.conf
        rm -rf "${HM_DIR}"
        return 0
    fi
    # v1.3.15: X-Powered-By too (Express, PHP backends)
    printf '# npm-native: NPM_HIDE_SERVER=yes (written by npm-installer.sh)\nmore_clear_headers Server X-Powered-By;\n' > "${HIDE_CONF}"
    if nginx -V 2>&1 | grep -q http_sub_module; then
        printf "sub_filter '<hr><center>nginx</center>' '';\nsub_filter_last_modified on;\n" >> "${HIDE_CONF}"
    fi
    if _is_alpine; then
        _pkg_install nginx-mod-http-headers-more || { _hide_off; warn "nginx-mod-http-headers-more not installed ${G_DASH} Server header still sent"; }
        return 0
    fi
    if ! _nginx_is_org; then
        rm -f "${HM_TOOL}" "${HM_APT}" /etc/nginx/modules-enabled/50-npm-headers-more.conf
        rm -rf "${HM_DIR}"
        _pkg_install libnginx-mod-http-headers-more-filter || { _hide_off; warn "libnginx-mod-http-headers-more-filter not installed ${G_DASH} Server header still sent"; }
        return 0
    fi
    _pkg_install gcc make libc6-dev libpcre2-dev zlib1g-dev || true
    cat > "${HM_TOOL}" <<'HMTOOL'
#!/bin/bash
# npm-native: headers-more for nginx.org nginx (NPM_HIDE_SERVER=yes)
# build: for the installed nginx | apt-pre: for an nginx .deb about to be
# installed | apt-post: fix up after dpkg. On failure the Server header
# comes back; nginx keeps working.
HM_VER=0.42
HM_SHA=6f0e023e40149b19c8f9548a648ac53ac010e27829aee109abe88106609c041f
DIR=/usr/local/lib/npm-native
SO=${DIR}/ngx_http_headers_more_filter_module.so
LOAD=/etc/nginx/modules-enabled/50-npm-headers-more.conf
CONF=/etc/nginx/npm-hide-server.conf
log() { echo "npm-headers-more: $*" >&2; logger -t npm-headers-more "$*" 2>/dev/null || true; }
built() { cat "${SO}.version" 2>/dev/null; }
nginx_ver() { nginx -v 2>&1 | sed -n 's|^nginx version: nginx/||p'; }
state() {
    if [[ $1 == on ]]; then
        mkdir -p "${LOAD%/*}"; printf 'load_module %s;\n' "${SO}" > "${LOAD}"
        sed -i 's|^#more_clear_headers|more_clear_headers|' "${CONF}"
    else
        rm -f "${LOAD}"; sed -i 's|^more_clear_headers|#more_clear_headers|' "${CONF}"
    fi
}
build() {
    local v=$1 t rc=1
    [[ -f ${SO} && $(built) == "${v}-${HM_VER}" ]] && return 0
    t=$(mktemp -d) || return 1
    if cd "${t}" \
        && curl -fsSL --max-time 120 -o n.tgz "https://nginx.org/download/nginx-${v}.tar.gz" \
        && curl -fsSL --max-time 120 -o h.tgz "https://github.com/openresty/headers-more-nginx-module/archive/refs/tags/v${HM_VER}.tar.gz" \
        && echo "${HM_SHA}  h.tgz" | sha256sum -c --quiet \
        && tar xzf n.tgz && tar xzf h.tgz && cd "nginx-${v}" \
        && ./configure --with-compat --add-dynamic-module="../headers-more-nginx-module-${HM_VER}" >/dev/null \
        && make -j"$(nproc)" modules >/dev/null \
        && mkdir -p "${DIR}" && install -m 644 objs/ngx_http_headers_more_filter_module.so "${SO}.new" \
        && mv "${SO}.new" "${SO}" && echo "${v}-${HM_VER}" > "${SO}.version"; then
        rc=0; log "built for nginx ${v}"
    else
        log "build for nginx ${v} failed"
    fi
    cd / && rm -rf "${t}"
    return ${rc}
}
[[ -f ${CONF} ]] || exit 0
case "${1:-}" in
    build)
        v=$(nginx_ver)
        if build "${v}"; then state on; else state off; exit 1; fi ;;
    apt-pre)
        deb=""
        while read -r f; do
            [[ ${f} == *.deb && $(dpkg-deb -f "${f}" Package 2>/dev/null) == nginx ]] && deb=${f}
        done
        [[ -n ${deb} ]] || exit 0
        dpkg-deb -f "${deb}" Maintainer | grep -qi 'nginx packaging' || { state off; exit 0; }
        v=$(dpkg-deb -f "${deb}" Version); v=${v%%-*}
        if build "${v}"; then state on; else state off; log "Server header shown until the next successful build"; fi ;;
    apt-post)
        v=$(nginx_ver); [[ -n ${v} ]] || exit 0
        re=""
        if [[ $(built) != "${v}-${HM_VER}" || ! -f ${LOAD} ]]; then
            if build "${v}"; then state on; else state off; fi
            re=1
        fi
        # nginx.org does not restart on upgrade: the old binary can't load the new module
        p=$(cat /run/nginx.pid 2>/dev/null)
        [[ -f ${LOAD} && -n ${p} && $(readlink "/proc/${p}/exe") == *"(deleted)" ]] && re=1
        if [[ -n ${re} ]] && nginx -t -q 2>/dev/null && systemctl restart nginx; then
            log "nginx restarted (new binary or module)"
        fi ;;
    *) echo "usage: $0 build|apt-pre|apt-post" >&2; exit 2 ;;
esac
HMTOOL
    chmod 755 "${HM_TOOL}"
    cat > "${HM_APT}" <<HMAPT
// npm-native (NPM_HIDE_SERVER=yes): rebuild headers-more when nginx.org nginx is upgraded
DPkg::Pre-Install-Pkgs { "${HM_TOOL} apt-pre || true"; };
DPkg::Post-Invoke { "${HM_TOOL} apt-post || true"; };
HMAPT
    "${HM_TOOL}" build || warn "headers-more build failed ${G_DASH} Server header still sent (retry: ${HM_TOOL} build)"
}
# temp files are removed after each request; older than a day = left by a crash
_stale_temp_files() {
    local d
    while read -r d; do
        [[ "${d}" == */cache/* || ! -d "${d}" ]] && continue
        find "${d}" -type f -mmin +1440 2>/dev/null || true
    done < <(_nginx_worker_dirs)
    find "${NPM_DATA}/nginx/temp" -maxdepth 1 -type f -mmin +1440 2>/dev/null || true
}

# ---------------------------------------------------------------------------
# Hard prerequisite check
# ---------------------------------------------------------------------------
# python3 is required from the very first step (_resolve_npm_version parses
# the GitHub releases API JSON, which runs before Step 1 installs anything).
# Modern Debian and Ubuntu ship python3 in the base image, but stripped-down
# containers or mis-provisioned hosts sometimes don't. Fail fast with a clear
# message rather than crash later with a subshell "command not found".
if ! command -v python3 &>/dev/null; then
    die "python3 is required but not installed. Install with: sudo apt-get install -y python3"
fi

# ---------------------------------------------------------------------------
# v1.1.27: self-update check -- offer a newer installer from main, then re-run it
# ---------------------------------------------------------------------------
# v1.3.7: in a git clone of npm-native on main, update with git pull (keeps the
# clone clean) instead of replacing the file. Returns 0 to fall back to curl.
_self_update_git() {
    local self dir remote ans=""
    self=$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || true)
    dir=$(dirname "${self}")
    local -a g=(git -C "${dir}" -c core.fileMode=false -c "safe.directory=${dir}")
    command -v git &>/dev/null && [[ -f "${self}" ]] || return 0
    "${g[@]}" rev-parse --is-inside-work-tree &>/dev/null || return 0
    "${g[@]}" remote get-url origin 2>/dev/null | grep -q 'njordium/npm-native' || return 0
    if [[ "$("${g[@]}" rev-parse --abbrev-ref HEAD 2>/dev/null)" != "main" ]]; then
        warn "Installer clone ${dir} is not on main ${G_DASH} skipping the update check"
        NPM_SELF_UPDATE=false; return 0
    fi
    if ! timeout 20 "${g[@]}" fetch -q origin main 2>/dev/null; then
        NPM_SELF_UPDATE=false; return 0
    fi
    remote=$("${g[@]}" show origin/main:npm-installer.sh 2>/dev/null \
        | grep -m1 -oP '^SCRIPT_VERSION="\K[0-9]+\.[0-9]+\.[0-9]+' || true)
    NPM_SELF_UPDATE=false   # the git path decides; no curl fallback
    if [[ -z "${remote}" ]] || ! _ver_lt "${SCRIPT_VERSION}" "${remote}"; then return 0; fi
    warn "A newer installer is available: v${SCRIPT_VERSION} ${G_ARROW} v${remote} (git clone ${dir})"
    if [[ -n "$("${g[@]}" status --porcelain --untracked-files=no 2>/dev/null)" ]]; then
        warn "Local changes in ${dir} ${G_DASH} not updating. Run: git -C ${dir} stash && git -C ${dir} pull"
        return 0
    fi
    if [[ ! -t 0 ]]; then
        warn "Non-interactive ${G_DASH} continuing with v${SCRIPT_VERSION}. Run: git -C ${dir} pull"
        return 0
    fi
    read -rp "  Run git pull and restart the installer? [Y/n]: " ans || true
    [[ "${ans}" =~ ^[Nn] ]] && return 0
    if "${g[@]}" pull -q --ff-only origin main; then
        # tracked 644: undo local chmod so a plain git pull works later
        "${g[@]}" ls-files -s -- '*.sh' | awk '$1=="100644"{print $4}' \
            | while read -r f; do chmod 644 "${dir}/${f}"; done
        log "Installer updated to v${remote} (git pull in ${dir})"
        _tmp_cleanup
        trap - EXIT
        exec bash "${self}" "$@"
    fi
    warn "git pull failed in ${dir} ${G_DASH} continuing with v${SCRIPT_VERSION}"
}
_self_update() {
    local url="https://raw.githubusercontent.com/njordium/npm-native/main/npm-installer.sh"
    local new remote self ans=""
    [[ "${NPM_SELF_UPDATE:-true}" == "false" ]] && return 0
    _self_update_git "$@"
    new=$(mktemp /tmp/npm-installer-new.XXXXXX.sh) || return 0
    remote=""
    if curl -fsSL --max-time 10 -o "${new}" "${url}" 2>/dev/null && bash -n "${new}" 2>/dev/null; then
        remote=$(grep -m1 -oP '^SCRIPT_VERSION="\K[0-9]+\.[0-9]+\.[0-9]+' "${new}" || true)
    fi
    if [[ -z "${remote}" || "${remote}" == "${SCRIPT_VERSION}" \
        || "$(printf '%s\n' "${SCRIPT_VERSION}" "${remote}" | sort -V | tail -1)" != "${remote}" ]]; then
        rm -f "${new}"; return 0
    fi
    warn "A newer installer is available: v${SCRIPT_VERSION} ${G_ARROW} v${remote}"
    if [[ ! -t 0 ]]; then
        warn "Non-interactive ${G_DASH} continuing with v${SCRIPT_VERSION}. Get it from: ${url}"
        rm -f "${new}"; return 0
    fi
    read -rp "  Update the installer and restart it? [Y/n]: " ans || true
    if [[ "${ans}" =~ ^[Nn] ]]; then
        rm -f "${new}"; return 0
    fi
    self=$(readlink -f "${BASH_SOURCE[0]}" 2>/dev/null || true)
    if [[ -f "${self}" && -w "$(dirname "${self}")" ]] \
        && cp -p "${self}" "${self}.bak-v${SCRIPT_VERSION}" \
        && cp "${new}" "${self}.new" && chmod --reference="${self}" "${self}.new" \
        && mv -f "${self}.new" "${self}"; then
        rm -f "${new}"
        log "Installer updated to v${remote} (previous: ${self}.bak-v${SCRIPT_VERSION})"
        _tmp_cleanup
        trap - EXIT
        exec bash "${self}" "$@"
    fi
    # Not a writable file (e.g. bash <(curl ...)): run the new copy, then remove it
    warn "Cannot replace the running script ${G_DASH} running v${remote} from a temp copy"
    _tmp_cleanup
    trap - EXIT
    local rc=0
    bash "${new}" "$@" || rc=$?
    rm -f "${new}"
    exit "${rc}"
}
for _arg in "$@"; do [[ "${_arg}" == "--no-self-update" ]] && NPM_SELF_UPDATE=false; done
_self_update "$@"

# ---------------------------------------------------------------------------
# Argument parsing
# ---------------------------------------------------------------------------
while [[ $# -gt 0 ]]; do
    case "$1" in
        --version|-v)  NPM_VERSION="$2"; shift 2 ;;
        --fresh)       INSTALL_MODE="fresh";  shift ;;
        --update)      INSTALL_MODE="update"; shift ;;
        --verify)      INSTALL_MODE="verify"; shift ;;
        --verbose)     VERBOSE=true;  shift ;;
        --quiet)       VERBOSE=false; shift ;;
        --no-self-update) shift ;;
        --help|-h)
            echo "Usage: $0 [--version <x.y.z>] [--fresh|--update|--verify] [--verbose|--quiet]"
            echo "  --fresh    Fresh install (wipes database)"
            echo "  --update   Reinstall/update keeping database"
            echo "  --verify   Run verification tests only"
            echo "  --verbose  Show all step output"
            echo "  --quiet    Show main steps only (default)"
            echo "  --no-self-update  Skip the installer update check"
            exit 0 ;;
        *) die "Unknown argument: $1" ;;
    esac
done

# v1.1.19: auto-swap helper for low-RAM hosts.
# _create_swap <size_mb> [path]
#   - Prefers fallocate; falls back to dd on filesystems that reject it.
#   - chmod 600 before mkswap so swap contents arent world-readable.
#   - Refuses to overwrite an existing file at the target path.
#   - Sets _CREATED_SWAP so _finalize can offer the keep/remove/persist menu.
_create_swap() {
    local size_mb="$1"
    local swap_path="${2:-${NPM_SWAPFILE:-/swapfile}}"

    if [[ -e "${swap_path}" ]]; then
        warn "Swap target ${swap_path} already exists ${G_DASH} refusing to overwrite. Set NPM_SWAPFILE to a different path."
        return 1
    fi

    info "Allocating ${size_mb} MB swap file at ${swap_path}..."
    if fallocate -l "${size_mb}M" "${swap_path}" 2>/dev/null; then
        :
    else
        warn "fallocate failed (filesystem may not support it); falling back to dd..."
        if ! dd if=/dev/zero of="${swap_path}" bs=1M count="${size_mb}" status=none 2>/dev/null; then
            warn "Could not allocate ${size_mb} MB at ${swap_path} ${G_DASH} disk full?"
            rm -f "${swap_path}" 2>/dev/null
            return 1
        fi
    fi

    chmod 600 "${swap_path}"
    if ! mkswap "${swap_path}" &>/dev/null; then
        warn "mkswap failed on ${swap_path}"
        rm -f "${swap_path}"
        return 1
    fi
    if ! swapon "${swap_path}" 2>/dev/null; then
        warn "swapon failed on ${swap_path}"
        rm -f "${swap_path}"
        return 1
    fi
    log "Swap file ${swap_path} (${size_mb} MB) created and activated."
    _CREATED_SWAP="${swap_path}"
    _CREATED_SWAP_SIZE="${size_mb}"
    return 0
}

# ---------------------------------------------------------------------------
# >>> SECTION: _resolve_npm_version >>>
_resolve_npm_version() {
# Auto-detect latest NPM version from GitHub if not specified
# ---------------------------------------------------------------------------
# v1.1.17: track WHERE NPM_VERSION came from so the splash can label it.
#   latest   -- auto-resolved from the GitHub releases API
#   pinned   -- caller passed NPM_VERSION env or --version
#   fallback -- GitHub unreachable, used the hard-coded fallback
if [[ -z "${NPM_VERSION}" ]]; then
    _LATEST=$(curl -sf --max-time 10         "https://api.github.com/repos/NginxProxyManager/nginx-proxy-manager/releases/latest"         | python3 -c "import sys,json; print(json.load(sys.stdin)['tag_name'].lstrip('v'))"         2>/dev/null || true)
    if [[ -n "${_LATEST}" ]]; then
        NPM_VERSION="${_LATEST}"
        _NPM_VERSION_SOURCE="latest"
    else
        NPM_VERSION="2.14.0"   # hard fallback if GitHub is unreachable
        _NPM_VERSION_SOURCE="fallback"
    fi
else
    _NPM_VERSION_SOURCE="pinned"
fi

# ---------------------------------------------------------------------------
}  # end _resolve_npm_version
_resolve_npm_version

# >>> SECTION: _show_splash_and_preflight >>>
_show_splash_and_preflight() {
# ASCII splash screen
# ---------------------------------------------------------------------------
clear 2>/dev/null || true   # fails without a usable TERM (cron, nohup)
echo -e "${BOLD}${CYAN}"
cat << 'SPLASH'
    _   ____  __  ___
   / | / / /_  __/  |/ /___ _____  ____ _____ __________
  /  |/ / __ \/ // /|_/ / __ `/ __ \/ __ `/ __ `/ _ \/ ___/
 / /|  / /_/ / // /  / / /_/ / / / / /_/ / /_/ /  __/ /
/_/ |_/\_, /_//_/  /_/\__,_/_/ /_/\__,_/\__, /\___/_/
SPLASH
printf "${CYAN}       /___/                            /____/  v%s${NC}\n" "${SCRIPT_VERSION}"
echo -e "${NC}"
echo -e "  ${BOLD}${GREEN}Nginx Proxy Manager${NC}${BOLD} ${G_DASH} Native Linux Installer${NC}"
echo -e "  ${DIM}No Docker ${G_DOT} SQLite ${G_DOT} $(_is_alpine && echo OpenRC || echo Systemd) ${G_DOT} Team Njordium${NC}"
echo -e "  ${DIM}---------------------------------------------${NC}"
echo ""
_TOTAL_RAM_MB=$(awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo "0")
# v1.1.17: show the target version with a source-aware label, and append
# an Installed line if a prior install is detected. _ver_lt (sort -V)
# handles semver edge cases (e.g. 2.14.10 > 2.14.2).
_INSTALLED_NPM_VER=""
if [[ -f "${NPM_HOME}/backend/package.json" ]]; then
    _INSTALLED_NPM_VER=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('version','?'))" \
        "${NPM_HOME}/backend/package.json" 2>/dev/null || echo "")
    [[ "${_INSTALLED_NPM_VER}" == "?" ]] && _INSTALLED_NPM_VER=""
fi

case "${_NPM_VERSION_SOURCE:-latest}" in
    latest)   _NPM_VER_LABEL="Latest    " ;;
    pinned)   _NPM_VER_LABEL="Target    " ;;
    fallback) _NPM_VER_LABEL="Fallback  " ;;
    *)        _NPM_VER_LABEL="Version   " ;;
esac

_NPM_STATUS_NOTE=""
if [[ -n "${_INSTALLED_NPM_VER}" ]]; then
    if [[ "${_INSTALLED_NPM_VER}" == "${NPM_VERSION}" ]]; then
        _NPM_STATUS_NOTE="${GREEN}(up to date)${NC}"
    elif _ver_lt "${_INSTALLED_NPM_VER}" "${NPM_VERSION}"; then
        _NPM_STATUS_NOTE="${YELLOW}(update available)${NC}"
    else
        _NPM_STATUS_NOTE="${YELLOW}(installed is newer)${NC}"
    fi
fi

echo -e "  ${CYAN}${_NPM_VER_LABEL}:${NC} ${BOLD}v${NPM_VERSION}${NC}     ${CYAN}Node.js   :${NC} ${BOLD}v${NODE_MAJOR} LTS${NC}"
if [[ -n "${_INSTALLED_NPM_VER}" ]]; then
    echo -e "  ${CYAN}Installed :${NC} ${BOLD}v${_INSTALLED_NPM_VER}${NC}  ${_NPM_STATUS_NOTE}"
fi
echo -e "  ${CYAN}Install   :${NC} ${NPM_HOME}"
echo -e "  ${CYAN}Data      :${NC} ${NPM_DATA}"
echo -e "  ${CYAN}Database  :${NC} SQLite (${NPM_DATA}/database.sqlite)"
echo -e "  ${CYAN}Service   :${NC} ${NPM_SERVICE}"
echo -e "  ${CYAN}Memory    :${NC} ${_TOTAL_RAM_MB} MB   ${CYAN}Minimum   :${NC} ${BOLD}2048 MB (2 GB)${NC}"
echo ""
if [[ "${_TOTAL_RAM_MB}" -gt 0 && "${_TOTAL_RAM_MB}" -lt 2048 ]]; then
    # v1.1.19: detect existing swap; offer to auto-create more if needed.
    _TOTAL_SWAP_MB=$(awk '/SwapTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo "0")
    _RAM_GAP=$(( 2048 - _TOTAL_RAM_MB ))
    _SWAP_TARGET=$(( 2048 + 512 - _TOTAL_RAM_MB ))
    [[ ${_SWAP_TARGET} -lt 1024 ]] && _SWAP_TARGET=1024

    echo -e "  ${RED}${BOLD}WARNING: This system has ${_TOTAL_RAM_MB} MB RAM.${NC}"
    echo -e "  ${RED}The frontend build requires at least 2 GB of memory${NC} (RAM + swap)."
    echo -e "  ${DIM}Current swap: ${_TOTAL_SWAP_MB} MB. Gap to 2 GB: ${_RAM_GAP} MB.${NC}"
    echo ""

    NPM_AUTOSWAP="${NPM_AUTOSWAP:-auto}"
    _SHOULD_CREATE_SWAP=false

    case "${NPM_AUTOSWAP}" in
        false)
            : ;;
        true)
            _SHOULD_CREATE_SWAP=true ;;
        auto|*)
            if [[ "${_TOTAL_SWAP_MB}" -ge "${_RAM_GAP}" ]]; then
                info "Existing swap (${_TOTAL_SWAP_MB} MB) already covers the gap ${G_DASH} no extra swap needed."
            elif [[ -t 0 ]]; then
                echo -e "  ${YELLOW}Recommended:${NC} create ${_SWAP_TARGET} MB swap file at ${NPM_SWAPFILE:-/swapfile} (override path with NPM_SWAPFILE)."
                read -rp "  Create swap file now? [Y/n]: " _SWAP_CONFIRM || true
                if [[ ! "${_SWAP_CONFIRM,,}" =~ ^(n|no)$ ]]; then
                    _SHOULD_CREATE_SWAP=true
                fi
            else
                warn "Non-interactive mode: NOT auto-creating swap. Set NPM_AUTOSWAP=true to force."
            fi ;;
    esac

    if ${_SHOULD_CREATE_SWAP}; then
        if ! _create_swap "${_SWAP_TARGET}"; then
            warn "Swap creation failed ${G_DASH} build may run out of memory."
        fi
        echo ""
    fi

    # If we still don't have enough memory after the swap step, ask before proceeding.
    _POST_SWAP_TOTAL=$(( _TOTAL_RAM_MB + $(awk '/SwapTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0) ))
    if [[ ${_POST_SWAP_TOTAL} -lt 2048 ]]; then
        warn "Total memory after swap step is still ${_POST_SWAP_TOTAL} MB (< 2 GB). Build may OOM."
        if [[ -t 0 ]]; then
            read -rp "  Continue anyway? [y/N]: " _RAM_CONFIRM || true
            [[ "${_RAM_CONFIRM,,}" == "y" || "${_RAM_CONFIRM,,}" == "yes" ]] || { echo ""; echo "  Aborted."; exit 1; }
            echo ""
        fi
    fi
fi

# ---------------------------------------------------------------------------
# Root check
# ---------------------------------------------------------------------------
[[ $EUID -ne 0 ]] && die "This script must be run as root."

# Verify supported OS: Debian or Ubuntu
# CRITICAL: grep exits 1 when the pattern is not found.  Under set -euo pipefail
# that kills the script silently.  All grep calls here MUST have || true so that
# a missing field (e.g. Debian has no ID_LIKE line) is treated as empty, not fatal.
_OS_ID=$(grep -oP '(?<=^ID=)\w+' /etc/os-release 2>/dev/null || true)
_OS_ID=$(echo "${_OS_ID}" | tr '[:upper:]' '[:lower:]')
_OS_LIKE=$(grep -oP '(?<=^ID_LIKE=)[^\n]+' /etc/os-release 2>/dev/null || true)
_OS_LIKE=$(echo "${_OS_LIKE}" | tr '[:upper:]' '[:lower:]')
_OS_CODENAME=$(grep -oP '(?<=VERSION_CODENAME=)\w+' /etc/os-release 2>/dev/null || true)
_OS_PRETTY=$(grep PRETTY_NAME /etc/os-release 2>/dev/null | cut -d= -f2 | tr -d '"' || true)

if [[ "${_OS_ID}" == "debian" ]] || [[ "${_OS_ID}" == "ubuntu" ]] ||    [[ "${_OS_LIKE}" == *"debian"* ]]; then
    info "Detected OS: ${_OS_PRETTY:-unknown} (${_OS_CODENAME:-unknown})"
elif _is_alpine; then
    info "Detected OS: ${_OS_PRETTY:-unknown}"
else
    die "Unsupported OS: ${_OS_PRETTY:-unknown}. This script supports Debian, Ubuntu and Alpine."
fi

# Debian 12 (bookworm) ships nginx 1.22.1, which predates the `http2 on/off`
# directives (introduced in nginx 1.25.1). NPM's _listen.conf template emits
# them unconditionally, so on bookworm we will patch the template later in
# Step 6 to remove the block. Warn the user up front so the change isn't a
# surprise. Reported in #3.
if [[ "${_OS_CODENAME}" == "bookworm" && "${NPM_NGINX_SOURCE}" == "distro" ]]; then
    warn "Debian 12 (bookworm) ships nginx 1.22.1 ${G_DASH} installer will patch NPM's _listen.conf to remove the unsupported http2 on/off directive (HTTP/2 toggle in the UI will be inert)."
fi

# ---------------------------------------------------------------------------
}  # end _show_splash_and_preflight
_show_splash_and_preflight

# >>> SECTION: _select_install_mode >>>
_select_install_mode() {
# Installation mode selection
# ---------------------------------------------------------------------------
# Detect whether an existing install is present
_HAS_SERVICE=false
_HAS_HOME=false
_HAS_DB=false
_svc_active "${NPM_SERVICE}" && _HAS_SERVICE=true
[[ -d "${NPM_HOME}/backend" ]]            && _HAS_HOME=true
[[ -f "${NPM_DATA}/database.sqlite" ]]    && _HAS_DB=true

if [[ -z "${INSTALL_MODE}" ]]; then
    if ${_HAS_SERVICE} || ${_HAS_HOME}; then
        # ── Existing installation detected ──────────────────────────────────
        echo ""
        echo -e "  ${BOLD}${YELLOW}Existing Nginx Proxy Manager installation detected${NC}"
        echo ""
        if ${_HAS_SERVICE}; then
            _infoline "${GREEN}" "${G_OK_DOT}" "Service"  "running"
        else
            _infoline "${RED}"   "${G_OK_DOT}" "Service"  "stopped"
        fi
        _infoline "${CYAN}" "${G_OK_DOT}" "Home dir" "${NPM_HOME}"
        if ${_HAS_DB}; then
            DB_SIZE=$(du -sh "${NPM_DATA}/database.sqlite" 2>/dev/null | cut -f1)
            _infoline "${CYAN}" "${G_OK_DOT}" "Database" "${NPM_DATA}/database.sqlite (${DB_SIZE})"
        else
            _infoline "${DIM}"  "${G_NF_DOT}" "Database" "not found"
        fi
        echo ""   
        echo ""
        echo -e "  ${BOLD}Select an option:${NC}"
        echo ""
        echo -e "  ${BOLD}${RED}1)${NC} ${BOLD}Fresh install${NC}  ${G_DASH} Full reinstall, ${RED}wipes database${NC} (clean slate)"
        echo -e "  ${BOLD}${YELLOW}2)${NC} ${BOLD}Update/reinstall${NC} ${G_DASH} Reinstall NPM, ${GREEN}database preserved${NC}"
        echo -e "  ${BOLD}${GREEN}3)${NC} ${BOLD}Verify install${NC}  ${G_DASH} Run health checks on the current installation"
        echo -e "  ${BOLD}${DIM}q)${NC} ${DIM}Quit${NC}"
        echo ""
        if [[ -t 0 ]]; then
            read -rp "  Choice [1/2/3/q]: " _CHOICE || true
        else
            _CHOICE=""
            warn "Non-interactive mode with existing install detected ${G_DASH} aborting for safety."
            warn "Use --fresh, --update, or --verify flags for non-interactive execution."
            exit 1
        fi
        echo ""
        case "${_CHOICE}" in
            1) INSTALL_MODE="fresh"  ;;
            2) INSTALL_MODE="update" ;;
            3) INSTALL_MODE="verify" ;;
            q|Q|"") info "Aborted."; exit 0 ;;
            *) die "Invalid choice: ${_CHOICE}" ;;
        esac
    else
        # ── No existing installation ─────────────────────────────────────────
        echo -e "  ${GREEN}No existing installation found ${G_DASH} proceeding with fresh install.${NC}"
        echo ""
        INSTALL_MODE="fresh"
    fi
fi

info "Mode: ${BOLD}${INSTALL_MODE}${NC}"

# ---------------------------------------------------------------------------
}  # end _select_install_mode
_select_install_mode

# >>> SECTION: _select_verbosity >>>
_select_verbosity() {
# Verbose mode question (only if not set via CLI flag and not verify mode)
# ---------------------------------------------------------------------------
if [[ "${INSTALL_MODE}" != "verify" ]]; then
    # Skip verbosity prompt when stdin is not a terminal (piped/non-interactive).
    # 'read' returns exit code 1 on EOF which kills the script under set -e.
    if [[ -t 0 ]]; then
        echo ""
        echo -e "  ${BOLD}Output verbosity:${NC}"
        echo -e "  ${BOLD}${GREEN}1)${NC} Quiet ${DIM}(default)${NC}  ${G_DASH} Show main steps only"
        echo -e "  ${BOLD}${CYAN}2)${NC} Verbose          ${G_DASH} Show all output from every step"
        echo ""
        read -rp "  Verbosity [1/2, default=1]: " _VERB_CHOICE || true
        case "${_VERB_CHOICE}" in
            2) VERBOSE=true;  echo -e "  ${CYAN}Verbose mode enabled.${NC}" ;;
            *) VERBOSE=false; echo -e "  ${DIM}Quiet mode ${G_DASH} only main steps will be shown.${NC}" ;;
        esac
        echo ""
    else
        info "Non-interactive mode ${G_DASH} using quiet output (pass --verbose to override)."
    fi
fi

# ---------------------------------------------------------------------------
}  # end _select_verbosity
_select_verbosity

# >>> SECTION: _run_verify_mode >>>
_run_verify_mode() {
# ── VERIFY mode — full installation health dashboard ────────────────────────
# ---------------------------------------------------------------------------
if [[ "${INSTALL_MODE}" == "verify" ]]; then
    _PASS=0; _FAIL=0; _WARN=0
    _pok()  { echo -e "  ${GREEN}[PASS]${NC} $*"; (( _PASS += 1 )) || true; }
    _pfail(){ echo -e "  ${RED}[FAIL]${NC} $*"; (( _FAIL += 1 )) || true; }
    _pwarn(){ echo -e "  ${YELLOW}[WARN]${NC} $*"; (( _WARN += 1 )) || true; }
    _sect() { echo ""; echo -e "${BOLD}${G_HBAR}${G_HBAR} $* ${G_HBAR}${G_HBAR}${NC}"; }

    # Cache host IP once for all verify output
    HOST_IP=$(_host_ip)

    echo ""
    echo -e "${BOLD}${CYAN}${G_TL2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_TR2}${NC}"
    echo -e "${BOLD}${CYAN}${G_VBAR2}   Nginx Proxy Manager ${G_DASH} Installation Verification            ${G_VBAR2}${NC}"
    echo -e "${BOLD}${CYAN}${G_BL2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_BR2}${NC}"
    echo -e "  ${DIM}Host: $(hostname)   IP: ${HOST_IP}   $(date '+%Y-%m-%d %H:%M:%S')${NC}"

    # ── Services ─────────────────────────────────────────────────────────────
    _sect "Services"
    if _svc_active "${NPM_SERVICE}"; then
        if _is_alpine; then
            _NPM_PID=$(pgrep -f "node index.js" | head -1 || true)
            _NPM_MEM=$(awk '/VmRSS/ {print $2*1024}' "/proc/${_NPM_PID:-0}/status" 2>/dev/null || true)
            _NPM_UP=$(ps -o lstart= -p "${_NPM_PID:-0}" 2>/dev/null || true)
        else
            _NPM_PID=$(systemctl show -p MainPID "${NPM_SERVICE}" 2>/dev/null | cut -d= -f2)
            _NPM_MEM=$(systemctl show -p MemoryCurrent "${NPM_SERVICE}" 2>/dev/null | cut -d= -f2)
            _NPM_UP=$(systemctl show -p ActiveEnterTimestamp "${NPM_SERVICE}" 2>/dev/null | cut -d= -f2)
        fi
        # MemoryCurrent can be empty or non-numeric before the service is fully running.
        # set -e does NOT catch errors inside $(( )) but non-numeric operands DO kill the script.
        if [[ "${_NPM_MEM}" =~ ^[0-9]+$ ]]; then
            _NPM_MEM_MB=$(( _NPM_MEM / 1024 / 1024 ))
        else
            _NPM_MEM_MB="?"
        fi
        _pok  "nginx-proxy-manager  active  PID=${_NPM_PID}  MEM=${_NPM_MEM_MB}MB"
        echo -e "       ${DIM}since: ${_NPM_UP}${NC}"
    else
        _pfail "nginx-proxy-manager  NOT running"
        echo  "       ${G_ARROW} run: $(_svc_hint start "${NPM_SERVICE}")"
    fi
    if _svc_enabled "${NPM_SERVICE}"; then
        _pok  "nginx-proxy-manager  enabled (auto-starts on reboot)"
    else
        _pwarn "nginx-proxy-manager  NOT enabled ${G_DASH} won't start after reboot"
    fi
    if _svc_active nginx; then
        _NGINX_V=$(nginx -v 2>&1 | grep -oP 'nginx/[\d.]+' || echo "nginx")
        if ! _is_alpine; then
            _nginx_is_org && _NGINX_V+=", nginx.org" || _NGINX_V+=", ${_OS_ID:-os} package"
        fi
        _pok  "nginx                active  (${_NGINX_V})"
        # v1.3.5: nginx security fixes (e.g. nginx2root, fixed in 1.30.7/1.31.9)
        _NGINX_RUN=$(nginx -v 2>&1 | grep -oP '[\d]+\.[\d]+\.[\d]+' | head -1 || true)
        _NGINX_UPG=""
        if _is_alpine; then
            _NGINX_UPG=$(apk list -u nginx 2>/dev/null | grep -oP '^nginx-\K[0-9.]+' | head -1 || true)
        else
            _NGINX_UPG=$(apt-cache policy nginx 2>/dev/null | awk '/Installed:/{i=$2} /Candidate:/{c=$2} END{if(i!=c && c!="(none)") print c}' || true)
        fi
        # stable is only compared on the same minor line (distro backports differ)
        _NGINX_ST=$(_nginx_stable_ver)
        [[ "${_NGINX_ST%.*}" == "${_NGINX_RUN%.*}" ]] || _NGINX_ST=""
        if [[ -n "${_NGINX_UPG}" ]]; then
            _pwarn "nginx security       ${_NGINX_RUN} running, package ${_NGINX_UPG} available ${G_DASH} run --update"
        elif [[ -n "${_NGINX_ST}" && -n "${_NGINX_RUN}" ]] && _ver_lt "${_NGINX_RUN}" "${_NGINX_ST}"; then
            _pwarn "nginx security       ${_NGINX_RUN} is below stable ${_NGINX_ST} ${G_DASH} run --update (or wait for the package)"
        else
            _pok  "nginx security       ${_NGINX_RUN:-?} is the newest available package"
        fi
    else
        _pfail "nginx                NOT running"
    fi
    if _svc_enabled nginx; then
        _pok  "nginx                enabled (auto-starts on reboot)"
    else
        _pwarn "nginx                NOT enabled ${G_DASH} won't start after reboot"
        echo  "       ${G_ARROW} run: $(_is_alpine && echo "rc-update add nginx default" || echo "systemctl enable nginx")"
    fi
    if nginx -t &>/dev/null 2>&1; then
        _pok  "nginx config         syntax OK"
    else
        _pfail "nginx config         FAILED ${G_DASH} run: nginx -t"
    fi

    # ── Network ──────────────────────────────────────────────────────────────
    # NOTE: All API checks go through nginx on port ${ADMIN_PORT}, NOT port 3000 directly.
    # nginx: /api/ -> proxy_pass http://127.0.0.1:3000/ (strips /api/ prefix).
    # Hitting 127.0.0.1:3000/api/ sends /api/ to Node which has no such route -> 404.
    _sect "Network & API"

    # Backend process: check port 3000 is bound (ss is reliable, no HTTP path issues)
    if ss -tlnp 2>/dev/null | grep -q ':3000 '; then
        _pok  "backend process      port 3000 bound (Node.js backend listening)"
    else
        _pfail "backend process      port 3000 NOT bound ${G_DASH} Node.js backend not running"
    fi

    # API health — try via nginx first, fall back to direct backend check
    _API_RESP=$(curl -sf --max-time 4 "http://127.0.0.1:${ADMIN_PORT}/api/" 2>/dev/null || echo "{}")
    _API_STATUS=$(echo "${_API_RESP}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('status','?'))" 2>/dev/null || echo "ERR")
    if [[ "${_API_STATUS}" == "OK" ]]; then
        _pok  "backend API          http://127.0.0.1:${ADMIN_PORT}/api/ -> {status:OK}"
    else
        # nginx may be down — check backend directly on port 3000
        _API_DIRECT=$(curl -sf --max-time 4 "http://127.0.0.1:3000/" 2>/dev/null || echo "{}")
        _API_DIRECT_STATUS=$(echo "${_API_DIRECT}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('status','?'))" 2>/dev/null || echo "ERR")
        if [[ "${_API_DIRECT_STATUS}" == "OK" ]]; then
            _pwarn "backend API          responding on :3000 directly but NOT via nginx port ${ADMIN_PORT} ${G_DASH} nginx is down"
            echo  "       ${G_ARROW} run: $(_svc_hint start nginx)"
        else
            _pfail "backend API          not responding on port ${ADMIN_PORT} or :3000 directly (nginx down + backend issue)"
        fi
    fi

    # Admin UI (nginx serves React SPA)
    _UI_HTTP=$(curl -s -o /dev/null -w "%{http_code}" --max-time 4 "http://127.0.0.1:${ADMIN_PORT}/" 2>/dev/null || echo "000")
    _UI_CT=$(curl -s -I --max-time 4 "http://127.0.0.1:${ADMIN_PORT}/" 2>/dev/null | grep -i "^content-type" | tr -d '\r' | head -1 || true)
    if [[ "${_UI_HTTP}" =~ ^[23] ]]; then
        _pok  "admin UI             http://${HOST_IP}:${ADMIN_PORT}/ -> HTTP ${_UI_HTTP}"
    else
        _pfail "admin UI             port ${ADMIN_PORT} not responding (HTTP ${_UI_HTTP})"
    fi
    if echo "${_UI_CT}" | grep -qi "text/html"; then
        _pok  "admin UI             serving HTML (React SPA)"
    else
        _pwarn "admin UI             unexpected content-type: ${_UI_CT}"
    fi

    # Version check via nginx -> backend -> GitHub API
    _VER_RESP=$(curl -sf --max-time 8 "http://127.0.0.1:${ADMIN_PORT}/api/version/check" 2>/dev/null || echo "{}")
    _VER_CURRENT=$(echo "${_VER_RESP}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('current','?'))" 2>/dev/null || echo "?")
    _VER_LATEST=$(echo "${_VER_RESP}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('latest','?'))" 2>/dev/null || echo "?")
    _VER_UPDATE=$(echo "${_VER_RESP}" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d.get('update_available',False))" 2>/dev/null || echo "?")
    if [[ "${_VER_CURRENT}" != "?" && "${_VER_CURRENT}" != "null" && "${_VER_CURRENT}" != "v?" ]]; then
        if [[ "${_VER_UPDATE}" == "False" || "${_VER_UPDATE}" == "false" ]]; then
            _pok  "version              current=${_VER_CURRENT}  latest=${_VER_LATEST}  up to date"
        else
            _pwarn "version              current=${_VER_CURRENT}  latest=${_VER_LATEST}  update available"
        fi
    else
        _pwarn "version              could not reach GitHub API (offline?)"
    fi
    # ── Setup state ──────────────────────────────────────────────────────────
    # API: {"setup": true}  = setup wizard still needed (no admin account yet)
    #      {"setup": false} = setup complete (admin account exists, wizard closed)
    _sect "Setup State"
    _SETUP_RESP=$(curl -sf --max-time 4 "http://127.0.0.1:${ADMIN_PORT}/api/" 2>/dev/null         | python3 -c "import sys,json; d=json.load(sys.stdin); print('setup_done' if d.get('setup') else 'setup_needed')"         2>/dev/null || echo "unknown")
    if [[ "${_SETUP_RESP}" == "setup_done" ]]; then
        _pok  "admin account        created ${G_DASH} setup wizard complete"
    elif [[ "${_SETUP_RESP}" == "setup_needed" ]]; then
        _pwarn "admin account        NOT created yet ${G_DASH} visit http://${HOST_IP}:${ADMIN_PORT}/ to set up"
    else
        _pwarn "admin account        could not determine setup state"
    fi

    # ── File system ──────────────────────────────────────────────────────────
    _sect "File System"
    [[ -f "${NPM_HOME}/backend/index.js" ]]         && _pok  "backend              ${NPM_HOME}/backend/index.js"         || _pfail "backend              index.js MISSING at ${NPM_HOME}/backend/"
    [[ -f "${NPM_HOME}/frontend/index.html" ]]         && _pok  "frontend             ${NPM_HOME}/frontend/index.html"         || _pfail "frontend             index.html MISSING ${G_DASH} UI will not load"
    [[ -d "${NPM_HOME}/frontend/lang" ]]         && { _LANG_COUNT=$(ls "${NPM_HOME}/frontend/lang/"*.json 2>/dev/null | wc -l)
             _pok  "locales              ${NPM_HOME}/frontend/lang/ (${_LANG_COUNT} files)"; }         || _pwarn "locales              lang/ missing ${G_DASH} UI may show raw i18n keys"
    if [[ -f "${NPM_DATA}/database.sqlite" ]]; then
        _DB_SIZE=$(du -sh "${NPM_DATA}/database.sqlite" 2>/dev/null | cut -f1)
        _pok  "database             ${NPM_DATA}/database.sqlite (${_DB_SIZE})"
    else
        _pfail "database             ${NPM_DATA}/database.sqlite MISSING"
    fi
    _pok  "data dir             ${NPM_DATA}/logs $(du -sh ${NPM_DATA}/logs 2>/dev/null | cut -f1 || echo '')"
    [[ -f "${NPM_HOME}/backend/config/production.json" ]]         && _pok  "config               production.json present"         || _pfail "config               production.json MISSING"

    # ── Native modules ───────────────────────────────────────────────────────
    _sect "Native Modules"
    if ( cd "${NPM_HOME}/backend" && node -e "require('bcrypt')" &>/dev/null ); then
        _pok  "bcrypt               loads OK (password hashing)"
    else
        _pfail "bcrypt               FAILED to load ${G_DASH} backend will crash on login"
    fi
    # SQLite driver detection — the original used `for ... done || _pfail`
    # which never fires when the loop runs to completion. Use an explicit flag.
    _SQLITE_OK=false
    for _sq in better-sqlite3 sqlite3; do
        if ( cd "${NPM_HOME}/backend" && node -e "require('${_sq}')" &>/dev/null ); then
            _pok  "${_sq}      loads OK (database driver)"
            _SQLITE_OK=true
            break
        fi
    done
    ${_SQLITE_OK} || _pfail "sqlite               no SQLite driver loads (better-sqlite3 or sqlite3)"

    # ── Configuration ────────────────────────────────────────────────────────
    _sect "Configuration"
    _PROD="${NPM_HOME}/backend/config/production.json"
    if [[ -f "${_PROD}" ]]; then
        _DB_CLIENT=$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d['database']['knex']['client'])" "${_PROD}" 2>/dev/null || echo "?")
        _DB_FILE=$(python3 -c "import json,sys; d=json.load(open(sys.argv[1])); print(d['database']['knex']['connection']['filename'])" "${_PROD}" 2>/dev/null || echo "?")
        if [[ "${_DB_CLIENT}" == "better-sqlite3" ]]; then
            _pok  "db client            ${_DB_CLIENT} (isSqlite()=true ${G_ARROW} uses datetime('now'))"
        else
            _pfail "db client            '${_DB_CLIENT}' ${G_DASH} must be 'better-sqlite3' or NOW() errors occur"
        fi
        _pok  "db file              ${_DB_FILE}"
    fi
    grep -q 'proxy_pass.*127.0.0.1:3000' /etc/nginx/nginx.conf 2>/dev/null         && _pok  "nginx proxy          port ${ADMIN_PORT} ${G_ARROW} :3000 present"         || _pfail "nginx proxy          port ${ADMIN_PORT} ${G_ARROW} :3000 missing in nginx.conf"

    # Certbot virtualenv — required for DNS challenge certificate requests
    if [[ -f "/opt/certbot/bin/activate" ]]; then
        # v1.3.11: read the "certbot X.Y.Z" line (cryptography 51 warnings come first)
        _CB_VER=$(/opt/certbot/bin/certbot --version 2>&1 | sed -n 's/^certbot \([0-9.]*\).*/\1/p')
        _pok  "certbot venv         /opt/certbot (v${_CB_VER}) ${G_DASH} DNS plugins will install correctly"
        # v1.3.5: certbot behind PyPI, or broken plugin deps after an upgrade
        _CB_PYPI=$(curl -fsS --max-time 10 https://pypi.org/pypi/certbot/json 2>/dev/null \
            | python3 -c "import sys,json; print(json.load(sys.stdin)['info']['version'])" 2>/dev/null || true)
        if [[ -n "${_CB_PYPI}" && -n "${_CB_VER}" ]] && _ver_lt "${_CB_VER}" "${_CB_PYPI}"; then
            _pwarn "certbot version      v${_CB_VER}, PyPI has v${_CB_PYPI} ${G_DASH} run --update"
        elif [[ -n "${_CB_PYPI}" ]]; then
            _pok  "certbot version      v${_CB_VER} is the latest release"
        fi
        if _CB_CHK=$(/opt/certbot/bin/pip check 2>&1); then
            _pok  "certbot packages     pip check OK ($(/opt/certbot/bin/pip list 2>/dev/null | { grep -c '^certbot-dns' || true; }) DNS plugin(s))"
        else
            _pwarn "certbot packages     pip check: $(echo "${_CB_CHK}" | head -2 | tr '\n' ' ')"
        fi
    else
        _pfail "certbot venv         /opt/certbot MISSING ${G_DASH} DNS challenge cert requests will fail"
        echo  "       ${G_ARROW} run: python3 -m venv /opt/certbot && /opt/certbot/bin/pip install certbot"
    fi

    # Check Docker rootfs include files — required for proxy host config generation
    _MISS=0
    _INCS=(proxy.conf block-exploits.conf force-ssl.conf ssl-ciphers.conf)
    if grep -qs 'proxy-variables.conf' /etc/nginx/nginx.conf; then _INCS+=(proxy-variables.conf); fi
    for _INC in "${_INCS[@]}"; do
        [[ ! -f "/etc/nginx/conf.d/include/${_INC}" ]] && {
            _pfail "nginx include /etc/nginx/conf.d/include/${_INC} MISSING ${G_DASH} proxy hosts will not write nginx configs"
            _MISS=$(( _MISS + 1 ))
        }
    done
    [[ ${_MISS} -eq 0 ]] && _pok "nginx conf.d/include files present (proxy.conf, block-exploits.conf, etc.)"

    # nginx -t — if this fails, proxy host config creation silently rolls back
    if nginx -t &>/dev/null 2>&1; then
        _pok  "nginx -t syntax OK (proxy host config creation will succeed)"
    else
        _pfail "nginx -t FAILED ${G_DASH} proxy host config creation will silently roll back (run: nginx -t)"
    fi

    # v1.3.2: worker-written dirs, worker-read paths, leftover temp files
    _NGX_U=$(_nginx_worker_user)
    _BAD=0; _WDIRS=""
    while read -r _d; do
        [[ -d "${_d}" ]] || continue
        _WDIRS+="${_d} "
        _BAD=$(( _BAD + $(find "${_d}" ! -user "${_NGX_U}" 2>/dev/null | wc -l || true) ))
    done < <(_nginx_worker_dirs)
    if [[ ${_BAD} -eq 0 ]]; then
        _pok  "nginx temp dirs      owned by ${_NGX_U} (client body, proxy, cache)"
    else
        _pfail "nginx temp dirs      ${_BAD} entries not owned by ${_NGX_U} ${G_DASH} large uploads fail with 500"
        echo  "       ${G_ARROW} run: chown -R ${_NGX_U}:${_NGX_U} ${_WDIRS}"
    fi
    _UNREAD=""
    while read -r _p; do
        [[ -e "${_p}" ]] || continue
        su -s /bin/sh "${_NGX_U}" -c "test -r '${_p}' && { test ! -d '${_p}' || test -x '${_p}'; }" 2>/dev/null \
            || _UNREAD+="${_p} "
    done < <(nginx -T 2>/dev/null | awk '$1~/^(root|alias|auth_basic_user_file)$/ && $2!~/\$/ {sub(/;$/,"",$2); print $2}' | sort -u || true)
    if [[ -z "${_UNREAD}" ]]; then
        _pok  "nginx read paths     web roots + access lists readable by ${_NGX_U}"
    else
        _pfail "nginx read paths     not readable by ${_NGX_U}: ${_UNREAD}${G_DASH} 403/500 on those hosts"
    fi
    _STALE=$(_stale_temp_files | wc -l || true)
    if [[ ${_STALE} -eq 0 ]]; then
        _pok  "nginx temp files     no leftovers"
    else
        _pwarn "nginx temp files     ${_STALE} leftover file(s) older than a day ${G_DASH} removed by --update"
    fi
    if [[ -n "$(find "${NPM_DATA}/nginx/temp" -maxdepth 0 -perm -o+w 2>/dev/null || true)" ]]; then
        _pwarn "${NPM_DATA}/nginx/temp  world-writable ${G_DASH} nginx includes *.conf from it (run: chmod 755 ${NPM_DATA}/nginx/temp)"
    fi
    _LEFT=$( { find /tmp -maxdepth 1 \( -name .pnpm-store -o -name "${NPM_TMP##*/}" \); find /tmp -maxdepth 1 -name 'npm-*' -mmin +1440; } 2>/dev/null | sort -u || true)
    if [[ -z "${_LEFT}" ]]; then
        _pok  "installer temp       nothing left in /tmp"
    else
        # shellcheck disable=SC2086
        _pwarn "installer temp       $(echo "${_LEFT}" | wc -l) leftover(s) in /tmp ($(du -shc ${_LEFT} 2>/dev/null | tail -1 | cut -f1)) ${G_DASH} removed by --update"
    fi

    # v1.3.3: configs nginx rejected (NPM renames them .err, the host is offline)
    _ERRS=$(find "${NPM_DATA}/nginx" -mindepth 2 -maxdepth 2 -name '*.err' 2>/dev/null | sort || true)
    if [[ -z "${_ERRS}" ]]; then
        _pok  "host configs         none rejected by nginx (.err)"
    else
        _pwarn "host configs         $(echo "${_ERRS}" | wc -l) rejected by nginx, those hosts are offline: $(echo "${_ERRS}" | sed "s#${NPM_DATA}/nginx/##" | tr '\n' ' ')"
        echo  "       ${G_ARROW} fix the host in the UI (often Advanced config) and save it again"
    fi
    # shellcheck disable=SC2016  # literal $ in the regex
    _HSTS_OLD=$(grep -l 'map \$scheme \$hsts_header ' "${NPM_DATA}"/nginx/*/*.conf "${NPM_HOME}/backend/templates/_hsts_map.conf" 2>/dev/null | wc -l || true)
    if ! grep -q 'Strict-Transport-Security' "${NPM_HOME}/backend/templates/_hsts.conf" 2>/dev/null; then
        _pfail "HSTS                 template _hsts.conf has no Strict-Transport-Security ${G_DASH} new hosts lose HSTS (run --update)"
    elif [[ ${_HSTS_OLD} -eq 0 ]]; then
        _pok  "HSTS                 Sub-domains set per host"
    else
        _pwarn "HSTS                 global \$hsts_header in ${_HSTS_OLD} file(s) ${G_DASH} one host's Sub-domains setting applies to all (run --update)"
    fi
    # v1.3.10: CDN ranges trusted for X-Real-IP only on request (#6081)
    if grep -q '^[[:space:]]*include /etc/nginx/conf.d/include/ip_ranges' /etc/nginx/nginx.conf 2>/dev/null; then
        if [[ "${NPM_CDN_REAL_IP}" == "yes" ]]; then
            _pok  "real IP              CDN ranges trusted (NPM_CDN_REAL_IP=yes)"
        else
            _pwarn "real IP              CDN ranges trusted for X-Real-IP ${G_DASH} clients can spoof their IP via a CDN (#6081, run --update)"
        fi
    else
        _pok  "real IP              only local subnets trusted for X-Real-IP"
    fi
    # v1.3.13: NPM_HIDE_SERVER
    if [[ -f "${HIDE_CONF}" ]]; then
        _SRV_HDR=$(curl -sI --max-time 5 "http://127.0.0.1:${ADMIN_PORT}/" 2>/dev/null | grep -i '^server:' | tr -d '\r' || true)
        if [[ -z "${_SRV_HDR}" ]]; then
            _pok  "Server header        hidden (NPM_HIDE_SERVER=yes)"
            if grep -q '^more_clear_headers.*X-Powered-By' "${HIDE_CONF}"; then
                _pok  "X-Powered-By         removed from backend responses"
            else
                _pwarn "X-Powered-By         still passed through from backends (run --update)"
            fi
        elif _nginx_is_org && [[ -x "${HM_TOOL}" ]]; then
            _pfail "Server header        still sent (${_SRV_HDR}) ${G_DASH} headers-more not loaded, run: ${HM_TOOL} build"
        else
            _pfail "Server header        still sent (${_SRV_HDR}) ${G_DASH} headers-more not loaded (run --update)"
        fi
        if curl -s --max-time 5 -H 'Host:' "http://127.0.0.1:${ADMIN_PORT}/" 2>/dev/null | grep -q '<center>nginx</center>'; then
            _pwarn "error pages          nginx's own error pages still show \"nginx\""
        else
            _pok  "error pages          no \"nginx\" on nginx's own error pages"
        fi
        if _nginx_is_org; then
            if [[ -f "${HM_APT}" && -x "${HM_TOOL}" ]]; then
                _pok  "headers-more         built for nginx $(cat "${HM_DIR}/ngx_http_headers_more_filter_module.so.version" 2>/dev/null || echo '?'), apt hook present"
            else
                _pwarn "headers-more         apt hook missing ${G_DASH} an nginx upgrade can break the module (run --update)"
            fi
        fi
        [[ "${NPM_HIDE_SERVER}" == no ]] && _pwarn "Server header        NPM_HIDE_SERVER=no ${G_DASH} run --update to show it again"
    # v1.3.14: report the off state too
    elif [[ "${NPM_HIDE_SERVER}" == yes ]]; then
        _pwarn "Server header        NPM_HIDE_SERVER=yes not applied yet ${G_DASH} run --update"
    else
        _pok  "Server header        \"nginx\" sent, no version (NPM_HIDE_SERVER=yes + --update hides it)"
    fi
    _TAR_V=$(find "${NPM_HOME}/backend/node_modules" -path '*/node_modules/tar/package.json' -exec grep -hm1 -oP '"version":\s*"\K[0-9.]+' {} + 2>/dev/null | sort -V | head -1 || true)
    if [[ -z "${_TAR_V}" ]]; then :
    elif _ver_lt "${_TAR_V}" 8.0.2; then
        _pwarn "backend tar          ${_TAR_V} has known CVEs (#6132) ${G_DASH} run --update"
    else
        _pok  "backend tar          ${_TAR_V}"
    fi
    # v1.3.5: NPM 2.17 login rate limit keys on X-NPM-Peer-Addr, trusted only with the secret
    if [[ -s "${PEER_SECRET_ENV}" && -s "${PEER_SECRET_CONF}" ]] && grep -q 'X-NPM-Peer-Addr' /etc/nginx/nginx.conf 2>/dev/null \
        && [[ "$(stat -c %a "${PEER_SECRET_ENV}")" == 600 ]]; then
        _pok  "peer secret          admin nginx ${G_ARROW} backend (login rate limit per client)"
    else
        _pwarn "peer secret          missing ${G_DASH} login rate limit is shared by all clients (run --update)"
    fi
    if [[ -x "${LE_RELOAD_HOOK}" ]]; then
        _pok  "cert reload hook     nginx reloads after renewals"
    else
        _pwarn "cert reload hook     missing ${G_DASH} renewed certs are not served until nginx reloads (run --update)"
    fi
    # v1.3.4: certbot lineages of certs deleted in NPM
    if [[ ! -x "${LE_PRUNE}" ]]; then
        _pwarn "certbot inactive     ${LE_PRUNE##*/} missing ${G_DASH} certs deleted in NPM are still renewed (run --update)"
    else
        _INACT=$("${LE_PRUNE}" --dry-run 2>/dev/null | tr '\n' ' ' || true)
        if [[ -z "${_INACT}" ]]; then
            _pok  "certbot inactive     no certs deleted in NPM left for certbot to renew"
        else
            _pwarn "certbot inactive     deleted in NPM but still renewed by certbot: ${_INACT}${G_DASH} run: ${LE_PRUNE}"
        fi
    fi

    # ── Environment ──────────────────────────────────────────────────────────
    # v1.1.15: catches "disk full / clock skew / db corrupt" issues that
    # otherwise surface as silent failures days later.
    _sect "Environment"
    # Disk free for each path the installer writes to
    for _path in / /opt "${NPM_DATA}" /var; do
        [[ -d "${_path}" ]] || continue
        _free_kb=$(df -k "${_path}" 2>/dev/null | tail -1 | awk '{print $4}')
        _free_human=$(df -h "${_path}" 2>/dev/null | tail -1 | awk '{print $4}')
        if   [[ ${_free_kb:-0} -lt 102400 ]]; then  _pfail "disk ${_path}        ${_free_human} free (< 100 MB)"
        elif [[ ${_free_kb:-0} -lt 1048576 ]]; then _pwarn "disk ${_path}        ${_free_human} free (< 1 GB)"
        else _pok  "disk ${_path}        ${_free_human} free"
        fi
    done

    # Time sync — cert validation breaks with a skewed clock
    _TIMESYNC_ACTIVE=false
    for _svc in chronyd systemd-timesyncd ntpd ntp; do
        if _svc_active "${_svc}"; then
            _pok "time sync           ${_svc} active"
            _TIMESYNC_ACTIVE=true
            break
        fi
    done
    # v1.1.28: containers get the clock from the host
    if ! ${_TIMESYNC_ACTIVE} && systemd-detect-virt -cq 2>/dev/null \
        && [[ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" == "yes" ]]; then
        _pok "time sync           synced by host ($(systemd-detect-virt -c))"
        _TIMESYNC_ACTIVE=true
    fi
    # Alpine has no systemd-detect-virt; LXC sets container= for PID 1
    if ! ${_TIMESYNC_ACTIVE} && _is_alpine && grep -qa 'container=' /proc/1/environ 2>/dev/null; then
        _pok "time sync           clock from host (container)"
        _TIMESYNC_ACTIVE=true
    fi
    ${_TIMESYNC_ACTIVE} || _pwarn "time sync           no chronyd/systemd-timesyncd/ntpd active ${G_DASH} cert validation may fail"

    # Database integrity + row counts (only if DB exists)
    if [[ -f "${NPM_DATA}/database.sqlite" ]]; then
        _INTEG=$(sqlite3 "${NPM_DATA}/database.sqlite" "PRAGMA integrity_check" 2>/dev/null | head -1 || true)
        if [[ "${_INTEG}" == "ok" ]]; then
            _pok "database integrity  PRAGMA integrity_check = ok"
        else
            _pfail "database integrity  ${_INTEG:-PRAGMA failed (DB locked or unreadable)}"
        fi
        _N_HOSTS=$(sqlite3 "${NPM_DATA}/database.sqlite" "SELECT COUNT(*) FROM proxy_host WHERE is_deleted=0" 2>/dev/null || echo "?")
        _N_USERS=$(sqlite3 "${NPM_DATA}/database.sqlite" "SELECT COUNT(*) FROM user WHERE is_deleted=0" 2>/dev/null || echo "?")
        _N_CERTS=$(sqlite3 "${NPM_DATA}/database.sqlite" "SELECT COUNT(*) FROM certificate WHERE is_deleted=0" 2>/dev/null || echo "?")
        _pok "db contents         ${_N_HOSTS} proxy hosts, ${_N_USERS} users, ${_N_CERTS} certificates"
    fi

    # ── External ─────────────────────────────────────────────────────────────
    # v1.1.15: confirms the host can actually do cert renewal.
    _sect "External"
    # Outbound HTTPS to Let'''s Encrypt API
    if curl -sf --max-time 5 -o /dev/null "https://acme-v02.api.letsencrypt.org/directory" 2>/dev/null; then
        _pok "Let'''s Encrypt API   reachable (cert renewal should succeed)"
    else
        _pwarn "Let'''s Encrypt API   NOT reachable ${G_DASH} check outbound HTTPS / DNS / firewall"
    fi

    # Per-cert expiry inside /etc/letsencrypt/live/<domain>/cert.pem
    # v1.2.1: skip npm-<id> certs that are deleted (or absent) in the NPM database
    if [[ -d /etc/letsencrypt/live ]]; then
        _CERT_FOUND=0
        _CERT_SKIPPED=""
        _ACTIVE_CERT_IDS=""
        # filter only when the query succeeds (a locked DB must not hide certs)
        if [[ -f "${NPM_DATA}/database.sqlite" ]] && command -v sqlite3 &>/dev/null \
            && _ids=$(sqlite3 "${NPM_DATA}/database.sqlite" "SELECT id FROM certificate WHERE is_deleted=0" 2>/dev/null); then
            _ACTIVE_CERT_IDS=" $(echo "${_ids}" | tr '\n' ' ')"
        fi
        while IFS= read -r _cert; do
            _domain=$(basename "$(dirname "${_cert}")")
            if [[ -n "${_ACTIVE_CERT_IDS}" && "${_domain}" =~ ^npm-([0-9]+)$ \
                && "${_ACTIVE_CERT_IDS}" != *" ${BASH_REMATCH[1]} "* ]]; then
                _CERT_SKIPPED+="${_domain} "
                continue
            fi
            _CERT_FOUND=$(( _CERT_FOUND + 1 ))
            _expiry=$(openssl x509 -enddate -noout -in "${_cert}" 2>/dev/null | cut -d= -f2)
            if [[ -z "${_expiry}" ]]; then
                _pwarn "cert ${_domain}      could not read expiry (openssl x509 failed)"
                continue
            fi
            _expiry_epoch=$(date -d "${_expiry}" +%s 2>/dev/null || echo 0)
            _now_epoch=$(date +%s)
            _days_left=$(( (_expiry_epoch - _now_epoch) / 86400 ))
            _expiry_human=$(date -d "${_expiry}" '+%Y-%m-%d' 2>/dev/null || echo "${_expiry}")
            if   [[ ${_days_left} -lt 0 ]];   then _pfail "cert ${_domain}      EXPIRED ${_days_left#-} days ago (${_expiry_human}) ${G_DASH} renew now"
            elif [[ ${_days_left} -lt 7 ]];   then _pfail "cert ${_domain}      expires in ${_days_left} days (${_expiry_human})"
            elif [[ ${_days_left} -lt 30 ]];  then _pwarn "cert ${_domain}      expires in ${_days_left} days (${_expiry_human})"
            else _pok  "cert ${_domain}      ${_days_left} days until expiry (${_expiry_human})"
            fi
        done < <(find /etc/letsencrypt/live -name 'cert.pem' 2>/dev/null)
        if [[ -n "${_CERT_SKIPPED}" ]]; then
            echo -e "       ${DIM}skipped (deleted in NPM): ${_CERT_SKIPPED% }${NC}"
        elif [[ ${_CERT_FOUND} -eq 0 ]]; then
            _pwarn "Let'''s Encrypt certs no /etc/letsencrypt/live/*/cert.pem found yet ${G_DASH} expected on a fresh install"
        fi
    fi

    # v1.3.3: the cert nginx serves must be the one on disk (a renewal without
    # a reload keeps serving the old one until it expires)
    if [[ -f "${NPM_DATA}/database.sqlite" ]] && command -v sqlite3 &>/dev/null; then
        _SRV_OK=0; _SRV_OLD=""
        while IFS='|' read -r _id _dom; do
            _crt=$(awk '$1=="ssl_certificate" {sub(/;$/,"",$2); print $2; exit}' "${NPM_DATA}/nginx/proxy_host/${_id}.conf" 2>/dev/null || true)
            [[ -n "${_crt}" && -r "${_crt}" && -n "${_dom}" ]] || continue
            _disk=$(openssl x509 -noout -serial -in "${_crt}" 2>/dev/null || true)
            _live=$(echo | timeout 5 openssl s_client -connect 127.0.0.1:443 -servername "${_dom}" 2>/dev/null \
                | openssl x509 -noout -serial 2>/dev/null || true)
            [[ -n "${_live}" ]] || continue
            if [[ "${_disk}" == "${_live}" ]]; then _SRV_OK=$(( _SRV_OK + 1 )); else _SRV_OLD+="${_dom} "; fi
        done < <(sqlite3 "${NPM_DATA}/database.sqlite" \
            "SELECT id, json_extract(domain_names,'\$[0]') FROM proxy_host WHERE is_deleted=0 AND enabled=1 AND certificate_id>0" 2>/dev/null || true)
        if [[ -n "${_SRV_OLD}" ]]; then
            _pfail "certs served         old cert still loaded for: ${_SRV_OLD}${G_DASH} run: $(_svc_hint reload nginx)"
        elif [[ ${_SRV_OK} -gt 0 ]]; then
            _pok  "certs served         ${_SRV_OK} host(s) serve the cert on disk"
        fi
    fi

    # v1.3.3: Node.js behind the latest security release of its major line
    _NODE_V=$(node --version 2>/dev/null || true)
    _NODE_SEC=$(curl -sf --max-time 5 https://nodejs.org/dist/index.json 2>/dev/null | python3 -c '
import json, sys
m = sys.argv[1].lstrip("v").split(".")[0]
for r in json.load(sys.stdin):
    if r["version"].startswith("v%s." % m) and r.get("security"):
        print(r["version"]); break' "${_NODE_V:-v0}" 2>/dev/null || true)
    if [[ -n "${_NODE_V}" && -n "${_NODE_SEC}" ]]; then
        if _ver_lt "${_NODE_V#v}" "${_NODE_SEC#v}"; then
            _pwarn "Node.js              ${_NODE_V} is below security release ${_NODE_SEC} ($(_is_alpine && echo "apk upgrade nodejs" || echo "apt-get install --only-upgrade nodejs"))"
        else
            _pok  "Node.js              ${_NODE_V} (latest security release ${_NODE_SEC})"
        fi
    fi

    # ── Summary ──────────────────────────────────────────────────────────────
    echo ""
    echo -e "${BOLD}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${NC}"
    _TOTAL=$(( _PASS + _FAIL + _WARN ))
    echo -e "  ${GREEN}${_PASS} passed${NC}  ${RED}${_FAIL} failed${NC}  ${YELLOW}${_WARN} warnings${NC}  / ${_TOTAL} total checks"
    echo ""
    if [[ ${_FAIL} -gt 0 ]]; then
        echo -e "  ${RED}${BOLD}${G_CROSS}  Installation has problems. See FAIL items above.${NC}"
        echo ""
        exit 1
    elif [[ ${_WARN} -gt 0 ]]; then
        echo -e "  ${YELLOW}${BOLD}${G_WARN_SYM}  Installation OK with warnings.${NC}"
    else
        echo -e "  ${GREEN}${BOLD}${G_CHECK}  All checks passed. NPM is healthy and fully operational.${NC}"
    fi
    echo ""
    echo -e "  ${CYAN}Admin Panel :${NC} ${BOLD}http://${HOST_IP}:${ADMIN_PORT}${NC}"
    echo -e "  ${CYAN}Version     :${NC} ${_VER_CURRENT}"
    echo ""

    # v1.1.11 (#5): offer a diagnostic bundle for issue submission.
    # Bundle = service journal tails, /data/logs/ tails, production.json,
    # backend package.json, system info. No secrets in any of these on a
    # default install — but printed prominently so the operator can review.
    if [[ -t 0 ]]; then
        read -rp "  Save diagnostic bundle to /var/backups/npm-diag-<ts>.tar.gz? [Y/n]: " _DIAG_CONFIRM || true
        if [[ ! "${_DIAG_CONFIRM,,}" =~ ^(n|no)$ ]]; then
            mkdir -p /var/backups 2>/dev/null || true
            _DIAG_DEST="/var/backups/npm-diag-$(date +%Y%m%d%H%M%S).tar.gz"
            _DIAG_TMP=$(mktemp -d /tmp/npm-diag.XXXXXX)
            mkdir -p "${_DIAG_TMP}"/{journal,logs,config}
            if _is_alpine; then
                tail -n 500 "/var/log/${NPM_SERVICE}.log" 2>/dev/null > "${_DIAG_TMP}/journal/npm-service.log" || true
                tail -n 200 /var/log/nginx/error.log 2>/dev/null > "${_DIAG_TMP}/journal/nginx.log" || true
            else
                journalctl -u "${NPM_SERVICE}" -n 500 --no-pager 2>/dev/null > "${_DIAG_TMP}/journal/npm-service.log" || true
                journalctl -u nginx -n 200 --no-pager 2>/dev/null > "${_DIAG_TMP}/journal/nginx.log" || true
            fi
            for _lg in "${NPM_DATA}"/logs/*.log; do
                [[ -f "${_lg}" ]] && tail -n 1000 "${_lg}" > "${_DIAG_TMP}/logs/$(basename ${_lg})" 2>/dev/null
            done
            [[ -f "${NPM_HOME}/backend/config/production.json" ]] && \
                cp "${NPM_HOME}/backend/config/production.json" "${_DIAG_TMP}/config/production.json"
            [[ -f "${NPM_HOME}/backend/package.json" ]] && \
                cp "${NPM_HOME}/backend/package.json" "${_DIAG_TMP}/config/package.json"
            nginx -T 2>/dev/null > "${_DIAG_TMP}/config/nginx-T.txt" || true
            {
                echo "installer-version: ${SCRIPT_VERSION}"
                echo "npm-version: ${_VER_CURRENT}"
                echo "node: $(node --version 2>/dev/null || echo not-installed)"
                echo "pnpm: $(pnpm --version 2>/dev/null || echo not-installed)"
                echo "nginx: $(nginx -v 2>&1 | head -1)"
                echo "certbot: $(/opt/certbot/bin/certbot --version 2>&1 | head -1)"
                echo "kernel: $(uname -a)"
                echo "os: $(grep PRETTY_NAME /etc/os-release | cut -d= -f2- | tr -d '\"' || echo unknown)"
                echo "ts: $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
            } > "${_DIAG_TMP}/system-info.txt"
            if tar -czf "${_DIAG_DEST}" -C "${_DIAG_TMP}" . 2>/dev/null; then
                log "Diagnostic bundle saved: ${_DIAG_DEST}"
                info "Review before sharing ${G_DASH} bundle contains journal tails + nginx -T output."
            else
                warn "Failed to assemble diagnostic bundle."
            fi
            rm -rf "${_DIAG_TMP}"
        fi
        echo ""
    fi
    exit 0
fi
# ---------------------------------------------------------------------------
}  # end _run_verify_mode
_run_verify_mode

# >>> SECTION: _prepare_for_install >>>
_prepare_for_install() {
# Pre-install actions based on mode
# ---------------------------------------------------------------------------
if [[ "${INSTALL_MODE}" == "fresh" ]]; then
    # v1.1.11 (#4): before nuking the DB, look for a previous DB backup.
    # If found, offer to restore — saves anyone who picked "fresh" by mistake.
    # Restore switches the flow to update mode so the new code is installed
    # over the restored database.
    _NEWEST_BAK=""
    if compgen -G "${NPM_DATA}/database.sqlite.bak.*" > /dev/null 2>&1; then
        _NEWEST_BAK=$(ls -1t "${NPM_DATA}"/database.sqlite.bak.* 2>/dev/null | head -1)
    fi
    if [[ -n "${_NEWEST_BAK}" && -t 0 ]]; then
        _BAK_DATE=$(stat -c '%y' "${_NEWEST_BAK}" 2>/dev/null | cut -d. -f1)
        echo ""
        info "Previous database backup detected:"
        info "  ${_NEWEST_BAK}"
        info "  mtime: ${_BAK_DATE}"
        read -rp "  Restore this backup instead of a fresh install? [y/N]: " _RESTORE_CONFIRM || true
        if [[ "${_RESTORE_CONFIRM,,}" == "y" || "${_RESTORE_CONFIRM,,}" == "yes" ]]; then
            cp "${_NEWEST_BAK}" "${NPM_DATA}/database.sqlite" \
                && log "Database restored from ${_NEWEST_BAK}" \
                || die "Restore failed ${G_DASH} refusing to continue"
            INSTALL_MODE="update"
            _HAS_DB=true
            info "Switched to --update flow with the restored database in place."
        fi
    fi
fi

# Re-check INSTALL_MODE in case #4 flipped us from fresh → update
if [[ "${INSTALL_MODE}" == "fresh" ]]; then
    if ${_HAS_DB}; then
        echo -e "${RED}${G_TL1}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_TR1}${NC}"
        echo -e "${RED}${G_VBAR1}  WARNING: Fresh install will permanently DELETE the database! ${G_VBAR1}${NC}"
        echo -e "${RED}${G_VBAR1}  All proxy hosts, SSL certificates, and users will be lost.  ${G_VBAR1}${NC}"
        echo -e "${RED}${G_BL1}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_HBAR}${G_BR1}${NC}"
        echo ""
        read -rp "  Type YES to confirm database wipe: " _DB_CONFIRM || true
        [[ "${_DB_CONFIRM}" == "YES" ]] || { info "Aborted ${G_DASH} database not touched."; exit 0; }
    fi
    # Stop and backup
    _svc stop "${NPM_SERVICE}" || true
    if [[ -f "${NPM_DATA}/database.sqlite" ]]; then
        DB_BACKUP="${NPM_DATA}/database.sqlite.bak.$(date +%Y%m%d%H%M%S)"
        cp "${NPM_DATA}/database.sqlite" "${DB_BACKUP}"
        [[ -f "${DB_BACKUP}" ]] || die "Database backup failed ${G_DASH} refusing to delete original"
        warn "Database backed up to: ${DB_BACKUP}"
        rm -f "${NPM_DATA}/database.sqlite"
        info "Database wiped ${G_DASH} starting fresh."
    fi
elif [[ "${INSTALL_MODE}" == "update" ]]; then
    # v1.1.9: do NOT stop the service here — defer until just before the
    # install swap in _step5_install_backend. The service stays up through
    # the frontend build (the longest phase), shrinking total downtime.
    if ${_HAS_DB}; then
        DB_BACKUP="${NPM_DATA}/database.sqlite.bak.$(date +%Y%m%d%H%M%S)"
        cp "${NPM_DATA}/database.sqlite" "${DB_BACKUP}"
        [[ -f "${DB_BACKUP}" ]] || die "Database backup failed ${G_DASH} refusing to proceed"
        log "Database backed up to: ${DB_BACKUP}"
    fi
    info "Database preserved ${G_DASH} update mode (service still running)."

    # v1.1.10 (#8): warn / prompt on minor or major version jumps.
    # `--update` auto-resolves "latest" from GitHub; a 2.13.x → 2.16.0
    # leap could carry schema or template changes the operator should
    # see before crossing. Read installed version from the package.json
    # we are about to replace.
    if [[ -f "${NPM_HOME}/backend/package.json" ]]; then
        _INSTALLED_VER=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1])).get('version','?'))" \
            "${NPM_HOME}/backend/package.json" 2>/dev/null || echo "?")
        if [[ "${_INSTALLED_VER}" != "?" && "${_INSTALLED_VER}" != "${NPM_VERSION}" ]]; then
            _IM=$(echo "${_INSTALLED_VER}" | cut -d. -f1-2)
            _NM=$(echo "${NPM_VERSION}"    | cut -d. -f1-2)
            # v1.1.11 (#1 + #6): minor/major jump — show release-notes summary,
            # then offer a three-way menu so the operator can pin/redirect
            # without re-running the script.
            while [[ "${_IM}" != "${_NM}" ]]; do
                echo ""
                warn "Version jump: installed v${_INSTALLED_VER} ${G_ARROW} resolved v${NPM_VERSION} crosses minor/major."
                # v1.1.11 (#1): fetch and show the Changes section from the
                # upstream release notes so the operator decides in-context.
                _REL_URL="https://github.com/NginxProxyManager/nginx-proxy-manager/releases/tag/v${NPM_VERSION}"
                _REL_API="https://api.github.com/repos/NginxProxyManager/nginx-proxy-manager/releases/tags/v${NPM_VERSION}"
                _REL_BODY=$(curl -sf --max-time 8 "${_REL_API}" 2>/dev/null || true)
                if [[ -n "${_REL_BODY}" ]]; then
                    echo ""
                    echo -e "  ${BOLD}${CYAN}${G_HBAR}${G_HBAR} Upstream changelog for v${NPM_VERSION} ${G_HBAR}${G_HBAR}${NC}"
                    # v1.1.21: pass body as argv[1], not stdin. The old
                    # `printf | python3 - <<HEREDOC` pattern collided --
                    # Python read its script from the heredoc, so the
                    # piped body was silently discarded and the fallback
                    # message fired on every run. When the API returned
                    # non-JSON, Python called sys.exit(0), closing the
                    # pipe, and printf got SIGPIPE (exit 141), which the
                    # ERR trap turned into a script abort.
                    python3 - "${_REL_BODY}" << 'PYCHANGE' || true
import sys, json, re
raw = sys.argv[1] if len(sys.argv) > 1 else ""
try:
    data = json.loads(raw) if raw.strip() else {}
except Exception:
    data = {}
body = data.get("body", "")
body = re.sub(r'<!--.*?-->', '', body, flags=re.DOTALL)
body = re.sub(r'!\[.*?\]\(.*?\)', '', body)
body = re.sub(r'\[!.*?\]', '', body)
lines = [l.rstrip() for l in body.splitlines()]
in_changes = False
out = []
for l in lines:
    if l.startswith('## '):
        in_changes = 'change' in l.lower() or 'highlight' in l.lower() or 'note' in l.lower()
        if in_changes:
            out.append(l)
        elif out:
            break
        continue
    if in_changes and l.strip():
        out.append(l)
    if len(out) >= 12:
        break
for l in out:
    print("    " + l)
if not out:
    print("    (no Changes section found in release body - see URL below)")
PYCHANGE
                    echo ""
                    echo -e "  ${DIM}Full notes: ${_REL_URL}${NC}"
                else
                    warn "Could not fetch release notes from GitHub. See: ${_REL_URL}"
                fi

                if [[ ! -t 0 ]]; then
                    warn "Non-interactive cross-minor update ${G_DASH} proceeding. Use --version <x.y.z> or NPM_VERSION env to pin."
                    break
                fi

                echo ""
                echo -e "  ${BOLD}Version-jump menu:${NC}"
                echo -e "    ${BOLD}${GREEN}1)${NC} Proceed with resolved v${NPM_VERSION}"
                echo -e "    ${BOLD}${YELLOW}2)${NC} Abort and pin to currently installed v${_INSTALLED_VER}"
                echo -e "    ${BOLD}${CYAN}3)${NC} Specify a different version (x.y.z)"
                echo -e "    ${BOLD}${DIM}q)${NC} Quit without doing anything"
                echo ""
                read -rp "  Choice [1/2/3/q]: " _VER_CHOICE || true
                case "${_VER_CHOICE}" in
                    1)
                        info "Proceeding with v${NPM_VERSION}"
                        break
                        ;;
                    2)
                        info "Aborted. Re-run with --version ${_INSTALLED_VER} to lock the resolver to your installed version."
                        exit 0
                        ;;
                    3)
                        while true; do
                            read -rp "    Enter version (x.y.z, e.g. 2.14.5): " _NEW_VER || true
                            if [[ "${_NEW_VER}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
                                NPM_VERSION="${_NEW_VER}"
                                _NM=$(echo "${NPM_VERSION}" | cut -d. -f1-2)
                                info "Re-resolved to v${NPM_VERSION}"
                                break
                            fi
                            warn "Invalid version format. Use x.y.z (e.g. 2.14.5)"
                        done
                        # Loop continues: if new version is still a jump, prompt again
                        ;;
                    q|Q|"")
                        info "Quit. Nothing was changed."
                        exit 0
                        ;;
                    *)
                        warn "Invalid choice. Please pick 1, 2, 3, or q."
                        ;;
                esac
            done
            if [[ "${_IM}" == "${_NM}" ]]; then
                info "Updating within same minor: v${_INSTALLED_VER} ${G_ARROW} v${NPM_VERSION}"
            fi
        fi
    fi

    # v1.1.11 (#3): scan for prior backups across all locations the installer
    # writes to. Show total size and the oldest entry, then offer to prune
    # backups older than 30 days BEFORE we add another round of them.
    _BAK_PATTERNS=(
        "${NPM_HOME}".bak-*
        "${NPM_DATA}"/database.sqlite.bak.*
        /etc/letsencrypt.bak-*
        /var/backups/etc-nginx.bak-*.tar.gz
        "${NPM_UNIT}".bak-*
        /var/backups/"${NPM_UNIT##*/}".bak-*
    )
    _FOUND_BAKS=()
    for _p in "${_BAK_PATTERNS[@]}"; do
        if compgen -G "${_p}" > /dev/null 2>&1; then
            while IFS= read -r _m; do _FOUND_BAKS+=("${_m}"); done < <(compgen -G "${_p}")
        fi
    done
    if [[ ${#_FOUND_BAKS[@]} -gt 0 ]]; then
        _TOTAL_BYTES=$(du -bsc "${_FOUND_BAKS[@]}" 2>/dev/null | tail -1 | awk '{print $1}')
        _TOTAL_HUMAN=$(echo "${_TOTAL_BYTES}" | awk '{ s=$1; for(u="";s>=1024 && length(u)<3;u=substr("KMG",length(u)+1,1))s/=1024; printf("%.1f %sB", s, u) }')
        _OLDER_30=$(find "${_FOUND_BAKS[@]}" -maxdepth 0 -mtime +30 2>/dev/null | wc -l)
        _OLDEST=$(find "${_FOUND_BAKS[@]}" -maxdepth 0 -printf '%T@ %p
' 2>/dev/null | sort -n | awk 'NR==1{print $2}')  # v1.3.10: no head (SIGPIPE under pipefail)
        _OLDEST_DATE=$(stat -c '%y' "${_OLDEST}" 2>/dev/null | cut -d' ' -f1)
        echo ""
        info "Existing backup inventory:"
        info "  count: ${#_FOUND_BAKS[@]}   total size: ${_TOTAL_HUMAN}   oldest: ${_OLDEST_DATE}"
        info "  candidates older than 30 days: ${_OLDER_30}"
        if [[ "${_OLDER_30}" -gt 0 && -t 0 ]]; then
            read -rp "  Prune ${_OLDER_30} backup(s) older than 30 days now? [y/N]: " _PRUNE_CONFIRM || true
            if [[ "${_PRUNE_CONFIRM,,}" == "y" || "${_PRUNE_CONFIRM,,}" == "yes" ]]; then
                find "${_FOUND_BAKS[@]}" -maxdepth 0 -mtime +30 -exec rm -rf {} + 2>/dev/null
                log "Pruned ${_OLDER_30} old backup(s)."
            fi
        fi
    fi
fi

# v1.1.9 (#3): snapshot /etc/letsencrypt before any certbot venv work so an
# upgrade-broken renewer is recoverable without resorting to npm-backup.
# Runs for both fresh AND update — fresh installs over a previous certbot
# leave behind state worth keeping; update is the obvious case.
if [[ -d /etc/letsencrypt ]]; then
    LE_BACKUP="/etc/letsencrypt.bak-$(date +%Y%m%d%H%M%S)"
    if cp -a /etc/letsencrypt "${LE_BACKUP}" 2>/dev/null; then
        warn "Let's Encrypt state backed up to ${LE_BACKUP}"
    else
        warn "Failed to back up /etc/letsencrypt ${G_DASH} proceeding anyway"
    fi
fi

# v1.1.26: snapshot to report what the reset/rewrite drops.
# v1.3.0: taken here, before Step 1/5 install packages, so a stock nginx.conf
# from a freshly installed package is not reported as dropped.
_OLD_NGINX_CONF=$(mktemp /tmp/npm-old-nginx-conf.XXXXXX)
cp /etc/nginx/nginx.conf "${_OLD_NGINX_CONF}" 2>/dev/null || true
_OLD_NGINX_FILES=""
for _f in /etc/nginx/conf.d/*.conf /etc/nginx/sites-enabled/* /etc/nginx/http.d/*.conf; do
    # skip the stock default sites shipped by Debian, Alpine and nginx.org
    [[ -e "${_f}" && "${_f}" != /etc/nginx/sites-enabled/default && "${_f}" != /etc/nginx/http.d/default.conf \
        && "${_f}" != /etc/nginx/conf.d/default.conf ]] || continue
    # v1.3.10: stock file of Alpine's nginx-mod-stream
    _is_alpine && [[ "${_f}" == /etc/nginx/conf.d/stream.conf ]] && continue
    _OLD_NGINX_FILES+="${_f#/etc/nginx/}"$'\n'
done

# v1.1.10 (#4): tarball /etc/nginx before the conf wipe in Step 6b.
# Customisations to nginx.conf (set_real_ip_from for new CDN, custom
# log_format, raised client_max_body_size, extra `include`) live here
# and get wiped wholesale. Tar -C / keeps paths relative to root for
# clean restore: `tar -xzf <file> -C /`.
if [[ -d /etc/nginx ]]; then
    mkdir -p /var/backups 2>/dev/null || true
    NGINX_BACKUP="/var/backups/etc-nginx.bak-$(date +%Y%m%d%H%M%S).tar.gz"
    if tar -czf "${NGINX_BACKUP}" -C / etc/nginx 2>/dev/null; then
        warn "/etc/nginx tarball backed up to ${NGINX_BACKUP}"
    else
        warn "Failed to tar /etc/nginx ${G_DASH} proceeding anyway"
    fi
fi
echo ""

# ---------------------------------------------------------------------------
}  # end _prepare_for_install
_prepare_for_install

# >>> SECTION: _maybe_upgrade_system >>>
_maybe_upgrade_system() {
# Optional: system upgrade (fresh install only)
# ---------------------------------------------------------------------------
# v1.1.11 (#2): offer apt upgrade in update mode too — long-lived hosts
# often have package sets older than the NPM version being installed.
if [[ "${INSTALL_MODE}" != "verify" ]] && [[ -t 0 ]]; then
    echo -e "  ${BOLD}System package upgrade${NC}"
    if [[ "${INSTALL_MODE}" == "update" ]]; then
        echo -e "  ${DIM}Pulling in pending security/maintenance updates before NPM is reinstalled.${NC}"
    else
        echo -e "  ${DIM}Updating system packages ensures a clean foundation for the install.${NC}"
    fi
    echo ""
    _UPG_CMD=$(_is_alpine && echo "apk update && apk upgrade" || echo "apt update && apt upgrade")
    read -rp "  Run ${_UPG_CMD} now? [y/N]: " _UPG_CHOICE || true
    if [[ "${_UPG_CHOICE,,}" == "y" || "${_UPG_CHOICE,,}" == "yes" ]]; then
        step "Updating system packages (${_UPG_CMD})"
        if _is_alpine; then
            vrun apk update -q
            vrun apk upgrade -q
        else
            export DEBIAN_FRONTEND=noninteractive
            vrun apt-get update -qq
            vrun apt-get upgrade -y -qq
        fi
        log "System packages updated."
    else
        echo -e "  ${DIM}Skipped ${G_DASH} continuing with current package versions.${NC}"
    fi
    echo ""
fi

# ---------------------------------------------------------------------------
}  # end _maybe_upgrade_system
_maybe_upgrade_system

# v1.3.0: nginx on Debian/Ubuntu, from nginx.org (stable) or the OS repo.
# nginx.org packages carry upstream security fixes as soon as they are
# released and have the stream module built in.
_NGINX_ORG_KEY_FPRS="573BFD6B3D8FBC641079A6ABABF5BD827BD9BF62 8540A6F18833A80E9C1653A42FD21310B49F6B46 9E9BE90EACBCDE69FE9B204CBCDCD8A38D88A2B3"
_NGINX_ORG_KEYRING="/usr/share/keyrings/nginx-archive-keyring.gpg"

# v1.3.1: newest nginx.org package for this release vs. the current stable
_nginx_org_pkg_ver() {
    local distro="debian" arch
    [[ "${_OS_ID}" == "ubuntu" ]] && distro="ubuntu"
    arch=$(dpkg --print-architecture 2>/dev/null || echo amd64)
    curl -fsSL --max-time 15 "https://nginx.org/packages/${distro}/dists/${_OS_CODENAME}/nginx/binary-${arch}/Packages.gz" 2>/dev/null \
        | gzip -dc 2>/dev/null \
        | awk '/^Package: nginx$/{p=1} p&&/^Version:/{sub(/-.*/,"",$2); print $2; p=0}' | sort -V | tail -1 || true
}
# true when nginx.org has the current stable for this release (or stable is unknown)
_nginx_org_current() {
    _NGINX_ORG_VER=$(_nginx_org_pkg_ver)
    _NGINX_STABLE_VER=$(_nginx_stable_ver)
    [[ -n "${_NGINX_ORG_VER}" ]] || return 1
    [[ -z "${_NGINX_STABLE_VER}" ]] || ! _ver_lt "${_NGINX_ORG_VER}" "${_NGINX_STABLE_VER}"
}


_setup_nginx_org_repo() {
    local distro="debian" key fprs f
    [[ "${_OS_ID}" == "ubuntu" ]] && distro="ubuntu"
    if [[ -z "${_OS_CODENAME}" ]] || ! curl -fsI --max-time 10 \
        "https://nginx.org/packages/${distro}/dists/${_OS_CODENAME}/Release" &>/dev/null; then
        warn "nginx.org has no ${distro}/${_OS_CODENAME:-unknown} repository"
        return 1
    fi
    if ! _nginx_org_current && [[ -n "${_NGINX_ORG_VER}" ]]; then
        warn "nginx.org only has nginx ${_NGINX_ORG_VER} for ${_OS_CODENAME} (current stable: ${_NGINX_STABLE_VER}) ${G_DASH} it may lack security fixes"
    fi
    key=$(mktemp /tmp/npm-nginx-key.XXXXXX)
    if ! curl -fsSL --max-time 15 https://nginx.org/keys/nginx_signing.key -o "${key}"; then
        rm -f "${key}"; warn "Could not download the nginx.org signing key"; return 1
    fi
    # every key in the file must be a known nginx.org key
    fprs=$(gpg --show-keys --with-colons "${key}" 2>/dev/null | awk -F: '/^fpr/{print $10}')
    for f in ${fprs}; do
        if [[ " ${_NGINX_ORG_KEY_FPRS} " != *" ${f} "* ]]; then
            rm -f "${key}"; warn "Unexpected nginx.org key fingerprint ${f} ${G_DASH} not adding the repo"; return 1
        fi
    done
    [[ -n "${fprs}" ]] || { rm -f "${key}"; warn "nginx.org signing key unreadable"; return 1; }
    gpg --dearmor < "${key}" > "${_NGINX_ORG_KEYRING}"
    rm -f "${key}"
    echo "deb [signed-by=${_NGINX_ORG_KEYRING}] https://nginx.org/packages/${distro} ${_OS_CODENAME} nginx" \
        > /etc/apt/sources.list.d/nginx.list
    # prefer nginx.org over the OS package
    printf 'Package: *\nPin: origin nginx.org\nPin: release o=nginx\nPin-Priority: 900\n' \
        > /etc/apt/preferences.d/99nginx
    vrun apt-get update -qq
    info "nginx.org repository added (${distro} ${_OS_CODENAME}, stable)"
}

_remove_nginx_org_repo() {
    rm -f /etc/apt/sources.list.d/nginx.list /etc/apt/preferences.d/99nginx
    vrun apt-get update -qq || true
}

# Decide the source in Step 1 (prompt up front), install in Step 5 so an
# update keeps the running nginx serving proxy hosts through the build.
_choose_nginx_source() {
    local src="${NPM_NGINX_SOURCE}" ans=""
    if _nginx_is_org; then
        [[ "${src}" == "distro" ]] && warn "nginx from nginx.org is installed ${G_DASH} keeping it (no automatic downgrade to the OS package)"
        src="nginx.org"
    elif [[ "${src}" == "auto" && "${_OS_ID}" == "ubuntu" ]] && ! _nginx_org_current; then
        info "nginx.org has ${_NGINX_ORG_VER:-no build} for ${_OS_CODENAME} (stable: ${_NGINX_STABLE_VER:-unknown}) ${G_DASH} using the OS package"
        src="distro"
    elif [[ "${src}" == "auto" ]]; then
        src="nginx.org"
        if dpkg-query -W -f='${Status}' nginx-common 2>/dev/null | grep -q 'ok installed'; then
            if [[ -t 0 ]]; then
                echo ""
                echo -e "  ${BOLD}nginx is the ${_OS_PRETTY:-OS} package ($(dpkg-query -W -f='${Version}' nginx 2>/dev/null)).${NC}"
                echo -e "  ${DIM}nginx.org stable gets upstream security fixes directly. /etc/nginx is backed up and rewritten anyway.${NC}"
                read -rp "  Switch to nginx from nginx.org? [Y/n]: " ans || true
                [[ "${ans}" =~ ^[Nn] ]] && src="distro"
            else
                warn "Keeping the OS nginx package (non-interactive). Set NPM_NGINX_SOURCE=nginx.org to switch."
                src="distro"
            fi
        fi
    fi
    _NGINX_SRC="${src}"
    info "nginx source: ${_NGINX_SRC}"
}

_install_nginx_debian() {
    local src="${_NGINX_SRC:-distro}"
    if [[ "${src}" == "nginx.org" ]] && _nginx_is_org; then
        vrun apt-get install -y -o Dpkg::Options::=--force-confold nginx || true
    elif [[ "${src}" == "nginx.org" ]]; then
        if _setup_nginx_org_repo; then
            step "Installing nginx from nginx.org"
            # replaces nginx/nginx-common; the stream module is built in
            _svc stop nginx || true
            vrun apt-get remove -y libnginx-mod-stream 2>/dev/null || true
            # Debian module links would dangle and break nginx -t
            find /etc/nginx/modules-enabled -maxdepth 1 -xtype l -delete 2>/dev/null || true
            if vrun apt-get install -y -o Dpkg::Options::=--force-confold nginx && _nginx_is_org; then
                log "nginx $(dpkg-query -W -f='${Version}' nginx) from nginx.org installed."
            else
                warn "nginx.org install failed ${G_DASH} falling back to the OS package"
                _remove_nginx_org_repo
                src="distro"
            fi
        else
            warn "Falling back to the OS nginx package"
            src="distro"
        fi
    fi

    if [[ "${src}" != "nginx.org" ]]; then
        _pkg_install nginx libnginx-mod-stream
    fi
    # python3-certbot-nginx depends on "nginx"; the nginx.org package provides it
    _pkg_install python3-certbot-nginx

    # nginx.org packages run as "nginx", Debian/Ubuntu as "www-data"
    if _nginx_is_org; then
        NGINX_USER="nginx"
    fi
}

# >>> SECTION: _step1_install_deps >>>
_step1_install_deps() {
# Step 1 — System dependencies
# ---------------------------------------------------------------------------
step "Step 1/7 ${G_DASH} Installing system dependencies"

if _is_alpine; then
    vrun apk update -q
    _pkg_install \
        curl wget gnupg ca-certificates build-base linux-headers \
        python3 python3-dev py3-pip openssl openssl-dev libffi-dev \
        logrotate git sqlite apache2-utils jq rsync \
        nginx nginx-mod-stream certbot certbot-nginx
    log "System packages installed."
    return 0
fi

export DEBIAN_FRONTEND=noninteractive

vrun apt-get update -qq

vrun apt-get install -y --no-install-recommends \
    curl \
    wget \
    gnupg \
    ca-certificates \
    lsb-release \
    apt-transport-https \
    build-essential \
    python3 \
    python3-dev \
    python3-pip \
    python3-venv \
    openssl \
    libssl-dev \
    libffi-dev \
    logrotate \
    git \
    sqlite3 \
    apache2-utils \
    jq \
    rsync \
    certbot

_choose_nginx_source

log "System packages installed."

# ---------------------------------------------------------------------------
}  # end _step1_install_deps
_step1_install_deps

# >>> SECTION: _step1b_certbot_venv >>>
_step1b_certbot_venv() {
# Create /opt/certbot Python virtualenv
# ---------------------------------------------------------------------------
# NPM's DNS plugin installer (lib/certbot.js) always runs:
#   . /opt/certbot/bin/activate && pip install <plugin> && deactivate
# This virtualenv MUST exist or all DNS challenge cert requests fail with
# "No such file or directory: /opt/certbot/bin/activate".
# The venv certbot is also added FIRST in PATH in the systemd unit so that
# when certbot runs DNS challenges it uses /opt/certbot/bin/certbot, which
# can find the DNS plugins installed into the same venv.
step "Creating certbot virtualenv at /opt/certbot"
python3 -m venv /opt/certbot
vrun /opt/certbot/bin/pip install --quiet --upgrade pip
# v1.3.5: --upgrade, otherwise certbot stays at the first-installed version.
# NPM reinstalls DNS plugins at start pinned to the new CERTBOT_VERSION.
# v1.3.11: eager, so certbot's deps (urllib3, certifi, idna...) get security fixes too
vrun /opt/certbot/bin/pip install --quiet --upgrade --upgrade-strategy eager certbot
_CB_CHK=$(/opt/certbot/bin/pip check 2>&1) || warn "certbot venv pip check: $(echo "${_CB_CHK}" | head -3 | tr '\n' ' ')"
log "certbot virtualenv ready: $(/opt/certbot/bin/certbot --version 2>&1)"

# v1.1.24 (issue #8): capture the certbot version for the systemd unit.
# NPM's lib/certbot.js does:
#   plugin.version = plugin.version.replace(/{{certbot-version}}/g, process.env.CERTBOT_VERSION)
# for every DNS plugin it installs. With the variable unset, JavaScript
# substitutes the literal string "undefined" and pip rejects the resulting
# requirement ("Invalid requirement: 'acme==undefined'"). The Docker image
# sets CERTBOT_VERSION at build time; a native install has to do it here.
_CERTBOT_VER=$(/opt/certbot/bin/certbot --version 2>&1 | sed -n 's/^certbot \([0-9.]*\).*/\1/p')
if [[ -n "${_CERTBOT_VER}" ]]; then
    info "certbot version detected: ${_CERTBOT_VER} (exported to the service as CERTBOT_VERSION)"
else
    warn "Could not detect certbot version ${G_DASH} DNS plugin installs may fail with 'acme==undefined'."
fi

# ---------------------------------------------------------------------------
}  # end _step1b_certbot_venv
_step1b_certbot_venv

# >>> SECTION: _step2_install_node >>>
_step2_install_node() {
# Step 2 — Node.js (via NodeSource)
# ---------------------------------------------------------------------------
step "Step 2/7 ${G_DASH} Installing Node.js ${NODE_MAJOR} LTS"

# Detect existing Node.js and check if it meets the required major version.
# NOTE: Debian Trixie ships nodejs v20 in its own repos but does NOT include
# npm alongside it. We always prefer nodesource to get both node + npm together.
_NEED_NODE=true
if command -v node &>/dev/null; then
    EXISTING_NODE=$(node --version 2>/dev/null | grep -oP '\d+' | head -1 || true)
    if [[ "${EXISTING_NODE}" -ge "${NODE_MAJOR}" ]]; then
        # v1.3.3: pick up security releases within the installed major line
        if _is_alpine; then
            _NODE_PKG=nodejs; apk info -e nodejs-current &>/dev/null && _NODE_PKG=nodejs-current
            vrun apk upgrade -q "${_NODE_PKG}" || true
        else
            vrun apt-get install -y -qq --only-upgrade nodejs || true
        fi
        log "Node.js $(node --version) already installed ${G_DASH} skipping."
        _NEED_NODE=false
    else
        warn "Node.js $(node --version) is too old (need v${NODE_MAJOR}+). Upgrading..."
        _is_alpine || vrun apt-get remove -y nodejs npm 2>/dev/null || true
    fi
fi

if ${_NEED_NODE} && _is_alpine; then
    # NodeSource has no Alpine repo; use apk (nodejs-current if nodejs is too old)
    _pkg_install nodejs npm
    _INSTALLED=$(node --version 2>/dev/null | grep -oP '\d+' | head -1 || true)
    if [[ -z "${_INSTALLED}" || "${_INSTALLED}" -lt "${NODE_MAJOR}" ]]; then
        warn "apk nodejs is v${_INSTALLED:-none} ${G_DASH} trying nodejs-current"
        vrun apk del nodejs 2>/dev/null || true
        _pkg_install nodejs-current npm
    fi
    _INSTALLED=$(node --version 2>/dev/null | grep -oP '\d+' | head -1 || true)
    if [[ -n "${_INSTALLED}" && "${_INSTALLED}" -ge "${NODE_MAJOR}" ]]; then
        log "Node.js $(node --version) installed."
    else
        warn "Node.js ${NODE_MAJOR}+ not available from apk (got: $(node --version 2>/dev/null || echo 'none'))."
    fi
elif ${_NEED_NODE}; then
    # Run the nodesource setup script — this adds the nodesource APT repo.
    # Double quotes are CRITICAL: they let ${NODE_MAJOR} expand to '22' before
    # being passed to bash. Single quotes would send the literal string
    # '${NODE_MAJOR}' to curl → nodesource returns 404 → silent failure.
    info "Setting up NodeSource repository for Node.js ${NODE_MAJOR}..."
    if bash -c "curl -fsSL https://deb.nodesource.com/setup_${NODE_MAJOR}.x | bash -"        &>/dev/null 2>&1; then
        info "NodeSource repo configured."
        vrun apt-get install -y nodejs
    else
        warn "NodeSource setup failed ${G_DASH} falling back to system nodejs+npm packages."
        vrun apt-get install -y nodejs npm
    fi

    # Verify we got the right Node.js version
    _INSTALLED=$(node --version 2>/dev/null | grep -oP '\d+' | head -1 || true)
    if [[ -n "${_INSTALLED}" && "${_INSTALLED}" -ge "${NODE_MAJOR}" ]]; then
        log "Node.js $(node --version) installed."
    else
        warn "Node.js ${NODE_MAJOR}+ could not be installed (got: $(node --version 2>/dev/null || echo 'none'))."
        warn "Continuing ${G_DASH} pnpm install may fail if node version is too old."
    fi
fi

# Ensure npm is available — nodesource nodejs bundles npm, but Debian's
# nodejs package does NOT. Install separately only if truly missing.
if ! command -v npm &>/dev/null; then
    warn "npm not found ${G_DASH} installing npm separately..."
    # Try installing npm that matches the installed Node version via npm itself
    # (corepack is available in Node 22+ and is the preferred approach)
    if command -v corepack &>/dev/null; then
        vrun corepack enable npm
    else
        _pkg_install npm
    fi
fi

# Final version check — both must be present for pnpm install to succeed
if ! command -v npm &>/dev/null; then
    die "npm is not available after installation. Cannot continue without npm (needed for pnpm install)."
fi

info "node : $(node --version 2>/dev/null || echo not-found)"
info "npm  : $(npm --version 2>/dev/null || echo not-found)"

# ---------------------------------------------------------------------------
}  # end _step2_install_node
_step2_install_node

# >>> SECTION: _step3_clone_source >>>
_step3_clone_source() {
# Step 3 — Clone NPM source via git (full working tree, no export-ignore gaps)
# ---------------------------------------------------------------------------
step "Step 3/7 ${G_DASH} Cloning NPM v${NPM_VERSION} source"

# WHY git clone instead of the GitHub release tarball:
#
# GitHub tarballs apply .gitattributes export-ignore rules, silently stripping
# directories from the archive. For NPM 2.13.5+, this excludes the entire
# frontend/src/locale/lang/*.json directory — causing TS2307 build failures.
#
# git clone --depth 1 fetches the exact tagged commit's complete working tree,
# bypassing export rules. Shallow clone = no history, fast and lean.
command -v git &>/dev/null || _pkg_install git

# Clean and recreate build workspace
rm -rf "${NPM_TMP}"

GIT_URL="https://github.com/NginxProxyManager/nginx-proxy-manager.git"
info "Cloning v${NPM_VERSION} (shallow, ~60 MB)..."
vrun git clone --depth 1 --branch "v${NPM_VERSION}" "${GIT_URL}" "${NPM_TMP}" --config advice.detachedHead=false
[[ -d "${NPM_TMP}/frontend" ]] || die "Clone incomplete ${G_DASH} frontend/ directory missing."

log "Source cloned to ${NPM_TMP}" 

# ---------------------------------------------------------------------------
}  # end _step3_clone_source
_step3_clone_source

# >>> SECTION: _step4_build_frontend >>>
_step4_build_frontend() {
# Build the frontend
# ---------------------------------------------------------------------------
step "Step 4/7 ${G_DASH} Building frontend (this may take a few minutes)"

# Write the vite chunk-splitting patch script to /tmp (used later in this step)
cat > "${_VITE_PATCH}" << 'VITE_PATCH_EOF'
import re, sys
cfg_path = sys.argv[1]
with open(cfg_path) as f:
    src = f.read()

# Safe chunking strategy:
# - Isolate @tabler/icons-react (~800 kB of SVG icon exports) — pure, no React dep
# - Raise the warning limit to 2200 kB so the remaining main bundle doesn't warn
# - DO NOT manually split react/react-intl/tanstack etc. — those packages have
#   circular transitive deps that cause rollup to emit:
#     "Circular chunk: vendor-X -> vendor-react -> vendor-X"
#   followed by collapsing everything into a single vendor-misc chunk anyway,
#   which is LARGER than the original and also broken (load-order undefined).
# Result: two output chunks — vendor-icons (~800 kB) + main bundle (~1,200 kB)
# vs original one chunk at 2,059 kB. Warning eliminated. No load-order bug.
build_section = """
  build: {
    chunkSizeWarningLimit: 2200,
    rollupOptions: {
      output: {
        manualChunks(id) {
          // @tabler/icons-react is pure SVG re-exports with no React peer dep issues
          if (id.includes('@tabler/icons-react')) return 'vendor-icons';
        }
      }
    }
  },"""
patched = re.sub(r'(\}\s*\)\s*;?\s*)$', build_section + r'\1', src, count=1, flags=re.DOTALL)
with open(cfg_path, 'w') as f:
    f.write(patched)
print("vite.config.ts patched: icons split out, warning limit raised")
VITE_PATCH_EOF

cd "${NPM_TMP}/frontend"

# ── Install pnpm ─────────────────────────────────────────────────────────────
# NPM 2.12+ uses pnpm as its package manager. Older releases used npm, but
# they also have known CVEs (CVE-2024-46256, CVE-2024-46257 in 2.11.x).
# Build sequence: pnpm import (upstream yarn.lock) → pnpm install
# --frozen-lockfile → pnpm run build. Fallback without yarn.lock:
# pnpm install → pnpm upgrade.
# ---------------------------------------------------------------------------
info "Installing build tools and pnpm..."
# node-gyp is required for bcrypt 6.x and other native C++ addons
if ! command -v node-gyp &>/dev/null; then
    vrun npm install -g node-gyp --quiet
fi
vrun npm install -g pnpm@latest --silent
# v1.3.9: an old pnpm left in /usr/local (earlier npm prefix) shadowed the new one
_npm_bin="$(npm prefix -g 2>/dev/null)/bin"
if [[ -x "${_npm_bin}/pnpm" && "$(command -v pnpm)" != "${_npm_bin}/pnpm" ]]; then
    warn "Stale pnpm $(pnpm --version 2>/dev/null) at $(command -v pnpm) ${G_DASH} using ${_npm_bin}/pnpm"
    if [[ "${_npm_bin}" != /usr/local/bin && -d /usr/local/lib/node_modules/pnpm ]]; then
        vrun npm rm -g --prefix /usr/local pnpm --silent || true
    fi
    export PATH="${_npm_bin}:${PATH}"; hash -r
fi
info "pnpm $(pnpm --version) ready."

# ── Patch react-intl → v10 ───────────────────────────────────────────────────
# NPM 2.14.0 pins "react-intl": "^8.1.3" — deprecated ("Bad version, use v9").
# But v9.0.0 is ALSO deprecated ("Use v10 instead — versioning got out of order")
# and critically broken: it declares "@formatjs/intl@workspace:*" which is a
# monorepo-internal reference that fails on any normal npm/pnpm install.
#
# Version status (verified via npm registry):
#   8.1.4  — not deprecated, last clean v8 release
#   8.2.0  — DEPRECATED ("use v9")
#   9.0.0  — DEPRECATED + BROKEN (workspace:* dep, install fails)
#   10.1.1 — current stable, not deprecated
#
# API audit of NPM 2.14.0 frontend: only uses RawIntlProvider, createIntl,
# and createIntlCache. The v10 upgrade guide confirms the only breaking change
# is removal of the injectIntl HOC — which NPM does not use.
# All three APIs are unchanged in v10. Zero source code changes required.
# Patch BEFORE pnpm install so the resolver picks v10 from the start.
# v1.1.26: only when upstream is below v10 (2.16.0 needs ^10.2.0).
_FRONTEND_PKG="${NPM_TMP}/frontend/package.json"
_RI_SPEC=$(jq -r '.dependencies["react-intl"] // empty' "${_FRONTEND_PKG}" 2>/dev/null || true)
_RI_MAJOR=$(grep -oE '[0-9]+' <<< "${_RI_SPEC}" | head -1 || true)
if [[ -n "${_RI_MAJOR}" && "${_RI_MAJOR}" -lt 10 ]]; then
    # Pin to a known-good v10 minor — `^10.0.0` would happily resolve to a
    # future v10.x with breaking changes. `~10.1.0` allows patch updates only.
    jq '.dependencies["react-intl"] = "~10.1.0"' "${_FRONTEND_PKG}" \
        > "${_FRONTEND_PKG}.tmp" && mv "${_FRONTEND_PKG}.tmp" "${_FRONTEND_PKG}"
    info "react-intl patched: ${_RI_SPEC} ${G_ARROW} ~10.1.0 (v9 broken/deprecated; v10 API-compatible)"
elif [[ -n "${_RI_SPEC}" ]]; then
    info "react-intl: upstream ${_RI_SPEC} kept (already v10+)"
fi
# v1.3.6: deprecated stub; country-flag-icons ships its own types
if jq -e '.devDependencies["@types/country-flag-icons"]' "${_FRONTEND_PKG}" &>/dev/null; then
    jq 'del(.devDependencies["@types/country-flag-icons"])' "${_FRONTEND_PKG}" \
        > "${_FRONTEND_PKG}.tmp" && mv "${_FRONTEND_PKG}.tmp" "${_FRONTEND_PKG}"
    info "@types/country-flag-icons removed (deprecated stub)"
fi

# ---------------------------------------------------------------------------
# Patch frontend pnpm.onlyBuiltDependencies (issue #4)
# ---------------------------------------------------------------------------
# pnpm v10+ blocks ALL postinstall scripts by default. The frontend toolchain
# (Vite + its native deps) needs them to compile their bindings — without an
# allow-list, `pnpm install` aborts with ERR_PNPM_IGNORED_BUILDS for packages
# like @parcel/watcher and esbuild. Patch the manifest before pnpm install so
# the resolver sees the allow-list from the very first run.
# v1.1.15: the legacy jq write to .pnpm.onlyBuiltDependencies was removed
# here. pnpm v11 ignored the package.json key (warning loop in install output);
# pnpm v10 reads onlyBuiltDependencies from pnpm-workspace.yaml just fine.
# The YAML below carries the allow-list for both major versions.

# v1.1.14: pnpm v11 removed `onlyBuiltDependencies` from package.json and
# replaced it with `allowBuilds` in pnpm-workspace.yaml. Different schema:
# map of name -> bool, not an array. Write both keys for compatibility.
# The package.json jq patch above is harmless belt-and-suspenders.
cat > "${NPM_TMP}/frontend/pnpm-workspace.yaml" << 'YAML_FE'
# pnpm v11+: allowBuilds (map of package -> bool)
allowBuilds:
  "@parcel/watcher": true
  esbuild: true
  "@swc/core": true
  unrs-resolver: true
  "@biomejs/biome": true
  sass: true

# pnpm v10 compatibility: ignored by v11
onlyBuiltDependencies:
  - "@parcel/watcher"
  - esbuild
  - "@swc/core"
  - unrs-resolver
  - "@biomejs/biome"
  - sass

# v1.3.9: pnpm 12 asks to install agent skills shipped in packages; deny
permissions:
  "@tanstack/react-table":
    skills: false
YAML_FE
# v1.3.9: build tree on another fs than the pnpm store (tmpfs /tmp) -> pnpm
# WARNs and falls back; name the store (removed after the run)
_pn_home="${XDG_DATA_HOME:-${HOME}/.local/share}/pnpm"
[[ -d "${_pn_home}" ]] || _pn_home="${HOME}"
if [[ "$(stat -c %d "${NPM_TMP}" 2>/dev/null)" != "$(stat -c %d "${_pn_home}" 2>/dev/null)" ]]; then
    printf '\nstoreDir: /tmp/.pnpm-store\n' >> "${NPM_TMP}/frontend/pnpm-workspace.yaml"
fi
info "wrote frontend/pnpm-workspace.yaml (allowBuilds for pnpm v11+, onlyBuiltDependencies for v10)"

# ---------------------------------------------------------------------------
# pnpm store note (v1.1.25)
# ---------------------------------------------------------------------------
# Earlier revisions ran "pnpm store prune --force" here to clear partial or
# corrupted entries left by an aborted install, which could otherwise make
# vite hang mid-transform on an incomplete module file.
#
# That prune has been removed. pnpm picks a content-addressable store on the
# same filesystem as the project so it can hard-link, which for the freshly
# cloned tree under ${NPM_TMP} is NOT the default ~/.local/share/pnpm/store.
# With no node_modules present yet, every entry in that store counts as
# unreferenced, so the prune emptied it and the install immediately below
# re-downloaded every package. A verbose run showed the cost plainly:
# "reused 0, downloaded 354" for the frontend against "reused 330,
# downloaded 37" for the backend in the same install.
#
# The corrupted-store case is still handled: the build-retry path further
# down prunes and force-reinstalls when a build actually fails, which is the
# only situation where the prune was ever earning its keep.
# ---------------------------------------------------------------------------

# v1.1.13: pnpm fetch resilience.
# registry.npmjs.org occasionally serves metadata requests that take longer
# than pnpm's default 60s fetch-timeout (real reports of 75s+). The default
# 2 retries are also light. Bump both via npm_config_* env so they apply to
# every pnpm call below. Operators can override by exporting the same names
# before running the installer.
export npm_config_fetch_timeout="${npm_config_fetch_timeout:-300000}"
export npm_config_fetch_retries="${npm_config_fetch_retries:-5}"
export npm_config_fetch_retry_mintimeout="${npm_config_fetch_retry_mintimeout:-30000}"
export npm_config_fetch_retry_maxtimeout="${npm_config_fetch_retry_maxtimeout:-180000}"
export npm_config_network_concurrency="${npm_config_network_concurrency:-4}"
info "pnpm fetch tunables: timeout=$((npm_config_fetch_timeout/1000))s retries=${npm_config_fetch_retries} concurrency=${npm_config_network_concurrency}"

info "Installing frontend dependencies..."
# --reporter=silent suppresses deprecation WARNs from upstream package.json pins
# (e.g. react-intl@8.x deprecated by upstream). These are informational only
# and don't affect functionality. In verbose mode, full output is shown.
# v1.1.13: wrapped with retry helper to survive transient registry blips.
# v1.3.12: use upstream yarn.lock (same UI as the Docker image); pnpm upgrade
# pulled Tabler 1.8, which clips the row menu. Old path only as fallback.
_pn_quiet=(--reporter=silent); ${VERBOSE} && _pn_quiet=()
if [[ -f yarn.lock ]] && pnpm import "${_pn_quiet[@]}" >/dev/null 2>&1 \
    && _pnpm_install_with_retry pnpm install --frozen-lockfile "${_pn_quiet[@]}"; then
    info "frontend deps from upstream yarn.lock (@tabler/core $(jq -r .version node_modules/@tabler/core/package.json 2>/dev/null))"
else
    warn "upstream yarn.lock not usable ${G_DASH} resolving latest compatible versions"
    rm -f pnpm-lock.yaml
    _pnpm_install_with_retry pnpm install "${_pn_quiet[@]}"
    _pnpm_install_with_retry pnpm upgrade "${_pn_quiet[@]}"
fi
unset _pn_quiet

# ---------------------------------------------------------------------------
# Patch: generate missing locale JSON stubs
#
# Root cause: NPM 2.13.5+ manages translations via Crowdin. The lang/*.json
# files are downloaded during Docker CI builds but are NEVER committed to
# the git repo, so both git clone and tarballs are missing them.
# IntlProvider.tsx imports each locale by name, so TypeScript fails with
# TS2307 before vite even starts.
#
# Fix: scan IntlProvider.tsx for all locale imports, and create {} stub
# files for any that are missing. The UI falls back to English gracefully.
# v1.1.26: sources are in git (src/locale/src); compile them as upstream CI
# does. The stub step below is the fallback.
# ---------------------------------------------------------------------------
LANG_DIR="${NPM_TMP}/frontend/src/locale/lang"
INTL_FILE="${NPM_TMP}/frontend/src/locale/IntlProvider.tsx"
mkdir -p "${LANG_DIR}"

if jq -e '.scripts["locale-compile"]' "${NPM_TMP}/frontend/package.json" &>/dev/null \
    && [[ -d "${NPM_TMP}/frontend/src/locale/src" ]]; then
    info "Compiling locales from release source (pnpm run locale-compile)..."
    if vrun pnpm run locale-compile \
        && [[ -s "${LANG_DIR}/en.json" && "$(wc -c < "${LANG_DIR}/en.json")" -gt 2 ]]; then
        info "Locales compiled: $(find "${LANG_DIR}" -maxdepth 1 -name '*.json' | wc -l) files"
    else
        warn "locale-compile failed ${G_DASH} falling back to downloaded English + empty stubs"
        rm -f "${LANG_DIR}"/*.json
    fi
fi

info "Checking for missing locale JSON stubs (Crowdin-managed, absent from git)..."

# ---------------------------------------------------------------------------
# Locale population: 3-phase approach
#   1. Fetch canonical English from upstream develop branch (compile to flat)
#   2. Write empty {} stubs for all other locales imported by IntlProvider
#   3. Write lang-list.json for the language picker
# ---------------------------------------------------------------------------
python3 - "${LANG_DIR}" "${INTL_FILE}" "${VERBOSE}" << 'PYEOF'
import sys, re, os, json
try:
    from urllib.request import urlopen
    _urllib_ok = True
except Exception:
    _urllib_ok = False

lang_dir, intl_file = sys.argv[1], sys.argv[2]
verbose = len(sys.argv) > 3 and sys.argv[3] == "true"
def vprint(*a): verbose and print(*a)
if not os.path.isfile(intl_file):
    print("  IntlProvider.tsx not found - skipping"); sys.exit(0)

with open(intl_file) as fh:
    src = fh.read()
imports = re.findall(r'from\s+[\'"]./lang/([^\'"]+\.json)[\'"]', src)

# Phase 1 - English: fetch from upstream and compile to flat format
en_path = os.path.join(lang_dir, "en.json")
en_written = False
# v1.1.26: keep en.json from locale-compile
if os.path.isfile(en_path) and os.path.getsize(en_path) > 2:
    en_written = True
    vprint("  en.json: compiled from release source")
if _urllib_ok and not en_written:
    URL = ("https://raw.githubusercontent.com/NginxProxyManager"
           "/nginx-proxy-manager/develop/frontend/src/locale/src/en.json")
    try:
        with urlopen(URL, timeout=10) as r:
            src_data = json.loads(r.read())
        en_flat = {k: v.get("defaultMessage", "")
                   for k, v in src_data.items() if isinstance(v, dict)}
        with open(en_path, "w") as f:
            json.dump(en_flat, f, indent=2, ensure_ascii=False)
        vprint("  en.json: {} keys from upstream".format(len(en_flat)))
        en_written = True
    except Exception as exc:
        vprint("  en.json: fetch failed ({}) - using stub".format(exc))
if not en_written and not os.path.isfile(en_path):
    with open(en_path, "w") as f: f.write("{}")
    vprint("  en.json: empty stub (offline)")

# Phase 2 - other locales: empty stubs
created = []
for fname in imports:
    if fname in ("en.json", "lang-list.json"):
        continue
    fpath = os.path.join(lang_dir, fname)
    if not os.path.isfile(fpath):
        with open(fpath, "w") as out: out.write("{}")
        created.append(fname)
        vprint("  created stub: {}".format(fname))

# Phase 3 - lang-list.json: locale display names for the picker
ll_path = os.path.join(lang_dir, "lang-list.json")
if not os.path.isfile(ll_path):
    codes = sorted({os.path.splitext(g)[0] for g in imports
                    if g.endswith(".json") and g != "lang-list.json"})
    names = {"en":"English","de":"Deutsch","es":"Espanol","fr":"Francais",
             "ga":"Gaeilge","it":"Italiano","ja":"Japanese","ko":"Korean",
             "nl":"Nederlands","pl":"Polski","pt":"Portugues","ru":"Russian",
             "sk":"Slovenčina","vi":"Vietnamese","zh":"Chinese","bg":"Bulgarian",
             "id":"Indonesian","tr":"Turkce","hu":"Magyar","cs":"Cestina",
             "no":"Norsk","et":"Eesti"}
    ll = {c: names.get(c, c.upper()) for c in codes}
    with open(ll_path, "w") as f:
        json.dump(ll, f, indent=2, ensure_ascii=False)
    vprint("  lang-list.json: {} locales".format(len(ll)))

vprint("  locale setup complete ({} stubs).".format(len(created)))
PYEOF

info "Locale check complete." 


# ── Patch vite.config.ts: split 2 MB main bundle into vendor chunks ─────────
# Vite by default outputs one ~2,059 kB chunk. manualChunks splits it into
# parallel-loadable vendor chunks, eliminating the "> 500 kB" build warning.
_VITE_CFG="${NPM_TMP}/frontend/vite.config.ts"
if [[ -f "${_VITE_CFG}" ]]; then
    python3 "${_VITE_PATCH}" "${_VITE_CFG}" \
        && info "vite.config.ts: manualChunks applied (vendor chunk splitting)" \
        || warn "vite.config.ts patch failed ${G_DASH} build continues without chunk split"
fi

# ── Patch tsconfig.json: exclude test files from production build ─────────────
# Root cause: 'tsc && vite build' compiles ALL .tsx files including *.test.*
# files. Utils.test.tsx uses Node.js globals (global, process) not typed in
# the browser tsconfig, causing TS2304/TS2580 errors that abort the build.
# Two-stage fix:
#   1. Parse tsconfig.json as JSONC (strips // comments AND trailing commas
#      which json.loads rejects) then inject exclude patterns.
#   2. Fallback: if parsing fails, delete the test files from the build tree
#      directly — they have no role in a production build.
# NOTE: written to a temp file so the heredoc sits at column 0.
cat > "${_TSCONFIG_PATCH}" << 'TSCONFIG_PATCH_EOF'
import sys, json, re, os, glob

path = sys.argv[1]
with open(path) as f:
    raw = f.read()

def parse_jsonc(text):
    """Strip JSONC comments without touching anything inside string values.

    v1.1.25: a regex cannot do this correctly. '//' appears inside URLs and
    '/*' appears inside glob patterns such as '**/*.test.ts', so a naive
    pattern either corrupts real data or (as before) has to skip block
    comments entirely and fail on upstream's "/* Bundler mode */" line.
    Scan character by character instead and only treat comment markers as
    comments when we are outside a double-quoted string.
    """
    out = []
    i = 0
    n = len(text)
    in_string = False
    while i < n:
        c = text[i]
        if in_string:
            out.append(c)
            if c == '\\' and i + 1 < n:      # keep escape pairs intact
                out.append(text[i + 1])
                i += 2
                continue
            if c == '"':
                in_string = False
            i += 1
            continue
        # outside a string
        if c == '"':
            in_string = True
            out.append(c)
            i += 1
            continue
        if c == '/' and i + 1 < n and text[i + 1] == '/':
            while i < n and text[i] != '\n':
                i += 1
            continue
        if c == '/' and i + 1 < n and text[i + 1] == '*':
            i += 2
            while i + 1 < n and not (text[i] == '*' and text[i + 1] == '/'):
                i += 1
            i += 2
            continue
        out.append(c)
        i += 1
    stripped = ''.join(out)
    # Remove trailing commas before ] or } (JSONC feature json.loads rejects)
    stripped = re.sub(r',(\s*[}\]])', r'\1', stripped)
    return json.loads(stripped)

patched = False
try:
    cfg = parse_jsonc(raw)
    exclude = cfg.setdefault('exclude', [])
    to_add = ['**/*.test.ts', '**/*.test.tsx', '**/*.spec.ts', '**/*.spec.tsx']
    added = [e for e in to_add if e not in exclude]
    for e in added:
        exclude.append(e)
    if added:
        with open(path, 'w') as f:
            json.dump(cfg, f, indent=2)
        print('  tsconfig.json patched: excluded ' + ', '.join(added))
    else:
        print('  tsconfig.json: test files already excluded')
    patched = True
except Exception as exc:
    print('  tsconfig.json: parse failed ({}) -- using file-deletion fallback'.format(exc))

if not patched:
    src_dir = os.path.dirname(path)
    deleted = []
    for pat in ['**/*.test.ts', '**/*.test.tsx', '**/*.spec.ts', '**/*.spec.tsx']:
        for fp in glob.glob(os.path.join(src_dir, 'src', pat), recursive=True):
            os.remove(fp)
            deleted.append(os.path.basename(fp))
    if deleted:
        print('  fallback: deleted test files: ' + ', '.join(deleted))
    else:
        print('  fallback: no test files found to delete')
    sys.exit(0)
TSCONFIG_PATCH_EOF

_TSCONFIG="${NPM_TMP}/frontend/tsconfig.json"
if [[ -f "${_TSCONFIG}" ]]; then
    python3 "${_TSCONFIG_PATCH}" "${_TSCONFIG}" \
        && info "tsconfig.json: test files excluded from production build" \
        || warn "tsconfig.json patch failed"
fi
info "Running production build..."
echo ""
echo -e "  ${YELLOW}${BOLD}Building frontend ${G_DASH} this may take 3-5 minutes.${NC}"
echo -e "  ${DIM}Vite transforms ~7000 modules. Please be patient.${NC}"
echo ""

# Vite can hang mid-transform if pnpm store entries are still corrupted.
# Wrap with timeout (10 min): if it hangs, prune the store completely and retry.

# _build_with_progress: run pnpm build in background, show a live spinner
# with elapsed time and the latest transforming count from the build log.
# On failure, dump the last 20 lines of the log so the user sees the error.
_build_with_progress() {
    : > "${_BUILD_LOG}"  # truncate log
    timeout 600 bash -c 'export NODE_OPTIONS="--max-old-space-size=2048"; pnpm run build' > "${_BUILD_LOG}" 2>&1 &
    local _pid=$!
    local _spin="${G_SPIN_CHARS}"
    local _start=${SECONDS}
    local _i=0 _status=0 _elapsed _last_line

    while kill -0 "${_pid}" 2>/dev/null; do
        _elapsed=$(( SECONDS - _start ))
        _last_line=$(grep -oP 'transforming \(\d+\)|built in|error' "${_BUILD_LOG}" 2>/dev/null | tail -1 || true)
        [[ -z "${_last_line}" ]] && _last_line="starting..."
        printf "\r  ${CYAN}%s${NC}  %dm%02ds  %s     " \
            "${_spin:_i++%${#_spin}:1}" \
            $(( _elapsed / 60 )) $(( _elapsed % 60 )) \
            "${_last_line}"
        sleep 0.3
    done
    wait "${_pid}" 2>/dev/null || _status=$?
    printf "\r%80s\r" ""   # clear the spinner line

    if [[ ${_status} -ne 0 ]]; then
        echo ""
        warn "Build failed (exit code ${_status}). Last 20 lines of build output:"
        echo -e "${DIM}"
        tail -20 "${_BUILD_LOG}" 2>/dev/null || true
        echo -e "${NC}"
    fi
    return ${_status}
}

_build_ok=false
for _attempt in 1 2; do
    if ${VERBOSE}; then
        NODE_OPTIONS="--max-old-space-size=2048" timeout 600 pnpm run build && _build_ok=true && break
    else
        _build_with_progress && { _build_ok=true; break; }
    fi
    if [[ ${_attempt} -eq 1 ]]; then
        warn "Build timed out or failed (attempt 1) ${G_DASH} clearing pnpm store and retrying..."
        pnpm store prune --force 2>/dev/null || true
        # Force re-download of all packages to ensure a clean store state.
        # v1.1.13: wrapped with retry helper; failure here is non-fatal so
        # the outer build retry still gets a chance.
        _pnpm_install_with_retry pnpm install --force --reporter=silent || true
    fi
done
${_build_ok} || die "Frontend build failed after retry. Run with --verbose for details."
unset _build_ok _attempt

log "Frontend build complete."

# ---------------------------------------------------------------------------
}  # end _step4_build_frontend
_step4_build_frontend

# >>> SECTION: _step5_install_backend >>>
_step5_install_backend() {
# Install backend node_modules (production only)
# ---------------------------------------------------------------------------
step "Step 5/7 ${G_ARROW} 6/7 ${G_DASH} Assembling install directory"

# ---------------------------------------------------------------------------
# Assemble install dir FIRST, then install backend deps in-place
# ---------------------------------------------------------------------------
# WHY: pnpm uses hard-links to a global content-addressable store plus
# symlinks within node_modules/. Installing in the temp dir then copying
# can leave symlinks dangling and native binaries (sqlite3.node) unresolvable.
# Install directly in the final location to guarantee correct resolution.

step "Step 6/7 ${G_DASH} Installing backend dependencies and configuring"

# v1.1.9 (#2): stop the service NOW, just before the install swap. In
# --update mode the service has been serving traffic through the entire
# frontend build above; this is the start of the unavoidable downtime
# window. Fresh installs are a no-op here (nothing to stop).
if [[ "${INSTALL_MODE}" == "update" ]] && _svc_active "${NPM_SERVICE}"; then
    info "Stopping ${NPM_SERVICE} for the install swap..."
    _svc stop "${NPM_SERVICE}" || true
fi

# v1.3.0: install/switch nginx now (after the build, NPM already stopped)
_is_alpine || _install_nginx_debian

# Backup existing install if present
if [[ -d "${NPM_HOME}" ]]; then
    BACKUP="${NPM_HOME}.bak-$(date +%Y%m%d%H%M%S)"
    warn "Existing install found ${G_DASH} backing up to ${BACKUP}"
    mv "${NPM_HOME}" "${BACKUP}"
fi

mkdir -p "${NPM_HOME}"

# Copy backend SOURCE files only — exclude node_modules (installing fresh below)
info "Copying backend source files..."
if command -v rsync &>/dev/null; then
    vrun rsync -a --exclude='node_modules' --exclude='pnpm-lock.yaml' "${NPM_TMP}/backend/" "${NPM_HOME}/backend/"
else
    mkdir -p "${NPM_HOME}/backend"
    ( cd "${NPM_TMP}/backend" && find . -mindepth 1 -maxdepth 1 \
        ! -name 'node_modules' ! -name 'pnpm-lock.yaml' \
        -exec cp -a {} "${NPM_HOME}/backend/" \; )
fi

# Also copy the pnpm-lock.yaml for reproducible install
[[ -f "${NPM_TMP}/backend/pnpm-lock.yaml" ]] &&     cp "${NPM_TMP}/backend/pnpm-lock.yaml" "${NPM_HOME}/backend/"

# ---------------------------------------------------------------------------
# Patch backend/package.json version (MUST run before pnpm install)
# ---------------------------------------------------------------------------
# remote-version.js uses ESM static import: import pjson from "../package.json"
# Node.js caches this at process startup — the version is locked for the lifetime
# of the service. Patching here (after rsync, before pnpm install) ensures the
# correct version string is baked in when systemd starts the service.
# Result: footer shows v${NPM_VERSION} and update_available = false.
_PKGJSON="${NPM_HOME}/backend/package.json"
_BEFORE=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['version'])" "${_PKGJSON}" 2>/dev/null || echo "?")
jq --arg v "${NPM_VERSION}" '.version = $v' "${_PKGJSON}" > "${_PKGJSON}.tmp" \
    && mv "${_PKGJSON}.tmp" "${_PKGJSON}"
_AFTER=$(python3 -c "import json,sys; print(json.load(open(sys.argv[1]))['version'])" "${_PKGJSON}" 2>/dev/null || echo "error")
if [[ "${_AFTER}" == "${NPM_VERSION}" ]]; then
    info "Version patched: ${_BEFORE} ${G_ARROW} v${_AFTER}"
else
    warn "Version patch failed ${G_DASH} footer may show wrong version (got ${_AFTER})"
fi

# ---------------------------------------------------------------------------
# Patch _listen.conf template for nginx < 1.25.1 (issue #3)
# ---------------------------------------------------------------------------
# nginx < 1.25.1 does not support the `http2 on;` / `http2 off;` directives
# introduced in 2023. Debian 12 (bookworm) ships nginx 1.22.1. NPM's
# _listen.conf template emits the new directive unconditionally, which
# causes every proxy host config to fail `nginx -t` — NPM then silently
# rolls back the config and ports 80/443 never listen.
#
# Strategy: detect nginx < 1.25.1 and strip the http2 Jinja block from the
# template. Proxy hosts then validate; HTTP/2 just won't be enabled (users
# on bookworm who need HTTP/2 should install nginx from nginx.org or from
# bookworm-backports). No-op on nginx 1.25+, idempotent on re-runs.
_NGINX_VER=$(nginx -v 2>&1 | grep -oP '\d+\.\d+\.\d+' | head -1 || true)
if [[ -n "${_NGINX_VER}" ]] && _ver_lt "${_NGINX_VER}" 1.25.1; then
    _LISTEN_TPL="${NPM_HOME}/backend/templates/_listen.conf"
    if [[ -f "${_LISTEN_TPL}" ]] && grep -q 'http2 on' "${_LISTEN_TPL}"; then
        python3 - "${_LISTEN_TPL}" << 'PYHTTP2'
import re, sys
p = sys.argv[1]
src = open(p).read()
# Match the full {% if http2_support ... %}http2 on;{% else %}http2 off;{% endif %} block,
# tolerating whitespace and indent variations between releases.
pat = re.compile(
    r'\{%\s*if\s+http2_support[^%]*%\}\s*\n?\s*http2\s+on;\s*\n?\s*'
    r'\{%\s*else[^%]*%\}\s*\n?\s*http2\s+off;\s*\n?\s*\{%\s*endif\s*%\}\n?',
    re.MULTILINE
)
new = pat.sub('', src)
if new != src:
    open(p, 'w').write(new)
    print('  _listen.conf: http2 on/off block removed')
else:
    print('  _listen.conf: http2 block not found (template may already be patched)')
PYHTTP2
        log "Patched NPM's _listen.conf for nginx ${_NGINX_VER} (< 1.25.1)"
    fi

    # v1.1.9 (#1): strip stale `http2 on;` / `http2 off;` lines from any
    # proxy host configs that NPM previously generated. Without this an
    # --update from Docker or a system that briefly had nginx 1.25+
    # leaves /data/nginx/proxy_host/*.conf with directives nginx 1.22.1
    # rejects, and the service refuses to start. Anchored regex: only
    # whole-line bare `http2 on;` / `http2 off;` directives are stripped —
    # legacy `listen 443 ssl http2;` syntax is preserved.
    if [[ -d "${NPM_DATA}/nginx" ]]; then
        # v1.1.23 (PR #6): brace group + || true. grep exits 1 when it
        # finds nothing (the clean-install case), which under pipefail was
        # killing the whole install right after the previous /opt/... tree
        # had been moved to .bak-* but before pnpm install ran.
        _STALE_COUNT=$( { grep -rlE '^[[:space:]]*http2[[:space:]]+(on|off);[[:space:]]*$' \
            "${NPM_DATA}/nginx" 2>/dev/null || true; } | wc -l)
        if [[ "${_STALE_COUNT}" -gt 0 ]]; then
            warn "Stripping bare http2 directives from ${_STALE_COUNT} existing ${NPM_DATA}/nginx/**/*.conf file(s)"
            find "${NPM_DATA}/nginx" -name '*.conf' -exec \
                sed -i '/^[[:space:]]*http2[[:space:]]\+o\(n\|ff\);[[:space:]]*$/d' {} +
            log "Cleaned ${_STALE_COUNT} stale config(s); proxy hosts will validate after nginx restart"
        fi
    fi
fi

# v1.3.3: HSTS per host (upstream #5947). $hsts_header is a map, so it is one
# global variable and one host's Sub-domains setting applied to all hosts.
# Templates and existing host configs get the value written out literally.
python3 - "${NPM_HOME}/backend/templates" "${NPM_DATA}/nginx" << 'PYHSTS'
import glob, os, re, sys
tpl, data = sys.argv[1:3]
val = '"max-age=63072000;{% if hsts_subdomains == 1 or hsts_subdomains == true -%} includeSubDomains;{% endif %} preload"'
p = os.path.join(tpl, "_hsts.conf")
src = open(p).read() if os.path.isfile(p) else ""
# v1.3.5: NPM 2.17 has per-host $hsts_header_plain/_subdomains; leave it alone
if re.search(r"\$hsts_header\b", src):
    open(p, "w").write(re.sub(r"\$hsts_header\b", lambda _: val, src))
    open(os.path.join(tpl, "_hsts_map.conf"), "w").write("")
    print("  HSTS templates patched")
n = 0
for f in glob.glob(os.path.join(data, "*", "*.conf")):
    s = open(f).read()
    m = re.search(r'map \$scheme \$hsts_header \{\s*https\s+("[^"]*");\s*\}\n?', s)
    if m:
        s = s.replace(m.group(0), "").replace("$hsts_header", m.group(1))
        open(f, "w").write(s)
        n += 1
if n:
    print(f"  HSTS written per host in {n} config(s)")
PYHSTS

info "Installing backend node_modules in final location..."
cd "${NPM_HOME}/backend"

# ---------------------------------------------------------------------------
# pnpm v10 "approve-builds" security gate
# ---------------------------------------------------------------------------
# pnpm v10 blocks ALL postinstall/build scripts by default. C++ native addons
# MUST run their postinstall to compile their .node binary:
#
#   bcrypt        → bcrypt_lib.node    (password hashing)
#   sqlite3       → node_sqlite3.node  (SQLite driver, used in NPM 2.13.6)
#   better-sqlite3→ better_sqlite3.node(SQLite driver, used in NPM 2.13.7+)
#
# Detect which sqlite package is present dynamically so this works for
# both current (sqlite3) and future (better-sqlite3) versions.
# ---------------------------------------------------------------------------

PKGJSON="${NPM_HOME}/backend/package.json"

# v1.1.15: jq now only patches non-pnpm-config keys. pnpm.* moved to
# pnpm-workspace.yaml because pnpm v11 ignores the package.json pnpm field.
#
# Direct dependency pins kept here (real package.json dependencies, not pnpm config):
#   sqlite3   ^5.x -> ^6.0.0 (v6 drops tar@^6, picks up tar@^7)
#   knex      3.1.x -> ^3.2.0 (latest bugfix release)
#
# Override pins for deprecated transitive deps live in pnpm-workspace.yaml below:
#   glob/rimraf/tar (fixable);  prebuild-install/inflight/npmlog (unfixable)
jq '.dependencies.sqlite3 = "^6.0.0" |
    .dependencies.knex    = "^3.2.0"' \
    "${PKGJSON}" > "${PKGJSON}.tmp" && mv "${PKGJSON}.tmp" "${PKGJSON}"
info "Backend dependencies pinned: sqlite3 ^6.0.0, knex ^3.2.0 (overrides moved to pnpm-workspace.yaml)"

# v1.1.14: pnpm v11 ignores .pnpm.onlyBuiltDependencies in package.json.
# Write the allow-list in pnpm-workspace.yaml as `allowBuilds` (v11 schema)
# AND `onlyBuiltDependencies` (v10 schema). Whichever pnpm version is in
# use picks up its respective key.
cat > "${NPM_HOME}/backend/pnpm-workspace.yaml" << 'YAML_BE'
# pnpm v11+: allowBuilds (map of package -> bool)
allowBuilds:
  bcrypt: true
  sqlite3: true
  better-sqlite3: true
  "@mapbox/node-pre-gyp": true
  node-pre-gyp: true
  node-gyp: true
  "@parcel/watcher": true
  esbuild: true

# pnpm v10 compatibility: ignored by v11
onlyBuiltDependencies:
  - bcrypt
  - sqlite3
  - better-sqlite3
  - "@mapbox/node-pre-gyp"
  - node-pre-gyp
  - node-gyp
  - "@parcel/watcher"
  - esbuild

# v1.1.15: overrides moved from package.json (pnpm v11 ignored the .pnpm field).
# Pins deprecated transitive deps to maintained versions:
#   glob v7/v10  -> v11 (security-deprecated by upstream maintainer)
#   rimraf v3/v4 -> v6  (deprecated)
#   tar v6       -> v7  (deprecated; sqlite3@6 drops the chain naturally)
#   minimatch ^11.0.8 (v1.3.11, archiver>readdir-glob: GHSA-g3hv-75wg-m249, GHSA-c859-jr93-m5j4)
#   tar ^8.1.8 (v1.3.10, upstream #6132: CVEs fixed in 8.x; has CJS, Node 22+)
overrides:
  glob: ^11.0.0
  rimraf: ^6.0.0
  tar: ^8.1.8
  "readdir-glob>minimatch": ^11.0.8

# v1.1.16: suppress noise for transitively-pulled deprecated packages with
# no working replacement (they are deep inside the bcrypt / sqlite3 /
# node-pre-gyp native build chain). New deprecations NOT listed here will
# still surface as warnings, which is the right default.
allowedDeprecatedVersions:
  prebuild-install: "*"
  querystring: "*"
  inflight: "*"
  npmlog: "*"
  are-we-there-yet: "*"
  gauge: "*"
  "@npmcli/move-file": "*"
YAML_BE
info "wrote backend/pnpm-workspace.yaml (allowBuilds for pnpm v11+, onlyBuiltDependencies for v10)"

# v1.1.13: backend install wrapped with retry; same fetch tunables apply
# (env vars are inherited from the frontend step's exports above).
if ${VERBOSE}; then
    _pnpm_install_with_retry pnpm install --prod
else
    _pnpm_install_with_retry pnpm install --prod --reporter=silent
fi

# ---------------------------------------------------------------------------
# Explicit rebuild — pnpm rebuild forces the postinstall/compile step
# even if pnpm thinks the package is already installed.
# ---------------------------------------------------------------------------
info "Rebuilding native addons (bcrypt + sqlite variants)..."

# Always rebuild bcrypt
# ---------------------------------------------------------------------------
# Rebuild native addons and verify they load correctly
# ---------------------------------------------------------------------------
# Verification strategy: ask Node.js to actually require() each native module.
# This works regardless of bcrypt version (5.x node-pre-gyp vs 6.x node-gyp-build)
# or where the .node binary is stored — if Node can load it, it works.
# ---------------------------------------------------------------------------

# Rebuild all native deps in one shot — pnpm handles the correct rebuild tool
# for each package (node-pre-gyp, node-gyp-build, node-gyp, etc.)
info "Rebuilding native addons..."
vrun pnpm rebuild || true

# ---------------------------------------------------------------------------
# Verify: require() each native module from the install directory
# A successful require() is the definitive test — file path searching is fragile
# ---------------------------------------------------------------------------
info "Verifying native modules load correctly..."
NATIVE_ERRORS=0

# Detect which sqlite package is present
# v2.14.0 uses better-sqlite3 exclusively (isSqlite() checks for this client name)
# Always prefer better-sqlite3; fall back to sqlite3 only if better-sqlite3 not installed
if ( cd "${NPM_HOME}/backend" && node -e "require('better-sqlite3')" &>/dev/null 2>&1 ); then
    SQLITE_PKG="better-sqlite3"
else
    SQLITE_PKG="sqlite3"
fi

# Test each module by requiring it with Node.js from the install directory.
# Previous revision OR'd three strategies; the ESM + --require fallbacks were
# dead code (path was a bogus `node_modules/.bin/../..` which Node rejects).
# Only the cd-into-backend require() ever succeeded, so use it directly.
_test_module() {
    local label="$1"
    local require_expr="$2"
    if ( cd "${NPM_HOME}/backend" && node -e "require('${require_expr}')" &>/dev/null ); then
        log "  ${label} : OK"
    else
        warn "  ${label} : FAILED to load"
        NATIVE_ERRORS=$(( NATIVE_ERRORS + 1 ))
    fi
}

_test_module "bcrypt"        "bcrypt"
_test_module "${SQLITE_PKG}" "${SQLITE_PKG}"

if [[ ${NATIVE_ERRORS} -gt 0 ]]; then
    die "${NATIVE_ERRORS} native module(s) failed to load. Cannot start service."
fi

info "Backend dependencies installed."

# Copy built frontend into the location the backend serves from.
# The backend's express static middleware serves from ../frontend/ relative
# to its __dirname — i.e. ${NPM_HOME}/frontend/. The Vite build output is
# at frontend/dist/. We copy the CONTENTS of dist/ directly into frontend/
# so index.html ends up at ${NPM_HOME}/frontend/index.html, NOT under
# frontend/dist/index.html which the backend would never find.
mkdir -p "${NPM_HOME}/frontend"
cp -r "${NPM_TMP}/frontend/dist/"* "${NPM_HOME}/frontend/"
# app-images (used for favicons etc in NPM 2.12+)
if [[ -d "${NPM_TMP}/frontend/app-images" ]]; then
    mkdir -p "${NPM_HOME}/frontend/images"
    cp -r "${NPM_TMP}/frontend/app-images/"* "${NPM_HOME}/frontend/images/" 2>/dev/null || true
    info "app-images copied."
fi
# Verify the critical index.html is in place
[[ -f "${NPM_HOME}/frontend/index.html" ]]     && log "frontend/index.html : present"     || die "frontend/index.html missing after copy ${G_DASH} frontend will not load"

# ---------------------------------------------------------------------------
# Create lang/ directory with locale files
# ---------------------------------------------------------------------------
# NPM 2.13.x fetches /lang/{locale}.json at runtime for i18n. The Vite build
# does NOT include these files (Crowdin-managed, absent from git). We write
# the English strings here using Python to avoid bash heredoc quoting issues.
mkdir -p "${NPM_HOME}/frontend/lang"

python3 << 'PYLOCALE'
import json, os, sys
npm_home = os.environ.get("NPM_HOME", "/opt/nginx-proxy-manager")
lang_dir = os.path.join(npm_home, "frontend", "lang")
os.makedirs(lang_dir, exist_ok=True)

en = {
  "locale-en-US":"English","locale-de-DE":"German","locale-es-ES":"Spanish",
  "locale-ga-IE":"Irish","locale-ja-JP":"Japanese","locale-it-IT":"Italian",
  "locale-nl-NL":"Dutch","locale-pl-PL":"Polish","locale-ru-RU":"Russian",
  "locale-sk-SK":"Slovak","locale-vi-VN":"Vietnamese","locale-zh-CN":"Chinese (Simplified)",
  "locale-ko-KR":"Korean","locale-bg-BG":"Bulgarian","locale-id-ID":"Indonesian",
  "setup.title":"Create Administrator Account",
  "setup.preamble":"Please create your administrator account before continuing.",
  "login.title":"Sign In","login.sign-in":"Sign In",
  "login.invalid":"Email or Password is incorrect!",
  "login.forgot-link":"Forgot your password?","login.forgotten-title":"Password Reset",
  "login.forgotten-email":"Enter your email address",
  "login.forgotten-submit":"Send Reset Link","login.forgotten-back":"Back to Sign In",
  "dashboard.title":"Dashboard","dashboard.proxy-hosts":"Proxy Hosts",
  "dashboard.redirection-hosts":"Redirection Hosts","dashboard.streams":"Streams",
  "dashboard.dead-hosts":"404 Hosts",
  "menu.dashboard":"Dashboard","menu.hosts":"Hosts","menu.proxy-hosts":"Proxy Hosts",
  "menu.redirection-hosts":"Redirection Hosts","menu.streams":"Streams",
  "menu.dead-hosts":"404 Hosts","menu.access-lists":"Access Lists",
  "menu.certificates":"SSL Certificates","menu.users":"Users",
  "menu.audit-log":"Audit Log","menu.settings":"Settings",
  "menu.sign-out":"Sign out","menu.account":"Account",
  "user.title":"Users","user.full-name":"Full Name","user.nickname":"Nickname",
  "user.email":"Email Address","user.roles":"Roles","user.password":"Password",
  "user.new-password":"New Password","user.set-password":"Set Password",
  "user.profile":"Your Profile","user.change-password":"Change Password",
  "user.sign-out":"Sign Out","user.account":"Account",
  "email-address":"Email Address","password":"Password",
  "password.show":"Show Password","password.hide":"Hide Password",
  "save":"Save","cancel":"Cancel","close":"Close","delete":"Delete",
  "edit":"Edit","enable":"Enable","disable":"Disable",
  "enabled":"Enabled","disabled":"Disabled",
  "yes":"Yes","no":"No","loading":"Loading ...","search":"Search",
  "all":"All","unknown":"Unknown","online":"Online","offline":"Offline",
  "select":"Select...","none":"None",
  "object.add":"Add","object.edit":"Edit","object.delete":"Delete",
  "object.view":"View","object.id":"ID","object.created":"Created",
  "object.modified":"Modified",
  "proxy-host.title":"Proxy Hosts","proxy-host.add":"Add Proxy Host",
  "proxy-host.edit":"Edit Proxy Host","proxy-host.delete":"Delete Proxy Host",
  "proxy-host.domain-names":"Domain Names","proxy-host.scheme":"Scheme",
  "proxy-host.forward-hostname":"Forward Hostname / IP","proxy-host.forward-port":"Forward Port",
  "proxy-host.cache-assets":"Cache Assets","proxy-host.websockets-support":"Websockets Support",
  "proxy-host.block-exploits":"Block Common Exploits",
  "proxy-host.custom-locations":"Custom Locations","proxy-host.advanced":"Advanced",
  "proxy-host.nginx-config":"Custom Nginx Configuration",
  "proxy-host.ssl-tab":"SSL","proxy-host.details-tab":"Details",
  "redirection-host.title":"Redirection Hosts","redirection-host.add":"Add Redirection Host",
  "redirection-host.edit":"Edit Redirection Host","redirection-host.delete":"Delete Redirection Host",
  "redirection-host.domain-names":"Domain Names","redirection-host.forward-scheme":"Forward Scheme",
  "redirection-host.forward-domain":"Forward Domain Name",
  "redirection-host.forward-http-code":"HTTP Code","redirection-host.preserve-path":"Preserve Path",
  "dead-host.title":"404 Hosts","dead-host.add":"Add 404 Host",
  "dead-host.edit":"Edit 404 Host","dead-host.delete":"Delete 404 Host",
  "dead-host.domain-names":"Domain Names",
  "stream.title":"Streams","stream.add":"Add Stream",
  "stream.edit":"Edit Stream","stream.delete":"Delete Stream",
  "stream.incoming-port":"Incoming Port","stream.forward-host":"Forward Host",
  "stream.forward-port":"Forward Port",
  "stream.tcp-forwarding":"TCP Forwarding","stream.udp-forwarding":"UDP Forwarding",
  "access-list.title":"Access Lists","access-list.add":"Add Access List",
  "access-list.edit":"Edit Access List","access-list.delete":"Delete Access List",
  "access-list.name":"Name","access-list.satisfy-any":"Satisfy Any",
  "access-list.pass-auth":"Pass Auth to Host","access-list.clients":"Clients",
  "access-list.authorization":"Authorization",
  "access-list.username":"Username","access-list.password":"Password",
  "certificate.title":"SSL Certificates","certificate.add":"Add SSL Certificate",
  "certificate.edit":"Edit SSL Certificate","certificate.delete":"Delete SSL Certificate",
  "certificate.provider":"Provider","certificate.nice-name":"Nickname",
  "certificate.domain-names":"Domain Names",
  "certificate.letsencrypt":"Let's Encrypt","certificate.custom":"Custom",
  "certificate.expires":"Expires","certificate.renew":"Renew Certificate",
  "ssl.tabs.details":"Details","ssl.tabs.advanced":"Advanced",
  "ssl.certificate":"SSL Certificate","ssl.force-ssl":"Force SSL",
  "ssl.hsts-enabled":"HSTS Enabled","ssl.hsts-subdomains":"HSTS Subdomains",
  "ssl.http2-support":"HTTP/2 Support","ssl.dns-challenge":"Use a DNS Challenge",
  "ssl.email-address":"Email Address for Let's Encrypt",
  "ssl.agree":"I agree to the Let's Encrypt Terms of Service",
  "setting.title":"Settings","setting.save":"Save Settings",
  "setting.default-site":"Default Site",
  "setting.default-site-congratulations":"Congratulations Page",
  "setting.default-site-404":"404 Page","setting.default-site-html":"Custom HTML",
  "setting.default-site-redirect":"Redirect",
  "audit-log.title":"Audit Log","audit-log.action":"Action",
  "audit-log.user":"User","audit-log.object":"Object",
  "audit-log.meta":"Meta","audit-log.date":"Date",
  "role.admin":"Administrator","role.standard-user":"Standard User",
  "error.title":"Error","error.something-went-wrong":"Something went wrong!",
  "error.get-token":"Could not generate access token",
  "error.401":"Unauthorized","error.403":"Forbidden",
  "error.404":"Not Found","error.500":"Internal Server Error",
  "confirm.title":"Are you sure?","confirm.ok":"OK","confirm.cancel":"Cancel",
  "hosts.title":"Hosts","expand":"Expand","collapse":"Collapse",
  "dark-mode":"Dark Mode","light-mode":"Light Mode","version":"Version",
  "column.satisfy-any":"Satisfy Any","column.satisfy-all":"Satisfy All",
  "action.enable":"Enable","action.disable":"Disable",
  "pagination.prev":"Previous","pagination.next":"Next",
  "expand-all":"Expand All","collapse-all":"Collapse All"
}

with open(os.path.join(lang_dir, "en.json"), "w") as f:
    json.dump(en, f, indent=2, ensure_ascii=False)

for code in ["de","es","ga","ja","it","nl","pl","ru","sk","vi","zh","ko","bg","id"]:
    stub = os.path.join(lang_dir, f"{code}.json")
    if not os.path.exists(stub):
        with open(stub, "w") as f:
            f.write("{}")

if os.environ.get("VERBOSE","false")=="true": print("  en.json: {} keys written to {}".format(len(en), lang_dir))
PYLOCALE

info "Locale files written."

info "Files assembled at ${NPM_HOME}"

# ---------------------------------------------------------------------------
}  # end _step5_install_backend
_step5_install_backend

# >>> SECTION: _step6_seed_data >>>
_step6_seed_data() {
# Create and seed data directories
# ---------------------------------------------------------------------------
info "Creating data directories under ${NPM_DATA} ..."

mkdir -p \
    "${NPM_DATA}/nginx/proxy_host" \
    "${NPM_DATA}/nginx/redirection_host" \
    "${NPM_DATA}/nginx/dead_host" \
    "${NPM_DATA}/nginx/stream" \
    "${NPM_DATA}/nginx/access" \
    "${NPM_DATA}/nginx/custom" \
    "${NPM_DATA}/nginx/temp" \
    "${NPM_DATA}/logs"
# /data/letsencrypt omitted: certbot writes to /etc/letsencrypt/ directly in native installs.
# /data/ssl-certs   omitted: unreferenced in NPM v2.14.0; custom certs live in /data/custom_ssl/

# Touch required custom-snippet stubs so nginx includes don't fail on first start
for STUB in \
    "${NPM_DATA}/nginx/custom/http_top.conf" \
    "${NPM_DATA}/nginx/custom/server_top.conf" \
    "${NPM_DATA}/nginx/custom/events.conf"; do
    [[ -f "${STUB}" ]] || touch "${STUB}"
done

# ---------------------------------------------------------------------------
}  # end _step6_seed_data
_step6_seed_data

# >>> SECTION: _step6_seed_data_continued_db >>>
_step6_seed_data_continued_db() {
# Configure NPM database
# CRITICAL: must use "better-sqlite3" not "sqlite3" as the knex client.
# config.js checks client === 'better-sqlite3' to determine isSqlite().
# If "sqlite3" is used, isSqlite() returns false, NOW() is used instead of
# datetime('now') and every INSERT fails with SQLITE_ERROR: no such function: NOW
# ---------------------------------------------------------------------------
info "Writing NPM database configuration (SQLite)..."

mkdir -p "${NPM_HOME}/backend/config"
cat > "${NPM_HOME}/backend/config/production.json" <<JSON
{
  "database": {
    "engine": "knex-native",
    "knex": {
      "client": "better-sqlite3",
      "connection": {
        "filename": "${NPM_DATA}/database.sqlite"
      },
      "useNullAsDefault": true
    }
  }
}
JSON

info "SQLite config written."

# ---------------------------------------------------------------------------
}  # end _step6_seed_data_continued_db
_step6_seed_data_continued_db

# >>> SECTION: _step6b_configure_nginx >>>
_step6b_configure_nginx() {
# Configure nginx for NPM — fully self-contained, no docker/rootfs copies
# ---------------------------------------------------------------------------
# ARCHITECTURE CLARIFICATION (critical for understanding why we do this):
#
#   NPM 2.12+ Node.js backend  →  serves port 81 directly (admin UI + API)
#   nginx                      →  serves ports 80 and 443 only (proxy hosts)
#
# docker/rootfs/etc/nginx/conf.d/production.conf declares a server{} on port 81.
# That file is Docker-specific: in Docker, nginx fronts everything. In a native
# install the Node.js backend owns port 81 directly — so production.conf must
# NOT be included or nginx and Node.js both try to bind port 81 → duplicate error.
#
# Solution: write every nginx config file ourselves. Nothing is copied from
# docker/rootfs. We control exactly what is included and where.
# ---------------------------------------------------------------------------
info "Configuring nginx for NPM (self-contained, no docker/rootfs copies)..."

# Ensure stream module is present
if _is_alpine; then
    apk info -e nginx-mod-stream &>/dev/null || _pkg_install nginx-mod-stream
elif ! _nginx_is_org; then
    dpkg -l libnginx-mod-stream 2>/dev/null | grep -q '^ii' \
        || _pkg_install libnginx-mod-stream
fi


# ── Full reset — wipe all nginx configs to a known-empty state ──────────────
rm -f  /etc/nginx/sites-enabled/*
rm -f  /etc/nginx/sites-available/*
rm -f  /etc/nginx/conf.d/*.conf
rm -rf /etc/nginx/conf.d/include
rm -rf /etc/nginx/conf.d/stream
rm -f  /etc/nginx/http.d/*.conf   # Alpine's default site (not included by our nginx.conf)

# ── Create required directory structure ─────────────────────────────────────
mkdir -p /etc/nginx/conf.d/include
mkdir -p /etc/nginx/conf.d/stream
mkdir -p /etc/nginx/conf
# v1.1.20: persistent temp path (was /tmp/nginx/body -- wiped on reboot,
# breaking nginx -t and every NPM "save proxy host" call afterwards).
mkdir -p /var/lib/nginx/body
mkdir -p /data/logs
mkdir -p /data/letsencrypt-acme-challenge/.well-known/acme-challenge
mkdir -p /tmp/letsencrypt-lib
# Default site directories — REQUIRED for Settings > Default Site to work:
# /data/nginx/default_host/ → generateConfig('default') writes here
# /data/nginx/default_www/  → Custom HTML saves index.html here
# Missing either directory causes: empty 200 responses or Node.js crash (502)
mkdir -p /data/nginx/default_host
mkdir -p /data/nginx/default_www
# /data/access/ — htpasswd files written by access-list build();
# missing directory causes 500 Internal Error on every access list save
mkdir -p /data/access
# /data/custom_ssl/ — parent dir for custom SSL cert uploads (npm-<id>/ created on demand);
# writeCustomCert() uses mkdirSync WITHOUT {recursive:true} so parent MUST pre-exist
mkdir -p /data/custom_ssl
mkdir -p /var/lib/nginx/cache/public
mkdir -p /var/lib/nginx/cache/private
# v1.3.2: -R, subdirs from an earlier worker user (www-data) broke large uploads
while read -r _d; do
    if [[ -d "${_d}" ]]; then chown -R "${NGINX_USER}:${NGINX_USER}" "${_d}" 2>/dev/null || true; fi
done < <(_nginx_worker_dirs)
_stale_temp_files | xargs -r rm -f
# nginx includes *.conf from here as root
chmod 755 "${NPM_DATA}/nginx/temp" 2>/dev/null || true

# ── Write resolvers.conf ─────────────────────────────────────────────────────
RESOLVERS=$(awk 'BEGIN{ORS=" "} $1=="nameserver" {
    print ($2 ~ ":") ? "["$2"]" : $2
}' /etc/resolv.conf)
echo "resolver ${RESOLVERS:-127.0.0.1} valid=30s;" > /etc/nginx/conf.d/include/resolvers.conf
info "resolvers.conf: $(cat /etc/nginx/conf.d/include/resolvers.conf)"

# ── Write nginx.conf ─────────────────────────────────────────────────────────
# ARCHITECTURE (NPM 2.13.x native install):
#
#   Node.js backend → port 3000 (internal API + admin UI)
#   nginx port 81   → reverse proxy to localhost:3000  (admin panel, user-facing)
#   nginx port 80   → NPM-managed proxy hosts (HTTP)
#   nginx port 443  → NPM-managed proxy hosts (HTTPS)
#
# The Node.js backend changed from listening on port 81 directly to port 3000.
# nginx must proxy port 81 → 3000 so the admin UI is reachable on the expected port.
cat > /etc/nginx/nginx.conf << 'NGINX_CONF'
# Nginx Proxy Manager — native nginx.conf
# Node.js backend: port 3000 (internal). nginx proxies :81 → :3000 for admin UI.

user __NGINX_USER__;
worker_processes auto;
pid __NGINX_PID__;

include __NGINX_MODULES__;

events {
    worker_connections 1024;
    multi_accept on;
}

http {
    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 90s;
    server_tokens off;
    include /etc/nginx/npm-hide-server[.]conf;
    client_max_body_size 0;
    proxy_read_timeout 90s;
    proxy_send_timeout 90s;
    proxy_connect_timeout 90s;
    types_hash_max_size 2048;
    server_names_hash_bucket_size 1024;

    client_body_temp_path /var/lib/nginx/body 1 2;
    proxy_http_version 1.1;
    proxy_set_header X-Forwarded-Scheme $scheme;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    proxy_set_header Accept-Encoding "";
    proxy_cache off;
    proxy_cache_path /var/lib/nginx/cache/public  levels=1:2 keys_zone=public-cache:30m  max_size=192m;
    proxy_cache_path /var/lib/nginx/cache/private levels=1:2 keys_zone=private-cache:5m  max_size=1024m;

    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    gzip on;
    gzip_disable "msie6";
    gzip_types text/plain text/css application/json application/javascript
               text/xml application/xml text/javascript;

    # Log formats used by NPM-generated proxy host configs
    log_format standard '[$time_local] $status - $request_method $scheme $host "$request_uri" [Client $remote_addr] [Length $body_bytes_sent] [Gzip $gzip_ratio] "$http_user_agent" "$http_referer"';
    log_format proxy    '[$time_local] $status - $request_method $scheme $host "$request_uri" [Client $remote_addr] [Length $body_bytes_sent] [Gzip $gzip_ratio] "$http_user_agent" "$http_referer"';

    access_log __NPM_DATA__/logs/fallback_access.log standard;
    error_log  __NPM_DATA__/logs/fallback_error.log  warn;

    # ── Real IP — trust local subnets (CDN ranges: NPM_CDN_REAL_IP=yes) ─────────
    set_real_ip_from 10.0.0.0/8;
    set_real_ip_from 172.16.0.0/12;
    set_real_ip_from 192.168.0.0/16;
    __CDN_REAL_IP__
    real_ip_header    X-Real-IP;
    real_ip_recursive on;

    # $forward_host, $forward_scheme, $x_forwarded_* (v1.3.5: from NPM's
    # proxy-variables.conf; the installer writes it for NPM < 2.17.1)
    include /etc/nginx/conf.d/include/proxy-variables.conf;

    # ── Resolvers ─────────────────────────────────────────────────────────────
    include /etc/nginx/conf.d/include/resolvers.conf;

    # ── NPM runtime proxy configs ──────────────────────────────────────────────
    include __NPM_DATA__/nginx/default_host/*.conf;
    include __NPM_DATA__/nginx/proxy_host/*.conf;
    include __NPM_DATA__/nginx/redirection_host/*.conf;
    include __NPM_DATA__/nginx/dead_host/*.conf;
    include __NPM_DATA__/nginx/temp/*.conf;

    # ── Custom snippets ────────────────────────────────────────────────────────
    include __NPM_DATA__/nginx/custom/http_top[.]conf;
    include __NPM_DATA__/nginx/custom/http[.]conf;

    # ── Admin UI — port 81 ────────────────────────────────────────────────────
    # NPM 2.13.x ARCHITECTURE:
    #   - Node.js backend: pure API on port 3000 (NO express.static)
    #   - React frontend: static files served by nginx from __NPM_HOME__/frontend/
    #   - nginx port 81: serves static files + proxies /api/* to port 3000
    #
    # The backend has no static file serving — nginx owns the entire admin UI.
    server {
        listen 81;
        listen [::]:81;
        server_name _;
        access_log __NPM_DATA__/logs/fallback_access.log standard;
        error_log  __NPM_DATA__/logs/fallback_error.log  warn;

        # Serve the React SPA static files directly
        root __NPM_HOME__/frontend;
        index index.html;

        # API requests → Node.js backend on port 3000
        # CRITICAL: trailing slash on proxy_pass strips the /api/ prefix
        # so the React app's /api/tokens reaches the backend as /tokens
        location /api/ {
            proxy_pass         http://127.0.0.1:3000/;
            proxy_http_version 1.1;
            proxy_set_header   Host              $host;
            proxy_set_header   X-Real-IP         $remote_addr;
            proxy_set_header   X-Forwarded-For   $proxy_add_x_forwarded_for;
            proxy_set_header   X-Forwarded-Proto $scheme;
            # v1.3.5: TCP peer for the backend login rate limit (NPM 2.17+)
            proxy_set_header   X-NPM-Peer-Addr   $realip_remote_addr;
            include            __PEER_SECRET_CONF__;
            proxy_read_timeout 90s;
        }

        # WebSocket upgrade for live updates
        location /socket.io/ {
            proxy_pass         http://127.0.0.1:3000/socket.io/;
            proxy_http_version 1.1;
            proxy_set_header   Upgrade    $http_upgrade;
            proxy_set_header   Connection "upgrade";
            proxy_set_header   Host       $host;
        }

        # React SPA — serve index.html for all non-file routes
        location / {
            try_files $uri $uri/ /index.html;
        }
    }
}

# Stream block for TCP/UDP proxying
# v1.1.26: log-stream.conf defines log_format "stream" used by stream configs
stream {
    include /etc/nginx/conf.d/include/log-stream[.]conf;
    include __NPM_DATA__/nginx/stream/*.conf;
    include __NPM_DATA__/nginx/custom/stream[.]conf;
}
NGINX_CONF

# Replace placeholders with actual paths (keeps heredoc single-quoted to avoid
# escaping dozens of nginx $ variables)
sed -i "s|__NPM_HOME__|${NPM_HOME}|g; s|__NPM_DATA__|${NPM_DATA}|g; s|__NGINX_USER__|${NGINX_USER}|; s|__NGINX_PID__|${NGINX_PID}|; s|__NGINX_MODULES__|${NGINX_MODULES_GLOB}|; s|__PEER_SECRET_CONF__|${PEER_SECRET_CONF}|" /etc/nginx/nginx.conf

# v1.3.10: anyone can send X-Real-IP through a CDN, so its ranges are opt-in (#6081)
if [[ "${NPM_CDN_REAL_IP}" == "yes" ]]; then
    sed -i 's|__CDN_REAL_IP__|include /etc/nginx/conf.d/include/ip_ranges[.]conf;|' /etc/nginx/nginx.conf
else
    sed -i 's|__CDN_REAL_IP__|# CDN ranges not trusted (upstream #6081); NPM_CDN_REAL_IP=yes to enable|' /etc/nginx/nginx.conf
    if grep -q '^[[:space:]]*include /etc/nginx/conf.d/include/ip_ranges' "${_OLD_NGINX_CONF}" 2>/dev/null; then
        warn "X-Real-IP from CDN ranges is no longer trusted (upstream #6081). Set NPM_CDN_REAL_IP=yes if NPM sits behind a CDN that sends X-Real-IP."
    fi
fi

# v1.3.5: new peer secret per install/update, root-only (NPM 2.17 rate limit)
_PEER_SECRET=$(head -c 32 /dev/urandom | od -An -tx1 | tr -d ' \n')
[[ ${#_PEER_SECRET} -eq 64 ]] || die "Failed to generate the backend peer secret"
( umask 077
  printf 'proxy_set_header X-NPM-Peer-Secret "%s";\n' "${_PEER_SECRET}" > "${PEER_SECRET_CONF}"
  printf 'NPM_PEER_SECRET=%s\n' "${_PEER_SECRET}" > "${PEER_SECRET_ENV}" )
unset _PEER_SECRET

# v1.1.26: warn about dropped nginx.conf lines (not carried over)
if [[ -s "${_OLD_NGINX_CONF}" ]]; then
    _DROPPED=$(python3 - "${_OLD_NGINX_CONF}" /etc/nginx/nginx.conf <<'PYDROP' || true
import re, sys
def lines(path):
    out = []
    for l in open(path, errors="replace"):
        l = re.sub(r"\s+", " ", l.strip())
        # user/pid are set by the installer per nginx build
        if l and not l.startswith(("#", "user ", "pid ")) and l not in ("{", "}"):
            out.append(l)
    return out
new = set(lines(sys.argv[2]))
# v1.3.5: maps moved to conf.d/include/proxy-variables.conf
new |= {"map $http_x_forwarded_proto $x_forwarded_proto {", "map $http_x_forwarded_scheme $x_forwarded_scheme {",
        "map $host $forward_scheme {", "http http;", "https https;", "default $scheme;", "default http;"}
new.add("include /etc/nginx/conf.d/include/ip_ranges[.]conf;")  # v1.3.10: own warning
for l in lines(sys.argv[1]):
    if l not in new:
        print("      " + l)
PYDROP
)
    if [[ -n "${_DROPPED}" ]]; then
        warn "Previous /etc/nginx/nginx.conf had lines the new one does not (backup: ${NGINX_BACKUP:-/var/backups/etc-nginx.bak-*.tar.gz}):"
        echo "${_DROPPED}"
        warn "To keep custom http-level directives across updates, put them in ${NPM_DATA}/nginx/custom/http.conf (included by nginx.conf)."
    fi
fi
rm -f "${_OLD_NGINX_CONF}"

# Symlink for tools that expect /etc/nginx/conf/nginx.conf
ln -sf /etc/nginx/nginx.conf /etc/nginx/conf/nginx.conf 2>/dev/null || true

# ── Dummy SSL certs ───────────────────────────────────────────────────────────
# NPM's generated HTTPS server blocks reference these until real certs exist
mkdir -p "${NPM_DATA}/nginx"
if [[ ! -f "${NPM_DATA}/nginx/dummykey.pem" ]]; then
    info "Generating dummy SSL certificate..."
    openssl req -new -newkey rsa:2048 -days 3650 -nodes -x509 \
        -subj "/O=Nginx Proxy Manager/OU=Dummy Certificate/CN=localhost" \
        -keyout "${NPM_DATA}/nginx/dummykey.pem" \
        -out    "${NPM_DATA}/nginx/dummycert.pem" \
        2>/dev/null
    info "Dummy SSL cert generated."
fi

# ── Copy Docker rootfs conf.d/include files ──────────────────────────────────
# CRITICAL: The NPM proxy_host.conf template uses relative includes like:
#   include conf.d/include/proxy.conf;
#   include conf.d/include/block-exploits.conf;
#   include conf.d/include/force-ssl.conf; etc.
# These files live in docker/rootfs/etc/nginx/conf.d/include/ in the git repo.
# Without them, nginx -t FAILS when NPM tries to write any proxy host config,
# causing the config to be silently rolled back. The proxy host appears in the
# database but no nginx conf file is written → proxy never works.
if [[ -d "${NPM_TMP}/docker/rootfs/etc/nginx/conf.d/include" ]]; then
    cp "${NPM_TMP}/docker/rootfs/etc/nginx/conf.d/include/"*.conf         /etc/nginx/conf.d/include/ 2>/dev/null || true
    log "Copied nginx include files (proxy.conf, block-exploits.conf, etc.)"
else
    warn "docker/rootfs/etc/nginx/conf.d/include not found ${G_DASH} proxy host configs may fail"
fi
# v1.3.5: NPM < 2.17.1 has the maps in its own nginx.conf, not in an include
if [[ ! -f /etc/nginx/conf.d/include/proxy-variables.conf ]]; then
    cat > /etc/nginx/conf.d/include/proxy-variables.conf <<'PROXYVARS'
# Written by npm-installer.sh (NPM < 2.17.1 has no proxy-variables.conf)
map $host $forward_scheme {
	default http;
}
map $http_x_forwarded_proto $x_forwarded_proto {
	"http" "http";
	"https" "https";
	default $scheme;
}
map $http_x_forwarded_scheme $x_forwarded_scheme {
	"http" "http";
	"https" "https";
	default $scheme;
}
PROXYVARS
fi
# v1.3.5: NPM 2.17 dropped $hsts_header; keep it for Advanced configs using it (upstream #6059)
if grep -qs 'hsts_header_plain' "${NPM_HOME}/backend/templates/_hsts_map.conf"; then
    cat >> /etc/nginx/conf.d/include/proxy-variables.conf <<'HSTSCOMPAT'

# Written by npm-installer.sh: $hsts_header from NPM < 2.17 (upstream #6059)
map $scheme $hsts_header {
	https "max-age=63072000; preload";
}
HSTSCOMPAT
fi

# ── Create custom snippet stubs for NPM template includes ─────────────────────
# NPM templates reference these via glob patterns like server_proxy[.]conf
# nginx -t fails if the include directive matches zero files (it's OK if the
# file exists but is empty). Create all stubs at install time.
mkdir -p /data/nginx/custom
for _stub in server_proxy root_top root_end root http_top http events stream; do
    touch "/data/nginx/custom/${_stub}.conf" 2>/dev/null || true
done

# ── Copy letsencrypt.ini ──────────────────────────────────────────────────────
[[ -f "${NPM_TMP}/docker/rootfs/etc/letsencrypt.ini" ]] && \
    cp "${NPM_TMP}/docker/rootfs/etc/letsencrypt.ini" /etc/letsencrypt.ini

# v1.3.3: NPM does not reload nginx after a renewal (upstream #5943), so the
# old cert stays loaded. certbot runs this hook for NPM and system renewals.
mkdir -p "${LE_RELOAD_HOOK%/*}"
cat > "${LE_RELOAD_HOOK}" << 'LEHOOK'
#!/bin/sh
# npm-native: load renewed certificates (NPM does not reload nginx, upstream #5943)
nginx -t -q 2>/dev/null || { echo "npm-reload-nginx: nginx -t failed, not reloading" >&2; exit 0; }
if command -v systemctl >/dev/null 2>&1 && systemctl is-active -q nginx; then
    systemctl reload nginx
elif command -v rc-service >/dev/null 2>&1; then
    rc-service nginx reload
else
    nginx -s reload
fi
LEHOOK
chmod 755 "${LE_RELOAD_HOOK}"

# v1.3.4: certs deleted in NPM keep their certbot lineage, so the system
# certbot timer keeps renewing them until Let's Encrypt pauses the name.
# npm-certbot-prune moves those lineages to /var/backups.
mkdir -p "${LE_PRUNE%/*}"    # no /usr/local/sbin on Alpine
cat > "${LE_PRUNE}" << LEPRUNE
#!/bin/sh
# npm-native: move certbot lineages of certs deleted in NPM out of /etc/letsencrypt
# so certbot stops renewing them. --dry-run only lists them.
DB=${NPM_DATA}/database.sqlite
LE=/etc/letsencrypt
[ -d "\$LE/renewal" ] && [ -r "\$DB" ] || exit 0
# only certs NPM marks deleted; unknown ids (restore, other tools) are left alone
ids=\$(sqlite3 "\$DB" "SELECT id FROM certificate WHERE is_deleted=1" 2>/dev/null) || exit 0
dest=""
for c in "\$LE"/renewal/npm-*.conf; do
    [ -e "\$c" ] || continue
    n=\${c##*/}; n=\${n%.conf}; id=\${n#npm-}
    case "\$id" in ''|*[!0-9]*) continue ;; esac
    echo "\$ids" | grep -qx "\$id" || continue
    grep -rqs -- "/live/\$n/" ${NPM_DATA}/nginx && continue    # still used by a host config
    if [ "\$1" = "--dry-run" ]; then echo "\$n"; continue; fi
    if [ -z "\$dest" ]; then
        dest=/var/backups/letsencrypt-inactive-\$(date +%Y%m%d%H%M%S)
        mkdir -p "\$dest/renewal" "\$dest/live" "\$dest/archive"
    fi
    mv "\$c" "\$dest/renewal/"
    for d in live archive; do [ -d "\$LE/\$d/\$n" ] && mv "\$LE/\$d/\$n" "\$dest/\$d/"; done
    echo "npm-certbot-prune: \$n is not active in NPM, moved to \$dest"
    logger -t npm-certbot-prune "\$n moved to \$dest" 2>/dev/null || true
done
exit 0
LEPRUNE
chmod 755 "${LE_PRUNE}"
"${LE_PRUNE}" || true
# run it before every system certbot renewal (Debian/Ubuntu certbot.timer)
if ! _is_alpine && [[ -n "$(systemctl list-unit-files certbot.service --no-legend 2>/dev/null)" ]]; then
    mkdir -p /etc/systemd/system/certbot.service.d
    printf '%s\n' "# npm-native: skip certs deleted in NPM" "[Service]" "ExecStartPre=-${LE_PRUNE}" \
        > /etc/systemd/system/certbot.service.d/npm-prune.conf
    systemctl daemon-reload &>/dev/null || true
fi

# ── Copy default web root (404 pages etc.) ───────────────────────────────────
mkdir -p /var/www/html
[[ -d "${NPM_TMP}/docker/rootfs/var/www/html" ]] && \
    cp -r "${NPM_TMP}/docker/rootfs/var/www/html/"* /var/www/html/ 2>/dev/null || true

# ── Validate and start nginx ──────────────────────────────────────────────────
# v1.1.26: warn about removed files that were not recreated
_GONE_FILES=""
while IFS= read -r _f; do
    [[ -n "${_f}" && ! -e "/etc/nginx/${_f}" ]] && _GONE_FILES+="      /etc/nginx/${_f}"$'\n'
done <<< "${_OLD_NGINX_FILES:-}"
if [[ -n "${_GONE_FILES}" ]]; then
    warn "Removed from /etc/nginx and not recreated (backup: ${NGINX_BACKUP:-/var/backups/etc-nginx.bak-*.tar.gz}):"
    echo -n "${_GONE_FILES}"
fi

_setup_hide_server

nginx -t &>/dev/null || die "nginx config test failed ${G_DASH} run: nginx -t for details."

if _is_alpine; then
    _svc_enable nginx || true
    _svc_enabled nginx || warn "nginx may not be enabled for autostart ${G_DASH} run: rc-update add nginx default"
    log "nginx enabled for autostart."
    _svc restart nginx || _svc start nginx || true
    sleep 1
    _svc_active nginx || die "nginx failed to start ${G_DASH} run: rc-service nginx start  or: tail /var/log/nginx/error.log"
    log "nginx configured, enabled, and running."
    return 0
fi

# Enable nginx to start on boot and verify the symlink was created
systemctl enable nginx 2>/dev/null || true
systemctl is-enabled nginx &>/dev/null || warn "nginx may not be enabled for autostart ${G_DASH} run: systemctl enable nginx"
log "nginx enabled for autostart."  
# Redirect all 3 fds: systemd uses isatty(stdout) to decide whether to stream journal.
# With stdout=/dev/null, isatty() returns false → no journal stream registered.
# Quiet nginx restart — same drop-in trick to stop journald forwarding to terminal
_NGINX_DPD="/etc/systemd/system/nginx.service.d"
_NGINX_DPF="${_NGINX_DPD}/99-install-quiet.conf"
mkdir -p "${_NGINX_DPD}"
printf '[Service]\nStandardOutput=append:/var/log/nginx-install.log\nStandardError=append:/var/log/nginx-install.log\n' > "${_NGINX_DPF}"
systemctl daemon-reload </dev/null >/dev/null 2>&1
systemctl restart nginx </dev/null >/dev/null 2>&1 || true
sleep 1
rm -f "${_NGINX_DPF}" 2>/dev/null || true
rmdir --ignore-fail-on-non-empty "${_NGINX_DPD}" 2>/dev/null || true
systemctl daemon-reload </dev/null >/dev/null 2>&1
# Verify nginx actually started — if not, die with a clear error
if ! systemctl is-active --quiet nginx 2>/dev/null; then
    systemctl start nginx 2>/dev/null || true
    sleep 2
fi
if systemctl is-active --quiet nginx 2>/dev/null; then
    log "nginx configured, enabled, and running."
else
    die "nginx failed to start ${G_DASH} run: systemctl status nginx  or: journalctl -u nginx -n 30"
fi

# ---------------------------------------------------------------------------
}  # end _step6b_configure_nginx
_step6b_configure_nginx

# >>> SECTION: _step6c_logrotate >>>
_step6c_logrotate() {
# Configure logrotate for NPM
# ---------------------------------------------------------------------------
# v1.3.8: keep a locally changed "rotate N" (days kept) across updates
_LR_ROTATE=$(awk '$1=="rotate" && $2 ~ /^[0-9]+$/ {print $2; exit}' /etc/logrotate.d/nginx-proxy-manager 2>/dev/null || true)
_LR_ROTATE="${_LR_ROTATE:-14}"
[[ "${_LR_ROTATE}" == 14 ]] || info "logrotate: keeping rotate ${_LR_ROTATE} (days of logs kept)"
cat > /etc/logrotate.d/nginx-proxy-manager <<LOGROTATE
${NPM_DATA}/logs/*.log {
    daily
    missingok
    rotate ${_LR_ROTATE}
    compress
    delaycompress
    notifempty
    sharedscripts
    postrotate
        nginx -s reopen 2>/dev/null || true
    endscript
}
LOGROTATE

# ---------------------------------------------------------------------------
}  # end _step6c_logrotate
_step6c_logrotate

# >>> SECTION: _step7_systemd_service >>>
_step7_systemd_service() {
# Create systemd service
# ---------------------------------------------------------------------------
step "Step 7/7 ${G_DASH} Creating $(_is_alpine && echo OpenRC || echo systemd) service and starting NPM"

if _is_alpine; then
    # v1.3.1: OpenRC lists every file in init.d as a service, so move old backups out
    for _b in "${NPM_UNIT}".bak-*; do
        if [[ -f "${_b}" ]]; then mkdir -p /var/backups && mv "${_b}" /var/backups/; fi
    done
    if [[ "${INSTALL_MODE}" == "update" && -f "${NPM_UNIT}" ]]; then
        mkdir -p /var/backups
        UNIT_BACKUP="/var/backups/${NPM_UNIT##*/}.bak-$(date +%Y%m%d%H%M%S)"
        cp "${NPM_UNIT}" "${UNIT_BACKUP}" 2>/dev/null && warn "Existing OpenRC script backed up to ${UNIT_BACKUP}"
        warn "Replacing ${NPM_UNIT}. Put local overrides in /etc/conf.d/${NPM_SERVICE} (preserved)."
    fi
    _CERTBOT_EXPORT=""
    [[ -n "${_CERTBOT_VER:-}" ]] && _CERTBOT_EXPORT="export CERTBOT_VERSION=${_CERTBOT_VER}"
    # supervise-daemon restarts node on crash (like Restart=on-failure)
    cat > "${NPM_UNIT}" <<OPENRC
#!/sbin/openrc-run
# Nginx Proxy Manager (written by npm-installer.sh)
description="Nginx Proxy Manager"

supervisor=supervise-daemon
command=/usr/bin/node
command_args="index.js --abort_on_uncaught_exception --max_old_space_size=250"
directory="${NPM_HOME}/backend"
output_log="/var/log/${NPM_SERVICE}.log"
error_log="/var/log/${NPM_SERVICE}.log"
respawn_delay=10
respawn_max=0

# prepend only: openrc-run needs its own helper dirs in PATH
export PATH="/opt/certbot/bin:\${PATH}"
export NODE_ENV=production
export SUPPRESS_NO_CONFIG_WARNING=1
export NGINX_BINARY=/usr/sbin/nginx
${_CERTBOT_EXPORT}
# v1.3.5: NPM_PEER_SECRET for the login rate limit (NPM 2.17+)
[ -r ${PEER_SECRET_ENV} ] && export "\$(cat ${PEER_SECRET_ENV})"

depend() {
    need net nginx
    use dns logger
}

start_pre() {
    mkdir -p /tmp/letsencrypt-lib ${NPM_DATA}/letsencrypt-acme-challenge/.well-known/acme-challenge \\
        ${NPM_DATA}/nginx/default_host ${NPM_DATA}/nginx/default_www ${NPM_DATA}/access ${NPM_DATA}/custom_ssl
}
OPENRC
    chmod 755 "${NPM_UNIT}"
    _svc_enable "${NPM_SERVICE}" || true
    if _svc_enabled "${NPM_SERVICE}"; then
        log "Service ${NPM_SERVICE} enabled for autostart on boot."
    else
        warn "Service ${NPM_SERVICE} may not be enabled ${G_DASH} run: rc-update add ${NPM_SERVICE} default"
    fi
    _svc restart "${NPM_SERVICE}" || _svc start "${NPM_SERVICE}" || true
    return 0
fi

# v1.1.10 (#5): back up + warn before replacing the main unit. Drop-ins
# under ${NPM_SERVICE}.service.d/ (added via `systemctl edit`) are
# preserved across the rewrite; lines added directly to the main unit
# (Environment=DEBUG=..., custom ExecStart args) are lost.
if [[ "${INSTALL_MODE}" == "update" ]] && [[ -f "${NPM_UNIT}" ]]; then
    mkdir -p /var/backups
    UNIT_BACKUP="/var/backups/${NPM_UNIT##*/}.bak-$(date +%Y%m%d%H%M%S)"
    if cp "${NPM_UNIT}" "${UNIT_BACKUP}" 2>/dev/null; then
        warn "Existing systemd unit backed up to ${UNIT_BACKUP}"
    fi
    warn "Replacing main systemd unit. Drop-ins under ${NPM_SERVICE}.service.d/ are preserved; Environment= / ExecStart= lines added directly to the main unit will be lost."
fi

# v1.1.24 (issue #8): only emit the CERTBOT_VERSION line when we actually
# detected a version. An empty value would give pip "acme==" which is just
# as broken as "acme==undefined", so omitting the line is the safe fallback
# (NPM then behaves exactly as it did before this fix, rather than worse).
if [[ -n "${_CERTBOT_VER:-}" ]]; then
    _CERTBOT_ENV_LINE="Environment=CERTBOT_VERSION=${_CERTBOT_VER}"
else
    _CERTBOT_ENV_LINE=""
fi

cat > "${NPM_UNIT}" <<SERVICE
[Unit]
Description=Nginx Proxy Manager
Documentation=https://nginxproxymanager.com
After=network.target nginx.service
Wants=nginx.service

[Service]
Type=simple
WorkingDirectory=${NPM_HOME}/backend
# Explicit PATH ensures certbot/nginx are found regardless of how systemd
# initialises the environment (certbot lives at /usr/bin/certbot)
Environment=PATH=/opt/certbot/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
Environment=NODE_ENV=production
Environment=SUPPRESS_NO_CONFIG_WARNING=1
Environment=LD_PRELOAD=
# Tell the backend where nginx lives so it can reload configs
Environment=NGINX_BINARY=/usr/sbin/nginx
# v1.3.5: NPM_PEER_SECRET for the login rate limit (NPM 2.17+)
EnvironmentFile=-${PEER_SECRET_ENV}
# v1.1.24 (issue #8): NPM substitutes this into the pip requirement for
# every certbot DNS plugin it installs. Unset -> "acme==undefined" -> pip
# rejects it. Empty -> "acme==" -> pip also rejects it. The line is built
# above and expands to nothing when detection failed, so a broken pin can
# never reach the unit.
${_CERTBOT_ENV_LINE}
# Ensure required runtime directories exist before starting
# /tmp/letsencrypt-lib  → certbot --work-dir (REQUIRED: certbot will not create it)
# /data/letsencrypt-acme-challenge → certbot webroot for HTTP-01 ACME challenge
# v1.1.20: /tmp/nginx/body removed from ExecStartPre -- client_body_temp_path
# now lives at /var/lib/nginx/body (persistent), created once at install.
ExecStartPre=-/bin/mkdir -p /tmp/letsencrypt-lib /data/letsencrypt-acme-challenge/.well-known/acme-challenge /data/nginx/default_host /data/nginx/default_www /data/access /data/custom_ssl
# Ensure nginx is running when we start — on reboot nginx may start slightly later
ExecStartPre=-/bin/systemctl start nginx
ExecStart=/usr/bin/node index.js --abort_on_uncaught_exception --max_old_space_size=250
ExecReload=/bin/kill -HUP \$MAINPID
Restart=on-failure
RestartSec=10
StandardOutput=journal
StandardError=journal
SyslogIdentifier=npm
# Runs as root: required for certbot privileged operations, nginx reload,
# and binding to ports 80/443. NoNewPrivileges prevents child processes
# from gaining additional privileges via setuid/setgid binaries.
User=root
Group=root
NoNewPrivileges=yes

[Install]
WantedBy=multi-user.target
SERVICE

systemctl daemon-reload

# Enable NPM service for autostart on boot — critical: without this the service
# will not start after a reboot.
systemctl enable "${NPM_SERVICE}" 2>/dev/null || true
if systemctl is-enabled "${NPM_SERVICE}" &>/dev/null; then
    log "Service ${NPM_SERVICE} enabled for autostart on boot."
else
    warn "Service ${NPM_SERVICE} may not be enabled ${G_DASH} run: systemctl enable ${NPM_SERVICE}"
fi

# ── ROOT CAUSE of journal leak ────────────────────────────────────────────
# The unit has StandardOutput=journal. When npm writes to stdout/stderr,
# journald receives it and forwards it to EVERY active login session's pts
# device via logind session tracking — completely bypassing any fd redirects
# on systemctl. Our </dev/null >/dev/null on systemctl only affects
# systemctl's own output; journald uses /dev/pts/N directly.
#
# FIX: Temporary drop-in overrides StandardOutput to a log file for both
# the NPM service and nginx. No output reaches journald during startup,
# so journald has nothing to forward to the terminal. Drop-ins are removed
# after the service is confirmed running; future restarts log to journal
# as normal.
_DROPIN_DIR="/etc/systemd/system/${NPM_SERVICE}.service.d"
_DROPIN="${_DROPIN_DIR}/99-install-quiet.conf"
_NGINX_DROPIN_DIR="/etc/systemd/system/nginx.service.d"
_NGINX_DROPIN="${_NGINX_DROPIN_DIR}/99-install-quiet.conf"
mkdir -p "${_DROPIN_DIR}" "${_NGINX_DROPIN_DIR}"
printf '[Service]\nStandardOutput=append:/var/log/nginx-proxy-manager.log\nStandardError=append:/var/log/nginx-proxy-manager.log\n'     > "${_DROPIN}"
printf '[Service]\nStandardOutput=append:/var/log/nginx-install.log\nStandardError=append:/var/log/nginx-install.log\n'     > "${_NGINX_DROPIN}"
systemctl daemon-reload </dev/null >/dev/null 2>&1

systemctl start "${NPM_SERVICE}" </dev/null >/dev/null 2>&1

# ---------------------------------------------------------------------------
}  # end _step7_systemd_service
_step7_systemd_service

# >>> SECTION: _step7b_wait_for_service >>>
_step7b_wait_for_service() {
# Wait for service to be ready — poll only, no journal output
# ---------------------------------------------------------------------------
RETRIES=30
INTERVAL=2
ELAPSED=0

printf "  ${DIM}Starting service...${NC}"
while [[ ${RETRIES} -gt 0 ]]; do
    if curl -sf "http://127.0.0.1:${ADMIN_PORT}/" &>/dev/null; then
        break
    fi
    sleep ${INTERVAL}
    RETRIES=$(( RETRIES - 1 ))
    ELAPSED=$(( ELAPSED + INTERVAL ))
    printf "."
done
echo ""

# Drop-ins served their purpose — remove them so future restarts use journal.
if ! _is_alpine; then
    rm -f "${_DROPIN}" "${_NGINX_DROPIN}" 2>/dev/null || true
    rmdir --ignore-fail-on-non-empty "${_DROPIN_DIR}" "${_NGINX_DROPIN_DIR}" 2>/dev/null || true
    systemctl daemon-reload </dev/null >/dev/null 2>&1
fi

if [[ ${RETRIES} -eq 0 ]]; then
    echo ""
    warn "NPM did not respond within $((30 * INTERVAL))s."
    warn "Check: $(_log_hint)"
else
    # v1.1.9 (#6): beyond connectivity — verify the API actually reports OK.
    # Express binds the port the moment Node starts, BEFORE knex migrations
    # finish (or fail). Without this check, a migration failure looks like
    # a successful start. Up to 3 attempts, 2s apart, total <=6s extra.
    _API_HEALTH="?"
    for _attempt in 1 2 3; do
        _API_HEALTH=$(curl -sf --max-time 5 "http://127.0.0.1:${ADMIN_PORT}/api/" 2>/dev/null \
            | python3 -c "import sys,json; print(json.load(sys.stdin).get('status','?'))" 2>/dev/null || echo "?")
        [[ "${_API_HEALTH}" == "OK" ]] && break
        sleep 2
    done
    if [[ "${_API_HEALTH}" == "OK" ]]; then
        log "NPM is up and responding (API health: OK)."
    else
        warn "Service responding on port ${ADMIN_PORT}, but /api/ returned '${_API_HEALTH}' instead of OK."
        warn "Likely cause: knex migration failure. Check: $(_log_hint)"
        # v1.1.16: surface the unhealthy API to _finalize so it can print
        # a yellow "completed with warnings" banner instead of green
        # "Installation Complete".
        _INSTALL_HEALTH="api_unhealthy"
    fi
fi

# ---------------------------------------------------------------------------
}  # end _step7b_wait_for_service
_step7b_wait_for_service

# >>> SECTION: _finalize >>>
_finalize() {
# Cleanup build artifacts
# ---------------------------------------------------------------------------
vrun rm -rf "${NPM_TMP}"
# v1.3.2: pnpm falls back to a store in /tmp (often tmpfs, ~500 MB)
rm -rf /tmp/.pnpm-store
find /tmp -maxdepth 1 -name 'npm-*' -mmin +1440 -exec rm -rf {} + 2>/dev/null || true

# v1.1.19: if we created a swap file at preflight, ask whether to keep,
# persist via /etc/fstab, or remove. Default (pressing Enter or non-tty) =
# keep it active for this boot only.
if [[ -n "${_CREATED_SWAP:-}" ]]; then
    echo ""
    info "Swap file ${_CREATED_SWAP} (${_CREATED_SWAP_SIZE} MB) was created for this install."
    if [[ -t 0 ]]; then
        echo "  Options:"
        echo "    1) Keep permanently (add to /etc/fstab so it survives reboots)"
        echo "    2) Remove now (swapoff + rm)"
        echo "    k) Keep for this boot only (default)"
        echo ""
        read -rp "  Choice [1/2/k]: " _SWAP_CHOICE || true
        case "${_SWAP_CHOICE}" in
            1)
                if grep -qE "^${_CREATED_SWAP}[[:space:]]" /etc/fstab 2>/dev/null; then
                    info "${_CREATED_SWAP} already listed in /etc/fstab"
                else
                    echo "${_CREATED_SWAP} none swap sw 0 0" >> /etc/fstab
                    log "Appended to /etc/fstab ${G_DASH} swap will persist across reboots"
                fi ;;
            2)
                swapoff "${_CREATED_SWAP}" 2>/dev/null && rm -f "${_CREATED_SWAP}" \
                    && log "Swap removed (${_CREATED_SWAP_SIZE} MB freed)"
                ;;
            *)
                info "Swap stays active until next reboot. To remove later:"
                info "  sudo swapoff ${_CREATED_SWAP} && sudo rm ${_CREATED_SWAP}"
                ;;
        esac
    else
        info "Non-interactive mode: swap remains active. Add to /etc/fstab for persistence."
    fi
fi

# v1.1.10 (#7): prune old ${NPM_HOME}.bak-* directories after a successful
# install. Each backup carries node_modules (~400 MB), so unbounded
# accumulation eats /opt. Keeps NPM_KEEP_BACKUPS most recent (default 2).
# Set NPM_KEEP_BACKUPS=0 to wipe all, NPM_KEEP_BACKUPS=999 to keep
# essentially everything.
_KEEP=${NPM_KEEP_BACKUPS:-2}
if [[ "${_KEEP}" =~ ^[0-9]+$ ]]; then
    _STALE=$( { ls -1dt "${NPM_HOME}".bak-* 2>/dev/null || true; } | tail -n +$(( _KEEP + 1 )))
    if [[ -n "${_STALE}" ]]; then
        _N=$(echo "${_STALE}" | wc -l)
        info "Pruning ${_N} old install backup(s), keeping ${_KEEP} most recent (override via NPM_KEEP_BACKUPS=N)"
        echo "${_STALE}" | xargs -r rm -rf
    fi
fi

# ---------------------------------------------------------------------------
# Final status + summary
# ---------------------------------------------------------------------------
HOST_IP=$(_host_ip)

echo ""
# v1.1.16: banner colour reflects API health detected in _step7b. Green for
# a clean install, yellow if /api/ didn'''t return {status:OK} after start.
_BAR="${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}${G_HBAR2}"
if [[ "${_INSTALL_HEALTH:-ok}" == "ok" ]]; then
    echo -e "${BOLD}${GREEN}${G_TL2}${_BAR}${G_TR2}${NC}"
    echo -e "${BOLD}${GREEN}${G_VBAR2}      Nginx Proxy Manager ${G_DASH} Installation Complete         ${G_VBAR2}${NC}"
    echo -e "${BOLD}${GREEN}${G_BL2}${_BAR}${G_BR2}${NC}"
else
    echo -e "${BOLD}${YELLOW}${G_TL2}${_BAR}${G_TR2}${NC}"
    echo -e "${BOLD}${YELLOW}${G_VBAR2}  Nginx Proxy Manager ${G_DASH} Install completed with warnings  ${G_VBAR2}${NC}"
    echo -e "${BOLD}${YELLOW}${G_BL2}${_BAR}${G_BR2}${NC}"
fi
echo ""
echo -e "  ${CYAN}Admin Panel :${NC} ${BOLD}http://${HOST_IP}:${ADMIN_PORT}${NC}"
echo -e "  ${CYAN}Version     :${NC} v${NPM_VERSION}"
echo -e "  ${CYAN}Service     :${NC} ${NPM_SERVICE}"
echo ""
if [[ "${_INSTALL_HEALTH:-ok}" != "ok" ]]; then
    echo -e "  ${YELLOW}API health   :${NC} ${_INSTALL_HEALTH} ${G_DASH} the service started but /api/ is not returning OK."
    echo -e "  ${DIM}Investigate with:${NC}"
    echo -e "    ${DIM}sudo $(_log_hint)${NC}"
    echo -e "    ${DIM}sudo bash $0 --verify${NC}"
    echo ""
fi
echo -e "  ${YELLOW}${G_ARROW_HEAVY}  Open the admin panel to create your account.${NC}"
echo ""
# Safety net: close both stdout and stderr after all output is done.
# Any residual journal stream that systemd registered against this TTY will
# receive EBADF on its next write() and terminate.
exec >/dev/null 2>&1
}  # end _finalize
_finalize

