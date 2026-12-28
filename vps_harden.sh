#!/bin/sh
# POSIX 引导：支持主流及精简 Linux（如 Alpine）直接用 sh 运行；缺 bash 时自动安装后重新 exec。
# 同时允许 local-client 模式在 macOS / Git Bash / WSL 等本机环境运行。
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin${PATH:+:$PATH}"

if [ -z "${BASH_VERSION:-}" ]; then
    if [ ! -f "$0" ]; then
        echo "[错误] 请先将脚本保存为文件后运行（例如: sh vps_harden.sh），不支持通过管道直接执行。" >&2
        exit 1
    fi

    if command -v bash >/dev/null 2>&1; then
        exec bash "$0" "$@"
    fi

    _vh_os="$(uname -s 2>/dev/null || echo unknown)"
    if [ "$_vh_os" = "Linux" ] && [ "$(id -u 2>/dev/null || echo 1)" = "0" ]; then
        if [ -f /etc/alpine-release ] && command -v apk >/dev/null 2>&1; then
            echo "[信息] 检测到 Alpine 精简系统，正在安装 bash..." >&2
            apk update --no-progress >/dev/null 2>&1 || true
            apk add --no-progress bash coreutils ca-certificates >/dev/null 2>&1 || true
        elif command -v apt-get >/dev/null 2>&1; then
            echo "[信息] 检测到 Debian/Ubuntu 系系统，正在安装 bash..." >&2
            env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1 \
                apt-get update -qq </dev/null >/dev/null 2>&1 || true
            env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=l NEEDRESTART_SUSPEND=1 \
                apt-get install -y --no-install-recommends \
                -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" \
                bash ca-certificates </dev/null >/dev/null 2>&1 || true
        elif command -v dnf >/dev/null 2>&1; then
            echo "[信息] 检测到 dnf 系系统，正在安装 bash..." >&2
            dnf install -y bash ca-certificates >/dev/null 2>&1 || true
        elif command -v yum >/dev/null 2>&1; then
            echo "[信息] 检测到 yum 系系统，正在安装 bash..." >&2
            yum install -y bash ca-certificates >/dev/null 2>&1 || true
        elif command -v pacman >/dev/null 2>&1; then
            echo "[信息] 检测到 Arch 系系统，正在安装 bash..." >&2
            pacman -Sy --noconfirm --needed bash ca-certificates >/dev/null 2>&1 || true
        elif command -v zypper >/dev/null 2>&1; then
            echo "[信息] 检测到 openSUSE/SLES 系统，正在安装 bash..." >&2
            zypper --non-interactive install bash ca-certificates >/dev/null 2>&1 || true
        elif command -v xbps-install >/dev/null 2>&1; then
            echo "[信息] 检测到 Void Linux，正在安装 bash..." >&2
            xbps-install -Sy bash ca-certificates >/dev/null 2>&1 || true
        elif command -v emerge >/dev/null 2>&1; then
            echo "[信息] 检测到 Gentoo，正在安装 bash..." >&2
            emerge --noreplace app-shells/bash >/dev/null 2>&1 || true
        fi
    fi

    if command -v bash >/dev/null 2>&1; then
        exec bash "$0" "$@"
    fi

    echo "[错误] 当前系统缺少 bash，且自动安装未成功。请手动安装 bash 后再运行。" >&2
    exit 1
fi

set -o pipefail

# ==============================================================================
# vps_harden.sh — 全 Linux VPS 初始化安全加固与网络/系统优化脚本（v1.3.2）
# 模式:
#   menu             （终端无参数默认）纯交互式编号主菜单面板（快捷命令: vpsh）
#   apply            按 0→14 安全顺序执行完整加固（可逐项询问）
#   audit            仅执行 0+1 只读环境侦测与安全基线审计（零修改）
#   ports            进入一键放行 / 管理防火墙端口子菜单
#   allow <列表>     命令行一键放行端口或端口段（如 80/tcp,443/both,20000-50000/udp）
#   allow-listening  命令行一键自动放行当前公网监听与 NAT/nft 跳跃端口段
#   confirm-ssh      本地实测「新端口+私钥」成功后，收口 SSH 并禁密码
#   local-client     本机电脑检查/生成 Ed25519、仅上传公钥、免密实测与配置片段
#   rollback [目录|--list] 查看历史或按编号/目录完整回滚
#   report           输出最近一次验收对比表
#   install/uninstall 安装或卸载快捷呼出命令 /usr/local/bin/vpsh
#   update           交互式检查并安全更新脚本（校验哈希/语法/备份旧版）
# ==============================================================================

VH_VERSION="1.3.2"
VH_SHORTCUT_NAME="vpsh"
VH_SHORTCUT_PATH="/usr/local/bin/vpsh"
VH_UPDATE_URL="${VH_UPDATE_URL:-https://raw.githubusercontent.com/pickarm/bash/main/vps_harden.sh}"
VH_BACKUP_ROOT="/var/backups/vps_harden"
VH_STATE_DIR="/var/lib/vps_harden"
VH_STATE_FILE="${VH_STATE_DIR}/state.env"
VH_REPORT_FILE="${VH_STATE_DIR}/report.dat"
VH_US=$'\037'
VH_BACKUP_DIR=""
VH_CREATED_LIST=""
VH_BACKED_LIST=""
VH_ROLLING_BACK=0

# 运行参数
MODE="auto"
ALLOW_CLI_SPEC=""
DRY_RUN=0
NON_INTERACTIVE=0
TARGET_SSH_USER=""
REQUESTED_SSH_PORT=""
ALLOW_PORTS=""
AUTO_ALLOW_LISTENING=1
STEP_PROMPT=1
TARGET_TIMEZONE="Asia/Shanghai"
SKIP_NTP=0
SKIP_UPDATE=0
SKIP_CHECK=0
SKIP_SSH_HARDEN=0
PUBKEY_VERIFIED=0
KEEP_PASSWORD_AUTH=0
KEEP_PASSWORD_EXPLICIT=0
DISABLE_SSH_SOCKET=0
ALLOW_ALPINE_AUTO_UPGRADE=0
ONLY_STEPS=""
SKIP_STEPS=""
ROLLBACK_TARGET=""
NO_COLOR=0

# 客户端模式参数
CLIENT_TARGET=""
CLIENT_USER="root"
CLIENT_PORT="22"
CLIENT_NEW_PORT=""
CLIENT_ALIAS="myvps"
CLIENT_KEY_PATH=""
CLIENT_CHECK_OLD_PORT=0

# 环境侦测变量
OS_ID="linux"
OS_ID_LIKE=""
OS_VERSION_ID=""
OS_PRETTY="Linux"
OS_FAMILY="linux"
PKG_MGR="none"
INIT_SYS="direct"
SYSTEMD_VER=0
VIRT_TYPE="none"
IS_CONTAINER=0
CPU_ARCH=""
CPU_CORES=1
MEM_TOTAL_MB=0
MEM_AVAIL_MB=0
SWAP_TOTAL_MB=0
DISK_TOTAL_MB=0
DISK_AVAIL_MB=0
ROOT_FSTYPE=""
KERNEL_VER=""
SSH_SVC_NAME=""
SSH_SOCKET_UNIT="ssh.socket"
SSH_SOCKET_ENABLED=0
SSH_SOCKET_ACTIVE=0
SSH_SOCKET_DISABLED_BY_US=0
CURRENT_SSH_PORTS="22"
OLD_SSH_PORTS_SAVED=""
ACTIVE_NEW_SSH_PORT=""
SSH_PHASE="none"
SSH_BACKUP_DIR=""
SSH_HAS_VALID_KEY=0
SSH_GATE_PASSED=0
FW_TYPE="none"
FW_ZONE="public"
FW_STARTED_BY_US=0
NFT_CREATED=0
SWAPFILE_CREATED=0
ZRAM_CREATED=0
SELINUX_MODE="Disabled"
OPENSSH_VER="0.0"

# 颜色（仅 TTY 开启）
RED="" GREEN="" YELLOW="" CYAN="" BOLD="" NC=""
_setup_colors() {
    if [ "$NO_COLOR" -eq 0 ] && [ -t 2 ]; then
        RED='\033[0;31m'
        GREEN='\033[0;32m'
        YELLOW='\033[0;33m'
        CYAN='\033[0;36m'
        BOLD='\033[1m'
        NC='\033[0m'
    fi
}

_log_info()    { printf '%b[信息]%b %s\n' "$CYAN" "$NC" "$*" >&2; }
_log_ok()      { printf '%b[成功]%b %s\n' "$GREEN" "$NC" "$*" >&2; }
_log_warn()    { printf '%b[注意]%b %s\n' "$YELLOW" "$NC" "$*" >&2; }
_log_err()     { printf '%b[错误]%b %s\n' "$RED" "$NC" "$*" >&2; }
_log_section() { printf '\n%b================================================================%b\n%b%s%b\n%b================================================================%b\n' "$BOLD" "$NC" "$BOLD" "$*" "$NC" "$BOLD" "$NC" >&2; }

_sanitize_cell() {
    printf '%s' "$1" | tr '\r\n\t\037' '    ' | sed 's/|/\\|/g'
}

_strip_ansi() {
    local esc bel
    esc="$(printf '\033')"
    bel="$(printf '\007')"
    # 兼容 GNU 与 BusyBox：用真实 ESC/BEL 字节，LC_ALL=C 防止 UTF-8 范围排序异常且保留中文多字节
    LC_ALL=C sed -E \
        -e "s/${esc}\[[0-9;?]*[ -/]*[@-~]//g" \
        -e "s/${esc}\][^${bel}${esc}]*(${bel}|${esc}\\\\)//g" \
        -e "s/${esc}[@-Z\\-_]//g" | LC_ALL=C tr -d '\000-\010\013\014\016-\037\177'
}

REPORT_MEM_LINES=""
_report_record() {
    local item before after verify
    item=$(_sanitize_cell "$1")
    before=$(_sanitize_cell "$2")
    after=$(_sanitize_cell "$3")
    verify=$(_sanitize_cell "$4")
    if [ "$DRY_RUN" -eq 1 ]; then
        REPORT_MEM_LINES="${REPORT_MEM_LINES}${item}${VH_US}${before}${VH_US}${after}${VH_US}${verify}"$'\n'
        return 0
    fi
    mkdir -p "$VH_STATE_DIR" 2>/dev/null || return 0
    chmod 700 "$VH_STATE_DIR" 2>/dev/null || true
    printf '%s%s%s%s%s%s%s\n' "$item" "$VH_US" "$before" "$VH_US" "$after" "$VH_US" "$verify" >> "$VH_REPORT_FILE"
}

_report_reset() {
    REPORT_MEM_LINES=""
    [ "$DRY_RUN" -eq 1 ] && return 0
    mkdir -p "$VH_STATE_DIR" 2>/dev/null || return 0
    chmod 700 "$VH_STATE_DIR" 2>/dev/null || true
    : > "$VH_REPORT_FILE"
    chmod 600 "$VH_REPORT_FILE" 2>/dev/null || true
}

_with_timeout() {
    local sec="$1"
    shift
    if command -v timeout >/dev/null 2>&1; then
        local help_out
        help_out=$(timeout --help 2>&1 || true)
        if printf '%s' "$help_out" | grep -q -- ' -k '; then
            timeout -k 5 "$sec" "$@"
        elif printf '%s' "$help_out" | grep -q -- '-t '; then
            timeout -t "$sec" "$@"
        else
            timeout "$sec" "$@"
        fi
    else
        "$@"
    fi
}

_prompt_yn() {
    local msg="$1" default_ans="${2:-n}" ans=""
    if [ "$NON_INTERACTIVE" -eq 1 ] || [ ! -r /dev/tty ]; then
        [ "$default_ans" = "y" ] && return 0 || return 1
    fi
    local hint="[y/N]"
    [ "$default_ans" = "y" ] && hint="[Y/n]"
    printf '%b[确认]%b %s %s: ' "$YELLOW" "$NC" "$msg" "$hint" >&2
    IFS= read -r ans </dev/tty || ans=""
    ans="${ans%$'\r'}"
    [ -z "$ans" ] && ans="$default_ans"
    case "$ans" in
        y|Y|yes|YES|Yes) return 0 ;;
        *) return 1 ;;
    esac
}

_prompt_line() {
    local msg="$1" default_val="${2:-}" ans=""
    if [ "$NON_INTERACTIVE" -eq 1 ] || [ ! -r /dev/tty ]; then
        printf '%s' "$default_val"
        return 0
    fi
    if [ -n "$default_val" ]; then
        printf '%b[输入]%b %s [默认: %s]: ' "$CYAN" "$NC" "$msg" "$default_val" >&2
    else
        printf '%b[输入]%b %s: ' "$CYAN" "$NC" "$msg" >&2
    fi
    IFS= read -r ans </dev/tty || ans=""
    ans="${ans%$'\r'}"
    printf '%s' "${ans:-$default_val}"
}

_ask_step() {
    # 参数: 编号 简短标题 通俗说明 默认(y|n)
    local num="$1" title="$2" desc="$3" def="${4:-y}" ans=""
    if [ "$NON_INTERACTIVE" -eq 1 ] || [ "$STEP_PROMPT" -eq 0 ] || [ "$DRY_RUN" -eq 1 ] || [ ! -r /dev/tty ]; then
        return 0
    fi
    printf '\n%b----------------------------------------------------------------%b\n' "$CYAN" "$NC" >&2
    printf '%b[步骤 %s/14]%b %s\n' "$BOLD" "$num" "$NC" "$title" >&2
    printf '  说明：%s\n' "$desc" >&2
    local hint="[Y/n/q]"
    [ "$def" = "n" ] && hint="[y/N/q]"
    printf '%b[询问]%b 是否执行此项优化？（y=执行，n=跳过，q=中止退出）%s: ' "$YELLOW" "$NC" "$hint" >&2
    IFS= read -r ans </dev/tty || ans=""
    ans="${ans%$'\r'}"
    [ -z "$ans" ] && ans="$def"
    case "$ans" in
        y|Y|yes|YES|Yes) return 0 ;;
        q|Q|quit|QUIT|exit)
            _log_warn "你已选择中止执行。"
            if [ -n "$VH_BACKUP_DIR" ] && [ -d "$VH_BACKUP_DIR" ]; then
                _log_info "若前面步骤已做改动，可随时回滚：sh \"$0\" rollback \"${VH_BACKUP_DIR}\""
            fi
            exit 0
            ;;
        *)
            _log_info "已按你的选择跳过第 ${num} 项：${title}"
            _report_record "${num}. ${title}" "未执行" "用户选择跳过" "已跳过"
            return 1
            ;;
    esac
}

_should_run_step() {
    local num="$1"
    if [ -n "$ONLY_STEPS" ]; then
        case ",${ONLY_STEPS}," in
            *",${num},"*) ;;
            *) return 1 ;;
        esac
    fi
    if [ -n "$SKIP_STEPS" ]; then
        case ",${SKIP_STEPS}," in
            *",${num},"*) return 1 ;;
        esac
    fi
    return 0
}

_is_int() { [[ "${1:-}" =~ ^[0-9]+$ ]]; }

_is_valid_port() {
    _is_int "${1:-}" && [ "$1" -ge 1 ] && [ "$1" -le 65535 ]
}

_version_ge() {
    awk -v a="$1" -v b="$2" 'BEGIN{
        split(a, x, "."); split(b, y, ".");
        if (x[1]+0 > y[1]+0) exit 0;
        if (x[1]+0 < y[1]+0) exit 1;
        exit !(x[2]+0 >= y[2]+0);
    }'
}

_csv_join() {
    awk 'NF{s=(s?s",":"")$1} END{print s}'
}

_get_current_session_port() {
    # SSH_CONNECTION 格式: <client_ip> <client_port> <server_ip> <server_port>
    if [ -n "${SSH_CONNECTION:-}" ]; then
        local sp
        sp=$(printf '%s' "$SSH_CONNECTION" | awk '{print $4}')
        _is_valid_port "$sp" && printf '%s' "$sp"
    fi
}

# ==============================================================================
# 集中备份与完整回滚框架（改前必备份、异常自动回滚、零污染 /etc）
# ==============================================================================

_init_backup() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    local ts cand seq=1
    ts=$(date '+%Y%m%d-%H%M%S' 2>/dev/null || date '+%s' 2>/dev/null || echo "0")
    mkdir -p "$VH_BACKUP_ROOT" "$VH_STATE_DIR" 2>/dev/null || {
        _log_err "无法创建备份根目录: ${VH_BACKUP_ROOT}"
        exit 1
    }
    cand="${VH_BACKUP_ROOT}/${ts}"
    while [ -e "$cand" ]; do
        seq=$((seq + 1))
        cand="${VH_BACKUP_ROOT}/${ts}-${seq}"
    done
    VH_BACKUP_DIR="$cand"
    mkdir -p "${VH_BACKUP_DIR}/files" 2>/dev/null || {
        _log_err "无法创建备份目录: ${VH_BACKUP_DIR}"
        exit 1
    }
    chmod 700 "$VH_BACKUP_ROOT" "$VH_BACKUP_DIR" "$VH_STATE_DIR" 2>/dev/null || true
    VH_CREATED_LIST="${VH_BACKUP_DIR}/created_files.list"
    VH_BACKED_LIST="${VH_BACKUP_DIR}/backed_files.list"
    : > "$VH_CREATED_LIST"
    : > "$VH_BACKED_LIST"
    chmod 600 "$VH_CREATED_LIST" "$VH_BACKED_LIST" 2>/dev/null || true
    # 仅在未处于 Phase A 待收口状态时才刷新 latest_backup（避免重跑 apply 覆盖原始 SSH 备份）
    local cur_phase=""
    if [ -f "$VH_STATE_FILE" ]; then
        cur_phase=$(awk -F= '$1=="SSH_PHASE"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
    fi
    if [ ! -f "${VH_STATE_DIR}/latest_backup" ] || [ "$cur_phase" != "a" ]; then
        printf '%s\n' "$VH_BACKUP_DIR" > "${VH_STATE_DIR}/latest_backup"
        chmod 600 "${VH_STATE_DIR}/latest_backup" 2>/dev/null || true
    fi
    _log_info "已创建本次备份目录: ${VH_BACKUP_DIR}"
}

_backup_file() {
    local src="$1"
    [ "$DRY_RUN" -eq 1 ] && { _log_info "[模拟] 备份: ${src}"; return 0; }
    [ -n "$VH_BACKUP_DIR" ] || _init_backup
    if [ -e "$src" ] || [ -L "$src" ]; then
        if ! grep -Fxq "$src" "$VH_BACKED_LIST" 2>/dev/null; then
            local dst="${VH_BACKUP_DIR}/files${src}"
            mkdir -p "$(dirname "$dst")" 2>/dev/null || return 1
            cp -a "$src" "$dst" 2>/dev/null || cp -p "$src" "$dst" 2>/dev/null || return 1
            printf '%s\n' "$src" >> "$VH_BACKED_LIST"
        fi
    else
        _mark_created "$src"
    fi
    return 0
}

_backup_dir() {
    local dir="$1"
    [ "$DRY_RUN" -eq 1 ] && { _log_info "[模拟] 备份目录: ${dir}"; return 0; }
    [ -d "$dir" ] || return 0
    local f
    while IFS= read -r f; do
        [ -n "$f" ] && _backup_file "$f"
    done < <(find "$dir" -maxdepth 2 \( -type f -o -type l \) 2>/dev/null)
    return 0
}

_mark_created() {
    local f="$1"
    [ "$DRY_RUN" -eq 1 ] && return 0
    [ -n "$VH_BACKUP_DIR" ] || _init_backup
    if ! grep -Fxq "$f" "$VH_BACKED_LIST" 2>/dev/null && ! grep -Fxq "$f" "$VH_CREATED_LIST" 2>/dev/null; then
        printf '%s\n' "$f" >> "$VH_CREATED_LIST"
    fi
    return 0
}

_snapshot_firewall() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    [ -n "$VH_BACKUP_DIR" ] || _init_backup
    mkdir -p "${VH_BACKUP_DIR}/fw" 2>/dev/null || return 0
    if command -v iptables-save >/dev/null 2>&1; then
        iptables-save > "${VH_BACKUP_DIR}/fw/iptables.v4" 2>/dev/null || true
    fi
    if command -v ip6tables-save >/dev/null 2>&1; then
        ip6tables-save > "${VH_BACKUP_DIR}/fw/iptables.v6" 2>/dev/null || true
    fi
    if command -v nft >/dev/null 2>&1; then
        nft list ruleset > "${VH_BACKUP_DIR}/fw/ruleset.nft" 2>/dev/null || true
    fi
    if [ -f "/etc/firewalld/zones/${FW_ZONE}.xml" ]; then
        _backup_file "/etc/firewalld/zones/${FW_ZONE}.xml"
    fi
    [ -d /etc/ufw ] && _backup_dir /etc/ufw
}

_write_rollback_meta() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    [ -n "$VH_BACKUP_DIR" ] || return 0
    local tmp="${VH_BACKUP_DIR}/meta.env.tmp.$$"
    cat > "$tmp" <<EOF
META_SSH_SVC_NAME='${SSH_SVC_NAME}'
META_SSH_SOCKET_UNIT='${SSH_SOCKET_UNIT}'
META_SSH_SOCKET_ENABLED='${SSH_SOCKET_ENABLED}'
META_SSH_SOCKET_ACTIVE='${SSH_SOCKET_ACTIVE}'
META_SSH_SOCKET_DISABLED_BY_US='${SSH_SOCKET_DISABLED_BY_US}'
META_FW_TYPE='${FW_TYPE}'
META_FW_ZONE='${FW_ZONE}'
META_FW_STARTED_BY_US='${FW_STARTED_BY_US}'
META_NFT_CREATED='${NFT_CREATED}'
META_SWAPFILE_CREATED='${SWAPFILE_CREATED}'
META_ZRAM_CREATED='${ZRAM_CREATED}'
EOF
    chmod 600 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "${VH_BACKUP_DIR}/meta.env"
}

_load_kv_whitelist() {
    local file="$1" allowed="$2" line key val
    [ -f "$file" ] || return 1
    while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
            *=*)
                key="${line%%=*}"
                val="${line#*=}"
                val="${val#\'}"
                val="${val%\'}"
                case " ${allowed} " in
                    *" ${key} "*)
                        case "$val" in
                            *'$('*|*'`'*|*';'*|*'&'*|*'|'*) continue ;;
                        esac
                        printf -v "$key" '%s' "$val"
                        ;;
                esac
                ;;
        esac
    done < "$file"
    return 0
}

_write_state() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    mkdir -p "$VH_STATE_DIR" 2>/dev/null || return 0
    chmod 700 "$VH_STATE_DIR" 2>/dev/null || true
    local tmp="${VH_STATE_FILE}.tmp.$$"
    cat > "$tmp" <<EOF
OLD_SSH_PORTS_SAVED='${OLD_SSH_PORTS_SAVED}'
ACTIVE_NEW_SSH_PORT='${ACTIVE_NEW_SSH_PORT}'
TARGET_SSH_USER='${TARGET_SSH_USER}'
SSH_PHASE='${SSH_PHASE:-none}'
KEEP_PASSWORD_AUTH='${KEEP_PASSWORD_AUTH:-0}'
SSH_BACKUP_DIR='${SSH_BACKUP_DIR}'
LAST_BACKUP_DIR='${VH_BACKUP_DIR}'
EOF
    chmod 600 "$tmp" 2>/dev/null || true
    mv -f "$tmp" "$VH_STATE_FILE"
    _write_rollback_meta
}

_abort_with_rollback() {
    local reason="$1"
    _log_err "步骤异常中止：${reason}"
    if [ "$DRY_RUN" -eq 0 ] && [ "$VH_ROLLING_BACK" -eq 0 ] && [ -n "$VH_BACKUP_DIR" ] && [ -d "$VH_BACKUP_DIR" ]; then
        _log_warn "正在自动回滚本次修改以防止锁死服务器（请保持当前 SSH 会话不要关闭）..."
        VH_ROLLING_BACK=1
        _do_rollback "$VH_BACKUP_DIR" || true
        _log_warn "如仍需人工核查，备份位于：${VH_BACKUP_DIR}"
    fi
    exit 1
}

