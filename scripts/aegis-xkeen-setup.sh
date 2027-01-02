#!/bin/sh
# Aegis One-Shot XKeen (Xray / Mihomo) setup script for Keenetic / Netcraze (Entware/OPKG).
# Strict POSIX /bin/sh (BusyBox ash compatible, zero bashisms).
set -eu
umask 077
unset HISTFILE || true
HISTSIZE=0
HISTFILESIZE=0
export HISTSIZE HISTFILESIZE

# ---------------------------------------------------------------------------
# Configurable paths & hooks (production router defaults when unset)
# ---------------------------------------------------------------------------
AEGIS_OPT="${AEGIS_OPT:-/opt}"
AEGIS_TMP="${AEGIS_TMP:-/tmp}"
AEGIS_NDMC="${AEGIS_NDMC:-/bin/ndmc}"
AEGIS_RCI_BASE="${AEGIS_RCI_BASE:-http://127.0.0.1:79}"
AEGIS_PROC_MEMINFO="${AEGIS_PROC_MEMINFO:-/proc/meminfo}"
AEGIS_PROC_MOUNTS="${AEGIS_PROC_MOUNTS:-/proc/mounts}"
AEGIS_KERNEL_RELEASE_FILE="${AEGIS_KERNEL_RELEASE_FILE:-/proc/sys/kernel/osrelease}"
AEGIS_PROC_NET_DIR="${AEGIS_PROC_NET_DIR:-/proc/net}"
AEGIS_SYS_MOD_ROOT="${AEGIS_SYS_MOD_ROOT:-}"
AEGIS_CANARY_SECONDS="${AEGIS_CANARY_SECONDS:-180}"
AEGIS_STDIN_TIMEOUT="${AEGIS_STDIN_TIMEOUT:-45}"
AEGIS_SKIP_UID_CHECK="${AEGIS_SKIP_UID_CHECK:-0}"
AEGIS_SKIP_KEY_PROBE="${AEGIS_SKIP_KEY_PROBE:-0}"
AEGIS_XKEEN_RELEASE_API="${AEGIS_XKEEN_RELEASE_API:-https://api.github.com/repos/jameszeroX/XKeen/releases/latest}"
AEGIS_XRAY_RELEASE_API="${AEGIS_XRAY_RELEASE_API:-https://api.github.com/repos/XTLS/Xray-core/releases/latest}"
AEGIS_MIHOMO_RELEASE_API="${AEGIS_MIHOMO_RELEASE_API:-https://api.github.com/repos/MetaCubeX/mihomo/releases/latest}"

# Append Entware & system sbin dirs at the end of PATH so sandbox mocks stay first
PATH="${PATH}:${AEGIS_OPT}/bin:${AEGIS_OPT}/sbin:/usr/sbin:/sbin"
export PATH

# ---------------------------------------------------------------------------
# Runtime state (strictly RAM-only in $AEGIS_TMP)
# ---------------------------------------------------------------------------
LOCK_DIR="${AEGIS_TMP}/.aegis-xkeen-setup.lock"
WORK="${AEGIS_TMP}/.aegis-xk.$$"
STATE_DIR="${AEGIS_TMP}/.aegis-stage1-state.d"
CANARY_ARM_FILE="${AEGIS_TMP}/.aegis-canary-armed"
CANARY_PID_FILE="${AEGIS_TMP}/.aegis-canary.pid"

LOCK_HELD=0
WORK_CREATED=0
PC_BOOT_TMP=""
STTY_ECHO_OFF=0
CANARY_ARMED_BY_US=0
CANARY_HANDOFF=0
CONFIGS_SWAPPED=0
CONFIGS_EVER_SWAPPED=0
PRERUN_SNAPSHOT_TAKEN=0
CLEANUP_DONE=0
PROBE_XRAY_PID=""
PROBE_VPN_IP=""
RLT_CHILD_PID=""
RESOLVED_RELEASE_TAG=""
STAGE_DAT=""
STAGE_CFG=""
STAGE_MIHOMO=""
PRERUN_WAS_INSTALLED="false"
PRERUN_HAD_XKEEN_JSON="false"
PRERUN_PREV_CORE="xray"
PRERUN_HAD_MIHOMO_CFG="false"
PRERUN_HAD_XRAY_CFGS="false"
BACKUP_WAS_RUNNING="false"

MODE="lazy"
ACTION="run"
TWO_PHASE=0
STAGE1=0
WAIT_STDIN_VERDICT=0
BUNDLE_PATH=""

PC_BOOTSTRAP_OPKG=0
PC_VERIFY_AUTH=0
PC_OUT_OPKG_PASS=""
PC_OUT_HOST_FILE=""
PC_OUT_PORT_FILE=""
PC_HOST=""
PC_PORT="222"
PC_DISK=""
PC_FORCE_INSTALL=0
PC_SSH_HOSTKEY_CHANGED=0
PC_SSH_LAST_OUT=""
NDM_BASE=""
NDM_TLS_OPT=""
NDM_LOGIN=""
NDM_PASS=""
OPKG_PASS=""
PC_ARCH=""
PC_MODEL=""
PC_RELEASE=""
PC_COMPS=""
PC_MISSING_COMPS=""

BUNDLE_PARSED=0
BUNDLE_FMT=""
BUNDLE_CORE="xray"
BUNDLE_SCOPE="device"
BUNDLE_INBOUND="hybrid"
BUNDLE_AUTO_UPDATE="true"
BUNDLE_AUTO_START="true"
BUNDLE_PUB_BASE="https://raw.githubusercontent.com/anten-ka/aegis/main/"
BUNDLE_NEED_SITE_DAT="true"
BUNDLE_NEED_IP_DAT="true"
BUNDLE_CRON="17 4 * * *"

RCI_TOKEN=""
BOOTSTRAPPED_RCI_TOKEN=""
NDMS_RELEASE=""
NDMS_MAJOR=0
NDMS_MINOR=0
NDMS_MODEL=""
OPT_FSTYPE="unknown"
MAX_BACKUPS=3
MISSING_OPKG_PKGS=""
HAS_GEOIPSET=0
PREFLIGHT_FAILS=0
KVER=""
POLICY_NAME="xkeen"
POLICY_ID=""
POLICY_MARK=""
POLICY_TABLE=""
POLICY_MUTATED=0

# ---------------------------------------------------------------------------
# Logging & prompt helpers (user-facing messages in concise Russian)
# ---------------------------------------------------------------------------
log_ok()   { printf '[OK]   %s\n' "$*" >&2; }
log_warn() { printf '[WARN] %s\n' "$*" >&2; }
log_fail() { printf '[FAIL] %s\n' "$*" >&2; }
log_info() { printf '[INFO] %s\n' "$*" >&2; }
die()      { log_fail "$*"; exit 1; }

usage() {
    cat >&2 <<'EOF'
Использование: aegis-xkeen-setup.sh [режим] [параметры]
  --lazy --two-phase --stage1 --bundle <файл>   Автоустановка, фаза 1 (с предохранителем)
  --lazy --wait-stdin-verdict [--bundle <файл>] Автоустановка, ожидание COMMIT/ABORT по stdin
  --lazy --bundle <файл>                        Автоустановка в прямой SSH-сессии
  --guided [--bundle <файл>]                    Пошаговый мастер с подтверждениями
  --commit [--bundle <файл>]                    Снять предохранитель и завершить настройку
  --abort                                       Снять предохранитель и выполнить откат
  --skip-key-probe                              Пропустить локальный тест VPN-ключа
  --pc-bootstrap-opkg --host <H> --port <P> [--disk <DISK>] [--force-opkg-install]
                                                Запуск/установка Entware (OPKG) с ПК через веб-API роутера
EOF
}

# ---------------------------------------------------------------------------
# Cleanup, scrubbing, locking, and portable primitives
# ---------------------------------------------------------------------------
scrub_tree() {
    _st_dir="$1"
    [ -d "$_st_dir" ] || return 0
    # Overwrite regular files with zero bytes before unlink (safe on small tmpfs)
    find "$_st_dir" -type f 2>/dev/null | while IFS= read -r _st_f; do
        : > "$_st_f" 2>/dev/null || true
        rm -f "$_st_f" 2>/dev/null || true
    done
    rm -rf "$_st_dir" 2>/dev/null || true
}

stop_xkeen_sync() {
    if [ -x "${AEGIS_OPT}/sbin/xkeen" ]; then
        XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -stop </dev/null >/dev/null 2>&1 || true
    elif [ -x "${AEGIS_OPT}/etc/init.d/S05xkeen" ]; then
        "${AEGIS_OPT}/etc/init.d/S05xkeen" stop </dev/null >/dev/null 2>&1 || true
    fi
    if pidof xray >/dev/null 2>&1 || pidof mihomo >/dev/null 2>&1 || [ -s "${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" ]; then
        rm -f "${AEGIS_TMP}/.xkeen/ready" "${AEGIS_OPT}/etc/ndm/schedule.d/00-xkeen-hotspot-sync.sh" 2>/dev/null || true
        if [ -e "${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" ]; then
            : > "${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" 2>/dev/null || true
        fi
        killall -9 xray mihomo >/dev/null 2>&1 || true
        if [ -x "${AEGIS_OPT}/sbin/xkeen" ]; then
            XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -stop </dev/null >/dev/null 2>&1 || true
        fi
    fi
}

disarm_canary() {
    rm -f "$CANARY_ARM_FILE" 2>/dev/null || true
    if [ -f "$CANARY_PID_FILE" ]; then
        _dc_pid="$(cat "$CANARY_PID_FILE" 2>/dev/null || true)"
        case "$_dc_pid" in
            *[!0-9]*|"") ;;
            *)
                kill -USR1 "$_dc_pid" 2>/dev/null || true
                _dc_w=0
                while kill -0 "$_dc_pid" 2>/dev/null && [ "$_dc_w" -lt 2 ]; do
                    sleep 1
                    _dc_w=$((_dc_w + 1))
                done
                if [ -f "${CANARY_PID_FILE}.sleep" ]; then
                    _dc_spid="$(cat "${CANARY_PID_FILE}.sleep" 2>/dev/null || true)"
                    case "$_dc_spid" in
                        *[!0-9]*|"") ;;
                        *) kill -9 "$_dc_spid" 2>/dev/null || true ;;
                    esac
                fi
                if kill -0 "$_dc_pid" 2>/dev/null; then
                    kill "$_dc_pid" 2>/dev/null || true
                    sleep 1
                    kill -9 "$_dc_pid" 2>/dev/null || true
                fi
                ;;
        esac
        rm -f "$CANARY_PID_FILE" "${CANARY_PID_FILE}.sleep" 2>/dev/null || true
    else
        rm -f "${CANARY_PID_FILE}.sleep" 2>/dev/null || true
    fi
    CANARY_ARMED_BY_US=0
}

# shellcheck disable=SC2329
cleanup_exit() {
    _ce_rc=$?
    [ "$CLEANUP_DONE" -eq 0 ] || exit "$_ce_rc"
    CLEANUP_DONE=1

    if [ "$STTY_ECHO_OFF" -eq 1 ]; then
        stty echo </dev/tty 2>/dev/null || stty echo 2>/dev/null || true
        STTY_ECHO_OFF=0
    fi

    if [ -n "$PROBE_XRAY_PID" ]; then
        kill "$PROBE_XRAY_PID" 2>/dev/null || true
        kill -9 "$PROBE_XRAY_PID" 2>/dev/null || true
        wait "$PROBE_XRAY_PID" 2>/dev/null || true
        PROBE_XRAY_PID=""
    fi

    if [ -n "$RLT_CHILD_PID" ]; then
        kill "$RLT_CHILD_PID" 2>/dev/null || true
        kill -9 "$RLT_CHILD_PID" 2>/dev/null || true
        wait "$RLT_CHILD_PID" 2>/dev/null || true
        RLT_CHILD_PID=""
    fi

    if { [ "$CANARY_ARMED_BY_US" -eq 1 ] || [ "$CONFIGS_SWAPPED" -eq 1 ]; } && [ "$CANARY_HANDOFF" -eq 0 ]; then
        disarm_canary
        CONFIGS_SWAPPED=0
        scrub_tree "$STATE_DIR"
        if [ -x "${AEGIS_OPT}/bin/aegis-xkeen-rollback" ]; then
            "${AEGIS_OPT}/bin/aegis-xkeen-rollback" >/dev/null 2>&1 || stop_xkeen_sync
        else
            stop_xkeen_sync
        fi
    elif [ "$PRERUN_SNAPSHOT_TAKEN" -eq 1 ] && [ "$PRERUN_HAD_MIHOMO_CFG" = "false" ] \
         && [ "$CONFIGS_EVER_SWAPPED" -eq 0 ] && [ "$_ce_rc" -ne 0 ]; then
        rm -f "${AEGIS_OPT}/etc/mihomo/config.yaml" 2>/dev/null || true
    fi

    if [ "$WORK_CREATED" -eq 1 ]; then
        scrub_tree "$WORK"
    fi

    if [ -n "$PC_BOOT_TMP" ] && [ -d "$PC_BOOT_TMP" ]; then
        scrub_tree "$PC_BOOT_TMP"
        PC_BOOT_TMP=""
    fi

    if [ "$LOCK_HELD" -eq 1 ]; then
        rm -rf "$LOCK_DIR" 2>/dev/null || true
        LOCK_HELD=0
    fi

    exit "$_ce_rc"
}

# shellcheck disable=SC2329
cleanup_signal() {
    _cs_sig="$1"
    exit "$_cs_sig"
}

trap 'cleanup_signal 129' HUP
trap 'cleanup_signal 130' INT
trap 'cleanup_signal 143' TERM
trap 'cleanup_exit' EXIT

acquire_lock() {
    _al_try=0
    while [ "$_al_try" -lt 2 ]; do
        if mkdir "$LOCK_DIR" 2>/dev/null; then
            chmod 700 "$LOCK_DIR" 2>/dev/null || true
            printf '%s\n' "$$" > "${LOCK_DIR}/pid"
            LOCK_HELD=1
            return 0
        fi
        _al_old=""
        if [ -f "${LOCK_DIR}/pid" ]; then
            _al_old="$(cat "${LOCK_DIR}/pid" 2>/dev/null || true)"
        else
            sleep 1
            [ -f "${LOCK_DIR}/pid" ] && _al_old="$(cat "${LOCK_DIR}/pid" 2>/dev/null || true)"
        fi
        case "$_al_old" in
            *[!0-9]*|"")
                rm -rf "$LOCK_DIR" 2>/dev/null || true
                ;;
            *)
                if kill -0 "$_al_old" 2>/dev/null; then
                    die "Уже запущен другой экземпляр установки (PID ${_al_old})."
                fi
                rm -rf "$LOCK_DIR" 2>/dev/null || true
                ;;
        esac
        _al_try=$((_al_try + 1))
    done
    die "Не удалось получить блокировку ${LOCK_DIR}."
}

init_workdir() {
    mkdir "$WORK" || die "Не удалось создать временный каталог ${WORK}."
    chmod 700 "$WORK"
    WORK_CREATED=1
}

sha256_file() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | awk '{print tolower($1)}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 "$1" | awk '{print tolower($1)}'
    else
        return 1
    fi
}

is_hex64() {
    case "$1" in
        *[!0-9a-fA-F]*|"") return 1 ;;
    esac
    [ "${#1}" -eq 64 ]
}

to_lower() {
    printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

b64_decode_file() {
    _b64_in="$1"
    _b64_out="$2"
    if base64 -d < "$_b64_in" > "$_b64_out" 2>/dev/null; then
        return 0
    fi
    base64 -D < "$_b64_in" > "$_b64_out" 2>/dev/null
}

is_mode_0600() {
    # shellcheck disable=SC2012
    _m_p="$(ls -ld "$1" 2>/dev/null | awk '{print $1}' | cut -c1-10)"
    [ "$_m_p" = "-rw-------" ]
}

is_valid_rci_token() {
    case "$1" in
        ""|*[!A-Za-z0-9._~+/=-]*) return 1 ;;
        *) return 0 ;;
    esac
}

is_valid_cron_expr() {
    printf '%s\n' "$1" | grep -Eq '^[0-9*,/-]+[[:space:]]+[0-9*,/-]+[[:space:]]+\*[[:space:]]+\*[[:space:]]+\*$'
}

normalize_pub_base() {
    _npb="$1"
    case "$_npb" in
        https://*|http://127.0.0.1:*) ;;
        *) return 1 ;;
    esac
    case "$_npb" in
        */) printf '%s' "$_npb" ;;
        *)  printf '%s/' "$_npb" ;;
    esac
}

# Probe whether /dev/tty can actually be opened (avoids POSIX exec ENXIO abort when no controlling TTY)
can_open_tty() {
    ( : </dev/tty ) 2>/dev/null
}

can_rw_tty() {
    ( : </dev/tty >/dev/tty ) 2>/dev/null
}

# Strip optional UTF-8 BOM and JSONC // or /* */ comments outside string literals.
strip_jsonc_file() {
    _sjf_f="$1"
    [ -f "$_sjf_f" ] || return 1
    LC_ALL=C awk '
        BEGIN { in_str = 0; esc = 0; in_blk = 0 }
        {
            line = $0
            if (NR == 1) sub(/^\357\273\277/, "", line)
            sub(/\r$/, "", line)
            out = ""
            n = length(line)
            i = 1
            while (i <= n) {
                c = substr(line, i, 1)
                c2 = (i < n) ? substr(line, i, 2) : ""
                if (in_blk) {
                    if (c2 == "*/") { in_blk = 0; i += 2; continue }
                    i++; continue
                }
                if (in_str) {
                    out = out c
                    if (esc) { esc = 0 }
                    else if (c == "\\") { esc = 1 }
                    else if (c == "\"") { in_str = 0 }
                    i++; continue
                }
                if (c2 == "//") { break }
                if (c2 == "/*") { in_blk = 1; i += 2; continue }
                if (c == "\"") { in_str = 1 }
                out = out c
                i++
            }
            print out
        }
    ' "$_sjf_f"
}

is_valid_policy_name() {
    _vpn_s="${1:-}"
    [ -n "$_vpn_s" ] || return 1
    [ "${#_vpn_s}" -le 128 ] || return 1
    [ "$(printf '%s' "$_vpn_s" | wc -l | tr -d ' \t')" -eq 0 ] || return 1
    case "$_vpn_s" in
        *"|"*) return 1 ;;
    esac
    if printf '%s' "$_vpn_s" | LC_ALL=C grep -q '[[:cntrl:]]'; then
        return 1
    fi
    return 0
}

normalize_ndms_version() {
    printf '%s\n' "${1:-}" | LC_ALL=C awk -F'[.-]' '
        {
            maj = ($1 ~ /^[0-9]+$/) ? ($1 + 0) : 0
            min = ($2 ~ /^[0-9]+$/) ? ($2 + 0) : 0
            pat = ($3 ~ /^[0-9]+$/) ? ($3 + 0) : (($4 ~ /^[0-9]+$/) ? ($4 + 0) : 0)
            printf "%d.%d.%d\n", maj, min, pat
            exit
        }
    '
}

# Strict POSIX single-line read with timeout (0=line read, 1=EOF, 2=timeout)
read_line_with_timeout() {
    _rlt_sec="$1"
    _rlt_out="$2"
    _rlt_src="${3:-stdin}"
    : > "$_rlt_out"
    _rlt_stat="${WORK}/rlt.stat.$$"
    _rlt_tmp="${_rlt_stat}.tmp"
    rm -f "$_rlt_stat" "$_rlt_tmp"

    if [ "$_rlt_src" = "tty" ] && can_open_tty; then
        exec 3</dev/tty
    else
        exec 3<&0
    fi

    (
        if IFS= read -r _rlt_line <&3; then
            printf '%s\n' "$_rlt_line" > "$_rlt_out"
            printf 'OK\n' > "$_rlt_tmp"
            mv -f "$_rlt_tmp" "$_rlt_stat"
        else
            if [ -n "${_rlt_line:-}" ]; then
                printf '%s\n' "$_rlt_line" > "$_rlt_out"
                printf 'OK\n' > "$_rlt_tmp"
                mv -f "$_rlt_tmp" "$_rlt_stat"
            else
                printf 'EOF\n' > "$_rlt_tmp"
                mv -f "$_rlt_tmp" "$_rlt_stat"
            fi
        fi
    ) >/dev/null 2>&1 &
    RLT_CHILD_PID=$!
    exec 3<&-

    _rlt_elapsed=0
    while :; do
        if [ -f "$_rlt_stat" ]; then
            wait "$RLT_CHILD_PID" 2>/dev/null || true
            RLT_CHILD_PID=""
            _rlt_res="$(cat "$_rlt_stat" 2>/dev/null || true)"
            rm -f "$_rlt_stat" "$_rlt_tmp"
            [ "$_rlt_res" = "OK" ] && return 0
            return 1
        fi
        if [ "$_rlt_elapsed" -ge "$_rlt_sec" ]; then
            break
        fi
        sleep 1
        _rlt_elapsed=$((_rlt_elapsed + 1))
    done

    kill "$RLT_CHILD_PID" 2>/dev/null || true
    kill -9 "$RLT_CHILD_PID" 2>/dev/null || true
    wait "$RLT_CHILD_PID" 2>/dev/null || true
    RLT_CHILD_PID=""
    rm -f "$_rlt_stat" "$_rlt_tmp"
    return 2
}

trim_ws_cr() {
    printf '%s' "$1" | LC_ALL=C awk '{ gsub(/^[[:space:]\r]+|[[:space:]\r]+$/, ""); print }'
}

ask_consent() {
    _ac_prompt="$1"
    printf '%s [y/N]: ' "$_ac_prompt" >&2
    _ac_ans=""
    if [ -t 0 ]; then
        IFS= read -r _ac_ans || _ac_ans=""
    elif can_open_tty; then
        IFS= read -r _ac_ans </dev/tty || _ac_ans=""
    else
        IFS= read -r _ac_ans || _ac_ans=""
    fi
    _ac_ans="$(trim_ws_cr "$_ac_ans")"
    case "$_ac_ans" in
        y|Y|[Yy][Ee][Ss]|д|Д|да|ДА|Да|дА) return 0 ;;
        *) return 1 ;;
    esac
}

# ---------------------------------------------------------------------------
# RCI HTTP (via 0600 curl -K file; NEVER X-Ndma-Tkn in argv) & ndmc helpers
# ---------------------------------------------------------------------------
write_rci_curl_cfg() {
    _wrc_tok="${1:-}"
    _wrc_cfg="${WORK}/rci.curl"
    : > "$_wrc_cfg"
    chmod 600 "$_wrc_cfg"
    if [ -n "$_wrc_tok" ]; then
        printf 'header = "X-Ndma-Tkn: %s"\n' "$_wrc_tok" > "$_wrc_cfg"
    fi
}

rci_get() {
    _rg_path="$1"
    _rg_body="$2"
    _rg_code_file="$3"
    write_rci_curl_cfg "$RCI_TOKEN"
    : > "$_rg_body"
    _rg_code="$(curl --noproxy '*' -ksS --connect-timeout 2 --max-time 5 \
        -K "${WORK}/rci.curl" \
        -o "$_rg_body" -w '%{http_code}' \
        "${AEGIS_RCI_BASE}${_rg_path}" 2>/dev/null || printf '000')"
    printf '%s\n' "$_rg_code" > "$_rg_code_file"
}

rci_post_json() {
    _rp_path="$1"
    _rp_json="$2"
    _rp_body="$3"
    _rp_code_file="$4"
    write_rci_curl_cfg "$RCI_TOKEN"
    : > "$_rp_body"
    _rp_code="$(curl --noproxy '*' -ksS --connect-timeout 3 --max-time 6 \
        -K "${WORK}/rci.curl" \
        -H 'Content-Type: application/json' \
        -o "$_rp_body" -w '%{http_code}' \
        -d "$_rp_json" \
        "${AEGIS_RCI_BASE}${_rp_path}" 2>/dev/null || printf '000')"
    printf '%s\n' "$_rp_code" > "$_rp_code_file"
    [ "$_rp_code" = "200" ] || return 1
    if jq -e '[.. | objects | select((.status? // "") == "error")] | length > 0' "$_rp_body" >/dev/null 2>&1; then
        return 1
    fi
    return 0
}

ndmc_run() {
    _nr_cmd="$1"
    [ -x "$AEGIS_NDMC" ] || return 127
    LD_LIBRARY_PATH='' "$AEGIS_NDMC" -c "$_nr_cmd" </dev/null 2>&1
}

ndmc_has_error() {
    printf '%s\n' "$1" | grep -Eiq 'Command::Base error|error\[|invalid username|not found|denied|failed to initialize'
}

curl_fetch_tls() {
    _cft_url="$1"
    _cft_out="$2"
    case "$_cft_url" in
        https://*)
            curl -fsSL --proto '=https' --tlsv1.2 --connect-timeout 20 --max-time 300 --retry 2 \
                -o "$_cft_out" "$_cft_url"
            ;;
        http://127.0.0.1:*|http://127.0.0.1/*)
            curl --noproxy '*' -fsSL --connect-timeout 10 --max-time 60 \
                -o "$_cft_out" "$_cft_url"
            ;;
        *)
            die "Запрещён небезопасный URL (требуется https://): ${_cft_url}"
            ;;
    esac
}

# ---------------------------------------------------------------------------
# #AEGIS1: Bundle reader, SHA-256 verifier, decoder & strict filename whitelist
# ---------------------------------------------------------------------------
read_bundle_stream() {
    _rbs_raw="${WORK}/bundle.raw"
    _rbs_b64="${WORK}/bundle.b64"
    _rbs_sha=""
    _rbs_fmt=""
    _rbs_started=0
    _rbs_ended=0
    _rbs_lines=0

    : > "$_rbs_raw"
    : > "$_rbs_b64"
    chmod 600 "$_rbs_raw" "$_rbs_b64"

    _rbs_interactive=0
    if [ -z "$BUNDLE_PATH" ] && [ "$MODE" = "guided" ]; then
        _rbs_interactive=1
        printf 'Вставьте пакет конфига Aegis (#AEGIS1:...) — ввод скрыт, завершится автоматически на ---END AEGIS---:\n' >&2
        if [ -t 0 ]; then
            if stty -echo 2>/dev/null; then
                STTY_ECHO_OFF=1
            fi
        fi
    fi

    if [ -n "$BUNDLE_PATH" ] && [ "$BUNDLE_PATH" != "-" ]; then
        [ -r "$BUNDLE_PATH" ] || die "Файл пакета не найден или нечитаем: ${BUNDLE_PATH}"
        exec 4<"$BUNDLE_PATH"
    else
        exec 4<&0
    fi

    while IFS= read -r _rbs_line <&4; do
        _rbs_line="$(printf '%s' "$_rbs_line" | tr -d '\r')"
        _rbs_clean="${_rbs_line#\#AEGIS1:}"

        if [ "$_rbs_started" -eq 0 ]; then
            case "$_rbs_clean" in
                "---BEGIN AEGIS XKEEN V1---")
                    _rbs_fmt="V1"
                    _rbs_started=1
                    _rbs_lines=$((_rbs_lines + 1))
                    ;;
                "---BEGIN AEGIS XKEEN V1+GZ---")
                    _rbs_fmt="V1+GZ"
                    _rbs_started=1
                    _rbs_lines=$((_rbs_lines + 1))
                    ;;
                *)
                    continue
                    ;;
            esac
            continue
        fi

        _rbs_lines=$((_rbs_lines + 1))
        case "$_rbs_clean" in
            "---END AEGIS---")
                _rbs_ended=1
                break
                ;;
            "---SHA256:"*"---")
                _rbs_sha="${_rbs_clean#---SHA256:}"
                _rbs_sha="${_rbs_sha%---}"
                _rbs_sha="$(to_lower "$_rbs_sha")"
                ;;
            *)
                _rbs_seg="$(printf '%s' "$_rbs_clean" | tr -d ' \t')"
                if [ -n "$_rbs_seg" ]; then
                    printf '%s' "$_rbs_seg" >> "$_rbs_b64"
                fi
                ;;
        esac
    done
    exec 4<&-

    if [ "$_rbs_interactive" -eq 1 ]; then
        printf '\nПринято строк пакета: %s\n' "$_rbs_lines" >&2
        if [ "$STTY_ECHO_OFF" -eq 1 ]; then
            stty echo 2>/dev/null || true
            STTY_ECHO_OFF=0
        fi
    fi

    [ "$_rbs_started" -eq 1 ] || die "В пакете не найден заголовок BEGIN AEGIS XKEEN."
    [ "$_rbs_ended" -eq 1 ] || die "Пакет обрезан — не найден маркер ---END AEGIS---."
    [ -s "$_rbs_b64" ] || die "Тело пакета Aegis пустое."
    is_hex64 "$_rbs_sha" || die "В пакете отсутствует или повреждён заголовок ---SHA256:...---."

    BUNDLE_FMT="$_rbs_fmt"
    printf '%s\n' "$_rbs_sha" > "${WORK}/bundle.want_sha"
}

decode_and_validate_bundle() {
    [ "$BUNDLE_PARSED" -eq 0 ] || return 0

    _dvb_b64="${WORK}/bundle.b64"
    _dvb_want="$(cat "${WORK}/bundle.want_sha")"
    _dvb_got="$(sha256_file "$_dvb_b64")" || die "Не найден sha256sum/shasum для проверки целостности пакета."

    if [ "$_dvb_got" != "$_dvb_want" ]; then
        die "Нарушена контрольная сумма SHA-256 пакета Aegis (ожидалось ${_dvb_want}, получено ${_dvb_got}) — изменения не вносились."
    fi

    _dvb_bin="${WORK}/bundle.bin"
    _dvb_json="${WORK}/payload.json"
    chmod 600 "$_dvb_b64"
    b64_decode_file "$_dvb_b64" "$_dvb_bin" || die "Не удалось декодировать base64 пакета Aegis."
    chmod 600 "$_dvb_bin"

    if [ "$BUNDLE_FMT" = "V1+GZ" ]; then
        command -v gzip >/dev/null 2>&1 || die "Для пакета V1+GZ требуется gzip."
        gzip -dc "$_dvb_bin" > "$_dvb_json" || die "Не удалось распаковать gzip-пакет Aegis."
    else
        mv -f "$_dvb_bin" "$_dvb_json"
    fi
    chmod 600 "$_dvb_json"

    jq -e 'type == "object" and (.files | type == "object")' "$_dvb_json" >/dev/null 2>&1 \
        || die "Повреждённый JSON пакета Aegis."

    _dvb_core="$(jq -r 'if has("core") and .core != null then (.core | tostring) else "xray" end' "$_dvb_json")"
    case "$_dvb_core" in
        xray|mihomo) BUNDLE_CORE="$_dvb_core" ;;
        *) die "Неподдерживаемое ядро в пакете Aegis: ${_dvb_core} (допустимы xray или mihomo)." ;;
    esac

    # Strictly whitelist filenames in .files (reject any path traversal or unknown file)
    _dvb_fdir="${WORK}/bundle_files"
    mkdir -p "$_dvb_fdir"
    chmod 700 "$_dvb_fdir"

    _dvb_keys="${WORK}/bundle.keys"
    jq -r '.files | keys[]' "$_dvb_json" > "$_dvb_keys"
    while IFS= read -r _dvb_fn; do
        case "$_dvb_fn" in
            */*|*..*)
                die "Недопустимое имя файла в пакете: ${_dvb_fn}"
                ;;
        esac
        if [ "$BUNDLE_CORE" = "mihomo" ]; then
            case "$_dvb_fn" in
                config.yaml|xkeen.json|aegis-xkeen-update.sh)
                    ;;
                *)
                    die "Неизвестный файл в пакете Aegis (mihomo, отклонён): ${_dvb_fn}"
                    ;;
            esac
        else
            case "$_dvb_fn" in
                00_observatory.json|02_dns.json|03_inbounds.json|04_outbounds.json|05_routing.json|xkeen.json|aegis-xkeen-update.sh)
                    ;;
                *)
                    die "Неизвестный файл в пакете Aegis (отклонён): ${_dvb_fn}"
                    ;;
            esac
        fi
        jq -er --arg k "$_dvb_fn" '.files[$k] | strings' "$_dvb_json" > "${_dvb_fdir}/${_dvb_fn}" \
            || die "Содержимое файла ${_dvb_fn} в пакете должно быть строкой."
        case "$_dvb_fn" in
            04_outbounds.json|xkeen.json|config.yaml) chmod 600 "${_dvb_fdir}/${_dvb_fn}" ;;
            *.json) chmod 644 "${_dvb_fdir}/${_dvb_fn}" ;;
            aegis-xkeen-update.sh) chmod 700 "${_dvb_fdir}/${_dvb_fn}" ;;
        esac
        case "$_dvb_fn" in
            *.json)
                jq -e . "${_dvb_fdir}/${_dvb_fn}" >/dev/null 2>&1 \
                    || die "Невалидный JSON в файле пакета: ${_dvb_fn}"
                ;;
        esac
    done < "$_dvb_keys"

    if [ "$BUNDLE_CORE" = "mihomo" ] && [ ! -s "${_dvb_fdir}/config.yaml" ]; then
        die "В пакете Mihomo отсутствует или пуст файл config.yaml."
    fi

    _dvb_scope="$(jq -r '.scope // "device"' "$_dvb_json")"
    case "$_dvb_scope" in
        device|policy|all) BUNDLE_SCOPE="$_dvb_scope" ;;
        *) BUNDLE_SCOPE="device" ;;
    esac

    _dvb_inb="$(jq -r '.inbound // "hybrid"' "$_dvb_json")"
    case "$_dvb_inb" in
        hybrid|tproxy|redirect) BUNDLE_INBOUND="$_dvb_inb" ;;
        *) BUNDLE_INBOUND="hybrid" ;;
    esac

    _dvb_au="$(jq -r 'if .autoUpdate == false then "false" else "true" end' "$_dvb_json")"
    BUNDLE_AUTO_UPDATE="$_dvb_au"
    _dvb_as="$(jq -r 'if .autoStart == false then "false" else "true" end' "$_dvb_json")"
    BUNDLE_AUTO_START="$_dvb_as"

    _dvb_ns="$(jq -r 'if .needSiteDat == false then "false" else "true" end' "$_dvb_json")"
    BUNDLE_NEED_SITE_DAT="$_dvb_ns"
    _dvb_ni="$(jq -r 'if .needIpDat == false then "false" else "true" end' "$_dvb_json")"
    BUNDLE_NEED_IP_DAT="$_dvb_ni"

    _dvb_pb="$(jq -r '.pubBase // "https://raw.githubusercontent.com/anten-ka/aegis/main/"' "$_dvb_json")"
    BUNDLE_PUB_BASE="$(normalize_pub_base "$_dvb_pb")" \
        || die "Недопустимый pubBase в пакете (требуется https://): ${_dvb_pb}"

    _dvb_cr="$(jq -r '.cron // "17 4 * * *"' "$_dvb_json")"
    if is_valid_cron_expr "$_dvb_cr"; then
        BUNDLE_CRON="$_dvb_cr"
    else
        BUNDLE_CRON="17 4 * * *"
    fi

    BUNDLE_PARSED=1
    log_ok "Пакет Aegis проверен (SHA-256 OK, ядро: ${BUNDLE_CORE}, режим: ${BUNDLE_INBOUND}, охват: ${BUNDLE_SCOPE})."
}

# ---------------------------------------------------------------------------
# Kernel module helpers
# ---------------------------------------------------------------------------
get_kernel_release() {
    if [ -r "$AEGIS_KERNEL_RELEASE_FILE" ]; then
        tr -d '\r\n ' < "$AEGIS_KERNEL_RELEASE_FILE"
    else
        uname -r
    fi
}

mod_ipt_name() {
    _min="$1"
    case "$_min" in
        xt_*)  printf '%s' "${_min#xt_}" ;;
        ipt_*) printf '%s' "${_min#ipt_}" ;;
        *)     printf '%s' "$_min" ;;
    esac
}

mod_is_loaded() {
    _mil_mod="$1"
    _mil_short="$(mod_ipt_name "$_mil_mod")"
    if [ -r "${AEGIS_PROC_NET_DIR}/ip_tables_matches" ] \
       && grep -Fx "$_mil_short" "${AEGIS_PROC_NET_DIR}/ip_tables_matches" >/dev/null 2>&1; then
        return 0
    fi
    if [ -r "${AEGIS_PROC_NET_DIR}/ip_tables_targets" ] \
       && grep -Fx "$_mil_short" "${AEGIS_PROC_NET_DIR}/ip_tables_targets" >/dev/null 2>&1; then
        return 0
    fi
    if command -v lsmod >/dev/null 2>&1; then
        _mil_norm="$(printf '%s' "$_mil_mod" | tr '-' '_')"
        if lsmod 2>/dev/null | awk '{gsub(/-/,"_",$1); print $1}' | grep -Fx "$_mil_norm" >/dev/null 2>&1; then
            return 0
        fi
    fi
    return 1
}

find_mod_ko() {
    _fmk_mod="$1"
    for _fmk_d in \
        "${AEGIS_SYS_MOD_ROOT}/lib/modules/${KVER}" \
        "${AEGIS_OPT}/lib/modules" \
        "${AEGIS_OPT}/lib/system-modules/${KVER}" \
        "${AEGIS_SYS_MOD_ROOT}/lib/system-modules/${KVER}"
    do
        if [ -f "${_fmk_d}/${_fmk_mod}.ko" ]; then
            printf '%s\n' "${_fmk_d}/${_fmk_mod}.ko"
            return 0
        fi
    done
    return 1
}

check_required_module() {
    _crm_mod="$1"
    _crm_fatal="$2"
    if mod_is_loaded "$_crm_mod"; then
        return 0
    fi
    _crm_ko="$(find_mod_ko "$_crm_mod" || true)"
    if [ -n "$_crm_ko" ]; then
        if command -v insmod >/dev/null 2>&1; then
            insmod "$_crm_ko" >/dev/null 2>&1 || true
        fi
        log_ok "Модуль ${_crm_mod}.ko найден на диске (${_crm_ko})."
        return 0
    fi
    if [ "$_crm_fatal" = "fatal" ]; then
        log_fail "Отсутствует модуль ядра ${_crm_mod}.ko. Установите компонент «Модули ядра подсистемы Netfilter» в веб-интерфейсе (Управление -> Общие настройки -> Изменить набор компонентов; при скрытии включите «Протокол IPv6») и перезагрузите роутер."
        PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
    else
        log_warn "Опциональный модуль ${_crm_mod}.ko не найден (функциональность может быть ограничена)."
    fi
    return 1
}

# ---------------------------------------------------------------------------
# All 9 Read-Only Preflight Checks (abort with 0 changes on [FAIL])
# ---------------------------------------------------------------------------
read_existing_xkeen_token() {
    _rext_f="${AEGIS_OPT}/etc/xkeen/xkeen.json"
    if [ -s "$_rext_f" ] && command -v jq >/dev/null 2>&1; then
        _rext_clean="${WORK}/rext_clean.json"
        if strip_jsonc_file "$_rext_f" > "$_rext_clean" 2>/dev/null; then
            chmod 600 "$_rext_clean" 2>/dev/null || true
            _rext_tok="$(jq -r '(.xkeen.rci_token? | strings)' "$_rext_clean" 2>/dev/null || true)"
            if [ -n "$_rext_tok" ] && is_valid_rci_token "$_rext_tok"; then
                RCI_TOKEN="$_rext_tok"
            fi
            _rext_pol="$(jq -r '(.xkeen.policy_name? | strings)' "$_rext_clean" 2>/dev/null || true)"
            if is_valid_policy_name "$_rext_pol"; then
                POLICY_NAME="$_rext_pol"
            fi
        fi
        : > "$_rext_clean" 2>/dev/null || true
        rm -f "$_rext_clean" 2>/dev/null || true
    fi
}

parse_ndms_version_parts() {
    _pnv_norm="$(normalize_ndms_version "$1")"
    NDMS_MAJOR="$(printf '%s' "$_pnv_norm" | awk -F. '{print $1}' | tr -cd '0-9')"
    NDMS_MINOR="$(printf '%s' "$_pnv_norm" | awk -F. '{print $2}' | tr -cd '0-9')"
    [ -n "$NDMS_MAJOR" ] || NDMS_MAJOR=0
    [ -n "$NDMS_MINOR" ] || NDMS_MINOR=0
}

extract_rci_token_from_ndmc() {
    _ert_out="$1"
    printf '%s\n' "$_ert_out" | LC_ALL=C awk '
        function is_tok(s, minlen) {
            if (length(s) < minlen) return 0
            if (s !~ /^[A-Za-z0-9._~+\/=-]+$/) return 0
            if (tolower(s) ~ /error/) return 0
            return 1
        }
        found {
            gsub(/^[[:space:]\r]+|[[:space:]\r]+$/, "", $0)
            if ($0 == "") next
            if (is_tok($0, 16)) {
                printf "%s", $0
            }
            done = 1
            exit
        }
        /^[[:space:]]*[Vv]alue[[:space:]]*:/ {
            seen_val = 1
            sub(/^[^:]*:[[:space:]]*/, "", $0)
            gsub(/[[:space:]\r]+$/, "", $0)
            if ($0 != "") {
                if (is_tok($0, 1)) {
                    printf "%s", $0
                }
                done = 1
                exit
            }
            found = 1
            next
        }
        !seen_val && fallback == "" {
            line = $0
            gsub(/^[[:space:]\r]+|[[:space:]\r]+$/, "", line)
            if (is_tok(line, 16)) {
                fallback = line
            }
        }
        END {
            if (!done && !seen_val && fallback != "") {
                printf "%s", fallback
            }
        }
    '
}

preflight_checks_1_to_6() {
    log_info "Запуск предпроверки роутера (только чтение)..."

    # (1) Root, opkg, writable /opt, Keenetic/Netcraze identity
    if [ "$AEGIS_SKIP_UID_CHECK" != "1" ]; then
        if [ "$(id -u)" -ne 0 ]; then
            log_fail "Требуются права root (текущий UID: $(id -u))."
            PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
        else
            log_ok "Права root подтверждены."
        fi
    else
        log_ok "Проверка UID пропущена (AEGIS_SKIP_UID_CHECK=1)."
    fi

    if [ ! -x "${AEGIS_OPT}/bin/opkg" ]; then
        log_fail "Не найден ${AEGIS_OPT}/bin/opkg — сначала включите Entware/OPKG на роутере."
        PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
    elif [ ! -w "$AEGIS_OPT" ]; then
        log_fail "Каталог ${AEGIS_OPT} недоступен для записи."
        PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
    else
        log_ok "Entware/OPKG доступен в ${AEGIS_OPT}."
    fi

    read_existing_xkeen_token

    _p1_code="000"
    if command -v curl >/dev/null 2>&1; then
        rci_get "/rci/show/version" "${WORK}/rci_ver.json" "${WORK}/rci_ver.code"
        _p1_code="$(cat "${WORK}/rci_ver.code" 2>/dev/null || printf '000')"
    fi

    if [ "$_p1_code" = "200" ] && [ -s "${WORK}/rci_ver.json" ]; then
        if command -v jq >/dev/null 2>&1; then
            NDMS_RELEASE="$(jq -r '.release // empty' "${WORK}/rci_ver.json" 2>/dev/null || true)"
            NDMS_MODEL="$(jq -r '.model // .title // .device // empty' "${WORK}/rci_ver.json" 2>/dev/null || true)"
        else
            NDMS_RELEASE="$(sed -n 's/.*"release"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "${WORK}/rci_ver.json" | head -n 1)"
            NDMS_MODEL="$(sed -n 's/.*"model"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' "${WORK}/rci_ver.json" | head -n 1)"
        fi
    fi

    if [ -z "$NDMS_RELEASE" ]; then
        _p1_ndmc="$(ndmc_run 'show version' || true)"
        NDMS_RELEASE="$(printf '%s\n' "$_p1_ndmc" | awk -F'release:[[:space:]]*' 'NF>1 {gsub(/^[[:space:]]+|[[:space:]]+$/,"",$2); print $2; exit}')"
        NDMS_MODEL="$(printf '%s\n' "$_p1_ndmc" | awk -F'model:[[:space:]]*' 'NF>1 {gsub(/^[[:space:]]+|[[:space:]]+$/,"",$2); print $2; exit}')"
        [ -n "$NDMS_MODEL" ] || NDMS_MODEL="$(printf '%s\n' "$_p1_ndmc" | awk -F'title:[[:space:]]*' 'NF>1 {gsub(/^[[:space:]]+|[[:space:]]+$/,"",$2); print $2; exit}')"
    fi

    if [ -z "$NDMS_RELEASE" ]; then
        log_fail "Не удалось определить KeeneticOS / NetcrazeOS (RCI HTTP ${_p1_code}, ndmc недоступен)."
        PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
    else
        log_ok "Обнаружен роутер Keenetic / Netcraze (${NDMS_MODEL:-model?}, NDMS ${NDMS_RELEASE})."
    fi

    # (2) NDMS >= 4.0, hard-block 5.1.9 & 4.3.10 (including real 5.01.C.9.0-0 / 4.03.C.10.0-0 format), NDMS >= 5.2 RCI token bootstrap
    if [ -n "$NDMS_RELEASE" ]; then
        _p2_norm="$(normalize_ndms_version "$NDMS_RELEASE")"
        case "$_p2_norm" in
            5.1.9|4.3.10)
                log_fail "Прошивка NDMS ${NDMS_RELEASE} (${_p2_norm}) заблокирована (дефект авторизации RCI; токен создать невозможно). Обновите прошивку роутера."
                PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
                ;;
            *)
                parse_ndms_version_parts "$NDMS_RELEASE"
                if [ "$NDMS_MAJOR" -lt 4 ]; then
                    log_fail "Требуется NDMS >= 4.0 (обнаружено ${NDMS_RELEASE})."
                    PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
                else
                    log_ok "Версия прошивки NDMS ${NDMS_RELEASE} совместима (>= 4.0)."
                fi
                ;;
        esac
    fi

    if [ "$PREFLIGHT_FAILS" -eq 0 ] && { [ "$NDMS_MAJOR" -gt 5 ] || { [ "$NDMS_MAJOR" -eq 5 ] && [ "$NDMS_MINOR" -ge 2 ]; }; }; then
        if [ "$_p1_code" = "401" ] || [ "$_p1_code" = "403" ] || [ -z "$RCI_TOKEN" ]; then
            if [ "$_p1_code" = "000" ] && ! command -v curl >/dev/null 2>&1; then
                log_info "NDMS >= 5.2 требует RCI-токен; генерация через ndmc..."
            else
                log_info "NDMS >= 5.2 требует RCI-токен (HTTP ${_p1_code}); генерация через ndmc..."
            fi
            _p2_gen="$(ndmc_run 'authentication token generate XKeen' || true)"
            if ndmc_has_error "$_p2_gen"; then
                log_fail "Не удалось создать RCI-токен через ndmc. Создайте токен вручную в веб-интерфейсе (Пользователи и доступ -> Токены доступа)."
                PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
            else
                _p2_tok="$(extract_rci_token_from_ndmc "$_p2_gen")"
                if is_valid_rci_token "$_p2_tok"; then
                    RCI_TOKEN="$_p2_tok"
                    BOOTSTRAPPED_RCI_TOKEN="$_p2_tok"
                    if command -v curl >/dev/null 2>&1; then
                        rci_get "/rci/show/version" "${WORK}/rci_ver2.json" "${WORK}/rci_ver2.code"
                        _p2_c2="$(cat "${WORK}/rci_ver2.code" 2>/dev/null || printf '000')"
                        if [ "$_p2_c2" = "200" ]; then
                            log_ok "RCI-токен NDMS 5.2+ создан и проверен (HTTP 200, передача через curl -K)."
                        else
                            log_fail "Созданный RCI-токен отклонён RCI (HTTP ${_p2_c2})."
                            PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
                        fi
                    else
                        log_ok "RCI-токен NDMS 5.2+ создан через ndmc."
                    fi
                else
                    log_fail "Некорректный формат RCI-токена от ndmc. Создайте токен в веб-интерфейсе (Пользователи и доступ -> Токены доступа)."
                    PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
                fi
            fi
        else
            log_ok "RCI-токен NDMS 5.2+ валиден (HTTP 200)."
        fi
    fi

    # (3) CPU architecture
    _p3_arch="$(uname -m 2>/dev/null || printf 'unknown')"
    _p3_opkg_arch=""
    if [ -x "${AEGIS_OPT}/bin/opkg" ]; then
        wait_for_entware_ready
        _p3_opkg_arch="$("${AEGIS_OPT}/bin/opkg" print-architecture 2>/dev/null | awk '{print $2}' | tr '\n' ' ' || true)"
    fi
    case "$_p3_arch" in
        aarch64|arm64|armv7l|armv7|x86_64)
            log_ok "Архитектура CPU: ${_p3_arch}${_p3_opkg_arch:+ (${_p3_opkg_arch% })}."
            ;;
        mips|mipsel|mips64)
            log_warn "Архитектура CPU: ${_p3_arch} (учитывайте ограниченный объём ОЗУ)."
            ;;
        *)
            log_fail "Неподдерживаемая архитектура CPU: ${_p3_arch}."
            PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
            ;;
    esac

    # (4) /opt >= 60 MB + POSIX fstype, /tmp >= 30 MB
    _p4_opt_kb="$(df -Pk "$AEGIS_OPT" 2>/dev/null | awk 'NR>1 {a=$4} END {print a}')"
    case "$_p4_opt_kb" in
        *[!0-9]*|"") _p4_opt_kb=0 ;;
    esac
    if [ "$_p4_opt_kb" -lt 61440 ]; then
        log_fail "Мало места в ${AEGIS_OPT}: $((_p4_opt_kb / 1024)) МБ (требуется >= 60 МБ)."
        PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
    else
        log_ok "Свободно в ${AEGIS_OPT}: $((_p4_opt_kb / 1024)) МБ (>= 60 МБ)."
    fi

    if [ -r "$AEGIS_PROC_MOUNTS" ]; then
        OPT_FSTYPE="$(awk -v tgt="$AEGIS_OPT" '
            BEGIN { best_len=-1; best_fs="unknown" }
            {
                mp=$2; fs=$3
                if (tgt == mp || mp == "/" || index(tgt, mp "/") == 1) {
                    if (length(mp) > best_len) {
                        best_len = length(mp)
                        best_fs = fs
                    }
                }
            }
            END { print best_fs }
        ' "$AEGIS_PROC_MOUNTS")"
    fi
    case "$OPT_FSTYPE" in
        vfat|msdos|ntfs|exfat|fuseblk)
            log_fail "ФС ${AEGIS_OPT} (${OPT_FSTYPE}) не поддерживает права 0600 и симлинки. Отформатируйте носитель в ext4."
            PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
            ;;
        ubifs|jffs2|mtd*)
            MAX_BACKUPS=1
            log_warn "ФС ${AEGIS_OPT} — внутренняя флеш-память (${OPT_FSTYPE}); храним максимум 1 резервную копию."
            ;;
        *)
            MAX_BACKUPS=3
            log_ok "Файловая система ${AEGIS_OPT}: ${OPT_FSTYPE}."
            ;;
    esac

    _p4_tmp_kb="$(df -Pk "$AEGIS_TMP" 2>/dev/null | awk 'NR>1 {a=$4} END {print a}')"
    case "$_p4_tmp_kb" in
        *[!0-9]*|"") _p4_tmp_kb=0 ;;
    esac
    if [ "$_p4_tmp_kb" -lt 30720 ]; then
        log_fail "Мало места в ${AEGIS_TMP}: $((_p4_tmp_kb / 1024)) МБ (требуется >= 30 МБ)."
        PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
    else
        log_ok "Свободно в ${AEGIS_TMP}: $((_p4_tmp_kb / 1024)) МБ (>= 30 МБ)."
    fi

    # (5) RAM >= 128 MB (120000 kB) or SwapTotal > 0
    if [ -r "$AEGIS_PROC_MEMINFO" ]; then
        _p5_mem="$(awk '/^MemTotal:/ {print $2; exit}' "$AEGIS_PROC_MEMINFO")"
        _p5_swp="$(awk '/^SwapTotal:/ {print $2; exit}' "$AEGIS_PROC_MEMINFO")"
        _p5_avl="$(awk '/^MemAvailable:/ {print $2; exit}' "$AEGIS_PROC_MEMINFO")"
        case "$_p5_mem" in *[!0-9]*|"") _p5_mem=0 ;; esac
        case "$_p5_swp" in *[!0-9]*|"") _p5_swp=0 ;; esac
        case "$_p5_avl" in *[!0-9]*|"") _p5_avl=999999 ;; esac
        if [ "$_p5_mem" -lt 120000 ] && [ "$_p5_swp" -eq 0 ]; then
            log_fail "Недостаточно ОЗУ: $((_p5_mem / 1024)) МБ (нужно >= 128 МБ или swap)."
            PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
        else
            log_ok "ОЗУ: $((_p5_mem / 1024)) МБ, swap: $((_p5_swp / 1024)) МБ."
            if [ "$_p5_avl" -lt 40960 ]; then
                log_warn "Доступно мало ОЗУ ($((_p5_avl / 1024)) МБ): для стабильной работы предпочитайте компактный список geoblock (без refilter) или включите swap."
            fi
        fi
    else
        log_fail "Не удалось прочитать ${AEGIS_PROC_MEMINFO}."
        PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
    fi

    # (6) Check missing Entware packages (real Entware names only; read-only scan here)
    MISSING_OPKG_PKGS=""
    command -v curl >/dev/null 2>&1 || MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} curl"
    if [ ! -s "${AEGIS_OPT}/etc/ssl/certs/ca-certificates.crt" ] \
       && [ ! -s "/etc/ssl/certs/ca-certificates.crt" ]; then
        MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} ca-bundle"
    fi
    command -v jq >/dev/null 2>&1 || MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} jq"
    command -v iptables >/dev/null 2>&1 || MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} iptables"
    command -v ipset >/dev/null 2>&1 || MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} ipset"
    command -v base64 >/dev/null 2>&1 || MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} coreutils-base64"
    if ! command -v sha256sum >/dev/null 2>&1 && ! command -v shasum >/dev/null 2>&1; then
        MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} coreutils-sha256sum"
    fi
    command -v nohup >/dev/null 2>&1 || MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} coreutils-nohup"
    if [ "$BUNDLE_FMT" = "V1+GZ" ] && ! command -v gzip >/dev/null 2>&1; then
        MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS} gzip"
    fi
    MISSING_OPKG_PKGS="${MISSING_OPKG_PKGS# }"
    if [ -n "$MISSING_OPKG_PKGS" ]; then
        log_warn "Потребуется доустановка пакетов Entware: ${MISSING_OPKG_PKGS}."
    else
        log_ok "Все необходимые пакеты Entware установлены."
    fi
}

preflight_checks_7_to_9() {
    _p79_quiet="${1:-}"
    # (7) Netfilter kernel modules & IPv6 support
    KVER="$(get_kernel_release)"
    check_required_module "xt_comment" "fatal" || true
    if [ "$BUNDLE_INBOUND" = "hybrid" ] || [ "$BUNDLE_INBOUND" = "tproxy" ]; then
        check_required_module "xt_TPROXY" "fatal" || true
        check_required_module "xt_socket" "fatal" || true
    fi
    check_required_module "xt_multiport" "warn" || true
    check_required_module "xt_dscp" "warn" || true

    if command -v ip6tables >/dev/null 2>&1 || [ -f "${AEGIS_PROC_NET_DIR}/if_inet6" ]; then
        [ "$_p79_quiet" = "quiet" ] || log_ok "Поддержка IPv6 / ip6tables обнаружена."
    else
        log_fail "[✗] Отсутствует поддержка IPv6 / ip6tables — установите компонент Keenetic «Протокол IPv6» (Управление -> Общие настройки -> Изменить набор компонентов) и перезагрузите роутер."
        PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
    fi

    # (8) Ports: hybrid never touches 443; tproxy requires SSL port != 443; check core ports
    if [ "$BUNDLE_CORE" = "xray" ] && [ "$BUNDLE_INBOUND" = "tproxy" ]; then
        _p8_ssl_port=443
        if command -v curl >/dev/null 2>&1; then
            rci_get "/rci/ip/http/ssl" "${WORK}/rci_ssl.json" "${WORK}/rci_ssl.code"
            _p8_code="$(cat "${WORK}/rci_ssl.code" 2>/dev/null || printf '000')"
            if [ "$_p8_code" = "200" ] && command -v jq >/dev/null 2>&1; then
                _p8_ssl_port="$(jq -r '.port // 443' "${WORK}/rci_ssl.json" 2>/dev/null || printf '443')"
            fi
        fi
        if [ "$_p8_ssl_port" = "443" ]; then
            log_fail "Режим TProxy конфликтует с HTTPS админки роутера на порту 443. Выберите Hybrid или перенесите HTTPS-порт в веб-интерфейсе."
            PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
        else
            [ "$_p79_quiet" = "quiet" ] || log_ok "Режим TProxy: HTTPS-порт роутера (${_p8_ssl_port}) не конфликтует с 443."
        fi
    else
        [ "$_p79_quiet" = "quiet" ] || log_ok "Режим ${BUNDLE_INBOUND} (${BUNDLE_CORE}): порт 443 админки роутера не затрагивается."
    fi

    _p8_listeners=""
    if command -v ss >/dev/null 2>&1; then
        _p8_listeners="$(ss -lntup 2>/dev/null || true)"
    elif command -v netstat >/dev/null 2>&1; then
        _p8_listeners="$(netstat -lntup 2>/dev/null || true)"
    fi
    if [ "$BUNDLE_CORE" = "mihomo" ]; then
        _p8_ports="1181 1182"
        if [ -s "${WORK}/bundle_files/config.yaml" ]; then
            _p8_extra="$(awk '
                BEGIN { sq = sprintf("%c", 39) }
                {
                    line = $0
                    sub(/\r$/, "", line)
                    sub(/#.*$/, "", line)
                    gsub("\"", "", line)
                    gsub(sq, "", line)
                    if (line ~ /^[[:space:]]*(mixed-port|port|socks-port)[[:space:]]*:[[:space:]]*7890[[:space:]]*$/) p7890 = 1
                    if (line ~ /^[[:space:]]*listen[[:space:]]*:[[:space:]]*[^[:space:]]*:1053[[:space:]]*$/) p1053 = 1
                }
                END {
                    if (p7890) printf " 7890"
                    if (p1053) printf " 1053"
                }
            ' "${WORK}/bundle_files/config.yaml")"
            _p8_ports="${_p8_ports}${_p8_extra}"
        fi
    else
        _p8_ports="1181 1191"
    fi
    _p8_bad=0
    # shellcheck disable=SC2086
    for _p8_port in $_p8_ports; do
        _p8_hit="$(printf '%s\n' "$_p8_listeners" | grep -E "[:.]${_p8_port}([[:space:]]|$)" | grep -viE 'xray|mihomo' || true)"
        if [ -n "$_p8_hit" ]; then
            log_fail "Порт ${_p8_port} занят другим процессом (не xray/mihomo): ${_p8_hit}"
            PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
            _p8_bad=1
        fi
    done
    if [ "$_p8_bad" -eq 0 ]; then
        [ "$_p79_quiet" = "quiet" ] || log_ok "Порты (${_p8_ports}) свободны или принадлежат xray/mihomo."
    fi

    # (9) Existing state: *_bak.json, geoipset (ru_exclude_ipv*.lst), xkeen.json perms
    _p9_baks=""
    for _p9_f in "${AEGIS_OPT}/etc/xray/configs/"*_bak.json; do
        [ -e "$_p9_f" ] || continue
        _p9_baks="${_p9_baks} $(basename "$_p9_f")"
    done
    if [ -n "$_p9_baks" ]; then
        log_warn "Найдены резервные конфиги внутри configs/:${_p9_baks} (Xray загружает все *.json; перенесём в бэкап)."
    fi

    HAS_GEOIPSET=0
    for _p9_g in "${AEGIS_OPT}/etc/xkeen/ipset/"ru_exclude_ipv*.lst; do
        [ -e "$_p9_g" ] || continue
        HAS_GEOIPSET=1
        break
    done
    if [ "$HAS_GEOIPSET" -eq 1 ]; then
        log_warn "Обнаружен geoipset (${AEGIS_OPT}/etc/xkeen/ipset/ru_exclude_ipv*.lst) — будет отключён через xkeen -dgips."
    else
        [ "$_p79_quiet" = "quiet" ] || log_ok "Конфликтующий geoipset не обнаружен."
    fi

    if [ -f "${AEGIS_OPT}/etc/xkeen/xkeen.json" ] && ! is_mode_0600 "${AEGIS_OPT}/etc/xkeen/xkeen.json"; then
        log_warn "${AEGIS_OPT}/etc/xkeen/xkeen.json имеет права не 0600 — исправим при слиянии."
    fi
}

wait_for_entware_ready() {
    _wer_max="${AEGIS_OPKG_LOCK_WAIT:-30}"
    case "$_wer_max" in
        *[!0-9]*|"") _wer_max=30 ;;
    esac
    _wer_doinst="${AEGIS_OPT}/etc/init.d/doinstall"
    _wer_lock="${AEGIS_OPT}/var/lock/opkg.lock"
    if [ ! -e "$_wer_doinst" ] && [ ! -e "$_wer_lock" ]; then
        return 0
    fi
    log_info "Entware завершает инициализацию (doinstall/opkg.lock) — ожидаю освобождения (до ${_wer_max}с)..."
    _wer_el=0
    while [ -e "$_wer_doinst" ] || [ -e "$_wer_lock" ]; do
        if [ "$_wer_el" -ge "$_wer_max" ]; then
            log_warn "Таймаут ожидания освобождения Entware (${_wer_max}с) — продолжаю."
            return 0
        fi
        sleep 1
        _wer_el=$((_wer_el + 1))
    done
    log_ok "Entware готов (doinstall/opkg.lock освобождены)."
    return 0
}

install_missing_opkg_pkgs() {
    wait_for_entware_ready
    [ -n "$MISSING_OPKG_PKGS" ] || return 0
    log_info "Установка недостающих пакетов Entware: ${MISSING_OPKG_PKGS}..."
    "${AEGIS_OPT}/bin/opkg" update </dev/null || die "Не удалось выполнить opkg update."
    # shellcheck disable=SC2086
    "${AEGIS_OPT}/bin/opkg" install $MISSING_OPKG_PKGS </dev/null || die "Не удалось установить пакеты: ${MISSING_OPKG_PKGS}."
    MISSING_OPKG_PKGS=""
    log_ok "Пакеты Entware установлены."
}

# ---------------------------------------------------------------------------
# Fail-closed XKeen + stable Xray install (never runs upstream install.sh)
# ---------------------------------------------------------------------------
ensure_xkeen_json_token() {
    _ejt_dir="${AEGIS_OPT}/etc/xkeen"
    _ejt_f="${_ejt_dir}/xkeen.json"
    mkdir -p "$_ejt_dir"
    chmod 700 "$_ejt_dir"

    _ejt_base="${WORK}/empty_obj.json"
    _ejt_clean="${WORK}/ejt_clean.json"
    printf '{}\n' > "$_ejt_base"
    if [ -s "$_ejt_f" ] \
       && strip_jsonc_file "$_ejt_f" > "$_ejt_clean" 2>/dev/null \
       && jq -e 'type == "object"' "$_ejt_clean" >/dev/null 2>&1; then
        chmod 600 "$_ejt_clean"
        _ejt_src="$_ejt_clean"
    else
        _ejt_src="$_ejt_base"
    fi

    if [ -n "$BOOTSTRAPPED_RCI_TOKEN" ]; then
        jq -s --arg tok "$BOOTSTRAPPED_RCI_TOKEN" \
            '(.[0] // {}) | .xkeen = (.xkeen // {}) | .xkeen.rci_token = $tok' \
            "$_ejt_src" > "${_ejt_f}.tmp.$$"
        chmod 600 "${_ejt_f}.tmp.$$"
        jq -e . "${_ejt_f}.tmp.$$" >/dev/null
        mv -f "${_ejt_f}.tmp.$$" "$_ejt_f"
    elif [ ! -s "$_ejt_f" ]; then
        printf '{}\n' > "${_ejt_f}.tmp.$$"
        chmod 600 "${_ejt_f}.tmp.$$"
        mv -f "${_ejt_f}.tmp.$$" "$_ejt_f"
    fi
}

resolve_stable_release_tag() {
    _rsrt_api="$1"
    _rsrt_label="$2"
    _rsrt_file="${WORK}/rel_${_rsrt_label}.json"
    RESOLVED_RELEASE_TAG=""
    curl_fetch_tls "$_rsrt_api" "$_rsrt_file" \
        || die "Не удалось получить стабильную версию ${_rsrt_label} (${_rsrt_api}) — возможно, лимит GitHub API; непроверенный тег не устанавливается."
    jq -e . "$_rsrt_file" >/dev/null 2>&1 \
        || die "Невалидный ответ API релиза ${_rsrt_label} (${_rsrt_api})."
    _rsrt_tag="$(jq -r '.tag_name // empty' "$_rsrt_file" 2>/dev/null || true)"
    printf '%s\n' "$_rsrt_tag" | grep -Eq '^v?[0-9]+\.[0-9]+\.[0-9]+$' \
        || die "Некорректный тег стабильного релиза ${_rsrt_label}: ${_rsrt_tag}"
    RESOLVED_RELEASE_TAG="$_rsrt_tag"
}

unpack_verified_xkeen_archive() {
    _ix_rel="${WORK}/xkeen_rel.json"
    curl_fetch_tls "$AEGIS_XKEEN_RELEASE_API" "$_ix_rel" \
        || die "Не удалось получить релиз XKeen (${AEGIS_XKEEN_RELEASE_API})."
    jq -e . "$_ix_rel" >/dev/null 2>&1 || die "Невалидный ответ API релиза XKeen."

    _ix_tar_url="$(jq -r '.assets[]? | select(.name == "xkeen.tar.gz") | .browser_download_url' "$_ix_rel" | head -n 1)"
    [ -n "$_ix_tar_url" ] || die "В релизе XKeen не найден файл xkeen.tar.gz."

    # Mandatory 64-hex SHA-256 discovery: companion .sha256 asset, asset .digest, or body
    _ix_want_sha=""
    _ix_sha_url="$(jq -r '.assets[]? | select(.name == "xkeen.tar.gz.sha256" or .name == "sha256sums.txt" or .name == "checksums.txt") | .browser_download_url' "$_ix_rel" | head -n 1)"
    if [ -n "$_ix_sha_url" ]; then
        _ix_sha_file="${WORK}/xkeen.sha256"
        curl_fetch_tls "$_ix_sha_url" "$_ix_sha_file" \
            || die "Не удалось скачать контрольную сумму xkeen.tar.gz."
        _ix_want_sha="$(awk '
            /xkeen\.tar\.gz/ {
                for (i=1; i<=NF; i++) if ($i ~ /^[0-9a-fA-F]{64}$/) { print tolower($i); exit }
            }
        ' "$_ix_sha_file")"
        if [ -z "$_ix_want_sha" ]; then
            _ix_want_sha="$(awk '{for (i=1; i<=NF; i++) if ($i ~ /^[0-9a-fA-F]{64}$/) { print tolower($i); exit }}' "$_ix_sha_file")"
        fi
    fi

    if [ -z "$_ix_want_sha" ]; then
        _ix_digest="$(jq -r '.assets[]? | select(.name == "xkeen.tar.gz") | .digest // empty' "$_ix_rel" | head -n 1)"
        case "$_ix_digest" in
            sha256:*) _ix_want_sha="$(to_lower "${_ix_digest#sha256:}")" ;;
        esac
    fi

    if [ -z "$_ix_want_sha" ]; then
        _ix_want_sha="$(jq -r '.body // empty' "$_ix_rel" | awk '
            /xkeen\.tar\.gz/ {
                for (i=1; i<=NF; i++) {
                    gsub(/[^0-9a-fA-F]/, "", $i)
                    if ($i ~ /^[0-9a-fA-F]{64}$/) { print tolower($i); exit }
                }
            }
        ')"
    fi

    is_hex64 "$_ix_want_sha" || die "Не найдена корректная SHA-256 сумма для xkeen.tar.gz — установка прервана."

    _ix_tar="${WORK}/xkeen.tar.gz"
    curl_fetch_tls "$_ix_tar_url" "$_ix_tar" || die "Не удалось скачать xkeen.tar.gz."
    _ix_got_sha="$(sha256_file "$_ix_tar")" || die "Не удалось вычислить SHA-256 для xkeen.tar.gz."
    [ "$_ix_got_sha" = "$_ix_want_sha" ] || die "SHA-256 архива xkeen.tar.gz не совпал — установка прервана."

    _ix_unp="${WORK}/xkeen_unpack"
    rm -rf "$_ix_unp"
    mkdir -p "$_ix_unp"
    tar -xzf "$_ix_tar" -C "$_ix_unp" || die "Не удалось распаковать xkeen.tar.gz."

    _ix_bin="$(find "$_ix_unp" -type f -name xkeen 2>/dev/null | head -n 1)"
    [ -n "$_ix_bin" ] || die "В архиве xkeen.tar.gz не найден бинарник xkeen."
    _ix_dir="$(find "$_ix_unp" -type d \( -name '_xkeen' -o -name '.xkeen' \) 2>/dev/null | head -n 1)"

    mkdir -p "${AEGIS_OPT}/sbin"
    if [ -n "$_ix_dir" ]; then
        rm -rf "${AEGIS_OPT}/sbin/.xkeen.new"
        cp -R "$_ix_dir" "${AEGIS_OPT}/sbin/.xkeen.new"
        rm -rf "${AEGIS_OPT}/sbin/.xkeen"
        mv "${AEGIS_OPT}/sbin/.xkeen.new" "${AEGIS_OPT}/sbin/.xkeen"
    fi
    cp "$_ix_bin" "${AEGIS_OPT}/sbin/xkeen.new"
    chmod 755 "${AEGIS_OPT}/sbin/xkeen.new"
    mv -f "${AEGIS_OPT}/sbin/xkeen.new" "${AEGIS_OPT}/sbin/xkeen"
}

install_xkeen_and_core_if_needed() {
    if [ "$BUNDLE_CORE" = "mihomo" ]; then
        if [ ! -x "${AEGIS_OPT}/sbin/xkeen" ] || [ ! -f "${AEGIS_OPT}/etc/init.d/S05xkeen" ]; then
            log_info "Установка XKeen и стабильного Mihomo (без install.sh и сторонних зеркал)..."
            unpack_verified_xkeen_archive
            resolve_stable_release_tag "$AEGIS_MIHOMO_RELEASE_API" "mihomo"
            _ix_mtag="$RESOLVED_RELEASE_TAG"
            ensure_xkeen_json_token
            XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -i auto \
                cores=mihomo mihomo="$_ix_mtag" geo=off geoipset=off cron=off autostart=off </dev/null \
                || die "xkeen -i auto (mihomo) завершился с ошибкой."
            if [ ! -x "${AEGIS_OPT}/sbin/yq" ] || ! "${AEGIS_OPT}/sbin/yq" --version >/dev/null 2>&1; then
                XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -uy </dev/null \
                    || die "Не удалось установить yq через xkeen -uy."
            fi
            if [ ! -x "${AEGIS_OPT}/sbin/mihomo" ] || ! "${AEGIS_OPT}/sbin/mihomo" -v >/dev/null 2>&1; then
                die "После установки Mihomo неработоспособен."
            fi
            if [ ! -x "${AEGIS_OPT}/sbin/yq" ] || ! "${AEGIS_OPT}/sbin/yq" --version >/dev/null 2>&1; then
                die "После установки yq неработоспособен."
            fi
            log_ok "XKeen и стабильный Mihomo (${_ix_mtag}) установлены."
        elif [ ! -x "${AEGIS_OPT}/sbin/mihomo" ] || ! "${AEGIS_OPT}/sbin/mihomo" -v >/dev/null 2>&1 \
             || [ ! -x "${AEGIS_OPT}/sbin/yq" ] || ! "${AEGIS_OPT}/sbin/yq" --version >/dev/null 2>&1; then
            ensure_xkeen_json_token
            _ix_mtag=""
            if [ ! -x "${AEGIS_OPT}/sbin/mihomo" ] || ! "${AEGIS_OPT}/sbin/mihomo" -v >/dev/null 2>&1; then
                resolve_stable_release_tag "$AEGIS_MIHOMO_RELEASE_API" "mihomo"
                _ix_mtag="$RESOLVED_RELEASE_TAG"
                log_info "Доустановка стабильного Mihomo (${_ix_mtag}) в существующий XKeen (xkeen -um)..."
                XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -um "$_ix_mtag" </dev/null \
                    || die "xkeen -um ${_ix_mtag} завершился с ошибкой."
            fi
            if [ ! -x "${AEGIS_OPT}/sbin/yq" ] || ! "${AEGIS_OPT}/sbin/yq" --version >/dev/null 2>&1; then
                log_info "Доустановка yq для Mihomo (xkeen -uy)..."
                XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -uy </dev/null \
                    || die "xkeen -uy завершился с ошибкой."
            fi
            if [ ! -x "${AEGIS_OPT}/sbin/mihomo" ] || ! "${AEGIS_OPT}/sbin/mihomo" -v >/dev/null 2>&1; then
                die "После доустановки Mihomo неработоспособен."
            fi
            if [ ! -x "${AEGIS_OPT}/sbin/yq" ] || ! "${AEGIS_OPT}/sbin/yq" --version >/dev/null 2>&1; then
                die "После доустановки yq неработоспособен."
            fi
            log_ok "Ядро Mihomo${_ix_mtag:+ (${_ix_mtag})} и yq установлены (переключение S05xkeen после проверки ключа)."
        else
            log_ok "XKeen, Mihomo и yq уже установлены — повторная установка не требуется."
            ensure_xkeen_json_token
        fi
        return 0
    fi

    # Target core: xray
    if [ ! -x "${AEGIS_OPT}/sbin/xkeen" ] || [ ! -f "${AEGIS_OPT}/etc/init.d/S05xkeen" ]; then
        log_info "Установка XKeen и стабильного Xray (без install.sh и сторонних зеркал)..."
        unpack_verified_xkeen_archive
        resolve_stable_release_tag "$AEGIS_XRAY_RELEASE_API" "xray"
        _ix_xtag="$RESOLVED_RELEASE_TAG"
        ensure_xkeen_json_token
        XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -i auto \
            cores=xray xray="$_ix_xtag" geo=off geoipset=off cron=off autostart=off </dev/null \
            || die "xkeen -i auto завершился с ошибкой."
        if [ ! -x "${AEGIS_OPT}/sbin/xray" ] || ! "${AEGIS_OPT}/sbin/xray" version >/dev/null 2>&1; then
            die "После установки Xray неработоспособен."
        fi
        log_ok "XKeen и стабильный Xray (${_ix_xtag}) установлены."
    elif [ ! -x "${AEGIS_OPT}/sbin/xray" ] || ! "${AEGIS_OPT}/sbin/xray" version >/dev/null 2>&1; then
        ensure_xkeen_json_token
        resolve_stable_release_tag "$AEGIS_XRAY_RELEASE_API" "xray"
        _ix_xtag="$RESOLVED_RELEASE_TAG"
        log_info "Доустановка стабильного Xray (${_ix_xtag}) в существующий XKeen (xkeen -ux)..."
        XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -ux "$_ix_xtag" </dev/null \
            || die "xkeen -ux ${_ix_xtag} завершился с ошибкой."
        if [ ! -x "${AEGIS_OPT}/sbin/xray" ] || ! "${AEGIS_OPT}/sbin/xray" version >/dev/null 2>&1; then
            die "После доустановки Xray неработоспособен."
        fi
        log_ok "Ядро Xray (${_ix_xtag}) установлено (переключение S05xkeen после проверки ключа)."
    else
        log_ok "XKeen и Xray уже установлены — повторная установка не требуется."
        ensure_xkeen_json_token
    fi
}

# ---------------------------------------------------------------------------
# Staged .dat SHA-256 + Clean $STAGE_CFG + Loopback SOCKS5 VLESS Key Probe
# ---------------------------------------------------------------------------
stage_dat_and_configs() {
    STAGE_DAT="${WORK}/stage_dat"
    STAGE_CFG="${WORK}/stage_cfg"
    mkdir -p "$STAGE_DAT" "$STAGE_CFG"
    chmod 700 "$STAGE_DAT" "$STAGE_CFG"

    # Fetch required Aegis .dat files into staging dir with mandatory SHA-256
    _sdc_dats=""
    [ "$BUNDLE_NEED_IP_DAT" = "true" ] && _sdc_dats="${_sdc_dats} aegis-ip.dat"
    [ "$BUNDLE_NEED_SITE_DAT" = "true" ] && _sdc_dats="${_sdc_dats} aegis-site.dat"
    for _sdc_f in $_sdc_dats; do
        _sdc_sha_f="${WORK}/${_sdc_f}.sha256"
        curl_fetch_tls "${BUNDLE_PUB_BASE}xray/${_sdc_f}.sha256" "$_sdc_sha_f" \
            || die "Не удалось скачать ${_sdc_f}.sha256 — изменения не вносились."
        _sdc_want="$(tr -d '\r\n ' < "$_sdc_sha_f" | awk '{print tolower($1)}')"
        is_hex64 "$_sdc_want" || die "Некорректный SHA-256 в ${_sdc_f}.sha256."

        if [ -f "${AEGIS_OPT}/etc/xray/dat/${_sdc_f}" ] \
           && [ "$(sha256_file "${AEGIS_OPT}/etc/xray/dat/${_sdc_f}")" = "$_sdc_want" ]; then
            cp -p "${AEGIS_OPT}/etc/xray/dat/${_sdc_f}" "${STAGE_DAT}/${_sdc_f}"
        else
            curl_fetch_tls "${BUNDLE_PUB_BASE}xray/${_sdc_f}" "${STAGE_DAT}/${_sdc_f}" \
                || die "Не удалось скачать ${_sdc_f} — изменения не вносились."
            [ -s "${STAGE_DAT}/${_sdc_f}" ] || die "Скачанный файл ${_sdc_f} пуст."
            _sdc_got="$(sha256_file "${STAGE_DAT}/${_sdc_f}")"
            [ "$_sdc_got" = "$_sdc_want" ] || die "SHA-256 файла ${_sdc_f} не совпал — изменения не вносились."
        fi
        chmod 644 "${STAGE_DAT}/${_sdc_f}"
    done
    log_ok "Базы маршрутизации Aegis (.dat) проверены по SHA-256."

    # Build clean $STAGE_CFG: preserve valid 01_log.json + 06_policy.json + ONLY bundle 0*.json
    if [ -s "${AEGIS_OPT}/etc/xray/configs/01_log.json" ] \
       && jq -e . "${AEGIS_OPT}/etc/xray/configs/01_log.json" >/dev/null 2>&1; then
        cp -p "${AEGIS_OPT}/etc/xray/configs/01_log.json" "${STAGE_CFG}/01_log.json"
    else
        cat > "${STAGE_CFG}/01_log.json" <<EOF
{
  "log": {
    "access": "none",
    "error": "${AEGIS_OPT}/var/log/xray/error.log",
    "loglevel": "warning"
  }
}
EOF
    fi
    chmod 644 "${STAGE_CFG}/01_log.json"

    if [ -s "${AEGIS_OPT}/etc/xray/configs/06_policy.json" ] \
       && jq -e . "${AEGIS_OPT}/etc/xray/configs/06_policy.json" >/dev/null 2>&1; then
        cp -p "${AEGIS_OPT}/etc/xray/configs/06_policy.json" "${STAGE_CFG}/06_policy.json"
    else
        cat > "${STAGE_CFG}/06_policy.json" <<'EOF'
{
  "policy": {
    "levels": {
      "0": {
        "handshake": 4,
        "connIdle": 300,
        "uplinkOnly": 2,
        "downlinkOnly": 5
      }
    }
  }
}
EOF
    fi
    chmod 644 "${STAGE_CFG}/06_policy.json"

    for _sdc_cf in 00_observatory.json 02_dns.json 03_inbounds.json 04_outbounds.json 05_routing.json; do
        if [ -f "${WORK}/bundle_files/${_sdc_cf}" ]; then
            cp -p "${WORK}/bundle_files/${_sdc_cf}" "${STAGE_CFG}/${_sdc_cf}"
            if [ "$_sdc_cf" = "04_outbounds.json" ]; then
                chmod 600 "${STAGE_CFG}/${_sdc_cf}"
            else
                chmod 644 "${STAGE_CFG}/${_sdc_cf}"
            fi
        fi
    done

    # Dry-run Xray config validation before touching live configs
    XRAY_LOCATION_ASSET="$STAGE_DAT" "${AEGIS_OPT}/sbin/xray" run -test -confdir "$STAGE_CFG" </dev/null >/dev/null 2>&1 \
        || die "Проверка конфигурации Xray (-test) не пройдена — рабочие конфиги не затронуты."
    log_ok "Конфигурация Xray прошла проверку (xray run -test)."
}

pick_probe_port() {
    _ppp_p=10855
    _ppp_lst=""
    if command -v ss >/dev/null 2>&1; then
        _ppp_lst="$(ss -lnt 2>/dev/null || true)"
    elif command -v netstat >/dev/null 2>&1; then
        _ppp_lst="$(netstat -lnt 2>/dev/null || true)"
    fi
    while [ "$_ppp_p" -le 10899 ]; do
        if ! printf '%s\n' "$_ppp_lst" | grep -Eq "[:.]${_ppp_p}([[:space:]]|$)"; then
            printf '%s' "$_ppp_p"
            return 0
        fi
        _ppp_p=$((_ppp_p + 1))
    done
    printf '10855'
}

probe_port_listening() {
    _ppl_port="$1"
    if command -v ss >/dev/null 2>&1; then
        if ss -lnt 2>/dev/null | grep -Eq "[:.]${_ppl_port}([[:space:]]|$)"; then
            return 0
        fi
    fi
    if command -v netstat >/dev/null 2>&1; then
        if netstat -lnt 2>/dev/null | grep -Eq "[:.]${_ppl_port}([[:space:]]|$)"; then
            return 0
        fi
    fi
    return 1
}

extract_ip_from_probe() {
    _eip_file="$1"
    _eip_val="$(awk -F= '/^ip=/{print $2; exit}' "$_eip_file" 2>/dev/null | tr -d '\r\n ')"
    if [ -z "$_eip_val" ]; then
        _eip_val="$(awk 'NF {print $1; exit}' "$_eip_file" 2>/dev/null | tr -d '\r\n ')"
    fi
    if printf '%s\n' "$_eip_val" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; then
        printf '%s' "$_eip_val"
    elif printf '%s\n' "$_eip_val" | grep -Eq '^[0-9a-fA-F:]+$' && printf '%s\n' "$_eip_val" | grep -q ':'; then
        printf '%s' "$_eip_val"
    fi
}

extract_ipv4_from_probe() {
    _eip_file="$1"
    _eip_val="$(awk -F= '/^ip=/{print $2; exit}' "$_eip_file" 2>/dev/null | tr -d '\r\n ')"
    if [ -z "$_eip_val" ]; then
        _eip_val="$(awk 'NF {print $1; exit}' "$_eip_file" 2>/dev/null | tr -d '\r\n ')"
    fi
    if printf '%s\n' "$_eip_val" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; then
        printf '%s' "$_eip_val"
    fi
}

probe_vless_key_loopback() {
    PROBE_VPN_IP=""
    [ -f "${STAGE_CFG}/04_outbounds.json" ] || return 0
    if [ "$AEGIS_SKIP_KEY_PROBE" = "1" ]; then
        log_warn "Локальная проверка VPN-ключа пропущена (--skip-key-probe)."
        return 0
    fi

    log_info "Проверка VPN-ключа через локальный SOCKS5-прокси (до изменения фаервола)..."
    _pvk_dir="${WORK}/probe"
    mkdir -p "$_pvk_dir"
    chmod 700 "$_pvk_dir"

    _pvk_tags="$(jq -r '.outbounds[]? | select(.tag != "direct" and .tag != "block" and (.tag // "") != "") | .tag' "${STAGE_CFG}/04_outbounds.json")"
    [ -n "$_pvk_tags" ] || die "В 04_outbounds.json не найден прокси-выход."

    _pvk_lst=""
    if command -v ss >/dev/null 2>&1; then
        _pvk_lst="$(ss -lnt 2>/dev/null || true)"
    elif command -v netstat >/dev/null 2>&1; then
        _pvk_lst="$(netstat -lnt 2>/dev/null || true)"
    fi
    _pvk_port="$(pick_probe_port)"
    _pvk_first_port=""
    _pvk_idx=0
    : > "${_pvk_dir}/probes.tsv"
    while IFS= read -r _pvk_tag; do
        [ -n "$_pvk_tag" ] || continue
        while [ "$_pvk_port" -le 10999 ] && printf '%s\n' "$_pvk_lst" | grep -Eq "[:.]${_pvk_port}([[:space:]]|$)"; do
            _pvk_port=$((_pvk_port + 1))
        done
        _pvk_idx=$((_pvk_idx + 1))
        [ -n "$_pvk_first_port" ] || _pvk_first_port="$_pvk_port"
        printf '%s\t%s\t%s\n' "$_pvk_idx" "$_pvk_port" "$_pvk_tag" >> "${_pvk_dir}/probes.tsv"
        _pvk_port=$((_pvk_port + 1))
    done <<EOF
${_pvk_tags}
EOF

    cat > "${_pvk_dir}/01_log.json" <<EOF
{
  "log": {
    "access": "none",
    "error": "${_pvk_dir}/err.log",
    "loglevel": "warning"
  }
}
EOF
    jq -R -s '
        split("\n") | map(select(length > 0) | split("\t"))
        | {
            inbounds: map({
                tag: ("aegis-probe-" + .[0]),
                listen: "127.0.0.1",
                port: (.[1] | tonumber),
                protocol: "socks",
                settings: { auth: "noauth", udp: false }
            })
        }
    ' "${_pvk_dir}/probes.tsv" > "${_pvk_dir}/03_inbounds.json"

    jq '.outbounds |= map(if (.streamSettings? | type == "object") and (.streamSettings.sockopt? | type == "object") and (.streamSettings.sockopt | has("mark")) then del(.streamSettings.sockopt.mark) else . end)' \
        "${STAGE_CFG}/04_outbounds.json" > "${_pvk_dir}/04_outbounds.json"
    chmod 600 "${_pvk_dir}/04_outbounds.json"

    jq -R -s '
        split("\n") | map(select(length > 0) | split("\t"))
        | {
            routing: {
                rules: map({
                    type: "field",
                    inboundTag: [("aegis-probe-" + .[0])],
                    outboundTag: .[2]
                })
            }
        }
    ' "${_pvk_dir}/probes.tsv" > "${_pvk_dir}/05_routing.json"

    XRAY_LOCATION_ASSET="$STAGE_DAT" "${AEGIS_OPT}/sbin/xray" run -confdir "$_pvk_dir" </dev/null >/dev/null 2>"${_pvk_dir}/stderr.log" &
    PROBE_XRAY_PID=$!

    # Wait up to 5s for listener readiness (prevents MIPS / USB 2.0 >1s cold-start ECONNREFUSED race)
    _pvk_ready=0
    _pvk_wait=0
    while [ "$_pvk_wait" -lt 5 ]; do
        kill -0 "$PROBE_XRAY_PID" 2>/dev/null || break
        if probe_port_listening "$_pvk_first_port"; then
            _pvk_ready=1
            break
        fi
        sleep 1
        _pvk_wait=$((_pvk_wait + 1))
    done

    _pvk_pass_cnt=0
    _pvk_fail_cnt=0
    _pvk_tab="$(printf '\t')"
    while IFS="$_pvk_tab" read -r _pvk_i _pvk_p _pvk_t; do
        [ -n "$_pvk_t" ] || continue
        _pvk_tag_ok=0
        _pvk_max_retry=3
        [ "$_pvk_ready" -eq 1 ] && _pvk_max_retry=1
        _pvk_try=0
        while [ "$_pvk_try" -le "$_pvk_max_retry" ]; do
            kill -0 "$PROBE_XRAY_PID" 2>/dev/null || break
            : > "${_pvk_dir}/trace.out"
            _pvk_crc=0
            http_proxy='' https_proxy='' all_proxy='' no_proxy='' \
                HTTP_PROXY='' HTTPS_PROXY='' ALL_PROXY='' NO_PROXY='' \
                curl --noproxy '' --socks5-hostname "127.0.0.1:${_pvk_p}" -fsSL \
                --connect-timeout 5 --max-time 8 https://cloudflare.com/cdn-cgi/trace \
                > "${_pvk_dir}/trace.out" 2>/dev/null || _pvk_crc=$?
            if [ "$_pvk_crc" -eq 0 ] && [ -s "${_pvk_dir}/trace.out" ]; then
                _pvk_tag_ok=1
                break
            fi
            if [ "$_pvk_crc" -eq 7 ] && [ "$_pvk_try" -lt "$_pvk_max_retry" ]; then
                _pvk_try=$((_pvk_try + 1))
                sleep 1
                continue
            fi
            : > "${_pvk_dir}/trace.out"
            _pvk_crc2=0
            http_proxy='' https_proxy='' all_proxy='' no_proxy='' \
                HTTP_PROXY='' HTTPS_PROXY='' ALL_PROXY='' NO_PROXY='' \
                curl --noproxy '' --socks5-hostname "127.0.0.1:${_pvk_p}" -fsSL \
                --connect-timeout 5 --max-time 8 https://icanhazip.com \
                > "${_pvk_dir}/trace.out" 2>/dev/null || _pvk_crc2=$?
            if [ "$_pvk_crc2" -eq 0 ] && [ -s "${_pvk_dir}/trace.out" ]; then
                _pvk_tag_ok=1
                break
            fi
            if [ "$_pvk_crc2" -eq 7 ] && [ "$_pvk_try" -lt "$_pvk_max_retry" ]; then
                _pvk_try=$((_pvk_try + 1))
                sleep 1
                continue
            fi
            break
        done

        if [ "$_pvk_tag_ok" -eq 1 ]; then
            _pvk_pass_cnt=$((_pvk_pass_cnt + 1))
            _pvk_any_ip="$(extract_ip_from_probe "${_pvk_dir}/trace.out")"
            if [ -n "$_pvk_any_ip" ]; then
                case ",${PROBE_VPN_IP}," in
                    *,"${_pvk_any_ip}",*) ;;
                    *) PROBE_VPN_IP="${PROBE_VPN_IP:+${PROBE_VPN_IP},}${_pvk_any_ip}" ;;
                esac
            fi
            _pvk_ip="$(extract_ipv4_from_probe "${_pvk_dir}/trace.out")"
            if [ -z "$_pvk_ip" ]; then
                if http_proxy='' https_proxy='' all_proxy='' no_proxy='' \
                    HTTP_PROXY='' HTTPS_PROXY='' ALL_PROXY='' NO_PROXY='' \
                    curl --noproxy '' --socks5-hostname "127.0.0.1:${_pvk_p}" -fsSL \
                    --connect-timeout 4 --max-time 6 https://ipv4.icanhazip.com \
                    > "${_pvk_dir}/ipv4.out" 2>/dev/null && [ -s "${_pvk_dir}/ipv4.out" ]; then
                    _pvk_ip="$(extract_ipv4_from_probe "${_pvk_dir}/ipv4.out")"
                fi
            fi
            if [ -n "$_pvk_ip" ]; then
                case ",${PROBE_VPN_IP}," in
                    *,"${_pvk_ip}",*) ;;
                    *) PROBE_VPN_IP="${PROBE_VPN_IP:+${PROBE_VPN_IP},}${_pvk_ip}" ;;
                esac
            fi
            log_ok "VPN-узел ${_pvk_t} работает (локальный SOCKS5-тест пройден)."
        else
            _pvk_fail_cnt=$((_pvk_fail_cnt + 1))
            log_warn "VPN-узел ${_pvk_t} не отвечает через локальный тест (127.0.0.1:${_pvk_p})."
        fi
    done < "${_pvk_dir}/probes.tsv"

    kill "$PROBE_XRAY_PID" 2>/dev/null || true
    kill -9 "$PROBE_XRAY_PID" 2>/dev/null || true
    wait "$PROBE_XRAY_PID" 2>/dev/null || true
    PROBE_XRAY_PID=""
    scrub_tree "$_pvk_dir"

    if [ "$_pvk_pass_cnt" -eq 0 ]; then
        die "VPN-ключ не отвечает через локальный тест (127.0.0.1:${_pvk_first_port}) — рабочие настройки роутера не изменены. Проверьте ключ или запустите с --skip-key-probe."
    fi
    if [ "$_pvk_fail_cnt" -gt 0 ]; then
        log_warn "Локальный тест завершён: рабочих узлов ${_pvk_pass_cnt}, недоступных ${_pvk_fail_cnt}."
    else
        log_ok "VPN-ключ работает (локальный SOCKS5-тест пройден)."
    fi
}

# ---------------------------------------------------------------------------
# Staged Mihomo config + rule-providers + dry-run (-t) + Loopback SOCKS5 Probe
# ---------------------------------------------------------------------------
extract_mihomo_rule_providers() {
    _emr_cfg="$1"
    _emr_out="$2"
    : > "$_emr_out"
    if [ -x "${AEGIS_OPT}/sbin/yq" ] \
       && "${AEGIS_OPT}/sbin/yq" eval \
          '(.["rule-providers"] // {}) | to_entries | .[] | select(.value.type == "http") | ((.value.path // "") + "\t" + (.value.url // ""))' \
          "$_emr_cfg" > "$_emr_out" 2>/dev/null; then
        return 0
    fi
    # POSIX awk fallback for YAML rule-providers extraction
    awk '
        BEGIN { sq = sprintf("%c", 39) }
        function strip_val(v) {
            sub(/^[[:space:]]+/, "", v)
            sub(/[[:space:]]+$/, "", v)
            if (length(v) >= 2 && substr(v, 1, 1) == "\"" && substr(v, length(v), 1) == "\"") {
                return substr(v, 2, length(v) - 2)
            }
            if (length(v) >= 2 && substr(v, 1, 1) == sq && substr(v, length(v), 1) == sq) {
                return substr(v, 2, length(v) - 2)
            }
            sub(/[[:space:]]+#.*$/, "", v)
            sub(/[[:space:]]+$/, "", v)
            return v
        }
        function flush_rp() {
            if (cur_type == "http" && (cur_path != "" || cur_url != "")) {
                printf "%s\t%s\n", cur_path, cur_url
            }
            cur_type = ""
            cur_path = ""
            cur_url = ""
        }
        {
            line = $0
            sub(/\r$/, "", line)
            if (line ~ /^[[:space:]]*$/ || line ~ /^[[:space:]]*#/) next
            if (line ~ /^[^[:space:]]/) {
                if (in_rp) {
                    flush_rp()
                    in_rp = 0
                }
                if (line ~ /^rule-providers:[[:space:]]*(#.*)?$/) {
                    in_rp = 1
                    prov_ind = -1
                }
                next
            }
            if (!in_rp) next
            match(line, /^[[:space:]]*/)
            ind = RLENGTH
            rest = substr(line, ind + 1)
            if (prov_ind < 0) prov_ind = ind
            if (ind == prov_ind) {
                flush_rp()
                next
            }
            if (ind > prov_ind) {
                cpos = index(rest, ":")
                if (cpos > 1) {
                    k = substr(rest, 1, cpos - 1)
                    v = strip_val(substr(rest, cpos + 1))
                    if (k == "type") cur_type = v
                    else if (k == "path") cur_path = v
                    else if (k == "url") cur_url = v
                }
            }
        }
        END {
            if (in_rp) flush_rp()
        }
    ' "$_emr_cfg" > "$_emr_out"
}

stage_mihomo_and_configs() {
    STAGE_MIHOMO="${WORK}/stage_mihomo"
    scrub_tree "$STAGE_MIHOMO"
    mkdir -p "${STAGE_MIHOMO}/rule-set" "${STAGE_MIHOMO}/proxies"
    chmod 700 "$STAGE_MIHOMO" "${STAGE_MIHOMO}/proxies"
    chmod 755 "${STAGE_MIHOMO}/rule-set"

    cp -p "${WORK}/bundle_files/config.yaml" "${STAGE_MIHOMO}/config.yaml"
    chmod 600 "${STAGE_MIHOMO}/config.yaml"

    _smc_rp_tsv="${WORK}/mihomo_rp.tsv"
    extract_mihomo_rule_providers "${STAGE_MIHOMO}/config.yaml" "$_smc_rp_tsv"

    _smc_tab="$(printf '\t')"
    _smc_rp_cnt=0
    while IFS= read -r _smc_line; do
        [ -n "$_smc_line" ] || continue
        _smc_path="${_smc_line%%"$_smc_tab"*}"
        if [ "$_smc_path" = "$_smc_line" ]; then
            _smc_url=""
        else
            _smc_url="${_smc_line#*"$_smc_tab"}"
        fi
        _smc_rel="$_smc_path"
        while :; do
            case "$_smc_rel" in
                ./*) _smc_rel="${_smc_rel#./}" ;;
                *) break ;;
            esac
        done
        case "$_smc_rel" in
            *..*)
                die "Недопустимый путь rule-provider в config.yaml (обнаружен выход за пределы каталога): ${_smc_path}"
                ;;
        esac
        if ! printf '%s\n' "$_smc_rel" | grep -Eq '^rule-set/[A-Za-z0-9._-]+$'; then
            die "Недопустимый путь rule-provider в config.yaml (ожидается rule-set/<имя>): ${_smc_path}"
        fi
        case "$_smc_url" in
            https://*|http://127.0.0.1:*|http://127.0.0.1/*) ;;
            *)
                die "Запрещён небезопасный URL rule-provider (требуется https://): ${_smc_url}"
                ;;
        esac

        _smc_dst="${STAGE_MIHOMO}/${_smc_rel}"
        if curl_fetch_tls "$_smc_url" "$_smc_dst" && [ -s "$_smc_dst" ]; then
            chmod 644 "$_smc_dst"
            _smc_rp_cnt=$((_smc_rp_cnt + 1))
        elif [ -s "${AEGIS_OPT}/etc/mihomo/${_smc_rel}" ]; then
            log_warn "Не удалось скачать ${_smc_rel} — использую локальный кэш."
            cp -p "${AEGIS_OPT}/etc/mihomo/${_smc_rel}" "$_smc_dst"
            chmod 644 "$_smc_dst"
            _smc_rp_cnt=$((_smc_rp_cnt + 1))
        else
            die "Не удалось скачать rule-provider ${_smc_rel} (${_smc_url}), а локальный кэш отсутствует — изменения не вносились."
        fi
    done < "$_smc_rp_tsv"
    if [ "$_smc_rp_cnt" -gt 0 ]; then
        log_ok "Списки маршрутизации Mihomo (rule-set: ${_smc_rp_cnt}) подготовлены."
    fi

    if [ -d "${AEGIS_OPT}/etc/mihomo/proxies" ]; then
        for _smc_pf in "${AEGIS_OPT}/etc/mihomo/proxies/"*.yaml; do
            [ -e "$_smc_pf" ] || continue
            [ -f "$_smc_pf" ] || continue
            _smc_pbn="$(basename "$_smc_pf")"
            cp -p "$_smc_pf" "${STAGE_MIHOMO}/proxies/${_smc_pbn}"
            chmod 600 "${STAGE_MIHOMO}/proxies/${_smc_pbn}"
        done
    fi

    _smc_test_err="${WORK}/mihomo_test.err"
    : > "$_smc_test_err"
    _smc_t_ok=0
    if CLASH_HOME_DIR="$STAGE_MIHOMO" SSL_CERT_FILE="${AEGIS_OPT}/etc/ssl/certs/ca-certificates.crt" \
        "${AEGIS_OPT}/sbin/mihomo" -t -d "$STAGE_MIHOMO" -f "${STAGE_MIHOMO}/config.yaml" \
        </dev/null >/dev/null 2>"$_smc_test_err"; then
        _smc_t_ok=1
    elif grep -Eiq 'unknown flag|flag provided but not defined|usage:' "$_smc_test_err" 2>/dev/null; then
        if CLASH_HOME_DIR="$STAGE_MIHOMO" SSL_CERT_FILE="${AEGIS_OPT}/etc/ssl/certs/ca-certificates.crt" \
            "${AEGIS_OPT}/sbin/mihomo" -t </dev/null >/dev/null 2>&1; then
            _smc_t_ok=1
        fi
    fi
    if [ "$_smc_t_ok" -ne 1 ]; then
        die "Проверка конфигурации Mihomo (-t) не пройдена — рабочие конфиги не затронуты."
    fi
    log_ok "Конфигурация Mihomo прошла проверку (mihomo -t)."
}

probe_mihomo_key_loopback() {
    PROBE_VPN_IP=""
    [ -s "${STAGE_MIHOMO}/config.yaml" ] || return 0
    if [ "$AEGIS_SKIP_KEY_PROBE" = "1" ]; then
        log_warn "Локальная проверка VPN-ключа пропущена (--skip-key-probe)."
        return 0
    fi

    log_info "Проверка VPN-ключа/подписки Mihomo через локальный SOCKS5-прокси (до изменения фаервола)..."
    _pmk_dir="${WORK}/probe_mihomo"
    scrub_tree "$_pmk_dir"
    cp -R "$STAGE_MIHOMO" "$_pmk_dir"
    chmod 700 "$_pmk_dir"
    [ -d "${_pmk_dir}/proxies" ] && chmod 700 "${_pmk_dir}/proxies"

    _pmk_port="$(pick_probe_port)"
    _pmk_expr="del(.[\"tproxy-port\"], .[\"redir-port\"], .port, .[\"socks-port\"], .listeners, .tun, .[\"routing-mark\"], .[\"external-controller\"], .[\"rule-providers\"], .dns) | .[\"mixed-port\"] = ${_pmk_port} | .[\"bind-address\"] = \"127.0.0.1\" | .[\"allow-lan\"] = false | .dns.enable = false | .rules = [\"MATCH,PROXY\"]"
    if ! "${AEGIS_OPT}/sbin/yq" eval "$_pmk_expr" "${STAGE_MIHOMO}/config.yaml" > "${_pmk_dir}/config.yaml" 2>"${_pmk_dir}/yq.err" \
       || [ ! -s "${_pmk_dir}/config.yaml" ]; then
        scrub_tree "$_pmk_dir"
        die "Не удалось подготовить изолированный конфиг Mihomo для проверки ключа (yq) — рабочие настройки не изменены."
    fi
    chmod 600 "${_pmk_dir}/config.yaml"

    CLASH_HOME_DIR="$_pmk_dir" SSL_CERT_FILE="${AEGIS_OPT}/etc/ssl/certs/ca-certificates.crt" \
        "${AEGIS_OPT}/sbin/mihomo" -d "$_pmk_dir" -f "${_pmk_dir}/config.yaml" \
        </dev/null >/dev/null 2>"${_pmk_dir}/stderr.log" &
    PROBE_XRAY_PID=$!

    _pmk_wait=0
    while [ "$_pmk_wait" -lt 8 ]; do
        kill -0 "$PROBE_XRAY_PID" 2>/dev/null || break
        if probe_port_listening "$_pmk_port"; then
            break
        fi
        sleep 1
        _pmk_wait=$((_pmk_wait + 1))
    done

    _pmk_ok=0
    _pmk_try=0
    while [ "$_pmk_try" -le 2 ]; do
        kill -0 "$PROBE_XRAY_PID" 2>/dev/null || break
        : > "${_pmk_dir}/trace.out"
        if http_proxy='' https_proxy='' all_proxy='' no_proxy='' \
            HTTP_PROXY='' HTTPS_PROXY='' ALL_PROXY='' NO_PROXY='' \
            curl --noproxy '' --socks5-hostname "127.0.0.1:${_pmk_port}" -fsSL \
            --connect-timeout 5 --max-time 8 https://cloudflare.com/cdn-cgi/trace \
            > "${_pmk_dir}/trace.out" 2>/dev/null && [ -s "${_pmk_dir}/trace.out" ]; then
            _pmk_ok=1
            break
        fi
        : > "${_pmk_dir}/trace.out"
        if http_proxy='' https_proxy='' all_proxy='' no_proxy='' \
            HTTP_PROXY='' HTTPS_PROXY='' ALL_PROXY='' NO_PROXY='' \
            curl --noproxy '' --socks5-hostname "127.0.0.1:${_pmk_port}" -fsSL \
            --connect-timeout 5 --max-time 8 https://icanhazip.com \
            > "${_pmk_dir}/trace.out" 2>/dev/null && [ -s "${_pmk_dir}/trace.out" ]; then
            _pmk_ok=1
            break
        fi
        if [ "$_pmk_try" -lt 2 ]; then
            sleep 2
        fi
        _pmk_try=$((_pmk_try + 1))
    done

    if [ "$_pmk_ok" -eq 1 ]; then
        _pmk_any_ip="$(extract_ip_from_probe "${_pmk_dir}/trace.out")"
        if [ -n "$_pmk_any_ip" ]; then
            case ",${PROBE_VPN_IP}," in
                *,"${_pmk_any_ip}",*) ;;
                *) PROBE_VPN_IP="${PROBE_VPN_IP:+${PROBE_VPN_IP},}${_pmk_any_ip}" ;;
            esac
        fi
        _pmk_ip="$(extract_ipv4_from_probe "${_pmk_dir}/trace.out")"
        if [ -z "$_pmk_ip" ]; then
            if http_proxy='' https_proxy='' all_proxy='' no_proxy='' \
                HTTP_PROXY='' HTTPS_PROXY='' ALL_PROXY='' NO_PROXY='' \
                curl --noproxy '' --socks5-hostname "127.0.0.1:${_pmk_port}" -fsSL \
                --connect-timeout 4 --max-time 6 https://ipv4.icanhazip.com \
                > "${_pmk_dir}/ipv4.out" 2>/dev/null && [ -s "${_pmk_dir}/ipv4.out" ]; then
                _pmk_ip="$(extract_ipv4_from_probe "${_pmk_dir}/ipv4.out")"
            fi
        fi
        if [ -n "$_pmk_ip" ]; then
            case ",${PROBE_VPN_IP}," in
                *,"${_pmk_ip}",*) ;;
                *) PROBE_VPN_IP="${PROBE_VPN_IP:+${PROBE_VPN_IP},}${_pmk_ip}" ;;
            esac
        fi
    fi

    kill "$PROBE_XRAY_PID" 2>/dev/null || true
    kill -9 "$PROBE_XRAY_PID" 2>/dev/null || true
    wait "$PROBE_XRAY_PID" 2>/dev/null || true
    PROBE_XRAY_PID=""

    if [ "$_pmk_ok" -eq 1 ] && [ -d "${_pmk_dir}/proxies" ]; then
        mkdir -p "${STAGE_MIHOMO}/proxies"
        chmod 700 "${STAGE_MIHOMO}/proxies"
        for _pmk_pf in "${_pmk_dir}/proxies/"*.yaml; do
            [ -e "$_pmk_pf" ] || continue
            [ -f "$_pmk_pf" ] || continue
            _pmk_pbn="$(basename "$_pmk_pf")"
            cp -p "$_pmk_pf" "${STAGE_MIHOMO}/proxies/${_pmk_pbn}"
            chmod 600 "${STAGE_MIHOMO}/proxies/${_pmk_pbn}"
        done
    fi
    scrub_tree "$_pmk_dir"

    if [ "$_pmk_ok" -ne 1 ]; then
        die "VPN-ключ/подписка Mihomo не отвечает через локальный тест (127.0.0.1:${_pmk_port}) — рабочие настройки роутера не изменены. Проверьте ключ или запустите с --skip-key-probe."
    fi
    log_ok "VPN-ключ/подписка Mihomo работает (локальный SOCKS5-тест пройден)."
}

detect_s05_core() {
    if [ -f "${AEGIS_OPT}/etc/init.d/S05xkeen" ] \
       && grep -E '^[[:space:]]*name_client=' "${AEGIS_OPT}/etc/init.d/S05xkeen" 2>/dev/null | grep -q 'mihomo'; then
        printf 'mihomo'
    else
        printf 'xray'
    fi
}

# Returns 0 iff file $1 parses as an empty JSON object {} after stripping an
# optional UTF-8 BOM and JSONC // or /* */ comments (outside string literals).
is_empty_json_stub_file() {
    _ejs_f="$1"
    [ -f "$_ejs_f" ] || return 1
    command -v jq >/dev/null 2>&1 || return 1
    strip_jsonc_file "$_ejs_f" 2>/dev/null | jq -e 'type == "object" and (keys | length) == 0' >/dev/null 2>&1
}

# ---------------------------------------------------------------------------
# Atomic Backup, Rollback Tool, Secret-Redacted Diag Tool, xkeen.json Merge
# ---------------------------------------------------------------------------
create_atomic_backup() {
    _cab_root="${AEGIS_OPT}/backups/aegis-xkeen"
    mkdir -p "$_cab_root"
    chmod 700 "$_cab_root"

    _cab_ts="$(date +%Y%m%d-%H%M%S)"
    if [ -e "${_cab_root}/${_cab_ts}" ]; then
        _cab_ts="${_cab_ts}-$$"
    fi
    _cab_dir="${_cab_root}/${_cab_ts}"
    mkdir -p "${_cab_dir}/xray_configs" "${_cab_dir}/xray_dat" "${_cab_dir}/mihomo/rule-set"
    chmod 700 "$_cab_dir" "${_cab_dir}/xray_configs" "${_cab_dir}/xray_dat" "${_cab_dir}/mihomo" "${_cab_dir}/mihomo/rule-set"

    _cab_was_inst="$PRERUN_WAS_INSTALLED"
    _cab_prev_core="$PRERUN_PREV_CORE"

    _cab_was_run="false"
    if pidof xray >/dev/null 2>&1 || pidof mihomo >/dev/null 2>&1; then
        _cab_was_run="true"
    fi
    BACKUP_WAS_RUNNING="$_cab_was_run"

    _cab_was_auto="false"
    if [ -f "${AEGIS_OPT}/etc/init.d/S05xkeen" ] \
       && grep -q '^start_auto="on"' "${AEGIS_OPT}/etc/init.d/S05xkeen" 2>/dev/null; then
        _cab_was_auto="true"
    fi

    _cab_had_xcfg="false"
    _cab_xcfg_src=""
    if [ "$PRERUN_SNAPSHOT_TAKEN" -eq 1 ]; then
        if [ "$PRERUN_HAD_XRAY_CFGS" = "true" ]; then
            _cab_xcfg_src="${WORK}/prerun_xray_configs"
        fi
    elif [ -d "${AEGIS_OPT}/etc/xray/configs" ]; then
        _cab_xcfg_src="${AEGIS_OPT}/etc/xray/configs"
    fi
    _cab_has_any_xcfg=0
    if [ -n "$_cab_xcfg_src" ] && [ -d "$_cab_xcfg_src" ]; then
        for _cab_cf in "${_cab_xcfg_src}/"*; do
            [ -e "$_cab_cf" ] || continue
            [ -f "$_cab_cf" ] || continue
            _cab_has_any_xcfg=1
            break
        done
    fi
    if [ "$_cab_has_any_xcfg" -eq 1 ]; then
        _cab_is_stock_stub=0
        if [ -f "${_cab_xcfg_src}/04_outbounds.json" ] \
           && is_empty_json_stub_file "${_cab_xcfg_src}/04_outbounds.json"; then
            _cab_is_stock_stub=1
            for _cab_cf in "${_cab_xcfg_src}/"*; do
                [ -e "$_cab_cf" ] || continue
                [ -f "$_cab_cf" ] || continue
                _cab_bn="$(basename "$_cab_cf")"
                case "$_cab_bn" in
                    01_log.json|03_inbounds.json|04_outbounds.json|06_policy.json)
                        ;;
                    02_dns.json|05_routing.json)
                        if ! is_empty_json_stub_file "$_cab_cf"; then
                            _cab_is_stock_stub=0
                            break
                        fi
                        ;;
                    *)
                        _cab_is_stock_stub=0
                        break
                        ;;
                esac
            done
        fi
        if [ "$_cab_is_stock_stub" -eq 0 ]; then
            _cab_had_xcfg="true"
            for _cab_cf in "${_cab_xcfg_src}/"*; do
                [ -e "$_cab_cf" ] || continue
                [ -f "$_cab_cf" ] || continue
                cp -p "$_cab_cf" "${_cab_dir}/xray_configs/"
            done
            [ -f "${_cab_dir}/xray_configs/04_outbounds.json" ] && chmod 600 "${_cab_dir}/xray_configs/04_outbounds.json"
        fi
    fi

    _cab_had_site="false"
    _cab_had_ip="false"
    if [ -f "${AEGIS_OPT}/etc/xray/dat/aegis-site.dat" ]; then
        cp -p "${AEGIS_OPT}/etc/xray/dat/aegis-site.dat" "${_cab_dir}/xray_dat/"
        _cab_had_site="true"
    fi
    if [ -f "${AEGIS_OPT}/etc/xray/dat/aegis-ip.dat" ]; then
        cp -p "${AEGIS_OPT}/etc/xray/dat/aegis-ip.dat" "${_cab_dir}/xray_dat/"
        _cab_had_ip="true"
    fi

    _cab_had_mihomo="$PRERUN_HAD_MIHOMO_CFG"
    if [ "$_cab_had_mihomo" = "true" ]; then
        if [ -f "${WORK}/prerun_mihomo_config.yaml" ]; then
            cp -p "${WORK}/prerun_mihomo_config.yaml" "${_cab_dir}/mihomo/config.yaml"
            chmod 600 "${_cab_dir}/mihomo/config.yaml"
        elif [ -f "${AEGIS_OPT}/etc/mihomo/config.yaml" ]; then
            cp -p "${AEGIS_OPT}/etc/mihomo/config.yaml" "${_cab_dir}/mihomo/config.yaml"
            chmod 600 "${_cab_dir}/mihomo/config.yaml"
        fi
    fi
    if [ -d "${AEGIS_OPT}/etc/mihomo/rule-set" ]; then
        for _cab_rf in "${AEGIS_OPT}/etc/mihomo/rule-set/"*; do
            [ -e "$_cab_rf" ] || continue
            [ -f "$_cab_rf" ] || continue
            cp -p "$_cab_rf" "${_cab_dir}/mihomo/rule-set/"
        done
    fi

    _cab_had_xj="$PRERUN_HAD_XKEEN_JSON"
    if [ "$_cab_had_xj" = "true" ]; then
        if [ -f "${WORK}/prerun_xkeen.json" ]; then
            cp -p "${WORK}/prerun_xkeen.json" "${_cab_dir}/xkeen.json"
            chmod 600 "${_cab_dir}/xkeen.json"
        elif [ -f "${AEGIS_OPT}/etc/xkeen/xkeen.json" ]; then
            cp -p "${AEGIS_OPT}/etc/xkeen/xkeen.json" "${_cab_dir}/xkeen.json"
            chmod 600 "${_cab_dir}/xkeen.json"
        fi
    fi

    _cab_had_cron="false"
    if [ -f "${AEGIS_OPT}/var/spool/cron/crontabs/root" ]; then
        cp -p "${AEGIS_OPT}/var/spool/cron/crontabs/root" "${_cab_dir}/crontab.root"
        chmod 600 "${_cab_dir}/crontab.root"
        _cab_had_cron="true"
    fi

    _cab_had_upd="false"
    if [ -f "${AEGIS_OPT}/bin/aegis-xkeen-update.sh" ]; then
        cp -p "${AEGIS_OPT}/bin/aegis-xkeen-update.sh" "${_cab_dir}/aegis-xkeen-update.sh"
        _cab_had_upd="true"
    fi

    rci_get "/rci/show/ip/policy" "${_cab_dir}/ndms_policy_snapshot.json" "${WORK}/bkp_pol.code"
    chmod 600 "${_cab_dir}/ndms_policy_snapshot.json" 2>/dev/null || true

    jq -n \
        --arg ts "$_cab_ts" \
        --arg prev_core "$_cab_prev_core" \
        --argjson was_installed "$_cab_was_inst" \
        --argjson was_running "$_cab_was_run" \
        --argjson was_autostart "$_cab_was_auto" \
        --argjson had_xkeen_json "$_cab_had_xj" \
        --argjson had_mihomo_cfg "$_cab_had_mihomo" \
        --argjson had_xray_configs "$_cab_had_xcfg" \
        --argjson had_crontab "$_cab_had_cron" \
        --argjson had_updater "$_cab_had_upd" \
        --argjson had_site_dat "$_cab_had_site" \
        --argjson had_ip_dat "$_cab_had_ip" \
        '{
            timestamp: $ts,
            previous_core: $prev_core,
            was_installed: $was_installed,
            was_running: $was_running,
            was_autostart: $was_autostart,
            had_xkeen_json: $had_xkeen_json,
            had_mihomo_cfg: $had_mihomo_cfg,
            had_xray_configs: $had_xray_configs,
            had_crontab: $had_crontab,
            had_updater: $had_updater,
            had_site_dat: $had_site_dat,
            had_ip_dat: $had_ip_dat
        }' > "${_cab_dir}/manifest.json"
    chmod 600 "${_cab_dir}/manifest.json"

    rm -f "${_cab_root}/latest" && ln -s "$_cab_ts" "${_cab_root}/latest"

    # Retain at most $MAX_BACKUPS snapshots (3 USB / 1 flash)
    _cab_list="${WORK}/bkp_dirs.lst"
    # shellcheck disable=SC2012
    ls -1r "$_cab_root" 2>/dev/null > "$_cab_list" || true
    _cab_count=0
    while IFS= read -r _cab_old; do
        [ -n "$_cab_old" ] || continue
        [ "$_cab_old" = "latest" ] && continue
        [ -d "${_cab_root}/${_cab_old}" ] || continue
        _cab_count=$((_cab_count + 1))
        if [ "$_cab_count" -gt "$MAX_BACKUPS" ] && [ "$_cab_old" != "$_cab_ts" ]; then
            scrub_tree "${_cab_root}/${_cab_old}"
        fi
    done < "$_cab_list"

    log_ok "Создана резервная копия (0700): ${_cab_dir}"
}

install_rollback_helper() {
    _irh_dst="${AEGIS_OPT}/bin/aegis-xkeen-rollback"
    mkdir -p "${AEGIS_OPT}/bin"
    cat > "${_irh_dst}.tmp.$$" <<EOF
#!/bin/sh
# Aegis 1-command rollback helper for XKeen (Xray).
set -eu
umask 077

AEGIS_OPT="\${AEGIS_OPT:-${AEGIS_OPT}}"
AEGIS_TMP="\${AEGIS_TMP:-${AEGIS_TMP}}"
PATH="\${PATH}:\${AEGIS_OPT}/bin:\${AEGIS_OPT}/sbin:/usr/sbin:/sbin"
export AEGIS_OPT AEGIS_TMP PATH

SNAP_NAME="\${1:-latest}"
BROOT="\${AEGIS_OPT}/backups/aegis-xkeen"
SNAP="\${BROOT}/\${SNAP_NAME}"
[ -d "\$SNAP" ] || { echo "aegis-xkeen-rollback: резервная копия не найдена: \$SNAP" >&2; exit 1; }
_rb_save_dir=""
trap 'rm -rf "\${_rb_save_dir:-}"' EXIT

strip_jsonc_file() {
    _sjf_f="\$1"
    [ -f "\$_sjf_f" ] || return 1
    LC_ALL=C awk '
        BEGIN { in_str = 0; esc = 0; in_blk = 0 }
        {
            line = \$0
            if (NR == 1) sub(/^\\357\\273\\277/, "", line)
            sub(/\\r\$/, "", line)
            out = ""
            n = length(line)
            i = 1
            while (i <= n) {
                c = substr(line, i, 1)
                c2 = (i < n) ? substr(line, i, 2) : ""
                if (in_blk) {
                    if (c2 == "*/") { in_blk = 0; i += 2; continue }
                    i++; continue
                }
                if (in_str) {
                    out = out c
                    if (esc) { esc = 0 }
                    else if (c == "\\\\") { esc = 1 }
                    else if (c == "\\"") { in_str = 0 }
                    i++; continue
                }
                if (c2 == "//") { break }
                if (c2 == "/*") { in_blk = 1; i += 2; continue }
                if (c == "\\"") { in_str = 1 }
                out = out c
                i++
            }
            print out
        }
    ' "\$_sjf_f"
}

# 1. Disarm canary (skipped when invoked directly by the canary watchdog itself)
if [ "\${AEGIS_ROLLBACK_FROM_CANARY:-0}" != "1" ]; then
    rm -f "\${AEGIS_TMP}/.aegis-canary-armed" 2>/dev/null || true
    if [ -f "\${AEGIS_TMP}/.aegis-canary.pid" ]; then
        _p="\$(cat "\${AEGIS_TMP}/.aegis-canary.pid" 2>/dev/null || true)"
        case "\$_p" in
            *[!0-9]*|"") ;;
            *)
                kill -USR1 "\$_p" 2>/dev/null || true
                _w=0
                while kill -0 "\$_p" 2>/dev/null && [ "\$_w" -lt 2 ]; do
                    sleep 1
                    _w=\$((_w + 1))
                done
                if [ -f "\${AEGIS_TMP}/.aegis-canary.pid.sleep" ]; then
                    _sp="\$(cat "\${AEGIS_TMP}/.aegis-canary.pid.sleep" 2>/dev/null || true)"
                    case "\$_sp" in
                        *[!0-9]*|"") ;;
                        *) kill -9 "\$_sp" 2>/dev/null || true ;;
                    esac
                fi
                if kill -0 "\$_p" 2>/dev/null; then
                    kill "\$_p" 2>/dev/null || true
                    sleep 1
                    kill -9 "\$_p" 2>/dev/null || true
                fi
                ;;
        esac
        rm -f "\${AEGIS_TMP}/.aegis-canary.pid" "\${AEGIS_TMP}/.aegis-canary.pid.sleep" 2>/dev/null || true
    else
        rm -f "\${AEGIS_TMP}/.aegis-canary.pid.sleep" 2>/dev/null || true
    fi
fi

# 2. Synchronously stop XKeen (xray & mihomo) and clear dirty firewall markers
if [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
    XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -stop >/dev/null 2>&1 || true
elif [ -x "\${AEGIS_OPT}/etc/init.d/S05xkeen" ]; then
    "\${AEGIS_OPT}/etc/init.d/S05xkeen" stop >/dev/null 2>&1 || true
fi
if pidof xray >/dev/null 2>&1 || pidof mihomo >/dev/null 2>&1 || [ -s "\${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" ]; then
    rm -f "\${AEGIS_TMP}/.xkeen/ready" "\${AEGIS_OPT}/etc/ndm/schedule.d/00-xkeen-hotspot-sync.sh" 2>/dev/null || true
    [ -e "\${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" ] && : > "\${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" 2>/dev/null || true
    killall -9 xray mihomo >/dev/null 2>&1 || true
    [ -x "\${AEGIS_OPT}/sbin/xkeen" ] && XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -stop >/dev/null 2>&1 || true
fi

# 3. Restore Xray configs
HAD_XCFG="true"
if [ -f "\${SNAP}/manifest.json" ] && command -v jq >/dev/null 2>&1; then
    HAD_XCFG="\$(jq -r 'if .had_xray_configs == false then "false" else "true" end' "\${SNAP}/manifest.json" 2>/dev/null || printf 'true')"
fi
mkdir -p "\${AEGIS_OPT}/etc/xray/configs"
_snap_has_xcfg=0
if [ "\$HAD_XCFG" = "true" ] && [ -d "\${SNAP}/xray_configs" ]; then
    for _f in "\${SNAP}/xray_configs/"*; do
        [ -e "\$_f" ] || continue
        [ -f "\$_f" ] || continue
        _snap_has_xcfg=1
        break
    done
fi
if [ "\$_snap_has_xcfg" -eq 1 ]; then
    for _f in "\${AEGIS_OPT}/etc/xray/configs/"*.json; do
        [ -e "\$_f" ] || continue
        rm -f "\$_f"
    done
    for _f in "\${SNAP}/xray_configs/"*; do
        [ -e "\$_f" ] || continue
        cp -p "\$_f" "\${AEGIS_OPT}/etc/xray/configs/"
    done
    [ -f "\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json" ] && chmod 600 "\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json"
else
    _rb_save_dir="\${AEGIS_TMP}/.aegis-rb-xcfg.\$\$"
    rm -rf "\$_rb_save_dir"
    if [ -x "\${AEGIS_OPT}/sbin/xkeen" ] && [ -x "\${AEGIS_OPT}/sbin/xray" ] && command -v jq >/dev/null 2>&1; then
        mkdir -p "\$_rb_save_dir"
        chmod 700 "\$_rb_save_dir"
        if [ -s "\${AEGIS_OPT}/etc/xray/configs/01_log.json" ] \
           && strip_jsonc_file "\${AEGIS_OPT}/etc/xray/configs/01_log.json" 2>/dev/null | jq -e 'type == "object" and (.log | type == "object")' >/dev/null 2>&1; then
            cp -p "\${AEGIS_OPT}/etc/xray/configs/01_log.json" "\${_rb_save_dir}/01_log.json"
        fi
        if [ -s "\${AEGIS_OPT}/etc/xray/configs/03_inbounds.json" ] \
           && strip_jsonc_file "\${AEGIS_OPT}/etc/xray/configs/03_inbounds.json" 2>/dev/null | jq -e 'type == "object" and (.inbounds | type == "array" and length > 0)' >/dev/null 2>&1; then
            cp -p "\${AEGIS_OPT}/etc/xray/configs/03_inbounds.json" "\${_rb_save_dir}/03_inbounds.json"
        fi
        if [ -s "\${AEGIS_OPT}/etc/xray/configs/06_policy.json" ] \
           && strip_jsonc_file "\${AEGIS_OPT}/etc/xray/configs/06_policy.json" 2>/dev/null | jq -e 'type == "object" and (.policy | type == "object")' >/dev/null 2>&1; then
            cp -p "\${AEGIS_OPT}/etc/xray/configs/06_policy.json" "\${_rb_save_dir}/06_policy.json"
        fi
    fi
    for _f in "\${AEGIS_OPT}/etc/xray/configs/"*.json; do
        [ -e "\$_f" ] || continue
        rm -f "\$_f"
    done
    if [ -x "\${AEGIS_OPT}/sbin/xkeen" ] && [ -x "\${AEGIS_OPT}/sbin/xray" ]; then
        if [ -f "\${_rb_save_dir}/01_log.json" ]; then
            cp -p "\${_rb_save_dir}/01_log.json" "\${AEGIS_OPT}/etc/xray/configs/01_log.json"
        else
            cat > "\${AEGIS_OPT}/etc/xray/configs/01_log.json" <<'JEOF'
{
  "log": {
    "loglevel": "warning"
  }
}
JEOF
        fi
        chmod 644 "\${AEGIS_OPT}/etc/xray/configs/01_log.json"

        if [ -f "\${_rb_save_dir}/03_inbounds.json" ]; then
            cp -p "\${_rb_save_dir}/03_inbounds.json" "\${AEGIS_OPT}/etc/xray/configs/03_inbounds.json"
        else
            cat > "\${AEGIS_OPT}/etc/xray/configs/03_inbounds.json" <<'JEOF'
{
  "inbounds": [
    {
      "tag": "redirect",
      "port": 1181,
      "protocol": "tunnel",
      "settings": {
        "allowedNetwork": "tcp",
        "followRedirect": true
      }
    },
    {
      "tag": "tproxy",
      "port": 1181,
      "protocol": "tunnel",
      "settings": {
        "allowedNetwork": "udp",
        "followRedirect": true
      },
      "streamSettings": {
        "sockopt": {
          "tproxy": "tproxy"
        }
      }
    },
    {
      "tag": "force-proxy-redirect",
      "port": 1191,
      "protocol": "tunnel",
      "settings": {
        "allowedNetwork": "tcp",
        "followRedirect": true
      }
    },
    {
      "tag": "force-proxy-tproxy",
      "port": 1191,
      "protocol": "tunnel",
      "settings": {
        "allowedNetwork": "udp",
        "followRedirect": true
      },
      "streamSettings": {
        "sockopt": {
          "tproxy": "tproxy"
        }
      }
    }
  ]
}
JEOF
        fi
        chmod 644 "\${AEGIS_OPT}/etc/xray/configs/03_inbounds.json"

        if [ -f "\${_rb_save_dir}/06_policy.json" ]; then
            cp -p "\${_rb_save_dir}/06_policy.json" "\${AEGIS_OPT}/etc/xray/configs/06_policy.json"
        else
            cat > "\${AEGIS_OPT}/etc/xray/configs/06_policy.json" <<'JEOF'
{
  "policy": {
    "levels": {
      "0": {
        "handshake": 4,
        "connIdle": 300,
        "uplinkOnly": 2,
        "downlinkOnly": 5
      }
    }
  }
}
JEOF
        fi
        chmod 644 "\${AEGIS_OPT}/etc/xray/configs/06_policy.json"

        cat > "\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json.tmp.\$\$" <<'JEOF'
{
  "outbounds": [
    {
      "tag": "direct",
      "protocol": "freedom"
    },
    {
      "tag": "block",
      "protocol": "blackhole",
      "settings": {
        "response": {
          "type": "none"
        }
      }
    }
  ]
}
JEOF
        chmod 600 "\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json.tmp.\$\$"
        mv -f "\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json.tmp.\$\$" "\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json"

        cat > "\${AEGIS_OPT}/etc/xray/configs/05_routing.json.tmp.\$\$" <<'JEOF'
{
  "routing": {
    "domainStrategy": "AsIs",
    "rules": [
      {
        "type": "field",
        "network": "tcp,udp",
        "outboundTag": "direct"
      }
    ]
  }
}
JEOF
        chmod 644 "\${AEGIS_OPT}/etc/xray/configs/05_routing.json.tmp.\$\$"
        mv -f "\${AEGIS_OPT}/etc/xray/configs/05_routing.json.tmp.\$\$" "\${AEGIS_OPT}/etc/xray/configs/05_routing.json"
    fi
    rm -rf "\$_rb_save_dir"
fi

# 4. Restore aegis-*.dat
mkdir -p "\${AEGIS_OPT}/etc/xray/dat"
for _df in aegis-site.dat aegis-ip.dat; do
    if [ -f "\${SNAP}/xray_dat/\${_df}" ]; then
        cp -p "\${SNAP}/xray_dat/\${_df}" "\${AEGIS_OPT}/etc/xray/dat/\${_df}"
        chmod 644 "\${AEGIS_OPT}/etc/xray/dat/\${_df}"
    else
        rm -f "\${AEGIS_OPT}/etc/xray/dat/\${_df}"
    fi
done

# 4b. Restore Mihomo config.yaml (0600) and rule-set/
HAD_MIHOMO="false"
PREV_CORE="xray"
if [ -f "\${SNAP}/manifest.json" ] && command -v jq >/dev/null 2>&1; then
    HAD_MIHOMO="\$(jq -r 'if .had_mihomo_cfg == true then "true" else "false" end' "\${SNAP}/manifest.json" 2>/dev/null || printf 'false')"
    PREV_CORE="\$(jq -r '.previous_core // "xray"' "\${SNAP}/manifest.json" 2>/dev/null || printf 'xray')"
fi
if [ -f "\${SNAP}/mihomo/config.yaml" ]; then
    mkdir -p "\${AEGIS_OPT}/etc/mihomo"
    cp -p "\${SNAP}/mihomo/config.yaml" "\${AEGIS_OPT}/etc/mihomo/config.yaml.tmp.\$\$"
    chmod 600 "\${AEGIS_OPT}/etc/mihomo/config.yaml.tmp.\$\$"
    mv -f "\${AEGIS_OPT}/etc/mihomo/config.yaml.tmp.\$\$" "\${AEGIS_OPT}/etc/mihomo/config.yaml"
elif [ "\$HAD_MIHOMO" = "false" ]; then
    rm -f "\${AEGIS_OPT}/etc/mihomo/config.yaml"
fi
if [ -d "\${AEGIS_OPT}/etc/mihomo/rule-set" ]; then
    for _rf in "\${AEGIS_OPT}/etc/mihomo/rule-set/"*; do
        [ -e "\$_rf" ] || continue
        rm -f "\$_rf"
    done
fi
if [ -d "\${SNAP}/mihomo/rule-set" ]; then
    _has_rs=0
    for _rf in "\${SNAP}/mihomo/rule-set/"*; do
        [ -e "\$_rf" ] || continue
        _has_rs=1
        break
    done
    if [ "\$_has_rs" -eq 1 ]; then
        mkdir -p "\${AEGIS_OPT}/etc/mihomo/rule-set"
        chmod 755 "\${AEGIS_OPT}/etc/mihomo/rule-set"
        for _rf in "\${SNAP}/mihomo/rule-set/"*; do
            [ -e "\$_rf" ] || continue
            [ -f "\$_rf" ] || continue
            _rbn="\$(basename "\$_rf")"
            cp -p "\$_rf" "\${AEGIS_OPT}/etc/mihomo/rule-set/\${_rbn}"
            chmod 644 "\${AEGIS_OPT}/etc/mihomo/rule-set/\${_rbn}"
        done
    fi
fi

# 5. Restore xkeen.json (0600)
HAD_XJ="true"
HAD_CRON="true"
if [ -f "\${SNAP}/manifest.json" ] && command -v jq >/dev/null 2>&1; then
    HAD_XJ="\$(jq -r 'if .had_xkeen_json == false then "false" else "true" end' "\${SNAP}/manifest.json" 2>/dev/null || printf 'true')"
    HAD_CRON="\$(jq -r 'if .had_crontab == false then "false" else "true" end' "\${SNAP}/manifest.json" 2>/dev/null || printf 'true')"
fi
if [ -f "\${SNAP}/xkeen.json" ]; then
    mkdir -p "\${AEGIS_OPT}/etc/xkeen"
    chmod 700 "\${AEGIS_OPT}/etc/xkeen"
    cp -p "\${SNAP}/xkeen.json" "\${AEGIS_OPT}/etc/xkeen/xkeen.json.tmp.\$\$"
    chmod 600 "\${AEGIS_OPT}/etc/xkeen/xkeen.json.tmp.\$\$"
    mv -f "\${AEGIS_OPT}/etc/xkeen/xkeen.json.tmp.\$\$" "\${AEGIS_OPT}/etc/xkeen/xkeen.json"
elif [ "\$HAD_XJ" = "false" ]; then
    rm -f "\${AEGIS_OPT}/etc/xkeen/xkeen.json"
fi

# 6. Restore crontab and updater
CRON_FILE="\${AEGIS_OPT}/var/spool/cron/crontabs/root"
if [ -f "\${SNAP}/crontab.root" ]; then
    mkdir -p "\${AEGIS_OPT}/var/spool/cron/crontabs"
    cp -p "\${SNAP}/crontab.root" "\${CRON_FILE}.tmp.\$\$"
    chmod 600 "\${CRON_FILE}.tmp.\$\$"
    mv -f "\${CRON_FILE}.tmp.\$\$" "\$CRON_FILE"
elif [ -f "\$CRON_FILE" ]; then
    grep -v 'aegis-xkeen-update\.sh' "\$CRON_FILE" > "\${CRON_FILE}.tmp.\$\$" 2>/dev/null || : > "\${CRON_FILE}.tmp.\$\$"
    if [ "\$HAD_CRON" = "false" ] && [ ! -s "\${CRON_FILE}.tmp.\$\$" ]; then
        rm -f "\${CRON_FILE}.tmp.\$\$" "\$CRON_FILE"
    else
        chmod 600 "\${CRON_FILE}.tmp.\$\$"
        mv -f "\${CRON_FILE}.tmp.\$\$" "\$CRON_FILE"
    fi
fi

if [ -f "\${SNAP}/aegis-xkeen-update.sh" ]; then
    cp -p "\${SNAP}/aegis-xkeen-update.sh" "\${AEGIS_OPT}/bin/aegis-xkeen-update.sh"
    chmod 755 "\${AEGIS_OPT}/bin/aegis-xkeen-update.sh"
else
    rm -f "\${AEGIS_OPT}/bin/aegis-xkeen-update.sh"
fi

# 7. Restore active core, autostart and running state per manifest
WAS_RUN="false"
WAS_AUTO="false"
if [ -f "\${SNAP}/manifest.json" ] && command -v jq >/dev/null 2>&1; then
    WAS_RUN="\$(jq -r '.was_running // false' "\${SNAP}/manifest.json" 2>/dev/null || printf 'false')"
    WAS_AUTO="\$(jq -r '.was_autostart // false' "\${SNAP}/manifest.json" 2>/dev/null || printf 'false')"
fi

CUR_CORE="xray"
if [ -f "\${AEGIS_OPT}/etc/init.d/S05xkeen" ] \
   && grep -E '^[[:space:]]*name_client=' "\${AEGIS_OPT}/etc/init.d/S05xkeen" 2>/dev/null | grep -q 'mihomo'; then
    CUR_CORE="mihomo"
fi
if [ "\$PREV_CORE" != "\$CUR_CORE" ] && [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
    if [ "\$PREV_CORE" = "mihomo" ]; then
        XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -mihomo >/dev/null 2>&1 || true
    else
        XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -xray >/dev/null 2>&1 || true
    fi
fi

if [ "\$WAS_AUTO" = "false" ] && [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
    XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -auto off >/dev/null 2>&1 || true
fi

if [ "\$WAS_RUN" = "true" ] && [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
    _rb_ok=0
    if [ "\$PREV_CORE" = "mihomo" ]; then
        _rb_mdir="\${AEGIS_OPT}/etc/mihomo"
        _rb_mcfg="\${_rb_mdir}/config.yaml"
        if [ -x "\${AEGIS_OPT}/sbin/mihomo" ]; then
            _rb_merr="\${AEGIS_TMP}/.aegis-rb-mtest.\$\$"
            : > "\$_rb_merr"
            if CLASH_HOME_DIR="\$_rb_mdir" SSL_CERT_FILE="\${AEGIS_OPT}/etc/ssl/certs/ca-certificates.crt" \
               "\${AEGIS_OPT}/sbin/mihomo" -t -d "\$_rb_mdir" -f "\$_rb_mcfg" </dev/null >/dev/null 2>"\$_rb_merr"; then
                _rb_ok=1
            elif grep -Eiq 'unknown flag|flag provided but not defined|usage:' "\$_rb_merr" 2>/dev/null \
                 && CLASH_HOME_DIR="\$_rb_mdir" SSL_CERT_FILE="\${AEGIS_OPT}/etc/ssl/certs/ca-certificates.crt" \
                    "\${AEGIS_OPT}/sbin/mihomo" -t </dev/null >/dev/null 2>&1; then
                _rb_ok=1
            fi
            rm -f "\$_rb_merr" 2>/dev/null || true
        elif XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -mtest </dev/null >/dev/null 2>&1; then
            _rb_ok=1
        fi
    else
        if [ -x "\${AEGIS_OPT}/sbin/xray" ]; then
            if XRAY_LOCATION_ASSET="\${AEGIS_OPT}/etc/xray/dat" \
               "\${AEGIS_OPT}/sbin/xray" run -test -confdir "\${AEGIS_OPT}/etc/xray/configs" </dev/null >/dev/null 2>&1; then
                _rb_ok=1
            fi
        elif XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -xtest </dev/null >/dev/null 2>&1; then
            _rb_ok=1
        fi
    fi
    if [ "\$_rb_ok" -eq 1 ]; then
        ( trap '' HUP; if command -v nohup >/dev/null 2>&1; then nohup env XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -start </dev/null >/dev/null 2>&1; else XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -start </dev/null >/dev/null 2>&1; fi ) || true
        echo "Откат выполнен: прежние конфиги восстановлены (ядро \${PREV_CORE}), XKeen перезапущен." >&2
    else
        echo "Откат выполнен: конфиги восстановлены (ядро \${PREV_CORE}), но проверка конфига вернула ошибку (XKeen оставлен остановленным)." >&2
    fi
else
    echo "Откат выполнен: прежнее состояние восстановлено, XKeen остановлен. Для полного удаления XKeen: xkeen -remove" >&2
fi
EOF
    chmod 755 "${_irh_dst}.tmp.$$"
    mv -f "${_irh_dst}.tmp.$$" "$_irh_dst"
}

install_diag_helper() {
    _idh_dst="${AEGIS_OPT}/bin/aegis-xkeen-diag"
    mkdir -p "${AEGIS_OPT}/bin"
    cat > "${_idh_dst}.tmp.$$" <<EOF
#!/bin/sh
# Aegis read-only secret-redacted diagnostic report (H1-H8 + dual-stack).
set -eu
umask 077

AEGIS_OPT="\${AEGIS_OPT:-${AEGIS_OPT}}"
AEGIS_TMP="\${AEGIS_TMP:-${AEGIS_TMP}}"
AEGIS_NDMC="\${AEGIS_NDMC:-${AEGIS_NDMC}}"
AEGIS_RCI_BASE="\${AEGIS_RCI_BASE:-${AEGIS_RCI_BASE}}"
AEGIS_KERNEL_RELEASE_FILE="\${AEGIS_KERNEL_RELEASE_FILE:-${AEGIS_KERNEL_RELEASE_FILE}}"
AEGIS_PROC_NET_DIR="\${AEGIS_PROC_NET_DIR:-${AEGIS_PROC_NET_DIR}}"
AEGIS_SYS_MOD_ROOT="\${AEGIS_SYS_MOD_ROOT:-${AEGIS_SYS_MOD_ROOT}}"
PATH="\${PATH}:\${AEGIS_OPT}/bin:\${AEGIS_OPT}/sbin:/usr/sbin:/sbin"
export AEGIS_OPT AEGIS_TMP PATH

DTMP="\${AEGIS_TMP}/.aegis-diag.\$\$"
mkdir "\$DTMP" && chmod 700 "\$DTMP"
cleanup_diag() {
    find "\$DTMP" -type f 2>/dev/null | while IFS= read -r _f; do
        : > "\$_f" 2>/dev/null || true
        rm -f "\$_f" 2>/dev/null || true
    done
    rm -rf "\$DTMP" 2>/dev/null || true
}
trap 'cleanup_diag' EXIT HUP INT TERM

SECRETS_RAW="\${DTMP}/secrets.raw"
SECRETS_FILE="\${DTMP}/secrets.lst"
RAW_OUT="\${DTMP}/report.raw"
: > "\$SECRETS_RAW"
: > "\$SECRETS_FILE"
: > "\$RAW_OUT"
chmod 600 "\$SECRETS_RAW" "\$SECRETS_FILE" "\$RAW_OUT"

strip_jsonc_file() {
    _sjf_f="\$1"
    [ -f "\$_sjf_f" ] || return 1
    LC_ALL=C awk '
        BEGIN { in_str = 0; esc = 0; in_blk = 0 }
        {
            line = \$0
            if (NR == 1) sub(/^\\357\\273\\277/, "", line)
            sub(/\\r\$/, "", line)
            out = ""
            n = length(line)
            i = 1
            while (i <= n) {
                c = substr(line, i, 1)
                c2 = (i < n) ? substr(line, i, 2) : ""
                if (in_blk) {
                    if (c2 == "*/") { in_blk = 0; i += 2; continue }
                    i++; continue
                }
                if (in_str) {
                    out = out c
                    if (esc) { esc = 0 }
                    else if (c == "\\\\") { esc = 1 }
                    else if (c == "\\"") { in_str = 0 }
                    i++; continue
                }
                if (c2 == "//") { break }
                if (c2 == "/*") { in_blk = 1; i += 2; continue }
                if (c == "\\"") { in_str = 1 }
                out = out c
                i++
            }
            print out
        }
    ' "\$_sjf_f"
}

# Collect dynamic literal secrets to redact (tokens, UUIDs, keys, VPS IPs/domains, paths, subs)
XF="\${AEGIS_OPT}/etc/xkeen/xkeen.json"
OUTB="\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json"
MIHOMO_CFG="\${AEGIS_OPT}/etc/mihomo/config.yaml"
RCI_TOK=""
POL_NAME="xkeen"

if [ -s "\$XF" ] && command -v jq >/dev/null 2>&1; then
    _xf_clean="\${DTMP}/xkeen.clean.json"
    if strip_jsonc_file "\$XF" > "\$_xf_clean" 2>/dev/null; then
        chmod 600 "\$_xf_clean" 2>/dev/null || true
        RCI_TOK="\$(jq -r '(.xkeen.rci_token? | strings)' "\$_xf_clean" 2>/dev/null || true)"
        case "\$RCI_TOK" in
            ""|*[!A-Za-z0-9._~+/=-]*) RCI_TOK="" ;;
        esac
        _pn="\$(jq -r '(.xkeen.policy_name? | strings)' "\$_xf_clean" 2>/dev/null || true)"
        if [ -n "\$_pn" ] && [ "\${#_pn}" -le 128 ] \
           && [ "\$(printf '%s' "\$_pn" | wc -l | tr -d ' \t')" -eq 0 ] \
           && ! printf '%s' "\$_pn" | LC_ALL=C grep -q '[[:cntrl:]|]'; then
            POL_NAME="\$_pn"
        fi
        [ -n "\$RCI_TOK" ] && printf '%s\n' "\$RCI_TOK" >> "\$SECRETS_RAW"
        _ghp="\$(jq -r '(.xkeen.gh_proxy? | strings)' "\$_xf_clean" 2>/dev/null || true)"
        [ -n "\$_ghp" ] && printf '%s\n' "\$_ghp" >> "\$SECRETS_RAW"
    fi
fi

if [ -s "\$OUTB" ] && command -v jq >/dev/null 2>&1; then
    strip_jsonc_file "\$OUTB" 2>/dev/null | jq -r '
        [
            .outbounds[]? | (
                .settings.vnext[]?.address,
                .settings.vnext[]?.users[]?.id,
                (.settings.vnext[]?.users[]? | if (.encryption // "none") != "none" then .encryption else empty end),
                .settings.servers[]?.address,
                .settings.servers[]?.password,
                .settings.servers[]?.users[]?.user,
                .settings.servers[]?.users[]?.pass,
                .settings.address,
                .settings.id,
                .settings.password,
                .settings.user,
                .settings.pass,
                (if (.settings.encryption // "none") != "none" then .settings.encryption else empty end),
                .streamSettings.realitySettings.publicKey,
                .streamSettings.realitySettings.privateKey,
                .streamSettings.realitySettings.shortId,
                .streamSettings.realitySettings.spiderX,
                .streamSettings.realitySettings.serverName,
                .streamSettings.tlsSettings.serverName,
                .streamSettings.xhttpSettings.path,
                .streamSettings.xhttpSettings.host,
                (.streamSettings.xhttpSettings.extra? // empty | .. | strings),
                .streamSettings.wsSettings.path,
                .streamSettings.wsSettings.host,
                .streamSettings.wsSettings.headers.Host,
                .streamSettings.httpupgradeSettings.path,
                .streamSettings.httpupgradeSettings.host,
                .streamSettings.grpcSettings.serviceName,
                .streamSettings.tcpSettings.header.request.path[]?,
                .streamSettings.tcpSettings.header.request.headers.Host[]?,
                .streamSettings.kcpSettings.seed?
            )
        ] | map(select(type == "string")) | .[]
    ' 2>/dev/null >> "\$SECRETS_RAW" || true
fi

_YQ_BIN=""
if [ -x "\${AEGIS_OPT}/sbin/yq" ]; then
    _YQ_BIN="\${AEGIS_OPT}/sbin/yq"
elif command -v yq >/dev/null 2>&1; then
    _YQ_BIN="\$(command -v yq)"
fi

for _m_src in "\$MIHOMO_CFG" "\${AEGIS_OPT}/etc/mihomo/proxies/"*.yaml; do
    [ -f "\$_m_src" ] && [ -s "\$_m_src" ] || continue
    _m_def_sec=""
    [ "\$_m_src" != "\$MIHOMO_CFG" ] && _m_def_sec="proxies"
    if [ -n "\$_YQ_BIN" ]; then
        "\$_YQ_BIN" eval '
            (.proxies // [])[] | (
                .server,
                .uuid,
                .password,
                .username,
                .servername,
                .sni,
                .["reality-opts"]["public-key"],
                .["reality-opts"]["short-id"],
                .["ws-opts"].path,
                .["ws-opts"].headers.Host,
                .["grpc-opts"]["grpc-service-name"],
                .["h2-opts"].path,
                (.["h2-opts"].host // [])[],
                (.["http-opts"].path // [])[],
                (.["http-opts"].headers.Host // [])[],
                .["obfs-password"],
                .["auth-str"],
                .fingerprint
            ) | select(. != null)
        ' "\$_m_src" 2>/dev/null >> "\$SECRETS_RAW" || true
        "\$_YQ_BIN" eval '
            (.["proxy-providers"] // {}) | to_entries | .[] | .value.url | select(. != null)
        ' "\$_m_src" 2>/dev/null >> "\$SECRETS_RAW" || true
    fi
    # POSIX awk fallback & defense-in-depth YAML secret extractor
    awk -v default_sec="\$_m_def_sec" '
        BEGIN { sq = sprintf("%c", 39); sec = default_sec }
        function strip_v(v) {
            sub(/^[[:space:]]+/, "", v)
            sub(/[[:space:]]+\$/, "", v)
            if (length(v) >= 2 && substr(v, 1, 1) == "\"" && substr(v, length(v), 1) == "\"") {
                return substr(v, 2, length(v) - 2)
            }
            if (length(v) >= 2 && substr(v, 1, 1) == sq && substr(v, length(v), 1) == sq) {
                return substr(v, 2, length(v) - 2)
            }
            sub(/[[:space:]]+#.*\$/, "", v)
            sub(/[[:space:]]+\$/, "", v)
            return v
        }
        function emit_s(v) {
            v = strip_v(v)
            if (v != "" && v != "null" && v != "~") print v
        }
        function emit_list(v,    n, i, parts) {
            v = strip_v(v)
            if (substr(v, 1, 1) == "[" && substr(v, length(v), 1) == "]") {
                v = substr(v, 2, length(v) - 2)
                n = split(v, parts, ",")
                for (i = 1; i <= n; i++) emit_s(parts[i])
            } else {
                emit_s(v)
            }
        }
        function scan_flow(s, is_pp,    inner, n, i, seg, cpos, k, v) {
            inner = s
            gsub(/[{}]/, ",", inner)
            n = split(inner, seg, ",")
            for (i = 1; i <= n; i++) {
                cpos = index(seg[i], ":")
                if (cpos <= 1) continue
                k = strip_v(substr(seg[i], 1, cpos - 1))
                v = substr(seg[i], cpos + 1)
                if (is_pp && k == "url") {
                    if (v !~ /generate_204/) emit_s(v)
                } else if (!is_pp && k ~ /^(server|uuid|password|username|servername|sni|public-key|short-id|path|Host|host|grpc-service-name|obfs-password|auth-str|fingerprint)\$/) {
                    emit_list(v)
                }
            }
        }
        {
            line = \$0
            sub(/\r\$/, "", line)
            if (line ~ /^[[:space:]]*\$/ || line ~ /^[[:space:]]*#/) next
            if (line ~ /^[^[:space:]]/ && line !~ /^-[[:space:]]/) {
                sec = ""
                in_hc = 0
                list_sec = 0
                if (line ~ /^proxies:[[:space:]]*(#.*)?\$/) sec = "proxies"
                else if (line ~ /^proxy-providers:[[:space:]]*(#.*)?\$/) sec = "proxy-providers"
                next
            }
            if (sec == "") next
            match(line, /^[[:space:]]*/)
            ind = RLENGTH
            rest = substr(line, ind + 1)
            if (sec == "proxies") {
                if (index(rest, "{") > 0 && index(rest, "}") > 0) {
                    scan_flow(rest, 0)
                }
                if (list_sec) {
                    if (ind >= list_ind && rest ~ /^-[[:space:]]+/) {
                        sub(/^-[[:space:]]+/, "", rest)
                        emit_s(rest)
                        next
                    }
                    list_sec = 0
                }
                sub(/^-[[:space:]]+/, "", rest)
                cpos = index(rest, ":")
                if (cpos > 1) {
                    k = strip_v(substr(rest, 1, cpos - 1))
                    v = substr(rest, cpos + 1)
                    if (k ~ /^(server|uuid|password|username|servername|sni|public-key|short-id|path|Host|host|grpc-service-name|obfs-password|auth-str|fingerprint)\$/) {
                        sv = strip_v(v)
                        if (sv == "") {
                            list_sec = 1
                            list_ind = ind
                        } else {
                            emit_list(v)
                        }
                    }
                }
            } else if (sec == "proxy-providers") {
                if (in_hc && ind <= hc_ind) in_hc = 0
                if (rest ~ /^health-check:[[:space:]]*/) {
                    in_hc = 1
                    hc_ind = ind
                    next
                }
                if (index(rest, "{") > 0 && index(rest, "}") > 0 && !in_hc) {
                    scan_flow(rest, 1)
                }
                if (!in_hc) {
                    cpos = index(rest, ":")
                    if (cpos > 1) {
                        k = strip_v(substr(rest, 1, cpos - 1))
                        v = substr(rest, cpos + 1)
                        if (k == "url" && v !~ /generate_204/) {
                            emit_s(v)
                        }
                    }
                }
            }
        }
    ' "\$_m_src" 2>/dev/null >> "\$SECRETS_RAW" || true

    # URI & raw base64 subscription cache extractor (proxies/*.yaml may hold raw URI lines or base64-encoded URIs)
    if [ "\$_m_src" != "\$MIHOMO_CFG" ]; then
        _m_uri_buf="\${DTMP}/sub_uri.txt"
        : > "\$_m_uri_buf"
        chmod 600 "\$_m_uri_buf"
        cat "\$_m_src" >> "\$_m_uri_buf" 2>/dev/null || true
        printf '\n' >> "\$_m_uri_buf"
        if command -v base64 >/dev/null 2>&1; then
            _m_b64="\$(tr -d '\r\n ' < "\$_m_src" | tr '_-' '/+' 2>/dev/null || true)"
            case "\$_m_b64" in
                ""|*[!A-Za-z0-9+/=]*) ;;
                *)
                    case \$(( \${#_m_b64} % 4 )) in
                        2) _m_b64="\${_m_b64}==" ;;
                        3) _m_b64="\${_m_b64}=" ;;
                    esac
                    (printf '%s' "\$_m_b64" | base64 -d 2>/dev/null || printf '%s' "\$_m_b64" | base64 -D 2>/dev/null || true) >> "\$_m_uri_buf"
                    printf '\n' >> "\$_m_uri_buf"
                    ;;
            esac
        fi
        awk '
            /^[[:space:]]*(vless|vmess|trojan|ss|hy2|hysteria2|tuic|socks5?):\/\// {
                line = \$0
                sub(/\r\$/, "", line)
                sub(/^[[:space:]]+/, "", line)
                sub(/[[:space:]].*\$/, "", line)
                sub(/#.*\$/, "", line)
                pos = index(line, "://")
                if (pos <= 0) next
                scheme = tolower(substr(line, 1, pos - 1))
                rest = substr(line, pos + 3)
                if (scheme == "vmess") next
                qpos = index(rest, "?")
                qs = ""
                if (qpos > 0) {
                    qs = substr(rest, qpos + 1)
                    rest = substr(rest, 1, qpos - 1)
                }
                spos = index(rest, "/")
                if (spos > 0) rest = substr(rest, 1, spos - 1)
                apos = index(rest, "@")
                hostport = rest
                if (apos > 0) {
                    uinfo = substr(rest, 1, apos - 1)
                    hostport = substr(rest, apos + 1)
                    cpos = index(uinfo, ":")
                    if (cpos > 0) {
                        u1 = substr(uinfo, 1, cpos - 1)
                        u2 = substr(uinfo, cpos + 1)
                        if (u1 != "") print u1
                        if (u2 != "") print u2
                    } else if (uinfo != "") {
                        print uinfo
                    }
                }
                host = hostport
                if (substr(host, 1, 1) == "[") {
                    eb = index(host, "]")
                    if (eb > 2) host = substr(host, 2, eb - 2)
                } else {
                    cpos = index(host, ":")
                    if (cpos > 1) host = substr(host, 1, cpos - 1)
                }
                if (host != "") print host
                if (qs != "") {
                    n = split(qs, kv, "&")
                    for (i = 1; i <= n; i++) {
                        ep = index(kv[i], "=")
                        if (ep <= 1) continue
                        k = tolower(substr(kv[i], 1, ep - 1))
                        v = substr(kv[i], ep + 1)
                        if (v != "" && k ~ /^(sni|servername|pbk|public-key|sid|short-id|host|path|servicename|obfs-password|password|spx|spiderx|seed|authority|fp|fingerprint)\$/) {
                            print v
                        }
                    }
                }
            }
        ' "\$_m_uri_buf" 2>/dev/null >> "\$SECRETS_RAW" || true
        if command -v base64 >/dev/null 2>&1 && command -v jq >/dev/null 2>&1; then
            grep -E '^[[:space:]]*vmess://' "\$_m_uri_buf" 2>/dev/null | while IFS= read -r _vm_l; do
                _vm_p="\${_vm_l#*://}"
                _vm_p="\${_vm_p%%#*}"
                _vm_p="\$(printf '%s' "\$_vm_p" | tr -d '\r\n ' | tr '_-' '/+')"
                [ -n "\$_vm_p" ] || continue
                case \$(( \${#_vm_p} % 4 )) in
                    2) _vm_p="\${_vm_p}==" ;;
                    3) _vm_p="\${_vm_p}=" ;;
                esac
                (printf '%s' "\$_vm_p" | base64 -d 2>/dev/null || printf '%s' "\$_vm_p" | base64 -D 2>/dev/null || true) \
                    | jq -r '(.add, .id, .sni, .host, .path) | select(type == "string" and length > 0)' 2>/dev/null >> "\$SECRETS_RAW" || true
            done
        fi
        : > "\$_m_uri_buf"
        rm -f "\$_m_uri_buf"
    fi
done

# Filter benign/short values, deduplicate, and sort longest-first into SECRETS_FILE
awk '
    BEGIN {
        skip["/"] = 1; skip["none"] = 1; skip["auto"] = 1; skip["null"] = 1
        skip["true"] = 1; skip["false"] = 1; skip["127.0.0.1"] = 1; skip["0.0.0.0"] = 1
        skip["tcp"] = 1; skip["udp"] = 1; skip["tls"] = 1; skip["raw"] = 1
        skip["xhttp"] = 1; skip["reality"] = 1; skip["http"] = 1; skip["https"] = 1
        skip["ws"] = 1; skip["grpc"] = 1; skip["h2"] = 1
        skip["packet-up"] = 1; skip["stream-up"] = 1; skip["stream-one"] = 1
        skip["chrome"] = 1; skip["firefox"] = 1; skip["safari"] = 1
        skip["DIRECT"] = 1; skip["REJECT"] = 1; skip["PROXY"] = 1; skip["AUTO"] = 1
        skip["https://www.gstatic.com/generate_204"] = 1
        skip["http://www.gstatic.com/generate_204"] = 1
    }
    {
        s = \$0
        sub(/\r\$/, "", s)
        if (length(s) < 3) next
        if (s in skip) next
        if (!(s in seen)) {
            seen[s] = 1
            printf "%06d\t%s\n", length(s), s
        }
    }
' "\$SECRETS_RAW" | LC_ALL=C sort -r | awk -F '\t' '{ print \$2 }' > "\$SECRETS_FILE"

# RCI helper strictly via 0600 curl -K (never X-Ndma-Tkn in argv)
RCI_CFG="\${DTMP}/rci.curl"
: > "\$RCI_CFG"
chmod 600 "\$RCI_CFG"
[ -n "\$RCI_TOK" ] && printf 'header = "X-Ndma-Tkn: %s"\n' "\$RCI_TOK" > "\$RCI_CFG"

diag_rci() {
    curl --noproxy '*' -ksS --connect-timeout 2 --max-time 5 -K "\$RCI_CFG" -o "\$2" -w '%{http_code}' "\${AEGIS_RCI_BASE}\$1" 2>/dev/null || printf '000'
}

ACTIVE_CORE="unknown"
if [ -f "\${AEGIS_OPT}/etc/init.d/S05xkeen" ]; then
    _ac_raw="\$(sed -n 's/^[[:space:]]*name_client=//p' "\${AEGIS_OPT}/etc/init.d/S05xkeen" 2>/dev/null | head -n 1 | tr -d "\"'\r\n ")"
    [ -n "\$_ac_raw" ] && ACTIVE_CORE="\$_ac_raw"
fi

{
    echo "=== AEGIS XKEEN DIAGNOSTIC (READ-ONLY, SECRET-REDACTED) ==="
    echo ""
    echo "[H1] Сервис XKeen / S05xkeen / Автозапуск"
    if [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
        XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -status 2>&1 || true
    else
        echo "xkeen: отсутствует"
    fi
    echo "active_core: \${ACTIVE_CORE}"
    echo "xray_pid: \$(pidof xray 2>/dev/null || printf 'stopped')"
    echo "mihomo_pid: \$(pidof mihomo 2>/dev/null || printf 'stopped')"
    if [ -f "\${AEGIS_OPT}/etc/init.d/S05xkeen" ]; then
        grep -E '^(start_auto|init_delay|start_delay|name_client|proxy_dns)=' "\${AEGIS_OPT}/etc/init.d/S05xkeen" 2>/dev/null || true
    else
        echo "S05xkeen: не найден"
    fi
    echo "ready: \$([ -e "\${AEGIS_TMP}/.xkeen/ready" ] && printf 'present' || printf 'absent')"
    echo "noinet: \$([ -e "\${AEGIS_TMP}/.xkeen/noinet" ] && printf 'present' || printf 'absent')"
    echo "coldstart_lock: \$([ -e "\${AEGIS_TMP}/.xkeen/coldstart.lock.d" ] && printf 'present' || printf 'absent')"
    if [ -x "\$AEGIS_NDMC" ]; then
        LD_LIBRARY_PATH='' "\$AEGIS_NDMC" -c 'show running-config' 2>/dev/null | grep -E 'opkg (disk|initrc)' || echo "opkg initrc: не найдено в running-config"
    fi

    echo ""
    echo "[H2] RCI и xkeen.json"
    if [ -f "\$XF" ]; then
        # shellcheck disable=SC2012
        _perm="\$(ls -ld "\$XF" 2>/dev/null | awk '{print \$1}' | cut -c1-10)"
        echo "xkeen.json perms: \${_perm}"
        echo "rci_token: \$([ -n "\$RCI_TOK" ] && printf 'SET' || printf 'EMPTY')"
    else
        echo "xkeen.json: отсутствует"
    fi
    _vcode="\$(diag_rci "/rci/show/version" "\${DTMP}/ver.json")"
    echo "RCI /rci/show/version HTTP: \${_vcode}"

    echo ""
    echo "[H3] Политика NDMS и маршруты (IPv4 / IPv6)"
    _pcode="\$(diag_rci "/rci/show/ip/policy" "\${DTMP}/pol.json")"
    echo "RCI /rci/show/ip/policy HTTP: \${_pcode}"
    if [ "\$_pcode" = "200" ] && command -v jq >/dev/null 2>&1; then
        _pinfo="\$(jq -r --arg want "\$POL_NAME" '
            (if type == "array" then map(. + {_id: (.id // .name // "")})
             elif type == "object" then to_entries | map((.value | if type == "object" then . else {} end) + {_id: (.value.id // .key)})
             else [] end)
            | map(select(((.description // "") | ascii_downcase) == (\$want | ascii_downcase)))
            | .[0] // empty
            | "\(._id) mark=\(.mark // "") table=\(.table4 // .table // "")"
        ' "\${DTMP}/pol.json" 2>/dev/null || true)"
        echo "policy (\${POL_NAME}): \${_pinfo:-NOT_FOUND}"
        _ptbl="\$(printf '%s' "\$_pinfo" | sed -n 's/.*table=\([0-9]*\).*/\1/p')"
        if [ -z "\$_ptbl" ]; then
            _pmark="\$(printf '%s' "\$_pinfo" | sed -n 's/.*mark=\([0-9a-fA-F]*\).*/\1/p')"
            if [ -n "\$_pmark" ]; then
                _ptbl="\$(ip -4 rule show 2>/dev/null | awk -v m="0x\${_pmark}" 'tolower(\$0) ~ tolower(m) && /lookup/ && !/blackhole/ {print \$(NF); exit}')"
            fi
        fi
        if [ -n "\$_ptbl" ]; then
            echo "route table \${_ptbl}:"
            ip -4 route show table "\$_ptbl" 2>/dev/null | head -n 5 || true
        fi
    fi
    echo "ip -4 rule (0x111):"
    ip -4 rule show 2>/dev/null | grep -E '0x111|111' || echo "(none)"
    echo "ip -4 route table 111:"
    ip -4 route show table 111 2>/dev/null | head -n 5 || true
    echo "ip -6 rule (0x111):"
    ip -6 rule show 2>/dev/null | grep -E '0x111|111' || echo "(none)"
    echo "H3b IPv6 совет: при сломанном IPv6 на VPS используйте правило {\"::/0\" -> \"block\"} в 05_routing.json вместо xkeen -ipv6 off."

    echo ""
    echo "[H4] Модули ядра Netfilter"
    if [ -r "\$AEGIS_KERNEL_RELEASE_FILE" ]; then
        KVER="\$(tr -d '\r\n ' < "\$AEGIS_KERNEL_RELEASE_FILE")"
    else
        KVER="\$(uname -r)"
    fi
    for _m in xt_comment xt_TPROXY xt_socket xt_multiport xt_dscp; do
        _short="\${_m#xt_}"
        _st="missing"
        if grep -Fx "\$_short" "\${AEGIS_PROC_NET_DIR}/ip_tables_matches" "\${AEGIS_PROC_NET_DIR}/ip_tables_targets" >/dev/null 2>&1 \
           || lsmod 2>/dev/null | awk '{print \$1}' | grep -Fx "\$_m" >/dev/null 2>&1; then
            _st="loaded"
        elif [ -f "\${AEGIS_SYS_MOD_ROOT}/lib/modules/\${KVER}/\${_m}.ko" ] || [ -f "\${AEGIS_OPT}/lib/modules/\${_m}.ko" ]; then
            _st="on-disk-unloaded"
        fi
        echo "  \${_m}: \${_st}"
    done

    echo ""
    echo "[H5/H6] iptables / ip6tables / ipset / конфиги / DNS"
    echo "nat PREROUTING (xkeen):"
    iptables -w -t nat -S PREROUTING 2>/dev/null | grep -i xkeen || echo "(none)"
    echo "mangle PREROUTING (xkeen):"
    iptables -w -t mangle -S PREROUTING 2>/dev/null | grep -i xkeen || echo "(none)"
    echo "ip6tables mangle PREROUTING (xkeen):"
    ip6tables -w -t mangle -S PREROUTING 2>/dev/null | grep -i xkeen || echo "(none)"
    echo "ipset list -n:"
    ipset list -n 2>/dev/null || echo "(none)"
    _has_gips=0
    for _g in "\${AEGIS_OPT}/etc/xkeen/ipset/"ru_exclude_ipv*.lst; do
        [ -e "\$_g" ] || continue
        _has_gips=1
    done
    if [ "\$_has_gips" -eq 1 ]; then
        echo "WARN H6: обнаружен geoipset (ru_exclude_ipv*.lst) — отключите через xkeen -dgips (НЕ -dgi!)."
    fi
    echo "configs:"
    ls -1 "\${AEGIS_OPT}/etc/xray/configs" 2>/dev/null || echo "(none)"
    echo "dat:"
    ls -lh "\${AEGIS_OPT}/etc/xray/dat/"aegis-*.dat 2>/dev/null || echo "(none)"
    if [ -f "\$MIHOMO_CFG" ]; then
        # shellcheck disable=SC2012
        _mperm="\$(ls -ld "\$MIHOMO_CFG" 2>/dev/null | awk '{print \$1}' | cut -c1-10)"
        echo "mihomo config.yaml perms: \${_mperm}"
    else
        echo "mihomo config.yaml: отсутствует"
    fi
    echo "mihomo rule-set:"
    ls -1 "\${AEGIS_OPT}/etc/mihomo/rule-set" 2>/dev/null || echo "(none)"
    echo "DNS truth: при proxy_dns=\"off\" LAN-клиенты НЕ идут в 02_dns.json (он нужен только для IPIfNonMatch внутри Xray). Никогда не включайте xkeen -dns on; настройте DoH/DoT в веб-интерфейсе роутера."

    echo ""
    echo "[H7/H8] Dual-Stack & Client Verification Commands (выполнять на ПК)"
    echo "  VPN IPv4/IPv6: curl -4 -fsSL --max-time 8 https://cloudflare.com/cdn-cgi/trace && curl -4 -fsSL --max-time 8 https://icanhazip.com"
    echo "  RU Direct IPv4 (SSR JSON): curl -4 -sSL --max-time 8 https://yandex.ru/internet | grep -oE '\"ipv4\":\\{\"value\":\"[^\"]*\"' | head -n 1"
    echo "  RU Direct IPv6 (SSR JSON): curl -6 -sSL --max-time 8 https://yandex.ru/internet | grep -oE '\"ipv6\":\\{\"value\":\"[^\"]*\"' | head -n 1"
    echo "  H7 PQ-MTU: стоковый /usr/bin/curl на macOS (LibreSSL) не шлёт ML-KEM ClientHello; проверяйте через Chrome/Homebrew curl и при зависании TLS проверьте MTU/MSS."
    if [ -f "\${AEGIS_OPT}/var/log/xray/error.log" ]; then
        echo ""
        echo "[Xray error.log tail (redacted)]"
        tail -n 20 "\${AEGIS_OPT}/var/log/xray/error.log" 2>/dev/null || true
    fi
    for _mlog in "\${AEGIS_OPT}/var/log/mihomo/error.log" "\${AEGIS_OPT}/var/log/mihomo/mihomo.log"; do
        if [ -f "\$_mlog" ]; then
            echo ""
            echo "[Mihomo \$(basename "\$_mlog") tail (redacted)]"
            tail -n 20 "\$_mlog" 2>/dev/null || true
        fi
    done
} > "\$RAW_OUT"

# Strict secret redaction: dynamic literal scrubbing + regex scrubbing
if printf 'a' | sed -E 's/a/b/' >/dev/null 2>&1; then
    _SED_EXT="-E"
else
    _SED_EXT="-r"
fi
awk '
    NR == FNR {
        if (length(\$0) >= 3) {
            n++
            s[n] = \$0
        }
        next
    }
    {
        line = \$0
        for (i = 1; i <= n; i++) {
            pat = s[i]
            plen = length(pat)
            while ((idx = index(line, pat)) > 0) {
                line = substr(line, 1, idx - 1) "[REDACTED]" substr(line, idx + plen)
            }
        }
        print line
    }
' "\$SECRETS_FILE" "\$RAW_OUT" \
| sed "\$_SED_EXT" \
    -e 's/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}/[REDACTED-UUID]/g' \
    -e 's/([Xx]-[Nn][Dd][Mm][Aa]-[Tt][Kk][Nn]:[[:space:]]*)[^[:space:]"]+/\1[REDACTED]/g' \
    -e 's/(Authorization:[[:space:]]*[^[:space:]]+[[:space:]]+)[^[:space:]"]+/\1[REDACTED]/g' \
    -e 's/(Bearer[[:space:]]+)[^[:space:]"]+/\1[REDACTED]/g' \
    -e 's/("(id|password|user|pass|encryption|publicKey|privateKey|shortId|rci_token|token|spiderX|path|host|serverName|address|seed|gh_proxy)"[[:space:]]*:[[:space:]]*)"[^"]*"/\1"[REDACTED]"/g' \
    -e 's/((^|[[:space:],{-])(uuid|password|username|public-key|private-key|short-id|obfs-password|auth-str|server|servername|sni|grpc-service-name)[[:space:]]*:[[:space:]]*)[^[:space:]#,}]+/\1[REDACTED]/g' \
    -e 's#(vless|vmess|trojan|ss|hy2|hysteria2|tuic|socks5?)://[^[:space:]"]+#[REDACTED-URI]#g'
EOF
    chmod 755 "${_idh_dst}.tmp.$$"
    mv -f "${_idh_dst}.tmp.$$" "$_idh_dst"
}

merge_xkeen_json() {
    _mxj_dir="${AEGIS_OPT}/etc/xkeen"
    _mxj_f="${_mxj_dir}/xkeen.json"
    mkdir -p "$_mxj_dir"
    chmod 700 "$_mxj_dir"

    _mxj_base="${WORK}/mxj_base.json"
    _mxj_clean="${WORK}/mxj_clean.json"
    if [ -s "$_mxj_f" ] \
       && strip_jsonc_file "$_mxj_f" > "$_mxj_clean" 2>/dev/null \
       && jq -e 'type == "object"' "$_mxj_clean" >/dev/null 2>&1; then
        cp -p "$_mxj_clean" "$_mxj_base"
    else
        printf '{}\n' > "$_mxj_base"
    fi
    : > "$_mxj_clean" 2>/dev/null || true
    rm -f "$_mxj_clean" 2>/dev/null || true
    chmod 600 "$_mxj_base"

    if [ "$BUNDLE_CORE" = "xray" ]; then
        if [ -s "${WORK}/bundle_files/xkeen.json" ]; then
            _mxj_geo="$(jq -c '.xkeen.xray.geodata // []' "${WORK}/bundle_files/xkeen.json")"
        else
            _mxj_geo="$(jq -nc \
                --arg pb "$BUNDLE_PUB_BASE" \
                --argjson ni "$BUNDLE_NEED_IP_DAT" \
                --argjson ns "$BUNDLE_NEED_SITE_DAT" \
                '((if $ni then [{"file":"aegis-ip.dat","url":($pb + "xray/aegis-ip.dat")}] else [] end)
                 + (if $ns then [{"file":"aegis-site.dat","url":($pb + "xray/aegis-site.dat")}] else [] end))')"
        fi

        jq -s \
            --arg tok "${BOOTSTRAPPED_RCI_TOKEN:-}" \
            --argjson geodata "$_mxj_geo" \
            '
            (.[0] // {})
            | .xkeen = (.xkeen // {})
            | (if ($tok != "") then .xkeen.rci_token = $tok else . end)
            | .xkeen.retries_download = (.xkeen.retries_download // 3)
            | .xkeen.retry_delay_download = (.xkeen.retry_delay_download // 5)
            | .xkeen.xray = (.xkeen.xray // {})
            | .xkeen.xray.geofile_update = true
            | .xkeen.xray.geodata = (
                ((.xkeen.xray.geodata // []) | map(select(.file != "aegis-ip.dat" and .file != "aegis-site.dat")))
                + $geodata
              )
            ' "$_mxj_base" > "${_mxj_f}.tmp.$$"
    else
        jq -s \
            --arg tok "${BOOTSTRAPPED_RCI_TOKEN:-}" \
            '
            (.[0] // {})
            | .xkeen = (.xkeen // {})
            | (if ($tok != "") then .xkeen.rci_token = $tok else . end)
            | .xkeen.retries_download = (.xkeen.retries_download // 3)
            | .xkeen.retry_delay_download = (.xkeen.retry_delay_download // 5)
            ' "$_mxj_base" > "${_mxj_f}.tmp.$$"
    fi
    chmod 600 "${_mxj_f}.tmp.$$"
    jq -e . "${_mxj_f}.tmp.$$" >/dev/null || die "Ошибка слияния xkeen.json."
    mv -f "${_mxj_f}.tmp.$$" "$_mxj_f"

    # Refresh in-memory RCI_TOKEN & POLICY_NAME after merge
    read_existing_xkeen_token
    log_ok "xkeen.json объединён (права 0600, rci_token/policy/gh_proxy сохранены)."
}

validate_live_xray_config() {
    if [ -x "${AEGIS_OPT}/sbin/xray" ]; then
        XRAY_LOCATION_ASSET="${AEGIS_OPT}/etc/xray/dat" \
            "${AEGIS_OPT}/sbin/xray" run -test -confdir "${AEGIS_OPT}/etc/xray/configs" </dev/null >/dev/null 2>&1
        return $?
    fi
    XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -xtest </dev/null >/dev/null 2>&1
}

validate_live_mihomo_config() {
    _vlm_dir="${AEGIS_OPT}/etc/mihomo"
    _vlm_cfg="${_vlm_dir}/config.yaml"
    if [ -x "${AEGIS_OPT}/sbin/mihomo" ]; then
        _vlm_err="${WORK}/live_mtest.err"
        : > "$_vlm_err"
        if CLASH_HOME_DIR="$_vlm_dir" SSL_CERT_FILE="${AEGIS_OPT}/etc/ssl/certs/ca-certificates.crt" \
           "${AEGIS_OPT}/sbin/mihomo" -t -d "$_vlm_dir" -f "$_vlm_cfg" </dev/null >/dev/null 2>"$_vlm_err"; then
            rm -f "$_vlm_err" 2>/dev/null || true
            return 0
        elif grep -Eiq 'unknown flag|flag provided but not defined|usage:' "$_vlm_err" 2>/dev/null \
             && CLASH_HOME_DIR="$_vlm_dir" SSL_CERT_FILE="${AEGIS_OPT}/etc/ssl/certs/ca-certificates.crt" \
                "${AEGIS_OPT}/sbin/mihomo" -t </dev/null >/dev/null 2>&1; then
            rm -f "$_vlm_err" 2>/dev/null || true
            return 0
        fi
        rm -f "$_vlm_err" 2>/dev/null || true
        return 1
    fi
    XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -mtest </dev/null >/dev/null 2>&1
}

swap_dat_and_configs_and_xtest() {
    mkdir -p "${AEGIS_OPT}/etc/xray/dat" "${AEGIS_OPT}/etc/xray/configs"

    for _sd_f in aegis-ip.dat aegis-site.dat; do
        if [ -f "${STAGE_DAT}/${_sd_f}" ]; then
            cp -p "${STAGE_DAT}/${_sd_f}" "${AEGIS_OPT}/etc/xray/dat/${_sd_f}.tmp.$$"
            chmod 644 "${AEGIS_OPT}/etc/xray/dat/${_sd_f}.tmp.$$"
            mv -f "${AEGIS_OPT}/etc/xray/dat/${_sd_f}.tmp.$$" "${AEGIS_OPT}/etc/xray/dat/${_sd_f}"
        fi
    done

    for _sd_old in "${AEGIS_OPT}/etc/xray/configs/"*.json; do
        [ -e "$_sd_old" ] || continue
        rm -f "$_sd_old"
    done
    for _sd_new in "${STAGE_CFG}/"*.json; do
        [ -e "$_sd_new" ] || continue
        _sd_bn="$(basename "$_sd_new")"
        cp -p "$_sd_new" "${AEGIS_OPT}/etc/xray/configs/${_sd_bn}"
        if [ "$_sd_bn" = "04_outbounds.json" ]; then
            chmod 600 "${AEGIS_OPT}/etc/xray/configs/${_sd_bn}"
        else
            chmod 644 "${AEGIS_OPT}/etc/xray/configs/${_sd_bn}"
        fi
    done

    if [ "$(detect_s05_core)" = "mihomo" ]; then
        if ! XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -xray </dev/null >/dev/null 2>&1; then
            log_fail "xkeen -xray вернул ошибку — выполняю автоматический откат!"
            CONFIGS_SWAPPED=0
            "${AEGIS_OPT}/bin/aegis-xkeen-rollback" || true
            exit 1
        fi
    fi

    if ! validate_live_xray_config; then
        log_fail "Проверка конфигурации Xray (xray run -test) вернула ошибку — выполняю автоматический откат!"
        CONFIGS_SWAPPED=0
        "${AEGIS_OPT}/bin/aegis-xkeen-rollback" || true
        exit 1
    fi
    log_ok "Конфигурация применена и прошла проверку Xray (xray run -test)."
}

swap_mihomo_and_mtest() {
    mkdir -p "${AEGIS_OPT}/etc/mihomo/rule-set" "${AEGIS_OPT}/etc/mihomo/proxies"
    chmod 700 "${AEGIS_OPT}/etc/mihomo/proxies"
    chmod 755 "${AEGIS_OPT}/etc/mihomo/rule-set"

    cp -p "${STAGE_MIHOMO}/config.yaml" "${AEGIS_OPT}/etc/mihomo/config.yaml.tmp.$$"
    chmod 600 "${AEGIS_OPT}/etc/mihomo/config.yaml.tmp.$$"
    mv -f "${AEGIS_OPT}/etc/mihomo/config.yaml.tmp.$$" "${AEGIS_OPT}/etc/mihomo/config.yaml"

    for _sm_rf in "${STAGE_MIHOMO}/rule-set/"*; do
        [ -e "$_sm_rf" ] || continue
        [ -f "$_sm_rf" ] || continue
        _sm_bn="$(basename "$_sm_rf")"
        cp -p "$_sm_rf" "${AEGIS_OPT}/etc/mihomo/rule-set/${_sm_bn}.tmp.$$"
        chmod 644 "${AEGIS_OPT}/etc/mihomo/rule-set/${_sm_bn}.tmp.$$"
        mv -f "${AEGIS_OPT}/etc/mihomo/rule-set/${_sm_bn}.tmp.$$" "${AEGIS_OPT}/etc/mihomo/rule-set/${_sm_bn}"
    done

    for _sm_pf in "${STAGE_MIHOMO}/proxies/"*.yaml; do
        [ -e "$_sm_pf" ] || continue
        [ -f "$_sm_pf" ] || continue
        _sm_pbn="$(basename "$_sm_pf")"
        cp -p "$_sm_pf" "${AEGIS_OPT}/etc/mihomo/proxies/${_sm_pbn}.tmp.$$"
        chmod 600 "${AEGIS_OPT}/etc/mihomo/proxies/${_sm_pbn}.tmp.$$"
        mv -f "${AEGIS_OPT}/etc/mihomo/proxies/${_sm_pbn}.tmp.$$" "${AEGIS_OPT}/etc/mihomo/proxies/${_sm_pbn}"
    done
    for _sm_ep in "${AEGIS_OPT}/etc/mihomo/proxies/"*.yaml; do
        [ -e "$_sm_ep" ] || continue
        [ -f "$_sm_ep" ] || continue
        chmod 600 "$_sm_ep"
    done

    if [ "$(detect_s05_core)" != "mihomo" ]; then
        if ! XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -mihomo </dev/null >/dev/null 2>&1; then
            log_fail "xkeen -mihomo вернул ошибку — выполняю автоматический откат!"
            CONFIGS_SWAPPED=0
            "${AEGIS_OPT}/bin/aegis-xkeen-rollback" || true
            exit 1
        fi
    fi

    if ! validate_live_mihomo_config; then
        log_fail "Проверка конфигурации Mihomo (mihomo -t) вернула ошибку — выполняю автоматический откат!"
        CONFIGS_SWAPPED=0
        "${AEGIS_OPT}/bin/aegis-xkeen-rollback" || true
        exit 1
    fi
    log_ok "Конфигурация Mihomo применена (0600) и прошла проверку Mihomo (mihomo -t)."
}

# ---------------------------------------------------------------------------
# Blackhole-Guarded Policy-First Engine
# ---------------------------------------------------------------------------
find_xkeen_policy() {
    POLICY_ID=""
    POLICY_MARK=""
    POLICY_TABLE=""
    rci_get "/rci/show/ip/policy" "${WORK}/pol.json" "${WORK}/pol.code"
    _fxp_code="$(cat "${WORK}/pol.code" 2>/dev/null || printf '000')"
    [ "$_fxp_code" = "200" ] || return 1

    _fxp_row="$(jq -r --arg want "$POLICY_NAME" '
        (if type == "array" then
            map(. + { _id: (.id // .name // "") })
         elif type == "object" then
            to_entries | map((.value | if type == "object" then . else {} end) + { _id: (.value.id // .key) })
         else
            []
         end)
        | map(select(((.description // "") | ascii_downcase) == ($want | ascii_downcase)))
        | .[0] // empty
        | [ (._id // ""), (.mark // ""), ((.table4 // .table // "") | tostring) ] | @tsv
    ' "${WORK}/pol.json" 2>/dev/null || true)"
    [ -n "$_fxp_row" ] || return 1

    POLICY_ID="$(printf '%s' "$_fxp_row" | awk -F'\t' '{print $1}')"
    POLICY_MARK="$(printf '%s' "$_fxp_row" | awk -F'\t' '{print $2}')"
    POLICY_TABLE="$(printf '%s' "$_fxp_row" | awk -F'\t' '{print $3}')"

    # Fallback: resolve policy routing table via kernel `ip -4 rule show` using 0x<mark> (matching upstream XKeen 04_register_init.sh:3347)
    if [ -z "$POLICY_TABLE" ] && [ -n "$POLICY_MARK" ]; then
        _fxp_hex="0x${POLICY_MARK#0x}"
        _fxp_hex="0x${_fxp_hex#0X}"
        POLICY_TABLE="$(ip -4 rule show 2>/dev/null | awk -v m="$_fxp_hex" '
            BEGIN { lm = tolower(m) }
            {
                low = tolower($0)
                if ((index(low, lm " ") > 0 || index(low, lm "/") > 0) && /lookup/ && !/blackhole/) {
                    print $(NF)
                    exit
                }
            }
        ')"
    fi
    [ -n "$POLICY_ID" ]
}

policy_has_live_default_route() {
    _phl_tbl="$1"
    [ -n "$_phl_tbl" ] || return 1
    _phl_rt="$(ip -4 route show table "$_phl_tbl" 2>/dev/null || true)"
    printf '%s\n' "$_phl_rt" | awk '
        /(unreachable|prohibit|blackhole)/ { next }
        /^[[:space:]]*default[[:space:]]/ { found=1; exit 0 }
        END { exit (found ? 0 : 1) }
    '
}

wait_for_policy_default_route() {
    _wfp_max="${1:-5}"
    _wfp_try=1
    while [ "$_wfp_try" -le "$_wfp_max" ]; do
        if find_xkeen_policy && [ -n "$POLICY_MARK" ] && policy_has_live_default_route "$POLICY_TABLE"; then
            return 0
        fi
        if [ "$_wfp_try" -lt "$_wfp_max" ]; then
            sleep 1
        fi
        _wfp_try=$((_wfp_try + 1))
    done
    return 1
}

pick_free_policy_id() {
    _pfp_used="$(jq -r '
        if type == "array" then .[]? | (.id // .name // empty)
        elif type == "object" then keys[]
        else empty end
    ' "${WORK}/pol.json" 2>/dev/null || true)"
    _pfp_n=0
    while [ "$_pfp_n" -le 31 ]; do
        _pfp_cand="Policy${_pfp_n}"
        if ! printf '%s\n' "$_pfp_used" | grep -Fx "$_pfp_cand" >/dev/null 2>&1; then
            printf '%s' "$_pfp_cand"
            return 0
        fi
        _pfp_n=$((_pfp_n + 1))
    done
    return 1
}

probe_single_global_wan() {
    WAN_IFACE_ID=""
    WAN_IFACE_CLI=""
    rci_get "/rci/show/interface" "${WORK}/ifaces.json" "${WORK}/ifaces.code"
    _psg_code="$(cat "${WORK}/ifaces.code" 2>/dev/null || printf '000')"
    [ "$_psg_code" = "200" ] || return 1

    _psg_def_line="$(ip -4 route show table main default 2>/dev/null | awk '/^[[:space:]]*default[[:space:]]/ && !/(unreachable|prohibit|blackhole)/ {print; exit}')"
    _psg_defdev="$(printf '%s\n' "$_psg_def_line" | awk '{for (i=1;i<=NF;i++) if ($i=="dev") {print $(i+1); exit}}')"
    _psg_defsrc="$(printf '%s\n' "$_psg_def_line" | awk '{for (i=1;i<=NF;i++) if ($i=="src") {print $(i+1); exit}}')"

    _psg_rows="$(jq -r --arg dev "$_psg_defdev" --arg src "$_psg_defsrc" '
        (if type == "array" then
            map(. + { _id: (.id // .name // "") })
         elif type == "object" then
            to_entries | map((.value | if type == "object" then . else {} end) + { _id: (.value.id // .key) })
         else
            []
         end)
        | map(select(
            (.global == true)
            and (((.connected // "") == "yes") or ((.link // "") == "up") or (.defaultgw == true))
          ))
        | (if (map(select(.defaultgw == true and (((.connected // "") == "yes") or ((.link // "") == "up")))) | length) == 1 then
             map(select(.defaultgw == true and (((.connected // "") == "yes") or ((.link // "") == "up"))))
           elif ($src != "") and (map(select((.address // "") == $src)) | length) == 1 then
             map(select((.address // "") == $src))
           elif ($dev != "") and (map(select((.["system-name"] // "") == $dev or (.["interface-name"] // "") == $dev or ._id == $dev)) | length) == 1 then
             map(select((.["system-name"] // "") == $dev or (.["interface-name"] // "") == $dev or ._id == $dev))
           elif (map(select(.defaultgw == true)) | length) == 1 then
             map(select(.defaultgw == true))
           else
             .
           end)
        | .[] | [ ._id, ((.["interface-name"] // ._id) | tostring) ] | @tsv
    ' "${WORK}/ifaces.json" 2>/dev/null || true)"

    _psg_cnt="$(printf '%s\n' "$_psg_rows" | awk 'NF {c++} END {print c+0}')"
    if [ "$_psg_cnt" -eq 1 ]; then
        _psg_first="$(printf '%s\n' "$_psg_rows" | awk 'NF {print; exit}')"
        WAN_IFACE_ID="$(printf '%s' "$_psg_first" | awk -F'\t' '{print $1}')"
        WAN_IFACE_CLI="$(printf '%s' "$_psg_first" | awk -F'\t' '{print $2}')"
        [ -n "$WAN_IFACE_CLI" ] || WAN_IFACE_CLI="$WAN_IFACE_ID"
        printf '%s' "$WAN_IFACE_ID"
        return 0
    fi
    return 1
}

save_ndms_config() {
    _snc_out="$(ndmc_run 'system configuration save' || true)"
    if ! ndmc_has_error "$_snc_out" && [ -n "$_snc_out" ]; then
        return 0
    fi
    if rci_post_json "/rci/system/configuration/save" '{}' "${WORK}/save.json" "${WORK}/save.code"; then
        return 0
    fi
    return 1
}

remove_ndms_policy() {
    _rnp_id="$1"
    _rnp_out="$(ndmc_run "no ip policy ${_rnp_id}" || true)"
    if ! ndmc_has_error "$_rnp_out"; then
        return 0
    fi
    _rnp_json="$(jq -nc --arg id "$_rnp_id" '{ip:{policy:{($id):{no:true}}}}')"
    rci_post_json "/rci/" "$_rnp_json" "${WORK}/delpol.json" "${WORK}/delpol.code" || true
}

apply_policy_permit_wan() {
    _apw_id="$1"
    _apw_wan_id="$2"
    _apw_wan_cli="${3:-$2}"

    _apw_out="$(ndmc_run "ip policy ${_apw_id} permit global ${_apw_wan_id}" || true)"
    if ! ndmc_has_error "$_apw_out"; then
        return 0
    fi
    if [ "$_apw_wan_cli" != "$_apw_wan_id" ]; then
        _apw_out2="$(ndmc_run "ip policy ${_apw_id} permit global ${_apw_wan_cli}" || true)"
        if ! ndmc_has_error "$_apw_out2"; then
            return 0
        fi
    fi
    _apw_json="$(jq -nc --arg id "$_apw_id" --arg iface "$_apw_wan_id" \
        '{ip:{policy:{($id):{permit:[{interface:$iface,enabled:true}]}}}}')"
    rci_post_json "/rci/" "$_apw_json" "${WORK}/perm.json" "${WORK}/perm.code"
}

create_ndms_policy_with_wan() {
    _cnp_id="$1"
    _cnp_desc="$2"
    _cnp_wan_id="$3"
    _cnp_wan_cli="${4:-$3}"

    _cnp_c1="$(ndmc_run "ip policy ${_cnp_id}" || true)"
    _cnp_c2="$(ndmc_run "ip policy ${_cnp_id} description ${_cnp_desc}" || true)"
    if ! ndmc_has_error "$_cnp_c1" && ! ndmc_has_error "$_cnp_c2" && apply_policy_permit_wan "$_cnp_id" "$_cnp_wan_id" "$_cnp_wan_cli"; then
        return 0
    fi

    # Fallback: atomic RCI HTTP POST /rci/ (works on NDMS 4.x/5.x even if ndmc CLI submode/session differs)
    _cnp_json="$(jq -nc --arg id "$_cnp_id" --arg desc "$_cnp_desc" --arg iface "$_cnp_wan_id" \
        '{ip:{policy:{($id):{description:$desc,permit:[{interface:$iface,enabled:true}]}}}}')"
    rci_post_json "/rci/" "$_cnp_json" "${WORK}/mkpol.json" "${WORK}/mkpol.code"
}

bind_caller_mac_to_policy() {
    if [ -z "${SSH_CLIENT:-}" ]; then
        log_warn "SSH_CLIENT не задан — добавьте устройство в политику ${POLICY_NAME} вручную в веб-интерфейсе."
        return 1
    fi
    _bcm_ip="${SSH_CLIENT%% *}"
    if [ -z "$_bcm_ip" ]; then
        log_warn "Не удалось определить IP-адрес SSH-клиента — добавьте устройство в политику ${POLICY_NAME} вручную."
        return 1
    fi

    rci_get "/rci/show/ip/hotspot" "${WORK}/hotspot.json" "${WORK}/hotspot.code"
    _bcm_code="$(cat "${WORK}/hotspot.code" 2>/dev/null || printf '000')"
    if [ "$_bcm_code" != "200" ]; then
        log_warn "Не удалось прочитать список устройств роутера — перетащите это устройство в политику ${POLICY_NAME} вручную."
        return 1
    fi

    _bcm_row="$(jq -r --arg ip "$_bcm_ip" '
        (if type == "object" and (.host | type == "array") then .host
         elif type == "array" then .
         else [] end)
        | map(select(.ip == $ip))
        | .[0] // empty
        | [ (.mac // ""), (.policy // ""), (if .registered == false then "false" else "true" end), (.name // .hostname // "") ] | @tsv
    ' "${WORK}/hotspot.json" 2>/dev/null || true)"
    _bcm_mac="$(printf '%s' "$_bcm_row" | awk -F'\t' '{print $1}')"
    _bcm_cur="$(printf '%s' "$_bcm_row" | awk -F'\t' '{print $2}')"
    _bcm_reg="$(printf '%s' "$_bcm_row" | awk -F'\t' '{print $3}')"
    _bcm_name="$(printf '%s' "$_bcm_row" | awk -F'\t' '{print $4}')"

    # Fallback for IPv6 callers (or multi-homed LAN clients): resolve MAC via ip neigh and match case-insensitively
    if [ -z "$_bcm_mac" ]; then
        _bcm_bare="${_bcm_ip%%%*}"
        _bcm_nb_mac="$(ip neigh show "$_bcm_bare" 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="lladdr"){print $(i+1); exit}}')"
        if [ -z "$_bcm_nb_mac" ]; then
            _bcm_nb_mac="$(ip neigh show 2>/dev/null | awk -v ip="$_bcm_bare" 'tolower($1)==tolower(ip) {for(i=1;i<=NF;i++) if($i=="lladdr"){print $(i+1); exit}}')"
        fi
        case "$_bcm_nb_mac" in
            [0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F])
                _bcm_row="$(jq -r --arg mac "$_bcm_nb_mac" '
                    (if type == "object" and (.host | type == "array") then .host
                     elif type == "array" then .
                     else [] end)
                    | map(select(((.mac // "") | ascii_downcase) == ($mac | ascii_downcase)))
                    | .[0] // empty
                    | [ (.mac // ""), (.policy // ""), (if .registered == false then "false" else "true" end), (.name // .hostname // "") ] | @tsv
                ' "${WORK}/hotspot.json" 2>/dev/null || true)"
                _bcm_mac="$(printf '%s' "$_bcm_row" | awk -F'\t' '{print $1}')"
                _bcm_cur="$(printf '%s' "$_bcm_row" | awk -F'\t' '{print $2}')"
                _bcm_reg="$(printf '%s' "$_bcm_row" | awk -F'\t' '{print $3}')"
                _bcm_name="$(printf '%s' "$_bcm_row" | awk -F'\t' '{print $4}')"
                ;;
        esac
    fi

    case "$_bcm_mac" in
        [0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F]:[0-9a-fA-F][0-9a-fA-F])
            ;;
        *)
            log_warn "MAC-адрес клиента ${_bcm_ip} не найден в hotspot — добавьте устройство в политику ${POLICY_NAME} вручную."
            return 1
            ;;
    esac

    if [ "$_bcm_cur" = "$POLICY_ID" ]; then
        log_ok "Устройство ${_bcm_ip} (${_bcm_mac}) уже в политике ${POLICY_NAME} (${POLICY_ID})."
        return 0
    fi

    # If host is not registered in Keenetic/Netcraze yet, register it cleanly first
    if [ "$_bcm_reg" = "false" ]; then
        _bcm_safe_name="$(printf '%s' "$_bcm_name" | tr -cd 'A-Za-z0-9_-' | cut -c1-32)"
        [ -n "$_bcm_safe_name" ] || _bcm_safe_name="aegis-$(printf '%s' "$_bcm_mac" | tr -d ':' | cut -c7-12)"
        _bcm_reg_out="$(ndmc_run "known host ${_bcm_safe_name} ${_bcm_mac}" || true)"
        if ndmc_has_error "$_bcm_reg_out"; then
            _bcm_reg_json="$(jq -nc --arg name "$_bcm_safe_name" --arg mac "$_bcm_mac" \
                '{known:{host:{name:$name,mac:$mac}}}')"
            rci_post_json "/rci/" "$_bcm_reg_json" "${WORK}/reghost.json" "${WORK}/reghost.code" || true
        fi
        ndmc_run "ip hotspot host ${_bcm_mac} permit" >/dev/null 2>&1 || true
    fi

    _bcm_bound_cmd=0
    _bcm_out="$(ndmc_run "ip hotspot host ${_bcm_mac} policy ${POLICY_ID}" || true)"
    if ! ndmc_has_error "$_bcm_out"; then
        _bcm_bound_cmd=1
    else
        _bcm_bind_json="$(jq -nc --arg mac "$_bcm_mac" --arg pid "$POLICY_ID" \
            '{mac:$mac,permit:true,policy:$pid}')"
        if rci_post_json "/rci/ip/hotspot/host" "$_bcm_bind_json" "${WORK}/bindhost.json" "${WORK}/bindhost.code"; then
            _bcm_bound_cmd=1
        fi
    fi

    if [ "$_bcm_bound_cmd" -ne 1 ]; then
        log_warn "Роутер не поддержал привязку хоста ${_bcm_mac} — политика ${POLICY_NAME} активна, перетащите устройство в веб-интерфейсе."
        return 1
    fi

    # Confirm binding in /rci/show/ip/hotspot (up to 3 attempts)
    _bcm_try=1
    _bcm_chk=""
    while [ "$_bcm_try" -le 3 ]; do
        rci_get "/rci/show/ip/hotspot" "${WORK}/hotspot2.json" "${WORK}/hotspot2.code"
        _bcm_chk="$(jq -r --arg mac "$_bcm_mac" '
            (if type == "object" and (.host | type == "array") then .host
             elif type == "array" then .
             else [] end)
            | map(select(((.mac // "") | ascii_downcase) == ($mac | ascii_downcase)))
            | .[0].policy // empty
        ' "${WORK}/hotspot2.json" 2>/dev/null || true)"
        [ "$_bcm_chk" = "$POLICY_ID" ] && break
        [ "$_bcm_try" -lt 3 ] && sleep 1
        _bcm_try=$((_bcm_try + 1))
    done

    if [ "$_bcm_chk" = "$POLICY_ID" ]; then
        POLICY_MUTATED=1
        log_ok "Устройство ${_bcm_ip} (${_bcm_mac}) привязано к политике ${POLICY_NAME} (${POLICY_ID})."
        return 0
    else
        log_warn "Привязка ${_bcm_mac} к ${POLICY_ID} не подтверждена в hotspot — перетащите устройство в политику ${POLICY_NAME} в веб-интерфейсе."
        return 1
    fi
}

ensure_policy_guard() {
    POLICY_MUTATED=0

    if [ "$BUNDLE_SCOPE" = "all" ]; then
        if [ "$MODE" = "guided" ]; then
            if ! find_xkeen_policy; then
                printf 'Политика %s не найдена. Чтобы запустить прокси для ВСЕХ устройств дома, введите точно слово ALL: ' "$POLICY_NAME" >&2
                _epg_all=""
                IFS= read -r _epg_all || _epg_all=""
                [ "$_epg_all" = "ALL" ] || {
                    log_warn "Запуск без политики отменён."
                    return 20
                }
            fi
        fi
        log_ok "Охват: весь дом (all) — запуск разрешён."
        return 0
    fi

    if find_xkeen_policy; then
        _epg_has_def=0
        if [ -n "$POLICY_MARK" ] && policy_has_live_default_route "$POLICY_TABLE"; then
            _epg_has_def=1
        elif [ "$BUNDLE_SCOPE" = "device" ]; then
            # Existing xkeen policy without active WAN route: try safe repair with unambiguous global WAN
            if probe_single_global_wan >/dev/null; then
                log_info "Политика ${POLICY_NAME} (${POLICY_ID}) без маршрута — подключаю активный WAN ${WAN_IFACE_ID} (${WAN_IFACE_CLI})..."
                if apply_policy_permit_wan "$POLICY_ID" "$WAN_IFACE_ID" "$WAN_IFACE_CLI" && wait_for_policy_default_route 5; then
                    POLICY_MUTATED=1
                    _epg_has_def=1
                fi
            fi
        fi

        if [ "$_epg_has_def" -eq 1 ]; then
            log_ok "Политика ${POLICY_NAME} (${POLICY_ID}, таблица ${POLICY_TABLE}) имеет рабочий маршрут по умолчанию."
            if [ "$BUNDLE_SCOPE" = "device" ]; then
                _epg_brc=0
                bind_caller_mac_to_policy || _epg_brc=$?
                if [ "$POLICY_MUTATED" -eq 1 ]; then
                    save_ndms_config || log_warn "Не удалось сохранить конфигурацию NDMS во флеш."
                fi
                if [ "$_epg_brc" -ne 0 ]; then
                    if [ "$TWO_PHASE" -eq 1 ] || [ "$WAIT_STDIN_VERDICT" -eq 1 ]; then
                        return 20
                    fi
                fi
            fi
            return 0
        else
            log_fail "Политика ${POLICY_NAME} (${POLICY_ID}) не имеет рабочего маршрута по умолчанию (защита от потери интернета)."
            return 20
        fi
    fi

    # Policy does not exist yet
    if [ "$BUNDLE_SCOPE" = "policy" ]; then
        if [ "$MODE" = "guided" ]; then
            printf 'Создайте политику «%s» в веб-интерфейсе (Приоритеты подключений -> Политики доступа -> отметить провайдера -> перетащить 1 устройство) и нажмите Enter (или введите ALL для всех устройств): ' "$POLICY_NAME" >&2
            _epg_ans=""
            IFS= read -r _epg_ans || _epg_ans=""
            if [ "$_epg_ans" = "ALL" ]; then
                return 0
            fi
            if find_xkeen_policy && [ -n "$POLICY_MARK" ] && policy_has_live_default_route "$POLICY_TABLE"; then
                log_ok "Политика ${POLICY_NAME} (${POLICY_ID}) подтверждена."
                return 0
            fi
        fi
        return 20
    fi

    # scope=device: attempt safe auto-creation with mandatory live default-route check
    if ! probe_single_global_wan >/dev/null; then
        log_warn "Не удалось однозначно определить единственный WAN-интерфейс — создайте политику ${POLICY_NAME} вручную в веб-интерфейсе."
        if [ "$MODE" = "guided" ]; then
            printf 'Создайте политику «%s» с провайдером и 1 тестовым устройством в веб-интерфейсе и нажмите Enter (или введите ALL для всех устройств): ' "$POLICY_NAME" >&2
            _epg_ans=""
            IFS= read -r _epg_ans || _epg_ans=""
            [ "$_epg_ans" = "ALL" ] && return 0
            if find_xkeen_policy && [ -n "$POLICY_MARK" ] && policy_has_live_default_route "$POLICY_TABLE"; then
                log_ok "Политика ${POLICY_NAME} (${POLICY_ID}) подтверждена."
                return 0
            fi
        fi
        return 20
    fi

    _epg_new_id="$(pick_free_policy_id || true)"
    if [ -z "$_epg_new_id" ]; then
        log_warn "Нет свободного слота PolicyN — создайте политику ${POLICY_NAME} вручную."
        return 20
    fi

    log_info "Создание политики ${_epg_new_id} (${POLICY_NAME}) через WAN ${WAN_IFACE_ID} (${WAN_IFACE_CLI})..."
    if ! create_ndms_policy_with_wan "$_epg_new_id" "$POLICY_NAME" "$WAN_IFACE_ID" "$WAN_IFACE_CLI"; then
        remove_ndms_policy "$_epg_new_id"
        log_warn "Команды создания политики ${_epg_new_id} вернули ошибку — политика удалена, XKeen не запущен."
        return 20
    fi

    # Blackhole guard: MUST confirm live default route in policy table BEFORE binding MAC or starting XKeen!
    if ! wait_for_policy_default_route 5; then
        remove_ndms_policy "$_epg_new_id"
        log_fail "Защита от blackhole: у политики ${_epg_new_id} нет рабочего маршрута по умолчанию — политика удалена, XKeen не запущен."
        return 20
    fi

    POLICY_MUTATED=1
    log_ok "Политика ${POLICY_NAME} (${POLICY_ID}, таблица ${POLICY_TABLE}) создана и имеет живой маршрут по умолчанию."

    _epg_brc=0
    bind_caller_mac_to_policy || _epg_brc=$?

    if ! save_ndms_config; then
        log_warn "system configuration save вернул предупреждение — проверьте сохранение политики в веб-интерфейсе."
    fi
    if [ "$_epg_brc" -ne 0 ]; then
        if [ "$TWO_PHASE" -eq 1 ] || [ "$WAIT_STDIN_VERDICT" -eq 1 ]; then
            return 20
        fi
    fi
    return 0
}

# ---------------------------------------------------------------------------
# Unified Synchronous Detached Canary Watchdog
# ---------------------------------------------------------------------------
start_canary_watchdog() {
    _scw_arm="$CANARY_ARM_FILE"
    _scw_pid="$CANARY_PID_FILE"
    _scw_spid_file="${CANARY_PID_FILE}.sleep"
    _scw_opt="$AEGIS_OPT"
    _scw_tmp="$AEGIS_TMP"
    _scw_sec="$AEGIS_CANARY_SECONDS"

    (
        umask 077
        printf '%s\n' "$$" > "$_scw_arm"
        chmod 600 "$_scw_arm"
    )
    rm -f "$_scw_spid_file" 2>/dev/null || true

    (
        trap '' HUP INT TERM QUIT
        exec </dev/null >/dev/null 2>&1
        sleep "$_scw_sec" &
        _scw_spid=$!
        (
            umask 077
            printf '%s\n' "$_scw_spid" > "$_scw_spid_file"
            chmod 600 "$_scw_spid_file"
        )
        trap 'kill -9 "$_scw_spid" 2>/dev/null || true; wait "$_scw_spid" 2>/dev/null || true; rm -f "$_scw_spid_file" 2>/dev/null || true; exit 0' USR1
        if [ ! -f "$_scw_arm" ]; then
            kill -9 "$_scw_spid" 2>/dev/null || true
            wait "$_scw_spid" 2>/dev/null || true
            rm -f "$_scw_spid_file" 2>/dev/null || true
            exit 0
        fi
        wait "$_scw_spid" 2>/dev/null || true
        rm -f "$_scw_spid_file" 2>/dev/null || true
        [ -f "$_scw_arm" ] || exit 0
        rm -f "$_scw_pid" "$_scw_spid_file" 2>/dev/null || true
        _scw_rb_ok=0
        if [ -x "${_scw_opt}/bin/aegis-xkeen-rollback" ]; then
            if AEGIS_OPT="$_scw_opt" AEGIS_TMP="$_scw_tmp" AEGIS_ROLLBACK_FROM_CANARY=1 \
               "${_scw_opt}/bin/aegis-xkeen-rollback" >/dev/null 2>&1; then
                _scw_rb_ok=1
            fi
        fi
        if [ "$_scw_rb_ok" -ne 1 ]; then
            XKEEN_FOREGROUND=1 "${_scw_opt}/sbin/xkeen" -stop || "${_scw_opt}/etc/init.d/S05xkeen" stop || true
            if pidof xray >/dev/null 2>&1 || pidof mihomo >/dev/null 2>&1 || [ -s "${_scw_opt}/etc/ndm/netfilter.d/proxy.sh" ]; then
                rm -f "${_scw_tmp}/.xkeen/ready" "${_scw_opt}/etc/ndm/schedule.d/00-xkeen-hotspot-sync.sh"
                if [ -e "${_scw_opt}/etc/ndm/netfilter.d/proxy.sh" ]; then
                    : > "${_scw_opt}/etc/ndm/netfilter.d/proxy.sh"
                fi
                killall -9 xray mihomo 2>/dev/null || true
                XKEEN_FOREGROUND=1 "${_scw_opt}/sbin/xkeen" -stop || true
            fi
        fi
        rm -f "$_scw_arm" "$_scw_pid" "$_scw_spid_file"
    ) </dev/null >/dev/null 2>&1 &
    _scw_wpid=$!

    (
        umask 077
        printf '%s\n' "$_scw_wpid" > "$_scw_pid"
        chmod 600 "$_scw_pid"
    )
    CANARY_ARMED_BY_US=1
    log_ok "Предохранитель (canary) взведён на ${_scw_sec}с (PID ${_scw_wpid})."
}

save_stage1_state() {
    scrub_tree "$STATE_DIR"
    mkdir -p "$STATE_DIR"
    chmod 700 "$STATE_DIR"
    jq -n \
        --arg core "$BUNDLE_CORE" \
        --arg inbound "$BUNDLE_INBOUND" \
        --arg scope "$BUNDLE_SCOPE" \
        --arg cron "$BUNDLE_CRON" \
        --arg pubBase "$BUNDLE_PUB_BASE" \
        --arg autoUpdate "$BUNDLE_AUTO_UPDATE" \
        --arg autoStart "$BUNDLE_AUTO_START" \
        '{
            core: $core,
            inbound: $inbound,
            scope: $scope,
            cron: $cron,
            pubBase: $pubBase,
            autoUpdate: ($autoUpdate == "true"),
            autoStart: ($autoStart == "true")
        }' > "${STATE_DIR}/state.json"
    chmod 600 "${STATE_DIR}/state.json"
    if [ -f "${WORK}/bundle_files/aegis-xkeen-update.sh" ]; then
        cp -p "${WORK}/bundle_files/aegis-xkeen-update.sh" "${STATE_DIR}/aegis-xkeen-update.sh"
        chmod 700 "${STATE_DIR}/aegis-xkeen-update.sh"
    fi
}

load_stage1_state() {
    if [ -s "${STATE_DIR}/state.json" ] && command -v jq >/dev/null 2>&1; then
        _lss_core="$(jq -r '.core // "xray"' "${STATE_DIR}/state.json")"
        case "$_lss_core" in
            xray|mihomo) BUNDLE_CORE="$_lss_core" ;;
            *) BUNDLE_CORE="xray" ;;
        esac
        BUNDLE_INBOUND="$(jq -r '.inbound // "hybrid"' "${STATE_DIR}/state.json")"
        BUNDLE_SCOPE="$(jq -r '.scope // "device"' "${STATE_DIR}/state.json")"
        BUNDLE_CRON="$(jq -r '.cron // "17 4 * * *"' "${STATE_DIR}/state.json")"
        BUNDLE_AUTO_UPDATE="$(jq -r 'if .autoUpdate == false then "false" else "true" end' "${STATE_DIR}/state.json")"
        BUNDLE_AUTO_START="$(jq -r 'if .autoStart == false then "false" else "true" end' "${STATE_DIR}/state.json")"
    fi
}

# ---------------------------------------------------------------------------
# Commit (disarm canary, cron/updater, pre-reboot readiness, autostart) & Abort
# ---------------------------------------------------------------------------
install_updater_and_cron() {
    _iuc_upd="${AEGIS_OPT}/bin/aegis-xkeen-update.sh"
    mkdir -p "${AEGIS_OPT}/bin"
    if [ -f "${WORK}/bundle_files/aegis-xkeen-update.sh" ]; then
        cp -p "${WORK}/bundle_files/aegis-xkeen-update.sh" "${_iuc_upd}.tmp.$$"
        chmod 755 "${_iuc_upd}.tmp.$$"
        mv -f "${_iuc_upd}.tmp.$$" "$_iuc_upd"
    elif [ -f "${STATE_DIR}/aegis-xkeen-update.sh" ]; then
        cp -p "${STATE_DIR}/aegis-xkeen-update.sh" "${_iuc_upd}.tmp.$$"
        chmod 755 "${_iuc_upd}.tmp.$$"
        mv -f "${_iuc_upd}.tmp.$$" "$_iuc_upd"
    fi

    _iuc_cdir="${AEGIS_OPT}/var/spool/cron/crontabs"
    _iuc_cf="${_iuc_cdir}/root"
    mkdir -p "$_iuc_cdir"
    if [ -f "$_iuc_cf" ]; then
        grep -v 'aegis-xkeen-update\.sh' "$_iuc_cf" > "${_iuc_cf}.tmp.$$" 2>/dev/null || : > "${_iuc_cf}.tmp.$$"
    else
        : > "${_iuc_cf}.tmp.$$"
    fi
    printf '%s %s\n' "$BUNDLE_CRON" "$_iuc_upd" >> "${_iuc_cf}.tmp.$$"
    chmod 600 "${_iuc_cf}.tmp.$$"
    mv -f "${_iuc_cf}.tmp.$$" "$_iuc_cf"

    _iuc_lbl=".dat"
    [ "$BUNDLE_CORE" = "mihomo" ] && _iuc_lbl="rule-set"
    if [ -x "${AEGIS_OPT}/etc/init.d/S05crond" ]; then
        "${AEGIS_OPT}/etc/init.d/S05crond" start >/dev/null 2>&1 || true
        log_ok "Автообновление ${_iuc_lbl} и cron (S05crond) настроены: ${BUNDLE_CRON}."
    elif [ -x "${AEGIS_OPT}/etc/init.d/S10cron" ]; then
        "${AEGIS_OPT}/etc/init.d/S10cron" start >/dev/null 2>&1 || true
        log_ok "Автообновление ${_iuc_lbl} и cron (S10cron) настроены: ${BUNDLE_CRON}."
    else
        log_warn "Запись cron добавлена, но скрипт запуска S05crond / S10cron не найден."
    fi
}

run_pre_reboot_readiness_check() {
    _prr_autostart="${1:-0}"
    log_info "Проверка готовности к автозапуску после перезагрузки..."
    _prr_ok=1

    # 1. NDMS opkg initrc /opt/etc/init.d/rc.unslung + executable init scripts
    _prr_rc="$(ndmc_run 'show running-config' || true)"
    if printf '%s\n' "$_prr_rc" | grep -Eq 'opkg initrc .*/etc/init\.d/rc\.unslung'; then
        log_ok "NDMS opkg initrc настроен (/opt/etc/init.d/rc.unslung)."
    else
        log_warn "В running-config не найден 'opkg initrc /opt/etc/init.d/rc.unslung' — автозапуск после перезагрузки может не сработать."
        _prr_ok=0
    fi
    [ -x "${AEGIS_OPT}/etc/init.d/S05xkeen" ] || {
        log_warn "Не найден исполняемый ${AEGIS_OPT}/etc/init.d/S05xkeen."
        _prr_ok=0
    }

    # 2. xkeen.json 0600 + valid JSON + RCI HTTP 200 via curl -K
    read_existing_xkeen_token
    if [ -f "${AEGIS_OPT}/etc/xkeen/xkeen.json" ]; then
        chmod 600 "${AEGIS_OPT}/etc/xkeen/xkeen.json"
        if strip_jsonc_file "${AEGIS_OPT}/etc/xkeen/xkeen.json" 2>/dev/null | jq -e 'type == "object"' >/dev/null 2>&1; then
            rci_get "/rci/show/ip/policy" "${WORK}/prr_pol.json" "${WORK}/prr_pol.code"
            _prr_code="$(cat "${WORK}/prr_pol.code" 2>/dev/null || printf '000')"
            if [ "$_prr_code" = "200" ]; then
                log_ok "xkeen.json (0600) валиден, RCI отвечает HTTP 200."
            else
                log_warn "RCI /rci/show/ip/policy вернул HTTP ${_prr_code}."
                _prr_ok=0
            fi
        else
            log_warn "xkeen.json повреждён."
            _prr_ok=0
        fi
    fi

    # 3. Flash .ko modules present (survive reboot)
    KVER="$(get_kernel_release)"
    if find_mod_ko "xt_comment" >/dev/null 2>&1; then
        log_ok "Модуль xt_comment.ko присутствует на флеш-памяти."
    else
        log_warn "Модуль xt_comment.ko не найден в каталогах ядра (проверьте компонент Netfilter)."
        _prr_ok=0
    fi
    if [ "$BUNDLE_INBOUND" = "hybrid" ] || [ "$BUNDLE_INBOUND" = "tproxy" ]; then
        if find_mod_ko "xt_TPROXY" >/dev/null 2>&1 && find_mod_ko "xt_socket" >/dev/null 2>&1; then
            log_ok "Модули xt_TPROXY.ko и xt_socket.ko присутствуют на флеш-памяти."
        else
            log_warn "xt_TPROXY.ko или xt_socket.ko не найдены на флеш-памяти."
            _prr_ok=0
        fi
    fi

    # 4. Raise boot delays ONLY when autostart is enabled and current S05xkeen delays are < 20s / < 60s
    if [ "$_prr_autostart" -eq 1 ] && [ -x "${AEGIS_OPT}/sbin/xkeen" ]; then
        _prr_cur_di=0
        _prr_cur_d=0
        if [ -f "${AEGIS_OPT}/etc/init.d/S05xkeen" ]; then
            _prr_raw_di="$(sed -n 's/^[[:space:]]*init_delay=["'\'']*\([0-9][0-9]*\).*/\1/p' "${AEGIS_OPT}/etc/init.d/S05xkeen" 2>/dev/null | head -n 1 || true)"
            _prr_raw_d="$(sed -n 's/^[[:space:]]*start_delay=["'\'']*\([0-9][0-9]*\).*/\1/p' "${AEGIS_OPT}/etc/init.d/S05xkeen" 2>/dev/null | head -n 1 || true)"
            case "$_prr_raw_di" in *[!0-9]*|"") ;; *) _prr_cur_di="$_prr_raw_di" ;; esac
            case "$_prr_raw_d" in *[!0-9]*|"") ;; *) _prr_cur_d="$_prr_raw_d" ;; esac
        fi
        _prr_need_di=0
        _prr_need_d=0
        [ "$_prr_cur_di" -lt 20 ] && _prr_need_di=1
        [ "$_prr_cur_d" -lt 60 ] && _prr_need_d=1

        if [ "$_prr_need_di" -eq 1 ] || [ "$_prr_need_d" -eq 1 ]; then
            _prr_tune=1
            if [ "$MODE" = "guided" ]; then
                if ! ask_consent "Увеличить задержки старта S05xkeen (init_delay>=20с, start_delay>=60с) для стабильного автозапуска?"; then
                    _prr_tune=0
                fi
            fi
            if [ "$_prr_tune" -eq 1 ]; then
                if [ "$_prr_need_di" -eq 1 ]; then
                    XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -di 20 </dev/null >/dev/null 2>&1 || true
                    _prr_cur_di=20
                fi
                if [ "$_prr_need_d" -eq 1 ]; then
                    XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -d 60 </dev/null >/dev/null 2>&1 || true
                    _prr_cur_d=60
                fi
                log_ok "Задержки старта настроены: init_delay=${_prr_cur_di}s, start_delay=${_prr_cur_d}s."
            fi
        else
            log_ok "Задержки старта S05xkeen сохранены: init_delay=${_prr_cur_di}s, start_delay=${_prr_cur_d}s."
        fi
    fi

    [ "$_prr_ok" -eq 1 ] || true
}

do_commit() {
    disarm_canary
    CONFIGS_SWAPPED=0
    load_stage1_state
    if [ -n "$BUNDLE_PATH" ] && [ "$BUNDLE_PARSED" -eq 0 ]; then
        read_bundle_stream
        decode_and_validate_bundle
    fi

    if [ "$BUNDLE_AUTO_UPDATE" = "true" ]; then
        _dc_upd_lbl=".dat"
        [ "$BUNDLE_CORE" = "mihomo" ] && _dc_upd_lbl="rule-set"
        if [ "$MODE" = "guided" ]; then
            if ask_consent "Установить ежедневное автообновление списков Aegis (${_dc_upd_lbl}) через cron?"; then
                install_updater_and_cron
            else
                log_info "Автообновление ${_dc_upd_lbl} пропущено."
            fi
        else
            install_updater_and_cron
        fi
    fi

    _dc_autostart=0
    if [ "$BUNDLE_AUTO_START" = "true" ]; then
        _dc_autostart=1
        if [ "$MODE" = "guided" ]; then
            if ! ask_consent "Включить автозапуск XKeen после перезагрузки (xkeen -auto on)?"; then
                _dc_autostart=0
            fi
        fi
    fi

    if [ "$_dc_autostart" -eq 1 ]; then
        run_pre_reboot_readiness_check 1
        if [ -x "${AEGIS_OPT}/sbin/xkeen" ]; then
            XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -auto on </dev/null >/dev/null 2>&1 \
                || log_warn "Не удалось выполнить xkeen -auto on."
            log_ok "Автозапуск включён (xkeen -auto on)."
        fi
    else
        log_info "Автозапуск XKeen после перезагрузки не включался."
    fi

    scrub_tree "$STATE_DIR"
    log_ok "Установка Aegis XKeen подтверждена; предохранитель снят."
    if [ "$_dc_autostart" -eq 1 ]; then
        printf 'ВАЖНО: автозапуск после перезагрузки НЕ ПОДТВЕРЖДЁН ДО РЕАЛЬНОЙ ПЕРЕЗАГРУЗКИ — перезагрузите роутер 1 раз, подождите ~95 сек и проверьте: xkeen -status && ls %s/.xkeen/ready\n' "$AEGIS_TMP" >&2
    fi
}

do_abort() {
    disarm_canary
    CONFIGS_SWAPPED=0
    scrub_tree "$STATE_DIR"
    if [ -x "${AEGIS_OPT}/bin/aegis-xkeen-rollback" ]; then
        "${AEGIS_OPT}/bin/aegis-xkeen-rollback"
    else
        stop_xkeen_sync
        log_warn "XKeen остановлен (резервная копия ещё не создавалась)."
    fi
}

print_stage1_readiness_checklist() {
    printf '\n=== Итоговый чек-лист готовности роутера ===\n' >&2
    printf '  [✓] Прошивка NDMS и локальный API роутера (RCI) ...... OK\n' >&2
    printf '  [✓] Компоненты (OPKG, Netfilter, IPv6) ............... OK\n' >&2
    printf '  [✓] Память и накопитель (/opt, /tmp, ОЗУ) ............ OK\n' >&2
    printf '  [✓] Зависимости Entware и сетевые порты .............. OK\n' >&2
    printf '  [✓] Доступ к интернету и пакет Aegis (SHA-256) ....... OK\n' >&2
    printf '  [✓] Проверка конфига ядра и связь с VPN-ключом ....... OK\n' >&2
    log_info "Все галочки [✓] закрыты — начинаю применение конфигурации и запуск XKeen..."
}

# ---------------------------------------------------------------------------
# Stage 1 Pipeline
# ---------------------------------------------------------------------------
run_stage1() {
    # Record pre-run install state BEFORE install_xkeen_and_core_if_needed mutates /opt
    PRERUN_WAS_INSTALLED="false"
    [ -x "${AEGIS_OPT}/sbin/xkeen" ] && PRERUN_WAS_INSTALLED="true"
    PRERUN_PREV_CORE="$(detect_s05_core)"
    PRERUN_HAD_XKEEN_JSON="false"
    if [ -f "${AEGIS_OPT}/etc/xkeen/xkeen.json" ]; then
        PRERUN_HAD_XKEEN_JSON="true"
        cp -p "${AEGIS_OPT}/etc/xkeen/xkeen.json" "${WORK}/prerun_xkeen.json"
        chmod 600 "${WORK}/prerun_xkeen.json"
    fi
    PRERUN_HAD_MIHOMO_CFG="false"
    if [ -f "${AEGIS_OPT}/etc/mihomo/config.yaml" ]; then
        PRERUN_HAD_MIHOMO_CFG="true"
        cp -p "${AEGIS_OPT}/etc/mihomo/config.yaml" "${WORK}/prerun_mihomo_config.yaml"
        chmod 600 "${WORK}/prerun_mihomo_config.yaml"
    fi
    PRERUN_HAD_XRAY_CFGS="false"
    if [ -d "${AEGIS_OPT}/etc/xray/configs" ]; then
        mkdir -p "${WORK}/prerun_xray_configs"
        chmod 700 "${WORK}/prerun_xray_configs"
        for _pxc in "${AEGIS_OPT}/etc/xray/configs/"*; do
            [ -e "$_pxc" ] || continue
            [ -f "$_pxc" ] || continue
            cp -p "$_pxc" "${WORK}/prerun_xray_configs/"
            PRERUN_HAD_XRAY_CFGS="true"
        done
    fi
    PRERUN_SNAPSHOT_TAKEN=1

    _rs_have_bundle_tools=0
    if command -v jq >/dev/null 2>&1 && command -v base64 >/dev/null 2>&1 \
       && { command -v sha256sum >/dev/null 2>&1 || command -v shasum >/dev/null 2>&1; }; then
        _rs_have_bundle_tools=1
    fi

    # Read bundle stream now if available (read-only)
    if [ -n "$BUNDLE_PATH" ] || [ "$MODE" = "guided" ] || [ "$WAIT_STDIN_VERDICT" -eq 1 ]; then
        read_bundle_stream
    else
        die "Не указан пакет конфигурации (--bundle <путь>)."
    fi

    # Run read-only preflight 1..6 BEFORE any mutation
    preflight_checks_1_to_6

    # If decode tools already exist, verify SHA-256 & decode BEFORE any opkg/write
    if [ "$_rs_have_bundle_tools" -eq 1 ]; then
        if [ "$PREFLIGHT_FAILS" -gt 0 ]; then
            die "[✗] Предпроверка не пройдена (${PREFLIGHT_FAILS} ошибок) — изменения на роутере не вносились."
        fi
        decode_and_validate_bundle
        preflight_checks_7_to_9
        if [ "$PREFLIGHT_FAILS" -gt 0 ]; then
            die "[✗] Предпроверка не пройдена (${PREFLIGHT_FAILS} ошибок) — изменения на роутере не вносились."
        fi
        if [ "$MODE" = "guided" ]; then
            ask_consent "Установить недостающие пакеты/XKeen (при необходимости) и продолжить?" \
                || die "Отменено пользователем — изменения не вносились."
        fi
        install_missing_opkg_pkgs
    else
        # Fresh Entware lacking jq/base64/sha256sum: check xt_comment & ports before opkg
        preflight_checks_7_to_9
        if [ "$PREFLIGHT_FAILS" -gt 0 ]; then
            die "[✗] Предпроверка не пройдена (${PREFLIGHT_FAILS} ошибок) — изменения на роутере не вносились."
        fi
        if [ "$MODE" = "guided" ]; then
            ask_consent "Установить пакеты Entware (${MISSING_OPKG_PKGS}) и XKeen?" \
                || die "Отменено пользователем — изменения не вносились."
        fi
        install_missing_opkg_pkgs
        decode_and_validate_bundle
        # Re-run mode-specific checks 7..8 now that bundle inbound mode is known (quiet OKs to avoid duplicates)
        preflight_checks_7_to_9 quiet
        if [ "$PREFLIGHT_FAILS" -gt 0 ]; then
            die "[✗] Предпроверка режима ${BUNDLE_INBOUND} не пройдена."
        fi
    fi

    # Install XKeen + stable target core (xray or mihomo+yq) if absent (fail-closed)
    install_xkeen_and_core_if_needed

    # Staged config dry-run + isolated loopback SOCKS5 key probe (before touching live router configs)
    PROBE_WAN_IP=""
    if [ "$BUNDLE_CORE" = "mihomo" ]; then
        stage_mihomo_and_configs
        probe_mihomo_key_loopback
    else
        stage_dat_and_configs
        probe_vless_key_loopback
    fi
    # Measure router's direct WAN IPv4 (unaffected by LAN Policy0/XKeen) so dual-stack/rotating VPS re-runs verify cleanly
    if curl --noproxy '*' -4 -fsSL --connect-timeout 3 --max-time 5 https://ipv4.icanhazip.com \
        > "${WORK}/wan_ip.out" 2>/dev/null && [ -s "${WORK}/wan_ip.out" ]; then
        PROBE_WAN_IP="$(extract_ipv4_from_probe "${WORK}/wan_ip.out")"
    fi

    # Optional geoipset disable via xkeen -dgips (NEVER -dgi!)
    if [ "$HAS_GEOIPSET" -eq 1 ]; then
        _rs_dg=1
        if [ "$MODE" = "guided" ]; then
            if ! ask_consent "Отключить конфликтующий geoipset командой xkeen -dgips?"; then
                _rs_dg=0
            fi
        fi
        if [ "$_rs_dg" -eq 1 ]; then
            XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -dgips </dev/null >/dev/null 2>&1 \
                || log_warn "xkeen -dgips завершился с предупреждением."
            log_ok "geoipset отключён (xkeen -dgips)."
        fi
    fi

    if [ "$MODE" = "guided" ]; then
        ask_consent "Создать бэкап, применить конфиги Aegis (${BUNDLE_CORE}) и запустить XKeen с предохранителем ${AEGIS_CANARY_SECONDS}с?" \
            || die "Отменено пользователем — конфиги роутера не изменены."
    fi

    print_stage1_readiness_checklist

    # Atomic backup + install rollback & diag helpers + merge xkeen.json + swap + live test
    create_atomic_backup
    install_rollback_helper
    install_diag_helper
    merge_xkeen_json
    CONFIGS_SWAPPED=1
    CONFIGS_EVER_SWAPPED=1
    if [ "$BUNDLE_CORE" = "mihomo" ]; then
        swap_mihomo_and_mtest
    else
        swap_dat_and_configs_and_xtest
    fi

    # Blackhole-guarded Policy-First engine
    _rs_prc=0
    ensure_policy_guard || _rs_prc=$?
    if [ "$_rs_prc" -eq 20 ]; then
        CONFIGS_SWAPPED=0
        if [ "$BACKUP_WAS_RUNNING" = "true" ] && [ -x "${AEGIS_OPT}/bin/aegis-xkeen-rollback" ]; then
            log_warn "Политика «${POLICY_NAME}» не подтверждена; XKeen уже был запущен — восстанавливаю прежнее рабочее состояние."
            "${AEGIS_OPT}/bin/aegis-xkeen-rollback" || true
        fi
        log_warn "Создайте политику «${POLICY_NAME}» с провайдером и тестовым устройством в веб-интерфейсе, затем повторите команду установки Aegis (она включит автообновление и автозапуск)."
        printf '__AEGIS_POLICY_MANUAL__\n'
        return 20
    elif [ "$_rs_prc" -ne 0 ]; then
        die "Ошибка настройки политики доступа (код ${_rs_prc})."
    fi

    # Persist stage-1 state for --commit
    save_stage1_state

    # Arm detached canary watchdog BEFORE stopping/starting XKeen
    start_canary_watchdog

    # Ensure already-running xray/proxy.sh are stopped so xkeen -start reloads fresh configs & firewall rules
    stop_xkeen_sync

    # Start XKeen with SIGHUP ignored (nohup + trap '' HUP) so closing an ssh -t PTY never kills xray/mihomo
    if ! (
        trap '' HUP
        if command -v nohup >/dev/null 2>&1; then
            nohup env XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -start </dev/null >/dev/null 2>&1
        else
            XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -start </dev/null >/dev/null 2>&1
        fi
    ); then
        log_fail "Не удалось запустить XKeen — выполняю немедленный откат!"
        do_abort
        exit 1
    fi
    log_ok "XKeen запущен под защитой предохранителя (${AEGIS_CANARY_SECONDS}с)."
    return 0
}

# ---------------------------------------------------------------------------
# PC-side OPKG/Entware bootstrap (--pc-bootstrap-opkg)
# Strictly POSIX /bin/sh + standard macOS/Linux tools (NEVER invokes python3/jq).
# ---------------------------------------------------------------------------
pc_md5_stdin() {
    if command -v md5sum >/dev/null 2>&1; then
        md5sum | awk '{print tolower($1)}'
    elif command -v md5 >/dev/null 2>&1; then
        md5 -q | awk '{print tolower($1)}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -md5 | awk '{print tolower($NF)}'
    else
        return 1
    fi
}

pc_sha256_stdin() {
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum | awk '{print tolower($1)}'
    elif command -v shasum >/dev/null 2>&1; then
        shasum -a 256 | awk '{print tolower($1)}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 | awk '{print tolower($NF)}'
    else
        return 1
    fi
}

pc_json_escape() {
    printf '%s\n' "$1" | sed 's/\\/\\\\/g; s/"/\\"/g' | tr -d '\r\n'
}

# Pure POSIX awk iterative JSON flattener: prints "<path>\t<value>" lines.
# Handles minified/pretty JSON, nested objects/arrays, escapes, large ints, empty containers.
pc_json_flatten() {
    awk '
    { buf = buf $0 "\n" }
    END {
        n = length(buf)
        pos = 1
        depth = 0
        while (pos <= n) {
            c = substr(buf, pos, 1)
            if (c == " " || c == "\t" || c == "\r" || c == "\n") {
                pos++
                continue
            }
            if (c == "{") {
                if (depth == 0) {
                    cpath = ""
                } else if (stype[depth] == "O") {
                    cpath = spath[depth] "/" skey[depth]
                    scount[depth]++
                    sexpect[depth] = "M"
                } else {
                    cpath = spath[depth] "/" sidx[depth]
                    sidx[depth]++
                    scount[depth]++
                    sexpect[depth] = "M"
                }
                depth++
                stype[depth] = "O"
                spath[depth] = cpath
                sexpect[depth] = "K"
                scount[depth] = 0
                pos++
                continue
            }
            if (c == "[") {
                if (depth == 0) {
                    cpath = ""
                } else if (stype[depth] == "O") {
                    cpath = spath[depth] "/" skey[depth]
                    scount[depth]++
                    sexpect[depth] = "M"
                } else {
                    cpath = spath[depth] "/" sidx[depth]
                    sidx[depth]++
                    scount[depth]++
                    sexpect[depth] = "M"
                }
                depth++
                stype[depth] = "A"
                spath[depth] = cpath
                sidx[depth] = 0
                sexpect[depth] = "V"
                scount[depth] = 0
                pos++
                continue
            }
            if (c == "}" || c == "]") {
                if (depth > 0) {
                    if (scount[depth] == 0 && spath[depth] != "") {
                        printf "%s\t%s\n", spath[depth], (c == "}" ? "{}" : "[]")
                    }
                    depth--
                }
                pos++
                continue
            }
            if (c == ":") {
                if (depth > 0 && stype[depth] == "O" && sexpect[depth] == "C") {
                    sexpect[depth] = "V"
                }
                pos++
                continue
            }
            if (c == ",") {
                if (depth > 0 && sexpect[depth] == "M") {
                    sexpect[depth] = (stype[depth] == "O" ? "K" : "V")
                }
                pos++
                continue
            }
            if (c == "\"") {
                pos++
                val = ""
                while (pos <= n) {
                    ch = substr(buf, pos, 1)
                    if (ch == "\"") {
                        pos++
                        break
                    }
                    if (ch == "\\") {
                        pos++
                        if (pos > n) break
                        ec = substr(buf, pos, 1)
                        if (ec == "\"" || ec == "\\" || ec == "/") {
                            val = val ec
                        } else if (ec == "n" || ec == "t" || ec == "f") {
                            val = val " "
                        } else if (ec == "r" || ec == "b") {
                            # drop CR/BS
                        } else if (ec == "u") {
                            val = val "\\u" substr(buf, pos + 1, 4)
                            pos += 4
                        } else {
                            val = val ec
                        }
                        pos++
                    } else {
                        if (ch == "\t" || ch == "\n" || ch == "\r") {
                            val = val " "
                        } else {
                            val = val ch
                        }
                        pos++
                    }
                }
                if (depth > 0 && stype[depth] == "O" && sexpect[depth] == "K") {
                    gsub(/[\t\/]/, "_", val)
                    skey[depth] = val
                    sexpect[depth] = "C"
                } else {
                    if (depth == 0) {
                        vpath = "/"
                    } else if (stype[depth] == "O") {
                        vpath = spath[depth] "/" skey[depth]
                        scount[depth]++
                        sexpect[depth] = "M"
                    } else {
                        vpath = spath[depth] "/" sidx[depth]
                        sidx[depth]++
                        scount[depth]++
                        sexpect[depth] = "M"
                    }
                    printf "%s\t%s\n", vpath, val
                }
                continue
            }
            # Bare scalar (number, true, false, null)
            start = pos
            while (pos <= n) {
                ch = substr(buf, pos, 1)
                if (ch == " " || ch == "\t" || ch == "\r" || ch == "\n" || ch == "," || ch == "}" || ch == "]") {
                    break
                }
                pos++
            }
            val = substr(buf, start, pos - start)
            if (depth == 0) {
                vpath = "/"
            } else if (stype[depth] == "O") {
                vpath = spath[depth] "/" skey[depth]
                scount[depth]++
                sexpect[depth] = "M"
            } else {
                vpath = spath[depth] "/" sidx[depth]
                sidx[depth]++
                scount[depth]++
                sexpect[depth] = "M"
            }
            printf "%s\t%s\n", vpath, val
        }
    }
    ' "$1"
}

pc_json_get() {
    _pjg_flat="$1"
    _pjg_key="$2"
    awk -F '\t' -v k="$_pjg_key" '$1 == k { print $2; exit }' "$_pjg_flat"
}

pc_rci_ls_has_entry() {
    _plh_json="$1"
    _plh_name="$2"
    [ -s "$_plh_json" ] || return 1
    pc_json_flatten "$_plh_json" | awk -F '\t' -v target="$_plh_name" '
        BEGIN { found = 0; pat = "/entry/" target }
        {
            p = $1
            v = $2
            idx = index(p, pat)
            if (idx > 0) {
                after = substr(p, idx + length(pat), 1)
                if (after == "" || after == "/") {
                    found = 1
                    exit
                }
            }
            # Also support array-style entry list (e.g. .../entry/0 -> target)
            if (p ~ /\/entry\/[0-9]+$/ && v == target) {
                found = 1
                exit
            }
        }
        END { exit (found ? 0 : 1) }
    '
}

pc_url_host() {
    case "$1" in
        \[*\]) printf '%s' "$1" ;;
        *:*)   printf '[%s]' "$1" ;;
        *)     printf '%s' "$1" ;;
    esac
}

pc_has_ctrl_chars() {
    [ "$(printf '%s' "$1" | LC_ALL=C tr -cd '\001-\037\177' | wc -c | tr -d '[:space:]')" != "0" ]
}

pc_normalize_host() {
    _pnh="$1"
    case "$_pnh" in
        \[*\])
            _pnh="${_pnh#\[}"
            _pnh="${_pnh%\]}"
            ;;
    esac
    case "$_pnh" in
        ""|-*|*[[:space:]]*|*\[*|*\]*) return 1 ;;
    esac
    if pc_has_ctrl_chars "$_pnh"; then
        return 1
    fi
    printf '%s' "$_pnh"
}

pc_normalize_port() {
    _pnp="$1"
    case "$_pnp" in
        *[!0-9]*|"") return 1 ;;
    esac
    _pnp="$(printf '%s' "$_pnp" | LC_ALL=C awk '{ sub(/^0+/, ""); print ($0 == "" ? "0" : $0) }')"
    if [ "${#_pnp}" -gt 5 ] || [ "$_pnp" -lt 1 ] || [ "$_pnp" -gt 65535 ]; then
        return 1
    fi
    printf '%s' "$_pnp"
}

pc_validate_known_hosts_file() {
    _vkh="$1"
    case "$_vkh" in
        *\"*) return 1 ;;
    esac
    if pc_has_ctrl_chars "$_vkh"; then
        return 1
    fi
    return 0
}

pc_effective_home() {
    if [ -n "${HOME:-}" ]; then
        printf '%s' "$HOME"
        return 0
    fi
    _peh_uid="$(id -u 2>/dev/null || true)"
    _peh_dir=""
    if [ -n "$_peh_uid" ]; then
        if command -v getent >/dev/null 2>&1; then
            _peh_dir="$(getent passwd "$_peh_uid" 2>/dev/null | awk -F: 'NR==1 { print $6 }')"
        fi
        if [ -z "$_peh_dir" ] && [ -r /etc/passwd ]; then
            _peh_dir="$(awk -F: -v uid="$_peh_uid" '$3 == uid { print $6; exit }' /etc/passwd 2>/dev/null || true)"
        fi
        if [ -z "$_peh_dir" ] && command -v dscacheutil >/dev/null 2>&1; then
            _peh_dir="$(dscacheutil -q user -a uid "$_peh_uid" 2>/dev/null | awk '/^dir:[[:space:]]*/ { sub(/^dir:[[:space:]]*/, ""); print; exit }')"
        fi
    fi
    printf '%s' "$_peh_dir"
}

pc_effective_home_dir() {
    _phd="$(pc_effective_home)"
    while [ -n "$_phd" ] && [ "${_phd%/}" != "$_phd" ]; do
        _phd="${_phd%/}"
    done
    printf '%s' "$_phd"
}

pc_ensure_ssh_dir() {
    if [ -n "${AEGIS_KNOWN_HOSTS_FILE:-}" ]; then
        pc_validate_known_hosts_file "$AEGIS_KNOWN_HOSTS_FILE" || return 1
        _esd_parent="$(dirname -- "$AEGIS_KNOWN_HOSTS_FILE" 2>/dev/null || true)"
        if [ -n "$_esd_parent" ] && [ ! -d "$_esd_parent" ]; then
            mkdir -p -- "$_esd_parent" 2>/dev/null || true
        fi
        return 0
    fi
    _esd_home="$(pc_effective_home_dir)"
    if [ -n "$_esd_home" ]; then
        _esd_ssh_dir="${_esd_home}/.ssh"
        if [ ! -d "$_esd_ssh_dir" ]; then
            mkdir -p -- "$_esd_ssh_dir" 2>/dev/null || true
            chmod 700 -- "$_esd_ssh_dir" 2>/dev/null || true
        fi
    fi
    return 0
}

pc_ssh_is_dropbear() {
    _psd_v="$(ssh -V 2>&1 || true)"
    case "$_psd_v" in
        *OpenSSH*|*"REMOTE HOST IDENTIFICATION"*) return 1 ;;
        *[Dd]ropbear*|*dbclient*) return 0 ;;
    esac
    return 1
}

pc_clear_known_host_file() {
    _ckf_file="$1"
    _ckf_h="$2"
    _ckf_p="$3"
    [ -n "$_ckf_file" ] && [ -f "$_ckf_file" ] || return 0
    if [ "$_ckf_p" = "22" ]; then
        ssh-keygen -f "$_ckf_file" -R "$_ckf_h" >/dev/null 2>&1 || true
        ssh-keygen -f "$_ckf_file" -R "[${_ckf_h}]:22" >/dev/null 2>&1 || true
    else
        ssh-keygen -f "$_ckf_file" -R "[${_ckf_h}]:${_ckf_p}" >/dev/null 2>&1 || true
        if pc_ssh_is_dropbear || printf '%s\n' "${PC_SSH_LAST_OUT:-}" | LC_ALL=C grep -Eiq 'host key mismatch for'; then
            ssh-keygen -f "$_ckf_file" -R "$_ckf_h" >/dev/null 2>&1 || true
        fi
    fi
}

pc_clear_known_host() {
    _ckh_h="$(pc_normalize_host "${1:-}")" || return 0
    _ckh_p="$(pc_normalize_port "${2:-}")" || return 0
    _ckh_extra="${3:-}"
    command -v ssh-keygen >/dev/null 2>&1 || return 0

    if [ -n "${AEGIS_KNOWN_HOSTS_FILE:-}" ]; then
        pc_validate_known_hosts_file "$AEGIS_KNOWN_HOSTS_FILE" || return 1
        pc_clear_known_host_file "$AEGIS_KNOWN_HOSTS_FILE" "$_ckh_h" "$_ckh_p"
        return 0
    fi

    # Clear OpenSSH default (getpwuid()->pw_dir/.ssh/known_hosts) even if $HOME differs
    if [ "$_ckh_p" = "22" ]; then
        ssh-keygen -R "$_ckh_h" >/dev/null 2>&1 || true
        ssh-keygen -R "[${_ckh_h}]:22" >/dev/null 2>&1 || true
    else
        ssh-keygen -R "[${_ckh_h}]:${_ckh_p}" >/dev/null 2>&1 || true
        if pc_ssh_is_dropbear || printf '%s\n' "${PC_SSH_LAST_OUT:-}" | LC_ALL=C grep -Eiq 'host key mismatch for'; then
            ssh-keygen -R "$_ckh_h" >/dev/null 2>&1 || true
        fi
    fi

    _ckh_home="$(pc_effective_home_dir)"
    if [ -n "$_ckh_home" ]; then
        pc_clear_known_host_file "${_ckh_home}/.ssh/known_hosts" "$_ckh_h" "$_ckh_p"
    fi

    if [ -n "$_ckh_extra" ] && [ -n "$_ckh_home" ]; then
        if ! pc_has_ctrl_chars "$_ckh_extra"; then
            case "$_ckh_extra" in
                */) ;;
                *)
                    _ckh_dir="$(dirname -- "$_ckh_extra" 2>/dev/null || true)"
                    _ckh_base="$(basename -- "$_ckh_extra" 2>/dev/null || true)"
                    case "$_ckh_base" in
                        ""|.|..|*/*) ;;
                        *)
                            _ckh_real_home="$(cd -- "$_ckh_home" 2>/dev/null && pwd -P || true)"
                            while [ -n "$_ckh_real_home" ] && [ "${_ckh_real_home%/}" != "$_ckh_real_home" ]; do
                                _ckh_real_home="${_ckh_real_home%/}"
                            done
                            _ckh_real_dir="$(cd -- "$_ckh_dir" 2>/dev/null && pwd -P || true)"
                            if [ -n "$_ckh_real_home" ] && [ -n "$_ckh_real_dir" ]; then
                                _ckh_cand="${_ckh_real_dir%/}/${_ckh_base}"
                                if [ -f "$_ckh_cand" ] && [ ! -L "$_ckh_cand" ] \
                                   && [ "$_ckh_cand" != "${_ckh_real_home}/.ssh/known_hosts" ] \
                                   && _CKH_CAND="$_ckh_cand" _CKH_HOME="$_ckh_real_home" LC_ALL=C awk 'BEGIN { exit (index(ENVIRON["_CKH_CAND"], ENVIRON["_CKH_HOME"] "/") == 1 ? 0 : 1) }'; then
                                    pc_clear_known_host_file "$_ckh_cand" "$_ckh_h" "$_ckh_p"
                                fi
                            fi
                            ;;
                    esac
                    ;;
            esac
        fi
    fi
}

pc_known_host_in_file() {
    _khf_file="$1"
    _khf_h="$2"
    _khf_p="$3"
    [ -n "$_khf_file" ] && [ -f "$_khf_file" ] || return 1
    if [ "$_khf_p" = "22" ]; then
        ssh-keygen -f "$_khf_file" -F "$_khf_h" >/dev/null 2>&1 && return 0
        ssh-keygen -f "$_khf_file" -F "[${_khf_h}]:22" >/dev/null 2>&1 && return 0
    else
        ssh-keygen -f "$_khf_file" -F "[${_khf_h}]:${_khf_p}" >/dev/null 2>&1 && return 0
    fi
    return 1
}

pc_known_host_present() {
    _khp_h="$1"
    _khp_p="$2"
    command -v ssh-keygen >/dev/null 2>&1 || return 0
    if [ -n "${AEGIS_KNOWN_HOSTS_FILE:-}" ]; then
        pc_known_host_in_file "$AEGIS_KNOWN_HOSTS_FILE" "$_khp_h" "$_khp_p"
        return $?
    fi
    if [ "$_khp_p" = "22" ]; then
        ssh-keygen -F "$_khp_h" >/dev/null 2>&1 && return 0
        ssh-keygen -F "[${_khp_h}]:22" >/dev/null 2>&1 && return 0
    else
        ssh-keygen -F "[${_khp_h}]:${_khp_p}" >/dev/null 2>&1 && return 0
    fi
    _khp_home="$(pc_effective_home_dir)"
    if [ -n "$_khp_home" ]; then
        pc_known_host_in_file "${_khp_home}/.ssh/known_hosts" "$_khp_h" "$_khp_p" && return 0
        pc_known_host_in_file "${_khp_home}/.ssh/known_hosts2" "$_khp_h" "$_khp_p" && return 0
    fi
    return 1
}

pc_ssh_probe_exec() {
    _ppe_h="$1"
    _ppe_p="$2"
    _ppe_kh_opt="$3"
    _ppe_hk_opt="$4"
    set -- -p "$_ppe_p"
    if [ -n "$_ppe_kh_opt" ]; then
        set -- "$@" -o "$_ppe_kh_opt"
    fi
    set -- "$@" -o BatchMode=yes -o ConnectTimeout=3 -o NumberOfPasswordPrompts=0
    if [ -n "$_ppe_hk_opt" ]; then
        set -- "$@" -o "$_ppe_hk_opt"
    fi
    ssh "$@" "root@${_ppe_h}" true </dev/null 2>&1
}

pc_ssh_port_open() {
    _pso_h="$(pc_normalize_host "${1:-}")" || return 1
    _pso_p="$(pc_normalize_port "${2:-}")" || return 1
    PC_SSH_HOSTKEY_CHANGED=0
    PC_SSH_LAST_OUT=""
    pc_ensure_ssh_dir || return 1

    _pso_kh_opt=""
    if [ -n "${AEGIS_KNOWN_HOSTS_FILE:-}" ]; then
        case "$AEGIS_KNOWN_HOSTS_FILE" in
            *[[:space:]]*)
                _pso_kh_opt="UserKnownHostsFile=\"${AEGIS_KNOWN_HOSTS_FILE}\""
                ;;
            *)
                _pso_kh_opt="UserKnownHostsFile=${AEGIS_KNOWN_HOSTS_FILE}"
                ;;
        esac
    fi

    _pso_rc=0
    _pso_out="$(pc_ssh_probe_exec "$_pso_h" "$_pso_p" "$_pso_kh_opt" "StrictHostKeyChecking=accept-new")" || _pso_rc=$?
    PC_SSH_LAST_OUT="$_pso_out"

    if [ "$_pso_rc" -ne 0 ] && printf '%s\n' "$_pso_out" | LC_ALL=C grep -Eiq 'bad configuration option|unsupported option'; then
        _pso_rc=0
        if pc_known_host_present "$_pso_h" "$_pso_p"; then
            _pso_out="$(pc_ssh_probe_exec "$_pso_h" "$_pso_p" "$_pso_kh_opt" "StrictHostKeyChecking=yes")" || _pso_rc=$?
        else
            _pso_out="$(pc_ssh_probe_exec "$_pso_h" "$_pso_p" "$_pso_kh_opt" "StrictHostKeyChecking=no")" || _pso_rc=$?
        fi
        PC_SSH_LAST_OUT="$_pso_out"
    fi

    if [ "$_pso_rc" -ne 0 ] && printf '%s\n' "$_pso_out" | LC_ALL=C grep -Eiq 'connection refused|timed out|no route to host|network is unreachable|connection reset|kex_exchange_identification|could not resolve|error resolving|connection failed|error connecting'; then
        return 1
    fi
    if printf '%s\n' "$_pso_out" | LC_ALL=C grep -Eiq 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key for .* has changed|host key mismatch for'; then
        PC_SSH_HOSTKEY_CHANGED=1
    fi
    return 0
}

pc_extract_offending_file() {
    printf '%s\n' "$1" | LC_ALL=C awk '
        /Offending[[:space:]]+.*[[:space:]]+in[[:space:]]+.*:[0-9]+[[:space:]\r]*$/ {
            if (sub(/^.*Offending[[:space:]]+([^[:space:]]+[[:space:]]+)?key([[:space:]]+for[[:space:]]+[^[:space:]]+)?[[:space:]]+in[[:space:]]+/, "", $0) == 0) {
                sub(/^.*Offending[[:space:]]+.*[[:space:]]+in[[:space:]]+/, "", $0)
            }
            sub(/:[0-9]+[[:space:]\r]*$/, "", $0)
            print $0
            exit
        }
    '
}

pc_resolve_changed_known_host() {
    _rck_h="$1"
    _rck_p="$2"
    _rck_out="$3"
    _rck_clean="$(pc_normalize_host "$_rck_h")" || die "Некорректный адрес роутера: ${_rck_h}"
    _rck_p="$(pc_normalize_port "$_rck_p")" || die "Некорректный порт роутера: ${_rck_p}"
    if [ "$_rck_p" = "22" ]; then
        _rck_lbl="$_rck_clean"
    else
        _rck_lbl="[${_rck_clean}]:${_rck_p}"
    fi
    _rck_fp="$(printf '%s\n' "$_rck_out" | LC_ALL=C awk '
        match($0, /SHA256:[^[:space:]\r]+/) {
            fp = substr($0, RSTART, RLENGTH)
            sub(/\.+$/, "", fp)
            print fp
            exit
        }
    ')"
    _rck_off="$(pc_extract_offending_file "$_rck_out")"
    log_warn "SSH-ключ роутера ${_rck_lbl} изменился (обычно после переустановки OPKG/Entware)."
    [ -n "$_rck_fp" ] && log_info "Новый отпечаток: ${_rck_fp}"

    _rck_ok=0
    case "${AEGIS_ACCEPT_CHANGED_HOSTKEY:-}" in
        1)
            _rck_ok=1
            ;;
        0)
            _rck_ok=0
            ;;
        *)
            _rck_ans=""
            _rck_read_rc=0
            if [ -t 0 ] && can_rw_tty; then
                printf 'Обновить запись %s в known_hosts и продолжить? [Y/n]: ' "$_rck_lbl" >/dev/tty
                IFS= read -r _rck_ans </dev/tty || _rck_read_rc=$?
            else
                printf 'Обновить запись %s в known_hosts и продолжить? [Y/n]: ' "$_rck_lbl" >&2
                IFS= read -r _rck_ans || _rck_read_rc=$?
            fi
            _rck_ans="$(printf '%s' "$_rck_ans" | LC_ALL=C awk '{ gsub(/^[[:space:]\r]+|[[:space:]\r]+$/, ""); print }')"
            if [ "$_rck_read_rc" -eq 0 ]; then
                case "$_rck_ans" in
                    ""|y|Y|[Yy][Ee][Ss]|д|Д|да|ДА|Да|дА) _rck_ok=1 ;;
                esac
            else
                case "$_rck_ans" in
                    y|Y|[Yy][Ee][Ss]|д|Д|да|ДА|Да|дА) _rck_ok=1 ;;
                esac
            fi
            ;;
    esac

    if [ "$_rck_ok" -ne 1 ]; then
        die "Обновление SSH-ключа отклонено. Для ручного сброса выполните: ssh-keygen -R '${_rck_lbl}'"
    fi

    pc_clear_known_host "$_rck_clean" "$_rck_p" "$_rck_off"
    _rck_probe_rc=0
    pc_ssh_port_open "$_rck_clean" "$_rck_p" || _rck_probe_rc=$?
    if [ "$_rck_probe_rc" -eq 0 ] && [ "$PC_SSH_HOSTKEY_CHANGED" -eq 1 ] && [ -z "${AEGIS_KNOWN_HOSTS_FILE:-}" ]; then
        _rck_off2="$(pc_extract_offending_file "$PC_SSH_LAST_OUT")"
        if [ -n "$_rck_off2" ] && [ "$_rck_off2" != "$_rck_off" ]; then
            pc_clear_known_host "$_rck_clean" "$_rck_p" "$_rck_off2"
            _rck_probe_rc=0
            pc_ssh_port_open "$_rck_clean" "$_rck_p" || _rck_probe_rc=$?
        fi
    fi
    if [ "$_rck_probe_rc" -ne 0 ] || [ "$PC_SSH_HOSTKEY_CHANGED" -eq 1 ]; then
        die "Не удалось обновить запись ${_rck_lbl} в known_hosts. Выполните вручную: ssh-keygen -R '${_rck_lbl}'"
    fi
    log_ok "SSH-ключ роутера ${_rck_lbl} обновлён в known_hosts."
}

pc_extract_hdr() {
    _peh_file="$1"
    _peh_name="$(to_lower "$2"):"
    tr -d '\r' < "$_peh_file" | awk -v hdr="$_peh_name" '
        {
            low = tolower($0)
            if (index(low, hdr) == 1) {
                val = substr($0, length(hdr) + 1)
                sub(/^[[:space:]]+/, "", val)
                sub(/[[:space:]]+$/, "", val)
                res = val
            }
        }
        END { printf "%s", res }
    '
}

pc_probe_ndm_base() {
    _pnb_base="$1"
    _pnb_tls="$2"
    _pnb_hdr="${PC_BOOT_TMP}/probe.hdr"
    : > "$_pnb_hdr"
    chmod 600 "$_pnb_hdr"
    curl --noproxy '*' -sS ${_pnb_tls:+"$_pnb_tls"} \
        --connect-timeout 3 --max-time 6 \
        -D "$_pnb_hdr" -o /dev/null \
        "${_pnb_base}/auth" 2>/dev/null || true
    [ -n "$(pc_extract_hdr "$_pnb_hdr" "X-NDM-Challenge")" ]
}

pc_ndm_try_discover_host() {
    _pndh_host="$1"
    _pndh_override="${2:-}"
    if [ -n "$_pndh_override" ]; then
        _pndh_b="${_pndh_override%/}"
        case "$_pndh_b" in
            https://*) _pndh_t="-k" ;;
            *)         _pndh_t="" ;;
        esac
        if pc_probe_ndm_base "$_pndh_b" "$_pndh_t"; then
            NDM_BASE="$_pndh_b"
            NDM_TLS_OPT="$_pndh_t"
            return 0
        fi
        return 1
    fi
    _pndh_uh="$(pc_url_host "$_pndh_host")"
    if pc_probe_ndm_base "http://${_pndh_uh}" ""; then
        NDM_BASE="http://${_pndh_uh}"
        NDM_TLS_OPT=""
        return 0
    fi
    if pc_probe_ndm_base "https://${_pndh_uh}" "-k"; then
        NDM_BASE="https://${_pndh_uh}"
        NDM_TLS_OPT="-k"
        return 0
    fi
    if pc_probe_ndm_base "https://${_pndh_uh}:8443" "-k"; then
        NDM_BASE="https://${_pndh_uh}:8443"
        NDM_TLS_OPT="-k"
        return 0
    fi
    return 1
}

pc_detect_default_gateway() {
    _pdg_gw=""
    if [ -n "${AEGIS_PC_DEFAULT_GW:-}" ]; then
        _pdg_gw="$AEGIS_PC_DEFAULT_GW"
    elif command -v route >/dev/null 2>&1; then
        _pdg_gw="$(route -n get default 2>/dev/null | awk '/gateway:/ {print $2; exit}' || true)"
    fi
    if [ -z "$_pdg_gw" ] && command -v ip >/dev/null 2>&1; then
        _pdg_gw="$(ip -4 route show default 2>/dev/null | awk '/^default/ {for (i=1;i<=NF;i++) if ($i=="via" && i<NF) {print $(i+1); exit}}' || true)"
    fi
    if [ -z "$_pdg_gw" ] && command -v netstat >/dev/null 2>&1; then
        _pdg_gw="$(netstat -rn 2>/dev/null | awk '($1=="default" || $1=="0.0.0.0") && $2 ~ /^[0-9]+\.[0-9]+\.[0-9]+\.[0-9]+$/ {print $2; exit}' || true)"
    fi
    _pdg_gw="$(printf '%s' "$_pdg_gw" | tr -d '\r\n \t')"
    printf '%s\n' "$_pdg_gw" | LC_ALL=C grep -Eq '^([0-9]{1,3}\.){3}[0-9]{1,3}$' || return 1
    printf '%s' "$_pdg_gw"
    return 0
}

pc_write_out_file() {
    _pwo_path="$1"
    _pwo_val="$2"
    [ -n "$_pwo_path" ] || return 0
    pc_has_ctrl_chars "$_pwo_path" && die "Некорректный путь выходного файла."
    [ ! -L "$_pwo_path" ] || die "Выходной файл не может быть симлинком: ${_pwo_path}."
    (
        umask 077
        printf '%s' "$_pwo_val" > "$_pwo_path"
        chmod 600 "$_pwo_path"
    )
}

pc_ask_yes_default() {
    _pyd_prompt="$1"
    _pyd_ans=""
    _pyd_rc=0
    if [ -t 0 ] && can_rw_tty; then
        printf '%s ' "$_pyd_prompt" >/dev/tty
        IFS= read -r _pyd_ans </dev/tty || _pyd_rc=$?
    else
        printf '%s ' "$_pyd_prompt" >&2
        IFS= read -r _pyd_ans || _pyd_rc=$?
    fi
    _pyd_ans="$(printf '%s' "$_pyd_ans" | LC_ALL=C awk '{ gsub(/^[[:space:]\r]+|[[:space:]\r]+$/, ""); print }')"
    if [ "$_pyd_rc" -eq 0 ]; then
        case "$_pyd_ans" in
            ""|y|Y|[Yy][Ee][Ss]|д|Д|да|ДА|Да|дА) return 0 ;;
        esac
    else
        case "$_pyd_ans" in
            y|Y|[Yy][Ee][Ss]|д|Д|да|ДА|Да|дА) return 0 ;;
        esac
    fi
    return 1
}

pc_ssh_kh_opt() {
    if [ -n "${AEGIS_KNOWN_HOSTS_FILE:-}" ]; then
        case "$AEGIS_KNOWN_HOSTS_FILE" in
            *[[:space:]]*) printf 'UserKnownHostsFile="%s"' "$AEGIS_KNOWN_HOSTS_FILE" ;;
            *)             printf 'UserKnownHostsFile=%s' "$AEGIS_KNOWN_HOSTS_FILE" ;;
        esac
    fi
}

pc_ssh_batch_cmd() {
    _sbc_h="$1"
    _sbc_p="$2"
    _sbc_cmd="$3"
    PC_SSH_HOSTKEY_CHANGED=0
    PC_SSH_LAST_OUT=""
    _sbc_kh_opt="$(pc_ssh_kh_opt)"
    _sbc_exec() {
        _se_hk="$1"
        set -- -p "$_sbc_p"
        [ -n "$_sbc_kh_opt" ] && set -- "$@" -o "$_sbc_kh_opt"
        set -- "$@" -o BatchMode=yes -o ConnectTimeout=3 -o NumberOfPasswordPrompts=0
        [ -n "$_se_hk" ] && set -- "$@" -o "$_se_hk"
        # shellcheck disable=SC2029
        ssh "$@" "root@${_sbc_h}" "$_sbc_cmd" </dev/null 2>&1
    }
    _sbc_rc=0
    _sbc_out="$(_sbc_exec "StrictHostKeyChecking=accept-new")" || _sbc_rc=$?
    if [ "$_sbc_rc" -ne 0 ] && printf '%s\n' "$_sbc_out" | LC_ALL=C grep -Eiq 'bad configuration option|unsupported option'; then
        _sbc_rc=0
        if pc_known_host_present "$_sbc_h" "$_sbc_p"; then
            _sbc_out="$(_sbc_exec "StrictHostKeyChecking=yes")" || _sbc_rc=$?
        else
            _sbc_out="$(_sbc_exec "StrictHostKeyChecking=no")" || _sbc_rc=$?
        fi
    fi
    PC_SSH_LAST_OUT="$_sbc_out"
    if printf '%s\n' "$_sbc_out" | LC_ALL=C grep -Eiq 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key for .* has changed|host key mismatch for'; then
        PC_SSH_HOSTKEY_CHANGED=1
        return 2
    fi
    if [ "$_sbc_rc" -eq 0 ] && printf '%s\n' "$_sbc_out" | grep -q '__AEGIS_SSH_OK__'; then
        return 0
    fi
    return 1
}

pc_ssh_verify_password() {
    _svp_h="$1"
    _svp_p="$2"
    _svp_pw="$3"
    _svp_cmd="${4:-echo __AEGIS_SSH_OK__ && [ -x /bin/ndmc ] && [ -d /opt/etc ]}"
    _svp_tok="${5:-__AEGIS_SSH_OK__}"
    PC_SSH_HOSTKEY_CHANGED=0
    PC_SSH_LAST_OUT=""

    if pc_ssh_is_dropbear; then
        _svp_rc=0
        _svp_out="$(DROPBEAR_PASSWORD="$_svp_pw" ssh -p "$_svp_p" "root@${_svp_h}" "$_svp_cmd" </dev/null 2>&1)" || _svp_rc=$?
        PC_SSH_LAST_OUT="$_svp_out"
        if printf '%s\n' "$_svp_out" | LC_ALL=C grep -Eiq 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key for .* has changed|host key mismatch for'; then
            PC_SSH_HOSTKEY_CHANGED=1
            return 2
        fi
        if [ "$_svp_rc" -eq 0 ] && printf '%s\n' "$_svp_out" | grep -q "$_svp_tok"; then
            return 0
        fi
        return 1
    fi

    _svp_pwf="${PC_BOOT_TMP}/ap.pw.$$"
    _svp_aps="${PC_BOOT_TMP}/ap.sh"
    (
        umask 077
        printf '%s' "$_svp_pw" > "$_svp_pwf"
        chmod 600 "$_svp_pwf"
        cat <<'AEGIS_STAGE0_AP_EOF' > "$_svp_aps"
#!/bin/sh
case "${1:-}" in
    *[Pp]assword*|*PASSWORD*|*[Пп]ароль*|*ПАРОЛЬ*)
        cat "${AEGIS_AP_PW}"
        printf '\n'
        ;;
    *)
        exit 1
        ;;
esac
AEGIS_STAGE0_AP_EOF
        chmod 700 "$_svp_aps"
    )

    _svp_kh_opt="$(pc_ssh_kh_opt)"
    _svp_run_ssh() {
        _srs_hk="$1"
        set -- -p "$_svp_p"
        [ -n "$_svp_kh_opt" ] && set -- "$@" -o "$_svp_kh_opt"
        set -- "$@" -o ConnectTimeout=5 -o NumberOfPasswordPrompts=1
        [ -n "$_srs_hk" ] && set -- "$@" -o "$_srs_hk"
        if command -v setsid >/dev/null 2>&1; then
            AEGIS_AP_PW="$_svp_pwf" SSH_ASKPASS="$_svp_aps" SSH_ASKPASS_REQUIRE=force DISPLAY="aegis:0" \
                setsid ssh "$@" "root@${_svp_h}" "$_svp_cmd" </dev/null 2>&1
        else
            # shellcheck disable=SC2029
            AEGIS_AP_PW="$_svp_pwf" SSH_ASKPASS="$_svp_aps" SSH_ASKPASS_REQUIRE=force DISPLAY="aegis:0" \
                ssh "$@" "root@${_svp_h}" "$_svp_cmd" </dev/null 2>&1
        fi
    }

    _svp_rc=0
    _svp_out="$(_svp_run_ssh "StrictHostKeyChecking=accept-new")" || _svp_rc=$?
    if [ "$_svp_rc" -ne 0 ] && printf '%s\n' "$_svp_out" | LC_ALL=C grep -Eiq 'bad configuration option|unsupported option'; then
        _svp_rc=0
        if pc_known_host_present "$_svp_h" "$_svp_p"; then
            _svp_out="$(_svp_run_ssh "StrictHostKeyChecking=yes")" || _svp_rc=$?
        else
            _svp_out="$(_svp_run_ssh "StrictHostKeyChecking=no")" || _svp_rc=$?
        fi
    fi

    : > "$_svp_pwf" 2>/dev/null || true
    rm -f "$_svp_pwf" 2>/dev/null || true
    PC_SSH_LAST_OUT="$_svp_out"

    if printf '%s\n' "$_svp_out" | LC_ALL=C grep -Eiq 'REMOTE HOST IDENTIFICATION HAS CHANGED|Host key for .* has changed|host key mismatch for'; then
        PC_SSH_HOSTKEY_CHANGED=1
        return 2
    fi
    if [ "$_svp_rc" -eq 0 ] && printf '%s\n' "$_svp_out" | grep -q "$_svp_tok"; then
        return 0
    fi
    return 1
}

pc_check_router_internet_ssh() {
    _cri_use_pass="${1:-0}"
    # Fresh Entware ships BusyBox wget without SSL/--spider and no curl/ca-bundle yet;
    # chain HTTPS curl (only when CA bundle is present) -> HTTP wget -> nslookup via ||.
    # shellcheck disable=SC2016
    _cri_base='PATH="$PATH:/opt/bin:/opt/sbin"; { { command -v curl >/dev/null 2>&1 && { [ -s /opt/etc/ssl/certs/ca-certificates.crt ] || [ -s /etc/ssl/certs/ca-certificates.crt ]; } && { curl --noproxy "*" -fsSI --connect-timeout 5 --max-time 10 https://raw.githubusercontent.com >/dev/null 2>&1 || curl --noproxy "*" -fsSI --connect-timeout 5 --max-time 10 https://bin.entware.net >/dev/null 2>&1; }; } || { command -v wget >/dev/null 2>&1 && wget -qO /dev/null http://bin.entware.net/ >/dev/null 2>&1; } || { command -v nslookup >/dev/null 2>&1 && { nslookup raw.githubusercontent.com >/dev/null 2>&1 || nslookup bin.entware.net >/dev/null 2>&1; }; }; }'
    if [ "$_cri_use_pass" -eq 1 ]; then
        if pc_ssh_verify_password "$PC_HOST" "$PC_PORT" "$OPKG_PASS" "${_cri_base} && echo __AEGIS_INET_OK__" "__AEGIS_INET_OK__"; then
            log_ok "Доступ роутера к интернету (DNS / HTTPS) подтверждён."
            return 0
        fi
    else
        if pc_ssh_batch_cmd "$PC_HOST" "$PC_PORT" "${_cri_base} && echo __AEGIS_SSH_OK__"; then
            log_ok "Доступ роутера к интернету (DNS / HTTPS) подтверждён."
            return 0
        fi
    fi
    die "[✗] Доступ роутера к интернету (DNS / HTTPS) не подтверждён (raw.githubusercontent.com / bin.entware.net недоступны). Проверьте DNS/время роутера или используйте офлайн-скрипт."
}

pc_print_stage0_checklist() {
    case "${#PC_PORT}" in
        1) _s0_dots='...............' ;;
        2) _s0_dots='..............' ;;
        3) _s0_dots='.............' ;;
        4) _s0_dots='............' ;;
        5) _s0_dots='...........' ;;
        *) _s0_dots='...' ;;
    esac
    printf '\n=== Чек-лист готовности (ШАГ 1/2) ===\n' >&2
    printf '  [✓] Интернет на ПК и целостность установщика (SHA-256) .... OK\n' >&2
    printf '  [✓] Связь с роутером, прошивка NDMS и пароль веб-панели ... OK\n' >&2
    printf '  [✓] Компоненты Keenetic (OPKG, Netfilter, IPv6) ........... OK\n' >&2
    printf '  [✓] Накопитель под OPKG (ext4 / внутренняя память) ........ OK\n' >&2
    printf '  [✓] Доступ SSH OPKG (root, порт %s) и пароль %s OK\n' "$PC_PORT" "$_s0_dots" >&2
    printf '  [✓] Доступ роутера к интернету (DNS / HTTPS) .............. OK\n' >&2
}

pc_prompt_opkg_pass() {
    _pop_in=""
    _pop_ok=1
    if [ -t 0 ] && can_rw_tty; then
        printf '2) Пароль SSH Entware/OPKG (root@%s, порт %s) [Enter = keenetic]: ' "$PC_HOST" "$PC_PORT" >/dev/tty
        STTY_ECHO_OFF=1
        stty -echo </dev/tty 2>/dev/null || true
        IFS= read -r _pop_in </dev/tty || _pop_ok=0
        stty echo </dev/tty 2>/dev/null || true
        STTY_ECHO_OFF=0
        printf '\n' >/dev/tty
    else
        printf '2) Пароль SSH Entware/OPKG (root@%s, порт %s) [Enter = keenetic]: ' "$PC_HOST" "$PC_PORT" >&2
        if [ -t 0 ]; then
            STTY_ECHO_OFF=1
            stty -echo 2>/dev/null || true
        fi
        IFS= read -r _pop_in || _pop_ok=0
        if [ "$STTY_ECHO_OFF" -eq 1 ]; then
            stty echo 2>/dev/null || true
            STTY_ECHO_OFF=0
        fi
        printf '\n' >&2
    fi
    [ "$_pop_ok" -eq 1 ] || die "Ввод пароля SSH Entware/OPKG прерван."
    _pop_in="$(printf '%s' "$_pop_in" | tr -d '\r')"
    OPKG_PASS="${_pop_in:-keenetic}"
}

pc_ndm_discover() {
    if [ -n "${AEGIS_NDM_BASE_URL:-}" ]; then
        NDM_BASE="${AEGIS_NDM_BASE_URL%/}"
        case "$NDM_BASE" in
            https://*) NDM_TLS_OPT="-k" ;;
            *)         NDM_TLS_OPT="" ;;
        esac
        return 0
    fi
    _pnd_uh="$(pc_url_host "$PC_HOST")"
    if pc_probe_ndm_base "http://${_pnd_uh}" ""; then
        NDM_BASE="http://${_pnd_uh}"
        NDM_TLS_OPT=""
        return 0
    fi
    if pc_probe_ndm_base "https://${_pnd_uh}" "-k"; then
        NDM_BASE="https://${_pnd_uh}"
        NDM_TLS_OPT="-k"
        return 0
    fi
    if pc_probe_ndm_base "https://${_pnd_uh}:8443" "-k"; then
        NDM_BASE="https://${_pnd_uh}:8443"
        NDM_TLS_OPT="-k"
        return 0
    fi
    die "Веб-API роутера (${PC_HOST}) не отвечает (не найден заголовок X-NDM-Challenge). Проверьте адрес роутера и доступность веб-панели."
}

# Single NDMS /auth challenge-response attempt using NDM_LOGIN and NDM_PASS.
# Returns: 0 on HTTP 200, 2 on HTTP 401/403 (bad credentials), 1 on transport/protocol error.
pc_ndm_auth_once() {
    _pao_jar="${PC_BOOT_TMP}/jar"
    _pao_hdr="${PC_BOOT_TMP}/hdr"
    _pao_req="${PC_BOOT_TMP}/auth.json"
    : > "$_pao_jar"
    : > "$_pao_hdr"
    : > "$_pao_req"
    chmod 600 "$_pao_jar" "$_pao_hdr" "$_pao_req"

    _pao_get_code="$(curl --noproxy '*' -sS ${NDM_TLS_OPT:+"$NDM_TLS_OPT"} \
        --connect-timeout 3 --max-time 6 \
        -D "$_pao_hdr" -c "$_pao_jar" -b "$_pao_jar" \
        -o /dev/null -w '%{http_code}' \
        "${NDM_BASE}/auth" 2>/dev/null || printf '000')"

    if [ "$_pao_get_code" = "200" ]; then
        return 0
    fi
    _pao_realm="$(pc_extract_hdr "$_pao_hdr" "X-NDM-Realm")"
    _pao_chal="$(pc_extract_hdr "$_pao_hdr" "X-NDM-Challenge")"
    if [ -z "$_pao_chal" ]; then
        return 1
    fi

    _pao_md5="$(printf '%s:%s:%s' "$NDM_LOGIN" "$_pao_realm" "$NDM_PASS" | pc_md5_stdin)" \
        || die "Не найден инструмент MD5 (md5/md5sum/openssl)."
    _pao_sha="$(printf '%s%s' "$_pao_chal" "$_pao_md5" | pc_sha256_stdin)" \
        || die "Не найден инструмент SHA-256 (shasum/sha256sum/openssl)."

    _pao_login_esc="$(pc_json_escape "$NDM_LOGIN")"
    printf '{"login":"%s","password":"%s"}' "$_pao_login_esc" "$_pao_sha" > "$_pao_req"
    chmod 600 "$_pao_req"

    _pao_post_code="$(curl --noproxy '*' -sS ${NDM_TLS_OPT:+"$NDM_TLS_OPT"} \
        --connect-timeout 3 --max-time 6 \
        -H 'Content-Type: application/json' \
        -b "$_pao_jar" -c "$_pao_jar" \
        --data-binary "@${_pao_req}" \
        -o /dev/null -w '%{http_code}' \
        "${NDM_BASE}/auth" 2>/dev/null || printf '000')"
    : > "$_pao_req"

    if [ "$_pao_post_code" = "200" ]; then
        return 0
    fi
    if [ "$_pao_post_code" = "401" ] || [ "$_pao_post_code" = "403" ]; then
        return 2
    fi
    return 1
}

pc_ndm_login() {
    _pnl_env=0
    _pnl_max=2
    _pnl_pref=""
    [ "$PC_VERIFY_AUTH" -eq 1 ] && _pnl_pref="1) "
    if [ -n "${AEGIS_NDM_PASS:-}" ]; then
        NDM_LOGIN="${AEGIS_NDM_LOGIN:-admin}"
        NDM_PASS="$AEGIS_NDM_PASS"
        _pnl_env=1
        _pnl_max=1
    fi

    _pnl_try=1
    _pnl_empty_warned=0
    while [ "$_pnl_try" -le "$_pnl_max" ]; do
        if [ "$_pnl_env" -eq 0 ]; then
            _pnl_def="${NDM_LOGIN:-${AEGIS_NDM_LOGIN:-admin}}"
            if [ -t 0 ] && can_rw_tty; then
                printf '%sЛогин веб-панели роутера [%s]: ' "$_pnl_pref" "$_pnl_def" >/dev/tty
                _pnl_in=""
                IFS= read -r _pnl_in </dev/tty || die "Ввод логина прерван."
                _pnl_in="$(trim_ws_cr "$_pnl_in")"
                NDM_LOGIN="${_pnl_in:-$_pnl_def}"
                printf 'Пароль веб-панели роутера (%s@%s): ' "$NDM_LOGIN" "$PC_HOST" >/dev/tty
                STTY_ECHO_OFF=1
                stty -echo </dev/tty 2>/dev/null || true
                _pnl_pw=""
                _pnl_ok=1
                IFS= read -r _pnl_pw </dev/tty || _pnl_ok=0
                stty echo </dev/tty 2>/dev/null || true
                STTY_ECHO_OFF=0
                printf '\n' >/dev/tty
                [ "$_pnl_ok" -eq 1 ] || die "Ввод пароля прерван."
                NDM_PASS="$(printf '%s' "$_pnl_pw" | tr -d '\r')"
            else
                printf '%sЛогин веб-панели роутера [%s]: ' "$_pnl_pref" "$_pnl_def" >&2
                _pnl_in=""
                IFS= read -r _pnl_in || die "Ввод логина прерван (нет TTY; задайте AEGIS_NDM_LOGIN и AEGIS_NDM_PASS)."
                _pnl_in="$(trim_ws_cr "$_pnl_in")"
                NDM_LOGIN="${_pnl_in:-$_pnl_def}"
                printf 'Пароль веб-панели роутера (%s@%s): ' "$NDM_LOGIN" "$PC_HOST" >&2
                _pnl_pw=""
                _pnl_ok=1
                if [ -t 0 ]; then
                    STTY_ECHO_OFF=1
                    stty -echo 2>/dev/null || true
                fi
                IFS= read -r _pnl_pw || _pnl_ok=0
                if [ "$STTY_ECHO_OFF" -eq 1 ]; then
                    stty echo 2>/dev/null || true
                    STTY_ECHO_OFF=0
                fi
                printf '\n' >&2
                [ "$_pnl_ok" -eq 1 ] || die "Ввод пароля прерван."
                NDM_PASS="$(printf '%s' "$_pnl_pw" | tr -d '\r')"
            fi
            if [ -z "$NDM_PASS" ] && [ "$_pnl_try" -eq 1 ] && [ "$_pnl_empty_warned" -eq 0 ]; then
                _pnl_empty_warned=1
                log_warn "Пароль не введён — введите пароль веб-панели или нажмите Enter повторно, если пароль пустой."
                continue
            fi
        fi

        _pnl_rc=0
        pc_ndm_auth_once || _pnl_rc=$?
        if [ "$_pnl_rc" -eq 0 ]; then
            return 0
        fi
        if [ "$_pnl_rc" -eq 2 ]; then
            log_warn "Неверный логин или пароль веб-панели (попытка ${_pnl_try}/${_pnl_max})."
            if [ "$_pnl_try" -ge "$_pnl_max" ]; then
                die "Авторизация в веб-API роутера отклонена (HTTP 401). Остановлено до срабатывания блокировки NDMS."
            fi
        else
            die "Веб-API роутера (${NDM_BASE}/auth) не вернул корректный X-NDM-Challenge."
        fi
        _pnl_try=$((_pnl_try + 1))
    done
    die "Не удалось авторизоваться в веб-API роутера."
}

pc_rci_get() {
    _prg_path="$1"
    _prg_out="$2"
    : > "$_prg_out"
    chmod 600 "$_prg_out"
    _prg_code="$(curl --noproxy '*' -sS ${NDM_TLS_OPT:+"$NDM_TLS_OPT"} \
        --connect-timeout 3 --max-time 10 \
        -b "${PC_BOOT_TMP}/jar" -c "${PC_BOOT_TMP}/jar" \
        -o "$_prg_out" -w '%{http_code}' \
        "${NDM_BASE}${_prg_path}" 2>/dev/null || printf '000')"
    [ "$_prg_code" = "200" ]
}

pc_rci_post() {
    _prp_path="$1"
    _prp_json="$2"
    _prp_out="$3"
    _prp_req="${PC_BOOT_TMP}/rci_req.json"
    : > "$_prp_out"
    printf '%s' "$_prp_json" > "$_prp_req"
    chmod 600 "$_prp_out" "$_prp_req"
    _prp_code="$(curl --noproxy '*' -sS ${NDM_TLS_OPT:+"$NDM_TLS_OPT"} \
        --connect-timeout 3 --max-time 15 \
        -H 'Content-Type: application/json' \
        -b "${PC_BOOT_TMP}/jar" -c "${PC_BOOT_TMP}/jar" \
        --data-binary "@${_prp_req}" \
        -o "$_prp_out" -w '%{http_code}' \
        "${NDM_BASE}${_prp_path}" 2>/dev/null || printf '000')"
    [ "$_prp_code" = "200" ] || return 1
    if [ -s "$_prp_out" ] && pc_json_flatten "$_prp_out" | awk -F '\t' '$1 ~ /\/status$/ && tolower($2) == "error" { f=1; exit } END { exit (f ? 0 : 1) }'; then
        return 1
    fi
    return 0
}

pc_rci_parse_one() {
    _ppo_cmd="$1"
    _ppo_out="$2"
    _ppo_esc="$(pc_json_escape "$_ppo_cmd")"
    pc_rci_post "/rci/" "[{\"parse\":\"${_ppo_esc}\"}]" "$_ppo_out"
}

pc_ask_consent() {
    _pac_prompt="$1"
    if [ "${AEGIS_AUTO_COMPONENTS:-0}" = "1" ]; then
        return 0
    fi
    _pac_ans=""
    if [ -t 0 ] && can_rw_tty; then
        printf '%s [y/N]: ' "$_pac_prompt" >/dev/tty
        IFS= read -r _pac_ans </dev/tty || _pac_ans=""
    else
        printf '%s [y/N]: ' "$_pac_prompt" >&2
        IFS= read -r _pac_ans || _pac_ans=""
    fi
    _pac_ans="$(trim_ws_cr "$_pac_ans")"
    case "$_pac_ans" in
        y|Y|[Yy][Ee][Ss]|д|Д|да|ДА|Да|дА) return 0 ;;
        *) return 1 ;;
    esac
}

# Volume selection from flattened /rci/ls TSV.
# Args: <ls_flat_file> <req_disk> <cfg_disk>
# Output:
#   OK<tab><disk_name><tab><ftp_vol><tab><fstype><tab><free_bytes>
#   ERR_REQ_MISSING<tab><req_disk>
#   ERR_REQ_INVALID<tab><vol><tab><fstype><tab><mounted><tab><free_bytes>
#   ERR_NONE<tab><bad_fs_list>
pc_select_volume() {
    awk -F '\t' -v req_raw="$2" -v cfg_raw="$3" '
    function norm_base(x) {
        sub(/[\/:]+$/, "", x)
        return x
    }
    function fs_prio(fs) {
        if (fs == "ext4") return 4
        if (fs == "ext3") return 3
        if (fs == "ext2") return 2
        if (fs == "ubifs") return 1
        return 0
    }
    function fs_min_bytes(fs) {
        if (fs == "ubifs") return 94371840
        return 104857600
    }
    function is_safe_label(lbl) {
        return (lbl != "" && lbl ~ /^[A-Za-z0-9._-]+$/)
    }
    function calc_ftp_vol(v, lbl, uid, vb) {
        if (v == "storage:" || vb == "storage") return ""
        if (is_safe_label(lbl)) return lbl
        if (is_safe_label(uid)) return uid
        if (is_safe_label(vb)) return vb
        return ""
    }
    function calc_auto_disk(v, lbl, uid, vb) {
        if (v == "storage:" || vb == "storage") return "storage:"
        if (is_safe_label(lbl)) return lbl ":"
        if (is_safe_label(uid)) return uid ":"
        if (is_safe_label(vb)) return vb ":"
        return ""
    }
    {
        p = $1
        val = $2
        eidx = index(p, "/entry/")
        if (eidx > 0) {
            rest = substr(p, eidx + 7)
            sl = index(rest, "/")
            if (sl > 1) {
                vol = substr(rest, 1, sl - 1)
                fld = substr(rest, sl + 1)
                if (!(vol in seen)) {
                    seen[vol] = 1
                    order[++nvol] = vol
                }
                prop[vol, fld] = val
            }
        }
    }
    END {
        req_b = norm_base(req_raw)
        cfg_b = norm_base(cfg_raw)

        req_found = 0
        cfg_ok = 0
        best_ext_prio = -1
        best_ext_free = -1
        best_ext_v = ""
        storage_ok = 0
        storage_v = ""
        bad_fs = ""

        for (i = 1; i <= nvol; i++) {
            v = order[i]
            vt = prop[v, "type"]
            if (vt != "" && vt != "V") continue
            if (vt == "" && substr(v, length(v), 1) != ":") continue

            vfs = tolower(prop[v, "fstype"])
            vmnt = tolower(prop[v, "mounted"])
            vfree = prop[v, "free"] + 0
            vlbl = prop[v, "label"]
            vuid = prop[v, "uuid"]
            vb = norm_base(v)
            is_mnt = (vmnt == "yes" || vmnt == "true")
            pr = fs_prio(vfs)
            minb = fs_min_bytes(vfs)
            ok = (is_mnt && pr > 0 && vfree >= minb)

            if (vfs ~ /^(ntfs|vfat|fat|fat16|fat32|exfat|msdos|hfs|hfsplus|apfs)$/) {
                if (bad_fs == "") bad_fs = vfs
                else if (index("," bad_fs ",", "," vfs ",") == 0) bad_fs = bad_fs "," vfs
            }

            if (req_b != "") {
                if (vb == req_b || (vlbl != "" && vlbl == req_b) || (vuid != "" && vuid == req_b)) {
                    req_found = 1
                    dn = (is_safe_label(req_b) ? (req_b ":") : calc_auto_disk(v, vlbl, vuid, vb))
                    if (ok && dn != "") {
                        fv = calc_ftp_vol(v, vlbl, vuid, vb)
                        printf "OK\t%s\t%s\t%s\t%.0f\n", dn, fv, vfs, vfree
                        exit
                    } else {
                        printf "ERR_REQ_INVALID\t%s\t%s\t%s\t%.0f\n", v, vfs, vmnt, vfree
                        exit
                    }
                }
                continue
            }

            if (cfg_b != "" && !cfg_ok) {
                if (vb == cfg_b || (vlbl != "" && vlbl == cfg_b) || (vuid != "" && vuid == cfg_b)) {
                    cand_dn = (is_safe_label(cfg_b) ? (cfg_b ":") : calc_auto_disk(v, vlbl, vuid, vb))
                    if (ok && cand_dn != "") {
                        cfg_ok = 1
                        cfg_dn = cand_dn
                        cfg_fv = calc_ftp_vol(v, vlbl, vuid, vb)
                        cfg_fs = vfs
                        cfg_fr = vfree
                    }
                }
            }

            if (ok && pr >= 2 && calc_auto_disk(v, vlbl, vuid, vb) != "") {
                if (pr > best_ext_prio || (pr == best_ext_prio && vfree > best_ext_free)) {
                    best_ext_prio = pr
                    best_ext_free = vfree
                    best_ext_v = v
                }
            } else if (ok && (v == "storage:" || vb == "storage") && vfs == "ubifs") {
                storage_ok = 1
                storage_v = v
            }
        }

        if (req_b != "") {
            if (!req_found) {
                printf "ERR_REQ_MISSING\t%s:\n", req_b
            }
            exit
        }
        if (cfg_ok) {
            printf "OK\t%s\t%s\t%s\t%.0f\n", cfg_dn, cfg_fv, cfg_fs, cfg_fr
            exit
        }
        if (best_ext_v != "") {
            v = best_ext_v
            vb = norm_base(v)
            dn = calc_auto_disk(v, prop[v, "label"], prop[v, "uuid"], vb)
            fv = calc_ftp_vol(v, prop[v, "label"], prop[v, "uuid"], vb)
            printf "OK\t%s\t%s\t%s\t%.0f\n", dn, fv, tolower(prop[v, "fstype"]), prop[v, "free"] + 0
            exit
        }
        if (storage_ok) {
            printf "OK\tstorage:\t\tubifs\t%.0f\n", prop[storage_v, "free"] + 0
            exit
        }
        printf "ERR_NONE\t%s\n", bad_fs
    }
    ' "$1"
}

pc_print_log_progress() {
    _plp_log="${PC_BOOT_TMP}/log.json"
    _plp_req="${PC_BOOT_TMP}/log_req.json"
    _plp_tail="${PC_BOOT_TMP}/log.tail"
    _plp_seen="${PC_BOOT_TMP}/log.seen"
    _plp_cur="${PC_BOOT_TMP}/log.cur"
    touch "$_plp_seen"
    chmod 600 "$_plp_seen"
    : > "$_plp_log"
    printf '%s' '[{"parse":"show log"}]' > "$_plp_req"
    chmod 600 "$_plp_log" "$_plp_req"

    # NDMS 5.2+ returns HTTP 404 on GET /rci/show/log and ~1 MB on POST /rci/ parse "show log".
    # Query directly via curl (never pc_rci_post/pc_json_flatten) and parse only the 64 KB tail.
    _plp_have=0
    _plp_code="$(curl --noproxy '*' -sS ${NDM_TLS_OPT:+"$NDM_TLS_OPT"} \
        --connect-timeout 3 --max-time 15 \
        -H 'Content-Type: application/json' \
        -b "${PC_BOOT_TMP}/jar" -c "${PC_BOOT_TMP}/jar" \
        --data-binary "@${_plp_req}" \
        -o "$_plp_log" -w '%{http_code}' \
        "${NDM_BASE}/rci/" 2>/dev/null || printf '000')"
    if [ "$_plp_code" = "200" ] && [ -s "$_plp_log" ]; then
        if head -c 4096 "$_plp_log" | LC_ALL=C awk '
            { buf = buf $0 "\n" }
            END {
                lbuf = tolower(buf)
                has_log = match(buf, /"log"[ \t\r\n]*:/)
                log_pos = has_log ? RSTART : 0
                has_err = match(lbuf, /"status"[ \t\r\n]*:[ \t\r\n]*"error"/)
                err_pos = has_err ? RSTART : 0
                if (has_err && (!has_log || err_pos < log_pos)) exit 1
                if (has_log) exit 0
                has_status = match(lbuf, /"status"[ \t\r\n]*:/)
                if (!has_status && (buf ~ /"(ident|message)"[ \t\r\n]*:/ || buf ~ /installer:|npkg|Opkg::Manager/)) exit 0
                exit 1
            }
        '; then
            _plp_have=1
        fi
    fi
    if [ "$_plp_have" -eq 0 ]; then
        if ! pc_rci_get "/rci/show/log" "$_plp_log" || [ ! -s "$_plp_log" ]; then
            return 0
        fi
    fi

    _plp_size="$(wc -c < "$_plp_log" | tr -d '[:space:]')"
    case "$_plp_size" in *[!0-9]*|"") _plp_size=0 ;; esac
    _plp_sliced=0
    [ "$_plp_size" -gt 65536 ] && _plp_sliced=1
    tail -c 65536 "$_plp_log" > "$_plp_tail"
    chmod 600 "$_plp_tail"

    # Streaming O(N) POSIX awk over the 64 KB tail (supports pretty multi-line and compact JSON).
    LC_ALL=C awk -v sliced="$_plp_sliced" '
        BEGIN {
            RS = "}"
        }
        function unescape(s,    out, p, ch) {
            if (index(s, "\\") == 0) return s
            out = ""
            while ((p = index(s, "\\")) > 0) {
                out = out substr(s, 1, p - 1)
                ch = substr(s, p + 1, 1)
                if (ch == "\"" || ch == "\\" || ch == "/") out = out ch
                else if (ch == "n" || ch == "t" || ch == "f") out = out " "
                else if (ch == "r" || ch == "b") { }
                else if (ch == "u") { out = out "\\u" substr(s, p + 2, 4); s = substr(s, p + 6); continue }
                else out = out ch
                s = substr(s, p + 2)
            }
            return out s
        }
        function has_unclosed_quote(s,    t) {
            t = s
            gsub(/\\./, "", t)
            gsub(/[^"]/, "", t)
            return (length(t) % 2 == 1)
        }
        function parse_obj(rec,    s, tok, val, pending, cur_ident, cur_msg, cur_status, line, raw_n, i, raws) {
            s = rec
            pending = ""
            cur_ident = ""
            cur_msg = ""
            cur_status = 0
            raw_n = 0
            while (length(s) > 0) {
                if (!match(s, /"([^"\\]|\\.)*"|\{/)) break
                tok = substr(s, RSTART, RLENGTH)
                s = substr(s, RSTART + RLENGTH)
                if (tok == "{") {
                    if (!cur_status && cur_msg != "") {
                        line = (cur_ident != "" ? cur_ident ": " cur_msg : cur_msg)
                        if (line ~ /installer:|npkg|Opkg::Manager/) print line
                    }
                    cur_ident = ""
                    cur_msg = ""
                    cur_status = 0
                    pending = ""
                    continue
                }
                val = unescape(substr(tok, 2, length(tok) - 2))
                if (s ~ /^[ \t\r\n]*:/) {
                    sub(/^[ \t\r\n]*:[ \t\r\n]*/, "", s)
                    if (val == "ident" || val == "message" || val == "status") {
                        pending = val
                    } else {
                        pending = ""
                    }
                    if (s ~ /^\[/) {
                        pending = ""
                    }
                } else {
                    if (pending == "ident") {
                        cur_ident = val
                        pending = ""
                    } else if (pending == "message") {
                        cur_msg = val
                        pending = ""
                    } else if (pending == "status") {
                        cur_status = 1
                        pending = ""
                    } else if (!cur_status && val ~ /installer:|npkg|Opkg::Manager/) {
                        raws[++raw_n] = val
                    }
                }
            }
            if (!cur_status && cur_msg != "") {
                line = (cur_ident != "" ? cur_ident ": " cur_msg : cur_msg)
                if (line ~ /installer:|npkg|Opkg::Manager/) print line
            }
            if (!cur_status) {
                for (i = 1; i <= raw_n; i++) print raws[i]
            }
        }
        {
            rec = $0
            if (sliced == 1 && NR == 1) {
                if (length(rec) > 4096) {
                    if (match(rec, /"[ \t\r\n]*,/)) {
                        rec = substr(rec, RSTART + RLENGTH)
                    } else {
                        next
                    }
                } else {
                    next
                }
            }
            if (carry != "") {
                rec = carry "}" rec
                carry = ""
            } else if (rec !~ /installer|npkg|Opkg::Manager/) {
                next
            }
            if (index(rec, "{") > 0 && has_unclosed_quote(rec)) {
                if (length(rec) < 8192) {
                    carry = rec
                    next
                }
            }
            parse_obj(rec)
        }
        END {
            if (carry != "") parse_obj(carry)
        }
    ' "$_plp_tail" > "$_plp_cur"
    chmod 600 "$_plp_cur"

    _plp_latest="$(LC_ALL=C awk -v sf="$_plp_seen" '
        BEGIN {
            while ((getline ln < sf) > 0) seen[ln] = 1
            close(sf)
        }
        $0 != "" && !($0 in seen) {
            seen[$0] = 1
            print $0 >> sf
            latest = $0
        }
        END {
            close(sf)
            if (latest != "") print latest
        }
    ' "$_plp_cur")"
    if [ -n "$_plp_latest" ]; then
        log_info "Журнал роутера: ${_plp_latest}"
    fi
}

pc_fetch_version_and_components() {
    _pvc_json="${PC_BOOT_TMP}/version.json"
    _pvc_flat="${PC_BOOT_TMP}/version.flat"
    if ! pc_rci_get "/rci/show/version" "$_pvc_json" || [ ! -s "$_pvc_json" ]; then
        return 1
    fi
    pc_json_flatten "$_pvc_json" > "$_pvc_flat"

    PC_ARCH="$(pc_json_get "$_pvc_flat" "/arch")"
    PC_MODEL="$(pc_json_get "$_pvc_flat" "/model")"
    [ -n "$PC_MODEL" ] || PC_MODEL="$(pc_json_get "$_pvc_flat" "/device")"
    [ -n "$PC_MODEL" ] || PC_MODEL="$(pc_json_get "$_pvc_flat" "/title")"
    PC_RELEASE="$(pc_json_get "$_pvc_flat" "/release")"
    PC_COMPS="$(pc_json_get "$_pvc_flat" "/ndw/components")"
    [ -n "$PC_COMPS" ] || PC_COMPS="$(pc_json_get "$_pvc_flat" "/components")"

    PC_MISSING_COMPS=""
    case ",${PC_COMPS}," in
        *,opkg,*) ;;
        *) PC_MISSING_COMPS="opkg" ;;
    esac
    case ",${PC_COMPS}," in
        *,opkg-kmod-netfilter,*) ;;
        *) PC_MISSING_COMPS="${PC_MISSING_COMPS:+${PC_MISSING_COMPS} }opkg-kmod-netfilter" ;;
    esac
    if [ "$PC_VERIFY_AUTH" -eq 1 ]; then
        case ",${PC_COMPS}," in
            *,ip6,*|*,ipv6,*) ;;
            *) PC_MISSING_COMPS="${PC_MISSING_COMPS:+${PC_MISSING_COMPS} }ip6" ;;
        esac
    fi
    return 0
}

pc_component_ru_name() {
    case "$1" in
        opkg) printf 'Поддержка открытых пакетов OPKG (opkg)' ;;
        opkg-kmod-netfilter) printf 'Модули ядра подсистемы Netfilter (opkg-kmod-netfilter)' ;;
        ip6|ipv6) printf 'Протокол IPv6 (ip6)' ;;
        *) printf '%s' "$1" ;;
    esac
}

pc_check_ndms_release_supported() {
    [ -n "$PC_RELEASE" ] || return 0
    _pcn_norm="$(normalize_ndms_version "$PC_RELEASE")"
    case "$_pcn_norm" in
        5.1.9|4.3.10)
            die "Прошивка NDMS ${PC_RELEASE} (${_pcn_norm}) заблокирована (дефект авторизации RCI; токен создать невозможно). Обновите прошивку роутера."
            ;;
    esac
    _pcn_maj="$(printf '%s' "$_pcn_norm" | awk -F. '{print $1}' | tr -cd '0-9')"
    [ -n "$_pcn_maj" ] || _pcn_maj=0
    if [ "$_pcn_maj" -gt 0 ] && [ "$_pcn_maj" -lt 4 ]; then
        die "Требуется NDMS >= 4.0 (обнаружено ${PC_RELEASE})."
    fi
}

pc_ensure_firmware_components() {
    if [ -n "$PC_MISSING_COMPS" ]; then
        log_warn "Отсутствуют компоненты прошивки: ${PC_MISSING_COMPS}."
        for _mc_disp in $PC_MISSING_COMPS; do
            printf '  [✗] Отсутствует компонент: %s\n' "$(pc_component_ru_name "$_mc_disp")" >&2
        done
        if pc_ask_consent "Установить недостающие компоненты (${PC_MISSING_COMPS}) через веб-API роутера (потребуется перезагрузка)?"; then
            _comp_json="["
            _comp_sep=""
            for _mc in $PC_MISSING_COMPS; do
                _comp_json="${_comp_json}${_comp_sep}{\"parse\":\"components install ${_mc}\"}"
                _comp_sep=","
            done
            _comp_json="${_comp_json}]"
            log_info "Отправляю запрос на установку компонентов (${PC_MISSING_COMPS})..."
            pc_rci_post "/rci/" "$_comp_json" "${PC_BOOT_TMP}/comp_install.json" \
                || die "Не удалось выбрать компоненты (${PC_MISSING_COMPS}) через /rci/ — перезагрузка роутера НЕ запускалась."
            log_info "Компоненты выбраны — отправляю components commit и перезагрузку роутера..."
            pc_rci_post "/rci/" '[{"parse":"components commit"}]' "${PC_BOOT_TMP}/comp_commit.json" \
                || die "Не удалось запустить components commit через /rci/."

            _reb_max="${AEGIS_REBOOT_TIMEOUT:-240}"
            case "$_reb_max" in *[!0-9]*|"") _reb_max=240 ;; esac
            _reb_step="${AEGIS_REBOOT_POLL_STEP:-3}"
            case "$_reb_step" in *[!0-9]*|"") _reb_step=3 ;; esac
            _reb_start="$(date +%s 2>/dev/null || printf 0)"
            case "$_reb_start" in *[!0-9]*|"") _reb_start=0 ;; esac
            _reb_el=0
            _reb_auth_fails=0
            _comp_ready=0
            log_info "Ожидаю обновления компонентов и возврата роутера (до ${_reb_max}с)..."
            while [ "$_reb_el" -lt "$_reb_max" ]; do
                _reb_arc=0
                pc_ndm_auth_once || _reb_arc=$?
                if [ "$_reb_arc" -eq 0 ]; then
                    _reb_auth_fails=0
                    if pc_fetch_version_and_components && [ -z "$PC_MISSING_COMPS" ]; then
                        _comp_ready=1
                        break
                    fi
                elif [ "$_reb_arc" -eq 2 ]; then
                    _reb_auth_fails=$((_reb_auth_fails + 1))
                    if [ "$_reb_auth_fails" -ge 2 ]; then
                        die "Авторизация в веб-API роутера отклонена после перезагрузки (HTTP 401/403). Остановлено до срабатывания блокировки NDMS."
                    fi
                fi
                _reb_now="$(date +%s 2>/dev/null || printf 0)"
                case "$_reb_now" in *[!0-9]*|"") _reb_now=0 ;; esac
                if [ "$_reb_start" -gt 0 ] && [ "$_reb_now" -ge "$_reb_start" ]; then
                    _reb_el=$((_reb_now - _reb_start))
                    [ "$_reb_el" -ge "$_reb_max" ] && break
                fi
                sleep "$_reb_step"
                _reb_now="$(date +%s 2>/dev/null || printf 0)"
                case "$_reb_now" in *[!0-9]*|"") _reb_now=0 ;; esac
                if [ "$_reb_start" -gt 0 ] && [ "$_reb_now" -ge "$_reb_start" ]; then
                    _reb_el=$((_reb_now - _reb_start))
                else
                    _reb_el=$((_reb_el + _reb_step))
                fi
            done
            if [ "$_comp_ready" -ne 1 ]; then
                log_fail "[✗] Компоненты (${PC_MISSING_COMPS}) не появились за ${_reb_max}с."
                log_info "Установите компоненты вручную: Управление -> Общие настройки -> Изменить набор компонентов -> Поддержка открытых пакетов (OPKG) + Модули ядра подсистемы Netfilter + Протокол IPv6"
                exit 1
            fi
            if [ "$PC_VERIFY_AUTH" -eq 1 ]; then
                log_ok "Компоненты прошивки (opkg, opkg-kmod-netfilter, ip6) установлены."
            else
                log_ok "Компоненты прошивки (opkg, opkg-kmod-netfilter) установлены."
            fi
        else
            log_fail "[✗] Требуются компоненты прошивки: ${PC_MISSING_COMPS}."
            log_info "Установите их в веб-интерфейсе роутера: Управление -> Общие настройки -> Изменить набор компонентов -> Поддержка открытых пакетов (OPKG) + Модули ядра подсистемы Netfilter + Протокол IPv6"
            exit 1
        fi
    else
        if [ "$PC_VERIFY_AUTH" -eq 1 ]; then
            log_ok "Компоненты прошивки opkg, opkg-kmod-netfilter и ip6 (IPv6) установлены."
        else
            log_ok "Компоненты прошивки opkg и opkg-kmod-netfilter установлены."
        fi
    fi
}

pc_verify_opkg_ssh_stage0() {
    _vos_fresh="${1:-0}"
    if pc_ssh_batch_cmd "$PC_HOST" "$PC_PORT" 'echo __AEGIS_SSH_OK__ && [ -x /bin/ndmc ] && [ -d /opt/etc ]'; then
        log_ok "Вход по SSH-ключу на root@${PC_HOST}:${PC_PORT} подтверждён."
        pc_check_router_internet_ssh 0
        pc_print_stage0_checklist
        return 0
    fi
    if [ "$PC_SSH_HOSTKEY_CHANGED" -eq 1 ]; then
        pc_resolve_changed_known_host "$PC_HOST" "$PC_PORT" "$PC_SSH_LAST_OUT"
        if pc_ssh_batch_cmd "$PC_HOST" "$PC_PORT" 'echo __AEGIS_SSH_OK__ && [ -x /bin/ndmc ] && [ -d /opt/etc ]'; then
            log_ok "Вход по SSH-ключу на root@${PC_HOST}:${PC_PORT} подтверждён."
            pc_check_router_internet_ssh 0
            pc_print_stage0_checklist
            return 0
        fi
    fi

    _vos_max=3
    _vos_env_only=0
    if [ -n "${AEGIS_OPKG_PASS+x}" ] && ! [ -t 0 ] && ! can_rw_tty && [ "${AEGIS_VERIFY_PROMPT_STDIN:-0}" != "1" ]; then
        _vos_max=1
        _vos_env_only=1
    fi

    _vos_try=1
    while [ "$_vos_try" -le "$_vos_max" ]; do
        if [ "$_vos_fresh" -eq 1 ] && [ "$_vos_try" -eq 1 ]; then
            OPKG_PASS="${AEGIS_OPKG_PASS:-keenetic}"
        elif [ -n "${AEGIS_OPKG_PASS+x}" ] && [ "$_vos_try" -eq 1 ]; then
            OPKG_PASS="${AEGIS_OPKG_PASS:-keenetic}"
        else
            pc_prompt_opkg_pass
        fi

        _vos_rc=0
        pc_ssh_verify_password "$PC_HOST" "$PC_PORT" "$OPKG_PASS" || _vos_rc=$?
        if [ "$_vos_rc" -eq 2 ]; then
            pc_resolve_changed_known_host "$PC_HOST" "$PC_PORT" "$PC_SSH_LAST_OUT"
            _vos_rc=0
            pc_ssh_verify_password "$PC_HOST" "$PC_PORT" "$OPKG_PASS" || _vos_rc=$?
        fi
        if [ "$_vos_rc" -eq 0 ]; then
            log_ok "Пароль SSH Entware/OPKG (root@${PC_HOST}:${PC_PORT}) подтверждён."
            pc_check_router_internet_ssh 1
            pc_write_out_file "$PC_OUT_OPKG_PASS" "$OPKG_PASS"
            pc_print_stage0_checklist
            return 0
        fi

        if [ -n "$NDM_PASS" ] && [ "$OPKG_PASS" = "$NDM_PASS" ] && [ "$NDM_PASS" != "keenetic" ]; then
            log_warn "Вы ввели пароль от веб-панели роутера (${NDM_LOGIN:-admin}), а нужен пароль root от SSH/OPKG (по умолчанию: keenetic — просто нажмите Enter)!"
        else
            log_warn "Неверный пароль SSH Entware/OPKG для root@${PC_HOST}:${PC_PORT} (попытка ${_vos_try}/${_vos_max})."
        fi
        [ "$_vos_env_only" -eq 1 ] && break
        _vos_try=$((_vos_try + 1))
    done
    die "[✗] Не удалось войти по SSH (root@${PC_HOST}:${PC_PORT}) — установка XKeen не начиналась, изменения на роутере не вносились."
}

run_pc_bootstrap_opkg() {
    if [ -n "${AEGIS_FORCE_ON_ROUTER:-}" ] || { [ -x /bin/ndmc ] && [ -d /opt/etc ]; }; then
        return 0
    fi
    [ -n "$PC_HOST" ] || die "Для --pc-bootstrap-opkg требуется параметр --host <адрес>."
    PC_HOST="$(pc_normalize_host "$PC_HOST")" || die "Некорректный адрес --host: ${PC_HOST}."
    PC_PORT="$(pc_normalize_port "$PC_PORT")" || die "Некорректный порт --port: ${PC_PORT} (допустимо 1..65535)."
    pc_ensure_ssh_dir || die "Некорректный путь AEGIS_KNOWN_HOSTS_FILE."
    command -v ssh >/dev/null 2>&1 || die "Не найден ssh."
    command -v curl >/dev/null 2>&1 || die "Не найден curl."
    command -v tar >/dev/null 2>&1 || die "Не найден tar."

    # Backward-compatible path when --verify-auth is NOT requested (Scenarios 19-23: 0 /auth calls when :222 open)
    if [ "$PC_VERIFY_AUTH" -eq 0 ]; then
        if [ "$PC_FORCE_INSTALL" -eq 0 ] && pc_ssh_port_open "$PC_HOST" "$PC_PORT"; then
            if [ "$PC_SSH_HOSTKEY_CHANGED" -eq 1 ]; then
                pc_resolve_changed_known_host "$PC_HOST" "$PC_PORT" "$PC_SSH_LAST_OUT"
            fi
            return 0
        fi
    fi

    # Private 0700 temp directory (scrubbed & removed by cleanup_exit trap)
    PC_BOOT_TMP="$(mktemp -d "${TMPDIR:-/tmp}/aegis-opkg.XXXXXX")" \
        || die "Не удалось создать временный каталог."
    chmod 700 "$PC_BOOT_TMP"

    _va_web_ok=0
    _va_web_authed=0
    _va_ssh_open=0
    _va_fresh_entware=0

    if [ "$PC_VERIFY_AUTH" -eq 1 ]; then
        # Probe Web-API on $PC_HOST (X-NDM-Challenge) and SSH port
        if pc_ndm_try_discover_host "$PC_HOST" "${AEGIS_NDM_BASE_URL:-}"; then
            _va_web_ok=1
        fi
        if [ "$PC_FORCE_INSTALL" -eq 0 ] && pc_ssh_port_open "$PC_HOST" "$PC_PORT"; then
            _va_ssh_open=1
        fi

        # Fast-path: non-Keenetic / mock-SSH tests where Web-API has no X-NDM-Challenge and BatchMode=yes already succeeds
        if [ "$_va_web_ok" -eq 0 ] && [ "$_va_ssh_open" -eq 1 ]; then
            if [ "$PC_SSH_HOSTKEY_CHANGED" -eq 1 ]; then
                pc_resolve_changed_known_host "$PC_HOST" "$PC_PORT" "$PC_SSH_LAST_OUT"
            fi
            if pc_ssh_batch_cmd "$PC_HOST" "$PC_PORT" 'echo __AEGIS_SSH_OK__'; then
                return 0
            fi
        fi

        # 0a. Wrong router IP -> Default IPv4 gateway auto-discovery
        if [ "$_va_web_ok" -eq 0 ] && [ "$_va_ssh_open" -eq 0 ]; then
            _gw="$(pc_detect_default_gateway || true)"
            if [ -n "$_gw" ] && [ "$_gw" != "$PC_HOST" ]; then
                if pc_ndm_try_discover_host "$_gw" "${AEGIS_NDM_GW_BASE_URL:-}"; then
                    _gw_use=0
                    if [ "${AEGIS_ACCEPT_GW_SWITCH:-}" = "1" ]; then
                        _gw_use=1
                    elif pc_ask_yes_default "Роутер по адресу ${PC_HOST} не отвечает, но найден Keenetic/Netcraze на шлюзе ${_gw}. Использовать ${_gw}? [Y/n]:"; then
                        _gw_use=1
                    fi
                    if [ "$_gw_use" -eq 1 ]; then
                        PC_HOST="$_gw"
                        _va_web_ok=1
                        pc_write_out_file "$PC_OUT_HOST_FILE" "$PC_HOST"
                        log_ok "Адрес роутера переключён на шлюз ${PC_HOST}."
                        if [ "$PC_FORCE_INSTALL" -eq 0 ] && pc_ssh_port_open "$PC_HOST" "$PC_PORT"; then
                            _va_ssh_open=1
                        fi
                    else
                        die "Подключение к шлюзу ${_gw} отклонено. Укажите корректный адрес роутера."
                    fi
                fi
            fi
            if [ "$_va_web_ok" -eq 0 ] && [ "$_va_ssh_open" -eq 0 ]; then
                die "Роутер по адресу ${PC_HOST} не отвечает ни по SSH (${PC_PORT}), ни по веб-API (не найден X-NDM-Challenge). Проверьте адрес роутера."
            fi
        fi

        # 0b. Port 22 (Keenetic NDMS CLI) vs 222 (Entware OPKG) guard
        if [ "$PC_PORT" = "22" ]; then
            _switch_222=0
            if pc_ssh_port_open "$PC_HOST" "222"; then
                _switch_222=1
            elif [ "$_va_web_ok" -eq 1 ]; then
                if [ "$_va_ssh_open" -eq 0 ] || ! pc_ssh_batch_cmd "$PC_HOST" "22" 'echo __AEGIS_SSH_OK__ && [ -x /bin/ndmc ] && [ -d /opt/etc ]'; then
                    _switch_222=1
                fi
            fi
            if [ "$_switch_222" -eq 1 ]; then
                log_warn "Порт 22 — это системная консоль Keenetic CLI, а для Entware/OPKG используется порт 222. Переключаюсь на порт 222."
                PC_PORT="222"
                pc_write_out_file "$PC_OUT_PORT_FILE" "$PC_PORT"
                _va_ssh_open=0
                if [ "$PC_FORCE_INSTALL" -eq 0 ] && pc_ssh_port_open "$PC_HOST" "$PC_PORT"; then
                    _va_ssh_open=1
                fi
            fi
        fi

        log_info "[ШАГ 1/2] Проверка паролей и готовности роутера (до начала установки)..."

        # 0c. Router Web-Panel Password + read-only version & component pre-check
        _need_web_check=0
        if [ "$_va_ssh_open" -eq 0 ] || [ "$PC_FORCE_INSTALL" -eq 1 ]; then
            _need_web_check=1
        elif [ "$_va_web_ok" -eq 1 ] && { [ -t 0 ] || can_open_tty || [ -n "${AEGIS_NDM_PASS:-}" ] || [ "${AEGIS_VERIFY_PROMPT_STDIN:-0}" = "1" ]; }; then
            _need_web_check=1
        fi

        if [ "$_need_web_check" -eq 1 ]; then
            if [ "$_va_web_ok" -eq 0 ]; then
                pc_ndm_discover
                _va_web_ok=1
            fi
            pc_ndm_login
            _va_web_authed=1
            log_ok "Подключение к веб-API роутера (${NDM_BASE}) выполнено."
            pc_fetch_version_and_components \
                || die "Не удалось получить /rci/show/version от веб-API роутера."
            log_info "Роутер: ${PC_MODEL:-Keenetic/Netcraze}, NDMS ${PC_RELEASE:-?}, arch=${PC_ARCH:-?}."
            pc_check_ndms_release_supported
            if [ -n "$PC_MISSING_COMPS" ]; then
                pc_ensure_firmware_components
                # Re-probe SSH after potential component-install reboot
                _va_ssh_open=0
                if [ "$PC_FORCE_INSTALL" -eq 0 ] && pc_ssh_port_open "$PC_HOST" "$PC_PORT"; then
                    _va_ssh_open=1
                fi
            else
                log_ok "Компоненты прошивки opkg, opkg-kmod-netfilter и ip6 (IPv6) установлены."
            fi
        fi

        # If SSH is already open and force-install not set, verify OPKG SSH password now and finish Stage 0!
        if [ "$PC_FORCE_INSTALL" -eq 0 ] && [ "$_va_ssh_open" -eq 1 ]; then
            if [ "$PC_SSH_HOSTKEY_CHANGED" -eq 1 ]; then
                pc_resolve_changed_known_host "$PC_HOST" "$PC_PORT" "$PC_SSH_LAST_OUT"
            fi
            pc_verify_opkg_ssh_stage0 0
            NDM_PASS=""
            OPKG_PASS=""
            return 0
        fi
    fi

    # Step B — NDM Web-API /auth Discovery & Login (when not already authenticated in Stage 0c)
    if [ "$_va_web_authed" -eq 0 ]; then
        log_info "SSH Entware (${PC_HOST}:${PC_PORT}) не отвечает — подключаюсь к веб-API роутера (${PC_HOST}) для запуска/установки OPKG..."
        pc_ndm_discover
        pc_ndm_login
        log_ok "Подключение к веб-API роутера (${NDM_BASE}) выполнено."

        # Step C — Architecture & Firmware Components
        pc_fetch_version_and_components \
            || die "Не удалось получить /rci/show/version от веб-API роутера."
        log_info "Роутер: ${PC_MODEL:-Keenetic/Netcraze}, NDMS ${PC_RELEASE:-?}, arch=${PC_ARCH:-?}."
        pc_check_ndms_release_supported
        pc_ensure_firmware_components
    fi

    case "$PC_ARCH" in
        aarch64)
            _tar_name="aarch64-installer.tar.gz"
            _tar_url="https://bin.entware.net/aarch64-k3.10/installer/aarch64-installer.tar.gz"
            ;;
        mipsel)
            _tar_name="mipsel-installer.tar.gz"
            _tar_url="https://bin.entware.net/mipselsf-k3.4/installer/mipsel-installer.tar.gz"
            ;;
        mips)
            _tar_name="mips-installer.tar.gz"
            _tar_url="https://bin.entware.net/mipssf-k3.4/installer/mips-installer.tar.gz"
            ;;
        *)
            die "Неподдерживаемая архитектура роутера для автоустановки Entware: ${PC_ARCH:-unknown}."
            ;;
    esac
    if [ -n "${AEGIS_ENTWARE_URL_OVERRIDE:-}" ]; then
        _tar_url="$AEGIS_ENTWARE_URL_OVERRIDE"
    fi
    if [ -z "$_tar_url" ] || [ "$(printf '%s' "$_tar_url" | LC_ALL=C tr -d '\041-\176' | wc -c | tr -d '[:space:]')" != "0" ]; then
        die "Некорректный URL архива Entware (запрещены пробелы и управляющие символы)."
    fi
    case "$_tar_url" in
        https://*|http://127.0.0.1:*|http://127.0.0.1/*|http://localhost:*|http://localhost/*) ;;
        *)
            die "Неподдерживаемая схема URL архива Entware (требуется https://): ${_tar_url}"
            ;;
    esac

    # Step D — Smart Volume Selection (GET /rci/ls + GET /rci/opkg)
    pc_rci_get "/rci/ls" "${PC_BOOT_TMP}/ls.json" \
        || die "Не удалось получить список разделов /rci/ls."
    pc_json_flatten "${PC_BOOT_TMP}/ls.json" > "${PC_BOOT_TMP}/ls.flat"

    _cfg_disk=""
    if pc_rci_get "/rci/opkg" "${PC_BOOT_TMP}/opkg.json" && [ -s "${PC_BOOT_TMP}/opkg.json" ]; then
        pc_json_flatten "${PC_BOOT_TMP}/opkg.json" > "${PC_BOOT_TMP}/opkg.flat"
        _cfg_disk="$(pc_json_get "${PC_BOOT_TMP}/opkg.flat" "/disk/name")"
        [ -n "$_cfg_disk" ] || _cfg_disk="$(pc_json_get "${PC_BOOT_TMP}/opkg.flat" "/disk")"
        if [ "$_cfg_disk" = "null" ] || [ "$_cfg_disk" = "{}" ]; then
            _cfg_disk=""
        fi
    fi

    _sel_line="$(pc_select_volume "${PC_BOOT_TMP}/ls.flat" "$PC_DISK" "$_cfg_disk")"
    _sel_status="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $1}')"
    case "$_sel_status" in
        OK)
            _sel_disk="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $2}')"
            _ftp_vol="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $3}')"
            _sel_fs="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $4}')"
            _sel_free="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $5}')"
            _sel_mb="$(awk -v b="$_sel_free" 'BEGIN { printf "%.0f", b / 1048576 }')"
            log_ok "Выбран раздел для OPKG: ${_sel_disk} (${_sel_fs}, свободно ${_sel_mb} МБ)."
            ;;
        ERR_REQ_MISSING)
            _req_d="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $2}')"
            die "Указанный раздел --disk ${_req_d} не найден в /rci/ls."
            ;;
        ERR_REQ_INVALID)
            _inv_v="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $2}')"
            _inv_fs="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $3}')"
            _inv_mnt="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $4}')"
            _inv_fr="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $5}')"
            _inv_mb="$(awk -v b="$_inv_fr" 'BEGIN { printf "%.0f", b / 1048576 }')"
            die "Раздел ${_inv_v} не подходит для OPKG (ФС=${_inv_fs:-?}, mounted=${_inv_mnt:-?}, свободно ${_inv_mb} МБ; требуется ext4/ext3/ext2 >= 100 МБ или ubifs >= 90 МБ)."
            ;;
        *)
            _bad_fs="$(printf '%s\n' "$_sel_line" | awk -F '\t' '{print $2}')"
            if [ -n "$_bad_fs" ]; then
                die "Найден USB-накопитель с неподдерживаемой ФС (${_bad_fs}), а встроенной памяти storage: недостаточно (< 90 МБ). Отформатируйте USB-диск в ext4 (>= 100 МБ) и повторите запуск."
            fi
            die "Не найден подходящий раздел для OPKG: подключите USB-накопитель с разделом ext4 (>= 100 МБ) или освободите встроенную память storage: (>= 90 МБ)."
            ;;
    esac

    # Step E — Sub-branch B1 (Safe Fast Re-Attach) vs Sub-branch B2 (Fresh Install)
    _initd_json="${PC_BOOT_TMP}/ls_initd.json"
    pc_rci_parse_one "ls ${_sel_disk}/etc/init.d" "$_initd_json" || true

    if [ "$PC_FORCE_INSTALL" -eq 0 ] \
       && pc_rci_ls_has_entry "$_initd_json" "rc.unslung" \
       && pc_rci_ls_has_entry "$_initd_json" "S51dropbear" \
       && ! pc_rci_ls_has_entry "$_initd_json" "doinstall"; then
        log_info "На разделе ${_sel_disk} уже найден установленный Entware — подключаю раздел без перезаписи данных..."
        _d_esc="$(pc_json_escape "$_sel_disk")"
        pc_rci_post "/rci/" "[{\"parse\":\"opkg disk ${_d_esc}/\"},{\"parse\":\"opkg initrc /opt/etc/init.d/rc.unslung\"},{\"parse\":\"system configuration save\"}]" "${PC_BOOT_TMP}/reattach.json" \
            || die "Не удалось подключить раздел ${_sel_disk} для OPKG через /rci/."

        _rw_max="${AEGIS_REATTACH_WAIT:-20}"
        case "$_rw_max" in *[!0-9]*|"") _rw_max=20 ;; esac
        _rw_step="${AEGIS_REATTACH_STEP:-2}"
        case "$_rw_step" in *[!0-9]*|"") _rw_step=2 ;; esac
        _rw_start="$(date +%s 2>/dev/null || printf 0)"
        case "$_rw_start" in *[!0-9]*|"") _rw_start=0 ;; esac
        _rw_el=0
        while :; do
            if pc_ssh_port_open "$PC_HOST" "$PC_PORT"; then
                if [ "$PC_SSH_HOSTKEY_CHANGED" -eq 1 ]; then
                    pc_resolve_changed_known_host "$PC_HOST" "$PC_PORT" "$PC_SSH_LAST_OUT"
                fi
                log_ok "Entware (OPKG) запущен на ${PC_HOST}:${PC_PORT}."
                if [ "$PC_VERIFY_AUTH" -eq 1 ]; then
                    pc_verify_opkg_ssh_stage0 0
                fi
                NDM_PASS=""
                OPKG_PASS=""
                return 0
            fi
            _rw_now="$(date +%s 2>/dev/null || printf 0)"
            case "$_rw_now" in *[!0-9]*|"") _rw_now=0 ;; esac
            if [ "$_rw_start" -gt 0 ] && [ "$_rw_now" -ge "$_rw_start" ]; then
                _rw_el=$((_rw_now - _rw_start))
            fi
            if [ "$_rw_el" -ge "$_rw_max" ]; then
                break
            fi
            sleep "$_rw_step"
            if [ "$_rw_start" -eq 0 ] || [ "$_rw_now" -lt "$_rw_start" ]; then
                _rw_el=$((_rw_el + _rw_step))
            fi
        done
        log_warn "Существующий Entware не поднял SSH — выполняю чистую установку через install/..."
    fi

    # Sub-branch B2 — Fresh Entware Deployment
    pc_rci_parse_one "mkdir ${_sel_disk}/install" "${PC_BOOT_TMP}/mkdir_inst.json" || true

    _b2_triggered=0
    _url_host="$(pc_url_host "$PC_HOST")"
    _ftp_port="${AEGIS_FTP_PORT:-21}"

    # Delivery 1 — FTP upload into <DISK>/install/ (skipped for storage: or AEGIS_SKIP_FTP=1)
    if [ "$_sel_disk" != "storage:" ] && [ "${AEGIS_SKIP_FTP:-0}" != "1" ] && [ -n "$_ftp_vol" ]; then
        _ftp_cfg="${PC_BOOT_TMP}/ftp.cfg"
        : > "$_ftp_cfg"
        chmod 600 "$_ftp_cfg"
        printf 'user = "%s:%s"\n' "$(pc_json_escape "$NDM_LOGIN")" "$(pc_json_escape "$NDM_PASS")" > "$_ftp_cfg"

        if curl --noproxy '*' -fsS -I -K "$_ftp_cfg" --connect-timeout 3 --max-time 6 \
            "ftp://${_url_host}:${_ftp_port}/" >/dev/null 2>&1; then
            log_info "FTP роутера доступен — скачиваю архив Entware (${_tar_name})..."
            _tar_file="${PC_BOOT_TMP}/${_tar_name}"
            case "$_tar_url" in
                http://127.0.0.1*|http://localhost*)
                    curl --noproxy '*' -fsSL --max-time 120 -o "$_tar_file" "$_tar_url" \
                        || die "Не удалось скачать архив Entware (${_tar_url})."
                    ;;
                *)
                    curl -fsSL --proto '=https' --tlsv1.2 --max-time 120 -o "$_tar_file" "$_tar_url" \
                        || die "Не удалось скачать архив Entware (${_tar_url})."
                    ;;
            esac

            _min_tar="${AEGIS_MIN_TAR_BYTES:-1000000}"
            case "$_min_tar" in *[!0-9]*|"") _min_tar=1000000 ;; esac
            _tar_bytes="$(wc -c < "$_tar_file" | tr -d '[:space:]')"
            case "$_tar_bytes" in *[!0-9]*|"") _tar_bytes=0 ;; esac
            if [ "$_tar_bytes" -lt "$_min_tar" ] || [ "$_tar_bytes" -gt 25000000 ]; then
                die "Некорректный размер архива ${_tar_name}: ${_tar_bytes} байт (ожидалось ${_min_tar}..25000000)."
            fi
            if ! tar -ztf "$_tar_file" > "${PC_BOOT_TMP}/tar.list" 2>/dev/null \
               || ! grep -Eq '^(\./)?etc/init\.d/doinstall$' "${PC_BOOT_TMP}/tar.list" \
               || ! grep -Eq '^(\./)?bin/install$' "${PC_BOOT_TMP}/tar.list"; then
                die "Архив ${_tar_name} повреждён или не содержит etc/init.d/doinstall и bin/install."
            fi

            log_info "Загружаю ${_tar_name} на ${_sel_disk}/install/ по FTP..."
            if curl --noproxy '*' -fsS -K "$_ftp_cfg" --ftp-create-dirs --max-time 60 \
                -T "$_tar_file" "ftp://${_url_host}:${_ftp_port}/${_ftp_vol}/install/${_tar_name}" >/dev/null 2>&1; then
                pc_rci_parse_one "ls ${_sel_disk}/install" "${PC_BOOT_TMP}/ls_inst.json" || true
                if pc_rci_ls_has_entry "${PC_BOOT_TMP}/ls_inst.json" "$_tar_name"; then
                    log_ok "Архив ${_tar_name} загружен и подтверждён в ${_sel_disk}/install/."
                    pc_rci_parse_one "no opkg disk" "${PC_BOOT_TMP}/no_disk.json" || true
                    sleep 1
                    pc_rci_parse_one "opkg disk ${_sel_disk}/" "${PC_BOOT_TMP}/set_disk.json" \
                        || die "Не удалось запустить распаковку Entware (opkg disk ${_sel_disk}/)."
                    _b2_triggered=1
                else
                    log_warn "Файл ${_tar_name} не обнаружен в ${_sel_disk}/install/ после FTP — перехожу на онлайн-установку NDMS."
                fi
            else
                log_warn "Не удалось загрузить архив по FTP — перехожу на онлайн-установку NDMS."
            fi
        fi
        : > "$_ftp_cfg"
    fi

    # Delivery 2 — Native NDMS Online URL Install over HTTP /rci/
    if [ "$_b2_triggered" -eq 0 ]; then
        log_info "Запускаю установку Entware на ${_sel_disk}/ силами NDMS (${_tar_name})..."
        pc_rci_parse_one "no opkg disk" "${PC_BOOT_TMP}/no_disk.json" || true
        sleep 1
        pc_rci_parse_one "opkg disk ${_sel_disk}/ ${_tar_url}" "${PC_BOOT_TMP}/set_disk.json" \
            || die "Не удалось запустить онлайн-установку Entware (opkg disk ${_sel_disk}/ ${_tar_url})."
    fi

    # Readiness Poll (up to AEGIS_INSTALL_TIMEOUT, default 150s, 3s step, wall-clock bounded)
    _inst_max="${AEGIS_INSTALL_TIMEOUT:-150}"
    case "$_inst_max" in *[!0-9]*|"") _inst_max=150 ;; esac
    _inst_step="${AEGIS_INSTALL_POLL_STEP:-3}"
    case "$_inst_step" in *[!0-9]*|"") _inst_step=3 ;; esac
    _inst_start="$(date +%s 2>/dev/null || printf 0)"
    case "$_inst_start" in *[!0-9]*|"") _inst_start=0 ;; esac
    _inst_el=0
    _inst_ready=0
    _kh_cleared=0
    _b2_hk_changed=0
    _b2_hk_out=""

    log_info "Ожидаю завершения распаковки Entware и запуска SSH на ${PC_HOST}:${PC_PORT} (до ${_inst_max}с)..."
    while :; do
        pc_print_log_progress
        _poll_json="${PC_BOOT_TMP}/ls_poll.json"
        if pc_rci_parse_one "ls ${_sel_disk}/etc/init.d" "$_poll_json" \
           && pc_rci_ls_has_entry "$_poll_json" "rc.unslung" \
           && pc_rci_ls_has_entry "$_poll_json" "S51dropbear" \
           && ! pc_rci_ls_has_entry "$_poll_json" "doinstall"; then
            if [ "$_kh_cleared" -eq 0 ]; then
                pc_clear_known_host "$PC_HOST" "$PC_PORT"
                _kh_cleared=1
            fi
            if pc_ssh_port_open "$PC_HOST" "$PC_PORT"; then
                _b2_hk_changed="$PC_SSH_HOSTKEY_CHANGED"
                _b2_hk_out="$PC_SSH_LAST_OUT"
                _inst_ready=1
                break
            fi
        fi
        _inst_now="$(date +%s 2>/dev/null || printf 0)"
        case "$_inst_now" in *[!0-9]*|"") _inst_now=0 ;; esac
        if [ "$_inst_start" -gt 0 ] && [ "$_inst_now" -ge "$_inst_start" ]; then
            _inst_el=$((_inst_now - _inst_start))
        fi
        if [ "$_inst_el" -ge "$_inst_max" ]; then
            break
        fi
        sleep "$_inst_step"
        if [ "$_inst_start" -eq 0 ] || [ "$_inst_now" -lt "$_inst_start" ]; then
            _inst_el=$((_inst_el + _inst_step))
        fi
    done

    if [ "$_inst_ready" -ne 1 ]; then
        die "Истёк таймаут ожидания установки Entware (${_inst_max}с). Проверьте системный журнал роутера и повторите попытку."
    fi

    pc_rci_post "/rci/" '[{"parse":"opkg initrc /opt/etc/init.d/rc.unslung"},{"parse":"system configuration save"}]' "${PC_BOOT_TMP}/save.json" \
        || log_warn "Не удалось сохранить opkg initrc через /rci/ — проверьте настройки OPKG в веб-интерфейсе."
    if [ "$_b2_hk_changed" -eq 1 ]; then
        pc_resolve_changed_known_host "$PC_HOST" "$PC_PORT" "$_b2_hk_out"
    fi
    log_ok "Entware (OPKG) установлен и запущен на ${PC_HOST}:${PC_PORT}! Пароль SSH для root по умолчанию: keenetic"
    if [ "$PC_VERIFY_AUTH" -eq 1 ]; then
        _va_fresh_entware=1
        pc_verify_opkg_ssh_stage0 "$_va_fresh_entware"
    fi
    NDM_PASS=""
    OPKG_PASS=""
    return 0
}

# ---------------------------------------------------------------------------
# CLI Argument Parser & Entrypoint
# ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
        --pc-bootstrap-opkg)
            PC_BOOTSTRAP_OPKG=1
            ;;
        --host)
            [ $# -ge 2 ] || die "Для --host требуется адрес роутера."
            PC_HOST="$2"
            shift
            ;;
        --host=*)
            PC_HOST="${1#--host=}"
            ;;
        --port)
            [ $# -ge 2 ] || die "Для --port требуется номер порта."
            PC_PORT="$2"
            shift
            ;;
        --port=*)
            PC_PORT="${1#--port=}"
            ;;
        --disk)
            [ $# -ge 2 ] || die "Для --disk требуется имя раздела."
            PC_DISK="$2"
            shift
            ;;
        --disk=*)
            PC_DISK="${1#--disk=}"
            ;;
        --force-opkg-install)
            PC_FORCE_INSTALL=1
            ;;
        --verify-auth)
            PC_VERIFY_AUTH=1
            ;;
        --out-opkg-pass)
            [ $# -ge 2 ] || die "Для --out-opkg-pass требуется путь к файлу."
            PC_OUT_OPKG_PASS="$2"
            shift
            ;;
        --out-opkg-pass=*)
            PC_OUT_OPKG_PASS="${1#--out-opkg-pass=}"
            ;;
        --out-host-file)
            [ $# -ge 2 ] || die "Для --out-host-file требуется путь к файлу."
            PC_OUT_HOST_FILE="$2"
            shift
            ;;
        --out-host-file=*)
            PC_OUT_HOST_FILE="${1#--out-host-file=}"
            ;;
        --out-port-file)
            [ $# -ge 2 ] || die "Для --out-port-file требуется путь к файлу."
            PC_OUT_PORT_FILE="$2"
            shift
            ;;
        --out-port-file=*)
            PC_OUT_PORT_FILE="${1#--out-port-file=}"
            ;;
        --lazy)
            MODE="lazy"
            ;;
        --guided)
            MODE="guided"
            ;;
        --two-phase)
            TWO_PHASE=1
            ;;
        --stage1)
            STAGE1=1
            ;;
        --wait-stdin-verdict)
            WAIT_STDIN_VERDICT=1
            ;;
        --commit)
            ACTION="commit"
            ;;
        --abort)
            ACTION="abort"
            ;;
        --bundle)
            [ $# -ge 2 ] || die "Для --bundle требуется путь к файлу."
            BUNDLE_PATH="$2"
            shift
            ;;
        --skip-key-probe)
            AEGIS_SKIP_KEY_PROBE=1
            ;;
        -h|--help)
            usage
            exit 0
            ;;
        *)
            die "Неизвестный параметр: $1"
            ;;
    esac
    shift
done

if [ "$PC_BOOTSTRAP_OPKG" -eq 1 ]; then
    run_pc_bootstrap_opkg
    exit 0
fi

acquire_lock
init_workdir

case "$ACTION" in
    commit)
        do_commit
        exit 0
        ;;
    abort)
        do_abort
        exit 0
        ;;
esac

_main_rc=0
run_stage1 || _main_rc=$?
if [ "$_main_rc" -eq 20 ]; then
    exit 20
elif [ "$_main_rc" -ne 0 ]; then
    exit "$_main_rc"
fi

# Phase-2 dispatch depending on CLI mode
if [ "$TWO_PHASE" -eq 1 ] && [ "$STAGE1" -eq 1 ]; then
    # Hand off armed canary + running XKeen to caller's Phase-2 (--commit / --abort)
    CANARY_HANDOFF=1
    CONFIGS_SWAPPED=0
    [ -n "$PROBE_WAN_IP" ] && printf '__AEGIS_WAN_IP__=%s\n' "$PROBE_WAN_IP"
    [ -n "$PROBE_VPN_IP" ] && printf '__AEGIS_VPN_IP__=%s\n' "$PROBE_VPN_IP"
    printf '__AEGIS_STAGE1_OK__\n'
    exit 0
fi

if [ "$WAIT_STDIN_VERDICT" -eq 1 ]; then
    [ -n "$PROBE_WAN_IP" ] && printf '__AEGIS_WAN_IP__=%s\n' "$PROBE_WAN_IP"
    [ -n "$PROBE_VPN_IP" ] && printf '__AEGIS_VPN_IP__=%s\n' "$PROBE_VPN_IP"
    printf '__AEGIS_STAGE1_OK__\n'
    _verdict_file="${WORK}/verdict.line"
    _vr_rc=0
    read_line_with_timeout "$AEGIS_STDIN_TIMEOUT" "$_verdict_file" "stdin" || _vr_rc=$?
    _verdict=""
    if [ "$_vr_rc" -eq 0 ]; then
        _verdict="$(tr -d '\r\n \t' < "$_verdict_file")"
    fi
    if [ "$_verdict" = "COMMIT" ]; then
        do_commit
        exit 0
    else
        log_warn "Подтверждение COMMIT не получено (verdict='${_verdict}', rc=${_vr_rc}) — выполняю откат!"
        do_abort
        exit 1
    fi
fi

# Direct SSH / Termius (--lazy --bundle <path>) or --guided interactive confirmation
if [ "$MODE" = "guided" ]; then
    printf 'Проверьте 1 сайт РФ и 1 сайт через VPN (предохранитель %sс). Работает? [y/N]: ' "$AEGIS_CANARY_SECONDS" >&2
else
    printf 'XKeen запущен (предохранитель %sс). Проверьте сайты и введите y (или да) для подтверждения [y/N] (Ctrl-C — откат): ' "$AEGIS_CANARY_SECONDS" >&2
fi

_conf_file="${WORK}/confirm.line"
_conf_src="stdin"
if [ ! -t 0 ] && can_open_tty; then
    _conf_src="tty"
fi
_conf_start="$(date +%s 2>/dev/null || printf '0')"
_conf_empty_skips=0
while :; do
    _conf_cur="$(date +%s 2>/dev/null || printf '0')"
    case "${_conf_start}:${_conf_cur}" in
        *[!0-9:]*) _conf_rem="$AEGIS_CANARY_SECONDS" ;;
        *)
            _conf_used=$((_conf_cur - _conf_start))
            [ "$_conf_used" -lt 0 ] && _conf_used=0
            _conf_rem=$((AEGIS_CANARY_SECONDS - _conf_used))
            ;;
    esac
    if [ "$_conf_rem" -le 0 ]; then
        log_warn "Истёк таймаут подтверждения — выполняю откат."
        do_abort
        exit 1
    fi
    _conf_rc=0
    read_line_with_timeout "$_conf_rem" "$_conf_file" "$_conf_src" || _conf_rc=$?
    if [ "$_conf_rc" -ne 0 ]; then
        log_warn "Истёк таймаут или закрыт ввод — выполняю откат."
        do_abort
        exit 1
    fi
    _conf_ans="$(tr -d '\r\n \t' < "$_conf_file")"
    if [ "$MODE" = "guided" ]; then
        case "$_conf_ans" in
            y|Y|[Yy][Ee][Ss]|д|Д|да|ДА|Да|дА|COMMIT)
                do_commit
                exit 0
                ;;
            *)
                log_warn "Подтверждение не получено — выполняю откат."
                do_abort
                exit 1
                ;;
        esac
    else
        case "$_conf_ans" in
            y|Y|[Yy][Ee][Ss]|д|Д|да|ДА|Да|дА|COMMIT)
                do_commit
                exit 0
                ;;
            "")
                _conf_empty_skips=$((_conf_empty_skips + 1))
                if [ "$_conf_empty_skips" -gt 5 ]; then
                    log_warn "Подтверждение не получено — выполняю откат."
                    do_abort
                    exit 1
                fi
                printf 'Пустой Enter проигнорирован — проверьте сайты и введите y (или да) [y/N]: ' >&2
                continue
                ;;
            *)
                log_warn "Запрошен откат."
                do_abort
                exit 1
                ;;
        esac
    fi
done
