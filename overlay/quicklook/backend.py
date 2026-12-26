"""Local Quick Look data, native Nautilus preview protocol and file transfers."""
import codecs,contextlib,tempfile,time,functools,importlib.util
import concurrent.futures, errno, hashlib, json, mimetypes, os, shutil, subprocess, sys, stat as modes, tarfile, threading, urllib.parse, zipfile
from pathlib import Path
from xml.etree import ElementTree
MAX_TEXT=2*1024*1024
TITLE='Quickintosh Quick Look'
CACHE=Path.home()/'.cache/quickintosh/quicklook'
_output=threading.Lock()
def emit(kind,**values):
 with _output:print(json.dumps({'type':kind,**values}),flush=True)
def local_path(value):
 u=urllib.parse.urlsplit(str(value))
 if u.scheme:
  if u.scheme!='file' or u.netloc not in ('','localhost'):raise ValueError('Only local files can be previewed')
  p=Path(os.fsdecode(urllib.parse.unquote_to_bytes(u.path))) # a name need not be UTF-8
 else:p=Path(value).expanduser()
 if not p.is_absolute():raise ValueError('An absolute local path is required')
 return p

@functools.lru_cache(maxsize=128)
def application_name(mime):
 try:
  from mime_types import external_app
  app=external_app(mime)
  return app.get_display_name() if app else ''
 except (ImportError,ValueError):return ''

def opener_type(path):
 if path.is_dir():return 'inode/directory'
 try:
  from gi.repository import Gio
  return Gio.content_type_guess(str(path),None)[0]
 except ImportError:return mimetypes.guess_type(path.name)[0] or 'application/octet-stream'

def readable(data,whole):
 """The text of a file, or None: UTF-8, UTF-16 with its mark, or one byte a letter (old Windows files)."""
 if data[:2] in (b'\xff\xfe',b'\xfe\xff'):return data.decode('utf-16',errors='replace')
 try:
  # What is cut at the limit may end in the middle of a letter.
  text=codecs.getincrementaldecoder('utf-8-sig')().decode(data,final=whole)
  return None if '\0' in text else text
 except UnicodeError:pass
 return None if any(byte<32 and byte not in b'\t\n\r\f\x1b' for byte in data[:65536]) or b'\0' in data else data.decode('cp1252',errors='replace')

def file_type(p):
 mime=mimetypes.guess_type(p.name)[0] or 'application/octet-stream'
 if p.suffix.lower() in ('.ts','.mts','.m2ts') and p.is_file(): # a film, or TypeScript; each system has its own idea of the name
  with p.open('rb') as f:data=f.read(197)
  # A film has a G in front of each packet: 188 bytes, or 192 of which the G is the fifth.
  if data[:1]+data[188:189]!=b'GG' and data[4:5]+data[196:197]!=b'GG':return 'text/plain'
  return 'video/mp2t'
 return mime

def resolved(uri):
 """The local file behind what the Finder shows: an item of the Trash or of a mounted server has an address of its own."""
 if urllib.parse.urlsplit(uri).scheme=='file':return local_path(uri).as_uri()
 from gi.repository import Gio
 file=Gio.File.new_for_uri(uri)
 path=file.get_path()
 if not path:
  target=file.query_info('standard::target-uri',Gio.FileQueryInfoFlags.NONE,None).get_attribute_string('standard::target-uri')
  path=Gio.File.new_for_uri(target).get_path() if target else None
 return Path(path).as_uri() if path else uri

def describe(value,page=1):
 p=local_path(value);st=p.stat()
 return cached_description(str(p),page,st.st_mtime_ns,st.st_size)

