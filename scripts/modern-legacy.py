#!/usr/bin/env python3
"""Experimental native Apple Silicon builds of the two legacy camera targets."""
import argparse
import fcntl
import hashlib
import json
import os
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

ROOT = Path(__file__).resolve().parents[1]
PROJECT = ROOT / 'legacy-camera'
OUTPUT = ROOT / 'build/modern-legacy'
THEOS = Path(os.environ.get('THEOS', OUTPUT / 'theos')).expanduser().resolve()
PREFIX = THEOS / 'toolchain/legacy/bin/arm-apple-darwin11-'
REFERENCE = OUTPUT / 'openrevive'
REVISION = '3a8d44c6a2e04d641a2a5fe8283464163b7df277'
TARGETS = {'legacy': 'RetroLiveCamera', 'classic': 'RetroLiveClassic'}
HARDWARE = {'legacy': {'iPhone4,1'}, 'classic': {'iPhone5,3', 'iPhone5,4'}}


def selected_sdk():
    version = os.environ.get('SDK_VERSION') or ('8.2' if sdk_path('8.2').is_dir() else '8.1')
    if version not in ('6.1', '8.1', '8.2'):
        raise ValueError(f'Unsupported historical SDK: {version}')
    return version


def run(*args, **kwargs):
    return subprocess.run([str(arg) for arg in args], check=True, **kwargs)


def output(*args):
    return run(*args, stdout=subprocess.PIPE, text=True).stdout.strip()


