"""Low-priority storage worker. One JSON request per invocation, JSON lines out."""
import collections
import hashlib
import json
import os
from pathlib import Path
import re
import secrets
import shutil
import sqlite3
import stat
import subprocess
import sys
import time

sys.path.insert(0, str(Path(__file__).resolve().parents[1]/'island-shelf'))
from cleanup_ops import CleanupOperations
from app_ops import AppOperations

HOME = Path.home()
CACHE = Path(os.environ.get('XDG_CACHE_HOME', HOME/'.cache'))/'quickintosh/storage'
REMOTE = {'9p','cifs','smb3','nfs','nfs4','ceph','davfs','autofs','virtiofs','afs'}
LOCAL = {'ext2','ext3','ext4','btrfs','xfs','zfs','f2fs','exfat','vfat','ntfs','ntfs3',
         'bcachefs','overlay','iso9660','udf','squashfs','tmpfs'}
PROTECTED = {'.snapshots','.zfs','backups','.backup','nixos-config','.config','.git','.ssh','.gnupg'}
CLOUD = {'cloud','onedrive','dropbox','google drive','icloud drive','nextcloud'}


def emit(**event):
    print(json.dumps(event), flush=True)


def mounts():
    def decode(value):
        return re.sub(r'\\([0-7]{3})',lambda m:chr(int(m[1],8)),value)
    result = {}
    for line in Path('/proc/self/mountinfo').read_text().splitlines():
        left,right = line.split(' - ',1)
        fields = left.split()
        path = decode(fields[4])
        fs,device = right.split()[:2]
        remote = fs in REMOTE or fs.startswith('fuse') or fs not in LOCAL
        block = Path('/sys/dev/block',fields[2])
        try:
            encrypted = (block/'dm/uuid').read_text().startswith('CRYPT-')
        except OSError:
            encrypted = False
        result[path] = dict(path=path,fs=fs,device=decode(device),remote=remote,
                            encrypted=encrypted, external='/usb' in str(block.resolve())
                            or path.startswith(('/media/','/run/media/')))
    return result


def capacity(path):
    usage = shutil.disk_usage(path)
    return dict(total=usage.total,used=usage.used,free=usage.free,
                reserved=max(0,usage.total-usage.used-usage.free))


def classify(path):
    p = str(path).casefold()
    parts = set(p.split('/'))
    if parts & {'.snapshots','.zfs'}: return 'Snapshots'
    if p.startswith('/nix/store/'): return 'Nix Store'
    if p.startswith('/nix/var/nix/profiles/'): return 'Nix generations'
    if p.startswith('/home/') and not path.is_relative_to(HOME): return 'Other users'
    if '/.local/share/trash/' in p: return 'Trash'
    if parts & {'backups','backup','.backup','timeshift'}: return 'Backups'
    if parts & {'quickintosh','quickintosh-updates'}: return 'Quickintosh'
    if parts & {'steam','steamapps','compatdata','games','.steam','heroic','lutris'}: return 'Games'
    if parts & {'docker','containers','libvirt','virtualbox vms','.local-vms'} or p.endswith(('.qcow2','.vdi','.vmdk')): return 'Virtual machines'
    if parts & {'node_modules','.git','projects','target','.cargo','.gradle','.venv','__pycache__','build'}: return 'Development'
    if parts & {'.cache','cache','caches'}: return 'Caches'
    if parts & {'log','logs'} or p.endswith('.log'): return 'Logs'
    if p.startswith(('/tmp/','/var/tmp/')): return 'Temporary files'
    if parts & {'downloads','descargas'}: return 'Downloads'
    if parts & {'screenshots','captures','capturas'}: return 'Screenshots'
    if p.endswith(('.jpg','.jpeg','.png','.heic','.webp','.raw','.gif','.avif')): return 'Photos'
    if p.endswith(('.mp4','.mkv','.mov','.avi','.webm')): return 'Videos'
    if p.endswith(('.mp3','.flac','.ogg','.wav','.m4a')): return 'Music'
    if parts & {'applications','appimages','flatpak','.var','.local','.config','opt'} or p.endswith('.appimage'): return 'Applications'
    if path.is_relative_to(HOME) or 'documents' in parts: return 'Documents'
    return 'System'