@functools.lru_cache(maxsize=24)
def cached_description(value,page,mtime,size):
 p=local_path(value);stat=p.stat();regular=modes.S_ISREG(stat.st_mode);mime=file_type(p) if regular else 'application/octet-stream'
 result={'path':str(p),'url':p.as_uri(),'name':p.name,'size':stat.st_size,'mime':mime,'kind':'info','page':page,'pages':1,'text':'','preview':''}
 result['application']=application_name(opener_type(p))
 if p.is_dir():
  result['kind']='directory';result['entries']=[{'name':f.name,'directory':f.is_dir(),'path':str(f)} for f in sorted(p.iterdir(),key=lambda f:(not f.is_dir(),f.name.casefold())) if not f.name.startswith('.')][:500]
 elif not regular:pass # reading a pipe or a device would wait for ever
 elif mime.startswith('image/') or p.suffix.lower() in ['.svg','.avif','.heic','.heif']:
  result['kind']='image';result['preview']=p.as_uri()
  try:
   from PIL import Image
   with Image.open(p) as image:result.update(pixelWidth=image.width,pixelHeight=image.height)
  except (OSError,ValueError):pass
 elif mime.startswith(('video/','audio/')):
  result['kind']='video' if mime.startswith('video/') else 'audio'
 elif mime=='application/pdf':
  info=subprocess.run(['pdfinfo',str(p)],capture_output=True,text=True,check=True,timeout=10)
  result['pages']=int(next((line.split(':',1)[1].strip() for line in info.stdout.splitlines() if line.startswith('Pages:')),'1'))
  page=max(1,min(int(page),result['pages']));result['page']=page
  CACHE.mkdir(parents=True,exist_ok=True)
  key=hashlib.sha256(os.fsencode(str(p)+str(stat.st_mtime_ns)+str(stat.st_size)+str(page))).hexdigest();target=CACHE/(key+'.png')
  if target.exists():os.utime(target) # prune() counts from the last use
  else:subprocess.run(['pdftoppm','-f',str(page),'-singlefile','-scale-to','1600','-png',str(p),str(target.with_suffix(''))],capture_output=True,check=True,timeout=20)
  result.update(kind='pdf',preview=target.as_uri())
 elif zipfile.is_zipfile(p):
  with zipfile.ZipFile(p) as archive:
   ext=p.suffix.lower();names=archive.namelist()
   if ext in ['.docx','.xlsx','.pptx','.odt','.ods','.odp','.epub']:
    selected=[n for n in names if n in ['word/document.xml','content.xml','xl/sharedStrings.xml'] or n.startswith('ppt/slides/slide') and n.endswith('.xml') or ext=='.epub' and n.endswith(('.html','.xhtml'))][:100]
    text=[];total=0
    for name in selected:
     member=archive.getinfo(name)
     if member.file_size>MAX_TEXT or total+member.file_size>MAX_TEXT:continue
     data=archive.read(member);total+=len(data)
     try:text.append(' '.join(ElementTree.fromstring(data).itertext()))
     except ElementTree.ParseError:continue
    result.update(kind='text',text='\n\n'.join(text) or 'No readable text in this document.')
   else:result.update(kind='archive',entries=[{'name':m.filename,'size':m.file_size,'directory':m.is_dir()} for m in archive.infolist()[:1000]])
 elif p.suffix.lower() in ['.tar','.tgz','.gz','.bz2','.xz'] and tarfile.is_tarfile(p):
  with tarfile.open(p) as archive:
   entries=[]
   for m in archive:
    entries.append({'name':m.name,'size':m.size,'directory':m.isdir()})
    if len(entries)>=1000:break
   result.update(kind='archive',entries=entries)
 elif p.suffix.lower() in ['.ttf','.otf','.woff','.woff2']:result['kind']='font'
 else:
  with p.open('rb') as f:data=f.read(MAX_TEXT+1)
  text=readable(data[:MAX_TEXT],len(data)<=MAX_TEXT)
  if text is not None:result.update(kind='text',text=text+('\n… Preview truncated at 2 MiB.' if len(data)>MAX_TEXT else ''))
  else:result.update(kind='binary',text='\n'.join(f'{i:08x}  '+data[i:i+16].hex(' ') for i in range(0,min(4096,len(data)),16)))
 return result

def trash_file(value):
 from gi.repository import Gio
 parsed=urllib.parse.urlsplit(str(value))
 if parsed.scheme!='trash' or parsed.netloc:raise ValueError('Invalid Trash location')
 return Gio.File.new_for_uri(str(value))