_list_backups() {
    local ssh_bk="" ssh_ph="" idx=0 d fcnt n tags
    if [ -f "$VH_STATE_FILE" ]; then
        ssh_bk=$(awk -F= '$1=="SSH_BACKUP_DIR"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
        ssh_ph=$(awk -F= '$1=="SSH_PHASE"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
    fi
    if [ ! -d "$VH_BACKUP_ROOT" ]; then
        echo "（当前尚无任何备份记录：${VH_BACKUP_ROOT} 不存在）"
        return 1
    fi
    if [ ! -r "$VH_BACKUP_ROOT" ] || [ ! -x "$VH_BACKUP_ROOT" ]; then
        echo "（无权读取 ${VH_BACKUP_ROOT}，请使用 root/sudo 运行 rollback --list）"
        return 1
    fi
    local dirs=()
    while IFS= read -r d; do
        [ -d "$d" ] && dirs+=("$d")
    done < <(ls -1dr "${VH_BACKUP_ROOT}"/* 2>/dev/null || true)
    if [ "${#dirs[@]}" -eq 0 ]; then
        echo "（当前尚无任何备份记录）"
        return 1
    fi
    echo "可用历史备份（从新到旧）："
    for d in "${dirs[@]}"; do
        idx=$((idx + 1))
        fcnt=0
        if [ -r "${d}/backed_files.list" ]; then
            n=$(wc -l < "${d}/backed_files.list" 2>/dev/null | tr -cd '0-9')
            fcnt=$(( fcnt + ${n:-0} ))
        fi
        if [ -r "${d}/created_files.list" ]; then
            n=$(wc -l < "${d}/created_files.list" 2>/dev/null | tr -cd '0-9')
            fcnt=$(( fcnt + ${n:-0} ))
        fi
        tags=""
        [ -d "${d}/fw" ] && tags="${tags} 防火墙快照"
        [ "$d" = "$ssh_bk" ] && [ "$ssh_ph" = "a" ] && tags="${tags} [SSH待收口原始备份]"
        [ "$d" = "$ssh_bk" ] && [ "$ssh_ph" = "b" ] && tags="${tags} [SSH已收口备份]"
        printf '  [%d] %s  (%s 项文件记录%s)\n' "$idx" "$d" "$fcnt" "$tags"
    done
    return 0
}

_do_rollback() {
    local target="${1:-}"
    if [ "$target" = "list" ] || [ "$target" = "--list" ]; then
        _list_backups || return 0
        return 0
    fi
    if [ -z "$target" ] && [ "$VH_ROLLING_BACK" -eq 0 ] && [ "$NON_INTERACTIVE" -eq 0 ] && [ "$DRY_RUN" -eq 0 ] && [ -r /dev/tty ]; then
        local dirs=() d pick=""
        while IFS= read -r d; do
            [ -d "$d" ] && dirs+=("$d")
        done < <(ls -1dr "${VH_BACKUP_ROOT}"/* 2>/dev/null || true)
        if [ "${#dirs[@]}" -gt 0 ]; then
            _list_backups || return 1
            pick=$(_prompt_line "请输入要回滚的备份编号（1-${#dirs[@]}，回车选最新 [1]，输入 q 取消）" "1")
            case "$pick" in
                q|Q|quit|exit) _log_info "已取消回滚。"; return 0 ;;
            esac
            if _is_int "$pick" && [ "$pick" -ge 1 ] && [ "$pick" -le "${#dirs[@]}" ]; then
                target="${dirs[$((pick - 1))]}"
            else
                _log_err "无效编号: ${pick}"
                return 1
            fi
        fi
    fi
    if [ -z "$target" ] && [ -f "${VH_STATE_DIR}/latest_backup" ]; then
        target=$(tr -d '\r\n' < "${VH_STATE_DIR}/latest_backup" 2>/dev/null || true)
    fi
    if [ -z "$target" ] || [ ! -d "$target" ]; then
        _log_err "未找到有效备份目录（参数: ${target:-空}）。可用 rollback --list 查看 ${VH_BACKUP_ROOT}/"
        return 1
    fi
    _log_section "执行回滚：${target}"
    [ "$VH_ROLLING_BACK" -eq 0 ] && _detect_env

    if [ "$DRY_RUN" -eq 0 ] && [ "$(id -u)" -ne 0 ]; then
        _log_err "回滚需要 root 权限。"
        return 1
    fi

    # 加载本次备份对应的变更元数据，避免误判改前状态
    local META_SSH_SVC_NAME="$SSH_SVC_NAME" META_SSH_SOCKET_UNIT="$SSH_SOCKET_UNIT"
    local META_SSH_SOCKET_ENABLED="$SSH_SOCKET_ENABLED" META_SSH_SOCKET_ACTIVE="$SSH_SOCKET_ACTIVE"
    local META_SSH_SOCKET_DISABLED_BY_US=0 META_FW_TYPE="$FW_TYPE" META_FW_ZONE="$FW_ZONE" META_FW_STARTED_BY_US=0
    local META_NFT_CREATED=0 META_SWAPFILE_CREATED=0 META_ZRAM_CREATED=0
    _load_kv_whitelist "${target}/meta.env" \
        "META_SSH_SVC_NAME META_SSH_SOCKET_UNIT META_SSH_SOCKET_ENABLED META_SSH_SOCKET_ACTIVE META_SSH_SOCKET_DISABLED_BY_US META_FW_TYPE META_FW_ZONE META_FW_STARTED_BY_US META_NFT_CREATED META_SWAPFILE_CREATED META_ZRAM_CREATED" || true
    local recorded_ssh_bk="" recorded_phase=""
    if [ -f "$VH_STATE_FILE" ]; then
        recorded_ssh_bk=$(awk -F= '$1=="SSH_BACKUP_DIR"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
        recorded_phase=$(awk -F= '$1=="SSH_PHASE"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
    fi

    local f src
    if [ -f "${target}/backed_files.list" ]; then
        while IFS= read -r f || [ -n "$f" ]; do
            [ -n "$f" ] || continue
            src="${target}/files${f}"
            if [ -e "$src" ] || [ -L "$src" ]; then
                if [ "$DRY_RUN" -eq 1 ]; then
                    _log_info "[模拟] 还原: ${f}"
                else
                    mkdir -p "$(dirname "$f")" 2>/dev/null || true
                    cp -a "$src" "$f" 2>/dev/null || cp -f "$src" "$f" 2>/dev/null || _log_warn "还原失败: ${f}"
                    _log_ok "已还原: ${f}"
                fi
            fi
        done < "${target}/backed_files.list"
    fi

    if [ -f "${target}/created_files.list" ]; then
        while IFS= read -r f || [ -n "$f" ]; do
            [ -n "$f" ] || continue
            if [ -e "$f" ] || [ -L "$f" ]; then
                if [ "$DRY_RUN" -eq 1 ]; then
                    _log_info "[模拟] 删除新建: ${f}"
                elif [ "$f" = "/swapfile" ]; then
                    swapoff /swapfile >/dev/null 2>&1 || true
                    rm -f /swapfile 2>/dev/null || true
                    _log_ok "已卸载并删除新建 /swapfile"
                elif [ "$f" = "/etc/systemd/system/vps-harden-zram.service" ]; then
                    systemctl disable --now vps-harden-zram.service >/dev/null 2>&1 || true
                    swapoff /dev/zram0 >/dev/null 2>&1 || true
                    rm -f "$f" 2>/dev/null || true
                    _log_ok "已停用并删除新建 ZRAM 服务单元"
                else
                    rm -f "$f" 2>/dev/null || _log_warn "删除失败: ${f}"
                    _log_ok "已删除新建: ${f}"
                fi
            fi
        done < "${target}/created_files.list"
    fi

    if [ "$DRY_RUN" -eq 0 ]; then
        if [ "$META_SWAPFILE_CREATED" = "1" ] && [ -f /swapfile ]; then
            swapoff /swapfile >/dev/null 2>&1 || true
            rm -f /swapfile 2>/dev/null || true
        fi
        if [ "$META_ZRAM_CREATED" = "1" ]; then
            systemctl disable --now vps-harden-zram.service >/dev/null 2>&1 || true
            swapoff /dev/zram0 >/dev/null 2>&1 || true
        fi

        # 防火墙回滚
        if [ "$META_NFT_CREATED" = "1" ] && command -v nft >/dev/null 2>&1; then
            nft delete table inet vps_harden >/dev/null 2>&1 || true
            _log_ok "已删除新建 nftables 表 inet vps_harden"
        fi
        if [ "$META_FW_TYPE" = "firewalld" ] && command -v firewall-cmd >/dev/null 2>&1; then
            if [ "$META_FW_STARTED_BY_US" = "1" ] && [ "$INIT_SYS" = "systemd" ]; then
                systemctl disable --now firewalld >/dev/null 2>&1 || true
                _log_ok "已停用本次新启用的 firewalld"
            else
                firewall-cmd --reload >/dev/null 2>&1 || true
                _log_ok "已重载 firewalld 规则"
            fi
        elif [ "$META_FW_TYPE" = "ufw" ] && command -v ufw >/dev/null 2>&1; then
            ufw reload >/dev/null 2>&1 || true
            _log_ok "已重载 ufw 规则"
        elif [ "$META_FW_TYPE" = "iptables" ]; then
            if [ -s "${target}/fw/iptables.v4" ] && command -v iptables-restore >/dev/null 2>&1; then
                iptables-restore < "${target}/fw/iptables.v4" >/dev/null 2>&1 || true
                _log_ok "已恢复 iptables 快照"
            fi
            if [ -s "${target}/fw/iptables.v6" ] && command -v ip6tables-restore >/dev/null 2>&1; then
                ip6tables-restore < "${target}/fw/iptables.v6" >/dev/null 2>&1 || true
                _log_ok "已恢复 ip6tables 快照"
            fi
        fi

        # SSH 与 systemd 服务回滚
        SSH_SVC_NAME="$META_SSH_SVC_NAME"
        SSH_SOCKET_UNIT="$META_SSH_SOCKET_UNIT"
        SSH_SOCKET_ENABLED="$META_SSH_SOCKET_ENABLED"
        SSH_SOCKET_ACTIVE="$META_SSH_SOCKET_ACTIVE"
        if [ "$INIT_SYS" = "systemd" ]; then
            systemctl daemon-reload >/dev/null 2>&1 || true
            if [ "$META_SSH_SOCKET_DISABLED_BY_US" = "1" ]; then
                systemctl disable --now "${SSH_SVC_NAME}.service" >/dev/null 2>&1 || true
                systemctl enable --now "${SSH_SOCKET_UNIT}" >/dev/null 2>&1 || true
                SSH_SOCKET_ENABLED=1
                SSH_SOCKET_ACTIVE=1
            fi
            systemctl restart systemd-journald >/dev/null 2>&1 || true
        fi
        if _sshd_test >/dev/null 2>&1; then
            if [ "$META_SSH_SOCKET_DISABLED_BY_US" != "1" ]; then
                _ssh_reload_or_restart restart || true
            fi
            _log_ok "SSH 配置校验通过并已恢复服务。"
        else
            _log_warn "回滚后 sshd -t 未通过，请立即检查 /etc/ssh/sshd_config！"
        fi
        _sysctl_apply >/dev/null 2>&1 || true
        if command -v fail2ban-client >/dev/null 2>&1 && [ -f /etc/fail2ban/jail.local ]; then
            fail2ban-client reload >/dev/null 2>&1 || true
        fi
        if [ -n "$recorded_ssh_bk" ] && [ "$target" = "$recorded_ssh_bk" ] && [ "$recorded_phase" != "rolled_back" ]; then
            _load_kv_whitelist "$VH_STATE_FILE" "OLD_SSH_PORTS_SAVED ACTIVE_NEW_SSH_PORT TARGET_SSH_USER SSH_BACKUP_DIR" || true
            SSH_PHASE="rolled_back"
            _write_state
        fi
    fi

    _log_ok "回滚操作已完成。请保持当前 SSH 连接，另开终端验证登录正常。"
}

# ==============================================================================
# 跨发行版全 Linux 环境探测
# ==============================================================================

_read_os_release_field() {
    local field="$1"
    [ -f /etc/os-release ] || return 0
    awk -F= -v k="$field" '$1==k {
        sub(/^[^=]*=/, ""); gsub(/^["'\'']|["'\'']$/, ""); print; exit
    }' /etc/os-release 2>/dev/null
}

_detect_distro() {
    local id=""
    id=$(_read_os_release_field "ID" | tr '[:upper:]' '[:lower:]' | tr -d '[:space:]')
    OS_ID_LIKE=$(_read_os_release_field "ID_LIKE" | tr '[:upper:]' '[:lower:]')
    OS_VERSION_ID=$(_read_os_release_field "VERSION_ID" | tr -d '[:space:]')
    OS_PRETTY=$(_read_os_release_field "PRETTY_NAME")
    [ -z "$OS_PRETTY" ] && OS_PRETTY=$(_read_os_release_field "NAME")

    if [ -z "$id" ]; then
        if   [ -f /etc/alpine-release ];    then id="alpine"
        elif [ -f /etc/debian_version ];    then id="debian"
        elif [ -f /etc/redhat-release ];    then id="rhel"
        elif [ -f /etc/arch-release ];      then id="arch"
        elif [ -f /etc/SuSE-release ];      then id="opensuse"
        elif [ -f /etc/gentoo-release ];    then id="gentoo"
        elif [ -f /etc/slackware-version ]; then id="slackware"
        elif [ -f /etc/NIXOS ];             then id="nixos"
        else id="linux"
        fi
    fi
    OS_ID="$id"

    [ -z "$OS_PRETTY" ] && [ -f /etc/alpine-release ] && OS_PRETTY="Alpine Linux $(cat /etc/alpine-release 2>/dev/null)"
    [ -z "$OS_PRETTY" ] && [ -f /etc/redhat-release ] && OS_PRETTY=$(head -n 1 /etc/redhat-release 2>/dev/null)
    [ -z "$OS_PRETTY" ] && OS_PRETTY="$(uname -s 2>/dev/null || echo Linux) $(uname -r 2>/dev/null || true)"

    case "$OS_ID" in
        alpine) OS_FAMILY="alpine" ;;
        debian|ubuntu|kali|raspbian|linuxmint|pop|deepin|devuan|armbian|elementary|zorin|mx|proxmox)
            OS_FAMILY="debian" ;;
        rhel|centos|rocky|almalinux|alma|fedora|ol|oracle|amzn|amazon|eurolinux|scientific|openeuler|anolis|opencloudos|virtuozzo|cloudlinux|mariner|azurelinux)
            OS_FAMILY="rhel" ;;
        arch|manjaro|endeavouros|garuda|cachyos|artix)
            OS_FAMILY="arch" ;;
        opensuse*|sles|suse|sled|tumbleweed|leap)
            OS_FAMILY="suse" ;;
        void)      OS_FAMILY="void" ;;
        gentoo)    OS_FAMILY="gentoo" ;;
        slackware) OS_FAMILY="slackware" ;;
        nixos)     OS_FAMILY="nixos" ;;
        *)
            case " ${OS_ID_LIKE} " in
                *" debian "*|*" ubuntu "*) OS_FAMILY="debian" ;;
                *" rhel "*|*" centos "*|*" fedora "*) OS_FAMILY="rhel" ;;
                *" arch "*) OS_FAMILY="arch" ;;
                *" suse "*|*" opensuse "*) OS_FAMILY="suse" ;;
                *" alpine "*) OS_FAMILY="alpine" ;;
                *" gentoo "*) OS_FAMILY="gentoo" ;;
                *) OS_FAMILY="linux" ;;
            esac
            ;;
    esac
}

_detect_pkg_mgr() {
    if   command -v apt-get >/dev/null 2>&1;      then PKG_MGR="apt"
    elif command -v apk >/dev/null 2>&1;          then PKG_MGR="apk"
    elif command -v dnf >/dev/null 2>&1;          then PKG_MGR="dnf"
    elif command -v yum >/dev/null 2>&1;          then PKG_MGR="yum"
    elif command -v pacman >/dev/null 2>&1;       then PKG_MGR="pacman"
    elif command -v zypper >/dev/null 2>&1;       then PKG_MGR="zypper"
    elif command -v xbps-install >/dev/null 2>&1; then PKG_MGR="xbps"
    elif command -v emerge >/dev/null 2>&1;       then PKG_MGR="emerge"
    elif command -v slackpkg >/dev/null 2>&1;     then PKG_MGR="slackpkg"
    else PKG_MGR="none"
    fi
}

_detect_virt() {
    VIRT_TYPE="none"
    IS_CONTAINER=0
    if command -v systemd-detect-virt >/dev/null 2>&1; then
        # systemd-detect-virt 在物理机上返回 exit 1 并输出 "none"，禁止 || echo 拼接两行
        VIRT_TYPE=$(systemd-detect-virt 2>/dev/null | head -n1 | tr -d '[:space:]' || true)
        [ -z "$VIRT_TYPE" ] && VIRT_TYPE="none"
    fi
    if [ "$VIRT_TYPE" = "none" ]; then
        if [ -f /.dockerenv ]; then VIRT_TYPE="docker"
        elif [ -f /run/.containerenv ]; then VIRT_TYPE="podman"
        elif [ -d /proc/vz ] && [ ! -d /proc/bc ]; then VIRT_TYPE="openvz"
        elif [ -r /proc/1/environ ] && tr '\0' '\n' < /proc/1/environ 2>/dev/null | grep -qiE '^container=(lxc|podman|docker|systemd-nspawn)'; then
            VIRT_TYPE=$(tr '\0' '\n' < /proc/1/environ 2>/dev/null | awk -F= 'tolower($1)=="container"{print tolower($2); exit}')
        elif [ -r /proc/1/cgroup ] && grep -qiE 'docker|kubepods|containerd|lxc|podman' /proc/1/cgroup 2>/dev/null; then
            VIRT_TYPE="container"
        elif [ -r /sys/class/dmi/id/product_name ]; then
            local pn
            pn=$(tr '[:upper:]' '[:lower:]' < /sys/class/dmi/id/product_name 2>/dev/null || true)
            case "$pn" in
                *kvm*|*qemu*|*bochs*) VIRT_TYPE="kvm" ;;
                *vmware*) VIRT_TYPE="vmware" ;;
                *virtualbox*) VIRT_TYPE="oracle" ;;
                *hyper-v*|*"virtual machine"*) VIRT_TYPE="microsoft" ;;
                *xen*|*hvm*) VIRT_TYPE="xen" ;;
                *amazon*|*ec2*) VIRT_TYPE="amazon" ;;
            esac
        fi
    fi

    case "$VIRT_TYPE" in
        lxc|lxc-libvirt|openvz|docker|podman|systemd-nspawn|container|wsl|container-other|rkt)
            IS_CONTAINER=1 ;;
    esac
    if [ -f /.dockerenv ] || [ -f /run/.containerenv ]; then
        IS_CONTAINER=1
    fi
}

_detect_init_sys() {
    SYSTEMD_VER=0
    local pid1_comm=""
    [ -r /proc/1/comm ] && pid1_comm=$(tr -d '[:space:]' < /proc/1/comm 2>/dev/null || true)
    if command -v systemctl >/dev/null 2>&1 && { [ -d /run/systemd/system ] || [ "$pid1_comm" = "systemd" ]; }; then
        INIT_SYS="systemd"
        SYSTEMD_VER=$(systemctl --version 2>/dev/null | awk 'NR==1 {for(i=1;i<=NF;i++) if($i ~ /^[0-9]+/) {sub(/[^0-9].*$/,"",$i); print $i; exit}}')
        _is_int "$SYSTEMD_VER" || SYSTEMD_VER=0
    elif command -v rc-service >/dev/null 2>&1 && { [ -d /run/openrc ] || { [ -f /sbin/openrc-run ] && [ "$IS_CONTAINER" -eq 0 ]; }; }; then
        INIT_SYS="openrc"
    elif command -v sv >/dev/null 2>&1 && [ -d /var/service ]; then
        INIT_SYS="runit"
    elif [ -d /etc/init.d ] && [ "$IS_CONTAINER" -eq 0 ]; then
        INIT_SYS="sysvinit"
    else
        INIT_SYS="direct"
    fi
}

_detect_hw() {
    KERNEL_VER=$(uname -r 2>/dev/null || echo "unknown")
    CPU_ARCH=$(uname -m 2>/dev/null || echo "unknown")
    if command -v nproc >/dev/null 2>&1; then
        CPU_CORES=$(nproc 2>/dev/null || echo 1)
    elif [ -r /proc/cpuinfo ]; then
        CPU_CORES=$(awk '/^processor/{c++} END{print c+0}' /proc/cpuinfo 2>/dev/null || echo 1)
    fi
    _is_int "$CPU_CORES" && [ "$CPU_CORES" -gt 0 ] || CPU_CORES=1

    if [ -r /proc/meminfo ]; then
        local mt ma st
        mt=$(awk '/^MemTotal:/{print $2; exit}' /proc/meminfo 2>/dev/null)
        ma=$(awk '/^MemAvailable:/{print $2; exit}' /proc/meminfo 2>/dev/null)
        [ -z "$ma" ] && ma=$(awk '/^MemFree:/{print $2; exit}' /proc/meminfo 2>/dev/null)
        st=$(awk '/^SwapTotal:/{print $2; exit}' /proc/meminfo 2>/dev/null)
        _is_int "$mt" && MEM_TOTAL_MB=$(( mt / 1024 )) || MEM_TOTAL_MB=0
        _is_int "$ma" && MEM_AVAIL_MB=$(( ma / 1024 )) || MEM_AVAIL_MB=0
        _is_int "$st" && SWAP_TOTAL_MB=$(( st / 1024 )) || SWAP_TOTAL_MB=0
    fi

    local df_line=""
    df_line=$(df -Pm / 2>/dev/null | awk 'NR==2 && NF>=4{print $2, $4}' || true)
    if [ -n "$df_line" ]; then
        DISK_TOTAL_MB=$(printf '%s' "$df_line" | awk '{print $1}')
        DISK_AVAIL_MB=$(printf '%s' "$df_line" | awk '{print $2}')
    else
        # 兼容极简 BusyBox df（按 1K 块输出，设备名可能折行）
        df_line=$(df -k / 2>/dev/null | awk 'NR>1{if(NF>=4){t=$2; a=$4}} END{if(t!="") printf "%d %d\n", t/1024, a/1024}' || true)
        if [ -n "$df_line" ]; then
            DISK_TOTAL_MB=$(printf '%s' "$df_line" | awk '{print $1}')
            DISK_AVAIL_MB=$(printf '%s' "$df_line" | awk '{print $2}')
        fi
    fi
    _is_int "$DISK_TOTAL_MB" || DISK_TOTAL_MB=0
    _is_int "$DISK_AVAIL_MB" || DISK_AVAIL_MB=0

    ROOT_FSTYPE=""
    command -v stat >/dev/null 2>&1 && ROOT_FSTYPE=$(stat -f -c '%T' / 2>/dev/null || true)
    [ -z "$ROOT_FSTYPE" ] && ROOT_FSTYPE=$(df -T / 2>/dev/null | awk 'NR==2 && NF>=2{print $2}' || true)
    [ -z "$ROOT_FSTYPE" ] && [ -r /proc/mounts ] && ROOT_FSTYPE=$(awk '$2=="/"{fs=$3} END{print fs}' /proc/mounts 2>/dev/null || true)
}

_detect_selinux() {
    SELINUX_MODE="Disabled"
    if command -v getenforce >/dev/null 2>&1; then
        SELINUX_MODE=$(getenforce 2>/dev/null || echo "Disabled")
    fi
}

_unit_exists() {
    systemctl list-unit-files "$1" --no-legend --no-pager 2>/dev/null | grep -Fq "$1"
}

_detect_ssh_env() {
    SSH_SVC_NAME=""
    SSH_SOCKET_UNIT="ssh.socket"
    SSH_SOCKET_ENABLED=0
    SSH_SOCKET_ACTIVE=0
    OPENSSH_VER="0.0"

    # CentOS 7 OpenSSH 7.4 不支持 sshd -V，优先使用 ssh -V 再回退 sshd -V
    if command -v ssh >/dev/null 2>&1; then
        OPENSSH_VER=$(ssh -V 2>&1 | grep -oE 'OpenSSH_[0-9]+\.[0-9]+' | head -n1 | sed 's/OpenSSH_//' || true)
    fi
    if [ -z "$OPENSSH_VER" ] && command -v sshd >/dev/null 2>&1; then
        OPENSSH_VER=$(sshd -V 2>&1 | grep -oE 'OpenSSH_[0-9]+\.[0-9]+' | head -n1 | sed 's/OpenSSH_//' || true)
    fi
    [ -z "$OPENSSH_VER" ] && OPENSSH_VER="0.0"

    if [ "$INIT_SYS" = "systemd" ]; then
        local u st
        for u in ssh.socket sshd.socket; do
            st=$(systemctl is-enabled "$u" 2>/dev/null || true)
            case "$st" in
                enabled*|static|indirect)
                    if systemctl is-active "$u" >/dev/null 2>&1; then
                        SSH_SOCKET_UNIT="$u"
                        SSH_SOCKET_ENABLED=1
                        SSH_SOCKET_ACTIVE=1
                        break
                    elif [ "$st" = "enabled" ] || [ "$st" = "enabled-runtime" ]; then
                        SSH_SOCKET_UNIT="$u"
                        SSH_SOCKET_ENABLED=1
                    fi
                    ;;
            esac
        done
        if systemctl is-active sshd.service >/dev/null 2>&1; then SSH_SVC_NAME="sshd"
        elif systemctl is-active ssh.service >/dev/null 2>&1; then SSH_SVC_NAME="ssh"
        elif _unit_exists ssh.service; then SSH_SVC_NAME="ssh"
        elif _unit_exists sshd.service; then SSH_SVC_NAME="sshd"
        fi
    elif [ "$INIT_SYS" = "openrc" ]; then
        [ -x /etc/init.d/sshd ] && SSH_SVC_NAME="sshd" || { [ -x /etc/init.d/ssh ] && SSH_SVC_NAME="ssh"; }
    elif [ "$INIT_SYS" = "runit" ]; then
        [ -d /var/service/sshd ] && SSH_SVC_NAME="sshd" || { [ -d /var/service/ssh ] && SSH_SVC_NAME="ssh"; }
    elif [ "$INIT_SYS" = "sysvinit" ]; then
        [ -x /etc/init.d/ssh ] && SSH_SVC_NAME="ssh" || { [ -x /etc/init.d/sshd ] && SSH_SVC_NAME="sshd"; }
    fi
    [ -z "$SSH_SVC_NAME" ] && { [ "$OS_FAMILY" = "debian" ] && SSH_SVC_NAME="ssh" || SSH_SVC_NAME="sshd"; }

    # 精确提取当前生效 SSH 端口（兼容 IPv6 [2001:db8::100]:22 与多端口，不依赖 paste）
    local ports=""
    if [ "$SSH_SOCKET_ACTIVE" -eq 1 ] && command -v systemctl >/dev/null 2>&1; then
        ports=$(systemctl show -p Listen "$SSH_SOCKET_UNIT" 2>/dev/null \
            | sed -E 's/^Listen=//; s/[[:space:]]*\([^)]*\)//g' \
            | tr ' ' '\n' \
            | sed -nE 's/.*\]:([0-9]+)$/\1/p; s/.*:([0-9]+)$/\1/p; s/^([0-9]+)$/\1/p' \
            | sort -nu | _csv_join || true)
    fi
    if [ -z "$ports" ] && command -v sshd >/dev/null 2>&1 && [ "$(id -u)" -eq 0 ]; then
        ports=$(sshd -T 2>/dev/null | awk '$1=="port"{print $2}' | sort -nu | _csv_join || true)
    fi
    if [ -z "$ports" ] && [ -f /etc/ssh/sshd_config ]; then
        ports=$(grep -hE '^[[:space:]]*Port[[:space:]]+[0-9]+' /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf 2>/dev/null \
            | awk '{print $2}' | sort -nu | _csv_join || true)
    fi
    [ -z "$ports" ] && ports="22"
    CURRENT_SSH_PORTS="$ports"
}

_detect_firewall() {
    FW_TYPE="none"
    FW_ZONE="public"
    if command -v firewall-cmd >/dev/null 2>&1 && firewall-cmd --state >/dev/null 2>&1; then
        FW_TYPE="firewalld"
        FW_ZONE=$(firewall-cmd --get-default-zone 2>/dev/null || echo "public")
        [ -z "$FW_ZONE" ] && FW_ZONE="public"
    elif command -v ufw >/dev/null 2>&1 && ufw status 2>/dev/null | grep -qi "Status: active"; then
        FW_TYPE="ufw"
    elif command -v nft >/dev/null 2>&1 && nft list ruleset 2>/dev/null | awk '
        /hook input/ {in_inp=1}
        in_inp && /(policy drop|policy reject| drop$| reject$)/ {found=1; exit}
        in_inp && /}/ {in_inp=0}
        END{exit !found}
    '; then
        FW_TYPE="nftables"
    elif command -v iptables >/dev/null 2>&1 && iptables -S INPUT 2>/dev/null | grep -qE '(^-P INPUT (DROP|REJECT)|-j (DROP|REJECT))'; then
        FW_TYPE="iptables"
    fi
}

_detect_env() {
    _detect_distro
    _detect_pkg_mgr
    _detect_virt
    _detect_init_sys
    _detect_hw
    _detect_selinux
    _detect_ssh_env
    _detect_firewall

    if [ -z "$TARGET_SSH_USER" ]; then
        if [ -n "${SUDO_USER:-}" ] && [ "$SUDO_USER" != "root" ]; then
            TARGET_SSH_USER="$SUDO_USER"
        else
            TARGET_SSH_USER="root"
        fi
    fi
}

_get_user_home() {
    local u="$1" h=""
    command -v getent >/dev/null 2>&1 && h=$(getent passwd "$u" 2>/dev/null | awk -F: '{print $6; exit}')
    [ -z "$h" ] && [ -r /etc/passwd ] && h=$(awk -F: -v user="$u" '$1==user{print $6; exit}' /etc/passwd 2>/dev/null)
    [ -z "$h" ] && [ "$u" = "root" ] && h="/root"
    printf '%s' "$h"
}

_port_in_use() {
    local port="$1" proto="${2:-tcp}" flag="-lnt"
    _is_valid_port "$port" || return 1
    [ "$proto" = "udp" ] && flag="-lnu"
    if command -v ss >/dev/null 2>&1; then
        ss "$flag" 2>/dev/null | awk '{print $4}' | grep -Eq "(:|\])${port}$"
        return $?
    fi
    if command -v netstat >/dev/null 2>&1; then
        netstat "$flag" 2>/dev/null | awk '{print $4}' | grep -Eq "(:|\])${port}$"
        return $?
    fi
    local hex_port f cond=""
    hex_port=$(printf '%04X' "$port")
    [ "$proto" = "tcp" ] && cond='&& $4=="0A"'
    for f in /proc/net/${proto} /proc/net/${proto}6; do
        [ -r "$f" ] || continue
        if [ "$proto" = "tcp" ]; then
            awk -v hp=":$hex_port" 'NR>1 && $4=="0A" && substr($2, length($2)-4)==hp {found=1; exit} END{exit !found}' "$f" 2>/dev/null && return 0
        else
            awk -v hp=":$hex_port" 'NR>1 && substr($2, length($2)-4)==hp {found=1; exit} END{exit !found}' "$f" 2>/dev/null && return 0
        fi
    done
    return 1
}

_rand_free_high_port() {
    local min=20000 range=40001 raw p try=0
    while [ "$try" -lt 80 ]; do
        try=$((try + 1))
        raw=""
        if [ -r /dev/urandom ] && command -v od >/dev/null 2>&1; then
            raw=$(od -An -tu4 -N4 /dev/urandom 2>/dev/null | tr -cd '0-9')
        fi
        _is_int "$raw" || raw=$(( RANDOM * 32768 + RANDOM ))
        p=$(( min + (10#$raw % range) ))
        if ! _port_in_use "$p" tcp; then
            printf '%s' "$p"
            return 0
        fi
    done
    return 1
}

_sshd_test() {
    command -v sshd >/dev/null 2>&1 || return 1
    [ -d /run/sshd ] || mkdir -p -m 0755 /run/sshd 2>/dev/null || true
    sshd -t 2>&1
}

_ssh_reload_or_restart() {
    local action="${1:-restart}"
    case "$INIT_SYS" in
        systemd)
            systemctl daemon-reload >/dev/null 2>&1 || true
            if [ "$SSH_SOCKET_ENABLED" -eq 1 ] || [ "$SSH_SOCKET_ACTIVE" -eq 1 ]; then
                systemctl restart "$SSH_SOCKET_UNIT" || return 1
                # 同步刷新已在运行的 ssh.service 实例配置
                systemctl try-reload-or-restart "${SSH_SVC_NAME}.service" >/dev/null 2>&1 || true
                return 0
            fi
            if [ "$action" = "reload" ]; then
                systemctl reload "$SSH_SVC_NAME" >/dev/null 2>&1 || systemctl restart "$SSH_SVC_NAME"
            else
                systemctl restart "$SSH_SVC_NAME"
            fi
            ;;
        openrc)   rc-service "$SSH_SVC_NAME" "$action" >/dev/null 2>&1 || rc-service "$SSH_SVC_NAME" restart ;;
        runit)    sv "$action" "$SSH_SVC_NAME" >/dev/null 2>&1 || sv restart "$SSH_SVC_NAME" ;;
        sysvinit) service "$SSH_SVC_NAME" "$action" >/dev/null 2>&1 || "/etc/init.d/${SSH_SVC_NAME}" restart ;;
        *)
            local pid=""
            [ -f /run/sshd.pid ] && pid=$(tr -cd '0-9' < /run/sshd.pid 2>/dev/null || true)
            [ -z "$pid" ] && command -v pgrep >/dev/null 2>&1 && pid=$(pgrep -x sshd 2>/dev/null | head -n1 || true)
            _is_int "$pid" && [ "$pid" -gt 1 ] && kill -HUP "$pid" 2>/dev/null
            ;;
    esac
}

_service_enable_start() {
    local svc="$1"
    [ "$DRY_RUN" -eq 1 ] && { _log_info "[模拟] 启用并启动服务: ${svc}"; return 0; }
    case "$INIT_SYS" in
        systemd)
            systemctl enable "$svc" >/dev/null 2>&1 || true
            systemctl restart "$svc" >/dev/null 2>&1 || systemctl start "$svc"
            ;;
        openrc)
            rc-update add "$svc" default >/dev/null 2>&1 || true
            rc-service "$svc" restart >/dev/null 2>&1 || rc-service "$svc" start
            ;;
        runit)
            [ -d "/etc/sv/${svc}" ] && [ ! -e "/var/service/${svc}" ] && ln -s "/etc/sv/${svc}" "/var/service/${svc}" 2>/dev/null || true
            sv up "$svc" >/dev/null 2>&1
            ;;
        sysvinit)
            command -v update-rc.d >/dev/null 2>&1 && update-rc.d "$svc" defaults >/dev/null 2>&1 || true
            command -v chkconfig >/dev/null 2>&1 && chkconfig "$svc" on >/dev/null 2>&1 || true
            service "$svc" restart >/dev/null 2>&1 || service "$svc" start
            ;;
        *) return 1 ;;
    esac
}

_service_is_active() {
    local svc="$1"
    case "$INIT_SYS" in
        systemd)  systemctl is-active --quiet "$svc" 2>/dev/null ;;
        openrc)   rc-service "$svc" status >/dev/null 2>&1 ;;
        runit)    sv status "$svc" 2>/dev/null | grep -q '^run:' ;;
        sysvinit) service "$svc" status >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

_sysctl_apply() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    if sysctl --system >/dev/null 2>&1; then return 0; fi
    local f
    for f in /etc/sysctl.d/*.conf /etc/sysctl.conf; do
        [ -f "$f" ] && sysctl -p "$f" >/dev/null 2>&1 || true
    done
}

_sysctl_set_live() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    sysctl -w "${1}=${2}" >/dev/null 2>&1
}

_sysctl_get() {
    sysctl -n "$1" 2>/dev/null | tr -s '[:space:]' ' ' | sed 's/^ //; s/ $//' || true
}

_sysctl_persist_kv() {
    local target_drop="$1" key="$2" val="$3"
    if [ -d /etc/sysctl.d ]; then
        return 0 # 由调用方整文件写入 target_drop
    fi
    _backup_file /etc/sysctl.conf
    local tmp="/etc/sysctl.conf.vh.$$"
    awk -v k="$key" -v v="$val" '
        {
            line=$0; sub(/^[[:space:]]+/, "", line)
            if (line !~ /^#/ && index(line, "=") > 0) {
                ck=substr(line, 1, index(line, "=")-1); sub(/[[:space:]]+$/, "", ck)
                if (ck == k) { print k " = " v; found=1; next }
            }
            print
        }
        END { if (!found) print k " = " v }
    ' /etc/sysctl.conf > "$tmp" || { rm -f "$tmp"; return 1; }
    cat "$tmp" > /etc/sysctl.conf && rm -f "$tmp"
}

# ==============================================================================
# 统一防火墙原语（零吞错、全协议栈、不破坏已有 Docker/自定义表）
# ==============================================================================

_fw_persist_nft_table() {
    local nft_file="/etc/nftables.d/vps-harden.nft"
    [ -d /etc/nftables.d ] && command -v nft >/dev/null 2>&1 || return 0
    nft list table inet vps_harden >/dev/null 2>&1 || return 0
    local tmp="${nft_file}.tmp.$$"
    {
        echo "table inet vps_harden"
        echo "delete table inet vps_harden"
        nft list table inet vps_harden
    } > "$tmp" 2>/dev/null && chmod 644 "$tmp" && mv -f "$tmp" "$nft_file" || rm -f "$tmp"
}

_fw_persist_iptables() {
    mkdir -p /etc/iptables 2>/dev/null || true
    if command -v iptables-save >/dev/null 2>&1; then
        _backup_file /etc/iptables/rules.v4
        iptables-save > /etc/iptables/rules.v4 2>/dev/null || true
        if [ "$OS_FAMILY" = "rhel" ] && [ -d /etc/sysconfig ]; then
            _backup_file /etc/sysconfig/iptables
            iptables-save > /etc/sysconfig/iptables 2>/dev/null || true
        fi
    fi
    if command -v ip6tables-save >/dev/null 2>&1; then
        _backup_file /etc/iptables/rules.v6
        ip6tables-save > /etc/iptables/rules.v6 2>/dev/null || true
        if [ "$OS_FAMILY" = "rhel" ] && [ -d /etc/sysconfig ]; then
            _backup_file /etc/sysconfig/ip6tables
            ip6tables-save > /etc/sysconfig/ip6tables 2>/dev/null || true
        fi
    fi
    command -v netfilter-persistent >/dev/null 2>&1 && netfilter-persistent save >/dev/null 2>&1 || true
}

_fw_open_port() {
    local port="$1" proto="${2:-tcp}"
    # 统一支持单端口与 start-end / start:end 端口段
    local dash_port="${port//:/-}" colon_port="${port//-/:}"
    [ "$DRY_RUN" -eq 1 ] && return 0
    case "$FW_TYPE" in
        firewalld)
            firewall-cmd --permanent --zone="$FW_ZONE" --add-port="${dash_port}/${proto}" >/dev/null || return 1
            ;;
        ufw)
            ufw allow "${colon_port}/${proto}" >/dev/null || return 1
            ;;
        nftables)
            if command -v nft >/dev/null 2>&1 && nft list table inet vps_harden >/dev/null 2>&1; then
                nft add rule inet vps_harden input "$proto" dport "$dash_port" accept >/dev/null 2>&1 || return 1
                _fw_persist_nft_table
            fi
            ;;
        iptables)
            if command -v iptables >/dev/null 2>&1; then
                iptables -C INPUT -p "$proto" --dport "$colon_port" -j ACCEPT >/dev/null 2>&1 || \
                    iptables -I INPUT 1 -p "$proto" --dport "$colon_port" -j ACCEPT >/dev/null || return 1
            fi
            if command -v ip6tables >/dev/null 2>&1; then
                ip6tables -C INPUT -p "$proto" --dport "$colon_port" -j ACCEPT >/dev/null 2>&1 || \
                    ip6tables -I INPUT 1 -p "$proto" --dport "$colon_port" -j ACCEPT >/dev/null 2>&1 || true
            fi
            _fw_persist_iptables
            ;;
    esac
    return 0
}

_fw_close_port() {
    local port="$1" proto="${2:-tcp}"
    local dash_port="${port//:/-}" colon_port="${port//-/:}"
    [ "$DRY_RUN" -eq 1 ] && return 0
    case "$FW_TYPE" in
        firewalld)
            firewall-cmd --permanent --zone="$FW_ZONE" --remove-port="${dash_port}/${proto}" >/dev/null 2>&1 || true
            [ "$dash_port" = "22" ] && firewall-cmd --permanent --zone="$FW_ZONE" --remove-service=ssh >/dev/null 2>&1 || true
            firewall-cmd --reload >/dev/null 2>&1 || true
            ;;
        ufw)
            ufw --force delete allow "${colon_port}/${proto}" >/dev/null 2>&1 || true
            if [ "$colon_port" = "22" ]; then
                ufw --force delete allow ssh >/dev/null 2>&1 || true
                ufw --force delete allow OpenSSH >/dev/null 2>&1 || true
            fi
            ;;
        nftables)
            if command -v nft >/dev/null 2>&1 && nft list table inet vps_harden >/dev/null 2>&1; then
                local removed=0 h
                while IFS= read -r h; do
                    if [ -n "$h" ] && nft delete rule inet vps_harden input handle "$h" >/dev/null 2>&1; then
                        removed=1
                    fi
                done < <(nft -a list chain inet vps_harden input 2>/dev/null | awk -v p="$dash_port" -v pr="$proto" '$0 ~ pr " dport " p " " && /# handle /{print $NF}')
                # 同步处理集合规则（如 tcp dport { 22, 80, 443 } accept）
                local cur_tbl tmp_nft
                cur_tbl=$(nft list table inet vps_harden 2>/dev/null || true)
                if [ -n "$cur_tbl" ]; then
                    tmp_nft=$(mktemp /tmp/vpsh_nft.XXXXXX 2>/dev/null) || tmp_nft=""
                    if [ -n "$tmp_nft" ]; then
                        local changed_flag
                        changed_flag=$(mktemp /tmp/vpsh_nft_chg.XXXXXX 2>/dev/null) || changed_flag=""
                        [ -n "$changed_flag" ] && rm -f "$changed_flag"
                        {
                            echo "table inet vps_harden"
                            echo "delete table inet vps_harden"
                            printf '%s\n' "$cur_tbl" | awk -v pr="$proto" -v target="$dash_port" -v cf="$changed_flag" '
                                {
                                    pat = pr "[[:space:]]+dport[[:space:]]+\\{[^}]+\\}"
                                    if (match($0, pat)) {
                                        prefix = substr($0, 1, RSTART-1)
                                        seg = substr($0, RSTART, RLENGTH)
                                        suffix = substr($0, RSTART+RLENGTH)
                                        body = seg; sub(/^.*\{/, "", body); sub(/\}.*$/, "", body)
                                        n = split(body, arr, ",")
                                        new_body = ""; hit = 0
                                        for (i=1; i<=n; i++) {
                                            item = arr[i]; gsub(/^[[:space:]]+|[[:space:]]+$/, "", item)
                                            if (item == target) { hit = 1; continue }
                                            if (item != "") new_body = (new_body == "" ? item : new_body ", " item)
                                        }
                                        if (hit) {
                                            if (cf != "") print "1" > cf
                                            if (new_body == "") next
                                            print prefix pr " dport { " new_body " }" suffix
                                            next
                                        }
                                    }
                                    print
                                }
                            '
                        } > "$tmp_nft"
                        if [ -n "$changed_flag" ] && [ -f "$changed_flag" ]; then
                            rm -f "$changed_flag"
                            if nft -c -f "$tmp_nft" >/dev/null 2>&1 && nft -f "$tmp_nft" >/dev/null 2>&1; then
                                removed=1
                            else
                                rm -f "$tmp_nft"
                                _log_err "nftables 集合规则重建失败，已保持原规则不变。"
                                return 1
                            fi
                        fi
                        rm -f "$tmp_nft" "$changed_flag"
                    fi
                fi
                if [ "$removed" -eq 1 ]; then
                    _fw_persist_nft_table
                else
                    _log_warn "nftables 表 inet vps_harden 中未找到精确规则 ${dash_port}/${proto}（若在更大端口段内，请按原段移除）。"
                    return 1
                fi
            fi
            ;;
        iptables)
            if command -v iptables >/dev/null 2>&1; then
                while iptables -C INPUT -p "$proto" --dport "$colon_port" -j ACCEPT >/dev/null 2>&1; do
                    iptables -D INPUT -p "$proto" --dport "$colon_port" -j ACCEPT >/dev/null 2>&1 || break
                done
            fi
            if command -v ip6tables >/dev/null 2>&1; then
                while ip6tables -C INPUT -p "$proto" --dport "$colon_port" -j ACCEPT >/dev/null 2>&1; do
                    ip6tables -D INPUT -p "$proto" --dport "$colon_port" -j ACCEPT >/dev/null 2>&1 || break
                done
            fi
            _fw_persist_iptables
            ;;
    esac
}

_fw_reload_active() {
    [ "$DRY_RUN" -eq 1 ] && return 0
    case "$FW_TYPE" in
        firewalld) firewall-cmd --reload >/dev/null ;;
        ufw)       ufw reload >/dev/null 2>&1 || true ;;
    esac
}

# ==============================================================================
# 包管理器抽象
# ==============================================================================

_apt_env=(
    DEBIAN_FRONTEND=noninteractive
    DEBIAN_PRIORITY=critical
    NEEDRESTART_MODE=l
    NEEDRESTART_SUSPEND=1
    UCF_FORCE_CONFOLD=1
    APT_LISTCHANGES_FRONTEND=none
)
_apt_opts=(
    -o Acquire::Retries=2
    -o Acquire::http::Timeout=25
    -o Acquire::https::Timeout=25
    -o DPkg::Use-Pty=0
    -o Dpkg::Options::="--force-confdef"
    -o Dpkg::Options::="--force-confold"
    -o Dpkg::Options::="--force-unsafe-io"
)

_apt_heal_dpkg() {
    if [ -d /var/lib/dpkg/updates ] && [ -n "$(ls -A /var/lib/dpkg/updates 2>/dev/null)" ]; then
        if ! (command -v pgrep >/dev/null 2>&1 && { pgrep -x dpkg >/dev/null 2>&1 || pgrep -x apt-get >/dev/null 2>&1 || pgrep -x apt >/dev/null 2>&1; }); then
            _log_warn "检测到未完成的 dpkg 事务残留，尝试无交互修复..."
            _with_timeout 90 env "${_apt_env[@]}" dpkg --configure -a --force-confdef --force-confold </dev/null >/dev/null 2>&1 || true
        fi
    fi
}

_pkg_map_name() {
    local pkg="$1"
    case "${PKG_MGR}:${pkg}" in
        apk:python3-systemd|xbps:python3-systemd|emerge:python3-systemd) echo "" ;;
        apk:unattended-upgrades|apk:semanage) echo "" ;;
        pacman:python3-systemd) echo "python-systemd" ;;
        apt:semanage|dnf:semanage) echo "policycoreutils-python-utils" ;;
        yum:semanage)
            [ "${OS_VERSION_ID%%.*}" = "7" ] && echo "policycoreutils-python" || echo "policycoreutils-python-utils" ;;
        pacman:ca-certificates) echo "ca-certificates-utils" ;;
        emerge:jq) echo "app-misc/jq" ;;
        emerge:curl) echo "net-misc/curl" ;;
        emerge:wget) echo "net-misc/wget" ;;
        emerge:git) echo "dev-vcs/git" ;;
        emerge:htop) echo "sys-process/htop" ;;
        emerge:tmux) echo "app-misc/tmux" ;;
        emerge:unzip) echo "app-arch/unzip" ;;
        emerge:lsof) echo "sys-process/lsof" ;;
        emerge:ca-certificates) echo "app-misc/ca-certificates" ;;
        emerge:fail2ban) echo "net-analyzer/fail2ban" ;;
        emerge:chrony) echo "net-misc/chrony" ;;
        emerge:ufw) echo "net-firewall/ufw" ;;
        *) echo "$pkg" ;;
    esac
}

_pkg_update_system() {
    [ "$DRY_RUN" -eq 1 ] && { _log_info "[模拟] 使用 ${PKG_MGR} 执行非交互系统更新"; return 0; }
    case "$PKG_MGR" in
        apt)
            _apt_heal_dpkg
            _with_timeout 180 env "${_apt_env[@]}" apt-get update "${_apt_opts[@]}" </dev/null || return 1
            _with_timeout 600 env "${_apt_env[@]}" apt-get upgrade -y "${_apt_opts[@]}" </dev/null || return 1
            ;;
        dnf)    _with_timeout 600 dnf upgrade -y --setopt=timeout=25 </dev/null || _with_timeout 600 dnf upgrade -y </dev/null ;;
        yum)    _with_timeout 600 yum update -y --setopt=timeout=25 </dev/null || _with_timeout 600 yum update -y </dev/null ;;
        apk)    _with_timeout 120 apk update --no-progress </dev/null && _with_timeout 300 apk upgrade --no-progress </dev/null ;;
        pacman) _with_timeout 600 pacman -Syu --noconfirm </dev/null ;;
        zypper) _with_timeout 180 zypper --non-interactive refresh </dev/null && { _with_timeout 600 zypper --non-interactive update -y </dev/null || _with_timeout 600 zypper --non-interactive update </dev/null; } ;;
        xbps)   _with_timeout 600 xbps-install -Syu </dev/null ;;
        emerge|slackpkg) _log_warn "${PKG_MGR} 建议人工执行全量更新，此处跳过。" ;;
        *)      _log_warn "未识别包管理器（${PKG_MGR}），跳过系统自动更新。"; return 2 ;;
    esac
}

_pkg_install() {
    local mapped="" p mp
    for p in "$@"; do
        mp=$(_pkg_map_name "$p")
        [ -n "$mp" ] && mapped="${mapped:+$mapped }$mp"
    done
    [ -z "$mapped" ] && return 0
    [ "$DRY_RUN" -eq 1 ] && { _log_info "[模拟] 使用 ${PKG_MGR} 安装: ${mapped}"; return 0; }

    # shellcheck disable=SC2086
    case "$PKG_MGR" in
        apt)
            _apt_heal_dpkg
            _with_timeout 300 env "${_apt_env[@]}" apt-get install -y --no-install-recommends "${_apt_opts[@]}" $mapped </dev/null || {
                _with_timeout 120 env "${_apt_env[@]}" apt-get update "${_apt_opts[@]}" </dev/null || true
                _with_timeout 300 env "${_apt_env[@]}" apt-get install -y --no-install-recommends "${_apt_opts[@]}" $mapped </dev/null
            }
            ;;
        dnf)    _with_timeout 300 dnf install -y --setopt=timeout=25 $mapped </dev/null || _with_timeout 300 dnf install -y $mapped </dev/null ;;
        yum)
            _with_timeout 300 yum install -y --setopt=timeout=25 $mapped </dev/null || {
                _with_timeout 120 yum install -y epel-release </dev/null >/dev/null 2>&1 || true
                _with_timeout 300 yum install -y $mapped </dev/null
            }
            ;;
        apk)    _with_timeout 180 apk add --no-progress $mapped </dev/null ;;
        pacman) _with_timeout 300 pacman -S --noconfirm --needed $mapped </dev/null ;;
        zypper) _with_timeout 300 zypper --non-interactive install --no-recommends $mapped </dev/null || _with_timeout 300 zypper --non-interactive install $mapped </dev/null ;;
        xbps)   _with_timeout 300 xbps-install -Sy $mapped </dev/null ;;
        emerge) _with_timeout 600 emerge --noreplace $mapped </dev/null ;;
        *)      _log_warn "未识别包管理器，无法自动安装: ${mapped}"; return 1 ;;
    esac
}

_pkg_enable_epel_if_needed() {
    case "$PKG_MGR" in
        dnf)
            [ "$OS_ID" != "fedora" ] && [ "$OS_ID" != "amzn" ] && [ "$OS_ID" != "amazon" ] && \
                { rpm -q epel-release >/dev/null 2>&1 || _pkg_install epel-release >/dev/null 2>&1 || true; }
            ;;
        yum) rpm -q epel-release >/dev/null 2>&1 || _pkg_install epel-release >/dev/null 2>&1 || true ;;
    esac
}

# ==============================================================================
# 第 0 项：只读环境侦测汇总
# ==============================================================================

_step0_detect() {
    _log_section "0. 只读环境侦测汇总"
    printf '发行版 / 版本  : %s (%s / family=%s / ver=%s)\n' "$OS_PRETTY" "$OS_ID" "$OS_FAMILY" "${OS_VERSION_ID:-未知}"
    printf '内核 / 架构    : %s / %s\n' "$KERNEL_VER" "$CPU_ARCH"
    printf '虚拟化 / 容器  : %s (container=%s)\n' "$VIRT_TYPE" "$IS_CONTAINER"
    printf '包管理器 / Init: %s / %s' "$PKG_MGR" "$INIT_SYS"
    [ "$INIT_SYS" = "systemd" ] && printf ' (v%s)' "$SYSTEMD_VER"
    printf '\n'
    printf 'CPU / 内存     : %s 核 / 总 %s MB（可用 %s MB）\n' "$CPU_CORES" "$MEM_TOTAL_MB" "$MEM_AVAIL_MB"
    printf 'Swap / 根分区  : Swap %s MB / 根总 %s MB，剩余 %s MB (%s)\n' "$SWAP_TOTAL_MB" "$DISK_TOTAL_MB" "$DISK_AVAIL_MB" "${ROOT_FSTYPE:-unknown}"
    printf 'OpenSSH / 服务 : %s / %s\n' "$OPENSSH_VER" "$SSH_SVC_NAME"
    printf '当前 SSH 端口  : %s\n' "$CURRENT_SSH_PORTS"
    printf 'socket 激活    : %s (enabled=%s / active=%s)\n' "$SSH_SOCKET_UNIT" "$SSH_SOCKET_ENABLED" "$SSH_SOCKET_ACTIVE"
    printf '防火墙 / SELinux: %s (zone=%s) / %s\n' "$FW_TYPE" "$FW_ZONE" "$SELINUX_MODE"
    printf '目标 SSH 用户  : %s\n' "$TARGET_SSH_USER"
    printf '备份根目录     : %s\n' "$VH_BACKUP_ROOT"

    [ "$OS_FAMILY" = "nixos" ] && _log_warn "检测到 NixOS（声明式系统）：仅支持只读审计，请在 /etc/nixos/configuration.nix 中声明配置。"
    [ "$IS_CONTAINER" -eq 1 ] && _log_warn "检测到容器环境（${VIRT_TYPE}）：将跳过系统校时修改、Swap/ZRAM 创建，并对只读 sysctl 项安全降级。"
}

# ==============================================================================
# 第 1 项：新鸡安全基线只读审计
# ==============================================================================

_step1_audit() {
    _log_section "1. 新鸡安全基线只读审计"
    local key_count=0 cron_hits=0 user home ak line fp

    echo "--- [1.1] 检查 SSH authorized_keys（仅显示指纹与注释，绝不触碰私钥）---"
    while IFS=: read -r user _ _ _ _ home shell; do
        [ -n "$home" ] || continue
        ak="${home}/.ssh/authorized_keys"
        [ -f "$ak" ] || continue
        echo "用户 ${user} (${shell}) -> ${ak}:"
        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in ""|"#"*) continue ;; esac
            key_count=$((key_count + 1))
            if command -v ssh-keygen >/dev/null 2>&1; then
                fp=$(printf '%s\n' "$line" | ssh-keygen -lf - 2>/dev/null || echo "格式异常或无法解析指纹")
                echo "  - ${fp}"
            else
                echo "  - $(printf '%s' "$line" | awk '{print $1, $3}')"
            fi
        done < "$ak"
    done < /etc/passwd 2>/dev/null
    [ "$key_count" -eq 0 ] && echo "  （当前未发现任何已配置的 authorized_keys 公钥）"

    echo ""
    echo "--- [1.2] 检查系统与用户 crontab 计划任务 ---"
    local d f cbody
    if [ -f /etc/crontab ]; then
        cbody=$(grep -vE '^[[:space:]]*(#|$|SHELL=|PATH=|MAILTO=|HOME=)' /etc/crontab 2>/dev/null || true)
        [ -n "$cbody" ] && { echo "/etc/crontab:"; printf '%s\n' "$cbody" | sed 's/^/  /'; cron_hits=$((cron_hits + 1)); }
    fi
    for d in /etc/cron.d /var/spool/cron/crontabs /var/spool/cron; do
        [ -d "$d" ] || continue
        for f in "$d"/*; do
            [ -f "$f" ] || continue
            cbody=$(grep -vE '^[[:space:]]*(#|$|SHELL=|PATH=|MAILTO=|HOME=)' "$f" 2>/dev/null || true)
            [ -n "$cbody" ] && { echo "${f}:"; printf '%s\n' "$cbody" | sed 's/^/  /'; cron_hits=$((cron_hits + 1)); }
        done
    done
    [ "$cron_hits" -eq 0 ] && echo "  （未发现非默认/用户自定义 cron 任务）"

    echo ""
    echo "--- [1.3] 检查异常或自定义自启服务 ---"
    if [ "$INIT_SYS" = "systemd" ]; then
        local custom_units
        custom_units=$(ls -1 /etc/systemd/system/*.service /etc/systemd/system/*.timer 2>/dev/null | grep -vE '(snap\.|cloud-|dbus-|display-manager|default\.target|syslog)' || true)
        if [ -n "$custom_units" ]; then
            echo "自定义 /etc/systemd/system 单元："
            printf '%s\n' "$custom_units" | sed 's/^/  - /'
        else
            echo "  （/etc/systemd/system 顶层无额外自定义 service/timer）"
        fi
        echo "运行中服务概览（前 25 条）："
        systemctl list-units --type=service --state=running --no-legend --no-pager 2>/dev/null | awk '{print "  - " $1}' | head -n 25 || true
    elif [ "$INIT_SYS" = "openrc" ]; then
        rc-update show default 2>/dev/null | sed 's/^/  /' || true
    elif [ "$INIT_SYS" = "runit" ]; then
        ls -l /var/service 2>/dev/null | sed 's/^/  /' || true
    else
        echo "  （当前 init=${INIT_SYS}，跳过 systemd 单元扫描）"
    fi

    echo ""
    echo "--- [1.4] 检查当前监听端口 ---"
    if command -v ss >/dev/null 2>&1; then
        ss -tulpn 2>/dev/null | head -n 60 || ss -tuln 2>/dev/null | head -n 60 || true
    elif command -v netstat >/dev/null 2>&1; then
        netstat -tulpn 2>/dev/null | head -n 60 || netstat -tuln 2>/dev/null | head -n 60 || true
    else
        awk 'NR>1 && $4=="0A"{print "  TCP " $2}' /proc/net/tcp /proc/net/tcp6 2>/dev/null | head -n 40 || true
        awk 'NR>1{print "  UDP " $2}' /proc/net/udp /proc/net/udp6 2>/dev/null | head -n 40 || true
    fi

    _report_record "1. 安全基线只读审计" "待核查" "公钥 ${key_count} 条 / 计划任务文件 ${cron_hits} 处" "已输出明细供复核"
    # 交互模式下后续每一步都会单独询问是否执行，不再在此处重复拦截
}

# ==============================================================================
# 第 2 项：系统更新与基础工具安装
# ==============================================================================

_step2_update_and_tools() {
    _log_section "2. 系统更新与基础工具安装"
    local tools="curl wget git htop tmux unzip lsof ca-certificates jq"
    local before="未执行全量更新" after="已更新并补齐基础工具" verify="模拟模式"

    if [ "$SKIP_UPDATE" -eq 1 ]; then
        _log_info "已按参数跳过系统软件包全量更新。"
        before="已跳过系统更新"
    elif _pkg_update_system; then
        _log_ok "系统软件包更新完成。"
    else
        _log_warn "系统更新未完全成功，请核查软件源；继续尝试安装基础工具。"
        after="系统更新存在告警"
    fi

    _pkg_enable_epel_if_needed

    local missing="" t
    for t in $tools; do
        if [ "$t" = "ca-certificates" ]; then
            [ ! -e /etc/ssl/certs/ca-certificates.crt ] && [ ! -e /etc/pki/tls/certs/ca-bundle.crt ] && missing="${missing:+$missing }$t"
        else
            command -v "$t" >/dev/null 2>&1 || missing="${missing:+$missing }$t"
        fi
    done

    if [ -n "$missing" ]; then
        _log_info "安装缺失工具: ${missing}"
        # shellcheck disable=SC2086
        if ! _pkg_install $missing; then
            for t in $missing; do
                _pkg_install "$t" >/dev/null 2>&1 || _log_warn "包安装失败（可能需额外源）: ${t}"
            done
        fi
    else
        _log_ok "所有日常必备工具均已就绪。"
    fi

    if [ "$DRY_RUN" -eq 0 ]; then
        if command -v update-ca-certificates >/dev/null 2>&1; then
            update-ca-certificates >/dev/null 2>&1 || true
        elif command -v update-ca-trust >/dev/null 2>&1; then
            update-ca-trust extract >/dev/null 2>&1 || update-ca-trust >/dev/null 2>&1 || true
        fi
        local ok_cnt=0 total_cnt=0 still_miss=""
        for t in curl wget git htop tmux unzip lsof jq; do
            total_cnt=$((total_cnt + 1))
            if command -v "$t" >/dev/null 2>&1; then ok_cnt=$((ok_cnt + 1)); else still_miss="${still_miss:+$still_miss,}$t"; fi
        done
        [ -z "$still_miss" ] && verify="基础工具 ${ok_cnt}/${total_cnt} 就绪" || verify="就绪 ${ok_cnt}/${total_cnt}，缺失: ${still_miss}"
    fi
    _report_record "2. 系统更新与基础工具" "$before" "$after" "$verify"
}

# ==============================================================================
# 第 3 项：时区与 NTP 时钟同步
# ==============================================================================

_step3_timezone_ntp() {
    _log_section "3. 时区与 NTP 时钟同步 (${TARGET_TIMEZONE})"
    local before_tz="未知"
    if command -v timedatectl >/dev/null 2>&1; then
        before_tz=$(timedatectl show -p Timezone --value 2>/dev/null || timedatectl 2>/dev/null | awk -F': ' '/Time zone:/{print $2; exit}' || echo "未知")
    elif [ -f /etc/timezone ]; then
        before_tz=$(tr -d '\r\n' < /etc/timezone 2>/dev/null)
    elif [ -L /etc/localtime ]; then
        before_tz=$(readlink /etc/localtime 2>/dev/null | sed 's|.*/zoneinfo/||' || echo "未知")
    fi

    if [ "$IS_CONTAINER" -eq 1 ]; then
        _log_warn "容器环境（${VIRT_TYPE}）共享宿主机内核时钟，按策略跳过系统 NTP 校时修改（仅按需更新用户态时区）。"
        if [ "$DRY_RUN" -eq 0 ] && [ -f "/usr/share/zoneinfo/${TARGET_TIMEZONE}" ]; then
            _backup_file /etc/localtime
            ln -snf "/usr/share/zoneinfo/${TARGET_TIMEZONE}" /etc/localtime 2>/dev/null || true
            [ -f /etc/timezone ] && { _backup_file /etc/timezone; printf '%s\n' "$TARGET_TIMEZONE" > /etc/timezone 2>/dev/null || true; }
        fi
        _report_record "3. 时区与 NTP 校时" "$before_tz" "容器跳过校时（时区 ${TARGET_TIMEZONE}）" "宿主机托管时钟"
        return 0
    fi

    [ "$SKIP_NTP" -eq 1 ] && { _report_record "3. 时区与 NTP 校时" "$before_tz" "已跳过" "用户指定跳过"; return 0; }

    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 设置时区为 ${TARGET_TIMEZONE} 并启用 systemd-timesyncd 或 chrony"
        _report_record "3. 时区与 NTP 校时" "$before_tz" "模拟 ${TARGET_TIMEZONE}" "模拟模式"
        return 0
    fi

    [ -f "/usr/share/zoneinfo/${TARGET_TIMEZONE}" ] || _pkg_install tzdata >/dev/null 2>&1 || true
    if command -v timedatectl >/dev/null 2>&1 && [ "$INIT_SYS" = "systemd" ]; then
        timedatectl set-timezone "$TARGET_TIMEZONE" 2>/dev/null || \
            { [ -f "/usr/share/zoneinfo/${TARGET_TIMEZONE}" ] && ln -snf "/usr/share/zoneinfo/${TARGET_TIMEZONE}" /etc/localtime 2>/dev/null || true; }
    elif [ -f "/usr/share/zoneinfo/${TARGET_TIMEZONE}" ]; then
        _backup_file /etc/localtime
        ln -snf "/usr/share/zoneinfo/${TARGET_TIMEZONE}" /etc/localtime 2>/dev/null || true
        _backup_file /etc/timezone
        printf '%s\n' "$TARGET_TIMEZONE" > /etc/timezone 2>/dev/null || true
    fi

    local ntp_impl="none"
    if _service_is_active chronyd || _service_is_active chrony; then
        ntp_impl="chrony"
    elif [ "$INIT_SYS" = "systemd" ] && _service_is_active systemd-timesyncd; then
        ntp_impl="systemd-timesyncd"
    elif [ "$INIT_SYS" = "systemd" ] && _unit_exists systemd-timesyncd.service; then
        timedatectl set-ntp true >/dev/null 2>&1 || true
        _service_enable_start systemd-timesyncd >/dev/null 2>&1 || true
        ntp_impl="systemd-timesyncd"
    elif _pkg_install chrony >/dev/null 2>&1; then
        _service_enable_start chronyd >/dev/null 2>&1 || _service_enable_start chrony >/dev/null 2>&1 || true
        ntp_impl="chrony"
    fi

    sleep 1
    local sync_state="已启用(${ntp_impl})"
    if command -v timedatectl >/dev/null 2>&1 && [ "$INIT_SYS" = "systemd" ]; then
        timedatectl status 2>/dev/null | sed 's/^/  /' || true
        [ "$(timedatectl show -p NTPSynchronized --value 2>/dev/null || true)" = "yes" ] && sync_state="已同步" || sync_state="已启用(${ntp_impl})，待自动收敛"
    elif command -v chronyc >/dev/null 2>&1; then
        chronyc tracking 2>/dev/null | head -n 6 | sed 's/^/  /' || true
        sync_state="chrony 运行中"
    fi
    _report_record "3. 时区与 NTP 校时" "$before_tz" "${TARGET_TIMEZONE} / ${ntp_impl}" "$sync_state"
}

# ==============================================================================
# 第 4 项：SSH 公钥检查与权限加固（私钥绝不离本机 / 严格防注入校验）
# ==============================================================================

_validate_pubkey_line() {
    local line="$1"
    case "$line" in
        *"PRIVATE KEY"*|*"'"*|*'`'*|*'$'*|*';'*|*'|'*|*'&'*|*$'\n'*|*$'\r'*) return 2 ;;
    esac
    printf '%s\n' "$line" | grep -Eq '^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:space:]]+[A-Za-z0-9+/=]+([[:space:]]+[A-Za-z0-9._@:+=()-][A-Za-z0-9._@:+=() -]*)?$'
}

_step4_ssh_pubkey() {
    _log_section "4. SSH 公钥检查与权限加固（用户: ${TARGET_SSH_USER}）"
    local home ssh_dir ak grp key_cnt=0
    home=$(_get_user_home "$TARGET_SSH_USER")
    if [ -z "$home" ] || [ ! -d "$home" ]; then
        _log_err "未找到用户 ${TARGET_SSH_USER} 的家目录。"
        _report_record "4. SSH Ed25519 公钥" "家目录不存在" "未修改" "失败"
        return 1
    fi
    ssh_dir="${home}/.ssh"
    ak="${ssh_dir}/authorized_keys"
    [ -f "$ak" ] && key_cnt=$(awk '/^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:space:]]+/{c++} END{print c+0}' "$ak" 2>/dev/null)

    if [ "$key_cnt" -eq 0 ]; then
        _log_warn "当前 ${ak} 尚无可用 SSH 公钥。私钥只存本地 ~/.ssh/，切勿在服务器生成或上传私钥！"
        _log_info "推荐在本地电脑运行：bash vps_harden.sh local-client --target <VPS_IP> --user ${TARGET_SSH_USER} --port ${CURRENT_SSH_PORTS%%,*}"
        if [ "$NON_INTERACTIVE" -eq 0 ] && [ "$DRY_RUN" -eq 0 ] && [ -r /dev/tty ]; then
            if _prompt_yn "是否现在粘贴你的本地公钥（仅 .pub 单行，切勿粘贴私钥）？" "n"; then
                printf '%b[输入]%b 请粘贴一行公钥后回车: ' "$CYAN" "$NC" >&2
                local pub="" rc=0
                IFS= read -r pub </dev/tty || pub=""
                pub="${pub%$'\r'}"
                _validate_pubkey_line "$pub" || rc=$?
                if [ "$rc" -eq 2 ]; then
                    _log_err "检测到私钥或非法控制字符！已立即拒收且未写入、未回显。"
                    exit 1
                elif [ "$rc" -ne 0 ]; then
                    _log_err "公钥格式不合法。"
                else
                    _backup_file "$ak"
                    mkdir -p "$ssh_dir"
                    touch "$ak"
                    printf '%s\n' "$pub" >> "$ak"
                    key_cnt=1
                    _log_ok "公钥已写入 ${ak}。"
                fi
            fi
        fi
    fi

    if [ "$DRY_RUN" -eq 0 ] && [ -d "$ssh_dir" ]; then
        chmod 700 "$ssh_dir" 2>/dev/null || true
        [ -f "$ak" ] && chmod 600 "$ak" 2>/dev/null || true
        grp=$(id -gn "$TARGET_SSH_USER" 2>/dev/null || echo "$TARGET_SSH_USER")
        chown "${TARGET_SSH_USER}:${grp}" "$ssh_dir" 2>/dev/null || true
        [ -f "$ak" ] && chown "${TARGET_SSH_USER}:${grp}" "$ak" 2>/dev/null || true
        [ "$SELINUX_MODE" != "Disabled" ] && command -v restorecon >/dev/null 2>&1 && restorecon -Rv "$ssh_dir" >/dev/null 2>&1 || true
    fi

    if [ "$key_cnt" -gt 0 ]; then
        SSH_HAS_VALID_KEY=1
        _report_record "4. SSH Ed25519 公钥" "原公钥 ${key_cnt} 条" "权限 700/600 + SELinux 校验" "就绪"
    else
        SSH_HAS_VALID_KEY=0
        _report_record "4. SSH Ed25519 公钥" "0 条有效公钥" "待本地推送公钥" "未通过（暂缓禁密码）"
    fi
}

# ==============================================================================
# 第 5 项：私钥免密实测硬闸门
# ==============================================================================

_step5_verify_key_gate() {
    _log_section "5. SSH 登录方式确认与防锁死硬闸门"
    if [ "$KEEP_PASSWORD_AUTH" -eq 1 ]; then
        _log_warn "已选择【保留密码登录】：仅更换高位端口并禁用 22，无需强制公钥。请务必使用强密码并配合 Fail2ban 防爆破！"
        SSH_GATE_PASSED=1
        _report_record "5. SSH 认证确认" "允许密码登录" "保留密码（仅换高位端口+禁 22）" "待新端口实测密码登录"
        return 0
    fi
    if [ "$SSH_HAS_VALID_KEY" -ne 1 ]; then
        if [ "$NON_INTERACTIVE" -eq 0 ] && [ "$DRY_RUN" -eq 0 ] && [ -r /dev/tty ]; then
            _log_warn "当前尚未检测到可用 SSH 公钥。"
            local mode_ans
            mode_ans=$(_prompt_line "请选择：1=保留密码登录，仅换高位端口并禁用 22；2=跳过第 6 项（先去配公钥）" "1")
            if [ "$mode_ans" = "1" ] || [ "${mode_ans,,}" = "p" ]; then
                KEEP_PASSWORD_AUTH=1
                KEEP_PASSWORD_EXPLICIT=1
                SSH_GATE_PASSED=1
                _log_warn "已切换为【保留密码登录 + 高位端口 + 禁用 22】模式（建议同时启用第 8 项 Fail2ban）。"
                _report_record "5. SSH 认证确认" "无公钥" "保留密码（仅换高位端口+禁 22）" "用户选择保留密码"
                return 0
            fi
        fi
        _log_warn "无有效 authorized_keys 公钥且未指定 --keep-password，防锁死硬闸门生效：跳过第 6 项。"
        SSH_GATE_PASSED=0
        _report_record "5. SSH 认证确认" "无公钥" "拦截禁密码与关旧端口" "可加 --keep-password 保留密码换端口"
        return 0
    fi
    local test_port
    test_port=$(_get_current_session_port)
    [ -z "$test_port" ] && test_port="${CURRENT_SSH_PORTS%%,*}"
    _is_valid_port "$test_port" || test_port="22"

    if [ "$PUBKEY_VERIFIED" -eq 1 ]; then
        SSH_GATE_PASSED=1
        _report_record "5. 私钥免密硬闸门" "待验证" "已确认本地免密通过" "通过（参数确认）"
        return 0
    fi

    echo "请在【你的本地电脑】新开终端实测免密登录（保持当前连接不要关）："
    echo "  ssh -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o BatchMode=yes -p ${test_port} ${TARGET_SSH_USER}@<你的VPS_IP> 'echo OK'"
    echo ""

    if [ "$DRY_RUN" -eq 1 ]; then
        SSH_GATE_PASSED=1
        _report_record "5. 私钥免密硬闸门" "待验证" "模拟演练" "模拟通过"
        return 0
    fi
    if [ "$NON_INTERACTIVE" -eq 1 ]; then
        SSH_GATE_PASSED=0
        _log_warn "非交互模式未传 --pubkey-verified，暂缓修改 SSH。"
        _report_record "5. 私钥免密硬闸门" "待验证" "未传确认标记" "拦截（防锁死）"
        return 0
    fi
    local ans
    ans=$(_prompt_line "已在另一终端看到 OK 请输入 y；若要【保留密码登录仅换高位端口】请输入 p；其他键跳过第 6 项" "n")
    case "$ans" in
        y|Y|yes|YES|Yes)
            KEEP_PASSWORD_AUTH=0
            SSH_GATE_PASSED=1
            _report_record "5. 私钥免密硬闸门" "待验证" "本地实测免密成功（将禁密码）" "已通过" ;;
        p|P)
            KEEP_PASSWORD_AUTH=1
            KEEP_PASSWORD_EXPLICIT=1
            SSH_GATE_PASSED=1
            _log_warn "已切换为【保留密码登录 + 高位端口 + 禁用 22】模式（建议启用 Fail2ban）。"
            _report_record "5. SSH 认证确认" "有公钥" "保留密码（仅换高位端口+禁 22）" "用户选择保留密码" ;;
        *)
            SSH_GATE_PASSED=0
            _report_record "5. 私钥免密硬闸门" "待验证" "未确认免密" "拦截（防锁死）" ;;
    esac
}

