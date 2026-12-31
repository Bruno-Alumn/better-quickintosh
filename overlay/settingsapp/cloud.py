"""Quickintosh managed cloud drives. rclone owns provider protocols and authentication.

Credentials use a separate 0600 rclone config per drive, never Settings preferences,
command arguments, public status JSON or the general-purpose rclone config.
"""
from __future__ import annotations
import argparse
import atexit
import configparser
from contextlib import contextmanager
import fcntl
from functools import lru_cache
import http.client
import json
import os
from pathlib import Path
import re
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import threading
import time
from urllib.parse import urlparse
import uuid

RCLONE = os.environ.get('QUICKINTOSH_RCLONE', '/nix/store/gjajpawbaz5dm83m5ajn8qcyyfpb5r3k-rclone-1.75.0/bin/rclone')
FUSERMOUNT = os.environ.get('QUICKINTOSH_FUSERMOUNT', '/nix/store/f3j3ci5ar6abz7csi25yg7v9ksywcd82-fuse-3.18.2-bin/bin/fusermount3')
CLOUD_COMMAND = os.environ.get('QUICKINTOSH_CLOUD_COMMAND', '/nix/store/3501mynshx86yqb1n7gqwi4xrj2c0ny2-quickintosh-cloud/bin/quickintosh-cloud')
HOME = Path.home()
CONFIG = Path(os.environ.get('XDG_CONFIG_HOME', HOME/'.config'))/'quickintosh/cloud'
STATE = Path(os.environ.get('XDG_STATE_HOME', HOME/'.local/state'))/'quickintosh/cloud'
CACHE = Path(os.environ.get('XDG_CACHE_HOME', HOME/'.cache'))/'quickintosh/cloud'
RUNTIME = Path(os.environ.get('XDG_RUNTIME_DIR', f'/run/user/{os.getuid()}'))/'quickintosh-cloud'
REGISTRY = CONFIG/'accounts.json'

class CloudError(Exception):
    """Only stable, localizable codes cross the Settings IPC boundary."""
    def __init__(self, code='cloud_connection_failed'): self.code=code;super().__init__(code)


def private_dir(path):
    path.mkdir(parents=True,exist_ok=True,mode=0o700)
    if path.is_symlink() or not path.is_dir() or path.stat().st_uid!=os.getuid():raise CloudError('cloud_permissions')
    path.chmod(0o700)
    return path


def atomic_json(path, data):
    private_dir(path.parent)
    fd,name=tempfile.mkstemp(dir=path.parent,prefix='.write-')
    try:
        with os.fdopen(fd,'w') as stream:json.dump(data,stream,ensure_ascii=False);stream.flush();os.fsync(stream.fileno())
        os.chmod(name,0o600);os.replace(name,path)
    finally:
        Path(name).unlink(missing_ok=True)


def read_json(path, default=None):
    try:return json.loads(path.read_text())
    except (OSError,ValueError):return {} if default is None else default


@contextmanager
def registry_lock():
    private_dir(CONFIG)
    with (CONFIG/'.lock').open('a') as lock:
        os.chmod(lock.name,0o600);fcntl.flock(lock,fcntl.LOCK_EX)
        yield


def clean_env():
    return {k:v for k,v in os.environ.items() if not k.startswith('RCLONE_')}


def run(args,timeout=10,check=True,**kwargs):
    try:
        result=subprocess.run(list(map(str,args)),capture_output=True,text=True,timeout=timeout,env=clean_env(),**kwargs)
    except (OSError,subprocess.TimeoutExpired):raise CloudError('cloud_service_unavailable') from None
    if check and result.returncode:raise CloudError('cloud_connection_failed')
    return result


def account_id(value):
    if not re.fullmatch(r'[0-9a-f]{32}',str(value)):raise CloudError('cloud_invalid_drive')
    return str(value)


def accounts():
    data=read_json(REGISTRY,{'version':1,'accounts':[]})
    return data.get('accounts',[]) if data.get('version')==1 else []


def account(value):
    ident=account_id(value)
    for item in accounts():
        if item['id']==ident:return item
    raise CloudError('cloud_invalid_drive')


def config_path(ident):return CONFIG/'remotes'/(account_id(ident)+'.conf')
def cache_path(ident):return CACHE/account_id(ident)
def mount_socket(ident):return RUNTIME/('m-'+account_id(ident)[:20]+'.sock')
def unit_name(ident):return 'quickintosh-cloud-'+account_id(ident)+'.service'


def mounted_paths():
    """Never stat a FUSE path: unavailable networks must not freeze Settings."""
    try:
        return {re.sub(r'\\([0-7]{3})',lambda m:chr(int(m[1],8)),line.split()[4]) for line in Path('/proc/self/mountinfo').read_text().splitlines()}
    except OSError:return set()