def transfer_trash(value,dest,action):
 from gi.repository import Gio
 source=trash_file(value);info=source.query_info('standard::name,standard::display-name,standard::type',Gio.FileQueryInfoFlags.NONE,None)
 name=info.get_display_name() or info.get_name();target=dest/name;index=2
 while target.exists() or target.is_symlink():target=dest/(Path(name).stem+' '+str(index)+Path(name).suffix);index+=1
 if action=='link':raise ValueError('Move or copy items out of Trash instead of linking them')
 if action=='move':source.move(Gio.File.new_for_path(str(target)),Gio.FileCopyFlags.NONE,None,None,None)
 elif info.get_file_type()==Gio.FileType.DIRECTORY:
  # GIO copy is not recursive. The physical home-trash directory is safe to
  # copy while retaining its trash metadata; moves use GIO to clean metadata.
  name=os.fsdecode(urllib.parse.unquote_to_bytes(urllib.parse.urlsplit(str(value)).path)).lstrip('/')
  if '/' in name or name in ['.','..']:raise ValueError('Unsupported Trash directory')
  physical=Path(os.environ.get('XDG_DATA_HOME',str(Path.home()/'.local/share')))/'Trash/files'/name
  if not physical.is_dir():raise ValueError('This Trash directory must be restored in Finder')
  shutil.copytree(physical,target,symlinks=True)
 else:source.copy(Gio.File.new_for_path(str(target)),Gio.FileCopyFlags.NOFOLLOW_SYMLINKS,None,None,None)
 return str(target)

# What was copied halfway (a full disk) does not stay behind looking like the real thing.
# A folder in which only some file cannot be read keeps the others, unless it is `whole` or nothing.
def remove_copy(target):
 # A folder may not be emptied while it is read-only, as the one it was copied from.
 for folder,_,_ in os.walk(target):
  try:os.chmod(folder,0o700)
  except OSError:pass
 shutil.rmtree(target,ignore_errors=True)

def copy_path(source,target,whole=False):
 if source.is_dir():
  target.mkdir()
  try:shutil.copytree(source,target,symlinks=True,dirs_exist_ok=True)
  except BaseException as e:
   full=any(os.strerror(n) in str(e) for n in (errno.ENOSPC,errno.EDQUOT))
   if whole or full or not isinstance(e,shutil.Error):remove_copy(target)
   raise
  return
 with source.open('rb') as inp:
  # Exclusive creation prevents a race from overwriting an existing file.
  out=target.open('xb')
  # The last bytes are written when it is closed.
  try:
   with out:shutil.copyfileobj(inp,out)
  except BaseException:target.unlink(missing_ok=True);raise
 shutil.copystat(source,target,follow_symlinks=False)

# The target must be free. Between drives it is a copy, and the source goes only when that is complete.
def move_path(source,target):
 try:os.rename(source,target)
 except OSError as e:
  if e.errno!=errno.EXDEV:raise
  if source.is_symlink() or not (source.is_dir() or source.is_file()):shutil.move(str(source),str(target));return
  if not os.access(source.parent,os.W_OK):raise PermissionError(errno.EACCES,os.strerror(errno.EACCES),str(source))
  copy_path(source,target,whole=True)
  if source.is_dir():shutil.rmtree(source)
  else:source.unlink()

def transfer(values,destination,action='copy'):
 if action not in ['copy','move','link']:raise ValueError('Unsupported transfer action')
 dest=local_path(destination)
 if not dest.is_dir():raise ValueError('Destination folder is unavailable')
 outputs=[]
 for value in values:
  if urllib.parse.urlsplit(str(value)).scheme=='trash':outputs.append(transfer_trash(value,dest,action));continue
  source=local_path(value)
  if not source.exists() and not source.is_symlink():raise FileNotFoundError(source)
  if source.parent.resolve()==dest.resolve() and action!='copy':outputs.append(str(source));continue
  if source.is_dir() and dest.resolve().is_relative_to(source.resolve()):raise ValueError('A folder cannot be dropped into itself')
  target=dest/source.name;n=2
  while target.exists() or target.is_symlink():target=dest/(source.stem+' '+str(n)+source.suffix);n+=1
  if action=='move':move_path(source,target)
  elif action=='link':target.symlink_to(source,target_is_directory=source.is_dir())
  else:copy_path(source,target)
  outputs.append(str(target))
 return outputs