# ==============================================================================
# 第 6 项：修改高位 SSH 端口 + 禁密码（两阶段防锁死 + Match 保护 + ssh.socket）
# ==============================================================================

_selinux_allow_ssh_port() {
    local port="$1"
    [ "$SELINUX_MODE" = "Disabled" ] && return 0
    if ! command -v semanage >/dev/null 2>&1; then
        _log_info "SELinux=${SELINUX_MODE}，安装 semanage 工具以放行新 SSH 端口..."
        _pkg_install semanage >/dev/null 2>&1 || true
    fi
    if command -v semanage >/dev/null 2>&1; then
        if semanage port -l 2>/dev/null | awk '$1=="ssh_port_t"' | grep -qw "$port"; then
            return 0
        fi
        semanage port -a -t ssh_port_t -p tcp "$port" 2>/dev/null || semanage port -m -t ssh_port_t -p tcp "$port" 2>/dev/null && return 0
    fi
    _log_err "SELinux=${SELINUX_MODE}，未能放行端口 ${port}/tcp！"
    return 1
}

_sshd_has_dropin_include() {
    [ -f /etc/ssh/sshd_config ] && grep -Eq '^[[:space:]]*Include[[:space:]]+/etc/ssh/sshd_config\.d/\*\.conf' /etc/ssh/sshd_config 2>/dev/null
}

