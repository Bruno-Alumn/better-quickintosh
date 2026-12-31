"""Local Quick Look data, native Nautilus preview protocol and file transfers."""
import codecs,contextlib,html,re,signal,tempfile,time,functools,importlib.util,uuid
import concurrent.futures, errno, hashlib, json, lzma, mimetypes, os, shutil, subprocess, sys, stat as modes, tarfile, threading, urllib.parse, zipfile, zlib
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

class Superseded(Exception):pass # another file is asked for by now
class Enough(Exception):pass
class Limited:
 """A file that is read for a while only: the end of a big archive can be minutes away."""
 def __init__(self,file,wanted,seconds):self.file=file;self.wanted=wanted;self.end=time.monotonic()+seconds
 def read(self,size=-1):
  if not self.wanted():raise Superseded
  if time.monotonic()>self.end:raise Enough
  return self.file.read(size)
 def __getattr__(self,name):return getattr(self.file,name)
TAR=('.tar','.tgz','.gz','.bz2','.xz')
LISTING=2 # seconds
def tar_entries(p,wanted):
 entries=[]
 with p.open('rb') as f:
  try:
   with tarfile.open(fileobj=Limited(f,wanted,LISTING)) as archive:
    for m in archive:
     entries.append({'name':m.name,'size':m.size,'directory':m.isdir()})
     if len(entries)>=1000:break
     if not wanted():raise Superseded
  # One that was not downloaded to its end shows what there is of it.
  except (Enough,EOFError,OSError,tarfile.TarError,zlib.error,lzma.LZMAError):entries.append({'name':'…','size':0,'directory':False})
 return entries

def is_tar(p):
 try:return tarfile.is_tarfile(p)
 except (EOFError,OSError,zlib.error,lzma.LZMAError):return False

TRUNCATED='\n… Preview truncated at 2 MiB.'
class Words:
 """The text of a document's XML: a paragraph is a line, and the pieces it is stored in belong together."""
 LINES={'p','h','h1','h2','h3','h4','h5','h6','li','div','blockquote','tr','table-row','dt','dd','section','article','figcaption','caption','pre'}
 BREAKS={'br':'\n','cr':'\n','line-break':'\n','tab':'\t'}
 # Settings, deleted text, field codes and second copies for older programs.
 SKIPPED={'pPr','delText','instrText','Fallback','tracked-changes','automatic-styles','font-face-decls','head','script','style','posOffset','pctWidth','pctHeight','tableStyleId'}
 def __init__(self,ext):self.ext=ext;self.out=[];self.skipping=0;self.exact=0
 def start(self,tag,attributes):
  space,_,name=tag.rpartition('}')
  if self.skipping or name in self.SKIPPED:self.skipping+=1;return
  if name=='pre':self.exact+=1
  if name in self.BREAKS:self.out.append(self.BREAKS[name])
  elif name=='s' and 'opendocument' in space:self.out.append(' '*min(1000,int(next((v for k,v in attributes.items() if k.endswith('}c')),1))))
 def data(self,text):
  if self.skipping:return
  if self.ext=='.epub' and not self.exact:
   text=re.sub(r'[ \t\r\n]+',' ',text)
   if not self.out or self.out[-1][-1:] in (' ','\n','\t'):text=text.lstrip(' ')
  if text:self.out.append(text)
 def end(self,tag):
  if self.skipping:self.skipping-=1;return
  name=tag.rpartition('}')[2]
  if self.ext=='.ods' and name in ('p','table-cell'):
   if name=='table-cell' and self.out and self.out[-1]==' ':self.out.pop()
   self.out.append('\t' if name=='table-cell' else ' ')
  elif self.ext=='.epub' and name in ('td','th'):self.out.append('\t')
  elif name in self.LINES:self.out.append('\n')
  if name=='pre':self.exact-=1
 def close(self):return ''.join(self.out)
