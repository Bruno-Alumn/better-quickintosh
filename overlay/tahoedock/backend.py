"""Local Dock file services: recent documents, folder stacks and reversible trash."""
import os,re,sys,json,time,signal,ctypes,subprocess,urllib.parse,xml.etree.ElementTree as ET
import threading,hashlib,struct,shutil,concurrent.futures,stat as statmod
from datetime import datetime
from PIL import Image,ImageOps
from pathlib import Path
from window_identity import Catalog,WindowIdentities
from window_navigation import focus_client, dispatch
from window_query import WindowFeed
import trash_places
HOME=Path.home();STATE=HOME/'.local/state/quickintosh/dock';STATE.mkdir(parents=True,exist_ok=True)

_output_lock=threading.Lock()
_recent_lock=threading.RLock()
_pool=concurrent.futures.ThreadPoolExecutor(max_workers=2)
_pending=set()
_pending_lock=threading.Lock()
_failed={}
_deferred=False
MAX_PENDING=128
_recent_file=STATE/'recent-files.json'

def file_name(quoted):return os.fsdecode(urllib.parse.unquote_to_bytes(quoted)) # a name need not be UTF-8
def emit(kind,**data):
 with _output_lock:print(json.dumps(dict(type=kind,**data)),flush=True)
def journal():
 try:data=json.loads(_recent_file.read_text())
 except (OSError,ValueError):return {}
 return {k:v for k,v in data.items() if isinstance(v,(int,float))} if isinstance(data,dict) else {}
def recent_policy():
 try:data=json.loads((STATE/'recent-removed.json').read_text())
 except (OSError,ValueError):data=None
 if not isinstance(data,dict):data={}
 number=lambda v:v if isinstance(v,(int,float)) else 0;paths=data.get('paths')
 return {'clearBefore':number(data.get('clearBefore')),'paths':{k:number(v) for k,v in paths.items()} if isinstance(paths,dict) else {}}
def remove_recent(paths,clear=False):
 with _recent_lock:
  policy=recent_policy();now=time.time()
  if clear:policy={'clearBefore':now,'paths':{}}
  else:
   for path in paths:policy.setdefault('paths',{})[str(Path(path).expanduser())]=now
  target=STATE/'recent-removed.json';temp=target.with_suffix('.tmp');temp.write_text(json.dumps(policy));temp.replace(target)
def rename_recent(changes):
 with _recent_lock:
  data=journal();policy=recent_policy()
  for change in changes:
   old,new=change['old'],change['new']
   data[new]=data.pop(old,time.time())
   if old in policy.get('paths',{}):policy['paths'][new]=policy['paths'].pop(old)
  target=_recent_file;temp=target.with_suffix('.tmp');temp.write_text(json.dumps(data));temp.replace(target)
  target=STATE/'recent-removed.json';temp=target.with_suffix('.tmp');temp.write_text(json.dumps(policy));temp.replace(target)
def record_recent(path):
 path=Path(path).expanduser()
 if not path.exists() or path.name.startswith('.'):return
 with _recent_lock:
  data=journal();data[str(path)]=time.time();data=dict(sorted(data.items(),key=lambda x:x[1],reverse=True)[:400])
  tmp=_recent_file.with_suffix('.tmp');tmp.write_text(json.dumps(data));tmp.replace(_recent_file)
def thumbnail_path(path,info=None):
 stat=info if info is not None else path.stat();key=hashlib.sha256(os.fsencode(str(path)+str(stat.st_mtime_ns)+str(stat.st_size))).hexdigest()
 out=HOME/'.cache/quickintosh/dock-thumbnails';out.mkdir(parents=True,exist_ok=True)
 return out/(key+'.png')
