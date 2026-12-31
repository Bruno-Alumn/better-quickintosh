"""Private stdio capture worker. Native Quickshell owns selection and annotation."""
import shutil
import json,os,sys,subprocess,tempfile,time,uuid,signal,ctypes,threading,re,colorsys,urllib.parse,math
from pathlib import Path
from datetime import datetime
from PIL import Image,ImageFilter

def interface_scale():
    try:
        value=float(os.environ.get('QT_SCALE_FACTOR','1'))
        return value if math.isfinite(value) and .75<=value<=2 else 1
    except (ValueError,TypeError):return 1

def run(args,**kwargs):
    timeout=kwargs.pop('timeout',15)
    # Worker cancellation must reap grim and its descendants too, rather than
    # leave a capture process behind while the replacement worker starts.
    with subprocess.Popen(args,start_new_session=True,**kwargs) as process:
        try:
            stdout,stderr=process.communicate(timeout=timeout)
        except BaseException:
            try:os.killpg(process.pid,signal.SIGTERM)
            except ProcessLookupError:pass
            try:process.wait(timeout=1)
            except subprocess.TimeoutExpired:
                try:os.killpg(process.pid,signal.SIGKILL)
                except ProcessLookupError:pass
                process.wait()
            raise
        result=subprocess.CompletedProcess(args,process.returncode,stdout,stderr)
        result.check_returncode()
        return result
def output(args):return run(args,stdout=subprocess.PIPE,text=True,timeout=8).stdout
def emit(kind,**data):print(json.dumps(dict(type=kind,**data)),flush=True)
def ocr_languages(wanted):
    """Those of the languages that are installed: one missing file makes tesseract fail outright."""
    wanted=[name for name in re.split(r'[+,\s]+',str(wanted or '')) if name] or ['eng']
    wanted=list(dict.fromkeys(wanted))
    try:installed=output(['tesseract','--list-langs']).split('\n')[1:]
    except (OSError,subprocess.SubprocessError):installed=[]
    installed=[name.strip() for name in installed if name.strip() and name.strip()!='osd']
    if not installed:return '+'.join(wanted)
    return '+'.join([name for name in wanted if name in installed] or (['eng'] if 'eng' in installed else installed[:1]))
def notify(title,body='',path=None):
    def worker():
        try:
            args=['notify-send','-a','Quickintosh Capture',title,body]
            if path:args[1:1]=['--action=default=Show in folder']
            result=subprocess.run(args,capture_output=True,text=True,timeout=30)
            if path and result.stdout.strip()=='default':
                subprocess.run(['busctl','--user','call','org.freedesktop.FileManager1','/org/freedesktop/FileManager1','org.freedesktop.FileManager1','ShowItems','ass','1',Path(path).as_uri(),''],capture_output=True,timeout=5)
        except (OSError,subprocess.SubprocessError):pass
    threading.Thread(target=worker,daemon=True).start()