def tidy(text):return re.sub(r'\n{3,}','\n\n','\n'.join(line.rstrip() for line in text.split('\n'))).strip('\n')
def document_text(data,ext):
 # XML knows five names of letters, a book uses those of HTML.
 if ext=='.epub':data=re.sub(rb'&(?!(?:amp|lt|gt|quot|apos);)[A-Za-z]\w*;',lambda m:html.unescape(m[0].decode()).encode(),data)
 words=Words(ext)
 try:ElementTree.XMLParser(target=words).feed(data) # not closed: it may be the beginning only
 except (ElementTree.ParseError,ValueError):
  text=re.sub(r'(?is)<(head|script|style)\b.*?</\1\s*>|[ \t\r\n]+',' ',data.decode('utf-8','ignore'))
  return tidy(html.unescape(re.sub(r'<[^>]*(?:>|$)','',re.sub(r'(?i)</(?:p|h[1-6]|li|div|tr|d[td]|section|article|figcaption|caption|pre)>|<br\b[^>]*>','\n',re.sub(r'(?i)</t[dh]>','\t',text)))))
 return tidy(words.close())
class Head:
 """The first bytes of a file."""
 def __init__(self,file,left):self.file=file;self.left=left;self.cut=False
 def read(self,size=-1):
  data=self.file.read(min(size,self.left) if size>=0 else self.left);self.left-=len(data)
  if not self.left:self.cut=True
  return data
def parts(archive,name,tag,left):
 with archive.open(name) as file:
  head=Head(file,left)
  try:
   for _,node in ElementTree.iterparse(head):
    if node.tag.rpartition('}')[2]==tag:yield node;node.clear()
  except ElementTree.ParseError:pass
  if head.cut:yield None
def column(cell):
 number=0
 for letter in re.match('[A-Z]{0,3}',cell.get('r',''))[0]:number=number*26+ord(letter)-64
 return number-1
def number_in(name):return int((re.findall(r'\d+',name) or [0])[-1])
def sheet_text(archive,names):
 def said(node):return ''.join(t.text or '' for run in node if not run.tag.endswith('}rPh') for t in run.iter() if t.tag.endswith('}t'))
 strings=[];sheets=[];left=MAX_TEXT;cut=False
 if 'xl/sharedStrings.xml' in names:
  for node in parts(archive,'xl/sharedStrings.xml','si',MAX_TEXT):
   if node is not None:strings.append(said(node))
 for name in sorted((n for n in names if re.fullmatch(r'xl/worksheets/sheet\d*\.xml',n)),key=number_in):
  if left<=0:cut=True;break
  rows=[]
  for row in parts(archive,name,'row',left):
   if row is None:cut=True;break
   cells=[]
   for cell in row:
    cells.extend(['']*(column(cell)-len(cells))) # empty cells are not in the file
    kind=cell.get('t');value=next((v.text or '' for v in cell if v.tag.endswith('}v')),'')
    if kind=='s':value=strings[int(value)] if value.isdigit() and int(value)<len(strings) else '…' if value else ''
    elif kind=='inlineStr':value=''.join(map(said,cell))
    elif kind=='b':value='TRUE' if value=='1' else 'FALSE'
    cells.append(value)
   rows.append('\t'.join(cells).rstrip())
  left-=archive.getinfo(name).file_size;sheets.append('\n'.join(rows).strip('\n'))
 return '\n\n'.join(filter(None,sheets))+(TRUNCATED if cut else '')

def describe(value,page=1,wanted=lambda:True):
 p=local_path(value);st=p.stat()
 # Not kept: how far it comes depends on the moment.
 if p.suffix.lower() in TAR and modes.S_ISREG(st.st_mode) and not zipfile.is_zipfile(p):return cached_description.__wrapped__(str(p),page,st.st_mtime_ns,st.st_size,wanted)
 return cached_description(str(p),page,st.st_mtime_ns,st.st_size)

