"""Private reference tray. File drops never move or delete the originals."""
import itertools
import json,math,mimetypes,os,re,stat,subprocess,sys,tempfile,time,zipfile
from pathlib import Path
from urllib.parse import unquote_to_bytes,urlparse

from file_ops import FileOperations,downloads,keep_broken,opaque
from app_ops import AppOperations
from cleanup_ops import CleanupOperations
from vault_ops import VaultOperations
from media_queue import MediaQueue
from transcribe_backend import LANGUAGES as TRANSCRIBE_LANGUAGES

def inside(folder):
    # Links and empty folders too. One that may not be read is said, not left out.
    def closed(error):raise ValueError(f'Cannot read {Path(error.filename).name}')
    for at,folders,names in os.walk(folder,onerror=closed):
        for name in names:yield Path(at)/name
        for name in folders:
            if (Path(at)/name).is_symlink():yield Path(at)/name
        if not folders and not names:yield Path(at)
def visible(folder):return [str(p) for p in Path(folder).iterdir() if not p.name.startswith('.')]

class Shelf(FileOperations,AppOperations,CleanupOperations,VaultOperations,MediaQueue):
    def __init__(self,root=None):
        self.root=Path(root or Path.home()/'.local/state/quickintosh/island-shelf')
        self.root.mkdir(parents=True,exist_ok=True,mode=0o700)
        self.file=self.root/'tray.json'
        self.activities={}
        from breather import Breather
        self.breather=Breather(self.root)
        try:self.items=json.loads(self.file.read_text())
        except OSError:self.items=[]
        except ValueError:keep_broken(self.file);self.items=[]
        if not isinstance(self.items,list):keep_broken(self.file);self.items=[]
        self.items=[x for x in self.items if isinstance(x,dict) and isinstance(x.get('path'),str)][:256]
    def save(self):
        fd,tmp=tempfile.mkstemp(dir=self.root,prefix='.tray-')
        try:
            with os.fdopen(fd,'w') as f:json.dump(self.items,f)
            Path(tmp).replace(self.file)
        finally:Path(tmp).unlink(missing_ok=True)
    def path(self,value):
        if value.startswith('file:'):
            url=urlparse(value)
            if url.netloc not in ('','localhost'):raise ValueError('Only local files are supported')
            value=os.fsdecode(unquote_to_bytes(url.path))
        p=Path(value).expanduser()
        if not p.is_absolute():raise ValueError('Choose an absolute local file path')
        return p
    def add(self,values):
        known={x['path'] for x in self.items}
        for value in values[:256]:
            p=self.path(str(value))
            if not p.exists() or str(p) in known:continue
            self.items.append(dict(path=str(p),pinned=False,added=time.time()));known.add(str(p))
        # Too many: the oldest go, not what was pinned or is watched.
        over=len(self.items)-256;kept=[]
        for x in self.items:
            if over>0 and not x.get('pinned') and not x.get('tracked'):over-=1
            else:kept.append(x)
        self.items=kept[:256];self.save()
    def entries(self):
        rows=[]
        for item in self.items:
            p=Path(item['path'])
            # One that cannot be read must not take the others along, or this program with them.
            try:s=p.stat()
            except OSError:continue
            try:count=sum(1 for _ in itertools.islice(p.iterdir(),10000)) if p.is_dir() else 0
            except OSError:count=0
            mime=mimetypes.guess_type(p.name)[0] or 'application/octet-stream'
            try:rows.append(dict({k:v for k,v in item.items() if k!='seen'},name=p.name,directory=p.is_dir(),size=s.st_size,uri=p.as_uri(),preview=self.thumbnail(p,mime),mime=mime,dimensions=self.dimensions(p,mime),textPreview=self.text_preview(p,mime),count=count))
            except (OSError,ValueError):continue
        return sorted(rows,key=lambda x:(not x.get('pinned',False),-x.get('added',0)))
    def known(self,values):
        # A name that is not UTF-8 comes back from the shell with a mark in place of each such byte.
        if not isinstance(values,list) or not any('\ufffd' in str(v) for v in values):return values
        shown={}
        for x in self.items:shown.setdefault(re.sub('[\ud800-\udfff]','\ufffd',x['path']),[]).append(x['path'])
        def own(value):
            same=shown.get(value,[])
            return same[0] if len(same)==1 else value
        return [own(v) for v in values]
    def managed(self,values):
        allowed={x['path'] for x in self.items}
        paths=[self.path(str(x)) for x in self.known(values)]
        if not paths or any(str(p) not in allowed or not p.exists() for p in paths):raise ValueError('Select files currently in the tray')
        return paths
    def archive(self,values):
        paths=self.managed(values)
        # Bounded archive work. Do not follow directory symlinks or read devices.
        files=[];total=0
        for base in paths:
            if base.is_symlink():raise ValueError('Archive symlinks from Finder instead')
            for p in [base] if base.is_file() else inside(base):
                if not p.is_symlink() and not p.is_file() and not p.is_dir():continue # a socket or a pipe
                if p.is_symlink() or p.is_dir():
                    if len(files)>=10000:raise ValueError('Selection is too large; archive it in Finder')
                    files.append((p,str(Path(base.name)/p.relative_to(base))));continue
                total+=p.stat().st_size
                if len(files)>=10000 or total>2*1024**3:raise ValueError('Selection is too large; archive it in Finder')
                files.append((p,str(Path(base.name)/p.relative_to(base)) if base.is_dir() else base.name))
        folder=downloads();folder.mkdir(parents=True,exist_ok=True)
        fd,tmp=tempfile.mkstemp(prefix='Quickintosh-',suffix='.zip',dir=folder)
        try:
            with os.fdopen(fd,'wb') as f:
                with zipfile.ZipFile(f,'w',zipfile.ZIP_DEFLATED,compresslevel=1,strict_timestamps=False) as z:
                    used=set()
                    for p,name in files:
                        if name in used:raise ValueError('Duplicate archive names; archive folders separately')
                        used.add(name)
                        if p.is_symlink():
                            # The link itself, not what it leads to.
                            link=zipfile.ZipInfo(name);link.create_system=3;link.external_attr=(stat.S_IFLNK|0o777)<<16
                            z.writestr(link,os.fsencode(os.readlink(p)))
                        else:z.write(p,name)
            self.add([tmp]);return tmp
        except Exception:Path(tmp).unlink(missing_ok=True);raise
    def clipboard(self):
        folder=Path.home()/'.cache/quickshell/spotlight_clip';rows=[]
        if not folder.exists():return rows
        try:meta=json.loads((self.root/'clipboard-meta.json').read_text())
        except (OSError,ValueError):meta={}
        if not isinstance(meta,dict):meta={}
        # As in Spotlight (tools/clipboard-history.py): what is off, cleared or too old is not shown here either.
        # Pinned items and favorites stay: the question before the history is cleared promises it.
        try:options=json.loads((Path.home()/'.config/quickintosh/shell-config.json').read_text())['spotlight']['clipboard']
        except (OSError,ValueError,KeyError,TypeError):options={}
        if not isinstance(options,dict):options={}
        if not options.get('enabled',True):return rows
        minutes=options.get('retentionMinutes',480);oldest=time.time()-(minutes if minutes in (30,480,10080) else 480)*60
        candidates=[]
        for p in folder.iterdir():
            if p.suffix not in ('.txt','.png') or p.is_symlink() or not p.is_file():continue
            entry=meta.get(str(p),{});entry=entry if isinstance(entry,dict) else {}
            saved=entry.get('pinned') or entry.get('favorite')
            if entry.get('hidden') and not saved or not options.get('enableImage' if p.suffix=='.png' else 'enableText',True):continue
            try:
                if not saved and p.stat().st_mtime<oldest:continue
            except OSError:continue
            try:candidates.append((not entry.get('pinned',False),not entry.get('favorite',False),-p.stat().st_mtime,p))
            except OSError:continue
        for _,_,_,p in sorted(candidates)[:80]:
            text=''
            try:
                if p.suffix=='.txt':
                    with p.open('r',errors='replace') as stream:text=stream.read(4096)
                added=p.stat().st_mtime
            except OSError:continue
            rows.append(dict(path=str(p),name=text[:120].replace('\n',' ') if text else p.name,text=text,image=p.as_uri() if p.suffix=='.png' else '',kind='image' if p.suffix=='.png' else 'text'))
            item=rows[-1];entry=meta.get(item['path'],{});entry=entry if isinstance(entry,dict) else {};tags=entry.get('tags',[])
            item.update(pinned=entry.get('pinned') is True,favorite=entry.get('favorite') is True,tags=[tag[:32] for tag in tags if isinstance(tag,str)][:8] if isinstance(tags,list) else [],sourceApp=str(entry.get('sourceApp',''))[:120]);item['added']=added
            text=item.get('text','').strip()
            if text.startswith(('http://','https://')):item['kind']='link'
            elif len(text)==7 and text.startswith('#') and all(c in '0123456789abcdefABCDEF' for c in text[1:]):item['kind']='color'
        return rows
    def handle(self,event):
        action=event.get('action','list');values=self.known(event.get('paths',[]))
        if action=='breather':
            try:preferences=json.loads((self.root/'utilities.json').read_text())
            except (OSError,ValueError):preferences={}
            return self.breather.handle(event,preferences)
        elif action=='jobHistory':
            file=self.root/'job-history.jsonl';rows=[]
            if file.exists() and file.stat().st_size<1024*1024:
                for line in file.read_text().splitlines()[-200:]:
                    try:
                        item=json.loads(line)
                        if isinstance(item,dict) and isinstance(item.get('title'),str) and isinstance(item.get('seconds'),(int,float)) and isinstance(item.get('code'),int):rows.append(item)
                    except ValueError:continue
            return dict(type='jobHistory',items=list(reversed(rows)),seconds=sum(max(0,item['seconds']) for item in rows),completed=sum(item['code']==0 for item in rows),failed=sum(item['code']!=0 for item in rows))
        elif action=='queueWatch':return self.queue_watch(event)
        elif action=='queueAction':return self.queue_action(event)
        elif action in ('vaultSelect','vaultList','vaultRead','vaultSave','vaultPoll'):return self.vault(event)
        elif action=='utilityPreferences':
            path=self.root/'utilities.json'
            try:state=json.loads(path.read_text())
            except OSError:state={}
            except ValueError:keep_broken(path);state={}
            if not isinstance(state,dict):state={}
            values=event.get('values',{})
            from icon_preferences import sanitize
            state.update(sanitize(values))
            if 'teleprompterText' in values:state['teleprompterText']=str(values['teleprompterText'])[:100000]
            if values.get('voiceLanguage') in TRANSCRIBE_LANGUAGES:state['voiceLanguage']=values['voiceLanguage']
            if 'teleprompterWpm' in values:state['teleprompterWpm']=max(60,min(300,float(values['teleprompterWpm'])))
            if 'teleprompterFontSize' in values:state['teleprompterFontSize']=max(14,min(48,float(values['teleprompterFontSize'])))
            if 'teleprompterMirrored' in values:state['teleprompterMirrored']=values['teleprompterMirrored'] is True
            if 'selectionActionsEnabled' in values:state['selectionActionsEnabled']=values['selectionActionsEnabled'] is True
            if 'widgetRecent' in values:state['widgetRecent']=list(dict.fromkeys(key[:64] for key in values['widgetRecent'][:40] if isinstance(key,str)))
            if 'ringCount' in values:state['ringCount']=max(1,min(3,int(values['ringCount'])))
            if 'ringActions' in values:state['ringActions']=[key[:32] for key in values['ringActions'][:18] if isinstance(key,str)]
            for key in ('navigationShown','navigationWidgets','navigationTrayOnlyWithFiles','navigationGestures'):
                if key in values:state[key]=values[key] is True
            if 'navigationFavorites' in values:
                if not isinstance(values['navigationFavorites'],list):raise ValueError('Favorites must be a list')
                state['navigationFavorites']=[key[:256] for key in values['navigationFavorites'][:4] if isinstance(key,str)]
            for key in ('statsLeft','statsRight'):
                if key in values:
                    if values[key] not in ('cpu','memory','gpu','disk','battery','network','temperature'):raise ValueError('Unknown system statistic')
                    state[key]=values[key]
            if 'statsMenubar' in values:state['statsMenubar']=values['statsMenubar'] is True
            if 'statsAll' in values:state['statsAll']=values['statsAll'] is True
            from battery_alerts import settings as battery_settings
            state.update(battery_settings(values))
            if 'statsAlerts' in values:state['statsAlerts']=values['statsAlerts'] is True
            if 'commandColumns' in values:state['commandColumns']=max(4,min(7,int(values['commandColumns'])))
            if 'commandFavorites' in values:state['commandFavorites']=[str(key)[:64] for key in values['commandFavorites'][:64] if isinstance(key,str)]
            if 'breaksEnabled' in values:state['breaksEnabled']=values['breaksEnabled'] is True
            for key in ('eyesMinutes','stretchMinutes','waterMinutes'):
                if key in values:state[key]=max(5,min(240,int(values[key])))
            for key in ('eyesGoal','stretchGoal','waterGoal'):
                if key in values:state[key]=max(1,min(20,int(values[key])))
            if values:
                fd,tmp=tempfile.mkstemp(dir=self.root,prefix='.utilities-')
                try:
                    with os.fdopen(fd,'w') as stream:json.dump(state,stream)
                    Path(tmp).replace(path)
                finally:Path(tmp).unlink(missing_ok=True)
            return dict(type='utilityPreferences',values=state)
        elif action=='developerTool':
            from developer_tools import transform
            try:return dict(type='developerResult',text=transform(event.get('text',''),event.get('operation','')),error='')
            except (ValueError,TypeError,UnicodeError,RecursionError,OverflowError,OSError) as error:return dict(type='developerResult',text='',error=str(error))
        elif action=='copyText':
            text=str(event.get('text',''))
            if len(text)>1024*1024:raise ValueError('Text is too large')
            subprocess.run(['wl-copy','--type','text/plain;charset=utf-8'],input=text.encode(),check=True,timeout=4)
        elif action=='add':
            self.add(values);known={x['path'] for x in self.items};wanted=[self.path(str(v)) for v in values[:256]]
            if any(p.exists() and str(p) not in known for p in wanted):raise ValueError('The tray is full of pinned files. Unpin some first.')
        elif action=='remove':self.items=[x for x in self.items if x['path'] not in values];self.save()
        elif action=='clear':self.items=[x for x in self.items if x.get('pinned')];self.save()
        elif action=='pin':
            for x in self.items:
                if x['path'] in values:x['pinned']=not x.get('pinned',False)
            self.save()
        elif action=='renameMany':
            after=self.rename_many(event);return dict(type='renamed',items=self.entries(),before=values,after=after)
        elif action=='rename':self.rename(values,str(event.get('name','')))
        elif action=='unzip':self.unpack(values)
        elif action=='folder':self.folder_copy(values,event)
        elif action=='transform':self.transform(event)
        elif action in ('presets','savePreset','removePreset'):return self.presets(event)
        elif action in ('pinClip','favoriteClip','tagClip','removeClip'):return self.clip_action(event)
        elif action=='applications':return self.applications(event)
        elif action=='applicationData':return self.application_data(event)
        elif action=='cleanupReview':return self.cleanup_review(event)
        elif action=='cleanupApply':return self.cleanup_apply(event)
        elif action=='uninstall':return self.uninstall(event)
        elif action=='share':return self.sharing(event)
        elif action=='storage':return self.storage()
        elif action=='cleanPreviews':
            folder=self.root/'previews'
            for p in folder.glob('*.png'):
                if p.is_file() and not p.is_symlink():p.unlink()
            return self.storage()
        elif action=='track':
            self.managed(values)
            for x in self.items:
                if x['path'] in values and Path(x['path']).is_dir():x['tracked']=not x.get('tracked',False);x['pinned']=True;x['seen']=visible(x['path']);x['whole']=True
            self.save()
        elif action=='scanTracked':
            arrivals=[];changed=False
            for x in list(self.items):
                if not x.get('tracked'):continue
                try:current=visible(x['path'])
                except OSError:continue
                seen=set(x.get('seen',[]))
                # Up to 0.7.17 the list ended after 2048 names: what is past them is not new.
                if x.get('whole') or len(seen)!=2048:arrivals.extend(p for p in current if p not in seen)
                changed=changed or seen!=set(current);x['seen']=current;x['whole']=True
            if arrivals:self.add(arrivals)
            elif changed:self.save()
            else:return dict(type='unchanged') # every 3 seconds: no list of the whole tray for nothing
        elif action=='archive':self.archive(values)
        elif action=='copy':
            paths=self.managed(values)
            subprocess.run(['wl-copy','--type','text/uri-list'],input=('\r\n'.join(p.as_uri() for p in paths)+'\r\n').encode(),check=True,timeout=4)
        elif action=='copyClip':
            p=self.path(event.get('path',''));folder=Path.home()/'.cache/quickshell/spotlight_clip'
            if p.parent!=folder or p.suffix not in ('.txt','.png') or p.is_symlink():raise ValueError('Unknown clipboard entry')
            try:meta=json.loads((self.root/'clipboard-meta.json').read_text())
            except (OSError,ValueError):meta={}
            mime='image/png' if p.suffix=='.png' else 'text/uri-list' if meta.get(str(p),{}).get('files') else 'text/plain;charset=utf-8'
            with p.open('rb') as f:subprocess.run(['wl-copy','--type',mime],stdin=f,check=True,timeout=4)
        elif action=='activity':
            item=event.get('activity',{});key=str(item.get('id',''))[:120]
            if not key:raise ValueError('Activity id is required')
            if item.get('remove'):self.activities.pop(key,None)
            else:
                title=str(item.get('title',''))[:160]
                if not title:raise ValueError('Activity title is required')
                ttl=float(item.get('ttl',60))
                if not math.isfinite(ttl):raise ValueError('Activity duration must be finite')
                ttl=max(1,min(3600,ttl))
                progress=item.get('progress')
                if progress is not None:
                    progress=float(progress)
                    if not math.isfinite(progress):raise ValueError('Activity progress must be finite')
                    progress=max(0,min(1,progress))
                kind=item.get('kind','task')
                if kind not in ('task','download','share','cloud','launch','stocks','sales','aiStats','breather','systemStats','deviceBattery'):kind='task'
                status=item.get('status','')
                if status not in ('active','completed','failed','paused','disconnected'):status=''
                self.activities[key]=dict(id=key,kind=kind,status=status,title=title,subtitle=str(item.get('subtitle',''))[:240],progress=progress,value=str(item.get('value',''))[:60],color=str(item.get('color','')) if re.fullmatch(r'#[0-9a-fA-F]{6}',str(item.get('color',''))) else '',expires=time.time()+ttl)
                if len(self.activities)>32:self.activities.pop(next(iter(self.activities)))
            self.activities={k:v for k,v in self.activities.items() if v['expires']>time.time()}
            return dict(type='activities',items=list(self.activities.values()))
        elif action=='convert':
            paths=self.managed(values);fmt=event.get('format','png')
            if fmt not in ('png','jpeg','webp'):raise ValueError('Unsupported image format')
            from PIL import Image
            folder=downloads();folder.mkdir(parents=True,exist_ok=True)
            for original in paths[:32]:
                with Image.open(original) as image:
                    if getattr(image,'is_animated',False):raise ValueError('Use Finder to convert animated media')
                    fd,tmp=tempfile.mkstemp(prefix=original.stem+'-',suffix='.'+fmt,dir=folder);os.close(fd)
                    try:
                        converted=opaque(image) if fmt=='jpeg' or image.mode.startswith('I') and fmt=='webp' else image
                        converted.save(tmp,format=fmt.upper(),quality=92)
                        self.add([tmp])
                    except Exception:Path(tmp).unlink(missing_ok=True);raise
        elif action=='clipboard':return dict(type='clipboard',items=self.clipboard())
        return dict(type='tray',items=self.entries())