_write_ssh_socket_override() {
    local drop_dir="/etc/systemd/system/${SSH_SOCKET_UNIT}.d"
    local drop_file="${drop_dir}/override.conf"
    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 写入 ${drop_file}，ListenStream: $*"
        return 0
    fi
    _backup_file "$drop_file"
    mkdir -p "$drop_dir"
    {
        echo "[Socket]"
        echo "ListenStream="
        local p
        for p in "$@"; do
            echo "ListenStream=${p}"
        done
    } > "$drop_file"
    chmod 644 "$drop_file"
    if command -v systemd-analyze >/dev/null 2>&1; then
        systemd-analyze verify "$SSH_SOCKET_UNIT" >/dev/null 2>&1 || _log_warn "systemd-analyze verify ${SSH_SOCKET_UNIT} 存在提示，将在重载后校验实际监听。"
    fi
}

_comment_ssh_conflicts_global_only() {
    # 仅注释全局段（遇到 Match 块立即停止注释），绝不误伤 Match 条件规则
    local cfg="$1" skip_block="$2"
    local tmp="${cfg}.vh.$$"
    awk -v sb="$skip_block" -v f="$cfg" -v keep_pw="$KEEP_PASSWORD_AUTH" '
        sb==1 && /^# BEGIN VPS_HARDEN$/ {inb=1; print; next}
        sb==1 && /^# END VPS_HARDEN$/ {inb=0; print; next}
        /^[[:space:]]*Match[[:space:]]+/ {inm=1}
        !inb && !inm {
            if (keep_pw == 1 && /^[[:space:]]*(Port|PasswordAuthentication|PermitEmptyPasswords|MaxAuthTries)[[:space:]]+/) {
                print "# [vps_harden] " $0; next
            }
            if (keep_pw != 1 && /^[[:space:]]*(Port|PasswordAuthentication|KbdInteractiveAuthentication|ChallengeResponseAuthentication|PermitEmptyPasswords|MaxAuthTries)[[:space:]]+/) {
                print "# [vps_harden] " $0; next
            }
        }
        {print}
        END { if (inm) printf "[注意] %s 含 Match 条件块，已保留未动，请确认其中未覆盖认证或端口。\n", f > "/dev/stderr" }
    ' "$cfg" > "$tmp" || { rm -f "$tmp"; return 1; }
    if ! cmp -s "$cfg" "$tmp"; then
        _backup_file "$cfg"
        cat "$tmp" > "$cfg"
        _log_info "已注释 ${cfg} 全局段中的冲突 SSH 参数行（保留 Match 块不动）。"
    fi
    rm -f "$tmp"
}

_write_sshd_hardening() {
    local phase="$1"; shift
    local ports=("$@")
    local drop_dir="/etc/ssh/sshd_config.d"
    local drop_file="${drop_dir}/00-vps-harden.conf"
    local content="# Managed by vps_harden.sh (phase=${phase})\n" p
    for p in "${ports[@]}"; do
        content+="Port ${p}\n"
    done
    content+="PubkeyAuthentication yes\n"
    if [ "$phase" = "b" ]; then
        if [ "$KEEP_PASSWORD_AUTH" -eq 1 ]; then
            content+="PasswordAuthentication yes\n"
        else
            content+="PasswordAuthentication no\n"
            content+="KbdInteractiveAuthentication no\n"
            if [ "$OPENSSH_VER" != "0.0" ] && ! _version_ge "$OPENSSH_VER" "8.7"; then
                content+="ChallengeResponseAuthentication no\n"
            fi
        fi
        content+="PermitEmptyPasswords no\n"
        content+="MaxAuthTries 3\n"
    fi

    [ "$DRY_RUN" -eq 1 ] && { _log_info "[模拟] 写入 SSH 配置 (phase=${phase}, 端口: ${ports[*]}, 保留密码=${KEEP_PASSWORD_AUTH})"; return 0; }

    if _sshd_has_dropin_include; then
        mkdir -p "$drop_dir"
        _backup_file "$drop_file"
        printf '%b' "$content" > "$drop_file"
        chmod 644 "$drop_file"
    else
        local main_cfg="/etc/ssh/sshd_config" tmp="${main_cfg}.tmp.$$"
        _backup_file "$main_cfg"
        awk '/^# BEGIN VPS_HARDEN$/{s=1;next} /^# END VPS_HARDEN$/{s=0;next} !s{print}' "$main_cfg" > "$tmp"
        { echo "# BEGIN VPS_HARDEN"; printf '%b' "$content"; echo "# END VPS_HARDEN"; cat "$tmp"; } > "${tmp}.2"
        chmod 600 "${tmp}.2" 2>/dev/null || true
        mv -f "${tmp}.2" "$main_cfg"
        rm -f "$tmp"
    fi

    if [ "$phase" = "b" ]; then
        local cfg
        for cfg in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
            [ -f "$cfg" ] || continue
            [ "$cfg" = "$drop_file" ] && continue
            if _sshd_has_dropin_include; then
                _comment_ssh_conflicts_global_only "$cfg" 0 || return 1
            else
                _comment_ssh_conflicts_global_only "$cfg" 1 || return 1
            fi
        done

        local target_port="${ports[0]}" eff eff_ports eff_pw eff_kbd eff_pub eff_empty eff_tries
        eff=$(sshd -T 2>/dev/null) || return 1
        eff_ports=$(printf '%s\n' "$eff" | awk '$1=="port"{print $2}' | sort -nu | _csv_join)
        eff_pw=$(printf '%s\n' "$eff" | awk '$1=="passwordauthentication"{print $2; exit}')
        eff_kbd=$(printf '%s\n' "$eff" | awk '$1=="kbdinteractiveauthentication"{print $2; exit}')
        eff_pub=$(printf '%s\n' "$eff" | awk '$1=="pubkeyauthentication"{print $2; exit}')
        eff_empty=$(printf '%s\n' "$eff" | awk '$1=="permitemptypasswords"{print $2; exit}')
        eff_tries=$(printf '%s\n' "$eff" | awk '$1=="maxauthtries"{print $2; exit}')

        local expect_pw="no"
        [ "$KEEP_PASSWORD_AUTH" -eq 1 ] && expect_pw="yes"
        # 兼容极老 OpenSSH 无 kbdinteractiveauthentication 键的情况（仅禁密码模式下强制检查）
        if [ "$KEEP_PASSWORD_AUTH" -ne 1 ] && [ -n "$eff_kbd" ] && [ "$eff_kbd" != "no" ]; then
            _log_err "sshd -T 显示 KbdInteractiveAuthentication=${eff_kbd}（未关闭）！"
            return 1
        fi
        if [ "$eff_pw" != "$expect_pw" ] || [ "$eff_empty" != "no" ] || [ "$eff_pub" != "yes" ] || [ "$eff_tries" != "3" ]; then
            _log_err "sshd -T 生效值未达预期：pw=${eff_pw}(期望 ${expect_pw}) kbd=${eff_kbd:-?} pub=${eff_pub} empty=${eff_empty} tries=${eff_tries}"
            return 1
        fi
        if [ "$SSH_SOCKET_ACTIVE" -eq 0 ] && [ "$eff_ports" != "$target_port" ]; then
            _log_err "sshd -T 端口列表异常：期望 ${target_port}，实际 ${eff_ports}（若含 Match 块请手动复核）"
            return 1
        fi
        _log_ok "sshd -T 校验通过：port=${eff_ports} pw=${eff_pw} kbd=${eff_kbd:-无} pub=${eff_pub} empty=${eff_empty} tries=${eff_tries}"
    fi
}

_step6_ssh_harden_phase_a() {
    local pw_label="禁用密码（仅密钥）"
    [ "$KEEP_PASSWORD_AUTH" -eq 1 ] && pw_label="保留密码登录"
    _log_section "6. 修改高位 SSH 端口（${pw_label}，两阶段防锁死）"
    [ "$SKIP_SSH_HARDEN" -eq 1 ] && { _report_record "6. 高位 SSH 端口" "端口 ${CURRENT_SSH_PORTS}" "已跳过" "用户指定跳过"; return 0; }
    [ "$SSH_GATE_PASSED" -ne 1 ] && { _report_record "6. 高位 SSH 端口" "端口 ${CURRENT_SSH_PORTS}" "未修改（防锁死）" "等待确认登录方式"; return 0; }

    # 收集并保留原有全部监听端口 + 当前会话端口
    local old_ports=() p sess_port
    for p in $(printf '%s' "$CURRENT_SSH_PORTS" | tr ',' ' '); do
        _is_valid_port "$p" && old_ports+=("$p")
    done
    sess_port=$(_get_current_session_port)
    if [ -n "$sess_port" ]; then
        local seen=0
        for p in "${old_ports[@]}"; do [ "$p" = "$sess_port" ] && seen=1; done
        [ "$seen" -eq 0 ] && old_ports+=("$sess_port")
    fi
    [ "${#old_ports[@]}" -eq 0 ] && old_ports=("22")
    OLD_SSH_PORTS_SAVED=$(printf '%s\n' "${old_ports[@]}" | sort -nu | _csv_join)

    local new_port="$REQUESTED_SSH_PORT"
    if [ -z "$new_port" ]; then
        new_port=$(_rand_free_high_port) || _abort_with_rollback "无法在 20000-60000 内挑选空闲端口"
        if [ "$NON_INTERACTIVE" -eq 0 ] && [ "$DRY_RUN" -eq 0 ]; then
            new_port=$(_prompt_line "已随机挑选空闲高位 SSH 端口（回车采用，或输入自定义）" "$new_port")
        fi
    fi
    if ! _is_valid_port "$new_port" || [ "$new_port" -lt 1024 ]; then
        _abort_with_rollback "SSH 端口不合法: ${new_port}（建议 20000-60000）"
    fi
    local already_ssh=0
    for p in "${old_ports[@]}"; do [ "$p" = "$new_port" ] && already_ssh=1; done
    if [ "$already_ssh" -eq 0 ] && _port_in_use "$new_port" tcp; then
        _abort_with_rollback "目标 SSH 端口 ${new_port} 已被其他进程占用"
    fi

    ACTIVE_NEW_SSH_PORT="$new_port"
    SSH_BACKUP_DIR="$VH_BACKUP_DIR"
    SSH_PHASE="a"

    local phase_a_ports=("${old_ports[@]}")
    [ "$already_ssh" -eq 0 ] && phase_a_ports+=("$new_port")

    _log_info "规划：原端口 [${OLD_SSH_PORTS_SAVED}] → 新端口 ${new_port}（认证模式: ${pw_label}；Phase A 保留原端口过渡，实测通过后再禁用旧端口）"
    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] Phase A 监听: ${phase_a_ports[*]}；Phase B 收口为仅 ${new_port}（${pw_label}）"
        _report_record "6. 高位 SSH 端口" "端口 ${OLD_SSH_PORTS_SAVED}" "模拟目标 ${new_port}（${pw_label}）" "模拟模式"
        return 0
    fi

    # 改前完整备份并立即落盘状态，确保任一环节中断均可回滚
    _backup_file /etc/ssh/sshd_config
    _backup_dir /etc/ssh/sshd_config.d
    _backup_dir "/etc/systemd/system/${SSH_SOCKET_UNIT}.d"
    _snapshot_firewall
    _write_state

    _selinux_allow_ssh_port "$new_port" || _abort_with_rollback "SELinux 放行 ${new_port}/tcp 失败"
    if [ "$FW_TYPE" != "none" ]; then
        _fw_open_port "$new_port" tcp || _abort_with_rollback "防火墙先行放行新端口 ${new_port}/tcp 失败"
        _fw_reload_active || _abort_with_rollback "防火墙重载失败"
    fi

    if [ "$SSH_SOCKET_ENABLED" -eq 1 ] || [ "$SSH_SOCKET_ACTIVE" -eq 1 ]; then
        if [ "$DISABLE_SSH_SOCKET" -eq 1 ]; then
            _log_info "切换 ${SSH_SOCKET_UNIT} 至 ${SSH_SVC_NAME}.service..."
            SSH_SOCKET_DISABLED_BY_US=1
            _write_rollback_meta
            systemctl disable --now "$SSH_SOCKET_UNIT" >/dev/null 2>&1 || true
            systemctl enable --now "${SSH_SVC_NAME}.service" >/dev/null 2>&1 || _abort_with_rollback "启动 ${SSH_SVC_NAME}.service 失败"
            SSH_SOCKET_ENABLED=0
            SSH_SOCKET_ACTIVE=0
        else
            _write_ssh_socket_override "${phase_a_ports[@]}"
        fi
    fi

    _write_sshd_hardening "a" "${phase_a_ports[@]}" || _abort_with_rollback "写入 SSH Phase A 配置失败"
    local test_out
    test_out=$(_sshd_test) || { _log_err "sshd -t 失败：${test_out}"; _abort_with_rollback "SSH 语法校验失败"; }
    _ssh_reload_or_restart reload || _abort_with_rollback "SSH 服务重载失败"
    sleep 1
    _port_in_use "$new_port" tcp || _abort_with_rollback "重载后未检测到新端口 ${new_port} 处于 LISTEN 状态"

    _log_ok "高位新端口 ${new_port} 已监听！当前为双端口过渡（${OLD_SSH_PORTS_SAVED} + ${new_port}），旧端口（含 22）暂未禁用。"
    echo ""
    echo "================================================================"
    echo "【防锁死关键一步】保持当前 SSH 窗口不要关！另开本地终端实测："
    if [ "$KEEP_PASSWORD_AUTH" -eq 1 ]; then
        echo "  ssh -p ${new_port} ${TARGET_SSH_USER}@<你的VPS_IP>   （输入密码实测登录成功）"
    else
        echo "  ssh -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o BatchMode=yes -p ${new_port} ${TARGET_SSH_USER}@<你的VPS_IP> 'echo NEW_PORT_OK'"
    fi
    echo "================================================================"
    echo ""

    if [ "$NON_INTERACTIVE" -eq 1 ]; then
        _log_warn "非交互模式已安全停驻 Phase A（暂未禁用 ${OLD_SSH_PORTS_SAVED}）；实测新端口成功后运行：${VH_SHORTCUT_NAME} disable-22$( [ "$KEEP_PASSWORD_AUTH" -eq 1 ] && echo ' --keep-password' )"
        _report_record "6. 高位 SSH 端口" "端口 ${OLD_SSH_PORTS_SAVED}" "Phase A：${OLD_SSH_PORTS_SAVED},${new_port}（${pw_label}）" "验证后运行 ${VH_SHORTCUT_NAME} disable-22"
        return 0
    fi
    local q_action="【禁用旧端口 ${OLD_SSH_PORTS_SAVED} + 关闭密码登录】"
    [ "$KEEP_PASSWORD_AUTH" -eq 1 ] && q_action="【禁用旧端口 ${OLD_SSH_PORTS_SAVED}（保留密码登录）】"
    if _prompt_yn "新端口 ${new_port} 已在另一终端登录成功了吗？输入 y 立即${q_action}（回车暂缓）" "n"; then
        _step6_ssh_harden_phase_b
        _update_fail2ban_sshd_port "$ACTIVE_NEW_SSH_PORT"
    else
        _log_warn "已暂留双端口（${OLD_SSH_PORTS_SAVED} + ${new_port}），暂未禁用旧端口。"
        _log_info "测通新端口后，随时运行：${VH_SHORTCUT_NAME} disable-22$( [ "$KEEP_PASSWORD_AUTH" -eq 1 ] && echo ' --keep-password' )  （或在主菜单选 [6] → [3]）即可禁用 22 端口！"
        _report_record "6. 高位 SSH 端口" "端口 ${OLD_SSH_PORTS_SAVED}" "Phase A：${OLD_SSH_PORTS_SAVED},${new_port}（待禁用旧端口）" "待执行 ${VH_SHORTCUT_NAME} disable-22"
    fi
}

_step6_ssh_harden_phase_b() {
    local new_port="${ACTIVE_NEW_SSH_PORT:-}"
    local old_csv="${OLD_SSH_PORTS_SAVED:-22}"
    [ -z "$new_port" ] && _abort_with_rollback "缺少目标新 SSH 端口记录"

    local pw_label="禁密码"
    [ "$KEEP_PASSWORD_AUTH" -eq 1 ] && pw_label="保留密码登录"
    _log_section "6B. 禁用旧 SSH 端口（${old_csv}），仅保留 ${new_port}（${pw_label}）"
    if [ "$SSH_SOCKET_ENABLED" -eq 1 ] || [ "$SSH_SOCKET_ACTIVE" -eq 1 ]; then
        _write_ssh_socket_override "$new_port"
    fi
    _write_sshd_hardening "b" "$new_port" || _abort_with_rollback "写入 Phase B 配置失败"
    local test_out
    test_out=$(_sshd_test) || { _log_err "sshd -t 失败：${test_out}"; _abort_with_rollback "Phase B 语法校验失败"; }
    _ssh_reload_or_restart restart || _abort_with_rollback "Phase B 重启 SSH 失败"
    sleep 1
    _port_in_use "$new_port" tcp || _abort_with_rollback "Phase B 重启后未监听新端口 ${new_port}"

    local op still_open=""
    for op in $(printf '%s' "$old_csv" | tr ',' ' '); do
        [ "$op" = "$new_port" ] && continue
        if _port_in_use "$op" tcp; then
            still_open="${still_open:+$still_open,}$op"
            _log_warn "旧端口 ${op} 仍有进程监听，暂不移除对应防火墙规则（占用详情如下）："
            command -v ss >/dev/null 2>&1 && ss -lntp 2>/dev/null | grep -E "(:|\])${op}[[:space:]]" | sed 's/^/  /' || true
        else
            _fw_close_port "$op" tcp
            _log_ok "已禁用旧端口 ${op} 并清理对应防火墙放行规则。"
        fi
    done

    SSH_PHASE="b"
    CURRENT_SSH_PORTS="$new_port"
    _write_state
    local verify_txt="新端口 ${new_port} 监听正常；旧端口已禁用"
    [ -n "$still_open" ] && verify_txt="新端口正常；注意旧端口仍监听: ${still_open}"
    [ "$KEEP_PASSWORD_AUTH" -eq 1 ] && _log_warn "提示：已保留密码登录，请确保使用强密码并启用 Fail2ban（菜单 [7]）防爆破！"
    _report_record "6. 高位 SSH 端口" "端口 ${old_csv}" "仅端口 ${new_port} / ${pw_label} / MaxAuthTries 3" "$verify_txt"
}