def make_thumbnail(path,name_hint=None):
 global _deferred
 success=False
 part=None
 try:
  target=thumbnail_path(path)
  if target.exists() and target.stat().st_size>0:success=True;return
  if path.stat().st_size>80_000_000:return
  ext=Path(name_hint or path.name).suffix.lower()
  tid=threading.get_ident()
  if ext in ['.png','.jpg','.jpeg','.webp','.avif','.gif','.bmp','.tiff']:
   part=target.with_name(f'{target.name}.{tid}.part')
   with Image.open(path) as image:
    image.draft('RGB',(256,256));image=ImageOps.exif_transpose(image);image.thumbnail((256,256));image.convert('RGBA').save(part,format='PNG')
  elif ext in ['.mp4','.webm','.mkv','.mov','.avi'] and shutil.which('ffmpeg'):
   part=target.with_name(f'{target.name}.{tid}.part')
   subprocess.run(['ffmpeg','-nostdin','-loglevel','error','-y','-ss','0','-i',str(path),'-frames:v','1','-vf',r'scale=256:256:force_original_aspect_ratio=decrease','-f','image2','-vcodec','png',str(part)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=True,timeout=10)
  elif ext=='.pdf' and shutil.which('pdftoppm'):
   prefix=target.with_name(f'{target.stem}.{tid}.part');part=Path(str(prefix)+'.png')
   subprocess.run(['pdftoppm','-f','1','-singlefile','-scale-to','256','-png',str(path),str(prefix)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=True,timeout=10)
  if part is not None and part.is_file() and part.stat().st_size>0:
   os.replace(part,target);part=None;success=True;emit('thumbnail',path=str(path),thumbnail=target.as_uri())
 except (OSError,ValueError,subprocess.SubprocessError,Image.DecompressionBombError):pass
 finally:
  if part is not None:
   try:part.unlink(missing_ok=True)
   except OSError:pass
  with _pending_lock:
   _pending.discard(str(path))
   if not success:
    try:
     _failed[str(path)]=(str(thumbnail_path(path)),time.monotonic())
     while len(_failed)>512:_failed.pop(next(iter(_failed)))
    except OSError:pass
   retry=_deferred and len(_pending)<MAX_PENDING//2
   if retry:_deferred=False
  if retry:emit('thumbnailRetry')
def fileitem(path,info=None,generate=True,name_hint=None):
 global _deferred
 extension=Path(name_hint or path.name).suffix.lower()
 info=info if info is not None else path.stat();directory=statmod.S_ISDIR(info.st_mode)
 target=thumbnail_path(path,info) if not directory else None;exists=target is not None and target.is_file() and target.stat().st_size>0
 if generate and target is not None and not exists and info.st_size<=80_000_000 and extension in ['.png','.jpg','.jpeg','.webp','.avif','.gif','.bmp','.tiff','.pdf','.mp4','.webm','.mkv','.mov','.avi']:
  key=str(path);failed=_failed.get(key)
  with _pending_lock:
   if key not in _pending and not (failed and failed[0]==str(target) and time.monotonic()-failed[1]<300):
    if len(_pending)<MAX_PENDING:_pending.add(key);_pool.submit(make_thumbnail,path,name_hint)
    else:_deferred=True
 return dict(path=str(path),name=path.name,directory=directory,modified=info.st_mtime,added=info.st_ctime,created=getattr(info,'st_birthtime',info.st_ctime),size=info.st_size,thumbnail=target.as_uri() if exists else '',image=extension in ['.png','.jpg','.jpeg','.webp','.avif'])

def user_folder(key,name):
 """The person's folder: "Descargas" for DOWNLOAD on a system that was set up in Spanish."""
 xdg=os.environ.get('XDG_CONFIG_HOME','')
 config=(Path(xdg) if xdg.startswith('/') else HOME/'.config')/'user-dirs.dirs'
 try:matches=re.findall(r'^\s*XDG_'+key+r'_DIR="((?:\\.|[^"\\\n])*)"',config.read_text(errors='surrogateescape'),re.M)
 except OSError:matches=[]
 for raw in reversed(matches):
  val=re.sub(r'\\(["\\$])',r'\1',raw)
  if val.startswith('$HOME/'):rel=val[6:]
  elif val.startswith('/'):rel=val
  else:continue
  p=(HOME/rel) if not rel.startswith('/') else Path(rel)
  if p!=Path('/') and p!=HOME:return p
 return HOME/name
def capture_directory():
 try:return Path(json.loads((HOME/'.config/quickintosh/shell-config.json').read_text()).get('capture',{}).get('directory','~/Desktop')).expanduser()
 except (OSError,ValueError):return HOME/'Desktop'
def recent(limit=100):
 """The newest files, and how many there are in all."""
 times={}
 try:
  for entry in ET.parse(HOME/'.local/share/recently-used.xbel').getroot().findall('bookmark'):
   url=urllib.parse.urlparse(entry.get('href',''))
   if url.scheme!='file' or url.netloc not in ('','localhost'):continue
   path=file_name(url.path)
   try:stamp=datetime.fromisoformat(entry.get('visited',entry.get('modified','')).replace('Z','+00:00')).timestamp()
   except ValueError:stamp=0
   times[path]=max(times.get(path,0),stamp)
 except (OSError,ET.ParseError):pass
 with _recent_lock:
  for path,stamp in journal().items():times[path]=max(times.get(path,0),stamp)
 for folder in {capture_directory(),HOME/'Pictures/Screenshots'}:
  if folder.is_dir():
   for path in sorted(folder.glob('Screenshot*'),key=lambda p:p.stat().st_mtime if p.exists() else 0,reverse=True)[:100]:
    if path.is_file():times[str(path)]=max(times.get(str(path),0),path.stat().st_mtime)
 policy=recent_policy();items=[];more=0
 for path,stamp in sorted(times.items(),key=lambda x:x[1],reverse=True):
  if stamp<=max(policy.get('clearBefore',0),policy.get('paths',{}).get(path,0)):continue
  if len(items)>=limit:more+=os.path.exists(path);continue
  try:items.append(fileitem(Path(path)))
  except OSError:continue
 return items,len(items)+more

class Watcher:
 def __init__(self):
  self.libc=ctypes.CDLL(None,use_errno=True);self.fd=self.libc.inotify_init1(os.O_CLOEXEC);self.paths={};self.explicit=set();self.stop=False;self.drives=set()
  if self.fd>=0:threading.Thread(target=self.watch,daemon=True).start()
 def add(self,folder,recent_only=False):
  path=Path(folder).expanduser()
  if not recent_only:self.explicit.add(str(path))
  if not path.is_dir():return False
  # The same number for a folder that is watched already, also under another name (~/Downloads linked to a drive).
  wd=self.libc.inotify_add_watch(self.fd,os.fsencode(path),0x8|0x80|0x100|0x200|0x40)
  if wd<0 or str(path) in self.paths.get(wd,()):return False
  # Another folder is there now: the drive was pulled out while something still had it open.
  for old,names in list(self.paths.items()):
   if str(path) in names:self.paths[old]=names-{str(path)}
  self.paths[wd]=self.paths.get(wd,frozenset())|{str(path)}
  return True
 def again(self):
  # Folders that were away (an unplugged drive, a folder made anew) are watched again.
  return [folder for folder in list(self.explicit) if self.add(folder)]
 def watch(self):
  while not self.stop:
   try:data=os.read(self.fd,65536)
   except OSError:return
   offset=0;changed=set()
   while offset+16<=len(data):
    wd,mask,cookie,length=struct.unpack_from('iIII',data,offset);name=os.fsdecode(data[offset+16:offset+16+length].split(bytes([0]),1)[0]);offset+=16+length
    if mask & 0x4000:changed.update(*self.paths.values());_drives.wake();continue # the queue overflowed
    folders=self.paths.pop(wd,()) if mask & 0x8000 else self.paths.get(wd,())
    for folder in folders:self.event(folder,name,mask,changed)
   for folder in changed:
    emit('changed',folder=folder)
    if folder==str(HOME/'.local/share') and self.watch_trash() or folder==str(trash_root()/'files'):emit('trash',count=trashcount())
   # A download or an emptied Trash comes in many small events: take the rest together.
   time.sleep(.05)
 def event(self,folder,name,mask,changed):
  if folder in self.drives: # the Trash of another drive, or the top of one that may get a Trash
   if name.startswith('.Trash') or Path(folder).name in ('files','info','.Trash'):_drives.wake()
   if folder not in self.explicit:return
  if mask & 0x8000:changed.add(folder);return # the folder or its drive is gone
  if name.startswith('.'):return
  if Path(folder)==HOME/'.local/share' and folder not in self.explicit and name not in ('recently-used.xbel','Trash'):return
  path=Path(folder)/name
  if mask & (0x8|0x80) and Path(folder)!=HOME/'.local/share' and trash_root() not in Path(folder).parents and path.is_file() and not name.endswith('.xbel'):
   try:record_recent(path)
   except OSError:pass # a full disk must not end the watch
  changed.add(folder)
 def watch_drives(self,tops,trash):
  folders=[str(top) for top in tops]+[str(Path(top)/'.Trash') for top in tops]+[str(folder/part) for folder in trash for part in ('files','info')]
  self.drives=set(folders)
  for folder in folders:self.add(folder,recent_only=True)
 def watch_trash(self):
  # The folder does not exist before the first file is thrown away.
  return any([self.add(trash_root()/'files'),self.add(trash_root()/'info')])

BY_NAME=lambda item:item['name'].casefold()
BY_KIND=lambda item:(not item['directory'],Path(item['name']).suffix.casefold(),BY_NAME(item))
def listfiles(folder,sort,limit=100):return listed(folder,sort,limit)[0]
def listed(folder,sort,limit=100):
 """The first items, and how many there are in all."""
 if folder=='recent':
  # As they come, the one used last is first: that is their date.
  items,total=recent(limit);key={'name':BY_NAME,'kind':BY_KIND,**{k:lambda i,k=k:-i[k] for k in ('added','created','size')}}.get(sort)
  return (sorted(items,key=key) if key else items),total
 if folder=='trash':items=trashfiles(sort,limit);return items,max(len(items),trashcount())
 p=Path(folder).expanduser()
 if not p.is_dir():raise ValueError('Folder is unavailable')
 items=[]
 for f in p.iterdir():
  if f.name.startswith('.'):continue
  try:
   stat=f.stat();items.append((f,stat))
  except OSError:pass
 key={'name':lambda x:x[0].name.casefold(),'kind':lambda x:(not x[0].is_dir(),x[0].suffix.casefold(),x[0].name.casefold()),'modified':lambda x:x[1].st_mtime,'size':lambda x:x[1].st_size,'added':lambda x:x[1].st_ctime,'created':lambda x:getattr(x[1],'st_birthtime',x[1].st_ctime)}.get(sort,lambda x:x[1].st_mtime)
 return [fileitem(f,info) for f,info in sorted(items,key=key,reverse=sort in ['modified','size','added','created'])[:limit]],len(items)
def trash_root():
 return Path(os.environ.get('XDG_DATA_HOME',str(HOME/'.local/share')))/'Trash'
def trashfiles(sort='modified',limit=100):
 items=[];paths=[]
 for top,root in [(None,trash_root())]+_drives.places:
  try:paths+=[(top,root,path) for path in (root/'files').iterdir()]
  except OSError:continue # nothing thrown away yet, or a drive that has gone
 for top,root,path in paths:
  try:
   info=path.stat() if path.exists() else path.lstat() # a link to what is gone
   item=fileitem(path,info,generate=False);original,meta=trash_places.original(root,path.name,top);original=original or str(path)
   item['name']=Path(original).name;item['original']=original;item['trash']=True;item['trashUri']=trash_places.address(path,top is None)
   try:item['added']=datetime.fromisoformat(meta.get('Trash Info','DeletionDate',fallback='')).timestamp()
   except ValueError:pass
   items.append(item)
  except OSError:continue
 key={'name':BY_NAME,'kind':BY_KIND,'size':lambda i:i['size'],'added':lambda i:i['added']}.get(sort,lambda i:i['modified'])
 selected=sorted(items,key=key,reverse=sort in ['modified','size','added','created'])[:limit]
 for item in selected:
  try:
   preview=fileitem(Path(item['path']),name_hint=item['name']);item['thumbnail']=preview['thumbnail'];item['image']=preview['image']
  except OSError:pass
 return selected
def trashed_from(uri,known=None):
 """Where the item with this trash:/// address was. `known` keeps the list for the next one."""
 known={} if known is None else known
 name=lambda address:file_name(urllib.parse.urlsplit(str(address)).path) # quoted in more than one way
 if not known:
  for top,root in [(None,trash_root())]+_drives.places:
   try:known.update({name(trash_places.address(path,top is None)):(root,path.name,top) for path in (root/'files').iterdir()})
   except OSError:continue
 if name(uri) not in known:raise ValueError('Invalid Trash location')
 original,_=trash_places.original(*known[name(uri)])
 if not original:raise ValueError('Missing Trash metadata')
 return original
def trashcount():
 return trash_places.count(trash_root())+_drives.total
_drives=trash_places.Drives(lambda:emit('trash',count=trashcount()))

def focus_window(address,candidates=()):
 if isinstance(address,str) and address.startswith('shell-minimized:'):
  from window_state import restore_hidden
  address=restore_hidden(address)
 if isinstance(address,str) and address.startswith('finder-minimized:'):
  from finder_windows import restore_hidden
  address=restore_hidden(address)
 if not isinstance(address,str) or not address.startswith('0x') or any(c not in '0123456789abcdefABCDEF' for c in address[2:]):raise ValueError('Invalid window address')
 clients=json.loads(subprocess.check_output(['hyprctl','clients','-j'],text=True,timeout=3));client=next((c for c in clients if c.get('address','').lower()==address.lower()),None)
 # The Dock list can be older than the last click. Choose by current use.
 recent=[c for c in clients if c.get('address') in candidates]
 if recent:client=min(recent,key=lambda c:c.get('focusHistoryID',999999));address=client['address']
 if not client:raise ValueError('The window has closed')
 from finder_windows import restore_window
 if restore_window(client):
  clients=json.loads(subprocess.check_output(['hyprctl','clients','-j'],text=True,timeout=3));client=next((c for c in clients if c.get('address','').lower()==address.lower()),None)
  if not client:raise ValueError('The window has closed')
 focus_client(client,clients)
 # Focusing alone leaves a floating window behind the ones above it.
 dispatch('hl.dsp.window.alter_zorder({mode="top",window='+json.dumps('address:'+address)+'})')
 emit('focused',address=address,workspace=client.get('workspace',{}).get('id',0))

def main():
 signal.signal(signal.SIGTERM,lambda *_:sys.exit(0));ctypes.CDLL(None).prctl(1,signal.SIGTERM,0,0,0)
 if os.getppid()==1:return
 watcher=Watcher()
 for folder in [user_folder('DOWNLOAD','Downloads'),user_folder('DESKTOP','Desktop'),capture_directory(),HOME/'.local/share',trash_root()/'files',trash_root()/'info']:watcher.add(folder,recent_only=folder==HOME/'.local/share')
 history=STATE/'recent-apps.json'
 try:apps=json.loads(history.read_text())
 except (OSError,ValueError):apps=[]
 catalog=Catalog();identities=WindowIdentities();windows=WindowFeed(emit);clean=catalog.sanitize(apps)
 if clean!=apps:
  tmp=history.with_suffix('.tmp');tmp.write_text(json.dumps(clean));tmp.replace(history)
 apps=clean
 emit('ready',apps=apps,trash=trashcount())
 _drives.watch=watcher.watch_drives;_drives.start()
 for line in sys.stdin:
  try:
   r=json.loads(line);action=r.get('action')
   if action=='windows':windows.refresh(r.get('full',False))
   elif action=='list':
    if r['folder']!='recent':watcher.add(r['folder'])
    items,total=listed(r['folder'],r.get('sort','modified'));emit('files',folder=r['folder'],items=items,total=total)
   elif action=='previews':
    for folder in r['folders']:
     if folder!='recent':watcher.add(folder)
     try:emit('preview',folder=folder,items=listfiles(folder,r.get('sort','modified'),limit=3))
     except (OSError,ValueError):emit('preview',folder=folder,items=[])
   elif action=='recentDrop':
    known={}
    for value in r['urls']:
     parsed=urllib.parse.urlsplit(str(value))
     if parsed.scheme=='trash':
      path=Path(trashed_from(value,known))
      subprocess.run(['gio','trash','--restore','--',value],check=True,timeout=20)
     elif parsed.scheme=='file' and parsed.netloc in ('','localhost'):path=Path(file_name(parsed.path))
     else:continue
     record_recent(path)
    _drives.wake();emit('changed',folder='recent');emit('trash',count=trashcount())
   elif action=='removeRecentFiles':
    remove_recent(r.get('paths',[]),r.get('clear',False));emit('changed',folder='recent')
   elif action=='renameRecentFiles':
    rename_recent(r.get('changes',[]));emit('changed',folder='recent')
   elif action=='recent':
    record_recent(r['path']);emit('changed',folder='recent')
   elif action=='forget':
    apps=[app for app in apps if app['key'].casefold()!=str(r['key']).casefold()];tmp=history.with_suffix('.tmp');tmp.write_text(json.dumps(apps));tmp.replace(history);emit('apps',apps=apps)
   elif action=='identities':emit('identities',clients=identities.identify(r.get('clients',[]),catalog))
   elif action=='remember':
    previous=apps
    apps=catalog.sanitize(apps)
    for app in catalog.sanitize(r['apps']):
     if any(x.get('desktopId')==app['desktopId'] for x in apps):continue
     apps.insert(0,app)
    apps=apps[:24]
    if apps!=previous:
     tmp=history.with_suffix('.tmp');tmp.write_text(json.dumps(apps));tmp.replace(history);emit('apps',apps=apps)
   elif action=='focusWindow':focus_window(r['address'],r.get('candidates',()))
   elif action=='focus':
    match=next((x for x in apps if x['key']==r['key']),None)
    if match and apps[0]!=match:
     apps=[match]+[x for x in apps if x['key']!=r['key']];tmp=history.with_suffix('.tmp');tmp.write_text(json.dumps(apps));tmp.replace(history);emit('apps',apps=apps)
   elif action=='trash':
    paths=[]
    for url in r['urls']:
     parsed=urllib.parse.urlparse(url)
     if parsed.scheme!='file' or parsed.netloc not in ('','localhost'):continue
     p=Path(file_name(parsed.path))
     if (p.exists() or p.is_symlink()) and p not in [HOME,Path('/'),trash_root(),trash_root()/'files',trash_root()/'info']:paths.append(str(p))
    if paths:subprocess.run(['gio','trash','--',*paths],check=True,timeout=20);watcher.watch_trash();_drives.wake()
    emit('trash',count=trashcount())
   elif action=='restore':
    uris=r['uris'] if 'uris' in r else ([r['uri']] if 'uri' in r else [])
    if not uris:continue
    if not all(str(uri).startswith('trash:///') for uri in uris):raise ValueError('Not a trashed item')
    subprocess.run(['gio','trash','--restore','--',*uris],check=True,timeout=30);_drives.wake();emit('trash',count=trashcount())
   elif action=='empty':
    threading.Thread(target=empty_trash,daemon=True).start()
   elif action=='refresh':
    watcher.watch_trash();_drives.wake()
    for folder in watcher.again():emit('changed',folder=folder)
    emit('trash',count=trashcount())
  except Exception as e:emit('error',message=str(e)[:200])
_empty_lock=threading.Lock()
def empty_trash():
 # Deleting large trees can take minutes: no timeout, and off the request loop.
 if not _empty_lock.acquire(blocking=False):return
 try:subprocess.run(['gio','trash','--empty'],check=True)
 except (OSError,subprocess.SubprocessError) as e:emit('error',message=str(e)[:200])
 finally:_empty_lock.release();_drives.wake();emit('emptied');emit('trash',count=trashcount())
if __name__=='__main__':main()
