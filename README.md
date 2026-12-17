# Debian-Scripts

自用 Debian / Ubuntu / Proxmox VE 运维脚本与工具集合。

## 脚本总览

| 路径 | 形态 | 功能简介 | 适用环境 |
|---|---|---|---|
| `Debian_Manager/Debian_Manager.sh` | 单文件产物（含源码与测试） | Debian 系统综合运维菜单与 CLI 工具 | Debian 11 / 12 / 13（`root`） |
| `InstallNET_Debian_Ubuntu.sh` | 独立 Bash 脚本 | Debian / Ubuntu 网络重装与 raw 磁盘镜像写入 | 非容器 Debian / Ubuntu，`amd64` / `arm64`，含 GRUB（`root`） |
| `PQS_Manager.sh` | 自解压安装包 | PQS 落地机 IP 巡检换 IP 与 Realm 转发管理 | Linux `x86_64` / `aarch64`，`systemd`，`/usr/bin/python3` 3.11+，`ss`、`flock`（`root`） |
| `Disable_IPv6_DNS_DNSProxy.sh` | 独立 Bash 脚本 | 安装 AdGuard `dnsproxy` 禁用 IPv6 DNS 解析 | Debian / Ubuntu，`systemd`（`root`） |
| `Telegram_IP_Change_Notifier.sh` | 独立 Bash 脚本 | 公网 IPv4 变更检测与 Telegram Bot 推送 | Linux，`bash` + `curl`（可选 `jq`） |
| `PVE_Source/` | 第三方 ELF 二进制包 | Proxmox VE 换源与优化辅助工具 | Proxmox VE x86-64（`root`） |

## 使用说明

### Debian_Manager

源码位于 `Debian_Manager/Source/`，单文件交付产物为 `Debian_Manager/Debian_Manager.sh`，集成系统状态总览、网络诊断、APT 镜像源与强制 IPv4、IPv6 开关与限时确认回滚、DNS 强制 TCP、SSH 换钥与端口策略、UFW 与 Fail2Ban、BBR / Swap / 时区维护以及事务快照回滚。

```bash
# 以 root 进入中文交互菜单
bash Debian_Manager/Debian_Manager.sh

# 查看 CLI 子命令（如 status、diagnose、ipv6 status、bbr enable、rollback list）
bash Debian_Manager/Debian_Manager.sh --help

# 修改 Debian_Manager/Source/lib/ 后重新构建产物与运行离线回归
bash Debian_Manager/Source/build.sh
bash Debian_Manager/Source/tests/run_tests.sh
```

### InstallNET_Debian_Ubuntu.sh

准备一次性 GRUB 引导以重装 Debian 11 / 12 / 13、Ubuntu 20.04 / 22.04 / 24.04，或直接写入自定义 raw 磁盘镜像（`.gz`、`.xz`、`.img`、`.raw`）；支持 CN / Global 镜像池自动故障转移、静态或双栈网络、RAID / LVM、密码或 SSH 公钥、BBR 与 Fail2Ban。

运行前提与注意事项：

- 须以 `root` 在**非容器**（不支持 LXC / OpenVZ / Docker / Podman / WSL）的 Debian 或 Ubuntu 主机上执行；
- 正常重装依赖主机 `/boot/grub/grub.cfg` 与 GRUB 工具（无可用 GRUB 时可用 `--loader` 仅导出内核与 initrd）；Ubuntu 与自定义镜像目标不支持已启用 UEFI Secure Boot 的主机；
- 自动重装 Debian / Ubuntu 模式（非 `--image` 且非 `--allbymyself`）下，省略 `--password` 且未传 `--ssh-key` 时会自动生成 16 位随机 root 密码并启用 SSH root 密码登录；仅传 `--ssh-key` 时禁用 root 密码登录。`--image` 保留镜像自身系统配置，`--allbymyself` 进入 Debian 交互安装，两者均跳过脚本凭据配置；
- 普通 GRUB 模式执行后**不会自动重启**，下次经 GRUB 重启时开始覆盖目标磁盘；`--loader` 模式仅将 `vmlinuz` 与 `initrd.img` 导出至 `$HOME/loader` 并打印内核参数，普通重启不会触发安装，须自行使用输出的内核参数引导。

```bash
# 查看完整参数
bash InstallNET_Debian_Ubuntu.sh --help

# 远程下载并重装示例（海外主机可直接去掉 https://gh-proxy.com/ 前缀；省略 --password 将自动生成 16 位随机强密码，如需自定义可附加 --password 或 --ssh-key）
wget -qO InstallNET_Debian_Ubuntu.sh \
  'https://gh-proxy.com/https://raw.githubusercontent.com/CarterLeeAlt/Debian-Scripts/main/InstallNET_Debian_Ubuntu.sh' \
&& bash InstallNET_Debian_Ubuntu.sh \
  --debian 12 \
  --hostname 'vmserver' \
  --cloudkernel 0

# 重装 Debian 13（默认目标；省略 --password 将自动生成随机强密码，自定义请替换为实际强密码）
bash InstallNET_Debian_Ubuntu.sh --debian 13

# 重装 Ubuntu 24.04 并配置 SSH 公钥（传入已存在的公钥文件路径，或完整单行 OpenSSH 公钥）
bash InstallNET_Debian_Ubuntu.sh --ubuntu 24.04 --ssh-key /path/to/id_ed25519.pub

# 写入自定义 raw 磁盘镜像
bash InstallNET_Debian_Ubuntu.sh --image 'https://example.com/disk.raw.gz'
```

