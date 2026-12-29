#!/bin/sh
# Aegis One-Shot XKeen (Xray) setup script for Keenetic / Netcraze (Entware/OPKG).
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
STTY_ECHO_OFF=0
CANARY_ARMED_BY_US=0
CANARY_HANDOFF=0
CLEANUP_DONE=0
PROBE_XRAY_PID=""
PROBE_VPN_IP=""
RLT_CHILD_PID=""
PRERUN_WAS_INSTALLED="false"
PRERUN_HAD_XKEEN_JSON="false"

MODE="lazy"
ACTION="run"
TWO_PHASE=0
STAGE1=0
WAIT_STDIN_VERDICT=0
BUNDLE_PATH=""

BUNDLE_PARSED=0
BUNDLE_FMT=""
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
    if pidof xray >/dev/null 2>&1 || [ -s "${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" ]; then
        rm -f "${AEGIS_TMP}/.xkeen/ready" "${AEGIS_OPT}/etc/ndm/schedule.d/00-xkeen-hotspot-sync.sh" 2>/dev/null || true
        if [ -e "${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" ]; then
            : > "${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" 2>/dev/null || true
        fi
        killall -9 xray >/dev/null 2>&1 || true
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
        wait "$PROBE_XRAY_PID" 2>/dev/null || true
        PROBE_XRAY_PID=""
    fi

    if [ -n "$RLT_CHILD_PID" ]; then
        kill "$RLT_CHILD_PID" 2>/dev/null || true
        kill -9 "$RLT_CHILD_PID" 2>/dev/null || true
        wait "$RLT_CHILD_PID" 2>/dev/null || true
        RLT_CHILD_PID=""
    fi

    if [ "$CANARY_ARMED_BY_US" -eq 1 ] && [ "$CANARY_HANDOFF" -eq 0 ]; then
        disarm_canary
        scrub_tree "$STATE_DIR"
        if [ -x "${AEGIS_OPT}/bin/aegis-xkeen-rollback" ]; then
            "${AEGIS_OPT}/bin/aegis-xkeen-rollback" >/dev/null 2>&1 || stop_xkeen_sync
        else
            stop_xkeen_sync
        fi
    fi

    if [ "$WORK_CREATED" -eq 1 ]; then
        scrub_tree "$WORK"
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

# Strict POSIX single-line read with timeout (0=line read, 1=EOF, 2=timeout)
read_line_with_timeout() {
    _rlt_sec="$1"
    _rlt_out="$2"
    _rlt_src="${3:-stdin}"
    : > "$_rlt_out"
    _rlt_stat="${WORK}/rlt.stat.$$"
    rm -f "$_rlt_stat"

    if [ "$_rlt_src" = "tty" ] && [ -r /dev/tty ]; then
        exec 3</dev/tty
    else
        exec 3<&0
    fi

    (
        if IFS= read -r _rlt_line <&3; then
            printf '%s\n' "$_rlt_line" > "$_rlt_out"
            printf 'OK\n' > "$_rlt_stat"
        else
            if [ -n "${_rlt_line:-}" ]; then
                printf '%s\n' "$_rlt_line" > "$_rlt_out"
                printf 'OK\n' > "$_rlt_stat"
            else
                printf 'EOF\n' > "$_rlt_stat"
            fi
        fi
    ) >/dev/null 2>&1 &
    RLT_CHILD_PID=$!
    exec 3<&-

    _rlt_elapsed=0
    while :; do
        if [ -f "$_rlt_stat" ]; then
            _rlt_res="$(cat "$_rlt_stat" 2>/dev/null || true)"
            wait "$RLT_CHILD_PID" 2>/dev/null || true
            RLT_CHILD_PID=""
            rm -f "$_rlt_stat"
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
    rm -f "$_rlt_stat"
    return 2
}