_disable_22_and_finalize_ssh() {
    # 兼容两种情况：
    # 1) SSH_PHASE == "a"（脚本开启双端口过渡态）→ 直接用已记录状态收口禁用旧端口；
    # 2) 非 "a" 状态但当前同时监听 22 与高位端口（手工改端口/状态丢失）→ 校验公钥与新端口监听后直接禁用 22。
    _detect_ssh_env
    local rec_phase="" rec_bk="" rec_old="" rec_new="" rec_user="" rec_keep_pw=""
    if [ -f "$VH_STATE_FILE" ]; then
        rec_phase=$(awk -F= '$1=="SSH_PHASE"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
        rec_bk=$(awk -F= '$1=="SSH_BACKUP_DIR"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
        rec_old=$(awk -F= '$1=="OLD_SSH_PORTS_SAVED"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
        rec_new=$(awk -F= '$1=="ACTIVE_NEW_SSH_PORT"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
        rec_user=$(awk -F= '$1=="TARGET_SSH_USER"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
        rec_keep_pw=$(awk -F= '$1=="KEEP_PASSWORD_AUTH"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
    fi
    if [ "$KEEP_PASSWORD_EXPLICIT" -eq 0 ] && [ "$rec_keep_pw" = "1" ]; then
        KEEP_PASSWORD_AUTH=1
    fi

    if [ "$rec_phase" = "a" ] && [ -n "$rec_new" ]; then
        OLD_SSH_PORTS_SAVED="$rec_old"
        ACTIVE_NEW_SSH_PORT="$rec_new"
        [ -n "$rec_user" ] && TARGET_SSH_USER="$rec_user"
        SSH_PHASE="$rec_phase"
        SSH_BACKUP_DIR="$rec_bk"
        if [ "$DRY_RUN" -eq 1 ]; then
            _log_info "[模拟] 检测到 Phase A 状态，将禁用旧端口 [${OLD_SSH_PORTS_SAVED}]，仅保留 ${ACTIVE_NEW_SSH_PORT}（KEEP_PASSWORD_AUTH=${KEEP_PASSWORD_AUTH}）"
            return 0
        fi
        if [ "$KEEP_PASSWORD_AUTH" -ne 1 ]; then
            local s1_home s1_ak s1_cnt=0
            s1_home=$(_get_user_home "$TARGET_SSH_USER")
            s1_ak="${s1_home}/.ssh/authorized_keys"
            [ -f "$s1_ak" ] && s1_cnt=$(awk '/^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:space:]]+/{c++} END{print c+0}' "$s1_ak" 2>/dev/null)
            if [ "${s1_cnt:-0}" -le 0 ]; then
                _log_err "安全拦截：用户 ${TARGET_SSH_USER} 的 ${s1_ak} 中已无有效公钥，拒绝禁密码！若需保留密码仅禁用 22，请加 --keep-password。"
                return 1
            fi
        fi
        if [ -z "$SSH_BACKUP_DIR" ] || [ ! -d "$SSH_BACKUP_DIR" ]; then
            _init_backup
            _backup_file /etc/ssh/sshd_config
            _backup_dir /etc/ssh/sshd_config.d
            _backup_dir "/etc/systemd/system/${SSH_SOCKET_UNIT}.d"
            _snapshot_firewall
            SSH_BACKUP_DIR="$VH_BACKUP_DIR"
            _write_state
        else
            VH_BACKUP_DIR="$SSH_BACKUP_DIR"
            VH_CREATED_LIST="${VH_BACKUP_DIR}/created_files.list"
            VH_BACKED_LIST="${VH_BACKUP_DIR}/backed_files.list"
            touch "$VH_CREATED_LIST" "$VH_BACKED_LIST" 2>/dev/null || true
            chmod 600 "$VH_CREATED_LIST" "$VH_BACKED_LIST" 2>/dev/null || true
        fi
        _step6_ssh_harden_phase_b
        _update_fail2ban_sshd_port "$ACTIVE_NEW_SSH_PORT"
        return 0
    fi

    # 场景 2：未经过脚本 Phase A，检查是否同时监听了高位 SSH 端口与 22
    local high_ports=() p
    for p in $(printf '%s' "$CURRENT_SSH_PORTS" | tr ',' ' '); do
        _is_valid_port "$p" && [ "$p" != "22" ] && high_ports+=("$p")
    done
    if [ "${#high_ports[@]}" -eq 0 ]; then
        _log_warn "当前只检测到 SSH 22 端口在监听，未检测到已启用的高位 SSH 端口！"
        _log_info "安全拦截：禁止在没有高位端口时直接禁用 22。请先执行菜单 [6] → [2] 开启高位端口并实测免密通过后再禁用 22。"
        return 1
    fi

    local keep_port="${REQUESTED_SSH_PORT:-${high_ports[0]}}"
    if [ "$NON_INTERACTIVE" -eq 0 ] && [ "${#high_ports[@]}" -gt 1 ]; then
        keep_port=$(_prompt_line "检测到多个非 22 SSH 端口 (${high_ports[*]})，请输入要保留的新端口" "$keep_port")
    elif [ "$NON_INTERACTIVE" -eq 1 ] && [ -z "$REQUESTED_SSH_PORT" ] && [ "${#high_ports[@]}" -gt 1 ]; then
        _log_err "非交互模式下检测到多个非 22 端口 (${high_ports[*]})，请用 --ssh-port 指定要保留的端口。"
        return 1
    fi
    if ! _is_valid_port "$keep_port" || [ "$keep_port" = "22" ]; then
        _log_err "无效的保留端口: ${keep_port}"
        return 1
    fi
    local in_ssh=0 hp
    for hp in "${high_ports[@]}"; do [ "$hp" = "$keep_port" ] && in_ssh=1; done
    if [ "$in_ssh" -ne 1 ]; then
        _log_err "安全拦截：目标保留端口 ${keep_port} 不在当前 SSH 配置监听端口 (${high_ports[*]}) 内，禁止禁用 22！"
        return 1
    fi
    if ! _port_in_use "$keep_port" tcp; then
        _log_err "安全拦截：目标保留端口 ${keep_port}/tcp 当前未处于 LISTEN 状态，禁止禁用 22！"
        return 1
    fi

    # 交互模式下如未显式指定，让用户选是否保留密码登录
    if [ "$KEEP_PASSWORD_EXPLICIT" -eq 0 ] && [ "$NON_INTERACTIVE" -eq 0 ] && [ "$DRY_RUN" -eq 0 ]; then
        local pw_pick
        pw_pick=$(_prompt_line "禁用 22 时请选择认证方式：1=保留密码登录（无需公钥），2=禁用密码登录（仅密钥）" "1")
        [ "$pw_pick" = "1" ] && KEEP_PASSWORD_AUTH=1 || KEEP_PASSWORD_AUTH=0
    fi

    # 仅禁密码模式强制要求至少 1 条合法公钥
    if [ "$KEEP_PASSWORD_AUTH" -ne 1 ]; then
        local home ak key_cnt=0
        home=$(_get_user_home "$TARGET_SSH_USER")
        ak="${home}/.ssh/authorized_keys"
        [ -f "$ak" ] && key_cnt=$(awk '/^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:space:]]+/{c++} END{print c+0}' "$ak" 2>/dev/null)
        if [ "${key_cnt:-0}" -le 0 ]; then
            _log_err "安全拦截：用户 ${TARGET_SSH_USER} 的 ${ak} 中没有有效公钥，禁止禁密码！如需保留密码仅禁用 22，请加 --keep-password。"
            return 1
        fi
    fi

    local desc="禁用 22 端口 + 关闭密码登录"
    [ "$KEEP_PASSWORD_AUTH" -eq 1 ] && desc="禁用 22 端口（保留密码登录）"
    echo "即将执行：【${desc}】，仅保留 SSH 端口 ${keep_port}！"
    echo "请确认你已在另一终端实测登录成功："
    if [ "$KEEP_PASSWORD_AUTH" -eq 1 ]; then
        echo "  ssh -p ${keep_port} ${TARGET_SSH_USER}@<你的VPS_IP>"
    else
        echo "  ssh -o PasswordAuthentication=no -o BatchMode=yes -p ${keep_port} ${TARGET_SSH_USER}@<你的VPS_IP> 'echo OK'"
    fi
    if [ "$NON_INTERACTIVE" -eq 1 ]; then
        if [ "$KEEP_PASSWORD_AUTH" -ne 1 ] && [ "$PUBKEY_VERIFIED" -ne 1 ]; then
            _log_err "非交互模式禁密码执行 disable-22 须显式传入 --pubkey-verified。"
            return 1
        fi
    elif [ "$DRY_RUN" -eq 0 ] && ! _prompt_yn "确认立即执行【${desc}】（仅保留 ${keep_port}）吗？" "n"; then
        _log_info "已取消，未做修改。"
        return 0
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 备份 SSH 与防火墙后，收口至仅保留 ${keep_port}（${desc}）"
        return 0
    fi

    _init_backup
    _backup_file /etc/ssh/sshd_config
    _backup_dir /etc/ssh/sshd_config.d
    _backup_dir "/etc/systemd/system/${SSH_SOCKET_UNIT}.d"
    _snapshot_firewall
    OLD_SSH_PORTS_SAVED="$CURRENT_SSH_PORTS"
    ACTIVE_NEW_SSH_PORT="$keep_port"
    SSH_BACKUP_DIR="$VH_BACKUP_DIR"
    SSH_PHASE="a"
    _write_state
    _selinux_allow_ssh_port "$keep_port" || _abort_with_rollback "SELinux 放行 ${keep_port}/tcp 失败"
    if [ "$FW_TYPE" != "none" ]; then
        _fw_open_port "$keep_port" tcp || _abort_with_rollback "防火墙放行 ${keep_port}/tcp 失败"
        _fw_reload_active || _abort_with_rollback "防火墙重载失败"
    fi
    _step6_ssh_harden_phase_b
    _update_fail2ban_sshd_port "$ACTIVE_NEW_SSH_PORT"
}

_menu_toggle_ssh_password() {
    local cur_pw="未知"
    command -v sshd >/dev/null 2>&1 && cur_pw=$(sshd -T 2>/dev/null | awk '$1=="passwordauthentication"{print $2; exit}')
    echo "当前 SSH PasswordAuthentication = ${cur_pw:-未知}"
    local act
    act=$(_prompt_line "请选择：1=开启密码登录，2=关闭密码登录（仅密钥），0=取消" "0")
    case "$act" in
        1)
            if [ "$DRY_RUN" -eq 0 ] && ! _prompt_yn "确认开启 SSH 密码登录？（建议配合高位端口 + Fail2ban + 强密码）" "y"; then
                _log_info "已取消。"; return 0
            fi
            KEEP_PASSWORD_AUTH=1
            KEEP_PASSWORD_EXPLICIT=1
            [ "$DRY_RUN" -eq 0 ] && _init_backup
            _write_sshd_password_only "yes"
            ;;
        2)
            local home ak key_cnt=0
            home=$(_get_user_home "$TARGET_SSH_USER")
            ak="${home}/.ssh/authorized_keys"
            [ -f "$ak" ] && key_cnt=$(awk '/^(ssh-ed25519|ssh-rsa|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:space:]]+/{c++} END{print c+0}' "$ak" 2>/dev/null)
            if [ "${key_cnt:-0}" -le 0 ]; then
                _log_err "安全拦截：用户 ${TARGET_SSH_USER} 的 ${ak} 中没有有效公钥，禁止关闭密码登录！"
                return 1
            fi
            echo "关闭密码前请确认本地已实测免密登录成功："
            echo "  ssh -o PasswordAuthentication=no -o BatchMode=yes -p ${CURRENT_SSH_PORTS%%,*} ${TARGET_SSH_USER}@<你的VPS_IP> 'echo OK'"
            if [ "$DRY_RUN" -eq 0 ] && ! _prompt_yn "确认立即关闭 SSH 密码登录（仅允许密钥）吗？" "n"; then
                _log_info "已取消。"; return 0
            fi
            KEEP_PASSWORD_AUTH=0
            KEEP_PASSWORD_EXPLICIT=1
            [ "$DRY_RUN" -eq 0 ] && _init_backup
            _write_sshd_password_only "no"
            ;;
        *) _log_info "已取消。"; return 0 ;;
    esac
}

_state_update_keep_password() {
    local val="$1"
    [ "$DRY_RUN" -eq 1 ] && return 0
    if [ ! -f "$VH_STATE_FILE" ]; then
        _write_state
        return 0
    fi
    local tmp="${VH_STATE_FILE}.kp.$$"
    awk -v v="$val" '
        /^KEEP_PASSWORD_AUTH=/ { print "KEEP_PASSWORD_AUTH='\''" v "'\''"; d=1; next }
        { print }
        END { if (!d) print "KEEP_PASSWORD_AUTH='\''" v "'\''" }
    ' "$VH_STATE_FILE" > "$tmp" && chmod 600 "$tmp" 2>/dev/null && mv -f "$tmp" "$VH_STATE_FILE" || rm -f "$tmp"
}

_write_sshd_password_only() {
    local val="$1"
    [ "$DRY_RUN" -eq 1 ] && { _log_info "[模拟] 将 SSH PasswordAuthentication 设为 ${val}"; return 0; }
    local need_chal=0
    [ "$val" = "no" ] && [ "$OPENSSH_VER" != "0.0" ] && ! _version_ge "$OPENSSH_VER" "8.7" && need_chal=1
    local drop_dir="/etc/ssh/sshd_config.d" drop_file="${drop_dir}/00-vps-harden.conf"
    if _sshd_has_dropin_include; then
        mkdir -p "$drop_dir"
        _backup_file "$drop_file"
        if [ -f "$drop_file" ]; then
            local t="${drop_file}.vh.$$"
            awk -v v="$val" -v ch="$need_chal" '
                /^[[:space:]]*PasswordAuthentication[[:space:]]+/ { next }
                /^[[:space:]]*(KbdInteractiveAuthentication|ChallengeResponseAuthentication)[[:space:]]+/ { next }
                { print }
                END {
                    print "PasswordAuthentication " v
                    if (v == "no") {
                        print "KbdInteractiveAuthentication no"
                        if (ch == 1) print "ChallengeResponseAuthentication no"
                    }
                }
            ' "$drop_file" > "$t" || { rm -f "$t"; _abort_with_rollback "更新 ${drop_file} 失败"; }
            cat "$t" > "$drop_file" && rm -f "$t"
        else
            {
                echo "# Managed by vps_harden.sh"
                echo "PubkeyAuthentication yes"
                echo "PasswordAuthentication ${val}"
                if [ "$val" = "no" ]; then
                    echo "KbdInteractiveAuthentication no"
                    [ "$need_chal" -eq 1 ] && echo "ChallengeResponseAuthentication no"
                fi
                echo "PermitEmptyPasswords no"
            } > "$drop_file"
        fi
        chmod 644 "$drop_file"
        local cfg
        for cfg in /etc/ssh/sshd_config /etc/ssh/sshd_config.d/*.conf; do
            [ -f "$cfg" ] && [ "$cfg" != "$drop_file" ] || continue
            _comment_ssh_conflicts_pw_only "$cfg" "$val" || _abort_with_rollback "清理 ${cfg} 冲突项失败"
        done
    else
        local main_cfg="/etc/ssh/sshd_config"
        _backup_file "$main_cfg"
        local t="${main_cfg}.vh.$$"
        if grep -q '^# BEGIN VPS_HARDEN$' "$main_cfg" 2>/dev/null; then
            # 块内原地更新，不破坏 # BEGIN VPS_HARDEN 管理块且避免重复堆积注释行
            awk -v v="$val" -v ch="$need_chal" '
                /^# BEGIN VPS_HARDEN$/ { inb=1; print; next }
                /^# END VPS_HARDEN$/ {
                    print "PasswordAuthentication " v
                    if (v == "no") {
                        print "KbdInteractiveAuthentication no"
                        if (ch == 1) print "ChallengeResponseAuthentication no"
                    }
                    inb=0; print; next
                }
                inb && /^[[:space:]]*(PasswordAuthentication|KbdInteractiveAuthentication|ChallengeResponseAuthentication)[[:space:]]+/ { next }
                { print }
            ' "$main_cfg" > "$t" || { rm -f "$t"; _abort_with_rollback "更新 ${main_cfg} 受控块失败"; }
            cat "$t" > "$main_cfg" && rm -f "$t"
            _comment_ssh_conflicts_pw_only "$main_cfg" "$val" 1 || _abort_with_rollback "清理 ${main_cfg} 冲突项失败"
        else
            _comment_ssh_conflicts_pw_only "$main_cfg" "$val" 0 || _abort_with_rollback "清理 ${main_cfg} 冲突项失败"
            {
                echo "# BEGIN VPS_HARDEN"
                echo "PasswordAuthentication ${val}"
                if [ "$val" = "no" ]; then
                    echo "KbdInteractiveAuthentication no"
                    [ "$need_chal" -eq 1 ] && echo "ChallengeResponseAuthentication no"
                fi
                echo "# END VPS_HARDEN"
                cat "$main_cfg"
            } > "$t" && chmod 600 "$t" 2>/dev/null && mv -f "$t" "$main_cfg" || { rm -f "$t"; _abort_with_rollback "写入 ${main_cfg} 受控块失败"; }
        fi
    fi
    local test_out eff eff_pw eff_kbd
    test_out=$(_sshd_test) || { _log_err "sshd -t 失败：${test_out}"; _abort_with_rollback "修改密码认证语法校验失败"; }
    eff=$(sshd -T 2>/dev/null) || _abort_with_rollback "sshd -T 校验失败"
    eff_pw=$(printf '%s\n' "$eff" | awk '$1=="passwordauthentication"{print $2; exit}')
    eff_kbd=$(printf '%s\n' "$eff" | awk '$1=="kbdinteractiveauthentication"{print $2; exit}')
    [ "$eff_pw" = "$val" ] || _abort_with_rollback "sshd -T 实际 PasswordAuthentication=${eff_pw}，期望 ${val}"
    if [ "$val" = "no" ] && [ -n "$eff_kbd" ] && [ "$eff_kbd" != "no" ]; then
        _abort_with_rollback "sshd -T 实际 KbdInteractiveAuthentication=${eff_kbd}（未关闭）"
    fi
    _ssh_reload_or_restart reload || _abort_with_rollback "SSH 重载失败"
    # 仅局部更新 state.env 中的 KEEP_PASSWORD_AUTH，避免覆盖清空 Phase A/B 状态
    _state_update_keep_password "$KEEP_PASSWORD_AUTH"
    _log_ok "已将 SSH PasswordAuthentication 更新为 ${val} 并生效！"
}

_comment_ssh_conflicts_pw_only() {
    local cfg="$1" val="$2" skip_block="${3:-0}" tmp="${cfg}.pw.$$"
    awk -v v="$val" -v sb="$skip_block" '
        sb==1 && /^# BEGIN VPS_HARDEN$/ {inb=1; print; next}
        sb==1 && /^# END VPS_HARDEN$/ {inb=0; print; next}
        /^[[:space:]]*Match[[:space:]]+/ {inm=1}
        !inb && !inm && /^[[:space:]]*PasswordAuthentication[[:space:]]+/ { print "# [vps_harden] " $0; next }
        !inb && !inm && /^[[:space:]]*(KbdInteractiveAuthentication|ChallengeResponseAuthentication)[[:space:]]+/ {
            if (v=="no" || $2=="no") { print "# [vps_harden] " $0; next }
        }
        { print }
    ' "$cfg" > "$tmp" || { rm -f "$tmp"; return 1; }
    if ! cmp -s "$cfg" "$tmp"; then _backup_file "$cfg" && cat "$tmp" > "$cfg" || { rm -f "$tmp"; return 1; }; fi
    rm -f "$tmp"
}

# ==============================================================================
# 第 7 项：防火墙自适应配置（零吞错、不覆盖原有 nftables 表、支持 IPv6）
# ==============================================================================

_parse_allow_ports() {
    printf '%s' "$1" | tr ',; ' '\n\n\n' | awk 'NF>0'
}

_is_loopback_addr() {
    local a="$1"
    a="${a#\[}"; a="${a%\]}"; a="${a%%%*}"; a="${a,,}"
    case "$a" in
        127.*|::ffff:127.*|::1|0:0:0:0:0:0:0:1|localhost) return 0 ;;
        *) return 1 ;;
    esac
}

_hex_to_is_loopback() {
    local hx="${1^^}"
    case "$hx" in
        *7F)
            [ "${#hx}" -eq 8 ] && return 0 ;;
        00000000000000000000000001000000) return 0 ;;
        0000000000000000FFFF0000*7F) return 0 ;;
    esac
    return 1
}

_discover_public_listening_ports() {
    # 输入: 需排除的 SSH 端口（逗号或空格分隔，仅排除 TCP）
    # 输出每行: PORT_SPEC<TAB>PROTO<TAB>SOURCE（PORT_SPEC 统一用连字符表示范围，如 20000-50000）
    local excl_csv="${1:-}" raw=""
    local excl_space=" $(printf '%s' "$excl_csv" | tr ',' ' ') "

    if command -v ss >/dev/null 2>&1; then
        local rt ru
        rt=$( (ss -lntp 2>/dev/null || ss -lnt 2>/dev/null) | awk '
            NR>1 && NF>=4 {
                proc="-"
                if (match($0, /\(\("[^"]+"/)) proc=substr($0, RSTART+3, RLENGTH-4)
                print "tcp\t"$4"\t"proc
            }
        ' || true)
        ru=$( (ss -lnup 2>/dev/null || ss -lnu 2>/dev/null) | awk '
            NR>1 && NF>=4 {
                proc="-"
                if (match($0, /\(\("[^"]+"/)) proc=substr($0, RSTART+3, RLENGTH-4)
                print "udp\t"$4"\t"proc
            }
        ' || true)
        raw="${rt}"$'\n'"${ru}"
    elif command -v netstat >/dev/null 2>&1; then
        raw=$( (netstat -tulpn 2>/dev/null || netstat -tuln 2>/dev/null) | awk '
            $1 ~ /^(tcp|udp)/ {
                proto = substr($1, 1, 3)
                proc = ($7 != "" && $7 != "-") ? $7 : "-"
                sub(/^[0-9]+\//, "", proc)
                print proto "\t" $4 "\t" proc
            }
        ' || true)
    else
        # 极端精简环境回退读 /proc/net
        local pf pr
        for pr in tcp udp; do
            for pf in "/proc/net/${pr}" "/proc/net/${pr}6"; do
                [ -r "$pf" ] || continue
                local chunk
                chunk=$(awk -v p="$pr" 'NR>1 && (p=="udp" || $4=="0A"){
                    split($2, a, ":"); print p "\tHEX:" a[1] ":" a[2] "\tproc"
                }' "$pf" 2>/dev/null || true)
                raw="${raw}"$'\n'"${chunk}"
            done
        done
    fi

    local out="" proto addr proc port ip_part
    while IFS=$'\t' read -r proto addr proc || [ -n "$addr" ]; do
        [ -n "$addr" ] || continue
        case "$proto" in tcp|udp) ;; *) continue ;; esac
        if [[ "$addr" == HEX:* ]]; then
            local rest="${addr#HEX:}" hx_ip="${rest%%:*}" hx_p="${rest##*:}"
            _hex_to_is_loopback "$hx_ip" && continue
            port=$(( 16#${hx_p} ))
        else
            port="${addr##*:}"
            ip_part="${addr%:*}"
            _is_loopback_addr "$ip_part" && continue
        fi
        _is_valid_port "$port" || continue
        if [ "$proto" = "tcp" ]; then
            case "$excl_space" in *" ${port} "*) continue ;; esac
        fi
        [ -z "$proc" ] && proc="service"
        out="${out}${port}"$'\t'"${proto}"$'\t'"${proc}"$'\n'
    done <<< "$raw"

    # 扫描八合一 / Hysteria2 常用的 iptables/ip6tables NAT PREROUTING 重定向端口或端口段
    local ipt rules line rproto rport
    for ipt in iptables ip6tables; do
        command -v "$ipt" >/dev/null 2>&1 || continue
        rules=$("$ipt" -t nat -S PREROUTING 2>/dev/null || true)
        while IFS= read -r line || [ -n "$line" ]; do
            case "$line" in
                *"-j REDIRECT"*|*"-j DNAT"*)
                    rproto=$(printf '%s\n' "$line" | sed -nE 's/.*-p[[:space:]]+(tcp|udp).*/\1/p')
                    [ -z "$rproto" ] && continue
                    rport=$(printf '%s\n' "$line" | sed -nE 's/.*--dport[[:space:]]+([0-9]+(:[0-9]+)?).*/\1/p')
                    if [ -n "$rport" ]; then
                        rport="${rport//:/-}"
                        out="${out}${rport}"$'\t'"${rproto}"$'\t'"nat-redirect"$'\n'
                    fi
                    local mports mp
                    mports=$(printf '%s\n' "$line" | sed -nE 's/.*--dports[[:space:]]+([0-9:,]+).*/\1/p')
                    if [ -n "$mports" ]; then
                        for mp in $(printf '%s' "$mports" | tr ',' ' '); do
                            mp="${mp//:/-}"
                            out="${out}${mp}"$'\t'"${rproto}"$'\t'"nat-redirect"$'\n'
                        done
                    fi
                    ;;
            esac
        done <<< "$rules"
    done

    # 扫描 nftables nat prerouting 中的 redirect / dnat 端口段
    if command -v nft >/dev/null 2>&1; then
        local nft_hits
        nft_hits=$(nft list ruleset 2>/dev/null | awk '
            /(redirect|dnat)[[:space:]]+to/ && /(tcp|udp)[[:space:]]+dport/ {
                pr = ($0 ~ /udp[[:space:]]+dport/) ? "udp" : "tcp"
                line = $0
                if (match(line, /(tcp|udp)[[:space:]]+dport[[:space:]]+\{[^}]+\}/)) {
                    seg = substr(line, RSTART, RLENGTH)
                    sub(/^.*\{/, "", seg); sub(/\}.*$/, "", seg)
                    n = split(seg, arr, ",")
                    for (i=1; i<=n; i++) {
                        gsub(/[[:space:]]+/, "", arr[i])
                        if (arr[i] ~ /^[0-9]+(-[0-9]+)?$/) print arr[i] "\t" pr "\tnft-redirect"
                    }
                } else if (match(line, /(tcp|udp)[[:space:]]+dport[[:space:]]+[0-9]+(-[0-9]+)?/)) {
                    seg = substr(line, RSTART, RLENGTH)
                    sub(/^.*dport[[:space:]]+/, "", seg)
                    print seg "\t" pr "\tnft-redirect"
                }
            }
        ' || true)
        [ -n "$nft_hits" ] && out="${out}${nft_hits}"$'\n'
    fi

    # 合并同 port+proto 的来源描述并按协议排序去重
    printf '%s' "$out" | awk -F'\t' '
        NF>=2 && $1 ~ /^[0-9]+(-[0-9]+)?$/ && ($2=="tcp" || $2=="udp") {
            k = $2 "\t" $1
            src = ($3 != "" ? $3 : "service")
            if (!(k in srcs)) { srcs[k] = src; order[++n] = k }
            else if (index("," srcs[k] ",", "," src ",") == 0) { srcs[k] = srcs[k] "," src }
        }
        END {
            for (i=1; i<=n; i++) {
                k = order[i]; split(k, a, "\t")
                print a[2] "\t" a[1] "\t" srcs[k]
            }
        }
    ' | sort -t$'\t' -k2,2 -k1,1n
}

_merge_nft_port_specs() {
    # 输入: 空白分隔的 port 或 start-end 列表；输出: 合并去重后的逗号分隔 nft 集合（防 conflicting intervals）
    printf '%s\n' "$@" | awk '
        NF && $0 ~ /^[0-9]+(-[0-9]+)?$/ {
            if (index($0, "-") > 0) { split($0, a, "-"); s=a[1]+0; e=a[2]+0 }
            else { s=$0+0; e=s }
            if (s > e) { t=s; s=e; e=t }
            if (s >= 1 && e <= 65535) print s " " e
        }
    ' | sort -n -k1,1 -k2,2 | awk '
        NR==1 { cs=$1; ce=$2; next }
        {
            if ($1 <= ce + 1) { if ($2 > ce) ce = $2 }
            else { printf "%s%s", (out?", ":""), (cs==ce ? cs : cs"-"ce); out=1; cs=$1; ce=$2 }
        }
        END {
            if (NR>0) printf "%s%s", (out?", ":""), (cs==ce ? cs : cs"-"ce)
        }
    '
}

_step7_firewall() {
    _log_section "7. 防火墙自适应配置"
    if [ "$IS_CONTAINER" -eq 1 ]; then
        _log_warn "容器环境（${VIRT_TYPE}）通常无独立防火墙内核权限，跳过强制启用防火墙。"
        _report_record "7. 系统防火墙" "$FW_TYPE" "容器跳过" "宿主机托管"
        return 0
    fi

    local ssh_ports=() sp sess_port
    if [ -n "$ACTIVE_NEW_SSH_PORT" ] && [ "${SSH_PHASE:-none}" = "a" ]; then
        for sp in $(printf '%s,%s' "$OLD_SSH_PORTS_SAVED" "$ACTIVE_NEW_SSH_PORT" | tr ',' ' ' | tr ' ' '\n' | sort -nu); do
            _is_valid_port "$sp" && ssh_ports+=("$sp")
        done
    elif [ -n "$ACTIVE_NEW_SSH_PORT" ]; then
        ssh_ports=("$ACTIVE_NEW_SSH_PORT")
    else
        for sp in $(printf '%s' "$CURRENT_SSH_PORTS" | tr ',' ' '); do
            _is_valid_port "$sp" && ssh_ports+=("$sp")
        done
    fi
    sess_port=$(_get_current_session_port)
    if [ -n "$sess_port" ]; then
        local seen=0
        for sp in "${ssh_ports[@]}"; do [ "$sp" = "$sess_port" ] && seen=1; done
        [ "$seen" -eq 0 ] && ssh_ports+=("$sess_port")
    fi
    [ "${#ssh_ports[@]}" -eq 0 ] && ssh_ports=("22")

    local ssh_excl_csv
    ssh_excl_csv=$(printf '%s\n' "${ssh_ports[@]}" | _csv_join)
    local auto_ports_raw="" auto_list="" lp lpr lsrc
    if [ "$AUTO_ALLOW_LISTENING" -eq 1 ]; then
        auto_ports_raw=$(_discover_public_listening_ports "$ssh_excl_csv")
        if [ -n "$auto_ports_raw" ]; then
            echo "检测到以下非 SSH 公网监听 / NAT 重定向端口（含八合一节点与跳跃端口段）："
            while IFS=$'\t' read -r lp lpr lsrc || [ -n "$lp" ]; do
                [ -n "$lp" ] || continue
                printf '  - %s/%s  (%s)\n' "$lp" "$lpr" "$lsrc"
                auto_list="${auto_list:+${auto_list},}${lp}/${lpr}"
            done <<< "$auto_ports_raw"
            _log_info "默认策略：将自动放行以上全部端口，以免打断现有业务/代理节点（可用 --no-auto-allow-listening 关闭）。"
        else
            _log_info "未检测到除 SSH 外的其他公网监听或 NAT 重定向端口。"
        fi
    fi

    local extra_ports=""
    if [ "$NON_INTERACTIVE" -eq 0 ] && [ "$DRY_RUN" -eq 0 ]; then
        if [ -n "$auto_list" ]; then
            local extra_in
            extra_in=$(_prompt_line "已计划自动放行上方端口。如需额外补充（如 80/tcp,443/tcp）请直接输入，或输入 none 取消自动放行，回车按默认执行" "$ALLOW_PORTS")
            if [ "${extra_in,,}" = "none" ]; then
                auto_list=""
                extra_ports="$ALLOW_PORTS"
            else
                extra_ports="${auto_list}${extra_in:+,${extra_in}}"
            fi
        else
            local manual_in
            manual_in=$(_prompt_line "除 SSH (${ssh_ports[*]}) 外，是否额外放行业务端口？（如 80/tcp,443/tcp，回车跳过）" "$ALLOW_PORTS")
            extra_ports="$manual_in"
        fi
    else
        extra_ports="${auto_list}${ALLOW_PORTS:+${auto_list:+,}${ALLOW_PORTS}}"
    fi

    local before_fw="$FW_TYPE" chosen_fw="$FW_TYPE"
    if [ "$chosen_fw" = "none" ]; then
        case "$OS_FAMILY" in
            rhel|suse) { command -v firewall-cmd >/dev/null 2>&1 || _pkg_install firewalld >/dev/null 2>&1; } && chosen_fw="firewalld" ;;
            *)         { command -v ufw >/dev/null 2>&1 || _pkg_install ufw >/dev/null 2>&1; } && chosen_fw="ufw" || { command -v firewall-cmd >/dev/null 2>&1 && chosen_fw="firewalld"; } ;;
        esac
        if [ "$chosen_fw" = "none" ]; then
            command -v nft >/dev/null 2>&1 && chosen_fw="nftables" || { command -v iptables >/dev/null 2>&1 && chosen_fw="iptables"; }
        fi
    fi

    [ "$chosen_fw" = "none" ] && { _report_record "7. 系统防火墙" "$before_fw" "无可用组件" "已跳过"; return 0; }

    # 统一归一化业务端口列表并精确去重（避免重复加规则与 nftables 集合冲突）
    local uniq_extra=""
    uniq_extra=$(_parse_allow_ports "$extra_ports" | awk '
        NF {
            p=$0; pr="tcp"
            if (index(p, "/") > 0) { pr=tolower(substr(p, index(p,"/")+1)); p=substr(p, 1, index(p,"/")-1) }
            gsub(/:/, "-", p)
            if (p ~ /^[0-9]+(-[0-9]+)?$/ && (pr=="tcp" || pr=="udp")) {
                k=p"/"pr
                if (!(k in seen)) { seen[k]=1; print k }
            }
        }
    ' | _csv_join)

    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 防火墙=${chosen_fw}，默认拒入站/允出站，先放行 SSH: ${ssh_ports[*]}，自动+补充业务端口: ${uniq_extra:-无}"
        _report_record "7. 系统防火墙" "$before_fw" "模拟 ${chosen_fw} 放行 SSH(${ssh_ports[*]})${uniq_extra:+ + ${uniq_extra}}" "模拟模式"
        return 0
    fi

    _snapshot_firewall
    FW_TYPE="$chosen_fw"
    _write_rollback_meta
    local ep port proto

    case "$chosen_fw" in
        ufw)
            ufw default deny incoming >/dev/null || _abort_with_rollback "UFW 设置默认拒入站失败"
            ufw default allow outgoing >/dev/null || _abort_with_rollback "UFW 设置默认允出站失败"
            for port in "${ssh_ports[@]}"; do
                _fw_open_port "$port" tcp || _abort_with_rollback "UFW 放行 SSH 端口 ${port}/tcp 失败"
            done
            for ep in $(_parse_allow_ports "$uniq_extra"); do
                port="${ep%%/*}"; proto="${ep##*/}"
                _fw_open_port "$port" "$proto" || _log_warn "UFW 放行业务端口失败: ${ep}"
            done
            if [ "${SSH_PHASE:-none}" = "b" ]; then
                for port in $(printf '%s' "$OLD_SSH_PORTS_SAVED" | tr ',' ' '); do
                    [ "$port" != "$ACTIVE_NEW_SSH_PORT" ] && _fw_close_port "$port" tcp
                done
            fi
            ufw --force enable >/dev/null || _abort_with_rollback "UFW 启用失败"
            [ "$INIT_SYS" = "systemd" ] && systemctl enable ufw >/dev/null 2>&1 || true
            [ "$INIT_SYS" = "openrc" ] && rc-update add ufw default >/dev/null 2>&1 || true
            ufw status verbose 2>/dev/null | sed 's/^/  /' || true
            ;;
        firewalld)
            if [ "$before_fw" != "firewalld" ] && ! _service_is_active firewalld; then
                FW_STARTED_BY_US=1
                _write_rollback_meta
            fi
            _service_enable_start firewalld || _abort_with_rollback "firewalld 启动失败"
            FW_ZONE=$(firewall-cmd --get-default-zone 2>/dev/null || echo "public")
            for port in "${ssh_ports[@]}"; do
                _fw_open_port "$port" tcp || _abort_with_rollback "firewalld 放行 SSH 端口 ${port}/tcp 失败"
            done
            for ep in $(_parse_allow_ports "$uniq_extra"); do
                port="${ep%%/*}"; proto="${ep##*/}"
                _fw_open_port "$port" "$proto" || _log_warn "firewalld 放行业务端口失败: ${ep}"
            done
            if [ "${SSH_PHASE:-none}" = "b" ]; then
                for port in $(printf '%s' "$OLD_SSH_PORTS_SAVED" | tr ',' ' '); do
                    [ "$port" != "$ACTIVE_NEW_SSH_PORT" ] && _fw_close_port "$port" tcp
                done
            fi
            firewall-cmd --permanent --zone="$FW_ZONE" --set-target=DROP >/dev/null || _abort_with_rollback "firewalld 设置默认 DROP 失败"
            firewall-cmd --reload >/dev/null || _abort_with_rollback "firewalld 重载失败"
            firewall-cmd --zone="$FW_ZONE" --list-all 2>/dev/null | sed 's/^/  /' || true
            ;;
        nftables)
            # 独立表文件并带幂等删表重建头，避免重启规则翻倍且不覆写原有其他表（如 Docker/NAT）
            local nft_dir="/etc/nftables.d" nft_file="${nft_dir}/vps-harden.nft"
            mkdir -p "$nft_dir"
            _backup_file "$nft_file"
            local tcp_raw=("${ssh_ports[@]}") udp_raw=()
            for ep in $(_parse_allow_ports "$uniq_extra"); do
                port="${ep%%/*}"; proto="${ep##*/}"
                [ "$proto" = "udp" ] && udp_raw+=("$port") || tcp_raw+=("$port")
            done
            local tcp_list udp_list=""
            tcp_list=$(_merge_nft_port_specs "${tcp_raw[@]}")
            [ "${#udp_raw[@]}" -gt 0 ] && udp_list=$(_merge_nft_port_specs "${udp_raw[@]}")
            cat > "$nft_file" <<EOF
