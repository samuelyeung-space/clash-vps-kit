#!/usr/bin/env python3
"""Clash VPS Kit | Local wizard for personal, authorized servers. Python 3.9+."""
import argparse
import ipaddress
import json
import os
from pathlib import Path
import re
import shutil
import socket
import statistics
import subprocess
import sys
import time

REMOTE = r'''"""Privileged half. Sent to the user's own VPS on stdin over SSH."""
import fcntl
import json
import os
import pathlib
import secrets
import shutil
import socket
import stat
import subprocess
import sys
import time

Path = pathlib.Path
NAME = "clash-vps-kit.service"
UNIT = Path("/etc/systemd/system") / NAME
FOLDER = Path("/etc/clash-vps-kit")
CONF = FOLDER / "server.json"
CIPHER = "chacha20-ietf-poly1305"
BODY = """# Owned by clash-vps-kit v1
[Unit]
Description=Private Shadowsocks TCP server
After=network-online.target
Wants=network-online.target
[Service]
DynamicUser=yes
LoadCredential=server.json:/etc/clash-vps-kit/server.json
ExecStart=/usr/bin/ss-server -c %d/server.json
Restart=on-failure
RestartSec=4
NoNewPrivileges=yes
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
PrivateDevices=yes
ProtectKernelTunables=yes
ProtectControlGroups=yes
RestrictSUIDSGID=yes
RestrictAddressFamilies=AF_INET AF_INET6 AF_UNIX
AmbientCapabilities=CAP_NET_BIND_SERVICE
CapabilityBoundingSet=CAP_NET_BIND_SERVICE
IPAddressDeny=169.254.0.0/16 10.0.0.0/8 192.168.0.0/16 172.16.0.0/12 100.64.0.0/10 fd00::/8 fe80::/10
UMask=0077
LimitNOFILE=32768
[Install]
WantedBy=multi-user.target
"""


def run(*cmd):
    subprocess.run(cmd, check=True, stdin=subprocess.DEVNULL,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, timeout=300)


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def owned_file(path, mode):
    st = path.lstat()
    require(stat.S_ISREG(st.st_mode) and st.st_nlink == 1 and st.st_uid == 0
            and stat.S_IMODE(st.st_mode) == mode, "unsafe")


def config():
    st = FOLDER.lstat()
    require(stat.S_ISDIR(st.st_mode) and st.st_uid == 0
            and stat.S_IMODE(st.st_mode) == 0o700, "unsafe")
    owned_file(UNIT, 0o644)
    owned_file(CONF, 0o600)
    require(UNIT.read_text() == BODY, "conflict")
    obj = json.loads(CONF.read_text())
    require(obj.get("method") == CIPHER and obj.get("mode") == "tcp_only"
            and isinstance(obj.get("password"), str) and len(obj["password"]) == 43
            and type(obj.get("server_port")) is int, "conflict")
    return obj


def check(port):
    for _ in range(12):
        time.sleep(0.5)
        try:
            run("systemctl", "is-active", "--quiet", NAME)
            with socket.create_connection(("127.0.0.1", port), timeout=1):
                return
        except (OSError, subprocess.CalledProcessError):
            pass
    raise ValueError("inactive")


def install(port):
    if os.path.lexists(FOLDER) or os.path.lexists(UNIT):
        obj = config()
        require(obj["server_port"] == port, "conflict")
        check(port)
        return obj
    require(not any(os.path.lexists(Path(d) / NAME) for d in
                    ("/run/systemd/system", "/usr/lib/systemd/system", "/lib/systemd/system")),
            "conflict")
    with socket.socket() as sock:
        try:
            sock.bind(("0.0.0.0", port))
        except OSError:
            raise ValueError("busy")
    if not Path("/usr/bin/ss-server").exists():
        run("apt-get", "-o", "Acquire::Retries=2", "update")
        run("apt-get", "-y", "--no-install-recommends", "install", "shadowsocks-libev")
    require(Path("/usr/bin/ss-server").is_file(), "package")
    obj = dict(server="0.0.0.0", server_port=port, method=CIPHER,
               mode="tcp_only", password=secrets.token_urlsafe(32), timeout=300)
    FOLDER.mkdir(mode=0o700)
    created = []
    enabled = False
    try:
        for path, content, mode in [(CONF, json.dumps(obj), 0o600), (UNIT, BODY, 0o644)]:
            with path.open("x") as f:
                created.append(path)
                f.write(content)
                os.fchmod(f.fileno(), mode)
        run("systemctl", "daemon-reload")
        enabled = True
        run("systemctl", "enable", "--now", NAME)
        check(port)
        return obj
    except Exception:
        if enabled:
            run("systemctl", "disable", "--now", NAME)
        for path in reversed(created):
            path.unlink()
        FOLDER.rmdir()
        run("systemctl", "daemon-reload")
        raise


def dispatch(action, port):
    require(os.geteuid() == 0 and not sys.stdin.isatty(), "root")
    require(port == 443 or 1024 <= port <= 65535, "port")
    os.umask(0o077)
    os.environ["PATH"] = "/usr/sbin:/usr/bin:/sbin:/bin"
    os.environ["DEBIAN_FRONTEND"] = "noninteractive"
    require(Path("/run/systemd/system").is_dir() and shutil.which("apt-get"), "platform")
    release = dict(line.split("=", 1) for line in Path("/etc/os-release").read_text().splitlines()
                   if "=" in line and not line.startswith("#"))
    os_id = (release.get("ID", "").strip('"'), release.get("VERSION_ID", "").strip('"'))
    require(os_id in {("debian", "12"), ("ubuntu", "24.04")}, "platform")
    with open("/run/clash-vps-kit.lock", "a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if action == "install":
            return {"secret": install(port)["password"]}
        obj = config()
        require(obj["server_port"] == port, "conflict")
        if action == "remove":
            run("systemctl", "disable", "--now", NAME)
            UNIT.unlink()
            CONF.unlink()
            FOLDER.rmdir()
            run("systemctl", "daemon-reload")
            return {"removed": True}
        require(action == "status", "action")
        check(port)
        return {"active": True}


if __name__ == "__main__":
    if sys.stdout.isatty():
        sys.exit("Use the local launcher via SSH.")
    try:
        result = dispatch(sys.argv[1], int(sys.argv[2]))
    except ValueError as exc:
        result = {"error": str(exc) if type(exc) is ValueError else "invalid"}
    except subprocess.CalledProcessError as exc:
        result = {"error": "package" if exc.cmd[0] == "apt-get" else "service"}
    except (OSError, subprocess.TimeoutExpired, KeyError, IndexError):
        result = {"error": "system"}
    print(json.dumps(result))
'''
CIPHER = "chacha20-ietf-poly1305"
PORT = 7897
PING = "https://www.gstatic.com/generate_204"
ERRORS = {
    "root": "需要 root 或免交互 sudo。请先通过 SSH 确认权限。",
    "busy": "端口已占用。不要停用原服务，改用 --port 8443 并核对防火墙。",
    "platform": "只支持使用 systemd 的 Debian 12 或 Ubuntu 24.04。",
    "unsafe": "配置权限或所有者不符合要求，已停止。",
    "conflict": "已有配置、版本或端口不匹配。请检查原部署，勿直接覆盖。",
    "package": "请检查 apt 软件源、网络及 shadowsocks-libev 是否可用。",
    "inactive": "服务未通过本机监听检测。请在 VPS 查看 systemctl status clash-vps-kit。",
    "service": "systemd 操作失败，请在服务器上检查服务状态。",
}