class UnixHTTP(http.client.HTTPConnection):
    def __init__(self,path,timeout=3):super().__init__('localhost',timeout=timeout);self.socket_path=str(path)
    def connect(self):
        self.sock=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM);self.sock.settimeout(self.timeout);self.sock.connect(self.socket_path)


def rc(path,method,data=None,timeout=3):
    client=UnixHTTP(path,timeout)
    try:
        client.request('POST','/'+method,json.dumps(data or {}),{'Content-Type':'application/json'})
        response=client.getresponse();body=json.loads(response.read())
        if response.status>=400:raise CloudError('cloud_connection_failed')
        return body
    except (OSError,ValueError,http.client.HTTPException):raise CloudError('cloud_service_unavailable') from None
    finally:client.close()


# Provider aliases describe UX, not reimplemented provider protocols.
CURATED=[
 ('google-drive','Google Drive','drive',{'scope':'drive'},'folder-gdrive',['client_id','client_secret']),
 ('onedrive','Microsoft OneDrive','onedrive',{},'folder-cloud',[]),
 ('dropbox','Dropbox','dropbox',{},'folder-dropbox',[]),
 ('icloud','iCloud Drive','iclouddrive',{},'folder-cloud',['apple_id','password','region']),
 ('box','Box','box',{},'folder-cloud',[]),
 ('pcloud','pCloud','pcloud',{},'folder-cloud',['hostname']),
 ('nextcloud','Nextcloud','webdav',{'vendor':'nextcloud'},'folder-cloud',['url','user','pass']),
 ('webdav','WebDAV','webdav',{},'folder-remote',['url','vendor','user','pass']),
 ('s3','S3 Compatible Storage','s3',{},'folder-remote',['provider','env_auth','access_key_id','secret_access_key','region','endpoint']),
 ('b2','Backblaze B2','b2',{},'folder-cloud',['account','key']),
 ('sftp','SFTP','sftp',{},'folder-remote',['host','user','port','pass','key_file','known_hosts_file']),
 ('smb','SMB','smb',{},'folder-remote',['host','user','pass','domain']),
]
BROWSER_TYPES={'drive','onedrive','dropbox','box','pcloud','gphotos','googlephotos','jottacloud','zoho','yandex','fichier','sugarsync'}
INTERNAL={'client_id','client_secret','token','refresh_token','trust_token','cookies','auth_session','encoding','description','config_version'}
LABELS={'client_id':'OAuth Client ID','client_secret':'OAuth Client Secret','config_shared_client_id':'Connection Method','config_change_team_drive':'Shared Drive','apple_id':'Apple Account','password':'Password','pass':'Password','url':'Server Address','user':'Username','host':'Server','port':'Port','vendor':'Server Type','provider':'Provider','env_auth':'Use Environment Credentials','access_key_id':'Access Key ID','secret_access_key':'Secret Access Key','region':'Region','endpoint':'Endpoint','account':'Account ID','key':'Application Key','key_file':'Private Key File','known_hosts_file':'Known Hosts File','domain':'Domain','hostname':'Region','config_2fa_phone':'Phone Number','config_2fa':'Verification Code','config_2fa_sms':'Verification Code','config_verification_code':'Verification Code','config_token':'Authorization Token','config_driveid':'Drive','config_type':'Drive Type','config_team_drive':'Shared Drive','config_team_drive_id':'Shared Drive','config_choose_type':'Account Type','config_site_url':'Site Address'}


def option_view(option):
    name=option['Name'];secret=bool(option.get('IsPassword') or name in {'config_2fa','config_2fa_sms','config_verification_code','config_token','client_secret','secret_access_key','key'}
        # rclone calls these sensitive, not a password: it does not obscure them, but they are nobody's to see either.
        or option.get('Sensitive') and re.search(r'secret|token|pass|credential|key$|key_pem|access_grant|sas_url|connection_string|cookie',name))
    default=option.get('Default','')
    if default is None:default=''
    if isinstance(default,bool):default='true' if default else 'false'
    examples=[{'value':str(v['Value']),'label':str(v.get('Help') or v['Value']).split('\n')[0]} for v in option.get('Examples',[]) or []]
    if name=='config_shared_client_id':examples=[{'value':'false','label':'Use My Own OAuth Application'},{'value':'true','label':'Use the Shared rclone Connection'}]
    elif option.get('Type')=='bool':
        examples=[dict(v,label='Yes' if v['value']=='true' else 'No') if v['value'] in {'true','false'} else v for v in examples]
    return {'name':name,'label':LABELS.get(name,name.replace('_',' ').capitalize()),'secret':secret,'required':bool(option.get('Required')),
            'type':option.get('Type','string'),'default':'' if secret else str(default),'examples':examples,'exclusive':bool(option.get('Exclusive')),'help':str(option.get('Help') or '')[:1600]}


