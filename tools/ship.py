#!/usr/bin/env python3
"""Local checks and dispatch for the Auraliva repository.

    uv run --locked tools/ship.py check
    uv run --locked tools/ship.py test [--full | --only Target/Class[/method] ...]
    uv run --locked tools/ship.py ipa [--channel standard|dev]

`test` without --full or --only only runs static checks and Python tool tests.
    uv run --locked tools/ship.py version patch|minor|major|X.Y.Z
"""
import argparse
import os
from pathlib import Path
import re
import subprocess
import sys

from versioning import marketing_match, version_tuple

ROOT = Path(__file__).resolve().parents[1]
REPO = 'ngbyspy/Auraliva'


class Failure(Exception):
    pass


def out(*command):
    return subprocess.check_output(command, cwd=ROOT, text=True).strip()


def require_pushed():
    """Check the branch at the dispatch destination without fetching objects."""
    branch = out('git', 'branch', '--show-current')
    if not branch:
        raise Failure('请先切换到已推送的分支')
    if out('git', 'status', '--porcelain'):
        raise Failure('工作区有未提交的改动，云端只能使用已推送的提交')
    local = out('git', 'rev-parse', 'HEAD')
    remote = out('gh', 'api', f'repos/{REPO}/git/ref/heads/{branch}', '--jq', '.object.sha')
    if local != remote:
        raise Failure(f'{branch} 与 GitHub 不一致（本地 {local[:7]}，远端 {remote[:7]}）')
    return branch


def dispatch(workflow, branch, fields=()):
    command = ['gh', 'workflow', 'run', workflow, '-R', REPO, '--ref', branch]
    for key, value in fields:
        command += ['-f', f'{key}={value}']
    subprocess.run(command, cwd=ROOT, check=True)
    print(f'已发起 {workflow}（{branch}）')


def check(_):
    env = dict(os.environ, PYTHONDONTWRITEBYTECODE='1')
    return subprocess.run([sys.executable, 'tools/ci.py', 'check'], cwd=ROOT, env=env).returncode


def test(args):
    if len({s.partition('/')[0] for s in ' '.join(args.only).split()}) > 1:
        raise Failure('请将单元测试和界面测试分批提交，每次只选一种')
    branch = require_pushed()
    if not args.full and not args.only:
        print('未指定测试范围：本次只做静态检查和 Python 工具测试，不运行模拟器测试。')
    dispatch('ci.yml', branch, [('full', str(args.full).lower()),
                                ('only', ' '.join(args.only))])


def ipa(args):
    dispatch('ipa.yml', require_pushed(), [('channel', args.channel)])


def version(args):
    project = ROOT / 'project.yml'
    text = project.read_text()
    try:
        match = marketing_match(text)
        current = version_tuple(match[3])
        if args.value in ('patch', 'minor', 'major'):
            index = {'major': 0, 'minor': 1, 'patch': 2}[args.value]
            parts = list(current)
            parts[index] += 1
            parts[index + 1:] = [0] * (2 - index)
            new = '.'.join(map(str, parts))
        else:
            new = args.value
        if version_tuple(new) <= current:
            raise ValueError(f'新版本 {new} 必须高于当前版本 {match[3]}')
    except ValueError as error:
        raise Failure(str(error)) from error
    changelog = ROOT / 'CHANGELOG.md'
    updated = None
    if changelog.exists():
        old = changelog.read_text()
        # Preserve the document title/preamble and all previous releases.
        section = re.search(r'^## ', old, re.MULTILINE)
        position = section.start() if section else len(old)
        preamble = old[:position].rstrip()
        updated = (preamble + '\n\n' if preamble else '') + f'## {new}（开发中）\n\n' + old[position:]
    project.write_text(text[:match.start(3)] + new + text[match.end(3):])
    if updated is not None:
        changelog.write_text(updated)
    else:
        print('CHANGELOG.md 不存在，已跳过新版本小节；文件引入后再维护更新记录。')
    print(f'版本已提高：{match[3]} → {new}')


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('check').set_defaults(func=check)
    parsed = commands.add_parser('test')
    scope = parsed.add_mutually_exclusive_group()
    scope.add_argument('--full', action='store_true')
    scope.add_argument('--only', nargs='+', default=[])
    parsed.set_defaults(func=test)
    parsed = commands.add_parser('ipa')
    parsed.add_argument('--channel', choices=['standard', 'dev'], default='standard')
    parsed.set_defaults(func=ipa)
    parsed = commands.add_parser('version')
    parsed.add_argument('value', help='patch / minor / major / X.Y.Z，必须高于当前版本')
    parsed.set_defaults(func=version)
    args = parser.parse_args(argv)
    try:
        return args.func(args) or 0
    except (Failure, subprocess.CalledProcessError) as error:
        print(f'未发起：{error}', file=sys.stderr)
        return 1


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