@functools.lru_cache(maxsize=24)
def cached_description(value,page,mtime,size,wanted=lambda:True):
 p=local_path(value);stat=p.stat();regular=modes.S_ISREG(stat.st_mode);mime=file_type(p) if regular else 'application/octet-stream'
 result={'path':str(p),'url':p.as_uri(),'name':p.name,'size':stat.st_size,'mime':mime,'kind':'info','page':page,'pages':1,'text':'','preview':''}
 result['application']=application_name(opener_type(p))
 if p.is_dir():
  result['kind']='directory';result['entries']=[{'name':f.name,'directory':f.is_dir(),'path':str(f)} for f in sorted(p.iterdir(),key=lambda f:(not f.is_dir(),f.name.casefold())) if not f.name.startswith('.')][:500]
 elif not regular:pass # reading a pipe or a device would wait for ever
 elif mime.startswith('image/') or p.suffix.lower() in ['.svg','.avif','.heic','.heif']:
  result['kind']='image';result['preview']=p.as_uri()
  from PIL import Image
  try:
   with Image.open(p) as image:result.update(pixelWidth=image.width,pixelHeight=image.height)
  except (OSError,ValueError,Image.DecompressionBombError):pass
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
    selected=[n for n in names if n in ['word/document.xml','content.xml'] or n.startswith('ppt/slides/slide') and n.endswith('.xml') or ext=='.epub' and n.endswith(('.html','.xhtml'))][:100]
    if ext=='.pptx':selected.sort(key=number_in)
    text=[sheet_text(archive,names)] if ext=='.xlsx' else [];total=0
    for name in selected:
     member=archive.getinfo(name)
     if total>=MAX_TEXT:break
     with archive.open(member) as f:data=f.read(MAX_TEXT-total)
     cut=total+member.file_size>MAX_TEXT;total+=len(data);text.append(document_text(data,ext)+(TRUNCATED if cut else ''))
     if cut:break
    result.update(kind='text',text='\n\n'.join(filter(None,text)) or 'No readable text in this document.')
   else:result.update(kind='archive',entries=[{'name':m.filename,'size':m.file_size,'directory':m.is_dir()} for m in archive.infolist()[:1000]])
 elif p.suffix.lower() in TAR and is_tar(p):result.update(kind='archive',entries=tar_entries(p,wanted))
 elif p.suffix.lower() in ['.ttf','.otf','.woff','.woff2']:result['kind']='font'
 else:
  with p.open('rb') as f:data=f.read(MAX_TEXT+1)
  text=readable(data[:MAX_TEXT],len(data)<=MAX_TEXT)
  if text is not None:result.update(kind='text',text=text+(TRUNCATED if len(data)>MAX_TEXT else ''))
  else:result.update(kind='binary',text='\n'.join(f'{i:08x}  '+data[i:i+16].hex(' ') for i in range(0,min(4096,len(data)),16)))
 return result

def trash_file(value):
 from gi.repository import Gio
 parsed=urllib.parse.urlsplit(str(value))
 if parsed.scheme!='trash' or parsed.netloc:raise ValueError('Invalid Trash location')
 return Gio.File.new_for_uri(str(value))
def transfer_trash(value,dest,action):
 from gi.repository import Gio
 source=trash_file(value);info=source.query_info('standard::name,standard::display-name,standard::type,standard::target-uri',Gio.FileQueryInfoFlags.NONE,None)
 name=info.get_display_name() or info.get_name();target=dest/name;index=2
 while target.exists() or target.is_symlink():target=dest/(Path(name).stem+' '+str(index)+Path(name).suffix);index+=1
 if action=='link':raise ValueError('Move or copy items out of Trash instead of linking them')
 if action=='move':source.move(Gio.File.new_for_path(str(target)),Gio.FileCopyFlags.NONE,None,None,None)
 elif info.get_file_type()==Gio.FileType.DIRECTORY:
  # GIO copy is not recursive. The physical trash directory is safe to
  # copy while retaining its trash metadata; moves use GIO to clean metadata.
  # GVfs says where that is, on this drive or another.
  physical=Gio.File.new_for_uri(info.get_attribute_string('standard::target-uri') or str(value)).get_path()
  physical=Path(physical) if physical else None
  if not physical or physical.parent.name!='files' or not physical.is_dir():raise ValueError('This Trash directory must be restored in Finder')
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

class Stopped(BaseException):pass
stopping=threading.Event();_partial=set()
def is_full(e):return any(os.strerror(n) in str(e) for n in (errno.ENOSPC,errno.EDQUOT))
def copy_bytes(inp,out):
 while data:=inp.read(1<<20):
  if stopping.is_set():raise Stopped
  out.write(data)
def copy_file(source,target):
 if not modes.S_ISREG(os.stat(source).st_mode):raise shutil.SpecialFileError(f'Not a file or folder: {source}') # a pipe would wait for ever
 with open(source,'rb') as inp,open(target,'xb') as out:copy_bytes(inp,out)
 shutil.copystat(source,target,follow_symlinks=False)
 return target

