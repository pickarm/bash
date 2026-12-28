# 项目入口地图

本项目是面向代理节点 VPS（落地机、中转机、NAT 小鸡、无 init 容器）的主流 Linux 部署与管理脚本套件，包含：
- [xldj.sh](file:///c:/Users/冰淇淋/Documents/AI/bash/xldj.sh)：主管理脚本（`sing-box` + `Argo` + `Xray` 入口、`v16.0-linux-mainstream`）
- [advanced_relay.sh](file:///c:/Users/冰淇淋/Documents/AI/bash/advanced_relay.sh)：进阶中转与端口转发子脚本
- [xray_manager.sh](file:///c:/Users/冰淇淋/Documents/AI/bash/xray_manager.sh)：`Xray-core` 节点管理子脚本
- [parser.sh](file:///c:/Users/冰淇淋/Documents/AI/bash/parser.sh)：第三方节点分享链接解析器
- [vps_harden.sh](file:///c:/Users/冰淇淋/Documents/AI/bash/vps_harden.sh)：全 Linux 新购 VPS 初始化安全加固与网络/系统优化脚本（`v1.2.0`，含 `audit`、`apply`、`confirm-ssh`、`local-client`、`rollback [--list]`、`report`，默认自动放行公网监听/NAT 跳跃端口并逐项交互询问）

## 全局硬约束
- **换行符铁律**：全部 `.sh` 文件必须保持纯 LF（`CRLF=0`）。
- **范围收敛**：仅针对主流 VPS Linux（Debian/Ubuntu、RHEL/CentOS 7+/Rocky/Alma/Fedora/Oracle/Amazon、Alpine、Arch、openSUSE）及无 init 容器，保留 `systemd` / `openrc` / `direct` 三套服务托管，不堆砌非服务器冷门系统适配。
- **POSIX 引导**：`xldj.sh` 顶部 `#!/bin/sh` 引导段在 `exec bash` 前禁止使用 Bash 专属语法。
- **原业务契约不变**：保留 DNS 1.12+ 事务迁移、容器跳过系统校时与默认关闭校时策略、主脚本与 Xray 的原协议限制。

## 文档索引
- 兼容性矩阵、防火墙/SELinux 联动及修复清单：[docs/compatibility.md](file:///c:/Users/冰淇淋/Documents/AI/bash/docs/compatibility.md)
