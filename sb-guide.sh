#!/usr/bin/env bash
# sb-guide-v4.sh
# Guided wrapper for fscarmen/sing-box.
# v4 principle:
#   - Do system detection, dependency preparation and optional network tuning.
#   - Give protocol recommendations.
#   - Download and run the official upstream script interactively.
#   - Do NOT modify the official upstream script.
#   - Do NOT auto-feed an upstream config file.
#
# Usage:
#   ./sb-guide-v4.sh
#   ./sb-guide-v4.sh --tcp
#   ./sb-guide-v4.sh --udp
#   ./sb-guide-v4.sh --upstream-only
#   ./sb-guide-v4.sh --net-only
#   ./sb-guide-v4.sh --check
#   ./sb-guide-v4.sh --rollback-net

VERSION="4.0.0"
UPSTREAM_URL="${SB_UPSTREAM_URL:-https://raw.githubusercontent.com/fscarmen/sing-box/main/sing-box.sh}"
WORKDIR="${SB_GUIDE_DIR:-/root/.sb-guide}"
UPSTREAM_FILE="${SB_UPSTREAM_FILE:-/root/sing-box.sh}"
SYSCTL_FILE="/etc/sysctl.d/99-sb-guide.conf"
BACKUP_FILE="$WORKDIR/sysctl-backup.conf"
LOG_FILE="$WORKDIR/sb-guide.log"

ACTION="guide"
MODE="ask"
APPLY_NET="ask"

if [ -t 1 ]; then
  C_RESET="$(printf '\033[0m')"
  C_RED="$(printf '\033[31m')"
  C_GREEN="$(printf '\033[32m')"
  C_YELLOW="$(printf '\033[33m')"
  C_BLUE="$(printf '\033[34m')"
  C_BOLD="$(printf '\033[1m')"
else
  C_RESET=""
  C_RED=""
  C_GREEN=""
  C_YELLOW=""
  C_BLUE=""
  C_BOLD=""
fi

say() { printf '%s\n' "$*"; }
info() { printf '%s[INFO]%s %s\n' "$C_BLUE" "$C_RESET" "$*"; }
ok() { printf '%s[OK]%s %s\n' "$C_GREEN" "$C_RESET" "$*"; }
warn() { printf '%s[WARN]%s %s\n' "$C_YELLOW" "$C_RESET" "$*" >&2; }
err() { printf '%s[ERROR]%s %s\n' "$C_RED" "$C_RESET" "$*" >&2; }

mkdir_workdir() {
  mkdir -p "$WORKDIR" 2>/dev/null || true
}

log_line() {
  mkdir_workdir
  printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S' 2>/dev/null || date)" "$*" >> "$LOG_FILE" 2>/dev/null || true
}

usage() {
  cat <<EOF
sb-guide-v4.sh $VERSION

用法:
  ./sb-guide-v4.sh                 引导模式：检测系统、依赖、优化，然后运行官方交互脚本
  ./sb-guide-v4.sh --tcp           推荐仅 TCP 协议，然后运行官方交互脚本
  ./sb-guide-v4.sh --udp           推荐 TCP + UDP 协议，然后运行官方交互脚本
  ./sb-guide-v4.sh --upstream-only  只下载并运行官方交互脚本，不做网络优化
  ./sb-guide-v4.sh --net-only       只安装依赖并应用网络优化，不运行官方脚本
  ./sb-guide-v4.sh --check          查看系统、服务和网络参数状态
  ./sb-guide-v4.sh --rollback-net   回滚本脚本写入的网络优化
  ./sb-guide-v4.sh --no-net         引导模式中跳过网络优化
  ./sb-guide-v4.sh --yes-net        引导模式中直接应用网络优化
  ./sb-guide-v4.sh --help           显示帮助

环境变量:
  SB_UPSTREAM_URL       官方 sing-box.sh 地址，默认:
                        https://raw.githubusercontent.com/fscarmen/sing-box/main/sing-box.sh
  SB_UPSTREAM_FILE      官方脚本保存路径，默认 /root/sing-box.sh
  SB_GUIDE_DIR          本脚本工作目录，默认 /root/.sb-guide

v4 说明:
  安装阶段只执行官方交互脚本:
    bash /root/sing-box.sh

  本脚本不会修改官方脚本源码，也不会替官方脚本自动填写配置。
EOF
}

