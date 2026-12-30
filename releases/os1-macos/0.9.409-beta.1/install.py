"""OS-1 build 475 fresh-user beta. No admin, provider call, app launch or package scripts."""
import contextlib
import ctypes as c
import errno
import hashlib
import os
from pathlib import Path
import plistlib
import shutil
import signal
import stat
import subprocess as sp
import sys
import tempfile

VERSION = '0.9.409'
BUILD = '475'
APP = 'OS-1 CLODEX.app'
PKG = 'OS-1.pkg.data'  # not a double-click system installer
# Pinned here by the release packager. Verify the *ZIP* against the independent
# publisher digest first. An internal checksum cannot authenticate its issuer.
PKG_SHA = '2fb2cb78d35dd927fc65caa7ca3a2e181bd777cb8a88340350636aef530a69ab'
VERIFY_SHA = 'd044e1100bae24794d59851e82ea5a620bd7acc32715ae5ff799d8ad614e85e5'
META_SHA = '1b9e4594363a0422ac0fa87bed5db34d70b65696abc2ebb1b5bdf86f6dc89e91'
ROOT = Path(__file__).resolve().parent
SAFE_PATH = '/usr/bin:/bin:/usr/sbin:/sbin'


def require(condition, message):
    if not condition:
        raise ValueError(message)


def checked_file(path):
    st = path.lstat()
    require(stat.S_ISREG(st.st_mode) and st.st_nlink == 1, 'Not a single regular file: ' + path.name)
    return st


def digest(path):
    checked_file(path)
    with path.open('rb') as inp:
        h = hashlib.sha256()
        for chunk in iter(lambda: inp.read(1024 * 1024), b''):
            h.update(chunk)
    return h.hexdigest()


def copy_exclusive(source, destination, mode):
    st = checked_file(source)
    fd = os.open(source, os.O_RDONLY | os.O_NOFOLLOW)
    with os.fdopen(fd, 'rb') as inp:
        require(os.path.samestat(st, os.fstat(fd)), 'Source changed while opening')
        with destination.open('xb') as out:
            shutil.copyfileobj(inp, out)
            os.fchmod(out.fileno(), mode)
            out.flush()
            os.fsync(out.fileno())


# Darwin headers: sys/stdio.h and sys/xattr.h. Never overwrite an existing
# destination (even a racing, empty directory or dangling symlink).
libc = c.CDLL(None, use_errno=True)
rename_exclusive = libc.renameatx_np
rename_exclusive.argtypes = (c.c_int, c.c_char_p, c.c_int, c.c_char_p, c.c_uint)
rename_exclusive.restype = c.c_int
getxattr = libc.getxattr
setxattr = libc.setxattr
getxattr.argtypes = setxattr.argtypes = (c.c_char_p, c.c_char_p, c.c_void_p, c.c_size_t, c.c_uint32, c.c_int)
getxattr.restype, setxattr.restype = c.c_ssize_t, c.c_int
RENAME_EXCL, XATTR_NOFOLLOW, XATTR_CREATE = 4, 1, 2
Q = b'com.apple.quarantine'


def move(src, a, dst, b):
    if rename_exclusive(src, os.fsencode(a), dst, os.fsencode(b), RENAME_EXCL):
        e = c.get_errno()
        raise OSError(e, os.strerror(e), b)


def quarantine(path):
    buf = c.create_string_buffer(65536)
    length = getxattr(os.fsencode(path), Q, buf, len(buf), 0, XATTR_NOFOLLOW)
    if length < 0:
        e = c.get_errno()
        if e == errno.ENOATTR:
            return None
        raise OSError(e, 'Cannot read download quarantine', path.name)
    return buf.raw[:length]


def preserve(path, mark):
    # pkgutil expansion may not propagate download provenance. Preserve it on
    # every newly staged entry point; never clear or replace existing metadata.
    if mark is not None and quarantine(path) is None:
        if setxattr(os.fsencode(path), Q, mark, len(mark), 0, XATTR_NOFOLLOW | XATTR_CREATE):
            raise OSError(c.get_errno(), 'Cannot preserve download quarantine', path.name)
        require(quarantine(path) == mark, 'Download quarantine did not persist')


def run(argv, work, **options):
    env = {'PATH': SAFE_PATH, 'HOME': str(work), 'TMPDIR': str(work), 'LC_ALL': 'C'}
    env.update(options.pop('env', {}))
    result = sp.run(argv, cwd=work, env=env, stdout=sp.PIPE, stderr=sp.PIPE, **options)
    if result.returncode:
        raise ValueError(Path(argv[0]).name + ' failed: ' + (result.stdout + result.stderr)[-1200:].decode('utf-8', 'replace'))
    data = result.stderr + result.stdout if argv[0] == '/usr/bin/codesign' else result.stdout
    return data.decode('utf-8', 'replace')


def check_version(bundle, identifier):
    info = bundle / 'Contents/Info.plist'
    checked_file(info)
    p = plistlib.loads(info.read_bytes())
    require((p['CFBundleIdentifier'], p['CFBundleShortVersionString'], p['CFBundleVersion']) ==
            (identifier, VERSION, BUILD), 'Wrong application identity/version/build: ' + bundle.name)