@lru_cache(maxsize=1)
def providers():
    raw=json.loads(run([RCLONE,'config','providers','--config','/dev/null'],timeout=15).stdout)
    raw=raw.get('providers',[]) if isinstance(raw,dict) else raw
    by_type={v['Name']:v for v in raw if not v.get('Hide')}
    result=[]
    for ident,label,kind,defaults,icon,names in CURATED:
        if kind not in by_type:continue
        options={o['Name']:o for o in by_type[kind].get('Options',[])}
        fields=[dict(option_view(options[name]),advanced=name in {'client_id','client_secret','known_hosts_file','key_file','region','endpoint'}) for name in names if name in options]
        if kind=='s3':
            for field in fields:
                if field['name']=='provider':field['required']=True
        result.append({'id':ident,'name':label,'type':kind,'defaults':defaults,'icon':icon,'browser':kind in BROWSER_TYPES,'fields':fields,'primary':True})
    known={p['type'] for p in result}
    for kind,meta in sorted(by_type.items()):
        if kind in known or kind in {'alias','chunker','combine','compress','crypt','hasher','local','memory','union'}:continue
        fields=[option_view(o) for o in meta.get('Options',[]) if not o.get('Advanced') and not o.get('Hide') and o['Name'] not in INTERNAL]
        result.append({'id':'rclone-'+kind,'name':meta.get('Description') or kind,'type':kind,'defaults':{},'icon':'folder-cloud','browser':kind in BROWSER_TYPES,'fields':fields,'primary':False})
    return result


def systemd_available():
    if os.environ.get('QUICKINTOSH_CLOUD_NO_SYSTEMD')=='1':return False
    try:return run(['systemctl','--user','show-environment'],timeout=2,check=False).returncode==0
    except CloudError:return False


def launcher():
    """Stable entry point follows package updates; old store paths are not embedded in units."""
    target=HOME/'.local/share/quickintosh/cloud/runner';private_dir(target.parent)
    command=Path(CLOUD_COMMAND)
    if not command.is_absolute() or not command.is_file():raise CloudError('cloud_service_unavailable')
    # A user-profile command is preferred because it is advanced atomically by updates.
    stable=HOME/'.local/bin/quickintosh-cloud'
    candidates=[stable,Path('/run/current-system/sw/bin/quickintosh-cloud'),HOME/'.nix-profile/bin/quickintosh-cloud']
    source=next((p for p in candidates if p.is_file()),command)
    import shlex
    script='#!/bin/sh\nexec '+shlex.quote(str(source))+' "$@"\n'
    fd,name=tempfile.mkstemp(dir=target.parent)
    with os.fdopen(fd,'w') as stream:stream.write(script)
    os.chmod(name,0o700);os.replace(name,target)
    return target


def systemd_quote(value):return '"'+str(value).replace('\\','\\\\').replace('"','\\"').replace('%','%%')+'"'


def install_service(item):
    ident=account_id(item['id']);runner=launcher()
    if not systemd_available():
        autostart=Path(os.environ.get('XDG_CONFIG_HOME',HOME/'.config'))/'autostart/quickintosh-cloud.desktop'
        autostart.parent.mkdir(parents=True,exist_ok=True)
        autostart.write_text('[Desktop Entry]\nType=Application\nName=Quickintosh Cloud Drives\nExec='+systemd_quote(runner)+' restore\nNoDisplay=true\nX-GNOME-Autostart-enabled=true\n')
        start_fallback(item)
        return
    directory=Path(os.environ.get('XDG_CONFIG_HOME',HOME/'.config'))/'systemd/user';directory.mkdir(parents=True,exist_ok=True)
    unit=directory/unit_name(ident)
    unit.write_text('[Unit]\nDescription=Quickintosh cloud drive\nAfter=network-online.target\nStartLimitIntervalSec=0\n\n[Service]\nType=notify\nNotifyAccess=all\nExecStart='+systemd_quote(runner)+' mount '+ident+'\nExecStopPost='+systemd_quote(runner)+' cleanup '+ident+'\nRestart=on-failure\nRestartSec=15\nTimeoutStartSec=90\nTimeoutStopSec=15\nKillSignal=SIGTERM\nUMask=0077\n\n[Install]\nWantedBy=default.target\n')
    unit.chmod(0o600)
    run(['systemctl','--user','daemon-reload'])
    run(['systemctl','--user','enable','--now','--no-block',unit.name])


