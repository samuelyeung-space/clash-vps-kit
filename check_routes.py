#!/usr/bin/env python3
"""Compare this shell's HTTPS path with an explicit local Clash proxy. No IP is printed."""
import argparse
import datetime
import os
import re
import shutil
import subprocess
import sys
import time
from ipaddress import ip_address


def trace(port=None):
    cmd = ["curl", "-q", "-fsS", "--max-time", "12", "--connect-timeout", "6",
           "--proto", "=https", "--max-filesize", "65536"]
    if port is not None:
        cmd += ["--proxy", "http://127.0.0.1:" + str(port), "--noproxy", ""]
    try:
        run = subprocess.run(cmd + ["https://chatgpt.com/cdn-cgi/trace"],
                             capture_output=True, timeout=15)
        if run.returncode:
            return None
        lines = run.stdout.decode("utf-8", errors="replace").splitlines()
        reply = dict(s.split("=", 1) for s in lines if "=" in s)
        if not re.fullmatch("[A-Z]{2}", reply.get("loc", "")):
            return None
        return ip_address(reply["ip"]), reply["loc"]
    except (KeyError, ValueError, subprocess.TimeoutExpired, OSError):
        return None


def main():
    p = argparse.ArgumentParser(description="对照当前 shell 与显式代理的出口。仅显示地区和是否相同。")
    p.add_argument("--local", type=int, default=7897)
    p.add_argument("--rounds", type=int, choices=range(1, 6), default=3)
    args = p.parse_args()
    if not 1 <= args.local <= 65535:
        p.error("端口无效")
    if not shutil.which("curl"):
        p.error("需要 curl")
    if any(k.lower() in {"https_proxy", "all_proxy"} for k in os.environ):
        print("当前 shell 带有代理环境变量。默认路径测试会保留这些变量。")
    print("向 ChatGPT 的公开网络诊断端点发起 HTTPS 请求，不使用账户凭据。")
    match = 0
    for index in range(args.rounds):
        usual, clash = trace(), trace(args.local)
        if not usual or not clash:
            verdict = "未取得完整结果"
        elif usual[0] != clash[0]:
            verdict = "出口不同，请检查规则、其他 VPN 和环境变量"
        else:
            match += 1
            verdict = "出口相同"
        print(datetime.datetime.now().strftime("%H:%M:%S"), "默认", usual[1] if usual else "未知",
              "Clash", clash[1] if clash else "未知", verdict, flush=True)
        if index + 1 < args.rounds:
            time.sleep(20)
    print("相同出口 %d/%d。仍需独立测试真实的 Codex 任务、桌面控制和文件读写。" % (match, args.rounds))
    return 0 if match == args.rounds else 1


if __name__ == "__main__":
    sys.exit(main())
