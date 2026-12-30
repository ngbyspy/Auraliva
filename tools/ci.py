#!/usr/bin/env python3
"""Auraliva tool checks, manual simulator tests and unsigned device packaging.

    uv run --locked tools/ci.py check
    uv run --locked tools/ci.py test [--full | --only Target/Class[/method] ...]
    uv run --locked tools/ci.py ipa [--channel standard|dev]

Only the Python checks run locally. The two cloud tasks are independent.
`test` runs the full suite only with an explicit --full; without --full or
--only it records a check-only plan and never starts the simulator.
"""
import argparse
import contextlib
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shutil
import signal
import subprocess
import sys
import threading
import time
import zipfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))
import select_tests  # noqa: E402
import frontam  # noqa: E402
from versioning import VERSION, marketing_match  # noqa: E402

SHIP = ROOT / '.ship'
PLAN = SHIP / 'plan.json'
PROOF = SHIP / 'proof.json'
REPO = 'ngbyspy/Auraliva'
CHANNELS = {
    'standard': ('com.spy.auraliva', 'AppIcon'),
    'dev': ('com.spy.auraliva.dev', 'AppIconDev'),
}
IPA_CONFIGURATION = 'Release'
PLAYER_NOTICES = {'FrontAM-LICENSE.txt', 'FrontAM-ThirdParty.txt', 'Auraliva-FrontAM.txt',
                  'LNPopupUI-LICENSE.txt', 'LNPopupController-LICENSE.txt',
                  'GPL-3.0.txt', 'PlayerSourceNotices.txt', 'PlayerSourceManifest.json'}
DIAGNOSTICS = 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=$(inherited) AURALIVA_DIAGNOSTICS'
SCREENSHOTS = ('library.png', 'songs.png', 'playlist.png', 'now-playing.png')
SELECTOR = re.compile(r'Auraliva(?:UI)?Tests(?:/[A-Za-z_]\w*){0,2}')
# Each standalone simulator batch pays for a cold build before XCTest starts.
# CI #29 was still preparing to run HomeTests at 15m17s, after simulator boot.
UNIT_MINUTES = 24
UI_MINUTES = 24
# Preparation counts against the batch. Leave the last minute of the Actions
# step for cancellation, xcresult finalization and reporting the exit status.
BATCH_MINUTES = 28
IPA_MINUTES = 20


class Failure(Exception):
    pass


def git(*args):
    return subprocess.check_output(['git', *args], cwd=ROOT, text=True).strip()


def run(command, log=None, timeout=None, env=None, *, interrupt_grace=0):
    print('▶', ' '.join(command), flush=True)
    group = timeout is not None and os.name == 'posix'
    with (open(log, 'w', buffering=1) if log else contextlib.nullcontext()) as handle, \
            subprocess.Popen(command, cwd=ROOT, env=env, text=True, start_new_session=group,
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT) as process:
        expired = False
        force_stop = None

        def stop():
            # On macOS a compiler child may still hold the output pipe open.
            if group:
                with contextlib.suppress(ProcessLookupError):
                    os.killpg(process.pid, signal.SIGKILL)
            else:
                process.kill()

        def expire():
            nonlocal expired, force_stop
            expired = True
            if group and interrupt_grace:
                # Let xcodebuild cancel its test session and flush the result bundle.
                # Its helpers may keep the pipe open even if the parent exits.
                force_stop = threading.Timer(interrupt_grace, stop)
                force_stop.start()
                process.send_signal(signal.SIGINT)
                print(f'▶ {command[0]} 已达到 {timeout} 秒时限，已请求中断，'
                      f'最多等待 {interrupt_grace} 秒写出结果', file=sys.stderr, flush=True)
            else:
                stop()

        # Reading a line can block indefinitely. Keep the deadline independent
        # of output, including the wait after a command closes stdout early.
        timer = threading.Timer(timeout, expire) if timeout is not None else None
        if timer:
            timer.start()
        try:
            for line in process.stdout:
                print(line, end='', flush=True)
                if handle:
                    handle.write(line)
            status = process.wait() if timer else process.wait(timeout=60)
        finally:
            if timer:
                timer.cancel()
                timer.join()
            if force_stop:
                force_stop.cancel()
                force_stop.join()
            if process.poll() is None:
                stop()
        if expired:
            limit = f'{timeout / 60:g} 分钟' if timeout % 60 == 0 else f'{timeout:g} 秒'
            raise Failure(f'{command[0]} 超过 {limit}时限')
        if status:
            raise Failure(f'{" ".join(command[:2])} 失败（退出码 {status}）')


