#!/usr/bin/env python3
"""核验 Flutter release 的三种单 ABI APK，输出可交接的 JSON 清单。"""

import argparse
import hashlib
import json
import re
import subprocess
from pathlib import Path
from zipfile import ZipFile

ABIS = ('armeabi-v7a', 'arm64-v8a', 'x86_64')
PACKAGE = 'com.github.jackieonway.neweratv'


def verify(directory, build_tools):
    result = []
    for abi in ABIS:
        apk = directory / f'app-{abi}-release.apk'
        with ZipFile(apk) as archive:
            actual = {p.split('/')[1] for p in archive.namelist()
                      if p.startswith('lib/') and p.endswith('.so')}
        if actual != {abi}:
            raise ValueError(f'{apk.name}: ABI 不匹配：{sorted(actual)}')
        badging = subprocess.check_output(
            [build_tools / 'aapt', 'dump', 'badging', apk], text=True)
        package = re.search(r"^package: name='([^']+)' versionCode='(\d+)' "
                            r"versionName='([^']+)'", badging, re.M)
        if not package or package[1] != PACKAGE:
            raise ValueError(f'{apk.name}: 包名不匹配')
        signed = subprocess.check_output(
            [build_tools / 'apksigner', 'verify', '--print-certs', apk], text=True)
        certificates = re.findall(r'^Signer #\d+ certificate SHA-256 digest: '
                                  r'([a-f0-9]{64})$', signed, re.M)
        if len(certificates) != 1:
            raise ValueError(f'{apk.name}: 签名证书数量异常')
        with apk.open('rb') as file:
            digest = hashlib.file_digest(file, 'sha256').hexdigest()
        result.append(dict(file=apk.name, abi=abi, package=package[1],
                           version_code=int(package[2]), version_name=package[3],
                           bytes=apk.stat().st_size, sha256=digest,
                           signer_sha256=certificates[0]))
    for field in ('version_name', 'signer_sha256'):
        if len({item[field] for item in result}) != 1:
            raise ValueError(f'三包元数据不一致：{field}')
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('apk_directory', type=Path)
    parser.add_argument('build_tools_directory', type=Path)
    args = parser.parse_args()
    try:
        print(json.dumps(verify(args.apk_directory, args.build_tools_directory), indent=2))
    except (OSError, ValueError, subprocess.CalledProcessError) as exc:
        parser.exit(1, f'APK 核验失败：{exc}\n')


if __name__ == '__main__':
    main()
