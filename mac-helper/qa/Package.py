import plistlib, struct
from pathlib import Path
from subprocess import run
def block(tag,data):return struct.pack('>4sI',tag.encode(),len(data)+8)+data
d=Path("build/文件隧道助手.app/Contents")
blocks=[]
for n,tags in [(16,('icp4','ic11')),(32,('icp5','ic12')),(128,('ic07','ic13')),(256,('ic08','ic14')),(512,('ic09','ic10'))]:
    for suffix,tag in zip(['','@2x'],tags):
        b=(Path('build/AppIcon.iconset')/f'icon_{n}x{n}{suffix}.png').read_bytes()
        assert b[:4]==b'\x89PNG'
        blocks.append(block(tag,b))
(d/'Resources/AppIcon.icns').write_bytes(block('icns',b''.join(blocks)))
v=dict(CFBundlePackageType='APPL',CFBundleExecutable='TunnelSetup',CFBundleIdentifier='local.tunnelsetup.clash7897',CFBundleName='文件隧道助手',CFBundleDisplayName='文件隧道助手',CFBundleShortVersionString='1.0.0',CFBundleVersion='1',CFBundleDevelopmentRegion='zh-Hans',CFBundleIconFile='AppIcon',LSMinimumSystemVersion='14.0',NSHighResolutionCapable=True,NSPrincipalClass='NSApplication',LSMultipleInstancesProhibited=True,LSApplicationCategoryType='public.app-category.utilities')
(d/'Info.plist').write_bytes(plistlib.dumps(v))
run(['/usr/bin/plutil','-lint',d/'Info.plist'],check=True)
run(['/usr/bin/codesign','--force','--sign','-','--timestamp=none',d.parent],check=True)
run(['/usr/bin/codesign','--verify','--deep','--strict','--verbose=1',d.parent],check=True)
run([d/'MacOS/TunnelSetup','--check'],check=True)
