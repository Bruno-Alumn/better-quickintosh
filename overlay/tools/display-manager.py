"""Per-rice Hyprland display transactions with an independent rollback watchdog."""
import contextlib,fcntl,json,math,os,re,subprocess,sys,time,uuid
from pathlib import Path
ROOT=Path(os.environ.get('XDG_CONFIG_HOME',str(Path.home()/'.config')))/'quickintosh/displays'
def atomic(path,data):
 path.parent.mkdir(parents=True,exist_ok=True);tmp=path.with_suffix('.tmp');tmp.write_text(json.dumps(data));tmp.replace(path)
@contextlib.contextmanager
def locked():
 ROOT.mkdir(parents=True,exist_ok=True)
 with (ROOT/'lock').open('a') as f:
  fcntl.flock(f,fcntl.LOCK_EX);yield

def read(path,default=None):
 try:return json.loads(path.read_text())
 except (OSError,ValueError):return default

def ctl(*args):
 p=subprocess.run(['hyprctl',*args],capture_output=True,text=True,timeout=15)
 if p.returncode or p.stdout.strip().lower().startswith('error'):raise ValueError(p.stderr.strip() or p.stdout.strip() or 'Hyprland rejected the configuration')
 return p.stdout

def monitors():
 found=json.loads(ctl('monitors','all','-j'))
 # Hyprland gives the number of the mirrored display; everything here goes by names.
 names={str(m.get('id')):m['name'] for m in found}
 for m in found:
  if m.get('mirrorOf') not in ('none',None,''):m['mirrorOf']=names.get(str(m['mirrorOf']),m['mirrorOf'])
 return found
def spec(m):
 return dict(output=m['name'],mode=f"{m['width']}x{m['height']}@{m.get('refreshRate',60):.3f}" if m.get('width') else 'preferred',position=f"{m.get('x',0)}x{m.get('y',0)}",scale=m.get('scale',1),transform=m.get('transform',0),disabled=m.get('disabled',False),mirror=m.get('mirrorOf','') if m.get('mirrorOf') not in ('none',None) else '',vrr=int(bool(m.get('vrr',False))),bitdepth=10 if '2101010' in m.get('currentFormat','') else 8,cm=m.get('colorManagementPreset','auto'))

def mode_values(mode):
 match=re.fullmatch(r'([1-9]\d{1,4})x([1-9]\d{1,4})@([1-9]\d*(?:\.\d+)?)(?:Hz)?',str(mode))
 if not match or len(str(mode))>36:return None
 return int(match[1]),int(match[2]),float(match[3])

def same_mode(a,b):
 first,other=mode_values(a),mode_values(b)
 return bool(first and other and first[:2]==other[:2] and abs(first[2]-other[2])<.01)

def modes_for(output):
 return list(dict.fromkeys(mode.removesuffix('Hz') for mode in output.get('availableModes',[])
                           if isinstance(mode,str) and mode_values(mode)))

def output_for(current,name):
 output=next((m for m in current if m['name']==name),None)
 if not output or output.get('disabled') or spec(output)['mirror'] or not output.get('width'):
  raise ValueError('Display is unavailable')
 return output

def mode_preview(request,current):
 # A console transaction is deliberately restricted to a single advertised
 # mode. Ignore all layout parameters from the client.
 output=output_for(current,request.get('output'))
 before=spec(output)['mode']
 wanted=request.get('mode')
 if not same_mode(before,request.get('current')) or wanted not in modes_for(output) or same_mode(before,wanted):
  raise ValueError('Display mode is unavailable or has changed')
 return validate([dict(spec(m),mode=wanted) if m is output else spec(m) for m in current],current)

def changed_outputs(pending,which):
 return [s for s in pending[which] if not pending.get('output') or s['output']==pending['output']]

def validate(specs,connected):
 names={m['name'] for m in connected}
 if len(specs)!=len(names) or {s.get('output') for s in specs}!=names:raise ValueError('Displays changed. Refresh and try again.')
 by={s['output']:s for s in specs}
 if not any(not s.get('disabled') and not s.get('mirror') for s in specs):raise ValueError('Keep at least one independent display enabled.')
 for s in specs:
  if not re.fullmatch(r'(preferred|highres|highrr|\d+x\d+(@\d+(\.\d+)?)?)',str(s.get('mode',''))):raise ValueError('Invalid display mode')
  if not re.fullmatch(r'(auto|-?\d+x-?\d+)',str(s.get('position',''))):raise ValueError('Invalid display position')
  scale=s.get('scale',1)
  if not isinstance(scale,(int,float)) or not math.isfinite(scale) or not .5<=scale<=4:raise ValueError('Scale must be between 0.5 and 4')
  if s.get('transform',0) not in range(8):raise ValueError('Invalid orientation')
  target=s.get('mirror','')
  if target and (target not in by or target==s['output'] or by[target].get('disabled') or by[target].get('mirror')):raise ValueError('Choose an enabled extended display to mirror')
  if s.get('bitdepth',8) not in (8,10):raise ValueError('Invalid color depth')
  if s.get('cm','auto') not in ('auto','srgb','dcip3','dp3','adobe','wide','edid','hdr','hdredid'):raise ValueError('Invalid color profile')
 return specs