table inet vps_harden
delete table inet vps_harden
table inet vps_harden {
    chain input {
        type filter hook input priority 10; policy drop;
        iif lo accept
        ct state established,related accept
        ct state invalid drop
        ip protocol icmp accept
        ip6 nexthdr icmpv6 accept
        tcp dport { ${tcp_list} } accept
$( [ -n "$udp_list" ] && echo "        udp dport { ${udp_list} } accept" )
    }
    chain forward { type filter hook forward priority 10; policy accept; }
    chain output  { type filter hook output  priority 10; policy accept; }
}
EOF
            chmod 644 "$nft_file"
            nft -c -f "$nft_file" >/dev/null || _abort_with_rollback "nftables 语法校验失败"
            nft -f "$nft_file" || _abort_with_rollback "nftables 表加载失败"
            NFT_CREATED=1
            _write_rollback_meta
            _backup_file /etc/nftables.conf
            if [ ! -f /etc/nftables.conf ]; then
                printf '#!/usr/sbin/nft -f\ninclude "%s"\n' "$nft_file" > /etc/nftables.conf
                chmod 644 /etc/nftables.conf
            elif ! grep -qF "$nft_file" /etc/nftables.conf 2>/dev/null; then
                printf 'include "%s"\n' "$nft_file" >> /etc/nftables.conf
            fi
            _service_enable_start nftables >/dev/null 2>&1 || true
            nft list table inet vps_harden 2>/dev/null | sed 's/^/  /' || true
            ;;
        iptables)
            # 先插业务与 SSH 端口，再按逆序把 icmp / ESTABLISHED / lo 置顶，确保标准状态顺序
            local ipt
            for ipt in iptables ip6tables; do
                command -v "$ipt" >/dev/null 2>&1 || continue
                for ep in $(_parse_allow_ports "$uniq_extra"); do
                    port="${ep%%/*}"; proto="${ep##*/}"
                    local mp="${port//-/:}"
                    "$ipt" -C INPUT -p "$proto" --dport "$mp" -j ACCEPT >/dev/null 2>&1 || \
                        "$ipt" -I INPUT 1 -p "$proto" --dport "$mp" -j ACCEPT >/dev/null 2>&1 || \
                        _log_warn "${ipt} 放行业务端口失败: ${ep}"
                done
                for port in "${ssh_ports[@]}"; do
                    "$ipt" -C INPUT -p tcp --dport "$port" -j ACCEPT >/dev/null 2>&1 || \
                        "$ipt" -I INPUT 1 -p tcp --dport "$port" -j ACCEPT || { [ "$ipt" = "iptables" ] && _abort_with_rollback "iptables 放行 SSH ${port}/tcp 失败"; }
                done
                if [ "$ipt" = "iptables" ]; then
                    "$ipt" -C INPUT -p icmp -j ACCEPT >/dev/null 2>&1 || "$ipt" -I INPUT 1 -p icmp -j ACCEPT || true
                else
                    "$ipt" -C INPUT -p ipv6-icmp -j ACCEPT >/dev/null 2>&1 || "$ipt" -I INPUT 1 -p ipv6-icmp -j ACCEPT >/dev/null 2>&1 || true
                fi
                "$ipt" -C INPUT -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT >/dev/null 2>&1 || \
                    "$ipt" -I INPUT 1 -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT 2>/dev/null || \
                    "$ipt" -I INPUT 1 -m state --state ESTABLISHED,RELATED -j ACCEPT >/dev/null 2>&1 || true
                "$ipt" -C INPUT -i lo -j ACCEPT >/dev/null 2>&1 || "$ipt" -I INPUT 1 -i lo -j ACCEPT || { [ "$ipt" = "iptables" ] && _abort_with_rollback "iptables 放行 lo 失败"; continue; }
                "$ipt" -P INPUT DROP || { [ "$ipt" = "iptables" ] && _abort_with_rollback "iptables 设置默认 DROP 失败"; }
                "$ipt" -P OUTPUT ACCEPT >/dev/null 2>&1 || true
            done
            _fw_persist_iptables
            iptables -S INPUT 2>/dev/null | sed 's/^/  /' || true
            ;;
    esac
    _write_rollback_meta
    _report_record "7. 系统防火墙" "$before_fw" "${FW_TYPE}（SSH ${ssh_ports[*]}${uniq_extra:+ + ${uniq_extra}}）" "已启用默认拒入站并放行现有监听"
}

# ==============================================================================
# 第 8 项：安装并配置 Fail2ban
# ==============================================================================

_step8_fail2ban() {
    _log_section "8. 安装并配置 Fail2ban"
    if [ "$IS_CONTAINER" -eq 1 ]; then
        _log_warn "容器环境通常缺少 nft/iptables 封禁权限，跳过安装与启用 Fail2ban。"
        _report_record "8. Fail2ban 防爆破" "未配置" "容器跳过" "无内核封禁权限"
        return 0
    fi

    _pkg_enable_epel_if_needed
    local need_pkgs="fail2ban"
    if [ "$INIT_SYS" = "systemd" ] && [ ! -f /var/log/auth.log ] && [ ! -f /var/log/secure ]; then
        need_pkgs="fail2ban python3-systemd"
    elif [ "$OS_FAMILY" = "debian" ] && [ "$INIT_SYS" = "systemd" ]; then
        need_pkgs="fail2ban python3-systemd"
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 安装 ${need_pkgs} 并写入 /etc/fail2ban/jail.local（maxretry=4, findtime=10m, bantime=2h）"
        _report_record "8. Fail2ban 防爆破" "未配置" "模拟启用 sshd jail" "模拟模式"
        return 0
    fi

    # shellcheck disable=SC2086
    if ! _pkg_install $need_pkgs; then
        _pkg_install fail2ban || { _log_warn "当前源无法安装 fail2ban，跳过。"; _report_record "8. Fail2ban 防爆破" "未安装" "安装失败" "跳过"; return 0; }
    fi

    local ssh_port_list="${CURRENT_SSH_PORTS:-22}"
    if [ -n "$ACTIVE_NEW_SSH_PORT" ] && [ "${SSH_PHASE:-none}" = "a" ]; then
        ssh_port_list=$(printf '%s,%s' "$OLD_SSH_PORTS_SAVED" "$ACTIVE_NEW_SSH_PORT" | tr ',' '\n' | sort -nu | _csv_join)
    elif [ -n "$ACTIVE_NEW_SSH_PORT" ]; then
        ssh_port_list="$ACTIVE_NEW_SSH_PORT"
    fi

    local backend="auto" logpath_line=""
    if [ "$INIT_SYS" = "systemd" ] && command -v journalctl >/dev/null 2>&1; then
        if python3 -c "import systemd.journal" >/dev/null 2>&1; then
            backend="systemd"
        elif [ -f /var/log/auth.log ]; then
            backend="auto"; logpath_line="logpath = /var/log/auth.log"
        elif [ -f /var/log/secure ]; then
            backend="auto"; logpath_line="logpath = /var/log/secure"
        else
            backend="systemd"
        fi
    else
        [ -f /var/log/auth.log ] && logpath_line="logpath = /var/log/auth.log"
        [ -z "$logpath_line" ] && [ -f /var/log/secure ] && logpath_line="logpath = /var/log/secure"
        [ -z "$logpath_line" ] && [ -f /var/log/messages ] && logpath_line="logpath = /var/log/messages"
    fi

    local banaction_line=""
    if [ "$FW_TYPE" = "ufw" ]; then banaction_line="banaction = ufw"
    elif [ "$FW_TYPE" = "firewalld" ]; then banaction_line="banaction = firewallcmd-rich-rules"
    elif [ "$FW_TYPE" = "nftables" ] || { ! command -v iptables >/dev/null 2>&1 && command -v nft >/dev/null 2>&1; }; then
        banaction_line="banaction = nftables-multiport"
    fi

    local f2b_ver inc_line=""
    f2b_ver=$(fail2ban-client --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+' | head -n1 || echo "0.0")
    _version_ge "$f2b_ver" "0.11" && inc_line="bantime.increment = true"

    local jail_local="/etc/fail2ban/jail.local"
    _backup_file "$jail_local"
    mkdir -p /etc/fail2ban
    cat > "$jail_local" <<EOF
# Managed by vps_harden.sh（绝不直接修改 jail.conf）
[DEFAULT]
bantime = 2h
findtime = 10m
maxretry = 4
${inc_line}
${banaction_line}

[sshd]
enabled = true
port = ${ssh_port_list}
backend = ${backend}
${logpath_line}
EOF
    chmod 644 "$jail_local"

    if ! fail2ban-client -t >/dev/null 2>&1; then
        _log_warn "Fail2ban 高级参数校验未通过，保留 banaction 并降级后端/递增参数重试..."
        if [ -f /var/log/auth.log ]; then backend="auto"; logpath_line="logpath = /var/log/auth.log"
        elif [ -f /var/log/secure ]; then backend="auto"; logpath_line="logpath = /var/log/secure"
        fi
        cat > "$jail_local" <<EOF
[DEFAULT]
bantime = 2h
findtime = 10m
maxretry = 4
${banaction_line}

[sshd]
enabled = true
port = ${ssh_port_list}
backend = ${backend}
${logpath_line}
EOF
        chmod 644 "$jail_local"
    fi

    if _service_enable_start fail2ban; then
        sleep 2
        if fail2ban-client status sshd >/dev/null 2>&1; then
            fail2ban-client status sshd 2>/dev/null | sed 's/^/  /' || true
            _report_record "8. Fail2ban 防爆破" "未启用" "sshd 端口 ${ssh_port_list} / ${backend}" "status sshd 正常"
            return 0
        fi
    fi
    _log_warn "Fail2ban 未正常启动，请稍后复核 fail2ban-client status sshd。"
    _report_record "8. Fail2ban 防爆破" "未启用" "已写入 jail.local (${ssh_port_list})" "待复核启动状态"
}

_update_fail2ban_sshd_port() {
    local new_port="$1" jail="/etc/fail2ban/jail.local"
    [ -f "$jail" ] || return 0
    _backup_file "$jail"
    local tmp="${jail}.vh.$$"
    awk -v p="$new_port" '
        /^\[/ { in_sshd = ($0 ~ /^\[sshd\]/) }
        in_sshd && /^[[:space:]]*port[[:space:]]*=/ { print "port = " p; next }
        { print }
    ' "$jail" > "$tmp" && cat "$tmp" > "$jail" && rm -f "$tmp"
    fail2ban-client reload >/dev/null 2>&1 || true
}

# ==============================================================================
# 第 9 项：内存保底优化（ZRAM / Swap 自适应）
# ==============================================================================

_calc_mem_plan() {
    local mem_mb="$1" disk_avail_mb="$2" swap_mb="$3"
    if [ "$swap_mb" -ge 512 ]; then echo "keep 0 10"; return 0; fi
    if [ "$mem_mb" -le 2048 ] && [ "$disk_avail_mb" -le 10240 ]; then
        local zsz="$mem_mb"; [ "$zsz" -lt 256 ] && zsz=256; [ "$zsz" -gt 2048 ] && zsz=2048
        echo "zram ${zsz} 80"; return 0
    fi
    if [ "$disk_avail_mb" -gt 5120 ]; then
        local ssz=1024; [ "$mem_mb" -gt 1024 ] && ssz=2048
        local max_safe=$(( disk_avail_mb - 3072 ))
        [ "$ssz" -gt "$max_safe" ] && ssz="$max_safe"
        [ "$ssz" -ge 512 ] && { echo "swapfile ${ssz} 10"; return 0; }
    fi
    local zfb="$mem_mb"; [ "$zfb" -lt 256 ] && zfb=256; [ "$zfb" -gt 1024 ] && zfb=1024
    echo "zram ${zfb} 80"
}

_setup_zram() {
    local zsz_mb="$1" i=0
    modprobe zram >/dev/null 2>&1 || true
    while [ "$i" -lt 20 ] && [ ! -b /dev/zram0 ]; do sleep 0.1 2>/dev/null || sleep 1; i=$((i + 1)); done
    [ -b /dev/zram0 ] || return 1

    local zram_script="/usr/local/sbin/vps-harden-zram.sh"
    _backup_file "$zram_script"
    mkdir -p /usr/local/sbin
    cat > "$zram_script" <<EOF
#!/bin/sh
modprobe zram 2>/dev/null || true
if [ -b /dev/zram0 ] && ! grep -q '/dev/zram0' /proc/swaps 2>/dev/null; then
    echo 1 > /sys/block/zram0/reset 2>/dev/null || true
    for algo in zstd lz4 lzo-rle lzo; do
        if grep -qw "\$algo" /sys/block/zram0/comp_algorithm 2>/dev/null; then
            echo "\$algo" > /sys/block/zram0/comp_algorithm 2>/dev/null && break
        fi
    done
    echo "$(( zsz_mb * 1024 * 1024 ))" > /sys/block/zram0/disksize
    mkswap /dev/zram0 >/dev/null 2>&1
    swapon -p 100 /dev/zram0 >/dev/null 2>&1 || swapon /dev/zram0 >/dev/null 2>&1
fi
EOF
    chmod 755 "$zram_script"

    if [ "$INIT_SYS" = "systemd" ]; then
        local unit="/etc/systemd/system/vps-harden-zram.service"
        _backup_file "$unit"
        cat > "$unit" <<EOF
[Unit]
Description=VPS Harden ZRAM Swap
DefaultDependencies=no
After=local-fs.target
Before=swap.target

[Service]
Type=oneshot
ExecStart=${zram_script}
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF
        chmod 644 "$unit"
        systemctl daemon-reload >/dev/null 2>&1 || true
        systemctl enable --now vps-harden-zram.service >/dev/null 2>&1 || "$zram_script"
    elif [ "$INIT_SYS" = "openrc" ]; then
        local rc="/etc/local.d/vps-harden-zram.start"
        mkdir -p /etc/local.d
        _backup_file "$rc"
        ln -sf "$zram_script" "$rc"
        rc-update add local default >/dev/null 2>&1 || true
        "$zram_script"
    else
        "$zram_script"
    fi
    grep -q '/dev/zram0' /proc/swaps 2>/dev/null && { ZRAM_CREATED=1; _write_rollback_meta; return 0; }
    return 1
}

_setup_swapfile() {
    local size_mb="$1" sf="/swapfile"
    if [ -e "$sf" ]; then
        grep -q "$sf" /proc/swaps 2>/dev/null && return 0
        _log_warn "检测到已存在未激活的 ${sf}，出于安全不覆盖已有文件，跳过创建。"
        return 1
    fi
    _mark_created "$sf"
    if [ "$ROOT_FSTYPE" = "btrfs" ] && command -v btrfs >/dev/null 2>&1; then
        btrfs filesystem mkswapfile --size "${size_mb}m" --uuid clear "$sf" >/dev/null 2>&1 || {
            truncate -s 0 "$sf"; chattr +C "$sf" 2>/dev/null || true
            dd if=/dev/zero of="$sf" bs=1M count="$size_mb" status=none 2>/dev/null || dd if=/dev/zero of="$sf" bs=1M count="$size_mb" >/dev/null 2>&1
            chmod 600 "$sf"; mkswap "$sf" >/dev/null 2>&1
        }
        chmod 600 "$sf"
        swapon "$sf" || { rm -f "$sf"; return 1; }
    else
        if fallocate -l "${size_mb}M" "$sf" 2>/dev/null; then
            chmod 600 "$sf"
            if ! (mkswap "$sf" >/dev/null 2>&1 && swapon "$sf" >/dev/null 2>&1); then
                _log_warn "fallocate 创建的 swapfile 在 ${ROOT_FSTYPE:-当前文件系统} 上挂载失败，改用 dd 重建..."
                rm -f "$sf"
                dd if=/dev/zero of="$sf" bs=1M count="$size_mb" status=none 2>/dev/null || dd if=/dev/zero of="$sf" bs=1M count="$size_mb" >/dev/null 2>&1
                chmod 600 "$sf"
                mkswap "$sf" >/dev/null 2>&1 && swapon "$sf" || { rm -f "$sf"; return 1; }
            fi
        else
            dd if=/dev/zero of="$sf" bs=1M count="$size_mb" status=none 2>/dev/null || dd if=/dev/zero of="$sf" bs=1M count="$size_mb" >/dev/null 2>&1
            chmod 600 "$sf"
            mkswap "$sf" >/dev/null 2>&1 && swapon "$sf" || { rm -f "$sf"; return 1; }
        fi
    fi
    SWAPFILE_CREATED=1
    _write_rollback_meta
    _backup_file /etc/fstab
    grep -qE "^[[:space:]]*${sf}[[:space:]]+" /etc/fstab 2>/dev/null || printf '%s none swap sw 0 0\n' "$sf" >> /etc/fstab
    return 0
}

_step9_memory_swap() {
    _log_section "9. 内存保底优化（ZRAM / Swap 自适应）"
    [ "$IS_CONTAINER" -eq 1 ] && { _report_record "9. 内存保底 (ZRAM/Swap)" "Swap ${SWAP_TOTAL_MB}MB" "容器跳过" "宿主机管理"; return 0; }

    local plan pmode psize pswap
    plan=$(_calc_mem_plan "$MEM_TOTAL_MB" "$DISK_AVAIL_MB" "$SWAP_TOTAL_MB")
    read -r pmode psize pswap <<< "$plan"
    _log_info "自适应方案（内存 ${MEM_TOTAL_MB}MB / 余盘 ${DISK_AVAIL_MB}MB / Swap ${SWAP_TOTAL_MB}MB）：${pmode} ${psize}MB / swappiness=${pswap}"
    [ "$DRY_RUN" -eq 1 ] && { _report_record "9. 内存保底 (ZRAM/Swap)" "Swap ${SWAP_TOTAL_MB}MB" "模拟 ${pmode} ${psize}MB (swappiness=${pswap})" "模拟模式"; return 0; }

    local actual_desc=""
    case "$pmode" in
        keep)
            actual_desc="保留现有 Swap ${SWAP_TOTAL_MB}MB"
            grep -q '/dev/zram' /proc/swaps 2>/dev/null && pswap=80
            ;;
        zram)
            if _setup_zram "$psize"; then
                actual_desc="启用 ZRAM ${psize}MB (zstd 优先)"
            elif [ "$DISK_AVAIL_MB" -gt 4096 ] && _setup_swapfile 1024; then
                actual_desc="内核无 ZRAM，回退 /swapfile 1024MB"
                pswap=10
            else
                _log_warn "内核不支持 ZRAM 且磁盘余量不足（需 >4GB 以保留 3GB 安全余量），跳过创建。"
                _report_record "9. 内存保底 (ZRAM/Swap)" "Swap ${SWAP_TOTAL_MB}MB" "跳过（无 ZRAM 且盘紧）" "保护磁盘"
                return 0
            fi
            ;;
        swapfile)
            if _setup_swapfile "$psize"; then
                actual_desc="创建 /swapfile ${psize}MB (600 + fstab)"
            else
                _report_record "9. 内存保底 (ZRAM/Swap)" "Swap ${SWAP_TOTAL_MB}MB" "创建跳过/失败" "请手动核查"
                return 0
            fi
            ;;
    esac

    local sysctl_swap="/etc/sysctl.d/99-vps-swap.conf"
    if [ -d /etc/sysctl.d ]; then
        _backup_file "$sysctl_swap"
        { echo "vm.swappiness = ${pswap}"; [ "$pswap" -ge 60 ] && echo "vm.page-cluster = 0"; } > "$sysctl_swap"
        chmod 644 "$sysctl_swap"
    else
        _sysctl_persist_kv "" "vm.swappiness" "$pswap"
        [ "$pswap" -ge 60 ] && _sysctl_persist_kv "" "vm.page-cluster" "0"
    fi
    _sysctl_set_live vm.swappiness "$pswap" || true
    [ "$pswap" -ge 60 ] && _sysctl_set_live vm.page-cluster 0 || true
    free -h 2>/dev/null | sed 's/^/  /' || true
    _report_record "9. 内存保底 (ZRAM/Swap)" "Swap ${SWAP_TOTAL_MB}MB" "${actual_desc} / swappiness=${pswap}" "free -h 已验证"
}

# ==============================================================================
# 第 10 项：限制 systemd-journald 日志容量
# ==============================================================================

_step10_journald() {
    _log_section "10. 限制 systemd-journald 日志容量"
    if [ "$INIT_SYS" != "systemd" ] || ! command -v journalctl >/dev/null 2>&1; then
        _report_record "10. journald 日志限容" "非 systemd" "不适用" "安全跳过"
        return 0
    fi

    local before_usage max_use="100M" rt_use="50M"
    before_usage=$(journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[BKMGT]' | head -n1 || echo "未知")
    if [ "$DISK_TOTAL_MB" -le 15360 ] || [ "$DISK_AVAIL_MB" -le 15360 ]; then
        max_use="50M"; rt_use="30M"
    fi
    [ "$DRY_RUN" -eq 1 ] && { _report_record "10. journald 日志限容" "$before_usage" "模拟 ${max_use} / 14day" "模拟模式"; return 0; }

    local drop_dir="/etc/systemd/journald.conf.d" drop_file="${drop_dir}/size.conf"
    mkdir -p "$drop_dir"
    _backup_file "$drop_file"
    {
        echo "[Journal]"
        echo "Compress=yes"
        echo "SystemMaxUse=${max_use}"
        echo "RuntimeMaxUse=${rt_use}"
        # systemd 230+ 才支持 MaxRetentionSec（兼容 CentOS 7 v219）
        [ "$SYSTEMD_VER" -ge 230 ] && echo "MaxRetentionSec=14day"
    } > "$drop_file"
    chmod 644 "$drop_file"
    systemctl restart systemd-journald >/dev/null 2>&1 || true
    journalctl --vacuum-size="${max_use}" >/dev/null 2>&1 || true
    local after_usage
    after_usage=$(journalctl --disk-usage 2>/dev/null | grep -oE '[0-9.]+[BKMGT]' | head -n1 || echo "已清理")
    _report_record "10. journald 日志限容" "$before_usage" "上限 ${max_use}$([ "$SYSTEMD_VER" -ge 230 ] && echo ' / 14day')" "当前占用 ${after_usage}"
}

# ==============================================================================
# 第 11 项：原生 BBR 拥塞控制 + fq 队列（开机持久化）
# ==============================================================================

_step11_bbr() {
    _log_section "11. 开启原生 BBR 拥塞控制 + fq 队列"
    local before_cc before_qdisc avail
    before_cc=$(_sysctl_get net.ipv4.tcp_congestion_control)
    before_qdisc=$(_sysctl_get net.core.default_qdisc)

    modprobe tcp_bbr >/dev/null 2>&1 || true
    avail=$(_sysctl_get net.ipv4.tcp_available_congestion_control)
    if ! printf '%s' " $avail " | grep -qw "bbr"; then
        _log_warn "当前内核（${KERNEL_VER}）不支持原生 BBR（可用: ${avail:-未知}），不替换魔改内核，跳过。"
        _report_record "11. 原生 BBR + fq" "${before_cc:-?} / ${before_qdisc:-?}" "跳过（不支持原生 BBR）" "已保护原内核"
        return 0
    fi
    [ "$DRY_RUN" -eq 1 ] && { _report_record "11. 原生 BBR + fq" "${before_cc} / ${before_qdisc}" "模拟 bbr / fq" "模拟模式"; return 0; }

    # 保证 tcp_bbr 模块重启自动加载
    if [ -d /etc/modules-load.d ]; then
        _backup_file /etc/modules-load.d/bbr.conf
        printf 'tcp_bbr\n' > /etc/modules-load.d/bbr.conf
        chmod 644 /etc/modules-load.d/bbr.conf
    fi

    if [ -d /etc/sysctl.d ]; then
        local f="/etc/sysctl.d/99-bbr.conf"
        _backup_file "$f"
        printf '# Managed by vps_harden.sh\nnet.core.default_qdisc = fq\nnet.ipv4.tcp_congestion_control = bbr\n' > "$f"
        chmod 644 "$f"
    else
        _sysctl_persist_kv "" "net.core.default_qdisc" "fq"
        _sysctl_persist_kv "" "net.ipv4.tcp_congestion_control" "bbr"
    fi

    _sysctl_apply
    _sysctl_set_live net.core.default_qdisc fq || true
    _sysctl_set_live net.ipv4.tcp_congestion_control bbr || true

    local after_cc after_qdisc
    after_cc=$(_sysctl_get net.ipv4.tcp_congestion_control)
    after_qdisc=$(_sysctl_get net.core.default_qdisc)
    if [ "$after_cc" = "bbr" ] && [ "$after_qdisc" = "fq" ]; then
        _report_record "11. 原生 BBR + fq" "${before_cc} / ${before_qdisc}" "${after_cc} / ${after_qdisc}" "已生效并持久化"
    else
        _report_record "11. 原生 BBR + fq" "${before_cc} / ${before_qdisc}" "${after_cc} / ${after_qdisc}" "部分受限于内核/容器"
    fi
}

# ==============================================================================
# 第 12 项：TCP 跨国线路深度调优（按内存动态分档）
# ==============================================================================

_calc_tcp_buf_plan() {
    local mem_mb="$1"
    if [ "$mem_mb" -le 512 ]; then echo "4194304 87380 65536 1024 1024 4MB(<=512MB)"
    elif [ "$mem_mb" -le 1024 ]; then echo "8388608 87380 65536 2048 2048 8MB(<=1GB)"
    elif [ "$mem_mb" -le 2048 ]; then echo "12582912 87380 65536 4096 4096 12MB(1-2GB)"
    else echo "16777216 87380 65536 4096 4096 16MB(2GB+)"
    fi
}

_step12_tcp_tuning() {
    _log_section "12. TCP 跨国线路深度调优（按内存自适应）"
    local plan maxb rdef wdef somax synbl label
    plan=$(_calc_tcp_buf_plan "$MEM_TOTAL_MB")
    read -r maxb rdef wdef somax synbl label <<< "$plan"
    local before_rmem before_idle
    before_rmem=$(_sysctl_get net.core.rmem_max)
    before_idle=$(_sysctl_get net.ipv4.tcp_slow_start_after_idle)

    _log_info "内存 ${MEM_TOTAL_MB}MB → 缓冲档位: ${label}"
    [ "$DRY_RUN" -eq 1 ] && { _report_record "12. TCP 跨国调优" "rmem_max=${before_rmem}" "模拟 ${label}" "模拟模式"; return 0; }

    local pairs=(
        "net.ipv4.tcp_slow_start_after_idle=0"
        "net.ipv4.tcp_mtu_probing=1"
        "net.ipv4.tcp_tw_reuse=1"
        "net.core.rmem_max=${maxb}"
        "net.core.wmem_max=${maxb}"
        "net.ipv4.tcp_rmem=4096 ${rdef} ${maxb}"
        "net.ipv4.tcp_wmem=4096 ${wdef} ${maxb}"
        "net.core.somaxconn=${somax}"
        "net.ipv4.tcp_max_syn_backlog=${synbl}"
    )

    if [ -d /etc/sysctl.d ]; then
        local f="/etc/sysctl.d/99-tcp-tuning.conf" kv
        _backup_file "$f"
        {
            echo "# Managed by vps_harden.sh (mem=${MEM_TOTAL_MB}MB, tier=${label})"
            for kv in "${pairs[@]}"; do echo "${kv%%=*} = ${kv#*=}"; done
        } > "$f"
        chmod 644 "$f"
    else
        local kv
        for kv in "${pairs[@]}"; do _sysctl_persist_kv "" "${kv%%=*}" "${kv#*=}"; done
    fi

    local ok_cnt=0 fail_cnt=0 kv
    for kv in "${pairs[@]}"; do
        if _sysctl_set_live "${kv%%=*}" "${kv#*=}"; then ok_cnt=$((ok_cnt + 1)); else fail_cnt=$((fail_cnt + 1)); fi
    done
    local after_rmem after_idle
    after_rmem=$(_sysctl_get net.core.rmem_max)
    after_idle=$(_sysctl_get net.ipv4.tcp_slow_start_after_idle)
    _report_record "12. TCP 跨国调优" "rmem_max=${before_rmem}, idle=${before_idle}" "rmem_max=${after_rmem}, idle=${after_idle} (${label})" "生效 ${ok_cnt} / 受限跳过 ${fail_cnt}"
}

# ==============================================================================
# 第 13 项：无人值守安全更新（禁自动重启、不覆盖原业务配置）
# ==============================================================================

_ini_set_key() {
    local file="$1" section="$2" key="$3" val="$4"
    local tmp="${file}.vh.$$"
    awk -v sec="[$section]" -v k="$key" -v v="$val" '
        /^[[:space:]]*\[/ {
            if (in_sec && !done) { print k " = " v; done=1 }
            s=$0; gsub(/^[[:space:]]+|[[:space:]]+$/, "", s)
            in_sec = (s == sec)
            if (in_sec) seen_sec=1
            print; next
        }
        in_sec && $0 ~ "^[[:space:]]*" k "[[:space:]]*=" { print k " = " v; done=1; next }
        { print }
        END {
            if (in_sec && !done) print k " = " v
            else if (!seen_sec) { print ""; print sec; print k " = " v }
        }
    ' "$file" > "$tmp" || { rm -f "$tmp"; return 1; }
    cat "$tmp" > "$file" && rm -f "$tmp"
}

_step13_unattended_upgrades() {
    _log_section "13. 无人值守安全更新（禁止自动重启）"
    [ "$DRY_RUN" -eq 1 ] && { _report_record "13. 无人值守安全更新" "未配置" "模拟 ${OS_FAMILY} 启用（禁重启）" "模拟模式"; return 0; }

    case "$PKG_MGR" in
        apt)
            _pkg_install unattended-upgrades || { _report_record "13. 无人值守安全更新" "未安装" "安装失败" "跳过"; return 0; }
            local f20="/etc/apt/apt.conf.d/20auto-upgrades" f52="/etc/apt/apt.conf.d/52vps-harden-unattended"
            _backup_file "$f20"; _backup_file "$f52"
            printf 'APT::Periodic::Update-Package-Lists "1";\nAPT::Periodic::Unattended-Upgrade "1";\n' > "$f20"
            chmod 644 "$f20"
            cat > "$f52" <<EOF
// Managed by vps_harden.sh — 仅安全补丁、清理无用依赖、严禁半夜自动重启
Unattended-Upgrade::Remove-Unused-Kernel-Packages "true";
Unattended-Upgrade::Remove-Unused-Dependencies "true";
Unattended-Upgrade::Automatic-Reboot "false";
Unattended-Upgrade::Automatic-Reboot-WithUsers "false";
EOF
            chmod 644 "$f52"
            _service_enable_start unattended-upgrades >/dev/null 2>&1 || true
            local v="已启用"
            if command -v unattended-upgrade >/dev/null 2>&1; then
                _with_timeout 60 unattended-upgrade --dry-run >/dev/null 2>&1 && v="dry-run 通过，禁自动重启" || v="已启用（请复核安全源/超时）"
            fi
            _report_record "13. 无人值守安全更新" "未配置" "unattended-upgrades (Automatic-Reboot=false)" "$v"
            ;;
        dnf)
            _pkg_install dnf-automatic || { _report_record "13. 无人值守安全更新" "未安装" "dnf-automatic 安装失败" "跳过"; return 0; }
            local cfg="/etc/dnf/automatic.conf"
            if [ -f "$cfg" ]; then
                _backup_file "$cfg"
                _ini_set_key "$cfg" "commands" "upgrade_type" "security"
                _ini_set_key "$cfg" "commands" "download_updates" "yes"
                _ini_set_key "$cfg" "commands" "apply_updates" "yes"
                _ini_set_key "$cfg" "commands" "reboot" "never"
            else
                _log_warn "未找到 ${cfg}（如为 Fedora 41+ DNF5，请确认 dnf5-plugin-automatic 配置路径）。"
            fi
            _service_enable_start dnf-automatic.timer >/dev/null 2>&1 || true
            _report_record "13. 无人值守安全更新" "未配置" "dnf-automatic (security / reboot=never)" "timer 已启用"
            ;;
        yum)
            _pkg_install yum-cron || { _report_record "13. 无人值守安全更新" "未安装" "yum-cron 安装失败" "跳过"; return 0; }
            local ycfg="/etc/yum/yum-cron.conf"
            if [ -f "$ycfg" ]; then
                _backup_file "$ycfg"
                sed -i 's/^update_cmd.*/update_cmd = security/' "$ycfg" 2>/dev/null || true
                sed -i 's/^apply_updates.*/apply_updates = yes/' "$ycfg" 2>/dev/null || true
                sed -i 's/^download_updates.*/download_updates = yes/' "$ycfg" 2>/dev/null || true
            fi
            _service_enable_start yum-cron >/dev/null 2>&1 || true
            local note="服务已启用（不自动重启）"
            [ "${OS_VERSION_ID%%.*}" = "7" ] && note="注意：CentOS 7 官方无 updateinfo 安全元数据，需人工定期 yum update"
            _report_record "13. 无人值守安全更新" "未配置" "yum-cron (security / 禁重启)" "$note"
            ;;
        pacman)
            _report_record "13. 无人值守安全更新" "滚动发行版" "安全跳过" "建议定期人工 pacman -Syu"
            ;;
        apk)
            if [ "$ALLOW_ALPINE_AUTO_UPGRADE" -eq 1 ]; then
                local acron="/etc/periodic/weekly/vps-harden-apk-upgrade"
                mkdir -p /etc/periodic/weekly
                _backup_file "$acron"
                printf '#!/bin/sh\napk update --no-progress >/dev/null 2>&1 && apk upgrade --no-progress >/dev/null 2>&1 || true\n' > "$acron"
                chmod 755 "$acron"
                _service_enable_start crond >/dev/null 2>&1 || true
                _report_record "13. 无人值守安全更新" "未配置" "Alpine 每周 apk upgrade（禁重启）" "已启用 crond"
            else
                _report_record "13. 无人值守安全更新" "未配置" "Alpine 默认跳过" "无独立安全源（可加 --allow-alpine-auto-upgrade）"
            fi
            ;;
        *)
            _report_record "13. 无人值守安全更新" "未配置" "暂未适配自动更新 (${PKG_MGR})" "建议人工维护"
            ;;
    esac
}

