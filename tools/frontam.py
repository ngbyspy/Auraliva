"""Stage the two pinned player modules for the private Dev and simulator jobs."""
from pathlib import Path
import shutil
import subprocess
import tempfile

REVISION = '967500f61747bb9fd3527be5b793ec68f91830a2'
UPSTREAM = 'https://github.com/Fab1e2000/FrontAM.git'
CONFIG = Path(__file__).resolve().parents[1] / 'Integration/FrontAM'


def stage(checkout, package):
    """Only touch the generated package, never the upstream working copy."""
    actual = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=checkout, text=True).strip()
    if actual != REVISION:
        raise ValueError(f'FrontAM revision mismatch: {actual}')
    package.mkdir(parents=True, exist_ok=False)
    for name in ('FrontAMCore', 'FrontAMPlayer'):
        shutil.copytree(checkout / 'Sources' / name, package / 'Sources' / name)
    shutil.copyfile(CONFIG / 'Package.swift', package / 'Package.swift')
    resources = package / 'Sources/FrontAMPlayer/Resources'
    for src, dst in ((checkout / 'LICENSE', 'FrontAM-LICENSE.txt'),
                     (checkout / 'THIRD_PARTY_NOTICES.md', 'FrontAM-ThirdParty.txt'),
                     (CONFIG / 'README.md', 'Auraliva-FrontAM.txt')):
        shutil.copyfile(src, resources / dst)
    # The reference checkout on Windows may use CRLF. The pinned Git blobs use LF.
    patch = (CONFIG / 'player.patch').read_text(encoding='utf8')
    for line in patch.splitlines():
        if line.startswith('+++ b/Sources/'):
            source = package / line.removeprefix('+++ b/')
            source.write_bytes(source.read_bytes().replace(b'\r\n', b'\n'))
    subprocess.run(['git', '-c', 'core.autocrlf=false', 'apply', '--no-index', '--unidiff-zero', '-'],
                   cwd=package, input=patch.encode('utf8'), check=True)


def prepare(root):
    build = root / 'build'
    build.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=build) as temp:
        checkout = Path(temp) / 'checkout'
        subprocess.run(['git', 'init', '-q', str(checkout)], check=True)
        subprocess.run(['git', 'fetch', '--depth=1', '--no-tags', UPSTREAM, REVISION],
                       cwd=checkout, check=True, timeout=120)
        subprocess.run(['git', 'checkout', '--detach', REVISION], cwd=checkout, check=True)
        package = Path(temp) / 'FrontAM'
        stage(checkout, package)
        destination = build / 'FrontAM'
        if destination.exists():
            shutil.rmtree(destination)
        package.rename(destination)