def bookmark(item,remove=False):
    path=Path(os.environ.get('XDG_CONFIG_HOME',HOME/'.config'))/'gtk-3.0/bookmarks';path.parent.mkdir(parents=True,exist_ok=True)
    uri=Path(item['mount']).as_uri();line=uri+' '+item['name']
    try:lines=path.read_text().splitlines()
    except FileNotFoundError:lines=[]
    existing=[v for v in lines if v.split(' ',1)[0]==uri]
    if remove:lines=[v for v in lines if v.split(' ',1)[0]!=uri]
    elif not existing:lines.append(line)
    else:lines=[line if v.split(' ',1)[0]==uri else v for v in lines]
    fd,tmp=tempfile.mkstemp(dir=path.parent)
    with os.fdopen(fd,'w') as stream:stream.write('\n'.join(lines)+('\n' if lines else ''))
    os.replace(tmp,path)


def dirty_cache(ident):
    """Retain unsent writes even if rclone stopped before its RC socket became available."""
    metadata=cache_path(ident)/'vfsMeta'
    if not metadata.exists():return False
    for path in metadata.rglob('*'):
        if path.is_file():
            try:data=json.loads(path.read_text())
            except (OSError,ValueError):return True
            if not isinstance(data,dict) or data.get('Dirty'):return True
    return False


def pending_stats(item):
    try:
        stats=rc(mount_socket(item['id']),'vfs/stats',timeout=.6);cache=stats.get('diskCache',{})
        return int(cache.get('uploadsQueued',0))+int(cache.get('uploadsInProgress',0)),int(cache.get('bytesUsed',0))
    except CloudError:
        return (-1 if item['mount'] in mounted_paths() else (1 if dirty_cache(item['id']) else 0)),0


def _stop_mount(item,preserve_cache=False):
    pending,_=pending_stats(item)
    if not preserve_cache and (pending!=0 or dirty_cache(item['id'])):raise CloudError('cloud_uploads_pending')
    if item['mount'] in mounted_paths():
        result=run([fuse_helper(),'-u',item['mount']],timeout=8,check=False)
        if result.returncode:raise CloudError('cloud_drive_busy')
    if systemd_available():run(['systemctl','--user','stop',unit_name(item['id'])],timeout=20,check=False)
    else:stop_fallback(item['id'])


def disconnect(ident):
    with registry_lock():
        item=account(ident);_stop_mount(item)
        if systemd_available():
            run(['systemctl','--user','disable',unit_name(ident)],check=False)
            directory=Path(os.environ.get('XDG_CONFIG_HOME',HOME/'.config'))/'systemd/user'
            (directory/unit_name(ident)).unlink(missing_ok=True);run(['systemctl','--user','daemon-reload'],check=False)
        bookmark(item,remove=True)
        atomic_json(REGISTRY,{'version':1,'accounts':[v for v in accounts() if v['id']!=ident]})
        config_path(ident).unlink(missing_ok=True)
        for backup in (CONFIG/'remotes').glob(ident+'.conf.old*'):backup.unlink(missing_ok=True)
        # Cache is removed only after proving no queued writes exist.
        shutil.rmtree(cache_path(ident),ignore_errors=True)
        point=Path(item['mount'])
        try:point.chmod(0o700);point.rmdir()
        except OSError:pass  # Never delete user-created local files.
    return {'disconnected':True}


def fuse_helper():
    for candidate in ['/run/wrappers/bin/fusermount3','/usr/bin/fusermount3',FUSERMOUNT,shutil.which('fusermount3'),shutil.which('fusermount')]:
        if candidate and Path(candidate).is_file():return candidate
    raise CloudError('cloud_fuse_unavailable')


def connection_fields(item,catalog):
    parser=configparser.RawConfigParser(interpolation=None)
    try:parser.read(config_path(item['id']))
    except (OSError,configparser.Error):return {},[]
    provider=next((v for v in catalog if v['id']==item['provider']),None)
    values={};saved=[]
    for field in (provider or {}).get('fields',[]):
        value=parser.get('cloud',field['name'],fallback='')
        if field['secret']:
            if value:saved.append(field['name'])
        elif value:values[field['name']]=value
    return values,saved