def database(root):
    CACHE.mkdir(mode=0o700,parents=True,exist_ok=True)
    key = hashlib.sha256(os.fsencode(root)+str(root.stat().st_dev).encode()).hexdigest()
    db = sqlite3.connect(CACHE/(key+'.sqlite'))
    db.execute('CREATE TABLE IF NOT EXISTS files(path TEXT PRIMARY KEY,category TEXT,size INTEGER,mtime INTEGER,inode TEXT,links INTEGER,regular INTEGER)')
    db.execute('CREATE TABLE IF NOT EXISTS summary(data TEXT)')
    return db


def scan(root, db, boundaries, progress=emit):
    """Keep a consistent previous snapshot when cancelled. Only rewrite changed rows."""
    dev = root.stat().st_dev
    stack = [root]
    hard = set()
    counters = collections.Counter()
    count = errors = skipped = 0
    next_update = time.monotonic()
    db.execute('CREATE TEMP TABLE seen(path TEXT PRIMARY KEY) WITHOUT ROWID')
    with db:
        while stack:
            path = stack.pop()
            if path != root and (str(path) in boundaries or path == CACHE):
                continue
            try:
                info = path.lstat()
                if info.st_dev != dev or stat.S_ISLNK(info.st_mode):
                    continue
                directory = stat.S_ISDIR(info.st_mode)
                if not directory and not stat.S_ISREG(info.st_mode):
                    continue
                if directory and (path.name.casefold() in CLOUD | {'.snapshots','.zfs'} or path.name.casefold().startswith('google drive-')):
                    skipped += 1
                    continue
                if not directory and info.st_nlink > 1:
                    if info.st_ino in hard:
                        continue
                    hard.add(info.st_ino)
                text = str(path)
                text.encode('utf8')
                size = info.st_blocks*512
                category = classify(path)
                counters[category] += size
                db.execute('INSERT INTO seen VALUES (?)',(text,))
                db.execute("""INSERT INTO files VALUES (?,?,?,?,?,?,?) ON CONFLICT(path) DO UPDATE SET
                    category=excluded.category,size=excluded.size,mtime=excluded.mtime,inode=excluded.inode,
                    links=excluded.links,regular=excluded.regular WHERE (category,size,mtime,inode,links,regular)
                    != (excluded.category,excluded.size,excluded.mtime,excluded.inode,excluded.links,excluded.regular)""",
                    (text,category,size,info.st_mtime_ns,str(info.st_ino),info.st_nlink,int(not directory)))
                count += 1
                if directory:
                    fd = os.open(path,os.O_RDONLY|os.O_NOFOLLOW|os.O_DIRECTORY)
                    try:
                        with os.scandir(fd) as entries:
                            stack.extend(path/e.name for e in entries)
                    finally:
                        os.close(fd)
                if time.monotonic() >= next_update:
                    progress(progress=count,folders=folders(counters),errors=errors)
                    next_update = time.monotonic()+.45
            except InterruptedError:
                raise
            except (OSError,UnicodeError,OverflowError):
                errors += 1
        db.execute('DELETE FROM files WHERE path NOT IN (SELECT path FROM seen)')
        summary = dict(scanned=int(time.time()),count=count,errors=errors,skipped=skipped,
                       folders=folders(counters),allocated=sum(counters.values()))
        db.execute('DELETE FROM summary')
        db.execute('INSERT INTO summary VALUES (?)',(json.dumps(summary),))
    db.execute('DROP TABLE seen')
    return summary


def folders(counters):
    return [dict(name=k,size=v) for k,v in counters.most_common() if v]