# A complete copy gets its real name; what is there meanwhile is never overwritten.
def publish(part,target):
 if part.is_dir():
  if os.path.lexists(target):raise FileExistsError(errno.EEXIST,os.strerror(errno.EEXIST),str(target))
  os.replace(part,target);return
 try:os.link(part,target)
 except FileExistsError:raise
 except OSError: # no hard links here (FAT, a network folder)
  target.open('xb').close()
  try:os.replace(part,target)
  except OSError:target.unlink(missing_ok=True);raise
 else:part.unlink()

# A link stays a link where it leads to the same place, or nowhere already. Elsewhere it is what it leads to.
def stays_link(source,folder):
 return source.is_symlink() and (not source.exists() or os.path.isabs(os.readlink(source)) or source.parent.resolve()==folder.resolve())

# `free` gives another name when this one was taken meanwhile. The name it got is returned.
def copy_path(source,target,whole=False,free=None):
 if stays_link(source,target.parent):
  try:os.symlink(os.readlink(source),target);return target
  except OSError as e: # a drive without links (FAT)
   if e.errno not in (errno.EPERM,errno.ENOTSUP,errno.EOPNOTSUPP,errno.ENOSYS) or not source.exists():raise
 def finish():
  nonlocal target
  while True:
   try:publish(part,target);return target
   except FileExistsError:
    if not free:raise FileExistsError(errno.EEXIST,os.strerror(errno.EEXIST),str(target)) from None
    target=free()
 # Hidden until it is complete, also if this process is killed.
 part=target.with_name('.'+uuid.uuid4().hex+'.part');_partial.add(part)
 try:
  if not source.is_dir():copy_file(source,part);return finish()
  try:shutil.copytree(source,part,symlinks=True,copy_function=copy_file)
  except shutil.Error as e:
   if whole or is_full(e) or not part.is_dir():raise
   finish();raise
  return finish()
 finally:
  if part.is_dir():remove_copy(part)
  else:part.unlink(missing_ok=True)
  _partial.discard(part)

class NotRemoved(OSError):
 """The copy on the other drive is complete, the original is still there, or a part of it."""
class Partly(Exception):
 """Some files failed: `paths` are those that did not, `left` those that did."""
 def __init__(self,failed,paths,left,total,count=None):
  super().__init__(str(failed) if total==1 else f'{len(left) if count is None else count} of {total} items: {failed}')
  self.paths=paths;self.left=left

# The target must be free. Between drives it is a copy, and the source goes only when that is complete.
def move_path(source,target,free=None):
 try:os.rename(source,target);return target
 except OSError as e:
  if e.errno!=errno.EXDEV:raise
  if source.is_symlink() or not (source.is_dir() or source.is_file()):shutil.move(str(source),str(target));return target
  if not os.access(source.parent,os.W_OK):raise PermissionError(errno.EACCES,os.strerror(errno.EACCES),str(source))
  target=copy_path(source,target,whole=True,free=free)
  try:
   if source.is_dir():
    # A read-only folder in it cannot be emptied.
    for folder,_,_ in os.walk(source):
     with contextlib.suppress(OSError):os.chmod(folder,os.stat(folder).st_mode|0o700)
    shutil.rmtree(source)
   else:source.unlink()
  except OSError as e:
   error=NotRemoved(f'Copied, but the original could not be removed: {e}');error.target=str(target);raise error from e
  return target

def transfer(values,destination,action='copy'):
 if action not in ['copy','move','link']:raise ValueError('Unsupported transfer action')
 dest=local_path(destination)
 if not dest.is_dir():raise ValueError('Destination folder is unavailable')
 outputs=[];left=[];failed=None;kept=0
 for number,value in enumerate(values):
  try:transfer_one(value,dest,action,outputs)
  except Exception as e:
   if len(values)==1:raise
   failed=failed or e
   if isinstance(e,NotRemoved):kept+=1
   else:left.append(value)
   if is_full(e):left+=values[number+1:];break
 if failed:raise Partly(failed,outputs,left,len(values),len(left)+kept)
 return outputs