def runtime_state():
    private_dir(CONFIG);private_dir(STATE);private_dir(RUNTIME)
    mounts=mounted_paths();result=[]
    try:catalog=providers()
    except CloudError:catalog=[]
    for saved in accounts():
        item=dict(saved);connected=item['mount'] in mounts
        item['formDefaults'],item['savedSecrets']=connection_fields(item,catalog)
        item['status']='connected' if connected else 'reconnecting'
        item['pendingUploads'],item['cacheBytes']=pending_stats(item) if connected else (0,0)
        marker=read_json(STATE/(item['id']+'.status'))
        if not connected and marker.get('error'):item['status']='error';item['error']=marker['error']
        result.append(item)
    return {'accounts':result,'providers':catalog,'fuse':os.access('/dev/fuse',os.R_OK | os.W_OK),'available':bool(shutil.which(RCLONE) or Path(RCLONE).is_file())}


class AuthSession:
    def __init__(self, provider, name, values, settings, existing=None):
        self.id=uuid.uuid4().hex;self.provider=provider;self.name=name;self.settings=settings;self.existing=existing
        self.phase='working';self.question=None;self.job=None;self.state='';self.error='';self.auth_url='';self.created=time.monotonic()
        private_dir(STATE/'pending');private_dir(RUNTIME)
        self.folder=Path(tempfile.mkdtemp(prefix='auth-',dir=STATE/'pending'));self.config=self.folder/'rclone.conf';self.socket=RUNTIME/('a-'+self.id[:20]+'.sock')
        if existing:shutil.copyfile(config_path(existing['id']),self.config)
        else:self.config.touch(mode=0o600)
        self.config.chmod(0o600)
        self.log=self.folder/'auth.log';self.log.touch(mode=0o600)
        read_fd,self.guard_writefd=os.pipe2(os.O_CLOEXEC)
        try:
            self.process=subprocess.Popen([sys.executable,str(Path(__file__).with_name('auth_guard.py')),'--watch-fd',str(read_fd),'--folder',str(self.folder),'--socket',str(self.socket),'--',*[RCLONE,'rcd','--config',str(self.config),'--rc-addr',str(self.socket),'--rc-no-auth','--rc-job-expire-duration','2m','--log-file',str(self.log),'--log-level','NOTICE']],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,env=clean_env(),pass_fds=(read_fd,),start_new_session=True)
        except OSError:
            self.close();raise CloudError('cloud_service_unavailable') from None
        finally:os.close(read_fd)
        for _ in range(80):
            if self.process.poll() is not None:self.close();raise CloudError('cloud_service_unavailable')
            if self.socket.exists():
                self.socket.chmod(0o600)
                try:rc(self.socket,'core/version');break
                except CloudError:pass
            time.sleep(.05)
        else:self.close();raise CloudError('cloud_service_unavailable')
        parameters=dict(provider['defaults']);parameters.update(values);parameters['config_auth_no_browser']='true'
        if existing:parameters['config_refresh_token']='true'
        self.submit('config/update' if existing else 'config/create',{'name':'cloud','type':provider['type'],'parameters':parameters,'opt':{'nonInteractive':True,'obscure':True}},'working')

    def submit(self,method,data,phase):
        result=rc(self.socket,method,dict(data,_async=True));self.job=result['jobid'];self.phase=phase;self.question=None;self.error=''

    def answer(self,value):
        if self.phase!='question' or not self.question:raise CloudError('cloud_invalid_answer')
        if self.question.get('required') and not str(value).strip():raise CloudError('cloud_required')
        if self.question.get('exclusive') and str(value) not in [v['value'] for v in self.question['examples']]:raise CloudError('cloud_invalid_answer')
        self.submit('config/update',{'name':'cloud','parameters':{'config_auth_no_browser':'true'},'opt':{'nonInteractive':True,'continue':True,'state':self.state,'result':str(value),'obscure':True}},'working')

    def status(self):
        if time.monotonic()-self.created>900:self.close();raise CloudError('cloud_auth_expired')
        if self.job is not None:
            result=rc(self.socket,'job/status',{'jobid':self.job})
            if result.get('finished'):
                self.job=None;self.auth_url=''
                if not result.get('success'):
                    self.error='cloud_connection_failed' if self.phase=='verifying' else 'cloud_auth_failed';self.phase='error';self.close()
                elif self.phase=='verifying':
                    item=(result.get('output') or {}).get('item')
                    if isinstance(item,dict) and item.get('IsDir'):self.phase='ready'
                    else:self.phase='error';self.error='cloud_connection_failed';self.close()
                else:
                    output=result.get('output') or {};self.state=output.get('State','')
                    if self.state and output.get('Option'):
                        option=output['Option'];self.question=option_view(option);self.phase='question'
                        if output.get('Error'):self.error='cloud_check_answer'
                        # Local OAuth and shared-drive opt-in defaults are not technical questions for users.
                        if option['Name']=='config_is_local':self.answer('true')
                    elif self.state:
                        self.phase='error';self.error='cloud_connection_failed'
                    else:self.submit('operations/stat',{'fs':'cloud:','remote':''},'verifying')
            else:
                try:self.auth_url=rc(self.socket,'config/oauthstatus',timeout=.5).get('authUrl','')
                except CloudError:
                    # Older rclone versions expose the same loopback URL only in their private log.
                    try:
                        matches=re.findall(r'http://127\.0\.0\.1:[0-9]+/auth\?state=[^\s]+',self.log.read_text()[-8192:]);self.auth_url=matches[-1] if matches else ''
                    except OSError:pass
        return {'id':self.id,'phase':'browser' if self.auth_url and self.job is not None else self.phase,'question':self.question,'error':self.error,'hasBrowser':bool(self.auth_url),'provider':self.provider['name']}

    def close(self):
        fd=getattr(self,'guard_writefd',None)
        if fd is not None:
            os.close(fd);self.guard_writefd=None
        timer=getattr(self,'expiry',None)
        if timer:timer.cancel()
        process=getattr(self,'process',None)
        if process and process.poll() is None:
            try:os.killpg(process.pid,signal.SIGTERM);process.wait(timeout=4)
            except (ProcessLookupError,subprocess.TimeoutExpired):
                if process.poll() is None:os.killpg(process.pid,signal.SIGKILL);process.wait(timeout=2)
        self.socket.unlink(missing_ok=True);shutil.rmtree(self.folder,ignore_errors=True)