parse_args() {
  while [ "$#" -gt 0 ]; do
    case "$1" in
      --tcp|--auto-tcp)
        MODE="tcp"
        ;;
      --udp|--auto-udp|--tcp-udp)
        MODE="udp"
        ;;
      --upstream-only)
        ACTION="upstream"
        APPLY_NET="no"
        ;;
      --net-only)
        ACTION="net"
        APPLY_NET="yes"
        ;;
      --check)
        ACTION="check"
        ;;
      --rollback-net)
        ACTION="rollback"
        ;;
      --no-net)
        APPLY_NET="no"
        ;;
      --yes-net)
        APPLY_NET="yes"
        ;;
      --help|-h)
        usage
        exit 0
        ;;
      --version|-v)
        say "$VERSION"
        exit 0
        ;;
      *)
        err "未知参数: $1"
        usage
        exit 2
        ;;
    esac
    shift
  done
}

is_root() {
  [ "$(id -u 2>/dev/null || echo 1)" = "0" ]
}

require_root() {
  if ! is_root; then
    err "请用 root 执行。可以先运行: sudo -i 或 su -"
    exit 1
  fi
}

cmd_exists() {
  command -v "$1" >/dev/null 2>&1
}

read_os_release() {
  OS_ID="unknown"
  OS_NAME="Unknown Linux"
  OS_VERSION="unknown"
  OS_ID_LIKE=""

  if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    . /etc/os-release
    OS_ID="${ID:-unknown}"
    OS_NAME="${PRETTY_NAME:-${NAME:-Unknown Linux}}"
    OS_VERSION="${VERSION_ID:-unknown}"
    OS_ID_LIKE="${ID_LIKE:-}"
  elif [ -r /etc/alpine-release ]; then
    OS_ID="alpine"
    OS_NAME="Alpine Linux"
    OS_VERSION="$(cat /etc/alpine-release 2>/dev/null || echo unknown)"
  elif [ -r /etc/debian_version ]; then
    OS_ID="debian"
    OS_NAME="Debian"
    OS_VERSION="$(cat /etc/debian_version 2>/dev/null || echo unknown)"
  fi
}

detect_pkg_manager() {
  if cmd_exists apk; then echo "apk"; return; fi
  if cmd_exists apt-get; then echo "apt"; return; fi
  if cmd_exists dnf; then echo "dnf"; return; fi
  if cmd_exists yum; then echo "yum"; return; fi
  if cmd_exists pacman; then echo "pacman"; return; fi
  if cmd_exists zypper; then echo "zypper"; return; fi
  if cmd_exists xbps-install; then echo "xbps"; return; fi
  if cmd_exists emerge; then echo "emerge"; return; fi
  if cmd_exists eopkg; then echo "eopkg"; return; fi
  echo "unknown"
}

get_mem_mb() {
  awk '/MemTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0
}

get_swap_mb() {
  awk '/SwapTotal/ {printf "%d", $2/1024}' /proc/meminfo 2>/dev/null || echo 0
}

get_cpu_cores() {
  if cmd_exists nproc; then
    nproc 2>/dev/null || echo 1
  else
    awk -F: '/^processor/ {n++} END {print n ? n : 1}' /proc/cpuinfo 2>/dev/null || echo 1
  fi
}