# ==============================================================================
# 第 14 项：公网 IP 纯净度与合规校验核验（只读，输出已清洗控制字符）
# ==============================================================================

_step14_ip_check() {
    _log_section "14. 公网 IP 纯净度与合规校验核验"
    [ "$SKIP_CHECK" -eq 1 ] && { _report_record "14. 公网 IP 纯净度体检" "未体检" "已跳过" "在线报告：https://vpsding.com/ip/"; return 0; }
    [ "$DRY_RUN" -eq 1 ] && { _log_info "[模拟] 只读查询: curl -sL https://vpsding.com/check"; _report_record "14. 公网 IP 纯净度体检" "未体检" "模拟查询 vpsding.com/check" "https://vpsding.com/ip/"; return 0; }

    local out="" clean="" summary=""
    if command -v curl >/dev/null 2>&1; then
        out=$(_with_timeout 30 curl -fsSL --max-time 25 https://vpsding.com/check 2>/dev/null || true)
    elif command -v wget >/dev/null 2>&1; then
        out=$(_with_timeout 30 wget -qO- -T 25 https://vpsding.com/check 2>/dev/null || true)
    fi

    if [ -n "$out" ]; then
        clean=$(printf '%s\n' "$out" | _strip_ansi | head -n 120)
        printf '%s\n\n' "$clean"
        summary=$(printf '%s\n' "$clean" | grep -iE '(IP|ASN|原生|广播|黑名单|风险|Claude|位置|地区|国家)' | head -n 6 | awk 'NR>1{printf "；"} {printf "%s", $0} END{print ""}')
        [ -z "$summary" ] && summary="已获取体检输出"
        _report_record "14. 公网 IP 纯净度体检" "未体检" "$summary" "在线报告：https://vpsding.com/ip/"
    else
        _log_warn "外部体检接口 https://vpsding.com/check 暂时不可达。"
        _report_record "14. 公网 IP 纯净度体检" "未体检" "接口不可达" "手动访问 https://vpsding.com/ip/"
    fi
    echo "完整在线报告入口（同 /24 邻居段与 BGP 拓扑）：https://vpsding.com/ip/"
}

# ==============================================================================
# 验收报告与 ~/.ssh/config 快捷连接片段（标题/表头/内容统一输出至 stdout）
# ==============================================================================

_print_report() {
    printf '\n================================================================\n'
    printf '验收对比报告\n'
    printf '================================================================\n'
    printf '| 项目 | 修改前 | 修改后 | 实测验证结果 |\n'
    printf '| --- | --- | --- | --- |\n'
    local data=""
    if [ "$DRY_RUN" -eq 1 ]; then
        data="$REPORT_MEM_LINES"
    elif [ -f "$VH_REPORT_FILE" ]; then
        data=$(cat "$VH_REPORT_FILE" 2>/dev/null || true)
    fi
    if [ -z "$data" ]; then
        printf '| （暂无记录） | - | - | - |\n'
        return 0
    fi
    printf '%s' "$data" | awk -F"$VH_US" 'NF>=1 && $1!="" { printf "| %s | %s | %s | %s |\n", $1, $2, $3, $4 }'
}

_print_ssh_config_snippet() {
    local host_ip="${1:-<你的VPS_IP>}"
    local port="${2:-${ACTIVE_NEW_SSH_PORT:-${CURRENT_SSH_PORTS%%,*}}}"
    local user="${3:-${TARGET_SSH_USER:-root}}"
    local alias_name="${4:-myvps}"
    local id_file="${5:-~/.ssh/id_ed25519}"
    cat <<EOF

--- 可直接追加到本机 ~/.ssh/config 的快捷连接片段（不含私钥内容）---
Host ${alias_name}
    HostName ${host_ip}
    User ${user}
    Port ${port}
    IdentityFile ${id_file}
    IdentitiesOnly yes
    ServerAliveInterval 60
    ServerAliveCountMax 3
------------------------------------------------------------------
EOF
}

# ==============================================================================
# 本机客户端模式（公钥经 stdin 管道传入，零命令注入、私钥绝不离本机）
# ==============================================================================

_run_local_client() {
    _log_section "本机 SSH 客户端助手（私钥绝不离开本机）"
    [ -z "$CLIENT_TARGET" ] && CLIENT_TARGET=$(_prompt_line "请输入新 VPS 的 IP 或已配置的 SSH 别名" "")
    [ -z "$CLIENT_TARGET" ] && { _log_err "必须提供目标 VPS 地址（--target <IP或别名>）。"; exit 1; }
    if [ "$NON_INTERACTIVE" -eq 0 ] && [ -r /dev/tty ]; then
        CLIENT_USER=$(_prompt_line "请输入初始登录用户名" "$CLIENT_USER")
        CLIENT_PORT=$(_prompt_line "请输入当前 SSH 端口" "$CLIENT_PORT")
        CLIENT_ALIAS=$(_prompt_line "请输入一键直连别名" "$CLIENT_ALIAS")
    fi

    local ssh_dir="${HOME}/.ssh"
    mkdir -p "$ssh_dir"
    chmod 700 "$ssh_dir" 2>/dev/null || true

    local key_path="${CLIENT_KEY_PATH:-${ssh_dir}/id_ed25519}"
    if [ ! -f "${key_path}.pub" ]; then
        _log_info "本机未找到 ${key_path}.pub，准备在本地生成 Ed25519 密钥对..."
        _log_warn "强烈建议设置 passphrase 并托管到 1Password 等密码管理器！"
        if [ "$DRY_RUN" -eq 1 ]; then
            _log_info "[模拟] ssh-keygen -t ed25519 -f ${key_path} -C vps-${CLIENT_ALIAS}"
            _log_info "[模拟] 上传公钥 ${key_path}.pub → ${CLIENT_USER}@${CLIENT_TARGET}:${CLIENT_PORT}（stdin 管道）"
            _print_ssh_config_snippet "$CLIENT_TARGET" "${CLIENT_NEW_PORT:-$CLIENT_PORT}" "$CLIENT_USER" "$CLIENT_ALIAS" "$key_path"
            return 0
        fi
        [ "$NON_INTERACTIVE" -eq 1 ] && { _log_err "非交互模式不自动生成无 passphrase 私钥，请先运行: ssh-keygen -t ed25519 -f ${key_path}"; exit 1; }
        ssh-keygen -t ed25519 -f "$key_path" -C "vps-${CLIENT_ALIAS}-$(date '+%Y%m%d')" || exit 1
        chmod 600 "$key_path" 2>/dev/null || true
        chmod 644 "${key_path}.pub" 2>/dev/null || true
    fi

    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 检测到 ${key_path}.pub，将通过 stdin 安全上传并实测免密"
        _print_ssh_config_snippet "$CLIENT_TARGET" "${CLIENT_NEW_PORT:-$CLIENT_PORT}" "$CLIENT_USER" "$CLIENT_ALIAS" "$key_path"
        return 0
    fi

    local pub_content
    pub_content=$(head -n 1 "${key_path}.pub" 2>/dev/null | tr -d '\r')
    _validate_pubkey_line "$pub_content" || { _log_err "公钥文件内容不合法: ${key_path}.pub"; exit 1; }

    if ssh -i "$key_path" -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o BatchMode=yes -o ConnectTimeout=10 -p "$CLIENT_PORT" "${CLIENT_USER}@${CLIENT_TARGET}" 'echo KEY_OK' >/dev/null 2>&1; then
        _log_ok "免密实测已通过（${CLIENT_USER}@${CLIENT_TARGET}:${CLIENT_PORT}）！"
    else
        _log_info "正在仅上传 .pub 公钥到远端 authorized_keys（私钥留在本机）..."
        if command -v ssh-copy-id >/dev/null 2>&1; then
            ssh-copy-id -i "${key_path}.pub" -p "$CLIENT_PORT" "${CLIENT_USER}@${CLIENT_TARGET}" || exit 1
        else
            # 经 stdin 管道传入，严禁把公钥拼接进远端命令行
            printf '%s\n' "$pub_content" | ssh -p "$CLIENT_PORT" "${CLIENT_USER}@${CLIENT_TARGET}" \
                'umask 077; mkdir -p ~/.ssh && chmod 700 ~/.ssh && touch ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys && IFS= read -r k && [ -n "$k" ] && (grep -Fxq -- "$k" ~/.ssh/authorized_keys || printf "%s\n" "$k" >> ~/.ssh/authorized_keys)' || exit 1
        fi
        ssh -i "$key_path" -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o BatchMode=yes -o ConnectTimeout=10 -p "$CLIENT_PORT" "${CLIENT_USER}@${CLIENT_TARGET}" 'echo KEY_OK' >/dev/null 2>&1 \
            || { _log_err "免密实测失败！请勿禁用密码登录，先检查远端权限与 sshd 日志。"; exit 1; }
        _log_ok "免密实测成功！可放心运行加固脚本（可带 --pubkey-verified）。"
    fi

    if [ -n "$CLIENT_NEW_PORT" ]; then
        ssh -i "$key_path" -o PasswordAuthentication=no -o KbdInteractiveAuthentication=no -o BatchMode=yes -o ConnectTimeout=10 -p "$CLIENT_NEW_PORT" "${CLIENT_USER}@${CLIENT_TARGET}" 'echo NEW_PORT_OK' >/dev/null 2>&1 \
            || { _log_err "新端口 ${CLIENT_NEW_PORT} 实测失败，请勿关闭旧端口 ${CLIENT_PORT}！"; exit 1; }
        _log_ok "新端口 ${CLIENT_NEW_PORT} + 私钥实测成功！"
        if [ "$CLIENT_CHECK_OLD_PORT" -eq 1 ] && [ "$CLIENT_PORT" != "$CLIENT_NEW_PORT" ]; then
            if ssh -o BatchMode=yes -o ConnectTimeout=5 -p "$CLIENT_PORT" "${CLIENT_USER}@${CLIENT_TARGET}" 'exit 0' >/dev/null 2>&1; then
                _log_warn "旧端口 ${CLIENT_PORT} 仍可连通，请确认是否已完成 confirm-ssh。"
            else
                _log_ok "已验证旧端口 ${CLIENT_PORT} 已拒绝连接！"
            fi
        fi
    fi

    _print_ssh_config_snippet "$CLIENT_TARGET" "${CLIENT_NEW_PORT:-$CLIENT_PORT}" "$CLIENT_USER" "$CLIENT_ALIAS" "$key_path"
}

# ==============================================================================
# 快捷呼出命令 (vpsh) 安装/卸载与交互式安全自更新
# ==============================================================================

_self_script_path() {
    readlink -f "$0" 2>/dev/null || realpath "$0" 2>/dev/null || printf '%s' "$0"
}

_fix_bin_selinux() {
    local target="$1"
    [ -e "$target" ] && command -v getenforce >/dev/null 2>&1 || return 0
    local m
    m=$(getenforce 2>/dev/null || true)
    case "$m" in
        Enforcing|Permissive)
            restorecon -F "$target" >/dev/null 2>&1 || chcon -t bin_t "$target" >/dev/null 2>&1 || true ;;
    esac
}

_install_shortcut() {
    local self_path
    self_path="$(_self_script_path)"
    if [ ! -f "$self_path" ]; then
        _log_err "无法定位当前脚本文件，请先下载保存成文件再运行 install。"
        return 1
    fi
    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 安装快捷呼出命令: ${VH_SHORTCUT_PATH} (来源: ${self_path})"
        return 0
    fi
    if [ "$(id -u)" -ne 0 ]; then
        _log_err "安装 ${VH_SHORTCUT_PATH} 需要 root 权限。"
        return 1
    fi
    mkdir -p "$(dirname "$VH_SHORTCUT_PATH")"
    if [ "$self_path" = "$VH_SHORTCUT_PATH" ]; then
        chmod 755 "$VH_SHORTCUT_PATH"
        _fix_bin_selinux "$VH_SHORTCUT_PATH"
        _log_ok "快捷命令 ${VH_SHORTCUT_NAME} 已就绪：${VH_SHORTCUT_PATH}"
        return 0
    fi
    local tmp="${VH_SHORTCUT_PATH}.tmp.$$"
    cp -f "$self_path" "$tmp" && chmod 755 "$tmp" && mv -f "$tmp" "$VH_SHORTCUT_PATH" || { rm -f "$tmp"; _log_err "安装快捷命令失败"; return 1; }
    _fix_bin_selinux "$VH_SHORTCUT_PATH"
    _log_ok "快捷命令已安装！以后在任意目录直接输入 ${VH_SHORTCUT_NAME} 即可呼出本面板。"
}

_uninstall_shortcut() {
    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 移除快捷呼出命令: ${VH_SHORTCUT_PATH}"
        return 0
    fi
    if [ "$(id -u)" -ne 0 ]; then
        _log_err "卸载 ${VH_SHORTCUT_PATH} 需要 root 权限。"
        return 1
    fi
    if [ ! -e "$VH_SHORTCUT_PATH" ]; then
        _log_info "当前未安装快捷命令 ${VH_SHORTCUT_PATH}。"
        return 0
    fi
    if [ "$NON_INTERACTIVE" -eq 0 ] && ! _prompt_yn "确认移除快捷呼出命令 ${VH_SHORTCUT_PATH}？（不会删除历史备份记录）" "n"; then
        _log_info "已取消卸载。"
        return 0
    fi
    rm -f "$VH_SHORTCUT_PATH" && _log_ok "已移除 ${VH_SHORTCUT_PATH}。"
}

_sha256_short() {
    local f="$1"
    if command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$f" 2>/dev/null | awk '{print substr($1,1,12)}'
    elif command -v openssl >/dev/null 2>&1; then
        openssl dgst -sha256 "$f" 2>/dev/null | awk '{print substr($NF,1,12)}'
    else
        echo "未知"
    fi
}

_download_to_file() {
    local url="$1" dst="$2"
    if command -v curl >/dev/null 2>&1; then
        _with_timeout 60 curl -fsSL --connect-timeout 10 --max-time 55 -o "$dst" "$url" && [ -s "$dst" ] && return 0
    fi
    if command -v wget >/dev/null 2>&1; then
        (_with_timeout 60 wget -q -T 25 -O "$dst" "$url" || _with_timeout 60 wget -q -O "$dst" "$url") && [ -s "$dst" ] && return 0
    fi
    return 1
}

_update_script() {
    _log_section "交互式检查并更新脚本 (${VH_SHORTCUT_NAME} / vps_harden.sh)"
    local self_path
    self_path="$(_self_script_path)"
    if [ ! -f "$self_path" ]; then
        _log_err "无法定位当前运行文件路径，请先下载保存为文件后再更新。"
        return 1
    fi
    case "$VH_UPDATE_URL" in
        https://*) ;;
        *)
            _log_err "安全拦截：更新地址必须使用 https://（当前: ${VH_UPDATE_URL}）"
            return 1 ;;
    esac
    case "$VH_UPDATE_URL" in
        https://raw.githubusercontent.com/pickarm/bash/*) ;;
        *)
            _log_warn "检测到自定义更新源：${VH_UPDATE_URL}"
            if [ "$NON_INTERACTIVE" -eq 1 ] || ! _prompt_yn "非默认官方仓库地址，确认继续从该源拉取更新吗？" "n"; then
                _log_info "已取消更新。"
                return 1
            fi ;;
    esac
    if [ "$DRY_RUN" -eq 1 ]; then
        _log_info "[模拟] 从 ${VH_UPDATE_URL} 下载校验并更新 ${self_path} 及 ${VH_SHORTCUT_PATH}"
        return 0
    fi
    local self_dir
    self_dir="$(dirname "$self_path")"
    if [ "$(id -u)" -ne 0 ] && { [ ! -w "$self_path" ] || [ ! -w "$self_dir" ]; }; then
        _log_err "没有写入 ${self_path} 或其目录 ${self_dir} 的权限，请使用 root/sudo 运行。"
        return 1
    fi

    local tmp
    tmp=$(mktemp /tmp/vpsh_update.XXXXXX 2>/dev/null) || { _log_err "创建临时文件失败"; return 1; }
    _log_info "正在从远端拉取最新版本并校验..."
    if ! _download_to_file "$VH_UPDATE_URL" "$tmp"; then
        rm -f "$tmp"
        _log_err "下载更新失败，请检查网络连接或 GitHub 访问状态。"
        return 1
    fi

    local bytes cr_cnt remote_ver local_hash remote_hash
    bytes=$(wc -c < "$tmp" 2>/dev/null | tr -cd '0-9')
    cr_cnt=$(tr -cd '\r' < "$tmp" 2>/dev/null | wc -c | tr -cd '0-9')
    if [ "${bytes:-0}" -lt 10000 ] || [ "${cr_cnt:-0}" -ne 0 ] || ! grep -q '^VH_VERSION=' "$tmp" 2>/dev/null || ! grep -q 'vps_harden\.sh' "$tmp" 2>/dev/null; then
        rm -f "$tmp"
        _log_err "远端文件完整性校验未通过（体积异常、含 CRLF 或缺少脚本标识），已安全放弃更新！"
        return 1
    fi
    if ! bash -n "$tmp" >/dev/null 2>&1; then
        rm -f "$tmp"
        _log_err "远端脚本语法检查未通过（bash -n 失败），已安全放弃更新！"
        return 1
    fi

    remote_ver=$(awk -F'"' '/^VH_VERSION="/{print $2; exit}' "$tmp" 2>/dev/null || echo "未知")
    local_hash=$(_sha256_short "$self_path")
    remote_hash=$(_sha256_short "$tmp")
    echo "  当前版本 : v${VH_VERSION}  (sha256: ${local_hash})"
    echo "  远端版本 : v${remote_ver}  (sha256: ${remote_hash})"

    if [ "$remote_ver" = "$VH_VERSION" ] && [ "$local_hash" = "$remote_hash" ] && [ "$local_hash" != "未知" ]; then
        _log_ok "当前已经是最新版本，无需更新。"
        if [ "$NON_INTERACTIVE" -eq 1 ] || ! _prompt_yn "是否仍要强制重新覆盖安装？" "n"; then
            rm -f "$tmp"
            return 0
        fi
    else
        if [ "$NON_INTERACTIVE" -eq 0 ] && ! _prompt_yn "校验通过！确认更新到 v${remote_ver} 吗？（自动备份旧版脚本）" "y"; then
            rm -f "$tmp"
            _log_info "已取消更新。"
            return 0
        fi
    fi

    # 独立备份旧版脚本（不覆盖 latest_backup 系统配置回滚指针）
    if [ -w "$VH_BACKUP_ROOT" ] || mkdir -p "$VH_BACKUP_ROOT" 2>/dev/null; then
        local sbk="${VH_BACKUP_ROOT}/script-v${VH_VERSION}-$(date '+%Y%m%d-%H%M%S' 2>/dev/null || echo 0).sh"
        cp -a "$self_path" "$sbk" 2>/dev/null && chmod 600 "$sbk" 2>/dev/null && _log_info "已备份旧版脚本至: ${sbk}"
    fi

    local dst_tmp="${self_path}.upd.$$"
    cp -f "$tmp" "$dst_tmp" && chmod 755 "$dst_tmp" && mv -f "$dst_tmp" "$self_path" || { rm -f "$tmp" "$dst_tmp"; _log_err "替换脚本失败！"; return 1; }
    _fix_bin_selinux "$self_path"

    if [ -e "$VH_SHORTCUT_PATH" ] && [ "$(readlink -f "$VH_SHORTCUT_PATH" 2>/dev/null || echo "")" != "$self_path" ]; then
        local sc_tmp="${VH_SHORTCUT_PATH}.upd.$$"
        if cp -f "$tmp" "$sc_tmp" && chmod 755 "$sc_tmp" && mv -f "$sc_tmp" "$VH_SHORTCUT_PATH"; then
            _fix_bin_selinux "$VH_SHORTCUT_PATH"
        else
            rm -f "$sc_tmp" "$tmp"
            _log_warn "主脚本已更新至 v${remote_ver}，但同步快捷命令 ${VH_SHORTCUT_PATH} 失败，请手动执行 ${VH_SHORTCUT_NAME} install！"
            return 1
        fi
    fi
    rm -f "$tmp"
    _log_ok "脚本已成功更新至 v${remote_ver}！"

    if [ "$MODE" = "menu" ] && [ "$NON_INTERACTIVE" -eq 0 ] && _prompt_yn "是否立即重新加载进入新版 ${VH_SHORTCUT_NAME} 面板？" "y"; then
        exec bash "$self_path" menu
    fi
    return 0
}

# ==============================================================================
# 一键放行 / 管理防火墙端口 & 交互式子菜单（对齐 vasma 体验）
# ==============================================================================

_expand_port_specs() {
    # 支持: 443 | 443/tcp | 443/udp | 443/both | 80,443 | 20000-50000/udp | 30000:40000/udp
    # 输出每行: PORT_DASH<TAB>PROTO（严格校验 1..65535 且 start <= end）
    local raw="$1" tok p pr s e
    for tok in $(_parse_allow_ports "$raw"); do
        p="$tok"; pr="tcp"
        if [[ "$tok" == */* ]]; then
            p="${tok%%/*}"
            pr="${tok##*/}"
            pr="${pr,,}"
        fi
        p="${p//:/-}"
        if [[ "$p" == *-* ]]; then
            s="${p%%-*}"; e="${p##*-}"
            _is_valid_port "$s" && _is_valid_port "$e" && [ "$s" -le "$e" ] || continue
        else
            _is_valid_port "$p" || continue
        fi
        case "$pr" in
            tcp|udp) printf '%s\t%s\n' "$p" "$pr" ;;
            both|all|tcp+udp) printf '%s\ttcp\n%s\tudp\n' "$p" "$p" ;;
        esac
    done
}

_port_spec_contains() {
    # 判断端口段/单端口 spec ($1) 是否包含单个端口 port ($2)
    local spec="$1" target="$2" s e
    _is_valid_port "$target" || return 1
    if [[ "$spec" == *-* ]]; then
        s="${spec%%-*}"; e="${spec##*-}"
        _is_int "$s" && _is_int "$e" && [ "$target" -ge "$s" ] && [ "$target" -le "$e" ]
    else
        [ "$spec" = "$target" ]
    fi
}

_is_protected_ssh_port() {
    local check_p="$1" check_pr="$2"
    [ "$check_pr" != "tcp" ] && return 1
    local sess_p sp
    sess_p=$(_get_current_session_port)
    [ -n "$sess_p" ] && _port_spec_contains "$check_p" "$sess_p" && return 0
    for sp in $(printf '%s,%s' "$CURRENT_SSH_PORTS" "$ACTIVE_NEW_SSH_PORT" | tr ',' ' '); do
        [ -n "$sp" ] && _port_spec_contains "$check_p" "$sp" && return 0
    done
    return 1
}

_ensure_fw_ready_for_port_ops() {
    if [ "$IS_CONTAINER" -eq 1 ]; then
        _log_warn "检测到容器环境（${VIRT_TYPE}），通常无独立防火墙内核权限，跳过。"
        return 1
    fi
    _detect_firewall
    if [ "$FW_TYPE" != "none" ]; then
        return 0
    fi
    _log_warn "当前尚未启用系统防火墙，首次一键放行前需先安全启用防火墙（会先自动放行全部 SSH 端口）。"
    if [ "$NON_INTERACTIVE" -eq 0 ] && ! _prompt_yn "立即初始化并启用防火墙（自动保留 SSH 及当前公网监听端口）吗？" "y"; then
        return 1
    fi
    _step7_firewall
    _detect_firewall
    [ "$FW_TYPE" != "none" ]
}

_quick_allow_specs() {
    local spec="$1"
    [ -n "$spec" ] || { _log_warn "未输入有效端口。"; return 1; }
    local expanded
    expanded=$(_expand_port_specs "$spec")
    [ -n "$expanded" ] || { _log_err "未解析到合法端口（示例：443、80/tcp,443/both、20000-50000/udp）。"; return 1; }

    _ensure_fw_ready_for_port_ops || return 1
    if [ "$DRY_RUN" -eq 0 ]; then
        [ -n "$VH_BACKUP_DIR" ] || _init_backup
        _snapshot_firewall
        _write_rollback_meta
    fi

    local p pr ok=0 fail=0
    while IFS=$'\t' read -r p pr || [ -n "$p" ]; do
        [ -n "$p" ] || continue
        if _fw_open_port "$p" "$pr"; then
            _log_ok "已放行: ${p}/${pr}"
            ok=$((ok + 1))
        else
            _log_warn "放行失败: ${p}/${pr}"
            fail=$((fail + 1))
        fi
    done <<< "$expanded"
    _fw_reload_active >/dev/null 2>&1 || true
    _log_ok "完成：成功 ${ok} 条，失败 ${fail} 条（防火墙: ${FW_TYPE}）。"
}