def transform_job():
    import signal
    def cancel(*_):raise RuntimeError('Transformation cancelled')
    signal.signal(signal.SIGTERM,cancel)
    os.nice(5)
    shelf=Shelf();outputs=[]
    shelf.add=lambda values:outputs.extend(str(x) for x in values)
    try:
        event=json.loads(sys.stdin.readline());shelf.transform(event)
        print(json.dumps(dict(type='transformDone',paths=outputs)),flush=True)
    except Exception as error:
        print(json.dumps(dict(type='error',message=str(error))),flush=True)
        return 1
    return 0

def application_job():
    os.nice(5)
    try:
        shelf=Shelf();event=json.loads(sys.stdin.readline(65537))
        if event.get('action')=='applicationData':result=shelf.application_data(event)
        elif event.get('action')=='uninstall':result=shelf.uninstall(event)
        elif event.get('action')=='cleanupReview':result=shelf.cleanup_review(event)
        elif event.get('action')=='cleanupApply':result=shelf.cleanup_apply(event)
        elif event.get('action')=='cleanupSchedule':result=shelf.cleanup_schedule(event)
        elif event.get('action')=='cleanupTick':result=shelf.cleanup_tick()
        else:raise ValueError('Unknown application operation')
        print(json.dumps(result),flush=True)
    except Exception as error:
        print(json.dumps(dict(type='error',message=str(error))),flush=True);return 1
    return 0

