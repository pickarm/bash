# bash

本仓库维护面向 Linux VPS 的部署与运维脚本套件，核心脚本如下：

- `xldj.sh`：主管理脚本（`sing-box` + `Argo` + `Xray` 入口）
- `advanced_relay.sh`：进阶中转与端口转发子脚本
- `xray_manager.sh`：`Xray-core` 节点管理子脚本
- `parser.sh`：第三方节点分享链接解析器
- `vps_harden.sh`：全 Linux 新购 VPS 初始化安全加固与网络/系统优化脚本（`v1.2.0`，覆盖 0→14 项流程、默认自动放行公网监听/NAT 跳跃端口、逐项交互询问、两阶段防锁死 SSH、自适应优化与可选择历史的一键回滚）

---

## `vps_harden.sh` 使用方法

> [!IMPORTANT]
> 请**先下载保存为本地文件再运行**，不要使用 `curl ... | sh` 管道直接执行（脚本需要交互确认、并在缺少 `bash` 的精简系统上自动安装后重新拉起自身）。

### 1. 下载脚本

在**本地电脑**或**新 VPS** 上执行以下任一命令下载：

```bash
# 使用 curl
curl -fsSL https://raw.githubusercontent.com/pickarm/bash/main/vps_harden.sh -o vps_harden.sh
chmod +x vps_harden.sh

# 或使用 wget
wget -qO vps_harden.sh https://raw.githubusercontent.com/pickarm/bash/main/vps_harden.sh
chmod +x vps_harden.sh
```

> 精简系统（如 Alpine）若尚未安装 `bash`，可直接使用 `sh vps_harden.sh ...` 启动，顶部 POSIX 引导会自动安装 `bash` 后继续执行。

### 2. 推荐安全执行流程

```bash
# 第 1 步（在你本地电脑运行，兼容 macOS / Linux / Git Bash / WSL）：
# 检查或生成 Ed25519 密钥对（建议设置 passphrase 并托管到 1Password 等密码管理器），
# 仅通过安全方式上传 .pub 公钥并实测免密，私钥绝不离开本机。
bash vps_harden.sh local-client --target <VPS_IP或SSH别名> --user root --port 22 --alias myvps

# 第 2 步（登录 VPS 运行，纯只读，零修改）：
# 侦测发行版、内核、虚拟化/容器、CPU/内存/Swap/磁盘、SSH 监听端口与 ssh.socket、防火墙、
# 并审计 authorized_keys 指纹、crontab、自定义自启服务与当前监听端口。
sh vps_harden.sh audit

# 第 3 步（可选，纯演练，零修改）：
# 预览全部 14 项计划与按机型动态计算出的 ZRAM/Swap、journald、TCP 缓冲区参数。
sh vps_harden.sh --dry-run

# 第 4 步（正式执行 0→14 完整加固与优化，默认逐项询问是否优化）：
# 每一步开始前都会说明作用与当前机器建议，输入 y 执行 / n 跳过 / q 安全中止；
# 第 7 步默认自动识别并放行当前公网监听端口及八合一/Hysteria2 常用的 NAT/nft 重定向端口段；
# 修改 SSH 采用两阶段过渡：先保留原端口 + 加开随机高位端口，确认新端口免密成功后再关旧端口与密码。
sh vps_harden.sh

# 第 5 步（仅当第 4 步停驻在 Phase A，如使用了 --non-interactive）：
# 先在你本地另开终端实测「新端口 + 私钥」登录成功，再在 VPS 执行收口：
sh vps_harden.sh confirm-ssh

# 第 6 步（随时查看验收对比表 / 查看历史备份 / 交互选择回滚版本）：
sh vps_harden.sh report
sh vps_harden.sh rollback --list
sh vps_harden.sh rollback            # 交互列出编号，回车回滚最新或输入编号回滚指定历史
# 也可直接指定具体备份目录回滚：
sh vps_harden.sh rollback /var/backups/vps_harden/<时间戳>
```

### 3. 本地端独立复核新端口与生成 `~/.ssh/config`

切换 SSH 端口后，可在本地电脑用 `local-client` 再验一次「新端口可免密、旧端口已拒绝」并输出可直接追加到 `~/.ssh/config` 的连接片段（不含私钥内容）：

```bash
bash vps_harden.sh local-client \
  --target <VPS_IP> \
  --user root \
  --port 22 \
  --new-port <新SSH端口> \
  --check-old-port \
  --alias myvps
```

### 4. 运行模式一览

| 模式 | 运行位置 | 说明 |
| --- | --- | --- |
| `apply`（默认） | Linux VPS (`root`) | 按 0→14 安全顺序执行完整加固与优化（两阶段防锁死 SSH） |
| `audit` | Linux VPS | 只读环境侦测与安全基线审计（0+1，不改任何文件） |
| `confirm-ssh` | Linux VPS (`root`) | 在本地独立实测「新端口 + 私钥」成功后，收口 SSH 禁密码并同步更新 Fail2ban `[sshd]` 端口 |
| `local-client` | 本地电脑 | 检查/生成 Ed25519、仅上传公钥、免密硬闸门、可选验证新旧端口并输出 `~/.ssh/config` 片段 |
| `rollback [目录\|--list]` | Linux VPS (`root`) | 查看历史备份（`--list`），或在交互模式下按编号选择历史备份回滚文件、防火墙规则、新建 `/swapfile`/ZRAM 与 `ssh.socket` |
| `report` | Linux VPS | 查看最近一次 `项目 \| 修改前 \| 修改后 \| 实测验证结果` Markdown 验收表 |