def file_operation(operation,values,name='',destination=''):
 from gi.repository import Gio
 paths=[];changes=[]
 if operation=='paste':
  clipboard=subprocess.run(['wl-paste','--no-newline','--type','x-special/gnome-copied-files'],capture_output=True,timeout=5)
  if clipboard.returncode==0:
   lines=clipboard.stdout.decode().splitlines();action=lines.pop(0) if lines else 'copy';action='move' if action=='cut' else 'copy'
  else:
   clipboard=subprocess.run(['wl-paste','--no-newline','--type','text/uri-list'],capture_output=True,check=True,timeout=5);lines=clipboard.stdout.decode().splitlines();action='copy'
  urls=[line.strip() for line in lines if line.strip() and not line.startswith('#')]
  if not urls or len(urls)>1000:raise ValueError('The clipboard does not contain a file selection')
  paths=transfer(urls,destination,action)
  if action=='move':
   latest=subprocess.run(['wl-paste','--no-newline','--type','x-special/gnome-copied-files'],capture_output=True,timeout=5)
   if latest.returncode==0 and latest.stdout==clipboard.stdout:subprocess.run(['wl-copy','--clear'],check=True,timeout=5)
  return {'paths':paths,'changes':changes}
 if not values:raise ValueError('No files selected')
 if operation=='rename':
  if len(values)!=1 or not name or name in ['.','..'] or '/' in name or '\0' in name:raise ValueError('Enter a valid file name')
  source=local_path(values[0]);target=source.with_name(name)
  if source!=target:Gio.File.new_for_path(str(source)).move(Gio.File.new_for_path(str(target)),Gio.FileCopyFlags.NONE,None,None,None)
  return {'paths':[str(target)],'changes':[{'old':str(source),'new':str(target)}]}
 for value in values:
  if operation=='delete':
   parsed=urllib.parse.urlsplit(str(value));token=urllib.parse.unquote(parsed.path).strip('/')
   if parsed.scheme!='trash' or parsed.netloc or not token or '/' in token or token in ['.','..']:raise ValueError('Only items already in Trash can be deleted permanently')
   delete_trash_entry(trash_file(value));paths.append(str(value))
  elif operation=='trash':
   path=local_path(value);home=Path.home();trash=Path(os.environ.get('XDG_DATA_HOME',str(home/'.local/share')))/'Trash'
   if path in [home,Path('/'),trash,trash/'files',trash/'info']:raise ValueError('This location cannot be moved to Trash')
   Gio.File.new_for_path(str(path)).trash(None);paths.append(str(path))
  elif operation=='duplicate':
   source=local_path(value);paths.extend(transfer([str(source)],str(source.parent),'copy'))
  else:raise ValueError('Unsupported file operation')
 return {'paths':paths,'changes':changes}

def delete_trash_entry(file):
 # GVfs handles a top-level trashed folder recursively and removes its metadata.
 # Its children are deliberately read-only through trash:///, so let the backend
 # perform the operation rather than trying to mutate them one by one.
 file.delete(None)

def prune(folder,days=30):
 """Pictures made for previews and the Dock: a file that changes gets a new one each time."""
 for path in folder.glob('*.png'):
  with contextlib.suppress(OSError):
   if path.stat().st_mtime<time.time()-days*86400:path.unlink()

def focus_preview(address):
 if not isinstance(address,str) or not address.startswith('0x') or not address[2:] or any(c not in '0123456789abcdefABCDEF' for c in address[2:]):raise ValueError('Invalid window address')
 # The preview is already on the opening workspace. Do not import the Dock
 # worker (which has unrelated module dependencies), or switch workspaces.
 selector=json.dumps('address:'+address)
 expression='hl.dispatch(hl.dsp.focus({window='+selector+'}));hl.dispatch(hl.dsp.window.alter_zorder({mode="top",window='+selector+'}))'
 subprocess.run(['hyprctl','eval',expression],check=True,capture_output=True,timeout=4)
 emit('focused',address=address)

def thumbnail(value):
 source=local_path(value);stat=source.stat();key=hashlib.sha256(os.fsencode(str(source)+str(stat.st_mtime_ns)+str(stat.st_size))).hexdigest()
 cache=Path.home()/'.cache/quickintosh/dock-thumbnails';cache.mkdir(parents=True,exist_ok=True);target=cache/(key+'.png')
 if target.exists():
  try:
   from PIL import Image
   with Image.open(target) as image:image.verify()
   os.utime(target) # prune() counts from the last use
   return target.as_uri()
  except (OSError,ValueError):pass
 fd,tmp=tempfile.mkstemp(prefix='.'+key+'-',suffix='.png',dir=cache);os.close(fd);tmp=Path(tmp)
 try:
  subprocess.run(['ffmpeg','-nostdin','-hide_banner','-loglevel','error','-y','-threads','1','-ss','0.1','-i',str(source),'-frames:v','1','-vf','scale=256:256:force_original_aspect_ratio=decrease','-threads','1',str(tmp)],capture_output=True,check=True,timeout=15)
  tmp.replace(target);return target.as_uri()
 finally:tmp.unlink(missing_ok=True)