detect_virtualization() {
  if cmd_exists systemd-detect-virt; then
    v="$(systemd-detect-virt 2>/dev/null || true)"
    if [ -n "$v" ] && [ "$v" != "none" ]; then echo "$v"; return; fi
  fi

  if [ -f /.dockerenv ]; then echo "docker"; return; fi

  if grep -qaE '(lxc|docker|containerd|kubepods)' /proc/1/cgroup 2>/dev/null; then
    if grep -qa 'lxc' /proc/1/cgroup 2>/dev/null; then echo "lxc"; return; fi
    if grep -qaE '(docker|containerd|kubepods)' /proc/1/cgroup 2>/dev/null; then echo "docker"; return; fi
  fi

  if [ -d /proc/vz ] && [ ! -d /proc/bc ]; then echo "openvz"; return; fi

  if cmd_exists virt-what; then
    v="$(virt-what 2>/dev/null | head -n 1 || true)"
    if [ -n "$v" ]; then echo "$v"; return; fi
  fi

  echo "unknown"
}

detect_init_system() {
  if [ -d /run/systemd/system ] && cmd_exists systemctl; then echo "systemd"; return; fi
  if cmd_exists rc-service; then echo "openrc"; return; fi
  if cmd_exists service; then echo "sysvinit"; return; fi
  echo "unknown"
}

run_pkg_update() {
  pm="$1"
  case "$pm" in
    apk) apk update ;;
    apt) DEBIAN_FRONTEND=noninteractive apt-get update -y ;;
    dnf) dnf makecache -y ;;
    yum) yum makecache -y ;;
    pacman) pacman -Sy --noconfirm ;;
    zypper) zypper --non-interactive refresh ;;
    xbps) xbps-install -S ;;
    emerge) emerge --sync ;;
    eopkg) eopkg update-repo ;;
    *) return 1 ;;
  esac
}

install_one_pkg() {
  pm="$1"
  pkg="$2"
  case "$pm" in
    apk) apk add --no-cache "$pkg" ;;
    apt) DEBIAN_FRONTEND=noninteractive apt-get install -y "$pkg" ;;
    dnf) dnf install -y "$pkg" ;;
    yum) yum install -y "$pkg" ;;
    pacman) pacman -S --noconfirm --needed "$pkg" ;;
    zypper) zypper --non-interactive install -y "$pkg" ;;
    xbps) xbps-install -y "$pkg" ;;
    emerge) emerge --ask=n "$pkg" ;;
    eopkg) eopkg install -y "$pkg" ;;
    *) return 1 ;;
  esac
}

install_pkg_batch() {
  pm="$1"
  shift
  case "$pm" in
    apk) apk add --no-cache "$@" ;;
    apt) DEBIAN_FRONTEND=noninteractive apt-get install -y "$@" ;;
    dnf) dnf install -y "$@" ;;
    yum) yum install -y "$@" ;;
    pacman) pacman -S --noconfirm --needed "$@" ;;
    zypper) zypper --non-interactive install -y "$@" ;;
    xbps) xbps-install -y "$@" ;;
    emerge) emerge --ask=n "$@" ;;
    eopkg) eopkg install -y "$@" ;;
    *) return 1 ;;
  esac
}

install_common_deps() {
  pm="$(detect_pkg_manager)"
  info "包管理器: $pm"

  if [ "$pm" = "unknown" ]; then
    warn "未识别包管理器。将跳过自动依赖安装。"
    warn "请确保已安装 bash、curl 或 wget、ca-certificates、tar、gzip、openssl、iproute2、procps。"
    return 0
  fi

  info "更新软件源..."
  run_pkg_update "$pm" >/dev/null 2>&1 || warn "软件源更新失败，将继续尝试安装依赖。"

  case "$pm" in
    apk)
      pkgs="bash curl wget ca-certificates tar gzip openssl iproute2 procps-ng openrc coreutils grep sed gawk jq"
      ;;
    apt)
      pkgs="bash curl wget ca-certificates tar gzip openssl iproute2 procps coreutils grep sed gawk jq"
      ;;
    dnf|yum)
      pkgs="bash curl wget ca-certificates tar gzip openssl iproute procps-ng coreutils grep sed gawk jq"
      ;;
    pacman)
      pkgs="bash curl wget ca-certificates tar gzip openssl iproute2 procps-ng coreutils grep sed gawk jq"
      ;;
    zypper)
      pkgs="bash curl wget ca-certificates tar gzip openssl iproute2 procps coreutils grep sed gawk jq"
      ;;
    xbps)
      pkgs="bash curl wget ca-certificates tar gzip openssl iproute2 procps-ng coreutils grep sed gawk jq"
      ;;
    emerge)
      pkgs="app-shells/bash net-misc/curl net-misc/wget app-misc/ca-certificates app-arch/tar app-arch/gzip dev-libs/openssl sys-apps/iproute2 sys-process/procps app-misc/jq"
      ;;
    eopkg)
      pkgs="bash curl wget ca-certificates tar gzip openssl iproute2 procps-ng coreutils grep sed gawk jq"
      ;;
    *)
      pkgs="bash curl wget ca-certificates tar gzip openssl iproute2 procps jq"
      ;;
  esac

  info "安装常用依赖..."
  if install_pkg_batch "$pm" $pkgs >/dev/null 2>&1; then
    ok "常用依赖安装完成。"
  else
    warn "批量安装失败，改为逐个安装，缺失包会自动跳过。"
    for p in $pkgs; do
      install_one_pkg "$pm" "$p" >/dev/null 2>&1 || warn "依赖未能安装或不存在: $p"
    done
  fi

  if cmd_exists update-ca-certificates; then
    update-ca-certificates >/dev/null 2>&1 || true
  fi
}