def lua(s):
 q=lambda x:json.dumps(str(x),ensure_ascii=True)
 if s.get('disabled'):return 'hl.monitor({output='+q(s['output'])+',disabled=true})'
 fields=['output='+q(s['output']),'mode='+q(s['mode']),'position='+q(s['position']),'scale='+str(float(s['scale'])),'transform='+str(int(s.get('transform',0))),'vrr='+str(int(bool(s.get('vrr',0)))),'bitdepth='+str(s.get('bitdepth',8)),'cm='+q(s.get('cm','auto')),'mirror='+q(s.get('mirror',''))]
 return 'hl.monitor({'+','.join(fields)+'})'
def built_in(name):return name.startswith(('eDP','LVDS','DSI'))
def lid_closed(folder=Path('/proc/acpi/button/lid')):
 try:return any('closed' in state.read_text() for state in folder.glob('*/state'))
 except OSError:return False

def lasting(pending,stored):
 """The arrangement to keep. A panel that is off only because the lid is closed must not stay off when
 the lid opens or the other display goes: it is kept as it was before, or beside the others."""
 before={s['output']:s for s in pending['before']};stored={s['output']:s for s in stored};kept=[]
 for s in pending['after']:
  if built_in(s['output']) and s.get('disabled') and before[s['output']].get('disabled') and lid_closed():
   scale=s.get('scale',1)
   s=stored.get(s['output']) or dict(s,disabled=False,mirror='',mode='preferred',position='auto',scale=scale if .5<=scale<=4 else 1)
   if not s.get('disabled') and any(o.get('position')!=stored.get(o['output'],{}).get('position') for o in pending['after'] if not o.get('disabled')):
    s=dict(s,position='auto') # where it was, another display may be now
  kept.append(s)
 return kept

def covered(name,actual):
 """Does another display show the same part of the desktop? "auto" is no place where Hyprland may leave it then."""
 def area(s):
  mode=mode_values(s['mode'])
  if not mode or s['disabled'] or s['mirror']:return None
  w,h=mode[:2] if s['transform']%2==0 else mode[1::-1]
  x,y=map(int,s['position'].split('x'));return x,y,x+w/s['scale'],y+h/s['scale']
 one=area(actual[name])
 others=[area(s) for output,s in actual.items() if output!=name]
 return bool(one) and any(o and one[0]<o[2]-1 and o[0]<one[2]-1 and one[1]<o[3]-1 and o[1]<one[3]-1 for o in others)

def wanted(saved,current):
 """What of a saved arrangement holds now, or nothing if it is one of other displays."""
 names={m['name']:m for m in current}
 if any(not built_in(name) for name in set(names)-{s['output'] for s in saved}) or any(s['output'] not in names for s in saved):return []
 others=any(not m.get('disabled') for name,m in names.items() if not built_in(name))
 shut=others and lid_closed()
 if not shut:return saved
 # The panel is switched off, and on again with the lid, by hypr/macos-displays.lua alone, which must know that it did.
 rest=[dict(s,mirror='') if built_in(s.get('mirror') or '') else s for s in saved if not built_in(s['output'])]
 return rest if any(not s.get('disabled') and not s.get('mirror') for s in rest) else []

def effective_scale(width,height,scale):
 """The scale Hyprland uses for this one: the nearest that gives whole pixels. As in services/DisplayLayout.js."""
 valid=lambda value:value>0 and all(abs(side/value-round(side/value))<1e-6 for side in (width,height))
 if valid(scale):return scale
 base=round(scale*120)
 return next((n/120 for i in range(90) for n in (base+i,base-i) if valid(n/120)),scale)

def already_active(saved,current):
 # Compare numeric rates so 240.00 and 240.000 do not trigger another modeset.
 actual={m['name']:spec(m) for m in current}
 for desired in saved:
  active=actual[desired['output']]
  if desired.get('disabled'):
   if not active['disabled']:return False
   continue
  if desired['mode']=='preferred' and not active['disabled']:desired=dict(desired,mode=active['mode'])
  resolution,_,rate=desired['mode'].partition('@')
  live,_,hz=active['mode'].partition('@')
  if resolution!=live or not rate or not hz or abs(float(rate)-float(hz))>=0.01:return False
  if desired.get('position')=='auto' and covered(desired['output'],actual):return False
  # Hyprland tells the scale it uses, with two decimals.
  if 'scale' in desired and abs(effective_scale(*map(int,live.split('x')),desired['scale'])-active['scale'])>=0.006:return False
  if any(active.get(k)!=v for k,v in desired.items() if k not in ('mode','scale') and v!='auto'):return False
 return True

def apply(specs):
 # Enable independent screens before mirrors; disable outputs last.
 # One evaluation means one layout pass: applied separately, displays cover
 # each other until the last one has moved.
 ordered=sorted(specs,key=lambda s:(bool(s.get('disabled')),bool(s.get('mirror'))))
 ctl('eval','\n'.join(lua(s) for s in ordered))
