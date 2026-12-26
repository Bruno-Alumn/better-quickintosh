"""Serial desktop file operations with session undo/redo and recoverable trash."""
import datetime
import json
import os
from pathlib import Path
import shutil
import signal
import subprocess
import sys
import urllib.parse
import uuid
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'quicklook'))
from backend import NotRemoved, Partly, after_move, is_full, local_path, move_path, transfer

class Operations:
 def __init__(self,data_home=None):
  self.trash=Path(data_home or os.environ.get('XDG_DATA_HOME',Path.home()/'.local/share'))/'Trash'
  self.undo_stack=[];self.redo_stack=[];self.changes=[]
 def move(self,source,target):
  if target.exists() or target.is_symlink():raise FileExistsError(f'File already exists: {target}')
  if not source.exists() and not source.is_symlink():raise FileNotFoundError(f'No such file: {source}')
  move_path(source,target)
 def trash_file(self,path):
  path=local_path(path)
  if not path.exists() and not path.is_symlink():raise FileNotFoundError(path)
  if path in [Path('/'),Path.home()] or self.trash==path or self.trash.is_relative_to(path):raise ValueError('This location cannot be moved to Trash')
  files=self.trash/'files';info=self.trash/'info'
  for folder in [self.trash,files,info]:folder.mkdir(mode=0o700,parents=True,exist_ok=True)
  token=uuid.uuid4().hex
  meta=info/(token+'.trashinfo');stored=files/token
  with meta.open('x',encoding='utf-8') as f:
   f.write('[Trash Info]\nPath='+urllib.parse.quote(os.fsencode(path),safe='/')+'\nDeletionDate='+datetime.datetime.now().strftime('%Y-%m-%dT%H:%M:%S')+'\n')
  # Not shutil.move: it copies and deletes also where a folder may not be moved, and stops half-way.
  try:move_path(path,stored)
  except BaseException:
   if not os.path.lexists(stored):meta.unlink() # else it is the complete copy, to be found in the Trash
   raise
  return {'kind':'restore','source':str(stored),'target':str(path),'meta':str(meta)}
 def apply(self,step):
  if step['kind']=='trash':return self.trash_file(step['path'])
  source=Path(step['source']);target=Path(step['target'])
  self.move(source,target)
  self.changes.append({'old':str(source),'new':str(target)})
  if step['kind']=='restore':
   Path(step['meta']).unlink(missing_ok=True)
   return {'kind':'trash','path':str(target)}
  return {'kind':'move','source':str(target),'target':str(source)}
 def history(self,redo=False):
  stack=self.redo_stack if redo else self.undo_stack;other=self.undo_stack if redo else self.redo_stack
  if not stack:return []
  group=stack[-1];inverse=[];paths=[];failed=None
  try:
   while group:
    step=group[-1]
    # A file that is gone, or a place that is taken, stays so: kept, it would block every older step.
    try:inverse.append(self.apply(step))
    except (FileNotFoundError,FileExistsError) as e:failed=failed or e;group.pop();continue
    except NotRemoved as e:failed=failed or e;group.pop();paths.append(step['target']) if step['kind']!='trash' else None;continue
    # Not allowed at the moment, for one: it may be tried again, but not for ever.
    except OSError:
     if step.get('failed'):group.pop()
     step['failed']=True;raise
    group.pop()
    if step['kind']!='trash':paths.append(step['target'])
  finally:
   if not group:stack.pop()
   if inverse:other.append(inverse)
  if failed:failed.paths=paths;raise failed
  return paths
 def clipboard(self,paths,cut=False):
  urls=[local_path(p).as_uri() for p in paths]
  if urls:subprocess.run(['wl-copy','--type','x-special/gnome-copied-files'],input=('cut' if cut else 'copy')+'\n'+'\n'.join(urls),text=True,check=True,timeout=5)
 def read_clipboard(self):
  result=subprocess.run(['wl-paste','--no-newline','--type','x-special/gnome-copied-files'],capture_output=True,timeout=5)
  if result.returncode==0:
   lines=result.stdout.decode().splitlines();mode=lines.pop(0) if lines else 'copy'
   return [v for v in lines if v and not v.startswith('#')],'move' if mode=='cut' else 'copy',result.stdout
  result=subprocess.run(['wl-paste','--no-newline','--type','text/uri-list'],capture_output=True,timeout=5)
  if result.returncode:return [],'copy',None # no files there: nothing to paste
  return [v.strip() for v in result.stdout.decode().splitlines() if v.strip() and not v.startswith('#')],'copy',None
 # One archive beside the files, with a name that is still free. It gets that name when it is complete.
 def compress(self,paths):
  files=[local_path(p) for p in paths]
  if not files:return []
  for p in files:
   if not p.exists() and not p.is_symlink():raise FileNotFoundError(f'No such file: {p}')
  folder=files[0].parent;base=files[0].name if len(files)==1 else 'Archive'
  partial=folder/('.'+uuid.uuid4().hex+'.part')
  command=['bsdtar','--format','zip','-cf',str(partial)]
  # bsdtar reads "@name" as an archive to copy from and "-name" as an option.
  for p in files:command+=['-C',str(p.parent),'./'+p.name if p.name[0] in '@-' else p.name]
  try:
   result=subprocess.run(command,capture_output=True,text=True,errors='replace',env={**os.environ,'LC_ALL':'C.UTF-8'})
   if result.returncode:raise RuntimeError(result.stderr.strip().removeprefix('bsdtar: ') or 'The archive could not be made')
   index=1
   while True:
    target=folder/(base+('' if index==1 else ' '+str(index))+'.zip');index+=1
    try:os.link(partial,target);break
    except FileExistsError:continue
    except OSError: # no hard links here (FAT, a network folder)
     if target.exists() or target.is_symlink():continue
     os.rename(partial,target);break
  finally:partial.unlink(missing_ok=True)
  self.undo_stack.append([{'kind':'trash','path':str(target)}]);self.redo_stack=[]
  return [str(target)]
 def one(self,op,mode,value,request,destination,steps,paths):
  if urllib.parse.urlsplit(str(value)).scheme=='trash' and op=='transfer':
   target=transfer([value],destination,mode)[0];paths.append(target);steps.append({'kind':'trash','path':target});return
  source=local_path(value)
  if op in ['transfer','duplicate']:
   action='copy' if op=='duplicate' else mode
   dest=str(source.parent) if op=='duplicate' else destination
   try:made=transfer([str(source)],dest,action)
   except NotRemoved as e:
    paths.append(e.target)
    # Of a folder the original may be half gone: then the copy is the only complete one.
    if not source.is_dir():steps.append({'kind':'trash','path':e.target})
    raise
   target=Path(made[0]);paths.append(str(target))
   if target!=source:steps.append({'kind':'move','source':str(target),'target':str(source)} if action=='move' else {'kind':'trash','path':str(target)})
  elif op=='trash':steps.append(self.trash_file(source))
  elif op=='rename':
   name=request.get('name','').strip()
   if not name or name in ['.','..'] or '/' in name or '\0' in name:raise ValueError('Invalid file name')
   target=source.with_name(name)
   if source!=target:self.move(source,target);steps.append({'kind':'move','source':str(target),'target':str(source)})
   self.changes.append({'old':str(source),'new':str(target)})
   paths.append(str(target))
  else:raise ValueError('Unsupported desktop operation')
 def perform(self,request):
  self.changes=[]
  op=request['operation'];values=request.get('paths',[]);destination=request.get('destination','');steps=[];paths=[]
  if op in ['copy','cut']:self.clipboard(values,op=='cut');return []
  if op=='compress':return self.compress(values)
  if op in ['undo','redo']:return self.history(op=='redo')
  if op in ['new-folder','new-file']:
   folder=local_path(destination);base='untitled folder' if op=='new-folder' else 'untitled file';target=folder/base;index=2
   while target.exists() or target.is_symlink():target=folder/(base+' '+str(index));index+=1
   if op=='new-folder':target.mkdir()
   else:target.open('x').close()
   self.undo_stack.append([{'kind':'trash','path':str(target)}]);self.redo_stack=[]
   return [str(target)]
  clipboard=None
  if op=='paste':values,mode,clipboard=self.read_clipboard();op='transfer'
  else:mode=request.get('mode','copy')
  if len(values)>1000:raise ValueError('Too many files selected')
  left=[];failed=None;kept=0
  try:
   for number,value in enumerate(values):
    try:self.one(op,mode,value,request,destination,steps,paths)
    except Exception as e:
     if len(values)==1 and not isinstance(e,NotRemoved):raise
     failed=failed or e
     if isinstance(e,NotRemoved):kept+=1
     else:left.append(value)
     if is_full(e):left+=values[number+1:];break
  finally:
   if steps:self.undo_stack.append(steps);self.undo_stack=self.undo_stack[-100:];self.redo_stack=[]
  if clipboard is not None and mode=='move' and len(left)<len(values):after_move(clipboard,left)
  if failed:raise Partly(failed,paths,left,len(values),len(left)+kept)
  return paths

# What the desktop selects afterwards. A file in a folder cannot be seen there, but Delete would take it.
def shown(request,paths):
 op=request.get('operation')
 if op=='transfer' and not request.get('token'):return [] # into a folder
 # The destination of these two is the desktop, wherever that is.
 return [p for p in paths if Path(p).parent==Path(request.get('destination',''))] if op in ['undo','redo'] else paths

def main():
 signal.signal(signal.SIGTERM,lambda *_:sys.exit(0)) # half a copy goes away with it
 ops=Operations()
 for line in sys.stdin:
  request={}
  try:
   request=json.loads(line);paths=ops.perform(request)
   reply={'ok':True,'paths':shown(request,paths),'operation':request['operation'],'token':request.get('token',0),'changes':ops.changes}
  except Exception as e:reply={'ok':False,'message':str(e),'paths':shown(request,getattr(e,'paths',[])),'operation':request.get('operation',''),'token':request.get('token',0),'changes':ops.changes}
  print(json.dumps(reply),flush=True)
if __name__=='__main__':main()
