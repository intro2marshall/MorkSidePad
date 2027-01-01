#!/usr/bin/env python3
"""Rebuild or check the public dependency inventory. Offline, Python 3.11+."""
import argparse
import ast
import csv
import hashlib
import io
import json
import os
from pathlib import Path
import re
import sys

try:
    import tomllib
except ImportError:
    sys.exit("Python 3.11+ is required for tomllib.")

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / 'docs/dependencies'
CARGO = 'desktop/src-tauri/Cargo.toml'
RUST_LOCK = 'desktop/src-tauri/Cargo.lock'
NPM = 'desktop/package.json'
NPM_LOCK = 'desktop/package-lock.json'
AIR = 'src/tablet/airplay'
INPUTS = (CARGO, RUST_LOCK, NPM, NPM_LOCK, 'src/host/Package.swift',
          'src/LICENSE.MacExtend', 'src/transport/LICENSE.Go',
          'src/Keyboard/Lexicon/NOTICE', AIR + '/COPYING', AIR + '/NOTICES.txt',
          AIR + '/THIRD_PARTY.txt', AIR + '/distribution.json',
          'docs/dependencies/NOTICE.desktop.txt', 'LICENSES/MIT.txt', 'LICENSES/GPL-3.0-only.txt')


def table(header, rows):
    buf = io.StringIO()
    out = csv.writer(buf, lineterminator='\n')
    out.writerow(header.split())
    out.writerows(sorted(rows))
    return buf.getvalue().encode('utf-8')


def require(ok, error):
    if not ok:
        raise ValueError(error)


def notices(directory):
    """Index public notice filenames at the package root, never copy the files."""
    return '|'.join(sorted(f.name for f in directory.iterdir() if
        f.name.upper().startswith(('LICEN', 'NOTICE', 'COPYRIGHT', 'COPYING', 'UNLICENSE'))
        and f.is_file())) or '-'


def crates(home):
    registry = home / 'registry/src'
    manifest = tomllib.loads((ROOT / CARGO).read_text('utf-8'))
    lock = tomllib.loads((ROOT / RUST_LOCK).read_text('utf-8'))
    direct = {name: group for group in ('dependencies', 'build-dependencies', 'dev-dependencies')
              for name in manifest.get(group, {})}
    local = [p for p in lock['package'] if 'source' not in p]
    require(len(local) == 1 and local[0]['name'] == manifest['package']['name']
            and local[0]['version'] == manifest['package']['version']
            and set(local[0]['dependencies']) == set(direct),
            'Check Cargo.toml, Cargo.lock and direct dependency mapping.')
    rows = []
    for p in lock['package']:
        if 'source' not in p:
            continue
        require(p['source'] == 'registry+https://github.com/rust-lang/crates.io-index',
                'Review non-crates.io dependencies separately.')
        name, ver = p['name'], p['version']
        tag = name + '-' + ver
        require(re.fullmatch(r'[a-zA-Z0-9_.+-]+', tag), 'Unexpected crate name.')
        files = sorted(registry.glob('index.crates.io-*/' + tag + '/Cargo.toml'))
        require(files, f'Missing {tag} public manifest. Check CARGO_HOME and offline cache.')
        meta = tomllib.loads(files[0].read_text('utf-8'))['package']
        require(meta['name'] == name and meta['version'] == ver and meta.get('license'),
                f'Check Cargo metadata for {tag}.')
        rows.append((name, ver, direct.get(name, '-'), meta['license'], notices(files[0].parent)))
    return rows


