# 主流 VPS Linux 代理节点兼容性说明

## 支持范围
| 维度 | 支持内容 |
| --- | --- |
| 发行版 | Debian / Ubuntu（含常见衍生版）、RHEL / CentOS 7+ / Rocky / AlmaLinux / Fedora / Oracle Linux / Amazon Linux / openEuler / Anolis、Alpine、Arch / Manjaro、openSUSE / SLES |
| 包管理器 | `apt`、`apk`、`dnf`、`yum`（失败自动尝试 `epel-release` 重试）、`pacman`、`zypper` |
| 服务管理 | `systemd`（按主版本号条件输出高版本指令，兼容 CentOS 7 v219 至最新版）、`openrc`（Alpine）、`direct`（Docker / LXC / Podman 无 init 容器） |
| CPU 架构 | `amd64` / `arm64` / `armv7` / `386`（未知架构直接报错，不偷偷回退 `amd64`） |

## 代理节点关键适配点
1. **SELinux 自动放行**：在 RHEL 系机器安装或更新 `sing-box`、`xray`、`cloudflared`、`yq` 与快捷命令 `xlddg` 后，自动执行 `restorecon -F` / `chcon -t bin_t`，防止 systemd 启动报 `203/EXEC`。
2. **防火墙按需放行**：新增节点（VLESS Reality / AnyTLS / Hysteria2 及跳跃范围 / TUIC / WS-TLS / Shadowsocks / SOCKS5 / Xray）或修改端口时，仅当 `firewalld` 或 `ufw` 处于激活状态才自动放行对应 TCP/UDP 端口或范围，绝不强关系统防火墙。
3. **Hysteria2 端口跳跃三级兜底**：按 `iptables` → `nftables`（现代 Debian 12+/RHEL 9/Fedora/Arch 无 `iptables` 时内核级重定向）→ `native` 原生多监听自动选择；删除节点与修改端口会联动清理或更新对应规则。
4. **规则持久化**：`iptables` 支持 Debian (`netfilter-persistent`)、RHEL (`/etc/sysconfig/iptables`)、Arch (`/etc/iptables/iptables.rules`)、Alpine OpenRC 及通用 `/etc/iptables/rules.v4|v6`；`nftables` 额外兼容 RHEL `/etc/sysconfig/nftables.conf`。
5. **静态 `jq` 兜底**：CentOS 7 无 EPEL 等源安装 `jq` 失败时，自动下载 `jqlang/jq` 官方静态二进制。
6. **端口占用检测**：统一按 `ss` → `netstat` → `/proc/net/{tcp,tcp6,udp,udp6}` 顺序探测，兼容 IPv4/IPv6 行尾精确匹配。

## 本次顺手修复的原脚本问题
- 修复 `xldj.sh` 中 `PY_LIMIT_XRAY` 缺少 `import os` 导致进入菜单 `[18]` 报错的问题，并增加无 `python3` 时的纯 Bash/awk 兜底。
- 修复 `xldj.sh` Shadowsocks 链接生成使用 `base64 -w 0` 在 Alpine BusyBox 下报错的问题。
- 修复 `xldj.sh` DNS 事务使用 `chmod --reference` 在 BusyBox 下不兼容的问题。
- 修复定时重启硬编码 `/usr/bin/systemctl` 及 `08:09` 这类带前导零时间触发 Bash 八进制算术报错的问题，并补充 `direct` 容器模式定时重启支持。
- 修复 `xray_manager.sh` 在老版 `systemd`（<240）下因 `StandardOutput=append:` 导致服务启动失败的问题。
- 修复 `parser.sh` 中 `wc -c` 输出清洗（`tr -cd '0-9'`）。
- 加固 `xldj.sh` 与 `xray_manager.sh` 的 `apt-get` 防卡死参数（关闭 `needrestart`、`ucf`、`apt-listchanges` 交互，切断 `</dev/null`，添加 `--no-install-recommends`、`--force-confdef`、`--force-confold`、`--force-unsafe-io` 及残留 `dpkg` 事务自愈）。
- 新增 `_extract_zip_files` 多引擎 ZIP 解压（`unzip` → `python3` → `busybox unzip` → `bsdtar` → `7z` → 最后兜底装 `unzip`），解决 Ubuntu 22.04 安装 Xray 强跑 `apt-get install unzip` 卡死问题。

