# bash

本仓库维护面向 Linux VPS 的部署与运维脚本套件，核心脚本如下：

- `xldj.sh`：主管理脚本（`sing-box` + `Argo` + `Xray` 入口）
- `advanced_relay.sh`：进阶中转与端口转发子脚本
- `xray_manager.sh`：`Xray-core` 节点管理子脚本
- `parser.sh`：第三方节点分享链接解析器
- `vps_harden.sh`：全 Linux 新购 VPS 初始化安全加固与网络/系统优化面板（`v1.3.2`，快捷命令 **`vpsh`**，支持一键安装呼出、纯交互菜单、一键放行八合一端口与 NAT 跳跃段、可选**带密码/仅密钥**高位端口与禁用 22、交互式安全自更新及多版本回滚）

---

## `vps_harden.sh`（快捷命令：`vpsh`）使用方法

### 1. 一键安装并立即呼出纯交互面板（推荐，像 `vasma` 一样用）

在 VPS 上直接执行以下任一命令，会自动下载到 `/usr/local/bin/vpsh`、赋权并立即进入纯交互式中文菜单（精简系统如 Alpine 若缺 `bash` 会自动安装）：

```bash
# curl 版（一键安装并运行）
curl -fsSL https://raw.githubusercontent.com/pickarm/bash/main/vps_harden.sh -o /usr/local/bin/vpsh && chmod +x /usr/local/bin/vpsh && vpsh

# 或 wget 版（一键安装并运行）
wget -qO /usr/local/bin/vpsh https://raw.githubusercontent.com/pickarm/bash/main/vps_harden.sh && chmod +x /usr/local/bin/vpsh && vpsh
```

> [!TIP]
> 以后在任意目录直接输入 **`vpsh`** 即可呼出面板！想更新时直接在菜单选 **`[17] 检查并交互式更新脚本`**（或运行 `vpsh update`），会先校验 HTTPS 来源、体积、无 CRLF 与 `bash -n` 语法、对比版本与哈希、备份旧版脚本后再询问是否更新并热重载新版菜单。
> 请**先下载保存成文件再运行**，不要使用 `curl ... | sh` 管道执行。

### 2. 主菜单能做什么（输入数字即用）

- **`[1]` 一键全流程加固向导**：按 0→14 安全顺序逐项说明并询问 `y`（执行）/ `n`（跳过）/ `q`（安全中止），支持随时中断与回滚。
- **`[2]` 只读环境侦测与安全基线审计**：零修改检查系统、SSH/`ssh.socket`、防火墙、`authorized_keys` 指纹、计划任务、自定义服务与监听端口。
- **`[3]` 一键放行 / 管理防火墙端口**（八合一用户高频）：
  - 一键自动放行全部公网 TCP/UDP 监听端口 + `iptables`/`ip6tables`/`nftables` NAT `PREROUTING` 跳跃端口段；
  - 手动一键放行单端口、多端口、`both` 双协议或端口段（如 `80/tcp,443/both,20000-50000/udp`）；
  - 一键移除已放行端口（自动支持 `nftables` 集合规则剔除，且严格拦截包含当前 SSH 端口的移除操作防锁死）。
- **`[4]`–`[12]` 单项独立优化**：系统更新与工具、时区与 NTP、SSH 安全加固子菜单（公钥/两阶段改端口/收口禁密码/`~/.ssh/config`）、Fail2ban 管理（安装/状态/解封 IP）、ZRAM/Swap 自适应、`journald` 限容、原生 BBR+fq、TCP 跨国调优、无人值守安全更新（禁自动重启）。
- **`[13]`–`[15]` 体检、报告与回滚**：IP 纯净度只读体检（附 `https://vpsding.com/ip/`）、查看 Markdown 验收对比表、查看历史备份列表并按编号交互回滚。
- **`[16]`–`[17]` 脚本自身管理**：安装/卸载快捷命令 `vpsh`、交互式安全检查并更新脚本。

### 3. 本地电脑准备 Ed25519 密钥（推荐在加固 SSH 前执行）

私钥只保存在**你本地电脑 `~/.ssh/`**，绝不上传服务器：

```bash
curl -fsSL https://raw.githubusercontent.com/pickarm/bash/main/vps_harden.sh -o vps_harden.sh
bash vps_harden.sh local-client --target <VPS_IP或SSH别名> --user root --port 22 --alias myvps

# 切换高位 SSH 端口后，复核新端口免密成功且旧端口已拒绝，并生成 ~/.ssh/config 片段
bash vps_harden.sh local-client --target <VPS_IP> --user root --port 22 --new-port <新端口> --check-old-port --alias myvps
```

### 4. 常用快捷子命令（CLI 向后兼容）