def write_json(path, value):
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, sort_keys=True) + '\n')


def summary(text):
    print(text, flush=True)
    if os.environ.get('GITHUB_STEP_SUMMARY'):
        with open(os.environ['GITHUB_STEP_SUMMARY'], 'a') as target:
            target.write(text + '\n')


def build_number(channel=None):
    """Keep re-runs distinct without relying on tags or an installation feed."""
    run_number = os.environ.get('GITHUB_RUN_NUMBER', '')
    attempt = os.environ.get('GITHUB_RUN_ATTEMPT', '')
    if not all(re.fullmatch(r'[1-9][0-9]*', n) for n in (run_number, attempt)):
        raise Failure('缺少有效的 GitHub 构建号或重试次数')
    # Comparison builds keep their baseline number as Actions increments its run counter.
    if channel == 'dev':
        comparison = re.fullmatch(r'build/auraliva-dev-([1-9][0-9]{0,3}(?:\.[1-9][0-9]?)?)',
                                  os.environ.get('GITHUB_REF_NAME', ''))
        if comparison:
            run_number = comparison.group(1)
    return run_number if attempt == '1' else f'{run_number}.{attempt}'


# ---- manual simulator test plan -------------------------------------------

def make_plan(only=(), full=False):
    plan = dict(schema=1, head=git('rev-parse', 'HEAD'), tree=git('rev-parse', 'HEAD^{tree}'))
    if full and only:
        raise Failure('--full 与 --only 不能同时使用')
    if only:
        bad = [s for s in only if not SELECTOR.fullmatch(s)]
        if bad:
            raise Failure(f'测试选择器格式应为 Target/Class[/method]：{bad}')
        unit = [s for s in only if not s.startswith('AuralivaUITests')]
        ui = [s for s in only if s.startswith('AuralivaUITests')]
        if unit and ui:
            raise Failure('请将单元测试和界面测试分批提交，每次只选一种')
        plan.update(full=False, reason='手动指定', scheme='Auraliva-UI' if ui else 'Auraliva-Unit',
                    only_testing=[f'-only-testing:{s}' for s in unit], ui=bool(ui),
                    ui_testing=[f'-only-testing:{s}' for s in ui])
        return plan
    if full:
        selection = select_tests.full_selection('用户明确要求全量')
        plan.update(full=True, reason=selection['reason'], scheme='Auraliva',
                    only_testing=selection['only_testing'], ui=selection['screenshots'],
                    ui_testing=selection['ui_testing'])
        return plan
    plan.update(full=False, reason='未指定测试范围；只做静态检查和 Python 工具测试', scheme=None,
                only_testing=[], ui=False, ui_testing=[])
    return plan


def describe(plan, title):
    lines = [f'## {title}', '',
             f'- 原因：{plan["reason"]}',
             f'- Scheme：{plan["scheme"] or "无"}',
             f'- 单元测试：{" ".join(plan["only_testing"]) or "无"}',
             f'- 界面测试：{" ".join(plan["ui_testing"]) if plan["ui"] else "不跑"}', '']
    return '\n'.join(lines)


# ---- simulator tests ------------------------------------------------------

def prepare(simulator=True):
    """Use the stable default of GitHub's xcode-27 image, including its simulator runtimes."""
    version = subprocess.check_output(['xcodebuild', '-version'], text=True)
    print(version, flush=True)
    if not re.match(r'Xcode 27(?:\.|\s)', version):
        raise Failure('请在 xcode-27 执行机上选择 Xcode 27')
    if not shutil.which('xcodegen'):
        run(['brew', 'install', 'xcodegen'], env=dict(os.environ, HOMEBREW_NO_AUTO_UPDATE='1'))
    frontam.prepare(ROOT)
    run(['xcodegen', 'generate', '--spec', 'project.frontam.yml'])
    if not simulator:
        return None
    data = json.loads(subprocess.check_output(['xcrun', 'simctl', 'list', 'devices', 'available', '--json'],
                                              timeout=60))
    devices = [d for runtime, items in data['devices'].items() if 'iOS-27' in runtime
               for d in items if 'iPhone' in d['name']]
    if not devices:
        raise Failure('没有可用的 iOS 27 iPhone 模拟器')
    udid = sorted(devices, key=lambda d: d['name'])[0]['udid']
    # -b boots the device if necessary, under the same deadline as the status check.
    run(['xcrun', 'simctl', 'bootstatus', udid, '-b'], timeout=8 * 60)
    return udid


