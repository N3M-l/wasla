"""Inspect an unpacked Wasla.app without logging secrets."""
import json,struct,sys,plistlib,re,pathlib,hashlib
app=pathlib.Path(sys.argv[1])
p=plistlib.loads((app/'Info.plist').read_bytes())
bin=(app/p['CFBundleExecutable']).read_bytes()
assert bin[:4]==b'\xcf\xfa\xed\xfe'
offset=32
for _ in range(struct.unpack_from('<I',bin,16)[0]):
 cmd,size=struct.unpack_from('<II',bin,offset)
 if cmd==2: _,symbols,_,strsize=struct.unpack_from('<4I',bin,offset+8)
 offset+=size
pngs={x.name:x.read_bytes()[x.read_bytes().index(b'IHDR')+13] for x in app.glob('AppIcon*.png')}
seed=[v.decode() for v in [b'UITestSeed',b'wasla.seedDemo',b'SEED0001',b'editor-live-frames-ready'] if v in bin]
print('BUNDLE',p['CFBundleVersion'],len(bin),'bytes',symbols,'symbols',strsize,'string bytes','PNG color types',pngs,'test markers',seed)
print('markers', [s for s in ['Bluetooth','_http._tcp','CoreBluetooth'] if s.encode() in bin])
print('permissions',[k for k in p if 'UsageDescription' in k],p.get('NSBonjourServices'))
keys=rb'-----BEGIN (?:RSA |EC |OPENSSH )?PRIVATE KEY-----|gh[pousr]_[a-zA-Z0-9]{36}|AKIA[A-Z0-9]{16}|AIza[0-9A-Za-z_-]{35}|sk_live_[a-zA-Z0-9]{20,}'
hits=[]
for root in [app,pathlib.Path('Wasla')]:
 for f in root.rglob('*'):
  if f.is_file() and re.search(keys,f.read_bytes()): hits.append(str(f))
print('secret indicators (limited patterns)',hits)
if '--before' in sys.argv: sys.exit(0)
assert not hits and not seed and symbols<30000 and strsize<2000000
expected=re.search(r'CURRENT_PROJECT_VERSION:\s*"?(\d+)"?',pathlib.Path('project.yml').read_text()).group(1)
assert p['CFBundleIdentifier']=='com.numan.wasla' and p['CFBundleVersion']==expected,(p['CFBundleVersion'],expected)
assert 'NSCameraUsageDescription' not in p and not p.get('UIFileSharingEnabled')
assert p['NSAppTransportSecurity']=={'NSAllowsLocalNetworking':True}
assert p.get('ITSAppUsesNonExemptEncryption') is False and 'Bluetooth'.encode() not in bin
assert '_http._tcp' not in p['NSBonjourServices'] and b'_http._tcp' not in bin
assert len(p['UIAppFonts'])>=2 and all((app/f).is_file() for f in p['UIAppFonts'])
assert (app/'NAFNetDenoise.mlmodelc').is_dir()
assert pngs and all(t in (0,2) for t in pngs.values())
for lang in ('ar','en'):
 data=(app/(lang+'.lproj')/'InfoPlist.strings').read_bytes()
 assert len(data)>50
assert not (app/'embedded.mobileprovision').exists()
assert not list(app.rglob('*.p12'))
print('RELEASE AUDIT PASS')