class CloudManager:
    def __init__(self):self.sessions={};self.lock=threading.RLock();atexit.register(self.close)
    def close(self):
        with self.lock:
            for value in list(self.sessions.values()):value.close()
            self.sessions.clear()
    def get(self,ident):
        value=self.sessions.get(ident)
        if not value:raise CloudError('cloud_auth_expired')
        return value
    def begin(self,args):
        with self.lock:
            self.close()
            provider=next((p for p in providers() if p['id']==args.get('provider')),None)
            if not provider:raise CloudError('cloud_invalid_provider')
            name=str(args.get('name') or provider['name']).strip()
            if not name or len(name)>100 or any(ord(c)<32 for c in name):raise CloudError('cloud_invalid_name')
            existing=account(args['accountId']) if args.get('accountId') else None
            saved_fields,saved_secrets=connection_fields(existing,providers()) if existing else ({},[])
            values={str(k):str(v) for k,v in (args.get('values') or {}).items()}
            for key,value in saved_fields.items():
                if key not in values:values[key]=value
            for key in saved_secrets:
                if not values.get(key):values.pop(key,None)
            if provider['type']=='drive':
                for key,env in [('client_id','QUICKINTOSH_GOOGLE_CLIENT_ID'),('client_secret','QUICKINTOSH_GOOGLE_CLIENT_SECRET')]:
                    if not values.get(key) and os.environ.get(env):values[key]=os.environ[env]
            allowed={v['name'] for v in provider['fields']}
            if any(k not in allowed for k in values):raise CloudError('cloud_invalid_answer')
            for field in provider['fields']:
                if field['required'] and field['name'] not in saved_secrets and not values.get(field['name'],field['default']).strip():raise CloudError('cloud_required')
            if values.get('url'):
                parsed=urlparse(values['url'])
                if parsed.scheme not in {'http','https'} or not parsed.hostname or parsed.username or parsed.password:raise CloudError('cloud_invalid_address')
            if values.get('port') and (not values['port'].isdigit() or not 1<=int(values['port'])<=65535):raise CloudError('cloud_invalid_port')
            if provider['type']=='sftp':values['known_hosts_file']=values.get('known_hosts_file') or str(HOME/'.ssh/known_hosts')
            readonly=bool(args.get('readOnly',False));cache=int(args.get('cacheMiB',512))
            if cache not in [256,512,1024,2048,4096]:raise CloudError('cloud_invalid_answer')
            if existing and existing['provider']!=provider['id']:raise CloudError('cloud_invalid_provider')
            session=AuthSession(provider,name,values,{'readOnly':readonly,'cacheMiB':cache},existing)
            self.sessions[session.id]=session
            session.expiry=threading.Timer(900,lambda:self.cancel(session.id));session.expiry.daemon=True;session.expiry.start()
            return session.status()
    def commit(self,ident):
        with self.lock,registry_lock():
            session=self.get(ident)
            if session.phase!='ready':raise CloudError('cloud_not_ready')
            if session.existing:
                if session.settings['readOnly'] and pending_stats(session.existing)[0]!=0:raise CloudError('cloud_uploads_pending')
                _stop_mount(session.existing,preserve_cache=True)
            drive_id=session.existing['id'] if session.existing else uuid.uuid4().hex
            private_dir(CONFIG/'remotes')
            # Read the finalized config while its owner is alive; terminate before replacing it.
            data=session.config.read_bytes();session.process.terminate();session.process.wait(timeout=5)
            target=config_path(drive_id);fd,temp=tempfile.mkstemp(dir=target.parent)
            with os.fdopen(fd,'wb') as stream:stream.write(data)
            os.chmod(temp,0o600);os.replace(temp,target)
            if session.existing:point=Path(session.existing['mount'])
            else:
                slug=re.sub(r'[^\w .()-]+','-',session.name).strip(' .') or 'Drive'
                slug=slug.encode('utf-8')[:180].decode('utf-8','ignore').rstrip(' .') or 'Drive'
                cloud=HOME/'Cloud';cloud.mkdir(exist_ok=True);point=cloud/(slug+'-'+drive_id[:6]);point.mkdir(mode=0o500)
            item={'id':drive_id,'name':session.name,'provider':session.provider['id'],'providerName':session.provider['name'],'type':session.provider['type'],'icon':session.provider['icon'],'mount':str(point),**session.settings}
            saved=[v for v in accounts() if v['id']!=drive_id];saved.append(item);atomic_json(REGISTRY,{'version':1,'accounts':saved})
            bookmark(item)
            try:install_service(item)
            except CloudError:atomic_json(STATE/(drive_id+'.status'),{'error':'cloud_mount_failed'})
            session.close();self.sessions.pop(ident,None)
            return {'account':item,'phase':'complete'}
    def cancel(self,ident=None):
        with self.lock:
            if ident:
                value=self.sessions.pop(ident,None)
                if value:value.close()
            else:self.close()
        return {'cancelled':True}
    def open_browser(self,ident):
        with self.lock:
            session=self.get(ident);url=session.auth_url;parsed=urlparse(url)
            if parsed.scheme!='http' or parsed.hostname!='127.0.0.1' or parsed.path!='/auth' or not parsed.port:raise CloudError('cloud_invalid_answer')
            browser=os.environ.get('QUICKINTOSH_CLOUD_BROWSER','xdg-open')
            subprocess.Popen([browser,url],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,start_new_session=True)
        return {'opened':True}


