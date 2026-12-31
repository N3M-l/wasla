"""CI only. Use CC0 files from raw.pixls.us in the simulator test bundle, never the application."""
from urllib.request import urlopen
from urllib.parse import urljoin, urlsplit, quote
from pathlib import Path
import json,re,html,hashlib
base='https://raw.pixls.us/'
out=Path('WaslaTests/Fixtures')
out.mkdir(exist_ok=True)
try:
 rows=json.load(urlopen(base+'json/getrepository.php?set=all',timeout=15))['data']
except Exception as error:
 print('RAW_INDEX',type(error).__name__)
 rows=[]
for ext,models in [('cr2',['5D Mark IV','1D X Mark II','5D Mark III']),('cr3',['EOS R6','EOS R3','EOS R5']),('dng',['Leica','Pentax','Ricoh'])]:
 for row in rows:
  data=html.unescape(' '.join(map(str,row)))
  if not re.search(r'CC.?0|publicdomain/zero',data,re.I): continue
  if not any(m.lower() in data.lower() for m in models): continue
  if not re.search(r'\.'+ext+r'\b', data,re.I) or re.search('sRAW|mRAW|dual pixel',data,re.I):continue
  urls=re.findall(r'''href=["']([^"']+)''',data,re.I)
  urls=[urljoin(base,u) for u in urls if 'getfile.php' in u and ('original' in u.lower() or '/nice/' in u)]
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


# CC0 files and checksums from sylvinus/exav, crates/exav-viewer/demo/examples/examples.json
for name,url,digest in [["canon-eos-40d-sraw.cr2","https://raw.pixls.us/getfile.php/2102/nice/Canon%20-%20EOS%2040D%20-%20sRAW2%20%28sRAW%29%20%283%3A2%29.CR2","ba644e7dd2abe74eca260e67f0206ff113bf0f62e710f8130611e964d6be5bf1"],["canon-eos-r6.cr3","https://raw.pixls.us/getfile.php/4659/nice/Canon%20-%20EOS%20R6%20-%203%3A2.CR3","74abb0a113d075ad9887a058082f40dd2a938c4813a08474d82356f11a027778"],["adobe-dng-canon-5d3.dng","https://raw.pixls.us/getfile.php/1033/nice/Adobe%20DNG%20Converter%20-%20Canon%20EOS%205D%20Mark%20III%20-%20Lossy%20JPEG%20compression%2C%20rgb%20%283%3A2%29.DNG","b22f1e36331f679abb8b13e433b9bbde3988723adf10fee7aa0dda6381016a98"]]:
 ext=name.split('.')[-1]
 dest=out/('sample.'+ext)
 if dest.exists():continue
 for src in ['https://www.exav.org/viewer/demo/examples/'+name, 'https://www.exav.org/viewer/demo/examples/raw/'+name,url]:
  try:
   with urlopen(src,timeout=14) as f: raw=f.read(10000000)
   if hashlib.sha256(raw).hexdigest()!=digest:continue
   dest.write_bytes(raw)
   print('RAW_FIXTURE',name,len(raw),digest)
   break
  except Exception as e:print(name,str(e)[:100])
 else:print('RAW_FIXTURE_UNAVAILABLE',ext)
