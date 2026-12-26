#!/usr/bin/env python3
"""核对功能文档和客户端源码中出现的接口路径。"""

import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SERVER_ONLY = {"/api/cron", "/api/search/resources", "/api/proxy/logo"}
API_PATH = re.compile(r"/api/[a-zA-Z0-9_/-]+")


def paths(text):
    """忽略整行注释以及只用于拼接、判断前缀的目录。"""
    return {
        path
        for line in text.splitlines()
        if not line.lstrip().startswith("//")
        for path in API_PATH.findall(line)
        if not path.endswith("/")
    }


def discrepancies(documented, client):
    return {
        "文档缺少接口": (client | SERVER_ONLY) - documented,
        "客户端缺少接口": documented - client - SERVER_ONLY,
        "客户端出现服务端专用路径": client & SERVER_ONLY,
    }


def main():
    documented = paths((ROOT / "FEATURES.md").read_text(encoding="utf-8"))
    client = set()
    for file in (ROOT / "lib").rglob("*.dart"):
        client.update(paths(file.read_text(encoding="utf-8")))
    print(f"文档共 {len(documented)} 条，客户端命中 {len(documented & client)} 条")
    errors = discrepancies(documented, client)
    for reason, missing in errors.items():
        if missing:
            print(reason, *sorted(missing))
    return int(any(errors.values()))


if __name__ == "__main__":
    raise SystemExit(main())