def revert_pending(token=None):
 with locked():
  pending=read(ROOT/'pending.json')
  if not pending or (token and pending['token']!=token):return
  current={m['name'] for m in monitors()}
  safe=[s for s in changed_outputs(pending,'before') if s['output'] in current]
  if safe:apply(safe)
  (ROOT/'pending.json').unlink(missing_ok=True)
def watchdog(token,delay=30):
 time.sleep(delay)
 try:revert_pending(token)
 except Exception as e:(ROOT/'rollback-error.log').write_text(str(e))
def command(request):
 action=request.get('action','refresh')
 if action=='refresh':return {'monitors':monitors(),'pending':read(ROOT/'pending.json'),'saved':read(ROOT/'saved.json',{}),'profiles':read(ROOT/'profiles.json',{})}
 if action=='modes':
  output=output_for(monitors(),request.get('output'))
  return dict(output=output['name'],mode=spec(output)['mode'],choices=modes_for(output),
              blocked=bool(read(ROOT/'pending.json')))
 if action in ('preview','preview-mode'):
  with locked():
   if read(ROOT/'pending.json'):raise ValueError('Confirm or revert the pending display change first')
   current=monitors()
   console=action=='preview-mode'
   delay=15 if console else 30
   after=mode_preview(request,current) if console else validate(request['specs'],current)
   token=uuid.uuid4().hex
   pending={'token':token,'before':[spec(m) for m in current],'after':after,'deadline':time.time()+delay}
   if console:pending['output']=request['output']
   atomic(ROOT/'pending.json',pending)
   try:
    subprocess.Popen([sys.executable,__file__,'--watchdog',token,str(delay)],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,start_new_session=True)
   except OSError:
    (ROOT/'pending.json').unlink(missing_ok=True)
    raise
   try:
    apply(changed_outputs(pending,'after'))
    live=monitors()
   except Exception:
    apply(changed_outputs(pending,'before'));(ROOT/'pending.json').unlink(missing_ok=True);raise
   return {'pending':pending,'monitors':live}
 if action=='confirm':
  with locked():
   p=read(ROOT/'pending.json')
   if not p or p['token']!=request.get('token') or p['deadline']<=time.time():raise ValueError('The display preview has expired')
   if p.get('output'):
    live=monitors()
    observed=spec(output_for(live,p['output']))
    if not same_mode(observed['mode'],changed_outputs(p,'after')[0]['mode']):
     raise ValueError('The selected display mode is not active')
    # Keep unrelated stored display options intact. On a changed topology
    # never discard another layout by confirming this temporary preview.
    validate(p['after'],live)
    saved=read(ROOT/'saved.json',{})
    existing=saved.get('specs',[]) if isinstance(saved,dict) else []
    if existing:
     known={s['output'] for s in existing}
     existing=existing+[spec(m) for m in live if built_in(m['name']) and m['name'] not in known]
     validate(existing,live)
     if not any(s['output']==p['output'] and not s.get('disabled') and not s.get('mirror') for s in existing):
      raise ValueError('The saved display layout has changed')
     p['after']=[dict(s,mode=observed['mode']) if s['output']==p['output'] else s for s in existing]
    if p['deadline']<=time.time():raise ValueError('The display preview has expired')
   atomic(ROOT/'saved.json',{'specs':lasting(p,read(ROOT/'saved.json',{}).get('specs',[]))});(ROOT/'pending.json').unlink(missing_ok=True)
  return command({'action':'refresh'})
 if action=='revert':revert_pending(request.get('token'));return command({'action':'refresh'})
 if action=='restore':
  pending=read(ROOT/'pending.json')
  if pending:
   if pending['deadline']<=time.time():revert_pending(pending['token'])
   return command({'action':'refresh'})
  saved=read(ROOT/'saved.json',{}).get('specs',[]);current=monitors()
  saved=wanted(saved,current)
  if saved:
   validate(saved,[m for m in current if m['name'] in {s['output'] for s in saved}])
   if not already_active(saved,current):apply(saved)
  return command({'action':'refresh'})
 if action in ('save-profile','delete-profile'):
  name=str(request.get('name','')).strip()[:64]
  if not name:raise ValueError('Enter a profile name')
  with locked():
   profiles=read(ROOT/'profiles.json',{})
   if action=='save-profile':profiles[name]=validate(request['specs'],monitors())
   else:profiles.pop(name,None)
   atomic(ROOT/'profiles.json',profiles)
  return {'profiles':profiles}
 raise ValueError('Unknown display action')
if __name__=='__main__':
 if len(sys.argv)>1 and sys.argv[1]=='--watchdog':watchdog(sys.argv[2],15 if sys.argv[3:]==['15'] else 30)
 else:
  print(json.dumps({"ready":True}),flush=True)
  for line in sys.stdin:
   try:print(json.dumps({'ok':True,**command(json.loads(line))}),flush=True)
   except Exception as e:print(json.dumps({'ok':False,'error':str(e)}),flush=True)
