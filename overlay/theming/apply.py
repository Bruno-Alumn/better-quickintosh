"""Reuse the user's enabled Noctalia Legacy templates without starting its shell."""
from pathlib import Path
from media_palette import palette_image
import re,shutil,shlex,json,tomllib,subprocess,sys,fcntl,hashlib,time,os

HOME=Path.home();STATE=HOME/'.local/state/quickintosh/theming';STATE.mkdir(parents=True,exist_ok=True)
# Toolkit and bundled-app themes are always written. Any other app is themed only once its own
# folder exists, so a fresh home never gets ~/.steam or ~/.config/zed for apps that are not installed.
ALWAYS=('.config/gtk-3.0','.config/gtk-4.0','.config/qt5ct','.config/qt6ct','.config/kitty','.config/quickintosh','.local/state','.cache')
def app_present(target):
 try:relative=target.relative_to(HOME)
 except ValueError:return True
 parts=relative.parts
 if len(parts)<3:return True
 root=Path(*parts[:2])
 return any(str(relative).startswith(a+'/') for a in ALWAYS) or (HOME/root).is_dir()
SOURCE=Path(sys.argv[1]);image=Path(sys.argv[2]).expanduser();mode=sys.argv[3]
subprocess.run(['quickintosh-desktop-profile','mode',mode],check=True)
if not image.is_file():raise SystemExit('Wallpaper is not a readable image')
with (STATE/'apply.lock').open('w') as lock:
 fcntl.flock(lock,fcntl.LOCK_EX)
 defaults=Path(__file__).resolve().parent.parent/'quickintosh-defaults'
 try:settings=json.loads((HOME/'.config/noctalia-legacy/settings.json').read_text())
 except FileNotFoundError:settings=json.loads((defaults/'theming-settings.json').read_text())
 enabled={t['id'] for t in settings.get('templates',{}).get('activeTemplates',[]) if t.get('enabled')}
 templates={};skipped=[]
 def read(path):
  try:return tomllib.loads(path.read_text()).get('templates',{})
  except FileNotFoundError:return {}
 for name,t in read(HOME/'.cache/noctalia-legacy/theming.dynamic.toml').items():
  if name!='noctalia' and (name.split('_')[0] in enabled):templates[name]=dict(t)
 if not templates:
  bundled=json.loads((defaults/'theming.json').read_text())
  zen=next(iter((HOME/'.config/zen').glob('*/chrome')),HOME/'.cache/quickintosh/zen/chrome')
  for name,t in bundled.items():
   templates[name]={k:v.replace('@HOME@',str(HOME)).replace('@LEGACY@',str(SOURCE)).replace('@DEFAULTS@',str(defaults)).replace('@ZEN_CHROME@',str(zen)) for k,v in t.items()}
 if settings.get('templates',{}).get('enableUserTheming'):templates.update(read(HOME/'.config/noctalia-legacy/user-templates.toml'))
 if 'discord' in enabled:
  for client in ['Vencord','Equicord','equibop','vesktop','BetterDiscord','vencord','VencordCanary','VencordPTB']:
   folder=HOME/'.config'/client/'themes'
   if folder.is_dir():
    for variant,file in [('midnight','noctalia.theme.css'),('material','noctalia-material.theme.css')]:
     templates['discord_'+client+'_'+variant]={'input_path':str(SOURCE/'Assets/Templates'/('discord-'+variant+'.css')),'output_path':str(folder/file)}
 if 'code' in enabled:
  for base in ['.vscode','.vscode-oss','.cursor','.antigravity-ide']:
   for output in (HOME/base/'extensions').glob('noctalia.noctaliatheme-*/themes/NoctaliaTheme-color-theme.json'):
    templates['code_'+hashlib.sha256(str(output).encode()).hexdigest()[:8]]={'input_path':str(SOURCE/'Assets/Templates/code.json'),'output_path':str(output)}
 isolated=os.getenv('QUICKINTOSH_ISOLATED')=='1'
 if isolated:
  profile=STATE.parent/'desktop-profile'
  profile_lock=(profile/'lock').open('a')
  fcntl.flock(profile_lock,fcntl.LOCK_EX)
  active=profile/'active.json'
  if not active.is_file():raise SystemExit('Quickintosh profile already closed')
  snapshot=json.loads(active.read_text())
 valid={}
 for name,t in templates.items():
  if str(Path(t['output_path']).expanduser()) in [str(HOME/'.config/gtk-3.0/gtk.css'),str(HOME/'.config/gtk-4.0/gtk.css')]:continue
  old=Path(t['input_path']).expanduser()
  if '/Assets/Templates/' in str(old):t['input_path']=str(SOURCE/'Assets/Templates'/str(old).split('/Assets/Templates/',1)[1])
  if not Path(t['input_path']).expanduser().is_file():skipped.append(name+': missing input');continue
  target=Path(t['output_path']).expanduser()
  if isolated:
   import base64
   for app in ('hypr','kitty'):
    folder=HOME/'.config'/app
    if target.is_relative_to(folder):
     target=HOME/'.config/quickintosh'/app/target.relative_to(folder)
     if app=='kitty':t.pop('post_hook',None)
     elif 'post_hook' in t:t['post_hook']=t['post_hook'].replace('/.config/hypr/','/.config/quickintosh/hypr/')
   if (not target.is_relative_to(HOME) or target.resolve()!=target or '..' in target.parts
       or (target.exists() and not target.is_file())):
    skipped.append(name+': redirected output');continue
   t['output_path']=str(target)
   key=os.path.relpath(target,HOME/'.config')
   if key not in snapshot['files']:
    snapshot['files'][key]={'data':base64.b64encode(target.read_bytes()).decode()} if target.exists() else None
  if target.is_symlink() and str(target.resolve()).startswith('/nix/store/'):
   skipped.append(name+': immutable output');continue
  if not app_present(target):
   skipped.append(name+': app not installed');continue
  target.parent.mkdir(parents=True,exist_ok=True)
  if name.startswith('gtk'):t.pop('post_hook',None)
  if 'post_hook' in t:
   hook=t['post_hook'];start=hook.find('/nix/store/');end=hook.find('/share/noctalia-shell/',start)
   if start>=0 and end>=0:hook=hook[:start]+str(SOURCE)+hook[end+len('/share/noctalia-shell'):]
   # Legacy hooks reload Hyprland, briefly resetting high-refresh outputs to EDID defaults.
   # Render just the bundled color declarations, never execute user template output as Lua.
   if isolated and name=='hyprland-colors':
    colors=(defaults/'templates/hyprland-colors.lua.template').read_text()
    hook='hyprctl eval '+shlex.quote(' '.join(colors.split()))
   if name=='hyprland-borders':hook='true'
   t['post_hook']=hook
  valid[name]=t
 if isolated:
  import tempfile
  with tempfile.NamedTemporaryFile(dir=profile,delete=False,mode='w') as tmp:
   json.dump(snapshot,tmp)
  os.replace(tmp.name,active)
 method=settings.get('colorSchemes',{}).get('generationMethod','content')
 if method not in ['content','tonal-spot','fruit-salad','rainbow','monochrome','vibrant','faithful','dysfunctional','muted']:method='content'
 signature=hashlib.sha256(('first-frame-v1'+str(image.resolve())+str(image.stat().st_mtime_ns)+mode+method+json.dumps(valid,sort_keys=True)).encode()).hexdigest()
 statusfile=STATE/'status.json'
 try:previous=json.loads(statusfile.read_text())
 except (FileNotFoundError,ValueError):previous={}
 if previous.get('signature')==signature and previous.get('success') and all(Path(t['output_path']).expanduser().is_file() for t in valid.values()):raise SystemExit(0)
 lines=['[config]']
 for name,t in valid.items():
  lines+=['','[templates.'+json.dumps(name)+']']+[key+' = '+json.dumps(value) for key,value in t.items() if key in ['input_path','output_path','post_hook','pre_hook']]
 config=STATE/'templates.toml';config.write_text('\n'.join(lines)+'\n')
 paths=list(valid.values());backup=STATE/('backup-'+time.strftime('%Y%m%d-%H%M%S'));backup.mkdir(exist_ok=True)
 old=sorted((p for p in STATE.glob('backup-*') if re.fullmatch(r'backup-\d{8}-\d{6}',p.name) and p!=backup and p.is_dir() and not p.is_symlink()),key=lambda p:p.stat().st_mtime_ns)
 # A copy of every theme for each change of wallpaper: the first one, from before any of ours, and the newest stay.
 for p in old[1:-4]:shutil.rmtree(p,ignore_errors=True)
 for i,t in enumerate(paths):
  p=Path(t['output_path']).expanduser()
  if p.is_file():(backup/str(i)).write_bytes(p.read_bytes())
 (backup/'manifest.json').write_text(json.dumps([t['output_path'] for t in paths],indent=2))
 palette_source=palette_image(image,STATE/'video-frames')
 command=[sys.executable,str(SOURCE/'Scripts/python/src/theming/template-processor.py'),str(palette_source),'--scheme-type',method,'--config',str(config),'--default-mode',mode,'-o',str(STATE/'palette.json')]
 with (STATE/'apply.log').open('w') as log:
  result=subprocess.run(command,stdout=log,stderr=log,timeout=180)
 if isolated and result.returncode==0:
  kitty=HOME/'.config/quickintosh/kitty'
  palette=kitty/'themes/noctalia.conf'
  if palette.is_file() and any(t['output_path']==str(palette) for t in paths):
   from kitty_palette import reload_kitty
   reload_kitty(kitty)
 if isolated:profile_lock.close()
 if result.returncode==0:subprocess.run(['quickintosh-desktop-profile','mode',mode],check=True)
 status={'success':result.returncode==0,'signature':signature,'wallpaper':str(image),'mode':mode,'method':method,'templates':list(valid),'skipped':skipped,'updated':time.time()}
 statusfile.write_text(json.dumps(status,indent=2));print(json.dumps(status))
 raise SystemExit(result.returncode)