### 5. 常用参数一览

**通用 / 服务端参数**（同时支持 `--opt val` 与 `--opt=val`）：

| 参数 | 说明 |
| --- | --- |
| `--dry-run` | 模拟预览全部步骤与动态计算结果，不修改任何系统文件 |
| `--non-interactive` / `-y` | 非交互模式（仍严格保留“无有效公钥/未确认免密不关密码与旧端口”的防锁死铁律） |
| `--no-step-prompt` | 交互模式下跳过每一步的「是否执行此项优化」询问（仍保留免密/SSH 等关键安全确认） |
| `--auto-allow-listening` | （默认开启）自动放行当前公网 TCP/UDP 监听端口及 NAT/nft 重定向端口段（兼容八合一 / Hysteria2） |
| `--no-auto-allow-listening` | 关闭自动放行，仅放行 SSH 与 `--allow-ports` 显式指定的端口 |
| `--ssh-user <user>` | 指定目标 SSH 登录用户（默认 `SUDO_USER` 或 `root`） |
| `--ssh-port <port>` | 指定高位 SSH 端口（默认在 `20000–60000` 内随机挑选空闲端口） |
| `--pubkey-verified` | 声明已在本地完成免密实测（用于非交互模式下解锁第 6 项 Phase A） |
| `--disable-ssh-socket` | Ubuntu 22.04+/24.04 下切换回 `ssh.service`，而非通过 drop-in 覆盖 `ssh.socket` |
| `--allow-ports <list>` | 除 SSH 外额外放行的业务端口，逗号分隔（例：`80/tcp,443/tcp,443/udp`） |
| `--timezone <tz>` | 指定时区（默认 `Asia/Shanghai`） |
| `--skip-ntp` / `--skip-update` / `--skip-ssh-harden` / `--skip-check` | 分别跳过 NTP 校时、系统更新、SSH 改端口禁密码、外部 IP 纯净度检测 |
| `--allow-alpine-auto-upgrade` | 在 Alpine 下额外配置每周自动 `apk upgrade`（不自动重启） |
| `--only <1,2,...>` / `--skip <1,2,...>` | 仅运行或跳过指定编号步骤 |
| `--no-color` | 关闭彩色输出 |

**`local-client` 专用参数**：

| 参数 | 说明 |
| --- | --- |
| `--target <ip\|alias>` | 目标 VPS IP 或已有 SSH 别名 |
| `--user <user>` | 初始登录用户名（默认 `root`） |
| `--port <port>` | 当前 SSH 端口（默认 `22`） |
| `--new-port <port>` | 验证切换后的新高位 SSH 端口 |
| `--alias <name>` | 生成的 `~/.ssh/config` 别名（默认 `myvps`） |
| `--key <path>` | 指定本机私钥路径（默认 `~/.ssh/id_ed25519`） |
| `--check-old-port` | 配合 `--new-port` 检查旧端口是否已拒绝连接 |

### 6. 常见定制示例

```bash
# 仅跑网络与系统优化（BBR + TCP + journald + Swap），不动 SSH 与防火墙
sh vps_harden.sh --only 9,10,11,12

# 指定 SSH 端口与业务端口，非交互推进到 Phase A（不自动关 22，等本地测通再 confirm-ssh）
sh vps_harden.sh -y --pubkey-verified --ssh-port 34567 --allow-ports 80/tcp,443/tcp

# 仅跑 IP 纯净度只读体检（终端自动剥离控制字符并附 https://vpsding.com/ip/ 在线报告入口）
sh vps_harden.sh --only 14
```

### 7. 支持范围与防翻车要点

- **发行版与虚拟化**：完整适配 Debian / Ubuntu、RHEL / CentOS 7+ / Rocky / AlmaLinux / Fedora / Oracle / Amazon / openEuler / Anolis、Alpine、Arch、openSUSE 及无 init 容器，并对 Void / Gentoo / Slackware / NixOS（仅审计）提供识别与平滑兜底。
- **核心保护**：
  - 私钥绝不离开本机，粘贴公钥校验遇到私钥特征或危险字符立即拒收且不回显；
  - 修改 SSH 兼容 OpenSSH drop-in（`00-vps-harden.conf`）、非 drop-in 主配置、Ubuntu 22.04+/24.04 `ssh.socket`/`sshd.socket` 与 RHEL SELinux `semanage port`，收口时仅注释全局段冲突行并保留 `Match` 条件块；
  - 防火墙默认自动扫描并放行当前公网 TCP/UDP 监听端口及 `iptables`/`ip6tables`/`nftables` NAT 重定向跳跃端口段（自动过滤 `127.*`/`::1`/`::ffff:127.*` 回环并合并重叠区间，兼容八合一节点，也可通过 `--no-auto-allow-listening` 或交互输入 `none` 关闭）；零吞错放行 SSH 后才启用默认拒入站；`nftables` 使用独立幂等删表重建文件 `/etc/nftables.d/vps-harden.nft`，不覆写现有其他表；
  - 所有变更集中备份至 `/var/backups/vps_harden/<时间戳>/`，支持 `rollback --list` 与按编号交互回滚，关键步骤异常自动触发回滚，避免半成品配置锁死机器；
  - 容器环境自动跳过系统校时与 Swap/ZRAM 创建；无人值守安全更新明确禁止半夜自动重启。

更多兼容性矩阵与细节见 [docs/compatibility.md](docs/compatibility.md)。