def passed_count(result):
    """Passed tests in an xcresult; any failure, skip-only or unreadable result is an error."""
    print(f'▶ 读取 {result.name} 测试结果', flush=True)
    data = json.loads(subprocess.check_output(
        ['xcrun', 'xcresulttool', 'get', 'test-results', 'summary', '--path', str(result)], text=True, timeout=30))
    passed, failed = data.get('passedTests', 0), data.get('failedTests', 0)
    if failed or not passed:
        raise Failure(f'{result.name}：通过 {passed}，失败 {failed}')
    return passed


def xcodebuild_test(udid, selectors, result, minutes, *, scheme, deadline, env=None):
    if result.exists():
        shutil.rmtree(result)
    seconds = min(minutes * 60, int(deadline - time.monotonic()))
    if seconds <= 0:
        raise Failure(f'本批 {BATCH_MINUTES} 分钟已用尽，未启动 {scheme} 测试')
    print(f'▶ {scheme} 构建与测试剩余时限 {seconds} 秒', flush=True)
    run(['xcodebuild', 'test', '-project', 'Auraliva.xcodeproj', '-scheme', scheme,
         '-destination', f'platform=iOS Simulator,id={udid}', *selectors,
         '-parallel-testing-enabled', 'NO', '-maximum-concurrent-test-simulator-destinations', '1',
         '-derivedDataPath', 'build/simulator', '-resultBundlePath', str(result),
         'CODE_SIGNING_ALLOWED=YES', 'CODE_SIGN_IDENTITY=-', DIAGNOSTICS],
        log=ROOT / f'{result.stem}.log', timeout=seconds, env=env, interrupt_grace=15)
    return passed_count(result)


@contextlib.contextmanager
def app_log(udid, path):
    """Record the app's own log during UI tests; the xcresult does not keep it."""
    with open(path, 'w') as handle:
        stream = subprocess.Popen(
            ['xcrun', 'simctl', 'spawn', udid, 'log', 'stream', '--level', 'debug',
             '--predicate', 'process == "Auraliva"'],
            stdout=handle, stderr=subprocess.STDOUT)
        try:
            yield
        finally:
            time.sleep(2)
            stream.terminate()
            stream.wait(timeout=30)


def execute(plan):
    """Run exactly the planned tests; returns the proof for this tree and plan."""
    if not plan['only_testing'] and not plan['ui']:
        return dict(schema=1, sha=plan['head'], tree=plan['tree'],
                    unit_passed=0, ui_passed=0, check_only=True,
                    run_id=os.environ.get('GITHUB_RUN_ID'))
    deadline = time.monotonic() + BATCH_MINUTES * 60
    udid = prepare()
    unit = ui = 0
    if plan['only_testing']:
        unit = xcodebuild_test(udid, plan['only_testing'], ROOT / 'TestResults.xcresult', UNIT_MINUTES,
                               scheme=plan['scheme'], deadline=deadline)
    if plan['ui']:
        shots = ROOT / 'build/screenshots'
        temporary = Path('/tmp/auraliva-screenshots')
        shots.mkdir(parents=True, exist_ok=True)
        try:
            with app_log(udid, ROOT / 'AppLog.log'):
                ui = xcodebuild_test(udid, plan['ui_testing'], ROOT / 'build/UIResults.xcresult', UI_MINUTES,
                                     scheme=plan['scheme'], deadline=deadline,
                                     env=dict(os.environ, TEST_RUNNER_SCREENSHOT_DIR=str(shots)))
        finally:
            # Keep screenshots for diagnosis even when an interaction test fails.
            if temporary.is_dir():
                shutil.copytree(temporary, shots, dirs_exist_ok=True)
        if plan['ui_testing'] == ['-only-testing:AuralivaUITests']:
            missing = [n for n in SCREENSHOTS if not (shots / n).is_file() or not (shots / n).stat().st_size]
            if missing:
                raise Failure(f'缺少截图：{missing}')
    if not unit and not ui:
        raise Failure('计划里没有实际执行的测试，零项不算通过')
    return dict(schema=1, sha=plan['head'], tree=plan['tree'],
                unit_passed=unit, ui_passed=ui, run_id=os.environ.get('GITHUB_RUN_ID'))


# ---- unsigned IPA packaging --------------------------------------------

