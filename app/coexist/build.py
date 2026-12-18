#!/usr/bin/env python3
from pathlib import Path
import os, shutil, subprocess, zipfile

root = Path(__file__).resolve().parent
sdk = Path(os.environ.get('ANDROID_HOME', Path.home() / 'Library/Android/sdk'))
tools = sdk / 'build-tools' / '36.0.0'
android = sdk / 'platforms' / 'android-36' / 'android.jar'
build = root / 'build'
if build.exists():
    shutil.rmtree(build)
(build / 'classes').mkdir(parents=True)
(build / 'stubs').mkdir(parents=True)
(build / 'dex').mkdir(parents=True)

def run(*args):
    subprocess.run([str(a) for a in args], check=True, cwd=root)

run(tools / 'aapt2', 'compile', '--dir', root / 'res', '-o', build / 'res.zip')
run(tools / 'aapt2', 'link', '-I', android, '--manifest', root / 'AndroidManifest.xml',
    '-A', root / 'assets', '-o', build / 'unsigned.apk', build / 'res.zip')
stub_sources = [str(p) for p in sorted(root.glob('stubs/**/*.java'))]
run('javac', '--release', '8', '-encoding', 'UTF-8', '-d', build / 'stubs', *stub_sources)
app_sources = [str(p) for p in sorted(root.glob('src/**/*.java'))]
run('javac', '--release', '8', '-encoding', 'UTF-8', '-cp', str(android) + os.pathsep + str(build / 'stubs'), '-d', build / 'classes', *app_sources)
classes = [str(p) for p in sorted((build / 'classes').rglob('*.class'))]
run(tools / 'd8', '--lib', android, '--min-api', '33', '--output', build / 'dex', *classes)
with zipfile.ZipFile(build / 'unsigned.apk', 'a') as apk:
    apk.write(build / 'dex/classes.dex', 'classes.dex')
keystore = Path.home() / '.android/debug.keystore'
run(tools / 'apksigner', 'sign', '--ks', keystore, '--ks-pass', 'pass:android',
    '--key-pass', 'pass:android', '--ks-key-alias', 'androiddebugkey',
    '--out', build / 'AirDrop-Coexist-Hook.apk', build / 'unsigned.apk')
run(tools / 'apksigner', 'verify', build / 'AirDrop-Coexist-Hook.apk')
print('Built', build / 'AirDrop-Coexist-Hook.apk')