def saved_copy(source,tag,suffix,producer):
 source=local_path(source);fd,temp=tempfile.mkstemp(prefix='.'+source.stem+'-',suffix=suffix,dir=source.parent);os.close(fd);temp=Path(temp)
 try:
  producer(temp)
  with contextlib.suppress(OSError):os.chmod(temp,source.stat().st_mode & 0o666 | 0o600) # mkstemp made it private
  target=source.with_name(source.stem+' '+tag+suffix);index=2
  while True:
   try:os.link(temp,target);break
   except FileExistsError:pass
   except OSError as e: # USB sticks (FAT) know no second name for a file
    if e.errno not in (errno.EPERM,errno.ENOTSUP,errno.EOPNOTSUPP,errno.ENOSYS):raise
    try:target.open('xb').close();temp.replace(target);break
    except FileExistsError:pass
   target=source.with_name(source.stem+' '+tag+' '+str(index)+suffix);index+=1
  return str(target)
 finally:temp.unlink(missing_ok=True)

def trim_media(value,start,end):
 source=local_path(value);start=float(start);end=float(end)
 if start<0 or end<=start:raise ValueError('Choose a valid start and end time')
 video=file_type(source).startswith('video/')
 suffix='.mp4' if video else source.suffix if source.suffix.lower() in ['.wav','.flac','.mp3','.ogg','.m4a'] else '.m4a'
 def produce(target):
  args=['ffmpeg','-nostdin','-hide_banner','-loglevel','error','-y','-ss',str(start),'-i',str(source),'-t',str(end-start),'-map','0:v?','-map','0:a?']
  if video:args+=['-c:v','libx264','-preset','veryfast','-crf','20','-c:a','aac','-movflags','+faststart']
  subprocess.run(args+[str(target)],capture_output=True,check=True,timeout=180)
 return saved_copy(str(source),'trimmed',suffix,produce)

def rotate_copy(value,degrees,document=None,page=1):
 from PIL import Image,ImageOps
 def produce(target):
  with Image.open(local_path(value)) as original:ImageOps.exif_transpose(original).rotate(-float(degrees),expand=True).save(target,format='PNG')
 if document:
  return saved_copy(document,f'page {int(page)} rotated','.png',produce)
 return saved_copy(value,'rotated','.png',produce)

XML='''<node><interface name="org.gnome.NautilusPreviewer2"><method name="ShowFile"><arg type="s" direction="in"/><arg type="s" direction="in"/><arg type="b" direction="in"/><arg type="s" direction="in"/></method><method name="Close"/><signal name="SelectionEvent"><arg type="u"/></signal><property name="Visible" type="b" access="read"/></interface></node>'''