def main():
    if '--application-job' in sys.argv:raise SystemExit(application_job())
    if '--transform-job' in sys.argv:raise SystemExit(transform_job())
    import threading
    from concurrent.futures import ThreadPoolExecutor
    lock=threading.Lock()
    def emit(event):
        line=json.dumps(event)+'\n'  # ASCII: a file name need not be UTF-8
        with lock:sys.stdout.write(line);sys.stdout.flush()
    from spotify_bridge import SpotifyBridge
    shelf=Shelf();shelf.spotify_bridge=SpotifyBridge(shelf.root);shelf.spotify_bridge.start();shelf.defer_previews=True;shelf.preview_pending=set();shelf.preview_executor=ThreadPoolExecutor(max_workers=1,thread_name_prefix='file-preview');shelf.emit_preview=emit;shelf.emit_event=emit
    def spotify_updated():
        data=shelf.spotify_bridge.queue(getattr(shelf,'queue_watch_bus',''))
        if data is not None:emit(data)
    shelf.spotify_bridge.on_update=spotify_updated
    emit(dict(type='ready',items=shelf.entries(),capabilities=shelf.capabilities()))
    queue_executor=ThreadPoolExecutor(max_workers=1,thread_name_prefix='spotify-queue-actions')
    def reorder(event):
        try:
            data=shelf.queue_action(event)
            if getattr(shelf,'queue_watch_bus','')==event.get('player'):emit(data)
            emit(dict(type='queueMoveDone',player=event.get('player')))
        except Exception as error:emit(dict(type='queueMoveDone',player=event.get('player'),error=str(error)))
    for line in sys.stdin:
        busy=False
        try:
            event=json.loads(line)
            if event.get('action')=='queueAction' and event.get('operation')=='move':
                emit(dict(type='queueMovePending',player=event.get('player')));queue_executor.submit(reorder,event);continue
            busy=event.get('action') in ('transform','archive','unzip','folder','rename')
            if busy:emit(dict(type='busy',value=True))
            response=shelf.handle(event)
        except Exception as e:response=dict(type='error',message=str(e))
        emit(response)
        if busy:emit(dict(type='busy',value=False))
if __name__=='__main__':main()