def transfer_one(value,dest,action,outputs):
  if urllib.parse.urlsplit(str(value)).scheme=='trash':outputs.append(transfer_trash(value,dest,action));return
  source=local_path(value)
  if not source.exists() and not source.is_symlink():raise FileNotFoundError(source)
  if source.parent.resolve()==dest.resolve() and action!='copy':outputs.append(str(source));return
  if source.is_dir() and not (action!='copy' and source.is_symlink() or stays_link(source,dest)) and dest.resolve().is_relative_to(source.resolve()):raise ValueError('A folder cannot be dropped into itself')
  def free():
   target=dest/source.name;n=2
   while target.exists() or target.is_symlink():target=dest/(source.stem+' '+str(n)+source.suffix);n+=1
   return target
  target=free()
  if action=='move':
   try:target=move_path(source,target,free)
   except NotRemoved as e:outputs.append(e.target);raise
  elif action=='link':target.symlink_to(source,target_is_directory=source.is_dir())
  else:target=copy_path(source,target,free=free)
  outputs.append(str(target))

# After a cut and paste: what could not be moved is still cut, the rest is not.
def after_move(clipboard,left=()):
 current=subprocess.run(['wl-paste','--no-newline','--type','x-special/gnome-copied-files'],capture_output=True,timeout=5)
 if current.returncode or current.stdout!=clipboard:return # something else was copied meanwhile
 if left:subprocess.run(['wl-copy','--type','x-special/gnome-copied-files'],input='cut\n'+'\n'.join(left),text=True,check=True,timeout=5)
 else:subprocess.run(['wl-copy','--clear'],check=True,timeout=5)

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
  try:paths=transfer(urls,destination,action)
  except (Partly,NotRemoved) as e:
   if action=='move':after_move(clipboard.stdout,getattr(e,'left',()))
   raise
  if action=='move':after_move(clipboard.stdout)
  return {'paths':paths,'changes':changes}
 if not values:raise ValueError('No files selected')
 if operation=='rename':
  if len(values)!=1 or not name or name in ['.','..'] or '/' in name or '\0' in name:raise ValueError('Enter a valid file name')
  source=local_path(values[0]);target=source.with_name(name)
  if source!=target:Gio.File.new_for_path(str(source)).move(Gio.File.new_for_path(str(target)),Gio.FileCopyFlags.NONE,None,None,None)
  return {'paths':[str(target)],'changes':[{'old':str(source),'new':str(target)}]}
 if operation not in ['delete','trash','duplicate']:raise ValueError('Unsupported file operation')
 left=[];failed=None
 for value in values:
  try:paths+=file_step(operation,value)
  except Exception as e:
   if len(values)==1:raise
   failed=failed or e;left.append(value)
   if isinstance(e,Partly):paths+=e.paths
 if failed:raise Partly(failed,paths,left,len(values))
 return {'paths':paths,'changes':changes}

def file_step(operation,value):
  from gi.repository import Gio
  if operation=='delete':
   parsed=urllib.parse.urlsplit(str(value));token=urllib.parse.unquote(parsed.path).strip('/')
   if parsed.scheme!='trash' or parsed.netloc or not token or '/' in token or token in ['.','..']:raise ValueError('Only items already in Trash can be deleted permanently')
   delete_trash_entry(trash_file(value));return [str(value)]
  elif operation=='trash':
   path=local_path(value);home=Path.home();trash=Path(os.environ.get('XDG_DATA_HOME',str(home/'.local/share')))/'Trash'
   if path in [home,Path('/'),trash,trash/'files',trash/'info']:raise ValueError('This location cannot be moved to Trash')
   Gio.File.new_for_path(str(path)).trash(None);return [str(path)]
  source=local_path(value);return transfer([str(source)],str(source.parent),'copy')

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
  args=['ffmpeg','-nostdin','-hide_banner','-loglevel','error','-y','-ss',str(start),'-i',str(source),'-t',str(end-start),'-map','0:a?']
  # A cover is a picture among the video tracks: V leaves it out, and what is only sound keeps it as it is.
  if video:ways=[['-map','0:V?','-c:v','libx264','-preset','veryfast','-crf','20','-c:a','aac','-movflags','+faststart']]
  else:ways=([['-map','0:v?','-c:v','copy']] if suffix.lower() in ['.mp3','.flac','.m4a'] else [])+[[]]
  for way in ways:
   try:subprocess.run(args+way+[str(target)],capture_output=True,check=True,timeout=180);return
   except subprocess.CalledProcessError:
    if way is ways[-1]:raise
 return saved_copy(str(source),'trimmed',suffix,produce)