show_system_info() {
  read_os_release
  MEM_MB="$(get_mem_mb)"
  SWAP_MB="$(get_swap_mb)"
  CPU_CORES="$(get_cpu_cores)"
  ARCH="$(uname -m 2>/dev/null || echo unknown)"
  KERNEL="$(uname -r 2>/dev/null || echo unknown)"
  VIRT="$(detect_virtualization)"
  INIT_SYSTEM="$(detect_init_system)"

  say
  say "${C_BOLD}系统信息${C_RESET}"
  say "----------------------------------------"
  say "系统: $OS_NAME"
  say "版本: $OS_VERSION"
  say "架构: $ARCH"
  say "内核: $KERNEL"
  say "CPU : ${CPU_CORES} 核"
  say "内存: ${MEM_MB} MB"
  say "Swap: ${SWAP_MB} MB"
  say "虚拟化: $VIRT"
  say "Init: $INIT_SYSTEM"
  say "----------------------------------------"

  if [ "$MEM_MB" -gt 0 ] && [ "$MEM_MB" -lt 192 ]; then
    warn "内存很小，建议只保留 1-2 个协议，优先 VLESS Reality。"
  fi

  case "$VIRT" in
    lxc|docker|openvz|container*)
      warn "检测到容器环境。网络优化会只应用宿主允许修改的参数，不会更换内核。"
      ;;
  esac
}

ask_yes_no() {
  prompt="$1"
  default="$2"

  if [ ! -t 0 ]; then
    [ "$default" = "y" ] && return 0 || return 1
  fi

  while true; do
    if [ "$default" = "y" ]; then
      printf '%s [Y/n]: ' "$prompt"
    else
      printf '%s [y/N]: ' "$prompt"
    fi
    read -r ans || ans=""
    ans="${ans:-$default}"
    case "$ans" in
      y|Y|yes|YES|Yes) return 0 ;;
      n|N|no|NO|No) return 1 ;;
      *) say "请输入 y 或 n。" ;;
    esac
  done
}

choose_transport_mode() {
  if [ "$MODE" = "tcp" ] || [ "$MODE" = "udp" ]; then
    return 0
  fi

  if [ ! -t 0 ]; then
    MODE="tcp"
    return 0
  fi

  say
  say "${C_BOLD}传输模式选择${C_RESET}"
  say "1. 仅 TCP：适合 UDP 被禁、NAT 只映射 TCP、商家不开放 UDP 的机器"
  say "2. TCP + UDP：适合 UDP 入站已经开放，追求速度的机器"
  say "3. 不确定：先按仅 TCP 推荐"
  printf '请选择 [1]: '
  read -r choice || choice=""
  case "${choice:-1}" in
    2) MODE="udp" ;;
    1|3|*) MODE="tcp" ;;
  esac
}