ask_consent() {
    _ac_prompt="$1"
    printf '%s [y/N]: ' "$_ac_prompt" >&2
    _ac_ans=""
    if [ -t 0 ]; then
        IFS= read -r _ac_ans || _ac_ans=""
    elif [ -r /dev/tty ]; then
        IFS= read -r _ac_ans </dev/tty || _ac_ans=""
    else
        IFS= read -r _ac_ans || _ac_ans=""
    fi
    case "$_ac_ans" in
        y|Y|yes|YES|д|Д|да|ДА) return 0 ;;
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
        http://127.0.0.1:*)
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
            00_observatory.json|02_dns.json|03_inbounds.json|04_outbounds.json|05_routing.json|xkeen.json|aegis-xkeen-update.sh)
                ;;
            *)
                die "Неизвестный файл в пакете Aegis (отклонён): ${_dvb_fn}"
                ;;
        esac
        jq -er --arg k "$_dvb_fn" '.files[$k] | strings' "$_dvb_json" > "${_dvb_fdir}/${_dvb_fn}" \
            || die "Содержимое файла ${_dvb_fn} в пакете должно быть строкой."
        case "$_dvb_fn" in
            04_outbounds.json|xkeen.json) chmod 600 "${_dvb_fdir}/${_dvb_fn}" ;;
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
    log_ok "Пакет Aegis проверен (SHA-256 OK, режим: ${BUNDLE_INBOUND}, охват: ${BUNDLE_SCOPE})."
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
        log_fail "Отсутствует модуль ядра ${_crm_mod}.ko. Установите компонент «Модули ядра подсистемы Netfilter» в веб-интерфейсе (Управление -> Параметры системы -> Изменить набор компонентов; при скрытии включите «Протокол IPv6») и перезагрузите роутер."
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
        _rext_tok="$(jq -r '.xkeen.rci_token // empty' "$_rext_f" 2>/dev/null || true)"
        if [ -n "$_rext_tok" ] && is_valid_rci_token "$_rext_tok"; then
            RCI_TOKEN="$_rext_tok"
        fi
        _rext_pol="$(jq -r '.xkeen.policy_name // .xkeen.policy // empty' "$_rext_f" 2>/dev/null || true)"
        if [ -n "$_rext_pol" ]; then
            POLICY_NAME="$_rext_pol"
        fi
    fi
}

parse_ndms_version_parts() {
    _pnv_raw="$1"
    NDMS_MAJOR="$(printf '%s' "$_pnv_raw" | awk -F. '{print $1}' | tr -cd '0-9')"
    NDMS_MINOR="$(printf '%s' "$_pnv_raw" | awk -F. '{print $2}' | tr -cd '0-9')"
    [ -n "$NDMS_MAJOR" ] || NDMS_MAJOR=0
    [ -n "$NDMS_MINOR" ] || NDMS_MINOR=0
}

extract_rci_token_from_ndmc() {
    _ert_out="$1"
    _ert_val="$(printf '%s\n' "$_ert_out" | awk '
        /[Vv]alue[[:space:]]*:/ {
            sub(/^[^:]*:[[:space:]]*/, "", $0)
            gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
            print $0
            exit
        }
    ')"
    if [ -z "$_ert_val" ]; then
        _ert_val="$(printf '%s\n' "$_ert_out" | awk '
            /^[[:space:]]*[A-Za-z0-9._~+\/=-]{16,}[[:space:]]*$/ {
                gsub(/^[[:space:]]+|[[:space:]]+$/, "", $0)
                print $0
                exit
            }
        ')"
    fi
    printf '%s' "$_ert_val"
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

    # (2) NDMS >= 4.0, hard-block 5.1.9 & 4.3.10, NDMS >= 5.2 RCI token bootstrap
    if [ -n "$NDMS_RELEASE" ]; then
        case "$NDMS_RELEASE" in
            5.1.9|5.1.9.*|4.3.10|4.3.10.*)
                log_fail "Прошивка NDMS ${NDMS_RELEASE} заблокирована (дефект авторизации RCI; токен создать невозможно). Обновите прошивку роутера."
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
            log_info "NDMS >= 5.2 требует RCI-токен (HTTP ${_p1_code}); генерация через ndmc..."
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
                log_warn "Доступно мало ОЗУ ($((_p5_avl / 1024)) МБ); базы Aegis компактны (~61 КБ)."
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
    # (7) Netfilter kernel modules
    KVER="$(get_kernel_release)"
    check_required_module "xt_comment" "fatal" || true
    if [ "$BUNDLE_INBOUND" = "hybrid" ] || [ "$BUNDLE_INBOUND" = "tproxy" ]; then
        check_required_module "xt_TPROXY" "fatal" || true
        check_required_module "xt_socket" "fatal" || true
    fi
    check_required_module "xt_multiport" "warn" || true
    check_required_module "xt_dscp" "warn" || true

    # (8) Ports: hybrid never touches 443; tproxy requires SSL port != 443; check 1181/1191
    if [ "$BUNDLE_INBOUND" = "tproxy" ]; then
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
            log_ok "Режим TProxy: HTTPS-порт роутера (${_p8_ssl_port}) не конфликтует с 443."
        fi
    else
        log_ok "Режим ${BUNDLE_INBOUND}: порт 443 админки роутера не затрагивается."
    fi

    _p8_listeners=""
    if command -v ss >/dev/null 2>&1; then
        _p8_listeners="$(ss -lntup 2>/dev/null || true)"
    elif command -v netstat >/dev/null 2>&1; then
        _p8_listeners="$(netstat -lntup 2>/dev/null || true)"
    fi
    _p8_bad=0
    for _p8_port in 1181 1191; do
        _p8_hit="$(printf '%s\n' "$_p8_listeners" | grep -E "[:.]${_p8_port}([[:space:]]|$)" | grep -vi 'xray' || true)"
        if [ -n "$_p8_hit" ]; then
            log_fail "Порт ${_p8_port} занят другим процессом (не xray): ${_p8_hit}"
            PREFLIGHT_FAILS=$((PREFLIGHT_FAILS + 1))
            _p8_bad=1
        fi
    done
    if [ "$_p8_bad" -eq 0 ]; then
        log_ok "Порты 1181 и 1191 свободны или принадлежат xray."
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
        log_ok "Конфликтующий geoipset не обнаружен."
    fi

    if [ -f "${AEGIS_OPT}/etc/xkeen/xkeen.json" ] && ! is_mode_0600 "${AEGIS_OPT}/etc/xkeen/xkeen.json"; then
        log_warn "${AEGIS_OPT}/etc/xkeen/xkeen.json имеет права не 0600 — исправим при слиянии."
    fi
}

