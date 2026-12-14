# Clash VPS Kit

**用自己的 VPS 配一条私人代理线路。** 在电脑上运行一次向导，通过 SSH 安装服务，生成一份能导入 Clash Verge Rev 的本地配置。可选第二台 VPS 做故障切换。

[下载 ZIP](https://github.com/samuelyeung-space/clash-vps-kit/archive/refs/heads/main.zip) · [Clash Verge Rev 官方下载](https://github.com/clash-verge-rev/clash-verge-rev/releases) · [连通性与恢复](#故障排查) · [Mac 文件隧道助手](mac-helper/使用说明.txt)

| 你要做的事 | 工具会做的事 |
| --- | --- |
| 自备 VPS、SSH 登录方式和防火墙规则 | 检查端口，安装 Shadowsocks 服务，生成随机密码 |
| 在本机启动向导，核对服务器身份并确认 | 创建独立 systemd 服务，检查监听与公网 TCP 连通性 |
| 导入私有 YAML，按需打开系统代理 | 生成本地规则、可选主备组，提供检查和卸载命令 |

这是 TCP 应用代理，默认关闭 TUN。不提供免费节点，不代购服务器，不承诺所有应用和网络都能连接。请只管理你有权使用的服务器，遵守当地规定、云厂商条款和目标网站的访问要求。

## 1. 准备服务器

建议先用一台干净的 **Debian 12** VPS 做短期测试。脚本也识别 Ubuntu 24.04，需能从发行版软件源安装 `shadowsocks-libev`。服务器要有公网 IPv4、systemd、apt、Python 3 和 SSH。可以使用 root 或具备免交互 sudo 权限的云主机默认账户。不要为了运行脚本专门放宽 sudo 权限。

1. 先看你的宽带到机房的高峰期延迟、丢包和稳定性，再决定地区。不要仅凭机房标称的 1 Gbps 下单。看清每月出站额度、超额费和公网 IPv4 费用。
2. 若用 AWS Lightsail，在 [控制台](https://lightsail.aws.amazon.com/) 创建可用地区的 Linux 实例，选择支持公网 IPv4 的规格，保存 SSH 密钥。[绑定静态 IPv4](https://docs.aws.amazon.com/lightsail/latest/userguide/lightsail-create-static-ip.html) 后再生成配置。其他云厂商也可以。
3. 云防火墙和主机防火墙都需允许你的设备连接 SSH 和代理端口。默认分别为 TCP 22、443。尽量只允许你的公网来源地址。已有 HTTPS 网站占用 443 时改用 8443。不要关闭防火墙，不需要向公网开放 7897 或管理面板。
4. 用云商控制台或可信渠道核对主机指纹。先确认自己能用 SSH 登录。SSH 私钥始终留在本机。不要发给别人或上传到仓库。

## 2. 一次运行

电脑需要 [Python 3.9+](https://www.python.org/downloads/) 和 OpenSSH 客户端。解压 ZIP，先看一遍 [脚本](clashkit.py)。不用安装 Python 第三方包。

| 系统 | 启动方法 |
| --- | --- |
| macOS | 双击 `Start-Mac.command`，或在解压目录运行 `python3 clashkit.py` |
| Windows | 双击 `Start-Windows.cmd`，或运行 `py -3 clashkit.py` |
| Linux | 运行 `python3 clashkit.py` |

向导询问三件事。输入形如 `debian@你的公网IPv4` 的登录地址、私钥文件路径、可选备用机。使用 SSH 默认密钥时路径留空。核对主机信息后输入 `INSTALL`。首次 SSH 登录会提示核对指纹，指纹异常就停止。

只想看看配置长什么样，可以先运行 `python3 clashkit.py demo`。该命令不联网，只输出文档示例地址和无效密码。

### 直接使用命令行

将示例 IP 换成实际公网 IPv4。文档地址故意无法部署。私钥路径包含空格时请加引号。

```bash
# 单机，使用 8443
python3 clashkit.py install debian@192.0.2.10 --key "~/.ssh/vps.pem" --port 8443

# 两台不同 VPS，默认都使用 443 和 SSH 22
python3 clashkit.py install debian@192.0.2.10 --key "~/.ssh/primary.pem" \
  --backup ubuntu@198.51.100.20 --backup-key "~/.ssh/backup.pem"

# 仅检查远端服务和端口。端口与密钥参数应与安装时一致
python3 clashkit.py status debian@192.0.2.10 --key "~/.ssh/vps.pem" --port 8443
```

主备机共用 `--port` 与 `--ssh-port`。备用机没有指定 `--backup-key` 时会使用 SSH 默认身份。两台主机分开安装，第二台失败时第一台可能已经启用。修正后重跑会复用原密码。

## 3. 导入 Clash

安装完成后，终端会显示用户主目录下 `ClashKit-Private` 中新生成的 YAML 路径。**文件含代理密码，不能提交 Git、贴到 Issue、转发给朋友或放入公开网盘。** macOS/Linux 下目录权限为 700，文件为 600。Windows 用户需自行确认文件夹的账户访问权限。

1. 打开 Clash Verge Rev，在订阅或配置页导入本地 YAML，选择刚导入的配置。保留原订阅，方便回退。
2. 选择规则模式。默认只让本地网络直连，其余进入 `Internet` 组。若希望中国大陆常见域名和 IP 直连，安装时加 `--split-cn`，这需要可用的 GeoSite 和 GeoIP 数据，可能触发客户端下载。域名和 IP 分类并不总是准确。
3. 单机选 `Primary`。双机默认用 `Failover`，优先主机，每 60 秒测试一次。备用只保证有另一条可选路径。故障发生时旧连接仍可能断开，测试站故障也会影响判断。
4. 先运行下方测试，再开启系统代理。移动设备可通过你信任的私密方式导入兼容配置。不要把 SSH 私钥复制到另一台设备。

## 4. 测试速度与应用

```bash
python3 clashkit.py doctor
python3 clashkit.py doctor --speed
```

`doctor` 使用 curl 显式连接 `127.0.0.1:7897` 并请求 Google 的 HTTPS 204 测试页。`--speed` 额外向 Cloudflare 下载三次各 5 MB 的样本，统计完整样本的下载中位数，含连接时间。若客户端使用其他混合端口，加 `--local 端口号`。

| 验收项 | 怎么测 | 如何判断 |
| --- | --- | --- |
| 实际出口 | 在 Clash 连接页检查测试请求 | 目标请求使用了预期节点 |
| 主备切换 | 在受控测试中暂时停用主机上的专用服务，再恢复 | 新请求能走备用，恢复后能回主机。不要关闭 SSH |
| Codex | 在空目录让 Codex 新建临时文件，再读回随机标记 | 新任务和结果均可到达 |
| 桌面控制 | 让助手打开一个无敏感信息的窗口，切换标签再读回 | 需要看到切换后的状态 |
| 文件连接 | 用实际使用的文件连接读取刚写入的标记 | 单独验证文件通道 |
| 持续连接 | 单独使用目标线路，空闲几分钟再重做以上操作 | 旧 VPN 不应仍在承载流量 |

### Mac 上怎样确认 Codex 和桌面控制可以独立运行

网页、命令执行器、桌面控制和本机文件服务可能各自建立连接。请在 Mac 旁边做测试，提前准备好恢复原 VPN 的方法。远程操作中断后，助手可能无法替你回退。

1. 先确认 `doctor` 通过。在 Clash Verge Rev 的首页选择虚拟网卡模式，打开 TUN 并检查开关是否保持启用。若出现系统权限提示，请自行核对应用来源与权限。不要让两个 VPN 长时间同时管理默认路由。
2. 确认旧 VPN 已断开。开启 TUN 后通常无需再开系统代理。保留本机混合端口 7897，供明确指定代理的应用使用。切换后发起新请求，避免沿用旧连接。
3. 在你日常使用的终端运行 `python3 check_routes.py`。脚本向 ChatGPT 的公开诊断页发送三组请求，比较当前终端默认路径与显式代理的出口。只显示地区和是否相同，不输出 IP。默认路径保留已有代理环境变量。打不开该诊断页时不能据此判定整个 VPN 失效。
4. 发起新的本机 Codex 任务。可以只让它执行 `/usr/bin/uname -s` 和 `/bin/date -u`，检查返回的系统名和时间。再让桌面助手从 Clash 首页切到连接页、筛选相关连接、回到首页，确认界面确实变化。最后通过两个独立通道写入和读取同一段随机短文。等待几分钟后复测。
5. 如果只有文件服务不工作，再考虑下方的可选工具。它会使该服务依赖本机 7897。若系统重启后没有打开 Clash，应先启动 Clash。若希望单用其他 VPN，先恢复原文件服务配置，再退出 Clash。

**失败回退**　若切换导致网络中断，先关闭虚拟网卡，必要时关闭系统代理，重新连接原 VPN。如果使用了文件隧道助手，恢复原配置后再退出 Clash。短时通过测试不能保证长时间不断线。

## 故障排查

- **网页能开，Codex 或桌面却掉线**。有些后台程序不使用系统代理。先核对连接页，检查 WebSocket、DNS、应用登录和系统时间。过期的会话可能需要重新连接。不要把能访问 API 当作桌面控制正常的证据。
- **需要虚拟网卡**。确认 Clash 服务已安装，先保留本机操作能力和恢复路径，避免两个 VPN 同时控制默认路由。按需测试 TUN。它可能影响局域网、DNS 与其他 VPN。出错先关闭 TUN，再恢复原 VPN。这里的服务端只配置 TCP，TUN 不能凭空补足 UDP 服务。
- **只有 Mac 本机文件服务掉线**。仓库附带一个[可选的原生工具](mac-helper/使用说明.txt)，仅适用于符合预期的 LocalComputerMCP 启动项。它只设置该服务的控制连接，不会修复 Codex 主程序、桌面控制或所有网络流量。Apple 芯片 Mac、macOS 14+、Xcode 命令行工具齐备后，进入 `mac-helper` 运行 `/bin/bash qa/Build.sh`。检查源码后打开 `build/文件隧道助手.app`。切回其他 VPN 并退出 Clash 前先用该工具恢复原配置。
- **速度偏低**。分别测早晚高峰，记录三次中位数，检查旧 VPN 是否叠加、主机 CPU 和出站额度。100 Mbps 理论上约为 12.5 MB/s，实际还要扣除开销。可将主备设在不同机房或不同运营商。
- **端口不通**。先看云防火墙、主机防火墙、IP 是否发生变化，再用 `sudo systemctl status clash-vps-kit` 检查服务。不要把日志中的地址、用户名或凭据原样贴到公开页面。
- **软件包不可用**。确认版本，运行 `apt-cache policy shadowsocks-libev` 检查候选版本。不要从不明站点粘贴 root 脚本。安装程序没有修改 SSH、云设置或防火墙的权限逻辑。

## 5. 恢复、轮换和卸载

先把客户端切回原订阅或关掉系统代理、TUN。要撤销服务器配置，逐台运行下面的命令并输入 `REMOVE`。如果之前改过端口，记得附上相同的 `--port` 和 `--ssh-port`。

```bash
python3 clashkit.py remove debian@192.0.2.10 --key "~/.ssh/vps.pem"
```

卸载会停止并移除本项目的服务和密码。不会卸载系统包、修改防火墙、删除实例或停止云计费。确认不再使用后，自行收回入站规则、清理本地配置并释放不需要的云资源。密码泄露时，先限制入站，移除并重新安装服务，重新导入配置。

## 实现与验证范围

- 使用发行版的 [shadowsocks-libev](https://manpages.debian.org/bookworm/shadowsocks-libev/ss-server.1.en.html)，加密方式 `chacha20-ietf-poly1305`。密码由 VPS 生成，通过 SSH 返回本机。服务配置位于 `/etc/clash-vps-kit/server.json`。systemd 使用单独的动态用户和凭据目录。软件包安装可能同时安装发行版自带的默认服务，请核查额外监听端口和云防火墙。
- 参考 [Mihomo 节点](https://wiki.metacubex.one/en/config/proxies/ss/)、[主备组](https://wiki.metacubex.one/en/config/proxy-groups/fallback/) 和 [OpenAI 文件隧道代理设置](https://github.com/openai/tunnel-client/blob/master/docs/configuration.md)。
- 本地检查用 `python3 -m unittest -v`。已用 Mihomo 检查示例配置，测试包含输入校验、密钥处理、权限、分流和测速。尚未在全新的付费实例上完成公开脚本的端到端实机验证。不要直接部署到生产主机。

发现问题时，请只提供操作系统、客户端版本、步骤和脱敏后的报错。欢迎提交可复现的改进。

[MIT License](LICENSE)
