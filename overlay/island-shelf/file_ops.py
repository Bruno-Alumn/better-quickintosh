"""Bounded local operations. Generated outputs never overwrite input files."""
from pathlib import Path
import fcntl
import mimetypes,os,re,shutil,stat,tempfile,zipfile,json,hashlib,time,subprocess,itertools

from media_ops import MediaOperations

def keep_broken(path):
    """A damaged file counts as an empty one, and the next change writes that over it. An earlier copy stays."""
    kept=next((name for name in (f'{path}.broken'+(f'-{n}' if n>1 else '') for n in range(1,100)) if not os.path.lexists(name)),f'{path}.broken')
    try:os.replace(path,kept)
    except OSError:pass

def rename_new(src,dst):
    """Rename, never over a file that came meanwhile. FAT and exFAT have no hard links to do it with."""
    import ctypes,errno
    call=getattr(ctypes.CDLL(None,use_errno=True),'renameat2',None)
    if call:
        if call(-100,os.fsencode(src),-100,os.fsencode(dst),1)==0:return
        error=ctypes.get_errno()
        if error not in (errno.EINVAL,errno.ENOSYS):raise OSError(error,os.strerror(error))
    if os.path.lexists(dst):raise ValueError('That name already exists')
    os.rename(src,dst)

def eight(image):
    # 16 bits of grey to 8: Pillow's own way cuts off all above 255, which is nearly everything.
    return image.convert('I').point(lambda value:value*(1/257)).convert('L')

def downloads():
    """Where downloads arrive: "Descargas" on a system that was set up in Spanish."""
    home=Path.home()
    xdg=os.environ.get('XDG_CONFIG_HOME','')
    config=(Path(xdg) if xdg.startswith('/') else home/'.config')/'user-dirs.dirs'
    try:matches=re.findall(r'^\s*XDG_DOWNLOAD_DIR="((?:\\.|[^"\\\n])*)"',config.read_text(errors='surrogateescape'),re.M)
    except OSError:matches=[]
    for raw in reversed(matches):
        val=re.sub(r'\\(["\\$])',r'\1',raw)
        if val.startswith('$HOME/'):rel=val[6:]
        elif val.startswith('/'):rel=val
        else:continue
        p=(home/rel) if not rel.startswith('/') else Path(rel)
        if p!=Path('/') and p!=home:return p
    return home/'Downloads'

def opaque(image):
    # Behind what is transparent comes white, not the colour that happens to be stored there.
    if image.mode.startswith('I'):image=eight(image)
    if image.mode not in ('LA','RGBA'):return image.convert('RGB')
    from PIL import Image
    image=image.convert('RGBA');page=Image.new('RGBA',image.size,'white');page.alpha_composite(image)
    return page.convert('RGB')