```bash
vpsh                         # 进入纯交互式编号主菜单（TTY 默认）
vpsh audit                   # 仅做 0+1 只读侦测与安全审计
vpsh ports                   # 直接进入一键放行 / 管理防火墙端口子菜单
vpsh allow-listening         # 一键自动放行全部公网监听 + NAT/nft 跳跃端口段
vpsh allow 80/tcp,443/both,20000-50000/udp   # 命令行一键放行指定端口或端口段
vpsh apply                   # 执行 0→14 全流程加固（默认逐项询问）
vpsh --dry-run               # 模拟预览全部步骤与动态计算参数（零修改）
vpsh --keep-password -y      # 保留密码登录，仅更换高位 SSH 端口（停驻 Phase A，测通后 disable-22）
vpsh disable-22 --keep-password  # 禁用 22 端口但保留密码登录（配合 Fail2ban + 强密码）
vpsh disable-22              # 测通高位端口后禁用 22 端口（自动延续 Phase A 所选认证方式）
vpsh confirm-ssh             # 同 disable-22：收口 SSH 至高位端口并更新 Fail2ban
vpsh report                  # 查看最近一次验收对比表
vpsh rollback --list         # 查看历史备份列表
vpsh rollback                # 交互列出编号选择回滚到指定历史（也可直接传目录路径）
vpsh update                  # 交互式检查并安全更新脚本
vpsh install / uninstall     # 安装或卸载 /usr/local/bin/vpsh
```

### 5. 常用参数一览

同时支持 `--opt val` 与 `--opt=val`：

| 参数 | 说明 |
| --- | --- |
| `--dry-run` | 模拟预览全部步骤与动态计算结果，不修改任何系统文件 |
| `--non-interactive` / `-y` | 非交互模式（仍保留“无有效公钥/未确认免密不关密码与旧端口”的防锁死铁律） |
| `--no-step-prompt` | 交互模式下跳过每一步的「是否执行此项优化」询问（仍保留免密/SSH 等关键安全确认） |
| `--auto-allow-listening` | （默认开启）自动放行当前公网 TCP/UDP 监听端口及 NAT/nft 重定向端口段 |
| `--no-auto-allow-listening` | 关闭自动放行，仅放行 SSH 与 `--allow-ports` 显式指定的端口 |
| `--ssh-user <user>` | 指定目标 SSH 登录用户（默认 `SUDO_USER` 或 `root`） |
| `--ssh-port <port>` | 指定高位 SSH 端口（默认在 `20000–60000` 内随机挑选空闲端口） |
| `--pubkey-verified` | 声明已在本地完成免密实测（用于非交互模式下解锁第 6 项 Phase A） |
| `--keep-password` | 换高位端口及禁用 22 时保留密码登录（无需强制公钥，建议配合 Fail2ban + 强密码） |
| `--disable-password` | 换高位端口及禁用 22 时显式关闭密码登录（默认，需先验证公钥） |
| `--disable-ssh-socket` | Ubuntu 22.04+/24.04 下切换回 `ssh.service`，而非 override `ssh.socket` |
| `--allow-ports <list>` | 除 SSH 外额外放行的业务端口（例：`80/tcp,443/tcp,443/udp`） |
| `--timezone <tz>` | 指定时区（默认 `Asia/Shanghai`） |
| `--skip-ntp` / `--skip-update` / `--skip-ssh-harden` / `--skip-check` | 分别跳过 NTP 校时、系统更新、SSH 改端口禁密码、外部 IP 纯净度检测 |
| `--allow-alpine-auto-upgrade` | 在 Alpine 下额外配置每周自动 `apk upgrade`（不自动重启） |
| `--only <1,2,...>` / `--skip <1,2,...>` | 仅运行或跳过指定编号步骤 |
| `--no-color` | 关闭彩色输出 |

### 6. 支持范围与防翻车要点

- **发行版与虚拟化**：完整适配 Debian / Ubuntu、RHEL / CentOS 7+ / Rocky / AlmaLinux / Fedora / Oracle / Amazon / openEuler / Anolis、Alpine、Arch、openSUSE 及无 init 容器，并对 Void / Gentoo / Slackware / NixOS（仅审计）提供识别与平滑兜底。
- **核心保护**：
  - 私钥绝不离开本机，粘贴公钥遇到私钥特征或危险字符立即拒收且不回显；
  - 修改 SSH 兼容 OpenSSH drop-in（`00-vps-harden.conf`）、非 drop-in 主配置、Ubuntu 22.04+/24.04 `ssh.socket`/`sshd.socket` 与 RHEL SELinux `semanage port`，收口时仅注释全局段冲突行并保留 `Match` 条件块；
  - 防火墙零吞错放行 SSH 后才启用默认拒入站；移除端口时自动拦截包含当前 SSH 端口的单端口或端口段；`nftables` 使用独立幂等删表重建文件 `/etc/nftables.d/vps-harden.nft`，不覆写现有其他表，且支持集合内端口精准剔除；
  - 所有变更集中备份至 `/var/backups/vps_harden/<时间戳>/`（同秒自动加序号防撞名），支持 `rollback --list`、交互按编号回滚与异常自动回滚；
  - 容器环境自动跳过系统校时与 Swap/ZRAM 创建；无人值守安全更新明确禁止半夜自动重启。

更多兼容性矩阵与细节见 [docs/compatibility.md](file:///c:/Users/冰淇淋/Documents/AI/bash/docs/compatibility.md)。