## 常用诊断命令
- `bash xldj.sh check-os` / `doctor`：查看系统、发行版家族、包管理器、Init 模式、架构、libc、SELinux 及防火墙工具状态。
- `bash xldj.sh restart-service`：按当前 Init 模式（`systemd` / `openrc` / `direct`）重启 `sing-box`。
- `bash xldj.sh help`：查看命令行参数列表。

## `vps_harden.sh`（独立全 Linux 初始化加固面板，快捷命令 `vpsh`）说明
按用户专项需求新增的独立运维脚本 `vps_harden.sh`（`v1.3.2`），与代理主脚本解耦，不改变 `xldj.sh` 原有校时与协议策略：
- **交互面板与自更新**：终端无参数运行自动进入纯交互式分组编号主菜单（支持 `/usr/local/bin/vpsh` 一键安装/卸载，兼容 SELinux 上下文）；`update` / `[17]` 仅允许 HTTPS 更新源（自定义非官方域名二次确认），下载至临时文件校验体积、无 CRLF、版本标识与 `bash -n` 后展示版本和 `sha256` 询问确认，独立备份旧版脚本后原子替换本体与 `/usr/local/bin/vpsh` 并支持热重载新版菜单。
- **覆盖范围**：主流 VPS Linux（Debian/Ubuntu、RHEL/CentOS 7+/Rocky/Alma/Fedora/Oracle/Amazon/openEuler/Anolis、Alpine、Arch、openSUSE）及常见 Linux/无 init 容器，并对 Void（`xbps`）、Gentoo（`emerge`）、Slackware（`slackpkg`）、NixOS（仅审计）提供识别与平滑兜底。
- **防锁死与可交互可回滚**：本地端 `local-client` 经 `stdin` 管道仅上传 `.pub` 公钥并验证免密；全流程向导在 1→14 每一步执行前说明作用并询问 `y`（执行）/ `n`（跳过）/ `q`（安全中止）；服务端采用两阶段 SSH 切换（Phase A 保留原全部端口及 `$SSH_CONNECTION` 端口 + 新端口过渡，实测通过后经 Phase B / `confirm-ssh` 收口禁密码并仅清理全局段冲突行、保留 `Match` 块）；兼容 Ubuntu 22.04+/24.04 `ssh.socket`/`sshd.socket` 与 SELinux `semanage port`；所有关键变更集中备份至 `/var/backups/vps_harden/<时间戳>/`（同秒自动加序号防撞名），延迟创建备份目录以免无操作污染 `latest_backup`，支持异常自动回滚、`rollback --list` 查看历史及交互按编号回滚文件、防火墙、Swap/ZRAM 与 `ssh.socket`。
- **防火墙与系统优化**：`[3]` / `ports` / `allow` / `allow-listening` 提供一键放行与移除（严格校验 `1–65535` 与 `start <= end`，并拦截包含当前 SSH 端口的端口段防锁死）；默认自动扫描非回环公网 TCP/UDP 监听端口（精准过滤 `127.*`、`::1`、`::ffff:127.*`）及 `iptables`/`ip6tables`/`nftables` NAT `PREROUTING` 重定向跳跃端口段（兼容八合一 / Hysteria2），并自动合并重叠/相邻区间防止 `nftables` 报错（可传 `--no-auto-allow-listening` 切换纯净白名单）；`nftables` 使用独立 `/etc/nftables.d/vps-harden.nft` 幂等删表重建不覆写现有表，并支持从 `{ ... }` 集合中精确剔除端口；`iptables`+`ip6tables` 按标准顺序置顶 `lo`/`ESTABLISHED`/`icmp` 后插 SSH 与业务端口；容器环境自动跳过系统校时与 Swap/ZRAM 创建；自适应计算 ZRAM/Swap 容量、journald 上限（兼容 CentOS 7 systemd 219）及 TCP 内存分档缓冲；`unattended-upgrades` / `dnf-automatic` / `yum-cron` 均禁自动重启。