def files(db, args):
    db.create_function('lower', 1, lambda text: str(text).lower())  # SQLite's own knows A to Z only
    sort = {'size':'size DESC','date':'mtime DESC','category':'category','path':'path'}[args.get('sort','size')]
    category = args.get('category','')
    term = args.get('search','').lower()
    return [dict(path=p,category=c,size=s,date=d,shared=links>1)
            for p,c,s,d,links in db.execute("""SELECT path,category,size,date(mtime/1000000000,'unixepoch','localtime'),links
                FROM files WHERE regular AND (?='' OR category=?) AND
                instr(lower(path||' '||category||' '||size||' '||date(mtime/1000000000,'unixepoch','localtime')),?)>0
                ORDER BY """+sort+',path LIMIT 80 OFFSET ?', (category,category,term,max(0,int(args.get('offset',0)))))]


class Review(CleanupOperations, AppOperations):
    def __init__(self):
        self.root = CACHE/'review'
        self.root.mkdir(mode=0o700,parents=True,exist_ok=True)


def safe_file(path):
    if (not path.is_absolute() or not path.is_relative_to(HOME) or path.resolve(strict=True)!=path
            or not path.is_file() or path.stat().st_uid != os.getuid()
            or any(part.casefold() in PROTECTED | CLOUD for part in path.parts)
            or any('backup' in part.casefold() or 'quickintosh' in part.casefold() for part in path.relative_to(HOME).parts)
            or classify(path) in {'Quickintosh','Backups','Trash','Snapshots'}
            or path.is_relative_to(CACHE)):
        raise ValueError('Protected or unavailable file')
    return path


def review_file(review,path,token=None):
    target = review.root/'file.json'
    path = safe_file(path)
    snapshot = review.cleanup_snapshot(path,time.monotonic()+2)
    if token is None:
        record = dict(path=str(path),revision=snapshot['revision'],token=secrets.token_hex(24),created=time.time())
        target.write_text(json.dumps(record))
        return dict(token=record['token'],size=path.stat().st_blocks*512,path=str(path))
    record = json.loads(target.read_text())
    if (record['path']!=str(path) or record['revision']!=snapshot['revision']
            or not secrets.compare_digest(token,record['token']) or not 0<=time.time()-record['created']<900):
        raise ValueError('Review this file again')
    target.unlink()
    subprocess.run(['gio','trash','--',str(path)],check=True,timeout=30)
    return dict(done=True)


def nix_review(review,confirm=None):
    import system_updates
    state = system_updates.status()
    if state.get('pending') or state.get('phase','idle') not in ('idle','installed','current','up-to-date'):
        raise ValueError('Check for pending updates before reviewing Nix')
    paths = sorted(subprocess.check_output(['nix-store','--gc','--print-dead'],text=True,timeout=120).splitlines())
    if any(not re.fullmatch(r'/nix/store/[0-9a-z]{32}-[^/]+',p) for p in paths):
        raise ValueError('Unexpected Nix store path')
    ticket = review.root/'nix.json'
    if confirm:
        old = json.loads(ticket.read_text())
        if (old['paths']!=paths or not secrets.compare_digest(confirm,old['token'])
                or not 0<=time.time()-old['created']<900):
            raise ValueError('Review Nix again')
        ticket.unlink()
        # Ask Nix to re-check reachability. Never pass --ignore-liveness or
        # delete generations. Refuse to expand the set to newly dead paths.
        for i in range(0,len(paths),200):
            subprocess.run(['nix-store','--delete',*paths[i:i+200]],check=True,timeout=300,stdout=subprocess.DEVNULL)
        return dict(done=True)
    token = secrets.token_hex(24)
    ticket.write_text(json.dumps(dict(paths=paths,created=time.time(),token=token)))
    size = 0
    for i in range(0,len(paths),200):
        values = subprocess.check_output(['nix-store','--query','--size',*paths[i:i+200]],text=True,timeout=120)
        size += sum(map(int,values.split()))
    return dict(token=token,items=[dict(path=p) for p in paths],size=size)