_clipboard=None
def copy_data(path=None,text=None):
    global _clipboard
    previous=_clipboard
    args=['wl-copy','--foreground','--type','image/png' if path else 'text/plain']
    if path:
        with Path(path).open('rb') as source:_clipboard=subprocess.Popen(args,stdin=source,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    else:
        _clipboard=subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        _clipboard.stdin.write(text.encode());_clipboard.stdin.close()
    try:status=_clipboard.wait(timeout=.005)
    except subprocess.TimeoutExpired:status=None
    if status not in (None,0):raise RuntimeError('Clipboard provider failed')
    if previous and previous.poll() is None:
        previous.terminate()
        try:previous.wait(timeout=1)
        except subprocess.TimeoutExpired:previous.kill()
def copy_png(path):copy_data(path=path)
def filename(config,size,mode):
    now=datetime.now();values={'date':now.strftime('%Y-%m-%d'),'time':now.strftime('%H-%M-%S'),'datetime':now.strftime('%Y-%m-%d_%H-%M-%S'),'w':str(size[0]),'h':str(size[1]),'mode':mode}
    text=str(config.get('filenameTemplate','Screenshot_{datetime}_{w}x{h}.png'))
    for k,v in values.items():text=text.replace('{'+k+'}',v)
    text=re.sub(r'[/\\\x00-\x1f]','_',text)
    # A dot in front would hide the picture.
    text=(text[:-4] if text.lower().endswith('.png') else text).strip().lstrip('.')
    return (text.encode()[:220].decode(errors='ignore') or 'Screenshot')+'.png'
def save_png(source,config,mode,target=None):
    with Image.open(source) as image:size=image.size;image.verify()
    if target:
        target=Path(os.fsdecode(urllib.parse.unquote_to_bytes(urllib.parse.urlsplit(target).path))) if str(target).startswith('file:') else Path(target).expanduser()
        if target.suffix.lower()!='.png':target=target.with_name(target.name+'.png')
        stem=target.stem;counter=1;original=target
        while target.exists():target=original.with_name(stem+'_'+str(counter)+'.png');counter+=1
    else:
        directory=Path(config.get('directory','~/Desktop')).expanduser();directory.mkdir(parents=True,exist_ok=True)
        target=directory/filename(config,size,mode)
        stem=target.stem;counter=1
        while target.exists():target=directory/(stem+'_'+str(counter)+'.png');counter+=1
    target.parent.mkdir(parents=True,exist_ok=True)
    temp=target.with_name('.'+uuid.uuid4().hex+'.tmp') # the name itself may be as long as a name can be
    try:
        with os.fdopen(os.open(temp,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600),'wb') as dest,Path(source).open('rb') as src:
            shutil.copyfileobj(src,dest,length=1024*1024)
        temp.replace(target)
    finally:temp.unlink(missing_ok=True)
    return str(target)

def element_box(image,x,y,factor):
    """Find boundaries crossing several neighbouring scan lines around a click."""
    gray=image.convert('L')
    px=gray.load()
    x=max(0,min(gray.width-1,round(x*factor)))
    y=max(0,min(gray.height-1,round(y*factor)))
    def edge(dx,dy):
        a,b=x,y
        offsets=[(dy*i,dx*i) for i in range(-6,7,2)
                 if 0<=a+dy*i<gray.width and 0<=b+dx*i<gray.height]
        while 0<=a+dx<gray.width and 0<=b+dy<gray.height:
            if sum(abs(px[a+i,b+j]-px[a+i+dx,b+j+dy])>=18 for i,j in offsets)>len(offsets)//2:
                break
            a+=dx;b+=dy
        return (a if dx else b)+int(dx+dy>0)
    l,r,t,b=edge(-1,0),edge(1,0),edge(0,-1),edge(0,1)
    if min(r-l,b-t)<4 or (r-l,b-t)==gray.size:return None
    return dict(x=l/factor,y=t/factor,w=(r-l)/factor,h=(b-t)/factor)

def scroll_shift(old,new):
    """Verify downward motion before appending. Reject blank or ambiguous overlaps."""
    from PIL import ImageChops
    if old.size!=new.size:return None
    w,h=old.size
    if h<24:return None
    def sample(image):
        return image.convert('L').resize((min(w,64),h),Image.Resampling.BOX)
    first,last=sample(old),sample(new)
    n=first.width
    if first.tobytes()==last.tobytes():return None
    # Compare a small leading strip first. Verify the whole overlap on candidates.
    depth=max(8,h//8)
    head=last.crop((0,0,n,depth))
    def error(a,b):
        return sum(i*c for i,c in enumerate(ImageChops.difference(a,b).histogram()))/(a.width*a.height)
    candidates=[]
    for shift in range(1,h-max(12,h//5)+1):
        if error(first.crop((0,shift,n,shift+depth)),head)>4:continue
        overlap=last.crop((0,0,n,h-shift))
        if error(first.crop((0,shift,n,h)),overlap)<1.5:
            candidates.append(shift)
            if len(candidates)>1:return None
    return candidates[0] if candidates else None

class Worker:
    def __init__(self,root):self.scroll=None;self.root=Path(root);self.frame=None;self.meta=None;self.session=None;self.pins=set();self.last_pixel=(0,0,0);self.recorder=None;self.mic_recorder=None;self.record_lock=threading.Lock();self.record_output=None;self.record_config={};self.record_pidfile=Path.home()/".local/state/nixos-rice/wf-recorder.pid"
    def owned(self,path):
        path=Path(path).resolve()
        if not path.is_relative_to(self.root.resolve()) or not path.is_file():raise ValueError('Invalid capture file')
        return path
    def prune(self,keep=None):
        for path in self.root.iterdir():
            if path!=keep and path.is_file() and str(path) not in self.pins:path.unlink(missing_ok=True)
    def capture(self,request):
        config=request.get('config',{});mode=request.get('mode','region')
        self.session=uuid.uuid4().hex;path=self.root/(self.session+'.png')
        def logical(m):
            w,h=m['width'],m['height']
            if int(m.get('transform',0))%2:w,h=h,w
            return w/m.get('scale',1),h/m.get('scale',1)
        # With a single output the shell already knows the target. Freeze it
        # before querying Hyprland or cleaning up the previous session.
        target=request.get('singleOutput')
        if not target:
            monitors=json.loads(output(['hyprctl','monitors','-j']))
            cursor=json.loads(output(['hyprctl','cursorpos','-j']))
            monitor=next((m for m in monitors if m['x']<=cursor['x']<m['x']+logical(m)[0] and m['y']<=cursor['y']<m['y']+logical(m)[1]),next((m for m in monitors if m.get('focused')),monitors[0]))
            target=monitor['name']
        args=['grim','-l','1','-o',target]
        if config.get('screenshotCursor',False):args.append('-c')
        run([*args,str(path)],stderr=subprocess.PIPE)
        self.prune(keep=path)
        if mode=='fullscreen':
            # Full-display saves already have a complete PNG. Do not decode it
            # into RGB, enumerate windows, then render/encode the same pixels.
            self.frame=None;self.meta=None
            copy_png(path);saved=save_png(path,config,'fullscreen') if config.get('autoSave',False) else ''
            emit('complete',action='fullscreen',saved=saved,flash=config.get('feedback','notification')!='off',monitor=target)
            return
        if request.get('singleOutput'):
            monitors=json.loads(output(['hyprctl','monitors','-j']))
            monitor=next((m for m in monitors if m['name']==target),None)
            if not monitor:raise ValueError('Captured display disconnected')
            cursor=json.loads(output(['hyprctl','cursorpos','-j']))
        with Image.open(path) as raw:size=raw.size
        w,h=logical(monitor);ui_scale=interface_scale();w/=ui_scale;h/=ui_scale;factor=size[0]/w
        def workspace_identity(workspace):
            return workspace.get('id') or workspace.get('address') or workspace.get('name')

        clients=json.loads(output(['hyprctl','clients','-j']))
        special=workspace_identity(monitor.get('specialWorkspace') or {})
        visible_workspaces={
            workspace_identity(m.get(key) or {})
            for m in monitors for key in ('activeWorkspace','specialWorkspace')
        }
        visible_workspaces.discard(None)
        clients=sorted(clients,key=lambda c:((4000 if c.get('pinned') else 0)+(2000 if special and workspace_identity(c.get('workspace') or {})==special else 0)+(1000 if c.get('floating') else 0)-c.get('focusHistoryID',9999)),reverse=True)
        windows=[]
        for c in clients:
            if c.get('hidden') or c.get('mapped') is False or (not c.get('pinned') and workspace_identity(c.get('workspace') or {}) not in visible_workspaces):continue
            x,y=c.get('at',[0,0]);cw,ch=c.get('size',[0,0]);x=(x-monitor['x'])/ui_scale;y=(y-monitor['y'])/ui_scale;cw/=ui_scale;ch/=ui_scale;x2=min(w,x+cw);y2=min(h,y+ch);x=max(0,x);y=max(0,y)
            if x2>x and y2>y:windows.append(dict(x=x,y=y,w=x2-x,h=y2-y))
        self.meta=dict(filename=filename(config,size,'region'),session=self.session,path=str(path),exportPath=str(self.root/(self.session+'-export.png')),monitor=monitor['name'],width=w,height=h,pixelWidth=size[0],pixelHeight=size[1],factor=factor,uiScale=ui_scale,windows=windows,cursorX=(cursor['x']-monitor['x'])/ui_scale,cursorY=(cursor['y']-monitor['y'])/ui_scale)
        if mode=='recordFull':
            self.start_record([0,0,w,h],config);return
        emit('prepared',mode=mode,**self.meta)
        # Qt can display the frozen PNG while the worker decodes it for
        # sampling and cropping. Commands run serially on this same thread.
        with Image.open(path) as raw:self.frame=raw.convert('RGB')
    def edit_image(self,request):
        from PIL import ImageOps
        source=request['path'];source=os.fsdecode(urllib.parse.unquote_to_bytes(urllib.parse.urlsplit(source).path)) if str(source).startswith('file:') else source
        with Image.open(source) as original:image=ImageOps.exif_transpose(original).convert('RGBA')
        monitors=json.loads(output(['hyprctl','monitors','-j']));monitor=next((m for m in monitors if m.get('focused')),monitors[0])
        sw,sh=monitor['width']/monitor.get('scale',1),monitor['height']/monitor.get('scale',1)
        if int(monitor.get('transform',0))%2:sw,sh=sh,sw
        ui_scale=interface_scale();sw/=ui_scale;sh/=ui_scale
        fit=min(1,(sw-140)/image.width,(sh-180)/image.height);dw,dh=image.width*fit,image.height*fit;factor=max(1,min(1/fit,math.sqrt(50_000_000/(sw*sh)))) # as sharp as the picture is, within what fits in memory
        x,y=(sw-dw)/2,(sh-dh)/2
        self.prune();self.session=uuid.uuid4().hex;path=self.root/(self.session+'.png')
        self.frame=Image.new('RGB',(round(sw*factor),round(sh*factor)),'#161619');size=(round(dw*factor),round(dh*factor));corner=(round(x*factor),round(y*factor))
        if image.size!=size:image=image.resize(size,Image.Resampling.LANCZOS)
        self.frame.paste('white',(*corner,corner[0]+size[0],corner[1]+size[1])) # paper behind what is transparent
        self.frame.paste(image,corner,image);self.frame.save(path,compress_level=1)
        self.meta=dict(filename=Path(source).stem+' annotated.png',session=self.session,path=str(path),exportPath=str(self.root/(self.session+'-export.png')),monitor=monitor['name'],width=sw,height=sh,pixelWidth=self.frame.width,pixelHeight=self.frame.height,factor=factor,uiScale=ui_scale,windows=[],cursorX=sw/2,cursorY=sh/2,editSelection=dict(x=x,y=y,w=dw,h=dh))
        emit('prepared',mode='annotate',**self.meta)
    def command(self,r):
        action=r.get('action')
        if action=='prepare':return self.capture(r)
        if action=='editImage':return self.edit_image(r)
        if action=='stopRecord':threading.Thread(target=self.stop_record).start();return # a GIF takes a while
        if action=='pinFile':
            source=Path(r['path']).expanduser().resolve()
            with Image.open(source) as image:
                image.load();size=image.size
                if image.width*image.height>100_000_000:raise ValueError('Image is too large to pin')
                target=self.root/('import-'+uuid.uuid4().hex+'.png');image.convert('RGBA').save(target)
            if source.parent==Path(os.environ.get('XDG_RUNTIME_DIR','/nonexistent')) and source.name.startswith('quickintosh-camera-'):source.unlink(missing_ok=True)
            self.pins.add(str(target));emit('pinned',path=str(target),id=uuid.uuid4().hex,width=min(600,size[0]),height=min(600,size[0])*size[1]/size[0],monitor=self.meta['monitor'] if self.meta else '')
            return
        if action=='colorResult':
            rgb=self.last_pixel;h,s,v=colorsys.rgb_to_hsv(*(c/255 for c in rgb));_,l,sl=colorsys.rgb_to_hls(*(c/255 for c in rgb));hexvalue='#%02X%02X%02X'%rgb;copy_data(text=hexvalue)
            emit('result',title='Pixel color',text=f'{hexvalue}\nRGB: {rgb[0]}, {rgb[1]}, {rgb[2]}\nHSV: {h*360:.1f}°, {s*100:.1f}%, {v*100:.1f}%\nHSL: {h*360:.1f}°, {sl*100:.1f}%, {l*100:.1f}%',palette=[hexvalue]);return
        if action=='cancel':self.scroll=None;self.frame=None;self.prune();return
        if action=='unpin':
            path=self.owned(r['path']);self.pins.discard(str(path));path.unlink(missing_ok=True);return
        if action=='sample' and self.frame:
            x=max(0,min(self.frame.width-1,int(r['x'])));y=max(0,min(self.frame.height-1,int(r['y'])));rgb=self.frame.getpixel((x,y));self.last_pixel=rgb;emit('sample',x=x,y=y,rgb=list(rgb),hex='#%02X%02X%02X'%rgb);return
        if action=='text':copy_data(text=str(r.get('text','')));return
        if action=='mosaic' and self.frame:
            factor=self.meta['factor'];box=r['box'];rect=tuple(round(v*factor) for v in box);x,y,w,h=rect
            if w<1 or h<1:return
            image=self.frame.crop((x,y,x+w,y+h));block=max(2,int(r.get('block',12)*factor))
            if r.get('effect')=='blur':image=image.filter(ImageFilter.GaussianBlur(block/2))
            else:image=image.resize((max(1,w//block),max(1,h//block)),Image.Resampling.BOX).resize((w,h),Image.Resampling.NEAREST)
            path=self.root/(self.session+'-mosaic-'+str(int(r['id']))+'.png');image.save(path);emit('mosaic',id=r['id'],path=str(path),box=box);return
        if action=='record':self.start_record(r['box'],r.get('config',{}));return
        if action=='element' and self.frame and r.get('session')==self.session:
            box=element_box(self.frame,r['x'],r['y'],self.meta['factor'])
            emit('element',session=self.session,box=box)
            return
        if action=='scrollNext' and self.scroll:
            rect,last,combined=self.scroll
            path=self.root/(self.session+'-next.png')
            run(['grim','-l','1','-o',self.meta['monitor'],str(path)],stderr=subprocess.PIPE)
            with Image.open(path) as raw:
                if raw.size!=self.frame.size:raise ValueError('Display size changed')
                current=raw.crop(rect).convert('RGB')
            path.unlink()
            shift=scroll_shift(last,current)
            hint=''
            if not shift:hint='No clear overlap. Scroll less and retry.'
            elif combined.width*(combined.height+shift)>32000000 or combined.height+shift>32767:
                hint='Size limit reached. Copy to finish.'
            else:
                w,h=current.size
                result=Image.new('RGB',(w,combined.height+shift))
                result.paste(combined)
                result.paste(current.crop((0,h-shift,w,h)),(0,combined.height))
                self.scroll=(rect,current,result)
            emit('scroll',height=self.scroll[2].height,hint=hint)
            return
        if action=='scrollFinish' and self.scroll:
            source=self.root/(self.session+'-scroll.png')
            self.scroll[2].save(source,compress_level=1)
            self.scroll=None
            self.frame=None
            self.command(dict(r,action='finish',kind='copy',path=str(source)))
            return
        if action in ('finishRaw','scrollStart'):
            if self.frame is None or not self.meta:raise ValueError('No capture is available')
            box=[float(v) for v in r['box']]
            if len(box)!=4 or not all(math.isfinite(v) for v in box) or box[2]<=0 or box[3]<=0:raise ValueError('Invalid capture region')
            factor=float(self.meta['factor'])
            x=max(0,round(box[0]*factor));y=max(0,round(box[1]*factor))
            right=min(self.frame.width,round((box[0]+box[2])*factor));bottom=min(self.frame.height,round((box[1]+box[3])*factor))
            if right<=x or bottom<=y:raise ValueError('Empty capture region')
            if action=='scrollStart':
                if bottom-y<24:raise ValueError('Select a taller region to scroll')
                rect=(x,y,right,bottom)
                initial=self.frame.crop(rect)
                self.scroll=(rect,initial,initial)
                emit('scroll',height=initial.height,hint='')
                return
            if (x,y,right,bottom)==(0,0,self.frame.width,self.frame.height):source=self.owned(self.meta['path'])
            else:
                source=self.root/(self.session+'-export.png')
                self.frame.crop((x,y,right,bottom)).save(source,format='PNG',compress_level=1)
            self.command(dict(r,action='finish',path=str(source)))
            return
        if action=='finish':
            source=self.owned(r['path']);kind=r.get('kind','copy');config=r.get('config',{});saved=''
            if source.suffix.lower()=='.bmp':
                # Qt writes the uncompressed grab quickly. Encode the final
                # lossless PNG here, outside the shell's GUI/render thread.
                encoded=self.root/(self.session+'-annotated.png')
                with Image.open(source) as image:image.save(encoded,format='PNG',compress_level=1)
                source.unlink();source=encoded
            if kind=='qr':
                result=subprocess.run(['zbarimg','--quiet','--raw',str(source)],capture_output=True,text=True,timeout=10)
                if result.returncode:emit('result',title='QR / barcode',text='No readable QR code or barcode found.');return
                text=result.stdout.strip();copy_data(text=text);emit('result',title='QR / barcode',text=text);return
            if kind=='palette':
                with Image.open(source) as image:
                    image=image.convert('RGB');image.thumbnail((256,256),Image.Resampling.NEAREST);quantized=image.quantize(colors=12,method=Image.Quantize.MEDIANCUT);palette=quantized.getpalette();colors=[];picked=[]
                    for count,index in sorted(quantized.getcolors() or [],reverse=True):
                        rgb=tuple(palette[index*3:index*3+3])
                        if picked and (count < image.width*image.height*.01 or any(sum((a-b)**2 for a,b in zip(rgb,other)) < 28**2 for other in picked)):continue
                        picked.append(rgb);colors.append('#%02X%02X%02X'%rgb)
                        if len(colors)==8:break
                emit('result',title='Color palette',palette=colors,text='\n'.join(colors));return
            if kind=='lens':
                # Only reached after the explicit in-editor upload confirmation.
                response=subprocess.check_output(['curl','--fail','--silent','--show-error','--connect-timeout','10','--max-time','45','-F','files[]=@'+str(source),'https://uguu.se/upload'],text=True,timeout=50)
                data=json.loads(response);url=data.get('files',[{}])[0].get('url','');parsed=urllib.parse.urlparse(url)
                if parsed.scheme!='https' or not parsed.netloc:raise ValueError('Image upload did not return a valid HTTPS address')
                subprocess.Popen(['xdg-open','https://lens.google.com/uploadbyurl?url='+urllib.parse.quote(url,safe='')],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
                emit('complete',action='lens',saved='');return
            if kind in ('ocr','ocrReview'):
                text=output(['tesseract',str(source),'stdout','-l',ocr_languages(config.get('ocrLanguages','eng')),'--psm','6']).strip()
                if not text:emit('emptyOcr');return
                if kind=='ocrReview':emit('result',title='Text Capture',text=text);return
                copy_data(text=text);emit('complete',action='ocr',saved='');return
            if kind=='pin':self.pins.add(str(source));emit('pinned',path=str(source),id=uuid.uuid4().hex,width=r['width'],height=r['height'],monitor=self.meta['monitor']);return
            if kind in ['copy','save']:copy_png(source)
            if kind=='save' or config.get('autoSave',False):saved=save_png(source,config,'region',r.get('target') or None)
            emit('complete',action=kind,saved=saved)

    def start_record(self,box,config):
        if self.recorder and self.recorder.poll() is None:raise ValueError('A screen recording is already active')
        if self.record_lock.locked():raise ValueError('The last recording is still being saved')
        if self.record_pidfile.exists():
            # Left behind by a crash, its number can be any program's by now.
            try:other='wf-recorder' in Path('/proc',str(int(self.record_pidfile.read_text())),'comm').read_text()
            except (OSError,ValueError):other=False
            if other:raise ValueError('Another screen recorder is active')
        monitors=json.loads(output(['hyprctl','monitors','-j']));monitor=next((m for m in monitors if m['name']==self.meta['monitor']),None)
        if monitor is None:raise ValueError('Capture display is unavailable')
        ui_scale=self.meta.get('uiScale',1);x,y,w,h=[float(value)*ui_scale for value in box];geometry=f'{int(monitor["x"]+x)},{int(monitor["y"]+y)} {max(2,int(w))}x{max(2,int(h))}'
        directory=Path(config.get('videoDirectory','~/Videos/Screencasts')).expanduser();directory.mkdir(parents=True,exist_ok=True)
        name='Recording_'+datetime.now().strftime('%Y-%m-%d_%H-%M-%S')+'_'+uuid.uuid4().hex[:4]
        source=directory/('.'+name+'.mp4');self.record_output=directory/(name+('.gif' if config.get('recordFormat')=='gif' else '.mp4'));self.record_config=dict(config,source=str(source))
        args=['wf-recorder','-g',geometry,'-f',str(source)]
        if not config.get('recordCursor',True):args.append('--no-cursor')
        if config.get('recordSystemAudio'):
            args.append('--audio='+output(['pactl','get-default-sink']).strip()+'.monitor')
        elif config.get('recordMic'):args.append('--audio='+output(['pactl','get-default-source']).strip())
        if config.get('recordSystemAudio') and config.get('recordMic'):
            mic=directory/('.'+name+'-mic.wav');self.record_config['mic']=str(mic)
            self.mic_recorder=subprocess.Popen(['ffmpeg','-nostdin','-y','-f','pulse','-i',output(['pactl','get-default-source']).strip(),str(mic)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        try:self.recorder=subprocess.Popen(args,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
        except OSError:
            if self.mic_recorder:self.mic_recorder.kill();self.mic_recorder.wait();self.mic_recorder=None;mic.unlink(missing_ok=True)
            raise
        self.record_pidfile.parent.mkdir(parents=True,exist_ok=True);self.record_pidfile.write_text(str(self.recorder.pid))
        process=self.recorder;emit('recording')
        def watch():
            try:process.wait(timeout=max(3,min(3600,int(config.get('recordMaxSeconds',120)))))
            except subprocess.TimeoutExpired:pass
            if self.recorder is process:self.stop_record() # not the one that was started since
        threading.Thread(target=watch,daemon=True).start()
    def stop_record(self):
        if not self.record_lock.acquire(blocking=False):return
        try:
            process=self.recorder
            if process is None:return
            self.recorder=None
            if process.poll() is None:process.send_signal(signal.SIGINT)
            try:process.wait(timeout=8)
            except subprocess.TimeoutExpired:process.kill();process.wait()
            if self.record_pidfile.exists() and self.record_pidfile.read_text().strip()==str(process.pid):self.record_pidfile.unlink(missing_ok=True)
            if self.mic_recorder:
                if self.mic_recorder.poll() is None:self.mic_recorder.send_signal(signal.SIGINT)
                try:self.mic_recorder.wait(timeout=5)
                except subprocess.TimeoutExpired:self.mic_recorder.kill();self.mic_recorder.wait()
                self.mic_recorder=None
            try:emit('saving') # the clock stops; a GIF takes a while from here
            except OSError:pass # the shell has ended: the video is saved all the same
            settings=self.record_config;source=Path(settings['source']);target=self.record_output
            if not source.exists() or source.stat().st_size<512:raise ValueError('Screen recorder did not produce a video')
            try:self.convert(source,target,settings.get('mic'))
            except (OSError,ValueError,subprocess.SubprocessError):
                # What was recorded is there all the same: show it.
                target.unlink(missing_ok=True);target=target.with_suffix('.mp4');source.replace(target)
                if settings.get('mic') and Path(settings['mic']).exists():Path(settings['mic']).replace(target.with_name(target.stem+' microphone.wav'))
                notify('Recording saved without conversion',str(target),str(target));emit('recorded',path=str(target));return
            if settings.get('mic'):Path(settings['mic']).unlink(missing_ok=True)
            notify('Recording saved',str(target),str(target));emit('recorded',path=str(target))
        except (OSError,ValueError,subprocess.SubprocessError) as error:emit('error',message=str(error),recording=False)
        finally:self.record_lock.release()
    def convert(self,source,target,mic):
            if target.suffix=='.gif':
                run(['ffmpeg','-nostdin','-y','-i',str(source),'-filter_complex',r'fps=15,scale=min(960\,iw):-2:flags=lanczos,split[a][b];[a]palettegen[p];[b][p]paletteuse',str(target)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=180)
                source.unlink(missing_ok=True)
            elif mic:
                run(['ffmpeg','-nostdin','-y','-i',str(source),'-i',mic,'-filter_complex','[0:a][1:a]amix=inputs=2[a]','-map','0:v','-map','[a]','-c:v','copy','-c:a','aac','-movflags','+faststart',str(target)],stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=90)
                source.unlink(missing_ok=True)
            else:source.replace(target)

def main():
    signal.signal(signal.SIGTERM,lambda *_:sys.exit(0))
    parent=os.getppid();ctypes.CDLL(None).prctl(1,signal.SIGTERM,0,0,0)
    if parent==1 or os.getppid()!=parent:return
    with tempfile.TemporaryDirectory(prefix='quickintosh-shot-',dir=os.environ.get('XDG_RUNTIME_DIR')) as directory:
        worker=Worker(directory);emit('ready')
        try:
            for line in sys.stdin:
                try:worker.command(json.loads(line))
                except Exception as error:emit('error',message=str(error)[:300]) # Pillow has its own for a huge picture
        finally:
            # The end of the shell is a SIGTERM right after the end of the input: neither may cut off the video.
            signal.signal(signal.SIGTERM,signal.SIG_IGN);worker.stop_record()
            with worker.record_lock:pass
if __name__=='__main__':main()