recommend_protocols() {
  mem="$(get_mem_mb)"
  rec=""
  extra=""
  reason=""

  if [ "$MODE" = "tcp" ]; then
    if [ "$mem" -gt 0 ] && [ "$mem" -lt 256 ]; then
      rec="b"
      extra="需要更多 TCP 兼容时可试 j 或 k"
      reason="低内存/禁 UDP，先只保留 VLESS Reality 最稳。"
    elif [ "$mem" -gt 0 ] && [ "$mem" -lt 512 ]; then
      rec="b"
      extra="可选扩展: bjk"
      reason="仅 TCP 场景优先 Reality；H2/gRPC Reality 可作为备用。"
    else
      rec="b"
      extra="可选扩展: begjk"
      reason="仅 TCP 场景优先 Reality；ShadowTLS、Trojan、H2/gRPC Reality 按需补充。"
    fi
  else
    if [ "$mem" -gt 0 ] && [ "$mem" -lt 256 ]; then
      rec="bc"
      extra="低内存不建议再加太多协议"
      reason="Hysteria2 作为 UDP 高速主力，VLESS Reality 作为 TCP 备用。"
    elif [ "$mem" -gt 0 ] && [ "$mem" -lt 512 ]; then
      rec="bcd"
      extra="端口充足时可以加 l"
      reason="Reality + Hysteria2 + TUIC，兼顾 TCP 备用和 UDP 高速。"
    else
      rec="bcdl"
      extra="如果端口有限，可缩减为 bc"
      reason="资源较宽裕时，Reality + Hysteria2 + TUIC + AnyTLS 更完整。"
    fi
  fi

  RECOMMENDED_PROTOCOLS="$rec"
  RECOMMENDED_EXTRA="$extra"
  RECOMMENDED_REASON="$reason"
}

print_protocol_advice() {
  recommend_protocols

  say
  say "${C_BOLD}协议选择建议${C_RESET}"
  say "----------------------------------------"
  if [ "$MODE" = "tcp" ]; then
    say "当前模式: 仅 TCP"
  else
    say "当前模式: TCP + UDP"
  fi
  say "建议在官方脚本协议菜单中输入: ${C_GREEN}${RECOMMENDED_PROTOCOLS}${C_RESET}"
  say "原因: $RECOMMENDED_REASON"
  say "备注: $RECOMMENDED_EXTRA"
  say
  say "常见协议字母:"
  say "  b = VLESS Reality        TCP，首选稳定备用"
  say "  c = Hysteria2            UDP/QUIC，高速主力"
  say "  d = TUIC v5              UDP/QUIC，高速备用"
  say "  e = ShadowTLS            TCP"
  say "  g = Trojan               TCP"
  say "  j = H2 Reality           TCP"
  say "  k = gRPC Reality         TCP"
  say "  l = AnyTLS               TCP/TLS"
  say
  say "端口提醒:"
  say "  如果选择 bc 且起始端口是 8881，通常需要映射 8881/TCP 和 8882/UDP。"
  say "  如果只选择 b，通常只需要映射 8881/TCP。"
  say "  NAT VPS 请按官方脚本实际输出的端口映射。"
  say
  say "节点名、协议端口和 UUID 等具体配置，请在接下来官方脚本的交互提示里设置。"
  say "----------------------------------------"
}

get_sysctl_value() {
  sysctl -n "$1" 2>/dev/null || true
}

backup_sysctl_values() {
  mkdir_workdir
  if [ -s "$BACKUP_FILE" ]; then
    info "已存在网络参数备份: $BACKUP_FILE"
    return 0
  fi

  keys="
net.core.default_qdisc
net.ipv4.tcp_congestion_control
net.ipv4.tcp_fastopen
net.ipv4.tcp_mtu_probing
net.ipv4.tcp_slow_start_after_idle
net.ipv4.tcp_notsent_lowat
net.ipv4.tcp_rmem
net.ipv4.tcp_wmem
net.core.rmem_max
net.core.wmem_max
net.core.somaxconn
net.ipv4.tcp_max_syn_backlog
net.core.netdev_max_backlog
net.ipv4.tcp_fin_timeout
net.ipv4.tcp_keepalive_time
"

  : > "$BACKUP_FILE"
  for key in $keys; do
    val="$(get_sysctl_value "$key")"
    if [ -n "$val" ]; then
      printf '%s=%s\n' "$key" "$val" >> "$BACKUP_FILE"
    fi
  done
  ok "网络参数原始值已备份: $BACKUP_FILE"
}