class Problem(Exception):
    pass


def number(value):
    if not re.fullmatch(r"[0-9]{1,5}", str(value)) or not 1 <= int(value) <= 65535:
        raise Problem("端口应为 1 至 65535。")
    return int(value)


def target(value):
    user, sep, host = value.strip().partition("@")
    if not sep or not re.fullmatch(r"[a-z_][a-z0-9_-]{0,31}", user):
        raise Problem("请填写 用户名@公网IPv4，例如 debian@你的公网IP。")
    try:
        addr = ipaddress.IPv4Address(host)
    except ValueError:
        raise Problem("请使用公网 IPv4，不接受域名、SSH 别名或额外参数。")
    if not addr.is_global or addr.is_multicast or addr.is_reserved:
        raise Problem("请使用真实的公网单播 IPv4，不能使用示例地址。")
    return user, str(addr)


def identity(path):
    if not path:
        return None
    p = Path(path).expanduser().resolve()
    if not p.is_file():
        raise Problem("找不到 SSH 私钥。请填本机路径，勿粘贴密钥内容。")
    return str(p)


def ssh_args(server, key, ssh_port, port, action):
    user, host = target(server)
    if action not in {"install", "status", "remove"}:
        raise Problem("操作不存在。")
    cmd = ["ssh", "-T", "-o", "ConnectTimeout=12", "-o", "StrictHostKeyChecking=ask",
           "-o", "ForwardAgent=no", "-o", "ClearAllForwardings=yes",
           "-o", "ServerAliveInterval=20", "-p", str(number(ssh_port))]
    if key:
        cmd += ["-o", "IdentitiesOnly=yes", "-i", key]
    cmd += [user + "@" + host]
    if user != "root":
        cmd += ["sudo", "-n"]
    return cmd + ["/usr/bin/python3", "-I", "-", action, str(number(port))]