install_missing_opkg_pkgs() {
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
    printf '{}\n' > "$_ejt_base"
    if [ -s "$_ejt_f" ] && jq -e 'type == "object"' "$_ejt_f" >/dev/null 2>&1; then
        _ejt_src="$_ejt_f"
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

install_xkeen_and_xray_if_needed() {
    if [ -x "${AEGIS_OPT}/sbin/xkeen" ] && [ -x "${AEGIS_OPT}/sbin/xray" ] \
       && "${AEGIS_OPT}/sbin/xray" version >/dev/null 2>&1; then
        log_ok "XKeen и Xray уже установлены — повторная установка не требуется."
        ensure_xkeen_json_token
        return 0
    fi

    log_info "Установка XKeen и стабильного Xray (без install.sh и сторонних зеркал)..."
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

    # Resolve latest stable Xray release tag (vX.Y.Z, never pre-release)
    _ix_xrel="${WORK}/xray_rel.json"
    curl_fetch_tls "$AEGIS_XRAY_RELEASE_API" "$_ix_xrel" \
        || die "Не удалось получить стабильную версию Xray (${AEGIS_XRAY_RELEASE_API})."
    _ix_xtag="$(jq -r '.tag_name // empty' "$_ix_xrel" 2>/dev/null || true)"
    printf '%s\n' "$_ix_xtag" | grep -Eq '^v?[0-9]+\.[0-9]+\.[0-9]+$' \
        || die "Некорректный тег стабильного релиза Xray: ${_ix_xtag}"

    ensure_xkeen_json_token

    XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -i auto \
        cores=xray xray="$_ix_xtag" geo=off geoipset=off cron=off autostart=off </dev/null \
        || die "xkeen -i auto завершился с ошибкой."

    if [ ! -x "${AEGIS_OPT}/sbin/xray" ] || ! "${AEGIS_OPT}/sbin/xray" version >/dev/null 2>&1; then
        die "После установки Xray неработоспособен."
    fi

    log_ok "XKeen и стабильный Xray (${_ix_xtag}) установлены."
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
            curl --noproxy '*' --socks5-hostname "127.0.0.1:${_pvk_p}" -fsSL \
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
            curl --noproxy '*' --socks5-hostname "127.0.0.1:${_pvk_p}" -fsSL \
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
                if curl --noproxy '*' --socks5-hostname "127.0.0.1:${_pvk_p}" -fsSL \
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
    mkdir -p "${_cab_dir}/xray_configs" "${_cab_dir}/xray_dat"
    chmod 700 "$_cab_dir" "${_cab_dir}/xray_configs" "${_cab_dir}/xray_dat"

    _cab_was_inst="$PRERUN_WAS_INSTALLED"

    _cab_was_run="false"
    if pidof xray >/dev/null 2>&1; then
        _cab_was_run="true"
    fi

    _cab_was_auto="false"
    if [ -f "${AEGIS_OPT}/etc/init.d/S05xkeen" ] \
       && grep -q '^start_auto="on"' "${AEGIS_OPT}/etc/init.d/S05xkeen" 2>/dev/null; then
        _cab_was_auto="true"
    fi

    if [ -d "${AEGIS_OPT}/etc/xray/configs" ]; then
        for _cab_cf in "${AEGIS_OPT}/etc/xray/configs/"*; do
            [ -e "$_cab_cf" ] || continue
            cp -p "$_cab_cf" "${_cab_dir}/xray_configs/"
        done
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
        --argjson was_installed "$_cab_was_inst" \
        --argjson was_running "$_cab_was_run" \
        --argjson was_autostart "$_cab_was_auto" \
        --argjson had_xkeen_json "$_cab_had_xj" \
        --argjson had_crontab "$_cab_had_cron" \
        --argjson had_updater "$_cab_had_upd" \
        --argjson had_site_dat "$_cab_had_site" \
        --argjson had_ip_dat "$_cab_had_ip" \
        '{
            timestamp: $ts,
            was_installed: $was_installed,
            was_running: $was_running,
            was_autostart: $was_autostart,
            had_xkeen_json: $had_xkeen_json,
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
export PATH

SNAP_NAME="\${1:-latest}"
BROOT="\${AEGIS_OPT}/backups/aegis-xkeen"
SNAP="\${BROOT}/\${SNAP_NAME}"
[ -d "\$SNAP" ] || { echo "aegis-xkeen-rollback: резервная копия не найдена: \$SNAP" >&2; exit 1; }

# 1. Disarm canary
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

# 2. Synchronously stop XKeen and clear dirty firewall markers
if [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
    XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -stop >/dev/null 2>&1 || true
elif [ -x "\${AEGIS_OPT}/etc/init.d/S05xkeen" ]; then
    "\${AEGIS_OPT}/etc/init.d/S05xkeen" stop >/dev/null 2>&1 || true
fi
if pidof xray >/dev/null 2>&1 || [ -s "\${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" ]; then
    rm -f "\${AEGIS_TMP}/.xkeen/ready" "\${AEGIS_OPT}/etc/ndm/schedule.d/00-xkeen-hotspot-sync.sh" 2>/dev/null || true
    [ -e "\${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" ] && : > "\${AEGIS_OPT}/etc/ndm/netfilter.d/proxy.sh" 2>/dev/null || true
    killall -9 xray >/dev/null 2>&1 || true
    [ -x "\${AEGIS_OPT}/sbin/xkeen" ] && XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -stop >/dev/null 2>&1 || true
fi

# 3. Restore Xray configs
mkdir -p "\${AEGIS_OPT}/etc/xray/configs"
for _f in "\${AEGIS_OPT}/etc/xray/configs/"*.json; do
    [ -e "\$_f" ] || continue
    rm -f "\$_f"
done
if [ -d "\${SNAP}/xray_configs" ]; then
    for _f in "\${SNAP}/xray_configs/"*; do
        [ -e "\$_f" ] || continue
        cp -p "\$_f" "\${AEGIS_OPT}/etc/xray/configs/"
    done
    [ -f "\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json" ] && chmod 600 "\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json"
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

# 7. Restore autostart and running state per manifest
WAS_RUN="false"
WAS_AUTO="false"
if [ -f "\${SNAP}/manifest.json" ] && command -v jq >/dev/null 2>&1; then
    WAS_RUN="\$(jq -r '.was_running // false' "\${SNAP}/manifest.json" 2>/dev/null || printf 'false')"
    WAS_AUTO="\$(jq -r '.was_autostart // false' "\${SNAP}/manifest.json" 2>/dev/null || printf 'false')"
fi

if [ "\$WAS_AUTO" = "false" ] && [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
    XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -auto off >/dev/null 2>&1 || true
fi

if [ "\$WAS_RUN" = "true" ] && [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
    if XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -xtest >/dev/null 2>&1; then
        XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -start >/dev/null 2>&1 || true
        echo "Откат выполнен: прежние конфиги восстановлены, XKeen перезапущен." >&2
    else
        echo "Откат выполнен: конфиги восстановлены, но xkeen -xtest вернул ошибку (XKeen оставлен остановленным)." >&2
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
export PATH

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

SECRETS_FILE="\${DTMP}/secrets.lst"
RAW_OUT="\${DTMP}/report.raw"
: > "\$SECRETS_FILE"
: > "\$RAW_OUT"
chmod 600 "\$SECRETS_FILE" "\$RAW_OUT"

# Collect dynamic literal secrets to redact (tokens, UUIDs, keys, VPS IPs/domains, paths)
XF="\${AEGIS_OPT}/etc/xkeen/xkeen.json"
OUTB="\${AEGIS_OPT}/etc/xray/configs/04_outbounds.json"
RCI_TOK=""
POL_NAME="xkeen"

if [ -s "\$XF" ] && command -v jq >/dev/null 2>&1; then
    RCI_TOK="\$(jq -r '.xkeen.rci_token // empty' "\$XF" 2>/dev/null || true)"
    case "\$RCI_TOK" in
        ""|*[!A-Za-z0-9._~+/=-]*) RCI_TOK="" ;;
    esac
    _pn="\$(jq -r '.xkeen.policy_name // .xkeen.policy // empty' "\$XF" 2>/dev/null || true)"
    [ -n "\$_pn" ] && POL_NAME="\$_pn"
    [ -n "\$RCI_TOK" ] && printf '%s\n' "\$RCI_TOK" >> "\$SECRETS_FILE"
    _ghp="\$(jq -r '.xkeen.gh_proxy // empty' "\$XF" 2>/dev/null || true)"
    [ -n "\$_ghp" ] && printf '%s\n' "\$_ghp" >> "\$SECRETS_FILE"
fi

if [ -s "\$OUTB" ] && command -v jq >/dev/null 2>&1; then
    jq -r '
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
        ] | map(select(
            type == "string"
            and length >= 3
            and . != "/"
            and . != "none"
            and . != "auto"
            and . != "127.0.0.1"
            and . != "tcp"
            and . != "udp"
            and . != "tls"
            and . != "raw"
            and . != "xhttp"
            and . != "reality"
            and . != "packet-up"
            and . != "stream-up"
            and . != "stream-one"
            and . != "chrome"
            and . != "firefox"
            and . != "safari"
        )) | unique | sort_by(-length)[]
    ' "\$OUTB" 2>/dev/null >> "\$SECRETS_FILE" || true
fi

# RCI helper strictly via 0600 curl -K (never X-Ndma-Tkn in argv)
RCI_CFG="\${DTMP}/rci.curl"
: > "\$RCI_CFG"
chmod 600 "\$RCI_CFG"
[ -n "\$RCI_TOK" ] && printf 'header = "X-Ndma-Tkn: %s"\n' "\$RCI_TOK" > "\$RCI_CFG"

diag_rci() {
    curl --noproxy '*' -ksS --connect-timeout 2 --max-time 5 -K "\$RCI_CFG" -o "\$2" -w '%{http_code}' "\${AEGIS_RCI_BASE}\$1" 2>/dev/null || printf '000'
}

{
    echo "=== AEGIS XKEEN DIAGNOSTIC (READ-ONLY, SECRET-REDACTED) ==="
    echo ""
    echo "[H1] Сервис XKeen / S05xkeen / Автозапуск"
    if [ -x "\${AEGIS_OPT}/sbin/xkeen" ]; then
        XKEEN_FOREGROUND=1 "\${AEGIS_OPT}/sbin/xkeen" -status 2>&1 || true
    else
        echo "xkeen: отсутствует"
    fi
    echo "xray_pid: \$(pidof xray 2>/dev/null || printf 'stopped')"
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
    KVER="\$([ -r "\$AEGIS_KERNEL_RELEASE_FILE" ] && tr -d '\r\n ' < "\$AEGIS_KERNEL_RELEASE_FILE" || uname -r)"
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
    if [ -s "$_mxj_f" ] && jq -e 'type == "object"' "$_mxj_f" >/dev/null 2>&1; then
        cp -p "$_mxj_f" "$_mxj_base"
    else
        printf '{}\n' > "$_mxj_base"
    fi
    chmod 600 "$_mxj_base"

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
    chmod 600 "${_mxj_f}.tmp.$$"
    jq -e . "${_mxj_f}.tmp.$$" >/dev/null || die "Ошибка слияния xkeen.json."
    mv -f "${_mxj_f}.tmp.$$" "$_mxj_f"

    # Refresh in-memory RCI_TOKEN & POLICY_NAME after merge
    read_existing_xkeen_token
    log_ok "xkeen.json объединён (права 0600, rci_token/policy/gh_proxy сохранены)."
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

    if ! XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -xtest </dev/null >/dev/null 2>&1; then
        log_fail "xkeen -xtest вернул ошибку — выполняю автоматический откат!"
        "${AEGIS_OPT}/bin/aegis-xkeen-rollback" || true
        exit 1
    fi
    log_ok "Конфигурация применена и прошла xkeen -xtest."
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
        XKEEN_FOREGROUND=1 "${_scw_opt}/sbin/xkeen" -stop || "${_scw_opt}/etc/init.d/S05xkeen" stop || true
        if pidof xray >/dev/null 2>&1 || [ -s "${_scw_opt}/etc/ndm/netfilter.d/proxy.sh" ]; then
            rm -f "${_scw_tmp}/.xkeen/ready" "${_scw_opt}/etc/ndm/schedule.d/00-xkeen-hotspot-sync.sh"
            if [ -e "${_scw_opt}/etc/ndm/netfilter.d/proxy.sh" ]; then
                : > "${_scw_opt}/etc/ndm/netfilter.d/proxy.sh"
            fi
            killall -9 xray 2>/dev/null || true
            XKEEN_FOREGROUND=1 "${_scw_opt}/sbin/xkeen" -stop || true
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
        --arg inbound "$BUNDLE_INBOUND" \
        --arg scope "$BUNDLE_SCOPE" \
        --arg cron "$BUNDLE_CRON" \
        --arg pubBase "$BUNDLE_PUB_BASE" \
        --arg autoUpdate "$BUNDLE_AUTO_UPDATE" \
        --arg autoStart "$BUNDLE_AUTO_START" \
        '{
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

    if [ -x "${AEGIS_OPT}/etc/init.d/S05crond" ]; then
        "${AEGIS_OPT}/etc/init.d/S05crond" start >/dev/null 2>&1 || true
        log_ok "Автообновление .dat и cron (S05crond) настроены: ${BUNDLE_CRON}."
    elif [ -x "${AEGIS_OPT}/etc/init.d/S10cron" ]; then
        "${AEGIS_OPT}/etc/init.d/S10cron" start >/dev/null 2>&1 || true
        log_ok "Автообновление .dat и cron (S10cron) настроены: ${BUNDLE_CRON}."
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
        if jq -e . "${AEGIS_OPT}/etc/xkeen/xkeen.json" >/dev/null 2>&1; then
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
    load_stage1_state
    if [ -n "$BUNDLE_PATH" ] && [ "$BUNDLE_PARSED" -eq 0 ]; then
        read_bundle_stream
        decode_and_validate_bundle
    fi

    if [ "$BUNDLE_AUTO_UPDATE" = "true" ]; then
        if [ "$MODE" = "guided" ]; then
            if ask_consent "Установить ежедневное автообновление баз Aegis (.dat) через cron?"; then
                install_updater_and_cron
            else
                log_info "Автообновление .dat пропущено."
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
    scrub_tree "$STATE_DIR"
    if [ -x "${AEGIS_OPT}/bin/aegis-xkeen-rollback" ]; then
        "${AEGIS_OPT}/bin/aegis-xkeen-rollback"
    else
        stop_xkeen_sync
        log_warn "XKeen остановлен (резервная копия ещё не создавалась)."
    fi
}

# ---------------------------------------------------------------------------
# Stage 1 Pipeline
# ---------------------------------------------------------------------------
run_stage1() {
    # Record pre-run install state BEFORE install_xkeen_and_xray_if_needed mutates /opt
    PRERUN_WAS_INSTALLED="false"
    [ -x "${AEGIS_OPT}/sbin/xkeen" ] && PRERUN_WAS_INSTALLED="true"
    PRERUN_HAD_XKEEN_JSON="false"
    if [ -f "${AEGIS_OPT}/etc/xkeen/xkeen.json" ]; then
        PRERUN_HAD_XKEEN_JSON="true"
        cp -p "${AEGIS_OPT}/etc/xkeen/xkeen.json" "${WORK}/prerun_xkeen.json"
        chmod 600 "${WORK}/prerun_xkeen.json"
    fi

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
            die "Предпроверка не пройдена (${PREFLIGHT_FAILS} ошибок) — изменения на роутере не вносились."
        fi
        decode_and_validate_bundle
        preflight_checks_7_to_9
        if [ "$PREFLIGHT_FAILS" -gt 0 ]; then
            die "Предпроверка не пройдена (${PREFLIGHT_FAILS} ошибок) — изменения на роутере не вносились."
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
            die "Предпроверка не пройдена (${PREFLIGHT_FAILS} ошибок) — изменения на роутере не вносились."
        fi
        if [ "$MODE" = "guided" ]; then
            ask_consent "Установить пакеты Entware (${MISSING_OPKG_PKGS}) и XKeen?" \
                || die "Отменено пользователем — изменения не вносились."
        fi
        install_missing_opkg_pkgs
        decode_and_validate_bundle
        # Re-run mode-specific checks 7..8 now that bundle inbound mode is known
        preflight_checks_7_to_9
        if [ "$PREFLIGHT_FAILS" -gt 0 ]; then
            die "Предпроверка режима ${BUNDLE_INBOUND} не пройдена."
        fi
    fi

    # Install XKeen + stable Xray if absent (fail-closed)
    install_xkeen_and_xray_if_needed

    # Staged .dat SHA-256 + clean $STAGE_CFG + xray -test + 5s loopback SOCKS5 probe
    PROBE_WAN_IP=""
    stage_dat_and_configs
    probe_vless_key_loopback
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
        ask_consent "Создать бэкап, применить конфиги Aegis и запустить XKeen с предохранителем ${AEGIS_CANARY_SECONDS}с?" \
            || die "Отменено пользователем — конфиги роутера не изменены."
    fi

    # Atomic backup + install rollback & diag helpers + merge xkeen.json + swap + xtest
    create_atomic_backup
    install_rollback_helper
    install_diag_helper
    merge_xkeen_json
    swap_dat_and_configs_and_xtest

    # Blackhole-guarded Policy-First engine
    _rs_prc=0
    ensure_policy_guard || _rs_prc=$?
    if [ "$_rs_prc" -eq 20 ]; then
        log_warn "Создайте политику «${POLICY_NAME}» с провайдером и тестовым устройством в веб-интерфейсе, затем запустите: xkeen -start"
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

    if ! XKEEN_FOREGROUND=1 "${AEGIS_OPT}/sbin/xkeen" -start </dev/null >/dev/null 2>&1; then
        log_fail "Не удалось запустить XKeen — выполняю немедленный откат!"
        do_abort
        exit 1
    fi
    log_ok "XKeen запущен под защитой предохранителя (${AEGIS_CANARY_SECONDS}с)."
    return 0
}

# ---------------------------------------------------------------------------
# CLI Argument Parser & Entrypoint
# ---------------------------------------------------------------------------
while [ $# -gt 0 ]; do
    case "$1" in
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
    printf 'XKeen запущен (предохранитель %sс). Проверьте сайты и нажмите Enter для подтверждения (Ctrl-C — откат): ' "$AEGIS_CANARY_SECONDS" >&2
fi

_conf_file="${WORK}/confirm.line"
_conf_src="stdin"
if [ ! -t 0 ] && [ -r /dev/tty ]; then
    _conf_src="tty"
fi
_conf_rc=0
read_line_with_timeout "$AEGIS_CANARY_SECONDS" "$_conf_file" "$_conf_src" || _conf_rc=$?
if [ "$_conf_rc" -eq 0 ]; then
    _conf_ans="$(tr -d '\r\n \t' < "$_conf_file")"
    if [ "$MODE" = "guided" ]; then
        case "$_conf_ans" in
            y|Y|yes|YES|д|Д|да|ДА|COMMIT)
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
            ""|y|Y|yes|YES|д|Д|да|ДА|COMMIT)
                do_commit
                exit 0
                ;;
            *)
                log_warn "Запрошен откат."
                do_abort
                exit 1
                ;;
        esac
    fi
else
    log_warn "Истёк таймаут или закрыт ввод — выполняю откат."
    do_abort
    exit 1
fi