### PQS_Manager.sh

自解压单文件安装包，用于部署 PQS 落地机 IP 巡检换 IP 与 Realm 端口转发管理（安装到 `/opt/pqs-manager`，配置 `pqs-monitor.service` 与 `pqs-realm.service`）。安装要求 `root`、`systemd`、固定路径 `/usr/bin/python3` 为 3.11 或更新版本，以及 `ss` 和 `flock`（首次自动下载 Realm 时还需 `curl`）。

```bash
# 打开交互式菜单（已安装且有更新时选择「原地升级」，日常管理可直接运行 pqs）
bash PQS_Manager.sh

# 查看帮助
bash PQS_Manager.sh --help

# 无交互安装（首次从标准输入读取两行：第 1 行为查询 IP 网址，第 2 行为更换 IP 网址）
printf '%s\n%s\n' 'https://example.com/show-ip' 'https://example.com/change-ip' | bash PQS_Manager.sh install --non-interactive

# 已安装主机原地升级（以 root 运行，无须输入接口网址）
bash PQS_Manager.sh install --non-interactive

# 无交互卸载：会跳过确认并删除整个 /opt/pqs-manager（含 config.json、realm.toml、data.db），操作前请先备份
# 加 --keep-realm 可保留 /usr/local/bin/realm
bash PQS_Manager.sh uninstall --non-interactive
```

原地升级保留 `/opt/pqs-manager` 中的 `config.json`、`data.db` 及其 SQLite 辅助文件、`realm.toml` 和 `realm` 链接，同时保留 `/usr/local/bin/realm`。管理程序或服务单元有变化时重启 `pqs-monitor.service`。若旧版 `pqs` 菜单仍打开，升级后请退出并重新运行 `pqs`。

### Disable_IPv6_DNS_DNSProxy.sh

停用 `systemd-resolved`，按主机架构安装 AdGuard `dnsproxy`（`v0.74.0`）监听 `127.0.0.1:53` 并启用 `--ipv6-disabled`，写入 `/etc/resolv.conf`；若系统具备 `chattr` 且文件系统支持不可变属性，还会以 `chattr +i` 锁定该文件防止覆盖（不支持时将打印警告并继续）。

```bash
# 以 root 运行，按提示选择区域（1：国际 VPS，2：中国大陆 VPS）
bash Disable_IPv6_DNS_DNSProxy.sh

# 若主机成功加锁，后续手动修改 DNS 前先解除不可变锁
chattr -i /etc/resolv.conf
```

### Telegram_IP_Change_Notifier.sh

轮询多个公网 IP 检测接口获取当前 IPv4，与 `/var/tmp/last_public_ip.txt` 比对，检测到 IP 变更时通过 Telegram Bot API 发送告警。

使用时请先以仅运行账号可读写的权限（`0600`）将脚本复制到仓库外的部署路径（例如 `/usr/local/bin/Telegram_IP_Change_Notifier.sh`），再在**部署副本**顶部填写节点信息与真实 Telegram 配置（`NODE_NAME`、`NODE_TAG`、`BOT_TOKEN`、`CHAT_ID`），切勿将真实凭据写入仓库工作区或留在其他本地账号可读的文件中：

```bash
# 以 0600 权限复制到仓库外，填写部署副本中的 BOT_TOKEN / CHAT_ID 后运行
install -m 600 Telegram_IP_Change_Notifier.sh /usr/local/bin/Telegram_IP_Change_Notifier.sh
bash /usr/local/bin/Telegram_IP_Change_Notifier.sh

# 通过 cron 每 5 分钟定时检测示例
*/5 * * * * /bin/bash /usr/local/bin/Telegram_IP_Change_Notifier.sh
```

### PVE_Source

来自 `https://bbs.x86pi.com/thread?topicId=20` 的 Proxmox VE 换源与优化工具包，包含 `pve_source`、`pve_source_1`、`pve_source_2`、`pve_source_3` 四个第三方编译二进制文件，具体见 `PVE_Source/README.md`。

使用时请保留这 4 个二进制文件的原始文件名，将它们放到目标主机的 `/root/` 目录下赋权并运行：

```bash
cd /root
chmod +x pve_source pve_source_1 pve_source_2 pve_source_3
./pve_source
```