def ipa_filename(info):
    """Use the built product's identity. Both channels use Release."""
    version = str(info['CFBundleShortVersionString'])
    build = str(info['CFBundleVersion'])
    if not re.fullmatch(VERSION, version) or not re.fullmatch(r'[0-9]+(?:\.[0-9]+){0,2}', build):
        raise Failure('无法用无效版本号或构建号命名 IPA')
    bundle = info['CFBundleIdentifier']
    if bundle not in {identifier for identifier, _ in CHANNELS.values()}:
        raise Failure('未知的 Auraliva 应用标识')
    name = 'Auraliva-Dev' if bundle == CHANNELS['dev'][0] else 'Auraliva'
    return f'{name}-{version}-build{build}.ipa'


def ipa_sources():
    """Link to the checked-out tree, including its matching patches and dependency pins."""
    revision = git('rev-parse', 'HEAD')
    repo = f'https://github.com/{REPO}'
    return (f'[本次构建源码]({repo}/tree/{revision}) · '
            f'[依赖源码、许可和构建说明]({repo}/blob/{revision}/docs/source.md)')


def build_ipa(build, channel):
    """Optimized unsigned arm64 app for re-signing with Sideloadly."""
    bundle_id, icon = CHANNELS[channel]
    extra = [DIAGNOSTICS] if channel == 'dev' else []
    run(['xcodebuild', 'build', '-project', 'Auraliva.xcodeproj', '-scheme', 'Auraliva',
         '-configuration', IPA_CONFIGURATION, '-sdk', 'iphoneos', '-destination', 'generic/platform=iOS',
         '-derivedDataPath', 'build/device', 'CODE_SIGNING_ALLOWED=NO',
         f'AURALIVA_APP_BUNDLE_IDENTIFIER={bundle_id}', f'AURALIVA_APPICON_NAME={icon}',
         f'CURRENT_PROJECT_VERSION={build}', *extra], log=ROOT / 'ipa-build.log', timeout=IPA_MINUTES * 60)
    payload = ROOT / 'build/ipa/Payload'
    if payload.exists():
        shutil.rmtree(payload)
    payload.mkdir(parents=True)
    app = payload / 'Auraliva.app'
    product = ROOT / f'build/device/Build/Products/{IPA_CONFIGURATION}-iphoneos/Auraliva.app'
    shutil.copytree(product, app, symlinks=True)
    shutil.copyfile(ROOT / 'LICENSE', app / 'LICENSE.txt')
    (app / 'SOURCE.txt').write_text(ipa_sources() + '\n', encoding='utf8')
    included = {file.name for file in app.rglob('*')
                if file.name in PLAYER_NOTICES and file.is_file() and file.stat().st_size}
    if included != PLAYER_NOTICES:
        raise Failure(f'缺少 FrontAM 资源或授权文件：{sorted(PLAYER_NOTICES - included)}')
    info = plistlib.loads((app / 'Info.plist').read_bytes())
    checks = {
        'bundle id': info['CFBundleIdentifier'] == bundle_id,
        'app name': info.get('CFBundleDisplayName') == 'Auraliva',
        'executable': info['CFBundleExecutable'] == 'Auraliva',
        'unsigned': not (app / '_CodeSignature').exists() and not (app / 'embedded.mobileprovision').exists(),
        'iPad and iPhone': set(info.get('UIDeviceFamily', [])) == {1, 2},
        'version': info['CFBundleShortVersionString'] == marketing_match((ROOT / 'project.yml').read_text())[3],
        'iPhoneOS': 'iPhoneOS' in info['CFBundleSupportedPlatforms'],
        'audio background': 'audio' in info.get('UIBackgroundModes', []),
        'icon': info['CFBundleIcons']['CFBundlePrimaryIcon']['CFBundleIconName'] == icon,
        'SDK 27': str(info['DTSDKName']).startswith('iphoneos27.'),
        'Xcode 27': str(info['DTXcode']).startswith('27'),
        'iOS 27': info['MinimumOSVersion'] == '27.0',
        'build': str(info['CFBundleVersion']) == str(build),
        'ProMotion enabled': info.get('CADisableMinimumFrameDurationOnPhone') is True,
    }
    bad = [name for name, ok in checks.items() if not ok]
    if bad:
        raise Failure(f'安装包校验失败：{bad}')
    run(['lipo', str(app / info['CFBundleExecutable']), '-verify_arch', 'arm64'])
    dist = ROOT / 'dist'
    dist.mkdir(exist_ok=True)
    ipa = dist / ipa_filename(info)
    if ipa.exists():
        ipa.unlink()
    run(['ditto', '-c', '-k', '--keepParent', str(payload), str(ipa)])
    with zipfile.ZipFile(ipa) as archive:
        required = {'Payload/Auraliva.app/' + f for f in ('Info.plist', 'Auraliva', 'LICENSE.txt', 'SOURCE.txt')}
        if not required.issubset(archive.namelist()) or archive.testzip() is not None:
            raise Failure('IPA 压缩包损坏')
    digest = hashlib.sha256(ipa.read_bytes()).hexdigest()
    (dist / 'SHA256SUMS.txt').write_text(f'{digest}  {ipa.name}\n')
    return ipa, info