sysctl_can_write() {
  cmd_exists sysctl || return 1
  [ -w /proc/sys/net/ipv4/tcp_congestion_control ] || [ "$(id -u)" = "0" ]
}

apply_one_sysctl() {
  key="$1"
  val="$2"
  if sysctl -w "$key=$val" >/dev/null 2>&1; then
    printf '%s = %s\n' "$key" "$val" >> "$WORKDIR/applied-sysctl.tmp"
    return 0
  fi
  warn "无法应用: $key=$val"
  return 1
}

choose_congestion_control() {
  avail="$(cat /proc/sys/net/ipv4/tcp_available_congestion_control 2>/dev/null || true)"
  case " $avail " in
    *" bbr "*) echo "bbr"; return ;;
    *" cubic "*) echo "cubic"; return ;;
    *)
      first="$(printf '%s\n' "$avail" | awk '{print $1}')"
      [ -n "$first" ] && echo "$first" || echo ""
      ;;
  esac
}

apply_network_tuning() {
  if ! cmd_exists sysctl; then
    warn "未找到 sysctl，跳过网络优化。"
    return 0
  fi

  if ! sysctl_can_write; then
    warn "当前环境不允许修改 sysctl，跳过网络优化。"
    return 0
  fi

  mkdir_workdir
  backup_sysctl_values
  : > "$WORKDIR/applied-sysctl.tmp"

  mem="$(get_mem_mb)"
  if [ "$mem" -gt 0 ] && [ "$mem" -lt 256 ]; then
    rmem_max="8388608"
    wmem_max="8388608"
    tcp_mem_r="4096 87380 8388608"
    tcp_mem_w="4096 65536 8388608"
    backlog="4096"
    syn_backlog="4096"
    somaxconn="4096"
  elif [ "$mem" -gt 0 ] && [ "$mem" -lt 512 ]; then
    rmem_max="16777216"
    wmem_max="16777216"
    tcp_mem_r="4096 87380 16777216"
    tcp_mem_w="4096 65536 16777216"
    backlog="8192"
    syn_backlog="8192"
    somaxconn="8192"
  else
    rmem_max="67108864"
    wmem_max="67108864"
    tcp_mem_r="4096 87380 67108864"
    tcp_mem_w="4096 65536 67108864"
    backlog="16384"
    syn_backlog="16384"
    somaxconn="16384"
  fi

  cc="$(choose_congestion_control)"
  if [ -n "$cc" ]; then
    apply_one_sysctl "net.ipv4.tcp_congestion_control" "$cc" || true
    if [ "$cc" = "bbr" ]; then
      apply_one_sysctl "net.core.default_qdisc" "fq" || true
    fi
  else
    warn "未能识别可用 TCP 拥塞控制算法。"
  fi

  apply_one_sysctl "net.ipv4.tcp_fastopen" "3" || true
  apply_one_sysctl "net.ipv4.tcp_mtu_probing" "1" || true
  apply_one_sysctl "net.ipv4.tcp_slow_start_after_idle" "0" || true
  apply_one_sysctl "net.ipv4.tcp_notsent_lowat" "16384" || true
  apply_one_sysctl "net.ipv4.tcp_rmem" "$tcp_mem_r" || true
  apply_one_sysctl "net.ipv4.tcp_wmem" "$tcp_mem_w" || true
  apply_one_sysctl "net.core.rmem_max" "$rmem_max" || true
  apply_one_sysctl "net.core.wmem_max" "$wmem_max" || true
  apply_one_sysctl "net.core.somaxconn" "$somaxconn" || true
  apply_one_sysctl "net.ipv4.tcp_max_syn_backlog" "$syn_backlog" || true
  apply_one_sysctl "net.core.netdev_max_backlog" "$backlog" || true
  apply_one_sysctl "net.ipv4.tcp_fin_timeout" "15" || true
  apply_one_sysctl "net.ipv4.tcp_keepalive_time" "600" || true

  if [ -s "$WORKDIR/applied-sysctl.tmp" ]; then
    {
      echo "# Generated by sb-guide-v4.sh"
      echo "# Original values are saved at: $BACKUP_FILE"
      sed 's/ = /=/' "$WORKDIR/applied-sysctl.tmp"
    } > "$SYSCTL_FILE" 2>/dev/null || warn "无法写入 $SYSCTL_FILE"
    ok "网络优化已应用。持久化文件: $SYSCTL_FILE"
  else
    warn "没有成功应用任何 sysctl 参数。"
  fi

  rm -f "$WORKDIR/applied-sysctl.tmp" 2>/dev/null || true
}