def said(error):
 # Not the whole command line of the program that failed.
 if isinstance(error,subprocess.TimeoutExpired):return 'This took too long.'
 if isinstance(error,subprocess.CalledProcessError):return 'This PDF is locked or damaged.' if str(error.cmd[0]).startswith('pdf') else 'The file could not be changed.'
 return str(error)
def rotate_copy(value,degrees,document=None,page=1):
 from PIL import Image,ImageOps
 def produce(target):
  try:original=Image.open(local_path(value))
  except Image.DecompressionBombError:raise ValueError('This picture is too large to rotate.') from None
  with original:
   image=ImageOps.exif_transpose(original)
   if image.mode not in ('1','L','LA','I','I;16','P','RGB','RGBA'):image=image.convert('RGB');image.info.pop('icc_profile',None) # CMYK, for one
   image.rotate(-float(degrees),expand=True).save(target,format='PNG')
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
 loop=GLib.MainLoop();inspected=None;inspect_pool=concurrent.futures.ThreadPoolExecutor(max_workers=2);inspect_future=None;thumb_pool=concurrent.futures.ThreadPoolExecutor(max_workers=2);pool=concurrent.futures.ThreadPoolExecutor(max_workers=2)
 # These can take minutes: each kind waits for its own only.
 long_pools={name:concurrent.futures.ThreadPoolExecutor(max_workers=2) for name in ('transfer','fileOperation','trim')};bus=None;sender=None;visible=False;last_geometry=None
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
   elif req['action']=='inspect':emit('preview',id=req['id'],data=describe(req['path'],req.get('page',1),lambda:req['id']==inspected))
   elif req['action']=='trim':emit('saved',path=trim_media(req['path'],req['start'],req['end']))
   elif req['action']=='rotate':emit('saved',path=rotate_copy(req['path'],req['degrees'],req.get('document'),req.get('page',1)))
   elif req['action']=='fileOperation':emit('fileOperation',id=req.get('id',0),operation=req['operation'],**file_operation(req['operation'],req.get('paths',[]),req.get('name',''),req.get('destination','')))
   elif req['action']=='transfer':emit('transferred',id=req.get('id',0),paths=transfer(req['paths'],req['destination'],req.get('operation','copy')))
   elif req['action']=='geometry':
    clients=json.loads(subprocess.check_output(['hyprctl','clients','-j'],timeout=2));window=next((c for c in clients if c.get('title','').startswith(TITLE)),None)
    if window:
     monitors=json.loads(subprocess.check_output(['hyprctl','monitors','-j'],timeout=2));monitor=next((m for m in monitors if m['id']==window['monitor']),monitors[0]);emit('geometry',address=window['address'],x=window['at'][0]-monitor['x'],y=window['at'][1]-monitor['y'],monitor=monitor['name'])
   elif req['action']=='focus':focus_preview(req['address'])
  except Superseded:pass
  except Exception as error:
   # What did succeed is told first.
   paths=getattr(error,'paths',[])
   if paths and req['action']=='transfer':emit('transferred',id=req.get('id',0),paths=paths)
   elif paths and req['action']=='fileOperation':emit('fileOperation',id=req.get('id',0),operation=req['operation'],paths=paths,changes=[])
   emit('error',id=req.get('id',-1),operation=req.get('action',''),message=said(error))
 def dispatch(req):
  nonlocal visible,inspect_future,inspected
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
   inspected=req['id'];inspect_future=inspect_pool.submit(work,req)
  else:long_pools.get(req['action'],pool).submit(work,req)
  return False
 def stdin():
  for line in sys.stdin:
   try:GLib.idle_add(dispatch,json.loads(line))
   except (ValueError,KeyError):pass
  GLib.idle_add(loop.quit)
 def stop():
  # The copies run in threads of their own: each takes away what it has not finished.
  stopping.set();end=time.monotonic()+2
  while _partial and time.monotonic()<end:time.sleep(.02)
  os._exit(0)
 signal.signal(signal.SIGTERM,lambda *_:stop())
 threading.Thread(target=stdin,daemon=True).start();pool.submit(lambda:[prune(CACHE),prune(CACHE.parent/'dock-thumbnails')]);emit('ready',ownerPid=os.getppid());loop.run()
 for each in (inspect_pool,thumb_pool,pool,*long_pools.values()):each.shutdown(wait=False,cancel_futures=True)
if __name__=='__main__':main()