def main():
 from gi.repository import Gio,GLib
 def invalidate_apps(*_):
  application_name.cache_clear()
  cached_description.cache_clear()
 monitor=Gio.AppInfoMonitor.get()
 monitor.connect('changed',invalidate_apps)
 loop=GLib.MainLoop();inspect_future=None;thumb_pool=concurrent.futures.ThreadPoolExecutor(max_workers=2);pool=concurrent.futures.ThreadPoolExecutor(max_workers=2);bus=None;sender=None;visible=False;last_geometry=None
 def acquired(connection,name):
  nonlocal bus
  bus=connection
  def call(c,sender_name,path,interface,method,args,invocation):
   nonlocal sender
   sender=sender_name
   if method=='ShowFile':
    uri,handle,toggle,token=args.unpack()
    with contextlib.suppress(GLib.Error,ValueError):uri=resolved(uri)
    emit('request',uri=uri,toggle=toggle,owner=handle)
   elif method=='Close':emit('close')
   invocation.return_value(GLib.Variant('()',()))
  connection.register_object('/org/gnome/NautilusPreviewer',Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0],call,lambda *args:GLib.Variant('b',visible),None)
  emit('bridge',ready=True)
 Gio.bus_own_name(Gio.BusType.SESSION,'org.gnome.NautilusPreviewer',Gio.BusNameOwnerFlags.NONE,acquired,None,lambda *args:emit('bridge',ready=False))
 def work(req):
  try:
   if req['action']=='thumbnail':emit('thumbnail',path=str(local_path(req['path'])),version=req.get('version',''),url=thumbnail(req['path']))
   elif req['action']=='inspect':emit('preview',id=req['id'],data=describe(req['path'],req.get('page',1)))
   elif req['action']=='trim':emit('saved',path=trim_media(req['path'],req['start'],req['end']))
   elif req['action']=='rotate':emit('saved',path=rotate_copy(req['path'],req['degrees'],req.get('document'),req.get('page',1)))
   elif req['action']=='fileOperation':emit('fileOperation',id=req.get('id',0),operation=req['operation'],**file_operation(req['operation'],req.get('paths',[]),req.get('name',''),req.get('destination','')))
   elif req['action']=='transfer':emit('transferred',id=req.get('id',0),paths=transfer(req['paths'],req['destination'],req.get('operation','copy')))
   elif req['action']=='geometry':
    clients=json.loads(subprocess.check_output(['hyprctl','clients','-j'],timeout=2));window=next((c for c in clients if c.get('title','').startswith(TITLE)),None)
    if window:
     monitors=json.loads(subprocess.check_output(['hyprctl','monitors','-j'],timeout=2));monitor=next((m for m in monitors if m['id']==window['monitor']),monitors[0]);emit('geometry',address=window['address'],x=window['at'][0]-monitor['x'],y=window['at'][1]-monitor['y'],monitor=monitor['name'])
   elif req['action']=='focus':focus_preview(req['address'])
  except Exception as error:emit('error',id=req.get('id',-1),operation=req.get('action',''),message=str(error))
 def dispatch(req):
  nonlocal visible,inspect_future
  if req['action']=='visible':
   visible=bool(req['value'])
   if bus:bus.emit_signal(None,'/org/gnome/NautilusPreviewer','org.freedesktop.DBus.Properties','PropertiesChanged',GLib.Variant('(sa{sv}as)',('org.gnome.NautilusPreviewer2',{'Visible':GLib.Variant('b',visible)},[])))
  elif req['action'] in ('openExternal','chooseApp'):
   from mime_types import external_app
   def failed(error):
    emit('error',operation=req['action'],message=str(error),id=req.get('id',-1))
   try:
    path=local_path(req['path'])
    app=external_app(opener_type(path)) if req['action']=='openExternal' else None
    if app:
     if not app.launch([Gio.File.new_for_path(str(path))],None):raise RuntimeError('Unable to open file')
     emit('launched',id=req.get('id',-1),path=str(path))
    else:
     if not bus:raise RuntimeError('Application chooser unavailable')
     # OpenFile accepts a descriptor for local paths, including paths with spaces.
     descriptors=Gio.UnixFDList.new()
     fd=os.open(path,os.O_PATH|os.O_CLOEXEC)
     try:handle=descriptors.append(fd)
     finally:os.close(fd)
     def completed(connection,result,*_):
      try:
       connection.call_with_unix_fd_list_finish(result)
       emit('chooser',id=req.get('id',-1))
      except GLib.Error as error:failed(error)
     bus.call_with_unix_fd_list('org.freedesktop.portal.Desktop','/org/freedesktop/portal/desktop',
      'org.freedesktop.portal.OpenURI','OpenFile',GLib.Variant('(sha{sv})',('',handle,{'ask':GLib.Variant('b',True)})),
      None,Gio.DBusCallFlags.NONE,10000,descriptors,None,completed,None)
   except Exception as error:failed(error)
  elif req['action']=='navigate':
   if bus and sender:bus.emit_signal(sender,'/org/gnome/NautilusPreviewer','org.gnome.NautilusPreviewer2','SelectionEvent',GLib.Variant('(u)',(int(req['direction']),)))
  elif req['action']=='thumbnail':thumb_pool.submit(work,req)
  elif req['action']=='inspect':
   if inspect_future:inspect_future.cancel()
   inspect_future=pool.submit(work,req)
  else:pool.submit(work,req)
  return False
 def stdin():
  for line in sys.stdin:
   try:GLib.idle_add(dispatch,json.loads(line))
   except (ValueError,KeyError):pass
  GLib.idle_add(loop.quit)
 threading.Thread(target=stdin,daemon=True).start();pool.submit(lambda:[prune(CACHE),prune(CACHE.parent/'dock-thumbnails')]);emit('ready',ownerPid=os.getppid());loop.run();thumb_pool.shutdown(wait=False,cancel_futures=True);pool.shutdown(wait=False,cancel_futures=True)
if __name__=='__main__':main()