rollback_network_tuning() {
  require_root
  if [ ! -s "$BACKUP_FILE" ]; then
    err "没有找到备份文件: $BACKUP_FILE"
    exit 1
  fi

  info "开始回滚网络参数..."
  while IFS='=' read -r key val; do
    [ -n "$key" ] || continue
    [ -n "$val" ] || continue
    sysctl -w "$key=$val" >/dev/null 2>&1 || warn "回滚失败: $key=$val"
  done < "$BACKUP_FILE"

  rm -f "$SYSCTL_FILE" 2>/dev/null || true
  ok "网络参数回滚完成。已删除: $SYSCTL_FILE"
}

download_upstream() {
  require_root
  mkdir_workdir

  info "下载官方脚本:"
  say "$UPSTREAM_URL"

  if cmd_exists curl; then
    curl -fsSL --connect-timeout 15 --retry 2 -o "$UPSTREAM_FILE" "$UPSTREAM_URL" || {
      warn "curl 下载失败，尝试 wget。"
      if cmd_exists wget; then
        wget -O "$UPSTREAM_FILE" "$UPSTREAM_URL" || return 1
      else
        return 1
      fi
    }
  elif cmd_exists wget; then
    wget -O "$UPSTREAM_FILE" "$UPSTREAM_URL" || return 1
  else
    err "未找到 curl 或 wget，无法下载官方脚本。"
    return 1
  fi

  chmod +x "$UPSTREAM_FILE" 2>/dev/null || true

  if cmd_exists sha256sum; then
    sha256sum "$UPSTREAM_FILE" | tee "$WORKDIR/upstream.sha256" >/dev/null 2>&1 || true
    info "官方脚本 SHA256: $(sha256sum "$UPSTREAM_FILE" | awk '{print $1}')"
  fi

  if cmd_exists bash; then
    if bash -n "$UPSTREAM_FILE"; then
      ok "官方脚本语法检查通过。"
    else
      err "官方脚本 bash -n 检查未通过，已停止执行。"
      return 1
    fi
  fi

  ok "官方脚本已保存到: $UPSTREAM_FILE"
  return 0
}

run_upstream_interactive() {
  if ! download_upstream; then
    err "官方脚本下载失败。"
    exit 1
  fi

  say
  say "${C_BOLD}即将进入官方 sing-box.sh 交互安装器${C_RESET}"
  say "安装阶段将执行:"
  say "  bash $UPSTREAM_FILE"
  say
  say "请在官方菜单中按上面的建议选择协议字母。"
  say "如需自定义节点名、端口、UUID，请在官方脚本提示时输入。"
  say

  if [ -t 0 ]; then
    printf '按 Enter 继续，或 Ctrl+C 取消... '
    read -r _dummy || true
  fi

  log_line "run upstream: bash $UPSTREAM_FILE"
  bash "$UPSTREAM_FILE"
  rc="$?"

  if [ "$rc" = "0" ]; then
    ok "官方脚本执行完成。"
  else
    err "官方脚本返回错误码: $rc"
    warn "这通常需要查看官方脚本输出或运行日志。"
    return "$rc"
  fi

  if cmd_exists sb; then
    if ask_yes_no "是否立即执行 sb -n 查看节点信息？" "y"; then
      sb -n || warn "sb -n 执行失败，请稍后手动运行。"
    fi
  fi

  return 0
}