class FileOperations(MediaOperations):
    def output(self,source,suffix,where='downloads'):
        folder=source.parent if where=='beside' else downloads()
        folder.mkdir(parents=True,exist_ok=True)
        fd,name=tempfile.mkstemp(prefix=source.stem+'-',suffix=suffix,dir=folder);os.close(fd)
        return Path(name)
    def rename(self,values,name):
        paths=self.managed(values)
        if len(paths)!=1:raise ValueError('Select one file to rename')
        if not name or name in ('.','..') or '/' in name or '\\' in name or len(name)>240:raise ValueError('Choose a simple file name')
        src=paths[0];dst=src.with_name(name)
        if dst.exists():raise ValueError('That name already exists')
        if src.is_file() and not src.is_symlink():rename_new(src,dst)
        elif src.is_dir():
            rename_new(src,dst)
            for item in self.items:
                child=Path(item['path'])
                if child!=src and child.is_relative_to(src):item['path']=str(dst/child.relative_to(src))

        else:raise ValueError('Unsupported file type')
        for item in self.items:
            if item['path']==str(src):item['path']=str(dst)
            # Or a watched folder takes all of its files for new ones.
            if item.get('seen'):item['seen']=[str(dst/Path(p).relative_to(src)) if Path(p).is_relative_to(src) else p for p in item['seen']]
        self.save()
    def rename_many(self,event):
        paths=self.managed(event.get('paths',[]));pattern=str(event.get('pattern','{name}-{index}{ext}'));plans=[]
        if len(paths)>256:raise ValueError('Rename at most 256 files')
        for index,path in enumerate(paths,1):
            name=pattern.replace('{name}',path.stem if path.is_file() else path.name).replace('{index}',str(index)).replace('{ext}',path.suffix if path.is_file() else '')
            if not name or name in ('.','..') or '/' in name or '\\' in name or len(name)>240:raise ValueError('Choose a simple file name pattern')
            target=path.with_name(name)
            if target!=path and target.exists():raise ValueError('A destination name already exists: '+name)
            plans.append((path,target))
        if len({str(dst) for _,dst in plans})!=len(plans):raise ValueError('Use {index} to make each name unique')
        done=[]
        try:
            for src,dst in plans:
                if src==dst:continue
                self.rename([str(src)],dst.name);done.append((src,dst))
        except BaseException:
            for src,dst in reversed(done):self.rename([str(dst)],src.name)
            raise
        return [str(dst) for _,dst in plans]
    def unpack(self,values):
        outputs=[]
        for src in self.managed(values):
            if not zipfile.is_zipfile(src):raise ValueError('Choose a ZIP archive')
            with zipfile.ZipFile(src) as archive:
                entries=archive.infolist()
                if len(entries)>10000 or sum(x.file_size for x in entries)>2*1024**3:raise ValueError('Archive is too large')
                links=[x for x in entries if stat.S_ISLNK(x.external_attr>>16)]
                for item in entries:
                    p=Path(item.filename)
                    if p.is_absolute() or '..' in p.parts or '\\' in item.filename:raise ValueError('Archive contains an unsafe path')
                folder=Path(tempfile.mkdtemp(prefix=src.stem+'-',dir=src.parent))
                try:
                    archive.extractall(folder,[x for x in entries if x not in links])
                    # Links last, so that nothing is written through one, and only to what is in the folder.
                    for item in links:
                        link=folder/item.filename;leads=os.fsdecode(archive.read(item))
                        if os.path.isabs(leads) or not Path(os.path.normpath(link.parent/leads)).is_relative_to(folder) or not link.parent.resolve().is_relative_to(folder.resolve()):
                            raise ValueError('Archive contains an unsafe path')
                        link.parent.mkdir(parents=True,exist_ok=True)
                        os.symlink(leads,link)
                    # And through one another: "a/../x" is somewhere else when a is a link.
                    if any(not (folder/x.filename).resolve().is_relative_to(folder.resolve()) for x in links):raise ValueError('Archive contains an unsafe path')
                except Exception:shutil.rmtree(folder);raise
                outputs.append(str(folder))
        self.add(outputs)
    def folder_copy(self,values,event):
        sources=self.managed(values)
        target=self.path(event.get('target','')) if event.get('target') else None
        allowed={x['path'] for x in self.items}
        if target:
            if str(target) not in allowed or not target.is_dir() or target.is_symlink():raise ValueError('Choose a folder in the tray')
        total=0
        folder=downloads()
        for src in sources:
            if src.is_symlink():raise ValueError('Copy symbolic links in Finder')
            if (target or folder).is_relative_to(src):raise ValueError('Cannot copy a folder into itself')
            files=[src] if src.is_file() else list(itertools.islice(src.rglob('*'),10001))
            if len(files)>10000:raise ValueError('Selection is too large')
            for p in files:
                if p.is_symlink():raise ValueError('Copy folders containing links in Finder')
                if p.is_file():total+=p.stat().st_size
            if total>2*1024**3:raise ValueError('Selection is too large')
        own=not target
        if own:
            folder.mkdir(parents=True,exist_ok=True)
            target=Path(tempfile.mkdtemp(prefix='Quickintosh-folder-',dir=folder))
        made=[]
        try:
            for src in sources:
                if (target/src.name).exists():raise ValueError('A destination file already exists: '+src.name)
            for src in sources:
                dest=target/src.name
                if src.is_dir():
                    dest.mkdir();made.append(dest);shutil.copytree(src,dest,symlinks=False,dirs_exist_ok=True)
                else:
                    with src.open('rb') as a,dest.open('xb') as b:made.append(dest);shutil.copyfileobj(a,b)
                    shutil.copystat(src,dest)
        except BaseException:
            # Half of the files look like all of them.
            for dest in made:shutil.rmtree(dest,ignore_errors=True) if dest.is_dir() else dest.unlink(missing_ok=True)
            if own:shutil.rmtree(target,ignore_errors=True)
            raise
        self.add([str(target)])
    def dimensions(self,p,mime):
        if not mime.startswith('image/') or p.stat().st_size>100*1024**2:return ''
        try:
            from PIL import Image
            with Image.open(p) as image:return f'{image.width}×{image.height}'
        except Exception:return ''
    def text_preview(self,p,mime):
        if not mime.startswith('text/') or not p.is_file():return ''
        try:
            with p.open(errors='replace') as f:return f.read(600)
        except OSError:return ''
    def thumbnail(self,p,mime):
        if not getattr(self,'defer_previews',False):return self.make_thumbnail(p,mime)
        if not p.is_file() or not (mime.startswith(('image/','video/')) or mime=='application/pdf'):return ''
        key=hashlib.sha256(os.fsencode(str(p)+str(p.stat().st_mtime_ns))).hexdigest();out=self.root/'previews'/(key+'.png')
        if out.exists():return out.as_uri()
        if key not in self.preview_pending:
            self.preview_pending.add(key)
            def prepare():
                preview=self.make_thumbnail(p,mime)
                if preview:
                    # The on-disk thumbnail is now the ready cache. Keep only
                    # outstanding jobs here, not every successful file/version.
                    # Failed jobs retain the existing suppression policy.
                    self.preview_pending.discard(key)
                    self.emit_preview(dict(type='preview',path=str(p),preview=preview))
            self.preview_executor.submit(prepare)
        return ''
    def make_thumbnail(self,p,mime):
        cache=self.root/'previews';cache.mkdir(exist_ok=True)
        if not p.is_file() or p.stat().st_size>100*1024**2:return ''
        key=hashlib.sha256(os.fsencode(str(p)+str(p.stat().st_mtime_ns))).hexdigest()
        out=cache/(key+'.png')
        if out.exists():return out.as_uri()
        try:
            if mime.startswith('image/'):
                from PIL import Image,ImageOps
                with Image.open(p) as im:
                    im=ImageOps.exif_transpose(im);im.thumbnail((256,220));im.convert('RGBA').save(out)
            elif mime.startswith('video/'):
                subprocess.run(['ffmpeg','-v','error','-nostdin','-y','-threads','1','-i',str(p),'-frames:v','1','-vf','scale=256:220:force_original_aspect_ratio=decrease','-threads','1',str(out)],capture_output=True,timeout=10,check=True)
            elif mime=='application/pdf' and shutil.which('pdftoppm'):
                subprocess.run(['pdftoppm','-f','1','-singlefile','-scale-to','256','-png',str(p),str(out.with_suffix(''))],capture_output=True,timeout=8,check=True)
            elif mime.startswith('text/') and p.stat().st_size<1000000:
                # Preserve document meaning: actual text is shown by the QML card.
                return ''
            else:return ''
            return out.as_uri()
        except Exception:return ''
    def transform(self,event):
        paths=self.managed(event.get('paths',[]));op=event.get('operation','compress');fmt=event.get('format','automatic');quality=int(event.get('quality',72));side=int(event.get('side',0))
        if not 1<=quality<=100 or side<0 or side>16000:raise ValueError('Invalid image quality or size')
        if op=='zip':return self.archive(event['paths'])
        if op=='unzip':return self.unpack(event['paths'])
        if op not in ['compress','convert','resize','rotate','metadata','pdf','background','split']:raise ValueError('Unsupported transformation')
        if not paths:raise ValueError('Select files to transform')
        videos=[p for p in paths if (mimetypes.guess_type(str(p))[0] or '').startswith('video/')]
        others=[p for p in paths if p not in videos]
        if videos and others and op in ('compress','convert','resize','rotate','metadata'):
            # Each kind by its own tool, in a format that it has.
            def some(chosen,formats):return dict(event,paths=[str(p) for p in chosen],format=fmt if fmt in formats else 'automatic')
            # The quick ones first: one that cannot be read is not found out after minutes of video.
            return self.transform(some(others,('png','jpeg','webp')))+self.transform(some(videos,('mp4','webm','mkv','gif')))
        if videos:return self.video_transform(paths,event)
        if all(p.suffix.lower()=='.pdf' for p in paths) or (op=='pdf' and any(p.suffix.lower()=='.pdf' for p in paths)):return self.pdf_transform(paths,event)
        if op=='background':return self.remove_background(paths,event)
        from PIL import Image,ImageOps
        if len(paths)>32:raise ValueError('Choose at most 32 images')
        if fmt not in ['automatic','png','jpeg','webp']:raise ValueError('Unsupported image format')
        outputs=[];pages=[]
        try:
            for src in paths:
                with Image.open(src) as original:
                    if getattr(original,'is_animated',False):raise ValueError('Animated images must be converted separately')
                    im=ImageOps.exif_transpose(original).copy()
                # A palette or a single colour can be transparent too.
                if 'transparency' in im.info and im.mode in ('1','L','P','RGB'):im=im.convert('RGBA')
                info=dict(im.info);profile=info.get('icc_profile') or b''
                if side:im.thumbnail((side,side),Image.Resampling.LANCZOS)
                if op=='rotate':im=im.rotate(-90,expand=True)
                if op=='pdf':pages.append(opaque(im));continue
                targetfmt=fmt if fmt!='automatic' else ('png' if im.mode in ('RGBA','LA') else 'jpeg')
                dst=self.output(src,'.'+targetfmt,event.get('destination','downloads'))
                try:
                    if targetfmt=='jpeg':im=opaque(im)
                    elif targetfmt=='webp' and im.mode.startswith('I'):im=eight(im)
                    elif im.mode not in ('1','L','LA','I','I;16','P','RGB','RGBA'):im=im.convert('RGB')
                    im.info.clear()
                    kwargs={'quality':quality,'optimize':True} if targetfmt!='png' else {'optimize':True}
                    if targetfmt=='jpeg':kwargs['progressive']=True
                    if op!='metadata' and not event.get('stripMetadata',True):
                        kwargs.update((key,info[key]) for key in ('exif','comment') if info.get(key))
                    # Not metadata: without it the colours are other ones. One for CMYK or grey does not fit RGB.
                    if profile[16:20]==(b'GRAY' if targetfmt=='png' and im.mode in ('1','L','LA','I','I;16') else b'RGB '):kwargs['icc_profile']=profile
                    target=int(event.get('targetBytes',0))
                    if target<0 or target>2*1024**3:raise ValueError('Choose a valid target file size')
                    im.save(dst,format=targetfmt.upper(),**kwargs)
                    if target and targetfmt!='png':
                        for attempt in range(8):
                            if dst.stat().st_size<=target:break
                            kwargs['quality']=max(12,int(kwargs['quality']*.78))
                            if attempt>=4:im.thumbnail((max(1,int(im.width*.8)),max(1,int(im.height*.8))),Image.Resampling.LANCZOS)
                            im.save(dst,format=targetfmt.upper(),**kwargs)
                        if dst.stat().st_size>target:raise ValueError('Cannot reach this size without excessive quality loss')
                    elif target and dst.stat().st_size>target:raise ValueError('Choose JPEG or WebP for size-based compression')
                    outputs.append(str(dst))
                except Exception:dst.unlink(missing_ok=True);raise
            if pages:
                dst=self.output(paths[0],'.pdf',event.get('destination','downloads'))
                try:pages[0].save(dst,format='PDF',save_all=True,append_images=pages[1:]);outputs.append(str(dst))
                except Exception:dst.unlink(missing_ok=True);raise
            self.add(outputs)
            return outputs
        finally:
            for im in pages:im.close()
    def clip_action(self,event):
        with (self.root/"clipboard-meta.lock").open("a") as lock:
            fcntl.flock(lock,fcntl.LOCK_EX)
            return self._clip_action(event)

    def _clip_action(self,event):
        path=self.path(event.get('path',''));folder=Path.home()/'.cache/quickshell/spotlight_clip'
        if path.parent!=folder or path.is_symlink() or path.suffix not in ('.png','.txt'):raise ValueError('Unknown clipboard entry')
        meta=self.root/'clipboard-meta.json'
        try:data=json.loads(meta.read_text())
        except OSError:data={}
        except ValueError:keep_broken(meta);data={}
        if not isinstance(data,dict):data={}
        if event['action'] in ('pinClip','favoriteClip','tagClip'):
            if not path.is_file():raise ValueError('Clipboard entry is no longer available')
            d=data.get(str(path),{});d=d if isinstance(d,dict) else {}
            if event['action']=='tagClip':
                tags=event.get('tags',[])
                if not isinstance(tags,list) or len(tags)>8 or any(not isinstance(tag,str) or len(tag.strip())>32 or any(ord(c)<32 for c in tag) for tag in tags):raise ValueError('Use up to eight tags of at most 32 characters')
                d['tags']=list(dict.fromkeys(tag.strip() for tag in tags if tag.strip()))
            else:
                key='pinned' if event['action']=='pinClip' else 'favorite'
                d[key]=not d.get(key,False)
            data[str(path)]=d
        elif event['action']=='removeClip':path.unlink(missing_ok=True);data.pop(str(path),None)
        fd,tmp=tempfile.mkstemp(dir=self.root,prefix='.clipboard-meta-')
        try:
            with os.fdopen(fd,'w') as stream:json.dump(data,stream,ensure_ascii=False)
            Path(tmp).replace(meta)
        finally:Path(tmp).unlink(missing_ok=True)
        return dict(type='clipboard',items=self.clipboard())
    def storage(self):
        s=shutil.disk_usage(Path.home());cache=self.root/'previews';size=sum(p.stat().st_size for p in cache.glob('*.png') if p.is_file() and not p.is_symlink()) if cache.exists() else 0
        return dict(type='storage',total=s.total,used=s.used,free=s.free,cache=size)