def management(action,args):
    review = Review()
    if action in {'trash','clean','uninstall','collect'}:
        if args.get('confirmed') is not True:
            raise ValueError('Confirm the reviewed operation first')
    if action == 'cleanup':
        project = args.get('project')
        data = review.cleanup_review(dict(projects=[project] if project else [],scopes=[] if project else ['cache','logs']))
        data['items'] = sorted((row for row in data['items'] if row['size'] and
                                not any(part.casefold() in PROTECTED | CLOUD or 'quickintosh' in part.casefold()
                                        for part in Path(row['path']).parts)),key=lambda r:-r['size'])
        return data
    if action == 'clean':
        if any('quickintosh' in part.casefold() or 'backup' in part.casefold()
               or part.casefold() in PROTECTED | CLOUD for part in Path(args['path']).parts):
            raise ValueError('Protected or unavailable file')
        result = review.cleanup_apply(dict(confirmed=args.get('confirmed'),token=args['token'],paths=[args['path']]))
        if result['failed']:
            raise ValueError('Unable to move to Trash')
        return dict(done=True)
    if action == 'preview':
        return review_file(review,Path(args['path']))
    if action == 'trash' and args.get('confirmed') is True:
        return review_file(review,Path(args['path']),args['token'])
    if action == 'apps':
        rows = review.applications()['items']
        known = {r['id'] for r in rows}
        if shutil.which('flatpak'):
            ids = subprocess.check_output(['flatpak','list','--app','--columns=application'],timeout=20,text=True)
            known.update(ids.splitlines())
            for folder in (HOME/'.var/app').glob('*'):
                if folder.name not in known and folder.is_dir() and not folder.is_symlink():
                    rows.append(dict(name=folder.name,path=str(folder),kind='Review leftover data',removable=False))
        for row in rows:
            if row['kind']=='appimage':
                row['size']=Path(row['target']).stat().st_blocks*512
        token = secrets.token_hex(24)
        (review.root/'apps.json').write_text(json.dumps(dict(token=token,created=time.time(),rows=rows)))
        return dict(items=rows,token=token)
    if action == 'uninstall' and args.get('confirmed') is True:
        record = json.loads((review.root/'apps.json').read_text())
        row = next(r for r in record['rows'] if r.get('id')==args['id'] and r['removable'])
        if (not secrets.compare_digest(record['token'],args['token']) or not 0<=time.time()-record['created']<900
                or not any(all(row.get(k)==r.get(k) for k in ('id','target','kind','scope','name'))
                           for r in review.applications()['items'])):
            raise ValueError('Review applications again')
        (review.root/'apps.json').unlink()
        review.uninstall(dict(confirmed=True,id=row['id'],removeData=False))
        return dict(done=True)
    if action == 'generations':
        base = Path('/nix/var/nix/profiles')
        return dict(items=[dict(path=str(p),name=p.name,kind='Active' if p.resolve()==Path('/run/current-system').resolve() else 'Nix')
                           for p in sorted(base.glob('system-*-link'))],nix=bool(shutil.which('nix-store')))
    if action == 'nix':
        return nix_review(review)
    if action == 'collect' and args.get('confirmed') is True:
        return nix_review(review,args['token'])
    raise ValueError('Unknown operation')


def main(args):
    os.umask(0o077)
    os.nice(15)
    action = args['action']
    volumes = mounts()
    if action == 'volumes':
        return dict(volumes=[v for path,v in volumes.items() if path=='/' or
                    (v['fs']!='tmpfs' and (v['device'].startswith('/dev/') or v['fs'] in LOCAL|REMOTE
                     or v['fs'].startswith('fuse.') and v['fs'] not in ('fuse.portal','fuse.gvfsd-fuse') or v['external']))])
    if action not in ('scan','summary','files'):
        return management(action,args)
    root = Path(args['root'])
    if volumes[str(root)]['remote']:
        raise ValueError('Remote volume excluded')
    db = database(root)
    try:
        if action == 'files':
            return dict(items=files(db,args))
        if action == 'scan':
            result = scan(root,db,volumes)
        else:
            cached = db.execute('SELECT data FROM summary').fetchone()
            result = json.loads(cached[0]) if cached else {}
        return dict(disk={**capacity(root),**result})
    finally:
        db.close()


if __name__=='__main__':
    try:
        emit(**main(json.loads(sys.argv[1])))
    except Exception as error:
        emit(error=str(error) or type(error).__name__)