def remote(server, key, ssh_port, port, action):
    cmd = ssh_args(server, key, ssh_port, port, action)
    p = subprocess.run(cmd, input=REMOTE.encode(), stdout=subprocess.PIPE, timeout=720)
    if p.returncode:
        raise Problem("SSH 或远端 Python 执行失败。核对主机指纹、登录用户名、密钥和 sudo 权限。")
    try:
        data = json.loads(p.stdout)
    except (ValueError, UnicodeError):
        raise Problem("服务端响应异常。为保护配置，不打印原文。")
    if not isinstance(data, dict):
        raise Problem("服务端响应无效。")
    if "error" in data:
        raise Problem(ERRORS.get(str(data["error"]), "无法确认远端状态，请检查服务文件及 systemd 日志。"))
    if action == "install":
        secret = data.get("secret")
        if not isinstance(secret, str) or not re.fullmatch("[A-Za-z0-9_-]{43}", secret):
            raise Problem("服务端返回的凭据格式错误，未生成配置。")
        return secret
    if data.get({"status": "active", "remove": "removed"}[action]) is not True:
        raise Problem("服务端未确认操作。")


def profile(nodes, local=PORT, split=False):
    if len(nodes) not in (1, 2):
        raise Problem("需要一台主机，最多再加一台备用主机。")
    proxies = [dict(name=name, type="ss", server=host, port=port, cipher=CIPHER,
                    password=secret, udp=False)
               for name, (host, port, secret) in zip(("Primary", "Backup"), nodes)]
    names = [p["name"] for p in proxies]
    groups = []
    if len(proxies) == 2:
        groups.append({"name": "Failover", "type": "fallback", "proxies": names,
                       "url": PING, "interval": 60, "timeout": 5000, "lazy": False})
    groups.append({"name": "Internet", "type": "select",
                   "proxies": (["Failover"] if len(proxies) == 2 else []) + names})
    rules = ["DOMAIN,localhost,DIRECT", "DOMAIN-SUFFIX,local,DIRECT"]
    rules += ["IP-CIDR," + net + ",DIRECT,no-resolve" for net in
              ("127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16")]
    rules += ["IP-CIDR6," + net + ",DIRECT,no-resolve" for net in ("::1/128", "fc00::/7", "fe80::/10")]
    if split:
        rules += ["DOMAIN-SUFFIX,cn,DIRECT", "GEOSITE,cn,DIRECT", "GEOIP,CN,DIRECT"]
    return {"mixed-port": number(local), "allow-lan": False, "bind-address": "127.0.0.1",
            "mode": "rule", "log-level": "warning", "ipv6": False, "tun": {"enable": False},
            "proxies": proxies, "proxy-groups": groups, "rules": rules + ["MATCH,Internet"]}


def yaml_text(data):
    # JSON flow arrays with quoted strings are valid YAML. No external YAML dependency.
    return "".join(k + ": " + json.dumps(v, ensure_ascii=False) + "\n" for k, v in data.items())