def bootstrap():
    OUTPUT.mkdir(parents=True, exist_ok=True)
    if not REFERENCE.exists():
        run('git', 'clone', 'https://github.com/OpenRevive/legacy-toolkit.git', REFERENCE)
        run('git', '-C', REFERENCE, 'checkout', '--detach', REVISION)
    if output('git', '-C', REFERENCE, 'rev-parse', 'HEAD') != REVISION:
        raise ValueError('OpenRevive checkout differs from the tested revision')
    env = dict(os.environ, THEOS=str(THEOS))
    doctor_result = subprocess.run([sys.executable, str(REFERENCE / 'tools/theos/doctor.py')], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    if doctor_result.returncode:
        run(sys.executable, REFERENCE / 'tools/theos/bootstrap.py', env=env)
    if not sdk_path('8.2').is_dir() and not sdk_path('8.1').is_dir():
        pins = json.loads((REFERENCE / 'tools/theos/pins.json').read_text())
        mirror = THEOS / 'sdk-legacy-source'
        with tempfile.TemporaryDirectory(dir=THEOS / 'sdks') as temporary:
            archive = Path(temporary) / 'iPhoneOS8.1.sdk.tbz2'
            with archive.open('wb') as stream:
                run('git', '-C', mirror, 'show', pins['legacy-sdk'] + ':iPhoneOS8.1.sdk.tbz2', stdout=stream)
            if hashlib.sha256(archive.read_bytes()).hexdigest() != 'd934eba1a863efb1890181048febd4ca6ec8612c8b33fa4f4c423f2176ca5d39':
                raise ValueError('SDK 8.1 archive checksum does not match')
            run('tar', '-xjf', archive, '-C', temporary)
            source = Path(temporary) / 'iPhoneOS8.1.sdk'
            if plistlib.loads((source / 'SDKSettings.plist').read_bytes())['Version'] != '8.1':
                raise ValueError('Unexpected SDK 8.1 metadata')
            source.rename(sdk_path('8.1'))


def project_settings(target):
    app, sdk = TARGETS[target], selected_sdk()
    data = json.loads(output('plutil', '-convert', 'json', '-o', '-', PROJECT / 'RetroLiveCamera.xcodeproj/project.pbxproj'))
    objects = data['objects']
    project = objects[data['rootObject']]
    native = next(objects[key] for key in project['targets'] if objects[key]['name'] == app)

    def settings(node):
        configs = objects[node['buildConfigurationList']]['buildConfigurations']
        return next(objects[key]['buildSettings'] for key in configs if objects[key]['name'] == 'Release')

    config = settings(project) | settings(native)
    paths = {}

    def visit(key, parent):
        item = objects[key]
        path = parent / item.get('path', '')
        paths[key] = path
        for child in item.get('children', []):
            visit(child, path)

    visit(project['mainGroup'], Path())
    phases = {objects[key]['isa']: [objects[file]['fileRef'] for file in objects[key]['files']] for key in native['buildPhases']}
    sources = [paths[key] for key in phases['PBXSourcesBuildPhase']]
    frameworks = [paths[key].stem for key in phases['PBXFrameworksBuildPhase']]
    resources = []
    for key in phases['PBXResourcesBuildPhase']:
        item = objects[key]
        if item['isa'] == 'PBXVariantGroup':
            for child in item['children']:
                path = paths[child]
                resources.append((path, Path(path.parent.name) / path.name))
        else:
            path = paths[key]
            resources.append((path, Path(path.name)))
    return app, sdk, config, sources, frameworks, resources


def sdk_path(version):
    return THEOS / 'sdks' / f'iPhoneOS{version}.sdk'


def doctor():
    print(output('xcodebuild', '-version'))
    for tool in ('gmake', 'ldid', 'ssh', 'scp', 'idevice_id', 'ideviceinfo', 'ideviceinstaller'):
        print(f'{tool}: {shutil.which(tool) or "missing"}')
    linker = Path(str(PREFIX) + 'ld')
    print(f'Theos: {THEOS}')
    if linker.is_file():
        run(linker, '-v')
    else:
        print(f'Compatible linker missing: {linker}')
    missing = not linker.is_file() or not (THEOS / 'makefiles/common.mk').is_file() or not shutil.which('gmake') or not shutil.which('ldid')
    for version in ('6.1', '8.1', '8.2'):
        path = sdk_path(version)
        present = (path / 'System/Library/Frameworks/UIKit.framework/Headers/UIKit.h').is_file()
        print(f'SDK {version}: {path} ({"available" if present else "missing"})')
        if version == selected_sdk():
            missing |= not present
    print(f'Selected build SDK: {selected_sdk()}')
    return not missing


def prepare(target):
    app, sdk, config, sources, frameworks, resources = project_settings(target)
    minimum = config['IPHONEOS_DEPLOYMENT_TARGET']
    archs = config['ARCHS']
    if isinstance(archs, str):
        archs = [archs]
    folder = OUTPUT / target
    folder.mkdir(parents=True, exist_ok=True)
    source_link = folder / 'RetroLiveCamera'
    if not source_link.exists():
        source_link.symlink_to(PROJECT / 'RetroLiveCamera', target_is_directory=True)
    for path in sources:
        if not (PROJECT / path).is_file():
            raise ValueError(f'Missing source: {path}')
    # Stage only the resource files present in the Xcode target, retaining .lproj directories.
    with tempfile.TemporaryDirectory(dir=folder) as temporary:
        stage = Path(temporary) / 'Resources'
        stage.mkdir()
        for source, destination in resources:
            src, dest = PROJECT / source, stage / destination
            dest.parent.mkdir(parents=True, exist_ok=True)
            if src.is_dir():
                shutil.copytree(src, dest, ignore=shutil.ignore_patterns('.DS_Store'))
            elif src.suffix == '.strings':
                run('plutil', '-convert', 'binary1', '-o', dest, src)
            else:
                shutil.copy2(src, dest)
        info = plistlib.loads((PROJECT / config['INFOPLIST_FILE']).read_bytes())
        version_number = str(os.environ.get('CURRENT_PROJECT_VERSION') or config.get('CURRENT_PROJECT_VERSION') or '1')
        if not re.fullmatch(r'[0-9]+(?:\.[0-9]+){0,2}', version_number):
            raise ValueError(f'Unsupported build number: {version_number}')
        replacements = {'$(EXECUTABLE_NAME)': app, '$(PRODUCT_NAME)': app,
                        '$(PRODUCT_BUNDLE_IDENTIFIER)': config['PRODUCT_BUNDLE_IDENTIFIER'],
                        '$(CURRENT_PROJECT_VERSION)': version_number}
        info = {key: replacements.get(value, value) if isinstance(value, str) else value for key, value in info.items()}
        info.update(MinimumOSVersion=minimum, UIDeviceFamily=[1], CFBundleSupportedPlatforms=['iPhoneOS'], DTSDKName=f'iphoneos{sdk}')
        (stage / 'Info.plist').write_bytes(plistlib.dumps(info, fmt=plistlib.FMT_BINARY))
        destination = folder / 'Resources'
        if destination.exists():
            shutil.rmtree(destination)
        stage.rename(destination)
    includes = [path.replace('$(SRCROOT)/', '') for path in config['HEADER_SEARCH_PATHS']]
    defines = [flag for flag in config['GCC_PREPROCESSOR_DEFINITIONS'] if flag != '$(inherited)']
    diagnostics = os.environ.get('RLV_PERFORMANCE_DIAGNOSTICS') == '1'
    if diagnostics:
        defines.append('RLV_PERFORMANCE_DIAGNOSTICS=1')
    flags = ['-fobjc-arc', '-std=gnu99'] + [f'-I{path}' for path in includes] + [f'-D{flag}' for flag in defines]
    linker = f'-fuse-ld={PREFIX}ld -mlinker-version=450 -Wl,-no_data_const -Wl,-no_fixup_chains -Wl,-sdk_version,{sdk}'
    (folder / 'Makefile').write_text(f'''TARGET := iphone:clang:{sdk}:{minimum}
ARCHS := {' '.join(archs)}
DEBUG := 0
FINALPACKAGE := 1
THEOS_PACKAGE_SCHEME :=
TARGET_STRIP := {PREFIX}strip
TARGET_CODESIGN_ALLOCATE := {PREFIX}codesign_allocate
TARGET_CODESIGN_FLAGS := -S -Hsha1
include $(THEOS)/makefiles/common.mk
APPLICATION_NAME := {app}
{app}_FILES := {' '.join(map(str, sources))}
{app}_FRAMEWORKS := {' '.join(frameworks)}
{app}_USE_MODULES := 0
{app}_CFLAGS := {' '.join(flags)}
{app}_LDFLAGS := {linker}
include $(THEOS_MAKE_PATH)/application.mk
''')
    print(f'{app}: {len(sources)} Objective-C files, {len(frameworks)} frameworks, {len(resources)} resource entries; iOS {minimum}, SDK {sdk}, {" ".join(archs)}, build {version_number}{", performance diagnostics" if diagnostics else ""}')
    return folder


def verify_executable(executable, target, sdk):
    _, _, config, _, _, _ = project_settings(target)
    architectures = config['ARCHS']
    if isinstance(architectures, str):
        architectures = [architectures]
    actual = output('lipo', '-archs', executable).split()
    if set(architectures) != set(actual):
        raise ValueError(f'Wrong executable architectures: {actual}')
    def version_number(value):
        major, minor = map(int, value.split('.'))
        return major << 16 | minor << 8

    with tempfile.TemporaryDirectory() as temporary:
        for arch in architectures:
            binary = Path(temporary) / arch
            if len(actual) > 1:
                run('lipo', executable, '-thin', arch, '-output', binary)
            else:
                shutil.copyfile(executable, binary)
            data = binary.read_bytes()
            magic, _, _, filetype, count, commands_size, _ = struct.unpack_from('<7I', data)
            if magic not in (0xfeedface, 0xfeedfacf) or filetype != 2:
                raise ValueError('Expected a thin Mach-O executable')
            position = 32 if magic == 0xfeedfacf else 28
            deployment = signature = None
            for _ in range(count):
                command, size = struct.unpack_from('<II', data, position)
                if command == 0x25:
                    deployment = struct.unpack_from('<II', data, position + 8)
                if command == 0x1d:
                    signature = struct.unpack_from('<II', data, position + 8)
                if command == 0x80000034 or (command in (1, 0x19) and data[position+8:position+24].rstrip(b'\0') == b'__DATA_CONST'):
                    raise ValueError('Incompatible modern Mach-O layout')
                position += size
            load_commands = output('otool', '-l', binary)
            if arch == 'armv7' and ('sectname __stub_helper' not in load_commands or 'sectname __la_symbol_ptr' not in load_commands):
                raise ValueError('Expected traditional ARMv7 dyld lazy-binding sections')
            if deployment != (version_number(config['IPHONEOS_DEPLOYMENT_TARGET']), version_number(sdk)):
                raise ValueError(f'Unexpected Mach-O deployment metadata: {deployment}')
            if not signature:
                raise ValueError('Missing Mach-O code signature')
            offset, length = signature
            blob = data[offset:offset+length]
            magic, _, count = struct.unpack_from('>III', blob)
            if magic != 0xfade0cc0:
                raise ValueError('Invalid signature superblob')
            directories = [start for kind, start in struct.iter_unpack('>II', blob[12:12+count*8]) if kind == 0]
            if len(directories) != 1:
                raise ValueError('Missing primary CodeDirectory')
            directory = blob[directories[0]:]
            magic, size, _, _, hashes, _, _, slots, limit, width, algorithm, _, pages = struct.unpack_from('>9I4B', directory)
            if magic != 0xfade0c02 or (width, algorithm) != (20, 1) or limit != offset or not slots or slots != (limit + (1 << pages) - 1) >> pages or hashes+slots*width > size:
                raise ValueError('Expected legacy SHA-1 CodeDirectory')
            for i in range(slots):
                block = data[i << pages:min((i+1) << pages, limit)]
                if hashlib.sha1(block).digest() != directory[hashes+i*width:hashes+(i+1)*width]:
                    raise ValueError(f'Invalid code page hash in {arch}')
            print(f'{arch}: iOS {config["IPHONEOS_DEPLOYMENT_TARGET"]}, SDK {sdk}, SHA-1 signature verified ({slots} pages)')


def build(target):
    app, version = TARGETS[target], selected_sdk()
    if not sdk_path(version).is_dir():
        raise ValueError(f'Install iPhoneOS{version}.sdk under {THEOS / "sdks"} first')
    folder = prepare(target)
    env = dict(os.environ, THEOS=str(THEOS))
    for key in ('MAKEFLAGS', 'MFLAGS', 'MAKEOVERRIDES', 'TARGET'):
        env.pop(key, None)
    run('gmake', 'clean', cwd=folder, env=env)
    run('gmake', '-j4', 'stage', cwd=folder, env=env)
    application = folder / '.theos/_/Applications' / f'{app}.app'
    executable = application / app
    print(output('lipo', '-info', executable))
    verify_executable(executable, target, version)
    ipa = folder / f'{app}.ipa'
    pending = ipa.with_suffix('.tmp')
    with zipfile.ZipFile(pending, 'w', zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(application.rglob('*')):
            if path.is_file():
                archive.write(path, f'Payload/{app}.app/{path.relative_to(application)}')
    with zipfile.ZipFile(pending) as archive:
        if archive.testzip() is not None:
            raise ValueError('IPA integrity check failed')
        prefix = f'Payload/{app}.app/'
        if archive.read(prefix + app) != executable.read_bytes():
            raise ValueError('IPA executable differs from verified binary')
        for path in (folder / 'Resources').rglob('*'):
            if path.is_file() and archive.read(prefix + str(path.relative_to(folder / 'Resources'))) != path.read_bytes():
                raise ValueError(f'IPA resource differs from Xcode target: {path.name}')
    pending.replace(ipa)
    print(ipa)


def deploy(target, host):
    app = TARGETS[target]
    if not re.fullmatch(r'(?:[A-Za-z0-9_.-]+@)?[A-Za-z0-9_.-]+', host) or host.startswith('-'):
        raise ValueError('DEVICE must be an SSH hostname or user@hostname')
    ipa = OUTPUT / target / f'{app}.ipa'
    ssh = ['ssh', '-o', 'StrictHostKeyChecking=yes', host]
    hardware = output(*ssh, 'uname -m')
    if hardware not in HARDWARE[target]:
        raise ValueError(f'Unexpected device for {target}: {hardware}')
    system_version = output(*ssh, 'sw_vers -productVersion')
    if not re.fullmatch(r'\d+(?:\.\d+)+', system_version):
        raise ValueError(f'Unexpected device OS version: {system_version}')
    print(f'Device: {hardware}, iOS {system_version}')
    run(*ssh, 'command -v appinst')
    build(target)
    remote = output(*ssh, 'mktemp -d /var/tmp/retrolive.XXXXXX')
    if not re.fullmatch(r'/var/tmp/retrolive\.[A-Za-z0-9]+', remote):
        raise ValueError('Unexpected remote temporary path')
    remote_ipa = remote + '/' + ipa.name
    try:
        run('scp', '-O', '-o', 'StrictHostKeyChecking=yes', ipa, f'{host}:{remote_ipa}')
        run(*ssh, shlex.join(['appinst', remote_ipa]))
        locate = (f'for base in /var/containers/Bundle/Application /var/mobile/Containers/Bundle/Application /var/mobile/Applications; do '
                  f'found=; for p in "$base"/*/{app}.app; do '
                  f'if [ -f "$p/{app}" ]; then echo "$p"; found=1; fi; done; '
                  '[ -n "$found" ] && break; done; true')
        candidates = output(*ssh, locate).splitlines()
        paths = set(candidates)
        if len(paths) != 1:
            raise ValueError(f'Could not identify installed {app} bundle: {candidates}')
        installed = paths.pop()
        if not re.fullmatch(rf'/var/(?:mobile/Applications|mobile/Containers/Bundle/Application|containers/Bundle/Application)/[A-Fa-f0-9-]+/{app}\.app', installed):
            raise ValueError(f'Unexpected installed application path: {installed}')
        with tempfile.TemporaryDirectory() as temporary:
            executable = Path(temporary) / app
            run('scp', '-O', '-o', 'StrictHostKeyChecking=yes', f'{host}:{installed}/{app}', executable)
            with zipfile.ZipFile(ipa) as archive:
                expected = archive.read(f'Payload/{app}.app/{app}')
            if executable.read_bytes() != expected:
                raise ValueError('Installed executable differs from IPA')
    finally:
        run(*ssh, shlex.join(['rm', '-f', remote_ipa]))
        run(*ssh, shlex.join(['rmdir', remote]))
    print(f'Installed executable verified on {hardware}; launch and capture verification required on the phone.')



def deploy_usb(target, udid):
    for command in ('idevice_id', 'ideviceinfo', 'ideviceinstaller'):
        if not shutil.which(command):
            raise ValueError('Install the USB tools with brew install libimobiledevice ideviceinstaller')
    if udid not in output('idevice_id', '-l').splitlines():
        raise ValueError('The specified USB device is not connected')
    hardware = output('ideviceinfo', '-u', udid, '-k', 'ProductType')
    if hardware not in HARDWARE[target]:
        raise ValueError(f'Unexpected device for {target}: {hardware}')
    print(f'Device: {hardware}, iOS {output("ideviceinfo", "-u", udid, "-k", "ProductVersion")}')
    build(target)
    app = TARGETS[target]
    ipa = OUTPUT / target / f'{app}.ipa'
    bundle_id = project_settings(target)[2]['PRODUCT_BUNDLE_IDENTIFIER']
    existing = output('ideviceinstaller', '-u', udid, 'list', '-b', bundle_id)
    action = 'upgrade' if bundle_id in existing else 'install'
    run('ideviceinstaller', '-u', udid, action, ipa)
    if bundle_id not in output('ideviceinstaller', '-u', udid, 'list', '-b', bundle_id):
        raise ValueError(f'Installed bundle ID not found: {bundle_id}')
    print(f'Installed bundle ID found on {hardware}; physical launch and capture still require verification.')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action', choices=['bootstrap', 'doctor', 'prepare', 'build', 'deploy', 'deploy-usb'])
    parser.add_argument('target', choices=TARGETS, nargs='?')
    parser.add_argument('device', nargs='?')
    args = parser.parse_args()
    if args.action in ('prepare', 'build', 'deploy', 'deploy-usb') and not args.target:
        parser.error('target required')
    if args.action in ('deploy', 'deploy-usb') and not args.device:
        parser.error('SSH host alias or USB UDID required')
    if args.action == 'bootstrap':
        bootstrap()
    elif args.action == 'doctor':
        return 0 if doctor() else 1
    else:
        folder = OUTPUT / args.target
        folder.mkdir(parents=True, exist_ok=True)
        with (folder / '.build.lock').open('a') as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            if args.action == 'prepare':
                prepare(args.target)
            elif args.action == 'build':
                build(args.target)
            elif args.action == 'deploy':
                deploy(args.target, args.device)
            else:
                deploy_usb(args.target, args.device)
    return 0


if __name__ == '__main__':
    try:
        sys.exit(main())
    except (ValueError, OSError, subprocess.CalledProcessError) as error:
        sys.exit(f'Error: {error}')