def packages():
    manifest = json.loads((ROOT / NPM).read_bytes())
    entries = json.loads((ROOT / NPM_LOCK).read_bytes())['packages']
    direct = {}
    for group in ('dependencies', 'devDependencies', 'optionalDependencies', 'peerDependencies'):
        require(manifest.get(group) == entries[''].get(group), 'Update package-lock.json.')
        for name in manifest.get(group, {}):
            direct['node_modules/' + name] = group
    require(direct.keys() <= entries.keys(), 'Missing direct npm dependency.')
    rows = []
    for key, pkg in entries.items():
        if not key:
            continue
        require(pkg.get('resolved', '').startswith('https://registry.npmjs.org/') and
                re.fullmatch(r'(?:node_modules/(?:@[\w.-]+/)?[\w.-]+/?)+', key)
                and '..' not in key.split('/'), 'Review npm source or path.')
        name = key.rsplit('node_modules/', 1)[1]
        flags = '|'.join(k for k in ('dev', 'optional', 'devOptional', 'peer') if pkg.get(k))
        folder = ROOT / 'desktop' / key
        info = folder / 'package.json'
        # Optional packages are host-dependent. Keep the rows identical across hosts.
        if info.is_file() or not pkg.get('optional'):
            require(info.is_file(), f'Missing offline npm metadata for {name}.')
            local = json.loads(info.read_bytes())
            require(all(local.get(k) == v for k, v in
                        [('name', name), ('version', pkg['version']), ('license', pkg['license'])]),
                    f'Check installed package metadata for {name}.')
        files = 'optional' if pkg.get('optional') else notices(folder)
        rows.append((name, pkg['version'], direct.get(key, '-'), flags or '-', pkg['license'], files))
    return rows


def literals(script, key):
    # Read the declared input tables only. Do not import or execute build scripts.
    tree = ast.parse((ROOT / script).read_bytes())
    match = [s.value for s in tree.body if isinstance(s, ast.Assign) and
             any(isinstance(t, ast.Name) and t.id == key for t in s.targets)]
    require(len(match) == 1, f'Check {key} metadata in {script}.')
    return ast.literal_eval(match[0])


def airplay():
    sources = literals('scripts/prepare-airplay.py', 'sources')
    artifacts = literals(AIR + '/embed.py', 'artifacts')
    rows = []
    for name, (url, digest) in sources.items():
        require(re.fullmatch(r'https://(?:github\.com|codeload\.github\.com)/[A-Za-z0-9_./-]+', url),
                'Review AirPlay input location.')
        rows.append(('-', name, url, digest))
    for abi, libs in artifacts.items():
        for name, digest in libs.items():
            origin = 'JNI adapter build' if name == 'libpadside_air.so' else 'airplayer.apk'
            rows.append((abi, name, origin, digest))
    require(all(re.fullmatch(r'[a-f0-9]{64}', row[3]) for row in rows), 'Check AirPlay digests.')
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--check', action='store_true', help='compare in memory without writing')
    parser.add_argument('--cargo-home', type=Path, default=os.environ.get('CARGO_HOME') or
                        Path.home() / '.cargo', help='local Cargo cache containing registry/src')
    args = parser.parse_args()
    rust, npm, air = crates(args.cargo_home), packages(), airplay()
    data = {
        'cargo.csv': table('name version direct_group declared_license root_notices', rust),
        'npm.csv': table('name version direct_group flags declared_license root_notices', npm),
        'airplay.csv': table('abi name origin expected_sha256', air),
        'inputs.sha256': ''.join(hashlib.sha256((ROOT / path).read_bytes()).hexdigest() +
                                 '  ' + path + '\n' for path in sorted(INPUTS)).encode('utf-8'),
    }
    if not args.check:
        OUT.mkdir(parents=True, exist_ok=True)
    for filename, body in data.items():
        dest = OUT / filename
        if args.check:
            require(dest.is_file() and dest.read_bytes() == body, f'Inventory differs: {filename}')
        else:
            dest.write_bytes(body)
    print('Checked' if args.check else 'Generated', len(rust), 'crates,', len(npm),
          'npm packages,', len(air), 'AirPlay entries.')


if __name__ == '__main__':
    try:
        main()
    except OSError:
        sys.exit('Unable to read a local dependency input or inventory file.')
    except (KeyError, ValueError, TypeError) as exc:
        sys.exit(str(exc))