_MANAGER=None

def manager():
    global _MANAGER
    if _MANAGER is None:_MANAGER=CloudManager()
    return _MANAGER


def query(args=None):
    args=args or {}
    if args.get('wizard'):
        with manager().lock:return manager().get(args['wizard']).status()
    return runtime_state()


def action(name,args):
    if name=='cloud-begin':return manager().begin(args)
    if name=='cloud-answer':
        with manager().lock:
            value=manager().get(args['id']);value.answer(args.get('value',''));return value.status()
    if name=='cloud-commit':return manager().commit(args['id'])
    if name=='cloud-cancel':return manager().cancel(args.get('id'))
    if name=='cloud-browser':return manager().open_browser(args['id'])
    if name=='cloud-disconnect':return disconnect(account_id(args['id']))
    if name=='cloud-settings':
        with registry_lock():
            item=account(args['id']);name=str(args.get('name',item['name'])).strip();cache=int(args.get('cacheMiB',item['cacheMiB']))
            if not name or len(name)>100 or any(ord(c)<32 for c in name):raise CloudError('cloud_invalid_name')
            if cache not in [256,512,1024,2048,4096]:raise CloudError('cloud_invalid_answer')
            readonly=bool(args.get('readOnly',item['readOnly']))
            remount=cache!=item['cacheMiB'] or readonly!=item['readOnly']
            if remount:_stop_mount(item)
            updated=dict(item,name=name,cacheMiB=cache,readOnly=readonly)
            atomic_json(REGISTRY,{'version':1,'accounts':[updated if v['id']==item['id'] else v for v in accounts()]})
            bookmark(updated)
            if remount:install_service(updated)
            return {'saved':True}
    if name=='cloud-retry':
        item=account(args['id']);install_service(item);return {'retrying':True}
    if name=='cloud-open':
        item=account(args['id'])
        if item['mount'] not in mounted_paths():raise CloudError('cloud_not_mounted')
        subprocess.Popen(['quickintosh-finder',item['mount']],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,start_new_session=True);return {'opened':True}
    raise CloudError('cloud_invalid_answer')