check_status() {
  read_os_release
  show_system_info

  say
  say "${C_BOLD}sing-box / sb 状态${C_RESET}"
  say "----------------------------------------"
  if cmd_exists sb; then
    say "sb 命令: $(command -v sb)"
  else
    say "sb 命令: 未找到"
  fi

  if cmd_exists sing-box; then
    say "sing-box 命令: $(command -v sing-box)"
    sing-box version 2>/dev/null | head -n 3 || true
  elif [ -x /etc/sing-box/sing-box ]; then
    say "sing-box 二进制: /etc/sing-box/sing-box"
    /etc/sing-box/sing-box version 2>/dev/null | head -n 3 || true
  else
    say "sing-box 二进制: 未找到"
  fi

  init="$(detect_init_system)"
  say
  say "Init: $init"
  case "$init" in
    systemd)
      systemctl status sing-box --no-pager 2>/dev/null | sed -n '1,12p' || true
      ;;
    openrc)
      rc-service sing-box status 2>/dev/null || true
      ;;
    sysvinit)
      service sing-box status 2>/dev/null || true
      ;;
  esac

  say
  say "${C_BOLD}网络参数${C_RESET}"
  say "----------------------------------------"
  for key in \
    net.ipv4.tcp_congestion_control \
    net.core.default_qdisc \
    net.ipv4.tcp_fastopen \
    net.ipv4.tcp_mtu_probing \
    net.core.rmem_max \
    net.core.wmem_max \
    net.core.somaxconn; do
    val="$(get_sysctl_value "$key")"
    [ -n "$val" ] && printf '%s = %s\n' "$key" "$val"
  done

  say
  say "${C_BOLD}监听端口${C_RESET}"
  say "----------------------------------------"
  if cmd_exists ss; then
    ss -lntup 2>/dev/null | grep -E 'sing-box|nginx|:88|:218|:443|:80' || true
  elif cmd_exists netstat; then
    netstat -lntup 2>/dev/null | grep -E 'sing-box|nginx|:88|:218|:443|:80' || true
  else
    say "未找到 ss/netstat。"
  fi
}

maybe_apply_net_tuning() {
  if [ "$APPLY_NET" = "no" ]; then
    info "已选择跳过网络优化。"
    return 0
  fi

  if [ "$APPLY_NET" = "yes" ]; then
    apply_network_tuning
    return 0
  fi

  if ask_yes_no "是否应用轻量 BBR/fq/TCP 参数优化？" "y"; then
    apply_network_tuning
  else
    info "跳过网络优化。"
  fi
}

main_guide() {
  require_root
  mkdir_workdir
  show_system_info
  install_common_deps
  choose_transport_mode
  print_protocol_advice
  maybe_apply_net_tuning
  run_upstream_interactive
}

main_upstream_only() {
  require_root
  mkdir_workdir
  if ! cmd_exists curl && ! cmd_exists wget; then
    install_common_deps
  fi
  run_upstream_interactive
}

main_net_only() {
  require_root
  mkdir_workdir
  show_system_info
  install_common_deps
  apply_network_tuning
}

print_banner() {
  say "${C_BOLD}sb-guide-v4.sh $VERSION${C_RESET}"
  say "原样运行官方 fscarmen/sing-box 交互脚本的引导包装器"
}

main() {
  parse_args "$@"

  if [ "$ACTION" != "check" ]; then
    require_root
  fi

  print_banner

  case "$ACTION" in
    guide)
      main_guide
      ;;
    upstream)
      main_upstream_only
      ;;
    net)
      main_net_only
      ;;
    check)
      check_status
      ;;
    rollback)
      rollback_network_tuning
      ;;
    *)
      err "内部错误: 未知动作 $ACTION"
      exit 2
      ;;
  esac
}

main "$@"