def save(data, directory):
    directory = directory.expanduser()
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    if directory.is_symlink() or not directory.is_dir():
        raise Problem("配置目录异常，已停止。")
    if os.name == "posix":
        st = directory.stat()
        if st.st_uid != os.getuid() or st.st_mode & 0o077:
            raise Problem("请使用本人独占的配置目录，权限应为 700。")
    import secrets
    dest = directory / ("ClashKit-" + secrets.token_hex(4) + ".yaml")
    content = yaml_text(data)
    fd = os.open(dest, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        f.write(content)
    return dest


def port_test(host, port):
    start = time.monotonic()
    try:
        with socket.create_connection((host, port), timeout=5):
            return str(round(1000 * (time.monotonic() - start))) + " ms"
    except OSError:
        return None


def doctor(port, speed):
    if not shutil.which("curl"):
        raise Problem("请先安装 curl。")
    cmd = ["curl", "-q", "-fsS", "--connect-timeout", "5", "--max-time", "20",
           "--proxy", "http://127.0.0.1:" + str(port), "--noproxy", "",
           "--proto", "=https", "--output", os.devnull, "--write-out",
           "%{http_code} %{size_download} %{time_total}"]
    if not port_test("127.0.0.1", port):
        raise Problem("本机端口未开启。检查 Clash 是否运行以及混合代理端口是否一致。")
    print("本机代理端口已接受连接。")
    def test(url, code, size):
        p = subprocess.run(cmd + [url], stdout=subprocess.PIPE, text=True, timeout=25)
        result = p.stdout.split()
        if p.returncode or len(result) != 3 or result[:2] != [str(code), str(size)]:
            return None
        try:
            elapsed = float(result[2])
            return elapsed if elapsed > 0 else None
        except ValueError:
            return None
    latency = test(PING, 204, 0)
    if not latency:
        raise Problem("本机端口可用，但 HTTPS 测试失败。检查节点、端口与测试站可达性。")
    print("经本机代理的 HTTPS 204 请求完成，耗时 %.0f ms。" % (latency * 1000))
    if speed:
        values = []
        for _ in range(3):
            elapsed = test("https://speed.cloudflare.com/__down?bytes=5000000", 200, 5000000)
            if elapsed:
                values.append(40 / elapsed)
        if not values:
            raise Problem("下载样本无效。")
        print("有效样本 %d/3，下载中位数 %.1f Mbps，含连接时间。" %
              (len(values), statistics.median(values)))
    print("这只验证显式使用本机代理的请求。请在 Clash 连接页核对实际节点。")


def main():
    parser = argparse.ArgumentParser(description="从个人 VPS 生成 Clash Verge Rev 配置")
    parser.add_argument("action", choices=["install", "status", "remove", "doctor", "demo"],
                        nargs="?", default="install")
    parser.add_argument("server", nargs="?", help="用户名@公网IPv4")
    parser.add_argument("--backup", help="另一台 VPS 的用户名@公网IPv4")
    parser.add_argument("--key", help="主机 SSH 私钥路径，留空使用 SSH 默认方式")
    parser.add_argument("--backup-key", help="备用机 SSH 私钥路径，留空使用 SSH 默认方式")
    parser.add_argument("--port", default=443, help="公网 TCP 端口，默认 443")
    parser.add_argument("--ssh-port", default=22)
    parser.add_argument("--local", default=PORT)
    parser.add_argument("--split-cn", action="store_true", help="启用 .cn、GEOSITE CN、GEOIP CN 直连")
    parser.add_argument("--speed", action="store_true", help="仅 doctor，下载约 15 MB")
    args = parser.parse_args()
    local = number(args.local)
    if args.action == "demo":
        print(yaml_text(profile([("192.0.2.1", 443, "EXAMPLE-ONLY"),
                                 ("198.51.100.1", 443, "EXAMPLE-ONLY")], local, args.split_cn)))
        return
    if args.action == "doctor":
        doctor(local, args.speed)
        return
    if args.speed:
        raise Problem("--speed 仅可与 doctor 搭配。")
    if not shutil.which("ssh"):
        raise Problem("请先安装 OpenSSH 客户端。")
    if args.backup and args.action != "install":
        raise Problem("状态检查和移除请逐台执行。")
    port, ssh_port = number(args.port), number(args.ssh_port)
    if port == ssh_port or (port < 1024 and port != 443):
        raise Problem("请使用 443 或 1024–65535 内与 SSH 不同的端口。")
    if not args.server:
        print("只用于你有权管理的 VPS。请准备服务器公网 IPv4 与 SSH 登录方式。")
        args.server = input("主机 用户名@公网IPv4 > ").strip()
        if args.key is None:
            args.key = input("SSH 私钥文件路径，默认登录方式按回车 > ").strip()
        if args.action == "install" and not args.backup:
            args.backup = input("备用机 用户名@公网IPv4，没有请回车 > ").strip()
            if args.backup:
                args.backup_key = input("备用机 SSH 私钥路径，默认按回车 > ").strip()
    servers = [(args.server, identity(args.key))]
    if args.backup:
        servers.append((args.backup, identity(args.backup_key)))
    hosts = [target(s)[1] for s, _ in servers]
    if len(set(hosts)) != len(hosts):
        raise Problem("主备必须使用不同的公网 IPv4。")
    print("目标为 " + "、".join(hosts) + "，TCP 端口 " + str(port))
    if args.action != "status":
        print("安装会使用 apt 安装软件并启用独立服务。移除会停用服务并删除它的配置和密码。")
        answer = "INSTALL" if args.action == "install" else "REMOVE"
        if input("确认操作请键入 " + answer + " > ").strip() != answer:
            raise Problem("已取消，未连接服务器。")
    nodes = []
    for i, (server, key) in enumerate(servers):
        secret = remote(server, key, ssh_port, port, args.action)
        if args.action == "remove":
            print("已移除本项目的服务和密码。请按需收回防火墙规则、清理客户端副本。")
            continue
        elapsed = port_test(hosts[i], port)
        print("服务已启动。公网 TCP 建连耗时 " + (elapsed or "未知，请检查云防火墙和主机防火墙。"))
        if secret:
            nodes.append((hosts[i], port, secret))
    if nodes:
        dest = save(profile(nodes, local, args.split_cn), Path.home() / "ClashKit-Private")
        print("完成。请在 Clash Verge Rev 导入本地文件，切勿公开分享。")
        print(dest)
        print("启用后用 python3 clashkit.py doctor 检查 HTTPS。若修改过端口，请加 --local。")


if __name__ == "__main__":
    try:
        main()
    except (Problem, OSError, EOFError, KeyboardInterrupt, subprocess.TimeoutExpired) as exc:
        print(str(exc) if isinstance(exc, Problem) else "操作中断或超时。请核对本机权限和远端状态。", file=sys.stderr)
        sys.exit(1)
