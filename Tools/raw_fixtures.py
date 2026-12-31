"""CI only. Use CC0 files from raw.pixls.us in the simulator test bundle, never the application."""
from urllib.request import urlopen
from urllib.parse import urljoin, urlsplit, quote
from pathlib import Path
import json,re,html,hashlib
base='https://raw.pixls.us/'
out=Path('WaslaTests/Fixtures')
out.mkdir(exist_ok=True)
rows=json.load(urlopen(base+'json/getrepository.php?set=all',timeout=40))['data']
for ext,models in [('cr2',['5D Mark IV','1D X Mark II','5D Mark III']),('cr3',['EOS R6','EOS R3','EOS R5']),('dng',['Leica','Pentax','Ricoh'])]:
 for row in rows:
  data=html.unescape(' '.join(map(str,row)))
  if not re.search(r'CC.?0|publicdomain/zero',data,re.I): continue
  if not any(m.lower() in data.lower() for m in models): continue
  if not re.search(r'\.'+ext+r'\b', data,re.I) or re.search('sRAW|mRAW|dual pixel',data,re.I):continue
  urls=re.findall(r'''href=["']([^"']+)''',data,re.I)
  urls=[urljoin(base,u) for u in urls if 'getfile.php' in u and 'original' in u.lower()]
  if not urls:continue
  u=urlsplit(urls[0])
  if u.scheme!='https' or u.netloc!='raw.pixls.us' or not u.path.startswith('/getfile.php'):continue
  try:
   with urlopen(quote(u.geturl(),safe=':/?&=%+'),timeout=45) as f:
    raw=f.read(80000001)
   if not 1000000<len(raw)<=80000000:continue
   if ext=='cr3' and raw[4:8]!=b'ftyp':continue
   if ext!='cr3' and raw[:2] not in [b'II',b'MM']:continue
   digest=hashlib.sha256(raw).hexdigest()
   available=re.findall(r'\b[0-9a-fA-F]{64}\b',data)
   if available and digest not in [x.lower() for x in available]:continue
   (out/('sample.'+ext)).write_bytes(raw)
   print('RAW_FIXTURE',ext,u.path[:110],len(raw),digest)
   break
  except Exception as e:print(type(e).__name__)
 else:print('RAW_FIXTURE_UNAVAILABLE',ext)
