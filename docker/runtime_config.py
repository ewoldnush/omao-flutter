"""Keep whole configuration files in private tmpfs; workspace gets links only."""

import os
from pathlib import Path, PurePosixPath
import shutil
import sys
import tarfile

SECRET_ROOT = Path('/run/omao-config/files')
WORKSPACE = Path('/workspace/src')


def allowed_path(name):
    path = PurePosixPath(name)
    return (
        len(path.parts) == 1
        and (path.name == '.env' or path.name.startswith('.env.'))
    ) or (
        len(path.parts) == 2
        and path.parts[0] == 'scripts'
        and path.name.endswith('.env')
    )


def prune_workspace(workspace):
    # Remove legacy persisted copies as well as links from the previous task.
    if not workspace.exists():
        return
    candidates = [workspace / '.env', *workspace.glob('.env.*')]
    candidates.extend((workspace / 'scripts').glob('*.env'))
    for path in candidates:
        if path.is_symlink() or path.is_file():
            path.unlink()


def prepare(archive, secret_root=SECRET_ROOT, workspace=WORKSPACE, uid=0, gid=10001):
    prune_workspace(workspace)
    if secret_root.exists():
        shutil.rmtree(secret_root)
    secret_root.mkdir(mode=0o750, parents=True)
    os.chown(secret_root, uid, gid)
    secret_root.chmod(0o750)
    records = []
    if archive.is_file():
        with tarfile.open(archive) as bundle:
            for member in bundle.getmembers():
                if not member.isfile() or not allowed_path(member.name):
                    raise ValueError('运行配置归档包含不支持的路径或文件类型')
                with bundle.extractfile(member) as source:
                    data = source.read()
                data = data.removeprefix(b'\xef\xbb\xbf').replace(b'\r\n', b'\n')
                records.append((PurePosixPath(member.name), data))
    # Validate the entire archive before exposing any new configuration.
    for relative, data in records:
        target = secret_root / relative
        target.parent.mkdir(mode=0o750, parents=True, exist_ok=True)
        os.chown(target.parent, uid, gid)
        target.parent.chmod(0o750)
        with target.open('xb') as file:
            file.write(data)
        os.chown(target, uid, gid)
        target.chmod(0o440)


def link_workspace(secret_root=SECRET_ROOT, workspace=WORKSPACE):
    count = 0
    for source in secret_root.rglob('*'):
        if not source.is_file():
            continue
        target = workspace / source.relative_to(secret_root)
        target.parent.mkdir(parents=True, exist_ok=True)
        if target.is_symlink() or target.is_file():
            target.unlink()
        target.symlink_to(source)
        count += 1
    print(f'已提供 {count} 份只读运行配置（tmpfs），未复制到持久工作区。')


if __name__ == '__main__':
    os.umask(0o077)
    if len(sys.argv) == 3 and sys.argv[1] == 'prepare':
        prepare(Path(sys.argv[2]))
    elif sys.argv[1:] == ['link']:
        link_workspace()
    elif sys.argv[1:] == ['prune']:
        prune_workspace(WORKSPACE)
    else:
        raise SystemExit(64)