def changelog_changes(version=None):
    """User-visible list items in this marketing version, never another release."""
    try:
        text = (ROOT / 'CHANGELOG.md').read_text()
        if version is None:
            version = marketing_match((ROOT / 'project.yml').read_text())[3]
    except (FileNotFoundError, ValueError):
        return ''
    sections = re.split(r'^##[ \t]+', text, flags=re.MULTILINE)
    for section in sections[1:]:
        title, _, body = section.partition('\n')
        if not re.fullmatch(rf'{re.escape(version)}(?:[ \t]*[（(].*[）)])?[ \t]*', title):
            continue
        # Category headings alone are not release notes. Retain headings only
        # when followed by actual list entries; ignore editorial prose.
        lines = []
        heading = None
        for line in body.splitlines():
            if line.startswith('### '):
                heading = line
            elif re.match(r'^[-*+]\s+\S|^\d+\.\s+\S', line):
                if heading:
                    lines.append(heading)
                    heading = None
                lines.append(line)
            elif lines and line.startswith(('  ', '\t')) and line.strip():
                lines.append(line)
        return '\n'.join(lines)
    return ''


def ipa_summary(ipa, info):
    changes = changelog_changes(info['CFBundleShortVersionString'])
    return '\n\n'.join(part for part in (
        f'## {ipa.name}',
        f"未签名 Release · {info['CFBundleIdentifier']} · arm64 · 使用 Sideloadly 签名安装。",
        '本任务只构建设备包，未运行模拟器测试。请在下载后核对 SHA256SUMS.txt。',
        ipa_sources(),
        changes,
    ) if part)


# ---- commands -------------------------------------------------------------

def cmd_check(_):
    run([sys.executable, '-m', 'unittest', 'discover', '-s', 'tools', '-p', 'test_*.py'])
    run(['git', 'diff', '--check', 'HEAD'])
    for path in sorted((ROOT / '.github/workflows').glob('*.yml')):
        text = path.read_text()
        if '\t' in text:
            raise Failure(f'{path.name} 含制表符')


def cmd_test(args):
    plan = make_plan(only=args.only, full=args.full)
    summary(describe(plan, '手动测试范围'))
    write_json(PLAN, plan)
    proof = execute(plan)
    write_json(PROOF, proof)
    if proof.get('check_only'):
        summary('未运行模拟器测试：只完成静态检查和 Python 工具测试；只验证，不发布')
    else:
        summary(f'测试通过：单元 {proof["unit_passed"]} 项，界面 {proof["ui_passed"]} 项；只验证，不发布')


def cmd_ipa(args):
    build = build_number(args.channel)
    prepare(simulator=False)
    ipa, info = build_ipa(build, args.channel)
    with open(os.environ['GITHUB_OUTPUT'], 'a') as out:
        print(f'name={ipa.stem}', file=out)
        print(f'path={ipa.relative_to(ROOT).as_posix()}', file=out)
    summary(ipa_summary(ipa, info))


def require_cloud():
    if (sys.platform != 'darwin' or os.environ.get('GITHUB_ACTIONS') != 'true'
            or os.environ.get('GITHUB_REPOSITORY') != REPO
            or os.environ.get('GITHUB_EVENT_NAME') != 'workflow_dispatch'):
        raise Failure(f'请在 {REPO} 的 GitHub Actions macOS 执行机上手动运行')


def main(argv):
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    commands = parser.add_subparsers(dest='command', required=True)
    commands.add_parser('check').set_defaults(func=cmd_check)
    test = commands.add_parser('test')
    scope = test.add_mutually_exclusive_group()
    scope.add_argument('--full', action='store_true')
    scope.add_argument('--only', nargs='+', default=[], help='Target/Class[/method]')
    test.set_defaults(func=cmd_test)
    ipa = commands.add_parser('ipa')
    ipa.add_argument('--channel', choices=CHANNELS, default='standard')
    ipa.set_defaults(func=cmd_ipa)
    args = parser.parse_args(argv)
    try:
        if args.command != 'check':
            require_cloud()
        args.func(args)
    except (Failure, subprocess.CalledProcessError, subprocess.TimeoutExpired, OSError) as error:
        print(f'::error::{error}', file=sys.stderr)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