def mount_arguments(item):
    ident=account_id(item['id']);private_dir(RUNTIME);private_dir(cache_path(ident));private_dir(STATE/'logs')
    point=Path(item['mount']);point.mkdir(parents=True,exist_ok=True);point.chmod(0o700)
    log=STATE/'logs'/(ident+'.log');log.touch(mode=0o600);log.chmod(0o600)
    helper=fuse_helper()
    args=[RCLONE,'mount','cloud:',str(point),'--config',str(config_path(ident)),'--cache-dir',str(cache_path(ident)),'--vfs-cache-mode','full','--vfs-cache-max-size',str(item['cacheMiB'])+'M','--vfs-cache-max-age','24h','--vfs-write-back','5s','--buffer-size','4M','--dir-cache-time','5m','--poll-interval','1m','--attr-timeout','1s','--dir-perms','0700','--file-perms','0600','--rc','--rc-addr',str(mount_socket(ident)),'--rc-no-auth','--log-file',str(log),'--log-level','ERROR','--contimeout','15s','--timeout','1m','--volname',item['name']]
    if item.get('readOnly'):args.append('--read-only')
    env=clean_env();env['PATH']=str(Path(helper).parent)+os.pathsep+env.get('PATH','')
    return args,env


def mount(ident):
    item=account(ident)
    if item['mount'] in mounted_paths():return 0
    args,env=mount_arguments(item);atomic_json(STATE/(ident+'.status'),{})
    os.execve(RCLONE,args,env)


def cleanup(ident):
    try:item=account(ident)
    except CloudError:return
    # The owned mount process has exited. Detach its stale FUSE endpoint normally;
    # retain all cache data and never use force/lazy unmount as crash recovery.
    if item['mount'] in mounted_paths():run([fuse_helper(),'-u',item['mount']],timeout=8,check=False)
    if item['mount'] not in mounted_paths():
        try:Path(item['mount']).chmod(0o500)
        except OSError:pass
        atomic_json(STATE/(ident+'.status'),{'error':'cloud_mount_failed'})
    mount_socket(ident).unlink(missing_ok=True)


def fallback_pid(ident):return STATE/(account_id(ident)+'.pid')

def start_fallback(item):
    ident=item['id'];pid=read_json(fallback_pid(ident)).get('pid')
    if pid and owned_process(pid,ident):return
    with (STATE/(ident+'.supervisor.log')).open('a') as log:
        process=subprocess.Popen([str(launcher()),'supervise',ident],stdin=subprocess.DEVNULL,stdout=log,stderr=log,start_new_session=True)
    atomic_json(fallback_pid(ident),{'pid':process.pid})


def owned_process(pid,ident):
    try:return ident in Path(f'/proc/{int(pid)}/cmdline').read_bytes().decode().split('\0') and Path(f'/proc/{int(pid)}').stat().st_uid==os.getuid()
    except OSError:return False


def stop_fallback(ident):
    pid=read_json(fallback_pid(ident)).get('pid')
    if pid and owned_process(pid,ident):
        try:os.killpg(pid,signal.SIGTERM)
        except ProcessLookupError:pass
        deadline=time.monotonic()+10
        while owned_process(pid,ident) and time.monotonic()<deadline:time.sleep(.05)
        if owned_process(pid,ident):
            try:os.killpg(pid,signal.SIGKILL)
            except ProcessLookupError:pass
    fallback_pid(ident).unlink(missing_ok=True)


def supervise(ident):
    stopping=threading.Event();child=None
    def stop(*_):
        stopping.set()
        if child and child.poll() is None:child.terminate()
    signal.signal(signal.SIGTERM,stop);signal.signal(signal.SIGINT,stop)
    while not stopping.is_set():
        try:item=account(ident)
        except CloudError:break
        if item['mount'] not in mounted_paths():
            try:
                args,env=mount_arguments(item);child=subprocess.Popen(args,env=env);child.wait();cleanup(ident)
            except (CloudError,OSError):atomic_json(STATE/(ident+'.status'),{'error':'cloud_mount_failed'})
        if stopping.wait(15):break
    if read_json(fallback_pid(ident)).get('pid')==os.getpid():fallback_pid(ident).unlink(missing_ok=True)


def restore():
    for item in accounts():
        try:install_service(item)
        except CloudError:pass


def main():
    parser=argparse.ArgumentParser();parser.add_argument('action',choices=['mount','cleanup','supervise','restore','status']);parser.add_argument('id',nargs='?');args=parser.parse_args()
    try:
        if args.action in {'mount','cleanup','supervise'}:account_id(args.id);globals()[args.action](args.id)
        elif args.action=='restore':restore()
        else:print(json.dumps(runtime_state()))
    except CloudError as error:print(error.code,file=sys.stderr);return 1
    return 0

if __name__=='__main__':sys.exit(main())