_quick_allow_all_listening() {
    _detect_ssh_env
    local excl="$CURRENT_SSH_PORTS"
    [ -n "$ACTIVE_NEW_SSH_PORT" ] && excl="${excl},${ACTIVE_NEW_SSH_PORT}"
    local raw lp lpr lsrc list=""
    raw=$(_discover_public_listening_ports "$excl")
    if [ -z "$raw" ]; then
        _log_info "未检测到除 SSH 外的其他公网监听或 NAT/nft 重定向端口。"
        return 0
    fi
    echo "检测到以下非 SSH 公网监听 / NAT 重定向端口（含八合一节点与跳跃端口段）："
    while IFS=$'\t' read -r lp lpr lsrc || [ -n "$lp" ]; do
        [ -n "$lp" ] || continue
        printf '  - %s/%s  (%s)\n' "$lp" "$lpr" "$lsrc"
        list="${list:+${list},}${lp}/${lpr}"
    done <<< "$raw"
    if [ "$NON_INTERACTIVE" -eq 0 ] && [ "$DRY_RUN" -eq 0 ] && ! _prompt_yn "确认一键全部放行上述端口吗？" "y"; then
        _log_info "已取消。"
        return 0
    fi
    _quick_allow_specs "$list"
}

_quick_close_specs() {
    local spec="$1"
    _detect_firewall
    [ "$FW_TYPE" = "none" ] && { _log_warn "当前未启用任何受管防火墙，无需移除。"; return 0; }
    local expanded
    expanded=$(_expand_port_specs "$spec")
    [ -n "$expanded" ] || { _log_err "未解析到合法端口。"; return 1; }

    if [ "$DRY_RUN" -eq 0 ]; then
        [ -n "$VH_BACKUP_DIR" ] || _init_backup
        _snapshot_firewall
        _write_rollback_meta
    fi

    local p pr
    while IFS=$'\t' read -r p pr || [ -n "$p" ]; do
        [ -n "$p" ] || continue
        if _is_protected_ssh_port "$p" "$pr"; then
            _log_err "安全拦截：${p}/tcp 包含当前受保护 SSH 端口，禁止在此处一键关闭！"
            continue
        fi
        if _fw_close_port "$p" "$pr"; then
            _log_ok "已移除放行: ${p}/${pr}"
        fi
    done <<< "$expanded"
    _fw_reload_active >/dev/null 2>&1 || true
}

_show_firewall_status() {
    _detect_firewall
    echo "--- 当前防火墙状态 (${FW_TYPE}) ---"
    case "$FW_TYPE" in
        ufw)       ufw status verbose 2>/dev/null || true ;;
        firewalld) firewall-cmd --zone="$FW_ZONE" --list-all 2>/dev/null || true ;;
        nftables)  nft list table inet vps_harden 2>/dev/null || nft list ruleset 2>/dev/null | head -n 60 || true ;;
        iptables)  iptables -S INPUT 2>/dev/null || true; ip6tables -S INPUT 2>/dev/null | head -n 20 || true ;;
        *)         echo "  （当前未启用受管防火墙）" ;;
    esac
    echo ""
    echo "--- 当前公网监听与 NAT/nft 重定向端口 ---"
    local raw
    raw=$(_discover_public_listening_ports "")
    if [ -n "$raw" ]; then
        printf '%s\n' "$raw" | awk -F'\t' '{printf "  - %-14s %-4s (%s)\n", $1, $2, $3}'
    else
        echo "  （未检测到对外监听端口）"
    fi
}

_menu_pause() {
    [ "$NON_INTERACTIVE" -eq 1 ] && return 0
    [ -r /dev/tty ] || return 0
    printf '\n按回车返回菜单...' >&2
    IFS= read -r _ </dev/tty || true
}

_menu_ports() {
    while true; do
        _detect_env
        local excl="$CURRENT_SSH_PORTS" cnt=0
        cnt=$(_discover_public_listening_ports "$excl" | awk 'NF{c++} END{print c+0}')
        printf '\n%b================================================================%b\n' "$BOLD" "$NC"
        printf '%b一键放行 / 管理防火墙端口%b  (当前: %s | SSH 保护: %s | 待放/监听: %s 条)\n' "$BOLD" "$NC" "$FW_TYPE" "$CURRENT_SSH_PORTS" "$cnt"
        printf '%b----------------------------------------------------------------%b\n' "$CYAN" "$NC"
        echo "  [1] 一键自动放行全部公网监听 + 八合一 NAT/nft 跳跃端口段"
        echo "  [2] 手动一键放行端口/端口段（如 443、80,443/both、20000-50000/udp）"
        echo "  [3] 一键关闭/移除已放行端口（自动保护 SSH 端口防锁死）"
        echo "  [4] 查看当前防火墙规则与公网监听端口对比"
        echo "  [5] 按向导初始化/重配防火墙（第 7 项）"
        echo "  [0] 返回主菜单"
        echo "  提示：如需禁用 SSH 22 端口，请回主菜单选 [6] → [3]（联动关闭监听 + 移除防火墙 + 更新 Fail2ban）"
        local c
        c=$(_prompt_line "请选择操作编号 [0-5]" "1")
        case "$c" in
            1) VH_BACKUP_DIR=""; _quick_allow_all_listening; _menu_pause ;;
            2)
                local pspec
                pspec=$(_prompt_line "请输入要放行的端口/范围（多个用逗号分隔，如 80/tcp,443/both,20000-50000/udp）" "")
                [ -n "$pspec" ] && { VH_BACKUP_DIR=""; _quick_allow_specs "$pspec"; }
                _menu_pause ;;
            3)
                local rspec
                rspec=$(_prompt_line "请输入要移除放行的端口/范围（如 8080/tcp 或 30000-40000/udp）" "")
                [ -n "$rspec" ] && { VH_BACKUP_DIR=""; _quick_close_specs "$rspec"; }
                _menu_pause ;;
            4) _show_firewall_status; _menu_pause ;;
            5) [ "$DRY_RUN" -eq 0 ] && _init_backup; _step7_firewall; _menu_pause ;;
            0|q|Q) return 0 ;;
            *) _log_warn "无效选项: ${c}" ;;
        esac
    done
}

_menu_ssh() {
    while true; do
        _detect_ssh_env
        local ph="未切换"
        [ -f "$VH_STATE_FILE" ] && ph=$(awk -F= '$1=="SSH_PHASE"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || echo "未切换")
        printf '\n%b================================================================%b\n' "$BOLD" "$NC"
        printf '%bSSH 安全加固子菜单%b  (当前端口: %s | socket=%s | 阶段: %s)\n' "$BOLD" "$NC" "$CURRENT_SSH_PORTS" "$SSH_SOCKET_ACTIVE" "${ph:-无}"
        printf '%b----------------------------------------------------------------%b\n' "$CYAN" "$NC"
        echo "  [1] 检查/粘贴本地公钥并加固 ~/.ssh 权限（700/600）"
        echo "  [2] 启用高位 SSH 端口（两阶段过渡，可选【保留密码】或【仅密钥】）"
        echo "  [3] 禁用 22 端口（按所选方式收口：保留密码 或 关闭密码）"
        echo "  [4] 单独开启 / 关闭 SSH 密码登录（关闭前强制校验有效公钥）"
        echo "  [5] 打印本机 ~/.ssh/config 快捷连接片段"
        echo "  [0] 返回主菜单"
        local c
        c=$(_prompt_line "请选择操作编号 [0-5]" "0")
        case "$c" in
            1) [ "$DRY_RUN" -eq 0 ] && _init_backup; _step4_ssh_pubkey; _step5_verify_key_gate; _menu_pause ;;
            2)
                [ "$DRY_RUN" -eq 0 ] && _init_backup
                local amode
                amode=$(_prompt_line "请选择新端口认证方式：1=保留密码登录（无需公钥），2=禁用密码登录（仅密钥免密）" "1")
                if [ "$amode" = "1" ]; then
                    KEEP_PASSWORD_AUTH=1; KEEP_PASSWORD_EXPLICIT=1; SSH_GATE_PASSED=1
                else
                    KEEP_PASSWORD_AUTH=0; KEEP_PASSWORD_EXPLICIT=1
                    _step4_ssh_pubkey; _step5_verify_key_gate
                fi
                _step6_ssh_harden_phase_a
                _menu_pause ;;
            3) _disable_22_and_finalize_ssh; _menu_pause ;;
            4) _menu_toggle_ssh_password; _menu_pause ;;
            5) _print_ssh_config_snippet "<你的VPS_IP>" "${ACTIVE_NEW_SSH_PORT:-${CURRENT_SSH_PORTS%%,*}}" "$TARGET_SSH_USER" "myvps"; _menu_pause ;;
            0|q|Q) return 0 ;;
            *) _log_warn "无效选项: ${c}" ;;
        esac
    done
}

_menu_fail2ban() {
    while true; do
        printf '\n%b================================================================%b\n' "$BOLD" "$NC"
        printf '%bFail2ban 防爆破管理%b\n' "$BOLD" "$NC"
        printf '%b----------------------------------------------------------------%b\n' "$CYAN" "$NC"
        echo "  [1] 安装并配置 Fail2ban（sshd 自动匹配当前端口）"
        echo "  [2] 查看 sshd 防爆破状态与已封禁 IP"
        echo "  [3] 手动解封指定 IP"
        echo "  [0] 返回主菜单"
        local c
        c=$(_prompt_line "请选择操作编号 [0-3]" "2")
        case "$c" in
            1) [ "$DRY_RUN" -eq 0 ] && _init_backup; _step8_fail2ban; _menu_pause ;;
            2)
                if command -v fail2ban-client >/dev/null 2>&1; then fail2ban-client status sshd 2>&1 || true
                else _log_warn "尚未安装 fail2ban。"; fi
                _menu_pause ;;
            3)
                local ip
                ip=$(_prompt_line "请输入要解封的 IP" "")
                [ -n "$ip" ] && command -v fail2ban-client >/dev/null 2>&1 && { fail2ban-client set sshd unbanip "$ip" || true; }
                _menu_pause ;;
            0|q|Q) return 0 ;;
            *) _log_warn "无效选项: ${c}" ;;
        esac
    done
}

_run_apply_wizard() {
    _report_reset
    [ "$DRY_RUN" -eq 0 ] && _init_backup

    _should_run_step 1  && _ask_step 1  "新鸡安全基线只读审计" "检查 authorized_keys 指纹、计划任务、自定义自启服务与监听端口（纯只读不改文件）" "y" && _step1_audit
    _should_run_step 2  && _ask_step 2  "系统更新与基础工具安装" "使用 ${PKG_MGR} 非交互更新软件包，并补齐 curl/wget/git/htop/tmux/unzip/lsof/jq" "y" && _step2_update_and_tools
    _should_run_step 3  && _ask_step 3  "时区与 NTP 时钟同步" "将时区设为 ${TARGET_TIMEZONE} 并启用 chrony 或 systemd-timesyncd（容器环境自动跳过校时）" "y" && _step3_timezone_ntp
    _should_run_step 4  && _ask_step 4  "SSH 公钥检查与权限加固" "检查用户 ${TARGET_SSH_USER} 的 authorized_keys（绝不触碰或上传私钥）并收紧 700/600 权限" "y" && _step4_ssh_pubkey
    _should_run_step 5  && _ask_step 5  "私钥免密实测硬闸门" "核验你是否已在本地实测免密登录成功，未通过前绝不修改 SSH 或禁密码" "y" && _step5_verify_key_gate
    _should_run_step 6  && _ask_step 6  "修改高位 SSH 端口 + 禁密码" "两阶段过渡（先保留旧端口再加开 20000-60000 新端口），实测新端口成功后再收口禁密码" "y" && _step6_ssh_harden_phase_a
    _should_run_step 7  && _ask_step 7  "防火墙自适应配置" "启用默认拒入站/允出站，自动放行 SSH 及当前公网监听/NAT 跳跃端口（含八合一节点）" "y" && _step7_firewall
    _should_run_step 8  && _ask_step 8  "Fail2ban 防爆破" "安装并启用 [sshd] 防爆破（4 次失败封 2 小时，自动匹配当前 SSH 端口与防火墙后端）" "y" && _step8_fail2ban
    _should_run_step 9  && _ask_step 9  "内存保底 (ZRAM/Swap)" "按当前内存 ${MEM_TOTAL_MB}MB / 余盘 ${DISK_AVAIL_MB}MB / Swap ${SWAP_TOTAL_MB}MB 自适应配置 ZRAM 或 /swapfile" "y" && _step9_memory_swap
    _should_run_step 10 && _ask_step 10 "journald 日志容量限制" "限制系统日志最大 50M/100M 并保留 14 天，防止小盘爆盘" "y" && _step10_journald
    _should_run_step 11 && _ask_step 11 "开启原生 BBR + fq" "内核支持时开启原生 BBR 拥塞控制与 fq 队列并持久化（不换魔改内核）" "y" && _step11_bbr
    _should_run_step 12 && _ask_step 12 "TCP 跨国线路深度调优" "按内存 ${MEM_TOTAL_MB}MB 动态选择缓冲档位并开启 tcp_mtu_probing/slow_start_after_idle=0 等" "y" && _step12_tcp_tuning
    _should_run_step 13 && _ask_step 13 "无人值守安全更新" "仅自动应用安全补丁、清理无用依赖，明确禁止半夜自动重启" "y" && _step13_unattended_upgrades
    _should_run_step 14 && _ask_step 14 "公网 IP 纯净度体检" "只读查询 vpsding.com/check 汇总出口风险并附在线报告入口（不执行远端脚本）" "y" && _step14_ip_check

    _print_report
    _print_ssh_config_snippet "<你的VPS_IP>" "${ACTIVE_NEW_SSH_PORT:-${CURRENT_SSH_PORTS%%,*}}" "$TARGET_SSH_USER" "myvps"
    if [ "$DRY_RUN" -eq 0 ] && [ -n "$VH_BACKUP_DIR" ]; then
        echo ""
        _log_ok "本次备份目录: ${VH_BACKUP_DIR}"
        _log_info "查看历史备份: ${VH_SHORTCUT_NAME} rollback --list"
        _log_info "回滚本次改动: ${VH_SHORTCUT_NAME} rollback \"${VH_BACKUP_DIR}\""
    fi
}

_main_menu() {
    while true; do
        _detect_env
        local cur_cc f2b_st sc_st
        cur_cc=$(_sysctl_get net.ipv4.tcp_congestion_control)
        f2b_st="未启用"
        command -v fail2ban-client >/dev/null 2>&1 && fail2ban-client status sshd >/dev/null 2>&1 && f2b_st="运行中"
        [ -x "$VH_SHORTCUT_PATH" ] && sc_st="已安装 (${VH_SHORTCUT_NAME})" || sc_st="未安装（选 16 安装）"

        printf '\n%b================================================================%b\n' "$BOLD" "$NC"
        printf '%b   VPS 安全加固与网络优化交互面板  v%s  (呼出命令: %s)%b\n' "$BOLD" "$VH_VERSION" "$VH_SHORTCUT_NAME" "$NC"
        printf '%b----------------------------------------------------------------%b\n' "$CYAN" "$NC"
        printf '  系统/内核 : %s | %s (%s)\n' "$OS_PRETTY" "$KERNEL_VER" "$VIRT_TYPE"
        printf '  硬件/磁盘 : %s核 / 内存 %sMB / Swap %sMB / 余盘 %sMB\n' "$CPU_CORES" "$MEM_TOTAL_MB" "$SWAP_TOTAL_MB" "$DISK_AVAIL_MB"
        printf '  SSH/防火墙: 端口 %s (socket=%s) | 防火墙=%s\n' "$CURRENT_SSH_PORTS" "$SSH_SOCKET_ACTIVE" "$FW_TYPE"
        printf '  拥塞/防爆 : BBR=%s | Fail2ban=%s | 快捷呼出=%s\n' "${cur_cc:-?}" "$f2b_st" "$sc_st"
        local menu_ph=""
        [ -f "$VH_STATE_FILE" ] && menu_ph=$(awk -F= '$1=="SSH_PHASE"{v=$2; gsub(/^'\''|'\''$/,"",v); print v; exit}' "$VH_STATE_FILE" 2>/dev/null || true)
        if [ "$menu_ph" = "a" ] || { printf ',%s,' "$CURRENT_SSH_PORTS" | grep -q ',22,' && printf '%s' "$CURRENT_SSH_PORTS" | grep -q ','; }; then
            printf '  %b[待处理] 检测到 22 端口仍开启！实测高位端口登录后选 [6] → [3]（或运行 %s disable-22）禁用 22%b\n' "$YELLOW" "$VH_SHORTCUT_NAME" "$NC"
        fi
        printf '%b----------------------------------------------------------------%b\n' "$CYAN" "$NC"
        echo "  【向导与端口】"
        echo "   [1] 一键全流程加固向导（0→14 逐项询问）"
        echo "   [2] 只读环境侦测与安全基线审计"
        echo "   [3] 一键放行 / 管理防火墙端口（含八合一自动放行）"
        echo "  【基础与安全】"
        echo "   [4] 系统更新与基础工具安装"
        echo "   [5] 时区与 NTP 时钟同步"
        echo "   [6] SSH 安全加固（公钥 / 改高位端口 / 禁用 22 端口与禁密码）"
        echo "   [7] Fail2ban 防爆破管理（安装 / 状态 / 解封）"
        echo "  【性能与维护】"
        echo "   [8] 内存保底优化（ZRAM / Swap 自适应）"
        echo "   [9] 限制 systemd-journald 日志容量"
        echo "  [10] 开启原生 BBR + fq 队列"
        echo "  [11] TCP 跨国线路深度调优（按内存分档）"
        echo "  [12] 无人值守安全更新（禁自动重启）"
        echo "  【体检、回滚与脚本】"
        echo "  [13] 公网 IP 纯净度只读体检"
        echo "  [14] 查看验收对比报告"
        echo "  [15] 查看历史备份 / 交互一键回滚"
        echo "  [16] 安装 / 卸载快捷呼出命令（${VH_SHORTCUT_NAME}）"
        echo "  [17] 检查并交互式更新脚本"
        echo "   [0] 退出脚本"
        printf '%b================================================================%b\n' "$BOLD" "$NC"

        local choice
        choice=$(_prompt_line "请输入菜单编号 [0-17]" "")
        case "$choice" in
            1)  _run_apply_wizard; _menu_pause ;;
            2)  _step0_detect; _step1_audit; _menu_pause ;;
            3)  _menu_ports ;;
            4)  [ "$DRY_RUN" -eq 0 ] && _init_backup; _step2_update_and_tools; _menu_pause ;;
            5)  [ "$DRY_RUN" -eq 0 ] && _init_backup; _step3_timezone_ntp; _menu_pause ;;
            6)  _menu_ssh ;;
            7)  _menu_fail2ban ;;
            8)  [ "$DRY_RUN" -eq 0 ] && _init_backup; _step9_memory_swap; _menu_pause ;;
            9)  [ "$DRY_RUN" -eq 0 ] && _init_backup; _step10_journald; _menu_pause ;;
            10) [ "$DRY_RUN" -eq 0 ] && _init_backup; _step11_bbr; _menu_pause ;;
            11) [ "$DRY_RUN" -eq 0 ] && _init_backup; _step12_tcp_tuning; _menu_pause ;;
            12) [ "$DRY_RUN" -eq 0 ] && _init_backup; _step13_unattended_upgrades; _menu_pause ;;
            13) _step14_ip_check; _menu_pause ;;
            14) _print_report; _menu_pause ;;
            15) _do_rollback ""; _menu_pause ;;
            16)
                if [ -x "$VH_SHORTCUT_PATH" ]; then
                    local act
                    act=$(_prompt_line "检测到已安装 ${VH_SHORTCUT_NAME}：输入 1 重新覆盖安装，2 卸载，0 取消" "0")
                    [ "$act" = "1" ] && _install_shortcut
                    [ "$act" = "2" ] && _uninstall_shortcut
                else
                    _install_shortcut
                fi
                _menu_pause ;;
            17) _update_script; _menu_pause ;;
            0|q|Q|exit) _log_info "已退出。随时输入 ${VH_SHORTCUT_NAME} 可再次呼出！"; return 0 ;;
            *) _log_warn "无效选项: ${choice}（请输入 0-17）" ;;
        esac
    done
}

# ==============================================================================
# 参数解析与入口（防缺参死循环、支持 --opt=val）
# ==============================================================================

_usage() {
    cat <<EOF
用法: ${VH_SHORTCUT_NAME} [模式] [选项]   （或 bash vps_harden.sh [模式] [选项]）

模式:
  menu             （交互终端无参数默认）纯交互式编号主菜单面板
  apply            0→14 完整安全加固与优化（可逐项询问）
  audit            0+1 只读环境侦测与安全基线审计（零修改）
  ports            进入一键放行 / 管理防火墙端口子菜单
  allow <列表>     命令行一键放行端口/端口段（如 80/tcp,443/both,20000-50000/udp）
  allow-listening  命令行一键自动放行当前公网监听与 NAT/nft 跳跃端口段
  confirm-ssh      本地实测「新端口+私钥」成功后，禁用旧端口（22）并禁密码
  disable-22       同 confirm-ssh：禁用 22 端口并收口至高位端口（支持手工双端口场景）
  local-client     在本机电脑检查/生成 Ed25519、仅上传公钥、免密实测与配置片段
  rollback [目录|--list] 查看历史或按编号/目录完整回滚
  report           输出最近一次验收对比表
  install          安装快捷呼出命令 ${VH_SHORTCUT_PATH}
  uninstall        卸载快捷呼出命令 ${VH_SHORTCUT_PATH}
  update           交互式检查并安全更新脚本（校验/备份/可选热重载）

常用选项:
  --dry-run                    模拟预览全部步骤，不改任何文件
  --non-interactive, -y        非交互模式（仍保留无公钥不关密码/不关 22 防锁死）
  --no-step-prompt             交互模式下跳过逐步「是否执行」询问（仍保留关键安全确认）
  --auto-allow-listening       （默认）自动放行当前公网监听与 NAT/nft 重定向端口段
  --no-auto-allow-listening    关闭自动放行，仅放行 SSH 与 --allow-ports 指定端口
  --ssh-user <user>            目标 SSH 登录用户（默认 SUDO_USER 或 root）
  --ssh-port <port>            指定高位 SSH 端口（默认随机 20000-60000 空闲端口）
  --pubkey-verified            声明已在本地实测免密登录成功
  --keep-password              换高位端口及禁用 22 时保留密码登录（无需强制公钥，建议配合 Fail2ban）
  --disable-password           换高位端口及禁用 22 时显式关闭密码登录（默认，需先验证公钥）
  --disable-ssh-socket         Ubuntu 22.04+/24.04 下切换至 ssh.service
  --allow-ports <list>         额外放行端口，如 80/tcp,443/tcp,443/udp
  --timezone <tz>              指定时区（默认 Asia/Shanghai）
  --skip-ntp / --skip-update / --skip-ssh-harden / --skip-check
  --allow-alpine-auto-upgrade  Alpine 下开启每周自动升级（仍禁自动重启）
  --only <1,2,...> / --skip <1,2,...> / --no-color

local-client 选项:
  --target <ip|alias> --user <user> --port <port> --new-port <port>
  --alias <name> --key <path> --check-old-port
EOF
}

_require_opt_val() {
    local opt="$1" val="${2:-}"
    if [ -z "$val" ] || [[ "$val" == -* ]]; then
        _log_err "选项 ${opt} 缺少有效参数值（收到: '${val}'）"
        exit 1
    fi
}

_parse_args() {
    local saw_mode=0 saw_batch_opt=0
    while [ "$#" -gt 0 ]; do
        local arg="$1" val=""
        case "$arg" in
            --*=*)
                val="${arg#*=}"
                arg="${arg%%=*}"
                shift
                set -- "$arg" "$val" "$@"
                continue
                ;;
        esac
        case "$1" in
            menu|apply|audit|ports|allow-listening|local-client|rollback|report|install|uninstall|update)
                MODE="$1"; saw_mode=1; shift ;;
            allow)
                MODE="allow"; saw_mode=1; shift
                _require_opt_val "allow" "${1:-}"
                ALLOW_CLI_SPEC="$1"; shift ;;
            --menu) MODE="menu"; saw_mode=1; shift ;;
            --audit|--detect) MODE="audit"; saw_mode=1; shift ;;
            --apply) MODE="apply"; saw_mode=1; shift ;;
            confirm-ssh|disable-22) MODE="confirm-ssh"; saw_mode=1; shift ;;
            --confirm-ssh|--disable-22) MODE="confirm-ssh"; saw_mode=1; shift ;;
            --local-client|--client) MODE="local-client"; saw_mode=1; shift ;;
            --rollback)
                MODE="rollback"; saw_mode=1; shift
                [ "$#" -gt 0 ] && { [ "$1" = "--list" ] || [[ "$1" != -* ]]; } && { ROLLBACK_TARGET="$1"; shift; }
                ;;
            --dry-run) DRY_RUN=1; saw_batch_opt=1; shift ;;
            --non-interactive|-y) NON_INTERACTIVE=1; saw_batch_opt=1; shift ;;
            --no-step-prompt) STEP_PROMPT=0; saw_batch_opt=1; shift ;;
            --auto-allow-listening) AUTO_ALLOW_LISTENING=1; shift ;;
            --no-auto-allow-listening) AUTO_ALLOW_LISTENING=0; shift ;;
            --ssh-user) _require_opt_val "$1" "${2:-}"; TARGET_SSH_USER="$2"; shift 2 ;;
            --ssh-port) _require_opt_val "$1" "${2:-}"; REQUESTED_SSH_PORT="$2"; saw_batch_opt=1; shift 2 ;;
            --pubkey-verified) PUBKEY_VERIFIED=1; saw_batch_opt=1; shift ;;
            --keep-password) KEEP_PASSWORD_AUTH=1; KEEP_PASSWORD_EXPLICIT=1; saw_batch_opt=1; shift ;;
            --disable-password) KEEP_PASSWORD_AUTH=0; KEEP_PASSWORD_EXPLICIT=1; saw_batch_opt=1; shift ;;
            --disable-ssh-socket) DISABLE_SSH_SOCKET=1; shift ;;
            --allow-ports) _require_opt_val "$1" "${2:-}"; ALLOW_PORTS="$2"; saw_batch_opt=1; shift 2 ;;
            --timezone) _require_opt_val "$1" "${2:-}"; TARGET_TIMEZONE="$2"; shift 2 ;;
            --skip-ntp) SKIP_NTP=1; saw_batch_opt=1; shift ;;
            --skip-update) SKIP_UPDATE=1; saw_batch_opt=1; shift ;;
            --skip-ssh-harden) SKIP_SSH_HARDEN=1; saw_batch_opt=1; shift ;;
            --skip-check) SKIP_CHECK=1; saw_batch_opt=1; shift ;;
            --allow-alpine-auto-upgrade) ALLOW_ALPINE_AUTO_UPGRADE=1; shift ;;
            --only) _require_opt_val "$1" "${2:-}"; ONLY_STEPS="$2"; saw_batch_opt=1; shift 2 ;;
            --skip) _require_opt_val "$1" "${2:-}"; SKIP_STEPS="$2"; saw_batch_opt=1; shift 2 ;;
            --no-color) NO_COLOR=1; shift ;;
            --target) _require_opt_val "$1" "${2:-}"; CLIENT_TARGET="$2"; shift 2 ;;
            --user) _require_opt_val "$1" "${2:-}"; CLIENT_USER="$2"; shift 2 ;;
            --port) _require_opt_val "$1" "${2:-}"; CLIENT_PORT="$2"; shift 2 ;;
            --new-port) _require_opt_val "$1" "${2:-}"; CLIENT_NEW_PORT="$2"; shift 2 ;;
            --alias) _require_opt_val "$1" "${2:-}"; CLIENT_ALIAS="$2"; shift 2 ;;
            --key) _require_opt_val "$1" "${2:-}"; CLIENT_KEY_PATH="$2"; shift 2 ;;
            --check-old-port) CLIENT_CHECK_OLD_PORT=1; shift ;;
            -h|--help|help) _usage; exit 0 ;;
            -v|--version) echo "vps_harden.sh v${VH_VERSION} (${VH_SHORTCUT_NAME})"; exit 0 ;;
            *)
                if [ "$MODE" = "rollback" ] && [ -z "$ROLLBACK_TARGET" ] && { [ "$1" = "--list" ] || [[ "$1" != -* ]]; }; then
                    ROLLBACK_TARGET="$1"; shift
                else
                    _log_err "未知参数: $1（使用 --help 查看用法）"
                    exit 1
                fi
                ;;
        esac
    done
    # 无显式模式时：交互终端默认进入纯交互式菜单（对齐 vasma），批处理参数或非 TTY 自动走 apply
    if [ "$MODE" = "auto" ]; then
        if [ "$saw_mode" -eq 0 ] && [ "$saw_batch_opt" -eq 0 ] && [ -t 0 ] && [ -t 1 ]; then
            MODE="menu"
        else
            MODE="apply"
        fi
    fi
}

main() {
    _parse_args "$@"
    _setup_colors

    [ "$MODE" = "local-client" ] && { _run_local_client; exit 0; }
    [ "$MODE" = "update" ] && { _update_script; exit $?; }

    if [ "$(uname -s 2>/dev/null || echo unknown)" != "Linux" ]; then
        _log_err "当前模式（${MODE}）仅支持在 Linux VPS 上运行；本机准备密钥请用: bash $0 local-client"
        exit 1
    fi

    if [ "$MODE" = "install" ]; then _install_shortcut; exit $?; fi
    if [ "$MODE" = "uninstall" ]; then _uninstall_shortcut; exit $?; fi
    if [ "$MODE" = "report" ]; then _detect_env; _print_report; exit 0; fi
    if [ "$MODE" = "rollback" ]; then _do_rollback "$ROLLBACK_TARGET" || exit 1; exit 0; fi
    if [ "$DRY_RUN" -eq 0 ] && [ "$MODE" != "audit" ] && [ "$(id -u)" -ne 0 ]; then
        _log_err "需要 root 权限运行（例如: sudo ${VH_SHORTCUT_NAME}）。"
        exit 1
    fi

    _detect_env

    if [ "$MODE" = "menu" ]; then
        [ "$OS_FAMILY" = "nixos" ] && _log_warn "检测到 NixOS（声明式系统）：仅建议使用只读审计与 IP 体检。"
        _main_menu
        exit 0
    fi

    if [ "$MODE" = "ports" ]; then _menu_ports; exit 0; fi
    if [ "$MODE" = "allow" ]; then _quick_allow_specs "$ALLOW_CLI_SPEC"; exit $?; fi
    if [ "$MODE" = "allow-listening" ]; then _quick_allow_all_listening; exit $?; fi

    _step0_detect

    if [ "$MODE" = "audit" ]; then _report_reset; _step1_audit; _print_report; exit 0; fi
    if [ "$OS_FAMILY" = "nixos" ] && [ "$DRY_RUN" -eq 0 ]; then
        _log_err "NixOS 为声明式系统，请改用 audit 模式并在 configuration.nix 中配置。"
        exit 1
    fi

    if [ "$MODE" = "confirm-ssh" ]; then
        _disable_22_and_finalize_ssh || exit 1
        _print_report
        _print_ssh_config_snippet "<你的VPS_IP>" "${ACTIVE_NEW_SSH_PORT:-${CURRENT_SSH_PORTS%%,*}}" "$TARGET_SSH_USER" "myvps"
        exit 0
    fi

    _run_apply_wizard
}

main "$@"