def verify_bundle(app, cli, config, work):
    helpers = app / 'Contents/Helpers/OS-1 Checkout.app'
    bundled = app / 'Contents/Resources/os1'
    for bundle, ident in ((app, 'com.omaragi.os1'), (helpers, 'com.omaragi.os1.checkout')):
        require(stat.S_ISDIR(bundle.lstat().st_mode), 'Invalid app directory')
        check_version(bundle, ident)
    require(digest(cli) == digest(bundled), 'CLI differs from the sealed bundled CLI')
    require(digest(config) == digest(app / 'Contents/Resources/config.json'), 'Configuration mismatch')
    for item, ident, executable in (
        (app, 'com.omaragi.os1', app / 'Contents/MacOS/OS1App'),
        (helpers, 'com.omaragi.os1.checkout', helpers / 'Contents/MacOS/OS1Checkout'),
        (cli, 'com.omaragi.os1.runtime.bundled', cli),
    ):
        checked_file(executable)
        require(os.access(executable, os.X_OK), 'Executable bit missing: ' + executable.name)
        run(['/usr/bin/codesign', '--verify', '--strict', '--deep', '--all-architectures', item], work)
        details = run(['/usr/bin/codesign', '-d', '--verbose=2', item], work)
        require('Identifier=' + ident in details.splitlines(), 'Unexpected code identifier: ' + item.name)
        require(sorted(run(['/usr/bin/lipo', '-archs', executable], work).split()) == ['arm64', 'x86_64'],
                'Expected Apple Silicon and Intel: ' + executable.name)


def prepare(work):
    for p in (ROOT / PKG, ROOT / 'latest.json', ROOT / 'verify-only.txt', Path(__file__).resolve()):
        checked_file(p)
    mark = next((q for q in (quarantine(ROOT / PKG), quarantine(Path(__file__).resolve()),
                              quarantine(ROOT), quarantine(ROOT / 'verify-only.txt'), quarantine(ROOT / 'latest.json'))
                 if q is not None), None)
    package, metadata = work / 'OS-1.pkg', work / 'latest.json'
    copy_exclusive(ROOT / PKG, package, 0o600)
    copy_exclusive(ROOT / 'latest.json', metadata, 0o600)
    require(digest(package) == PKG_SHA and digest(metadata) == META_SHA, 'Package or manifest digest mismatch')
    preserve(package, mark)
    program = (ROOT / 'verify-only.txt').read_bytes()
    require(hashlib.sha256(program).hexdigest() == VERIFY_SHA, 'Verifier digest mismatch')
    result = run(['/bin/bash', '--noprofile', '--norc', '-s'], work, input=program, env={
        'OS1_ALLOW_UNNOTARIZED_BETA': '1', 'OS1_BETA_PACKAGE_PATH': str(package),
        'OS1_BETA_MANIFEST_PATH': str(metadata), 'OS1_VERIFY_ONLY': '1',
        'OS1_SKIP_LOGIN': '1', 'OS1_SKIP_PREREQUISITES': '1', 'OS1_ENABLE_FLEET': '0',
        'OS1_MINIMUM_RELEASE_VERSION': VERSION, 'OS1_MINIMUM_RELEASE_BUILD': BUILD,
    })
    require('OS-1 package verification succeeded; installation was not performed.' in result.splitlines(),
            'No verification receipt from the original OS-1 installer')
    # Even if Apple assessment passed, still require the original payload
    # inventory and architecture gates (the verifier invokes both branches).
    require('OS-1 verified public beta payload inventory.' in result.splitlines(),
            'Missing strict package verification receipt')
    require(digest(package) == PKG_SHA, 'Package changed after verification')
    run(['/usr/sbin/pkgutil', '--expand-full', package, work / 'expanded'], work)
    payload = work / 'expanded/OS-1-component.pkg/Payload'
    app = payload / 'Applications' / APP
    stage = work / 'stage'
    stage.mkdir(mode=0o700)
    target = stage / APP
    require(app.is_dir() and not app.is_symlink(), 'Invalid package layout')
    for item in [app, *app.rglob('*')]:
        st = item.lstat()
        require((stat.S_ISREG(st.st_mode) and st.st_nlink == 1 or stat.S_ISDIR(st.st_mode))
                and not st.st_mode & 0o6022, 'Unsafe package entry: ' + item.name)
    os.rename(app, target)
    copy_exclusive(target / 'Contents/Resources/os1', stage / 'os1', 0o700)
    copy_exclusive(target / 'Contents/Resources/config.json', stage / 'config.json', 0o600)
    # Preserve any quarantine inherited by the expanded bundle itself.
    if mark is None:
        mark = quarantine(target)
    for item in (target, target / 'Contents/MacOS/OS1App', target / 'Contents/Resources/os1',
                 target / 'Contents/Helpers/OS-1 Checkout.app',
                 target / 'Contents/Helpers/OS-1 Checkout.app/Contents/MacOS/OS1Checkout',
                 stage / 'os1', stage / 'config.json'):
        preserve(item, mark)
    verify_bundle(target, stage / 'os1', stage / 'config.json', work)
    return stage, mark


