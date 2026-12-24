"""Backlight/DDC control shared by Quickintosh panels and shortcuts."""
import fcntl,json,os,subprocess,sys,time
from pathlib import Path
state=Path(os.environ.get('XDG_RUNTIME_DIR',f'/tmp/quickintosh-{os.getuid()}'))/'quickintosh-brightness'
state.mkdir(mode=0o700,exist_ok=True)
def run(args):
 p=subprocess.run(args,capture_output=True,text=True,timeout=10,check=True,env=dict(os.environ,LC_ALL='C'))
 return p.stdout.strip()
def backlight(root=Path('/sys/class/backlight')):
 """The panel's backlight directory, or None. A hybrid laptop can have several: Intel's own
 first, then by type. The same order as in hypr/find-device.sh and the daemons."""
 found=[]
 for entry in root.glob('*'):
  try:
   if int((entry/'max_brightness').read_text())<=0:continue
   kind=(entry/'type').read_text().strip()
  except (OSError,ValueError):continue
  order=['raw','platform','firmware']
  found.append((entry.name!='intel_backlight',order.index(kind) if kind in order else 3,entry.name,entry))
 return min(found)[3] if found else None
def read(panel):
 if panel:
  top=int((panel/'max_brightness').read_text())
  return {'available':True,'value':round(int((panel/'brightness').read_text())*100/top),'backend':'backlight'}
 fields=run(['ddcutil','getvcp','10','--brief']).split()
 if fields[:3]!=['VCP','10','C']:raise ValueError('Monitor does not expose brightness')
 return {'available':True,'value':round(int(fields[3])*100/int(fields[4])),'maximum':int(fields[4]),'backend':'ddc'}
def main():
 panel=backlight()
 if sys.argv[1:]==['device']:
  print(json.dumps({'device':panel.name,'maximum':int((panel/'max_brightness').read_text())} if panel else {}));return
 with (state/'lock').open('w') as lock:
  fcntl.flock(lock,fcntl.LOCK_EX)
  cache=state/'value.json'
  try:old=json.loads(cache.read_text())
  except (OSError,ValueError):old={}
  op=sys.argv[1] if len(sys.argv)>1 else 'get'
  cached=old.get('available') and time.time()-old.get('at',0)<4
  current=old if cached else read(panel)
  # brightnessctl only reports whole percents. Keep the exact value the key helper
  # published when it still agrees, or this poll reads as a change and pops the HUD.
  if op=='get' and old.get('backend')==current['backend'] and abs(old.get('value',-9)-current['value'])<1:current['value']=old['value']
  if op in ('set','change'):
   value=max(0,min(100,round(float(sys.argv[2])+(current['value'] if op=='change' else 0))))
   if current['backend']=='ddc':run(['ddcutil','setvcp','10',str(round(value*current.get('maximum',100)/100))])
   elif value==0:run(['brightnessctl','-c','backlight','-d',panel.name,'set','0'])
   else:run(['brightnessctl','-c','backlight','-d',panel.name,'set',str(value)+'%'])
   current['value']=value
   current.pop('automatic',None)
  if op=='get' and not cached:
   # Found by polling (idle dimming, a fade in progress, login), not by a key or slider.
   current['automatic']=True
   # The key helper does not take the lock. Keep what it published since we read the cache.
   try:latest=json.loads(cache.read_text())
   except (OSError,ValueError):latest={}
   if latest.get('available') and latest.get('at',0)>old.get('at',0):current,cached=latest,True
  if op=='get' and cached:
   # Nothing new to publish. Writing it back could undo a key press the helper, which
   # does not take the lock, published since the cache was read.
   print(json.dumps(current));return
  if not cached or op in ('set','change'):current['at']=time.time()
  # Write in-place (under flock) to preserve inode for Quickshell FileView watchChanges.
  payload=json.dumps(current)+'\n'
  with cache.open('w') as f:f.write(payload)
  print(json.dumps(current))
if __name__=='__main__':
 try:main()
 except Exception as error:
  print(json.dumps({'available':False,'error':type(error).__name__}));sys.exit(1)