def owned(fd):
    st = os.fstat(fd)
    require(st.st_uid == os.getuid() and not st.st_mode & 0o022,
            'Unsafe destination: folders must be owned by this user and not group/other writable')


def commit(home, stage, mark):
    # Directory descriptors bind the operation to checked, user-owned parents.
    # Install GUI last. On error undo only exact inodes moved by this attempt.
    created, placed = [], []
    with contextlib.ExitStack() as stack:
        def directory(name, parent=None, create=False):
            try:
                if create:
                    os.mkdir(name, mode=0o700, dir_fd=parent)
                    created.append((parent, name, os.stat(name, dir_fd=parent, follow_symlinks=False)))
            except FileExistsError:
                pass
            fd = os.open(name, os.O_DIRECTORY | os.O_RDONLY | os.O_NOFOLLOW, dir_fd=parent)
            stack.callback(os.close, fd)
            owned(fd)
            return fd

        def state(fd, name):
            return os.stat(name, dir_fd=fd, follow_symlinks=False)

        def release(fd, name, old):
            require(os.path.samestat(old, state(fd, name)), 'Destination identity changed: ' + name)

        def interrupted(sig, _frame):
            raise InterruptedError('Interrupted; rolling back')

        for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
            stack.callback(signal.signal, sig, signal.signal(sig, interrupted))
        try:
            root = directory(home)
            source = directory(stage)
            apps = directory('Applications', root, True)
            local = directory('.local', root, True)
            bin_dir = directory('bin', local, True)
            targets = [(bin_dir, 'config.json'), (bin_dir, 'os1'), (apps, APP)]
            for fd, name in targets:
                try:
                    state(fd, name)
                except FileNotFoundError:
                    continue
                raise FileExistsError('Existing target; fresh install refused: ' + name)
            for fd, name in targets:
                current = state(source, name)
                old_mask = signal.pthread_sigmask(signal.SIG_BLOCK, {signal.SIGINT, signal.SIGTERM, signal.SIGHUP})
                try:
                    move(source, name, fd, name)
                    placed.append((fd, name, current))
                finally:
                    signal.pthread_sigmask(signal.SIG_SETMASK, old_mask)
            app, cli, config = home / 'Applications' / APP, home / '.local/bin/os1', home / '.local/bin/config.json'
            for (fd, name, old), path in zip(placed, (config, cli, app)):
                release(fd, name, old)
                require(os.path.samestat(path.lstat(), old), 'Destination parent changed')
                require(mark is None or quarantine(path) is not None, 'Lost download quarantine')
            verify_bundle(app, cli, config, stage.parent)
        except BaseException:
            for fd, name, old in reversed(placed):
                try:
                    release(fd, name, old)
                    move(fd, name, source, name)
                except (ValueError, OSError) as e:
                    print('ROLLBACK: retained unverified destination', name, str(e), file=sys.stderr)
            for parent, name, old in reversed(created):
                try:
                    release(parent, name, old)
                    os.rmdir(name, dir_fd=parent)
                except (ValueError, OSError):
                    pass  # Never remove a parent that changed or contains other files.
            raise


def main():
    os.umask(0o077)
    require(sys.argv[1:] in (['--verify-only'], ['--accept-local-beta']),
            'Usage: /usr/bin/python3 -IB install.py --verify-only | --accept-local-beta')
    require(os.getuid() == os.geteuid() != 0, 'Run as a regular user, never with sudo')
    require(sys.platform == 'darwin' and sys.version_info >= (3, 9), 'macOS with Python 3.9+ required')
    home = Path(os.environ['HOME'])
    require(home.is_absolute() and home == home.resolve(strict=True) and home != Path('/'), 'Invalid or linked home')
    print('OS-1 0.9.409 (475) · local beta, not Apple-notarized. macOS protections stay in force.', flush=True)
    accepting = sys.argv[1] == '--accept-local-beta'
    if accepting:
        for item in (home / '.os1', home / 'Library/Application Support/OS-1',
                     home / '.config/os1', home / 'Applications' / APP,
                     home / '.local/bin/os1', home / '.local/bin/config.json'):
            require(not os.path.lexists(item), 'Existing user state or target. No upgrades or replacements: ' + str(item))
    with tempfile.TemporaryDirectory(dir=home, prefix='.os1-install-475.') as folder:
        stage, mark = prepare(Path(folder))
        if accepting:
            commit(home, stage, mark)
    if accepting:
        print('Installed and verified OS-1 0.9.409 (475) files in ~/Applications and ~/.local/bin.')
        print('No app launched; sign-in, first-run downloads, execution and macOS approval not verified.')
    else:
        print('Verified OS-1 0.9.409 (475) package, application, helper and bundled CLI. No installation.')


if __name__ == '__main__':
    try:
        main()
    except (ValueError, OSError, KeyError, RuntimeError, plistlib.InvalidFileException) as error:
        sys.exit('OS-1 stopped: ' + str(error))
