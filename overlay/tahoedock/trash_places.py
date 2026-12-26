"""The Trash folders of drives other than the one with the home folder, as GVfs finds them."""
import configparser,os,re,select,stat,threading,urllib.parse
from pathlib import Path

# Drives in this computer or plugged into it. A network share that is away would hold up whoever asks for a file on it.
LOCAL={'ext2','ext3','ext4','btrfs','xfs','f2fs','jfs','bcachefs','zfs','vfat','exfat','ntfs','ntfs3','fuseblk','hfsplus','udf'}
# GVfs leaves these out, and so does emptying the Trash.
SYSTEM={'/','/bin','/boot','/dev','/etc','/home','/lib','/lib64','/libexec','/media','/mnt','/opt','/root','/sbin','/srv','/tmp','/usr','/usr/local','/var','/var/lib','/var/log','/var/tmp'}

def plain(text):return re.sub(r'\\([0-7]{3})',lambda m:chr(int(m[1],8)),text) # \040 is a space
def read(path):
 try:
  with open(path,encoding='utf-8',errors='surrogateescape') as file:return file.read()
 except OSError:return ''

def drives(mountinfo,fstab=''):
 """The folders where other drives are, from the text of /proc/self/mountinfo and /etc/fstab."""
 options={}
 for line in fstab.split('\n'):
  fields=re.split('[ \t]+',line.strip(' \t'))
  if len(fields)>3 and not fields[0].startswith('#'):options[plain(fields[1])]=fields[3].split(',')
 found=[]
 for line in mountinfo.split('\n'): # a name can have any other kind of space in it
  left,_,right=line.partition(' - ')
  left=left.split(' ');right=right.split(' ')
  if len(left)<5 or right[0] not in LOCAL:continue
  top=plain(left[4]);wanted=options.get(top,[])
  # A part of a drive (a subvolume, a bind mount) belongs to the system for GLib.
  system=left[3]!='/' or top in SYSTEM or top.startswith('/boot/')
  if 'x-gvfs-trash' not in wanted and (system or 'x-gvfs-notrash' in wanted):continue
  if top not in found:found.append(top)
 return found

def folders(tops,uid=None):
 """(top, Trash folder) of the drives that have one. A drive that does not answer is left out."""
 uid=os.getuid() if uid is None else uid
 found={}
 for top in tops:
  for shared,path in ((True,Path(top)/'.Trash'),(False,Path(top)/f'.Trash-{uid}')):
   try:
    info=path.lstat()
    if not stat.S_ISDIR(info.st_mode):continue
    if shared:
     if not info.st_mode & stat.S_ISVTX:continue
     path=path/str(uid);info=path.lstat()
     if not stat.S_ISDIR(info.st_mode):continue
    found.setdefault((info.st_dev,info.st_ino),(Path(top),path)) # the same drive can be in two places
   except OSError:continue
 return list(found.values())

def count(folder):
 try:return sum(1 for _ in (folder/'files').iterdir())
 except OSError:return 0

def original(folder,name,top=None):
 """Where an item was, and its details. On a drive that is written from the top of the drive."""
 meta=configparser.ConfigParser(interpolation=None)
 try:meta.read(folder/'info'/(name+'.trashinfo'),encoding='utf-8')
 except (configparser.Error,UnicodeError):pass # damaged: the item is still there
 path=os.fsdecode(urllib.parse.unquote_to_bytes(meta.get('Trash Info','Path',fallback='')))
 return (str(top/path) if path and top else path),meta

def address(path,home):
 """The trash:/// address GVfs gives an item."""
 if home:name=os.fsencode(path.name);name=(b'`' if name[:1] in (b'\\',b'`') else b'')+name
 # The file address, with every slash turned round. Quoted, it has no slash of its own.
 else:name=urllib.parse.quote(os.fsencode(str(path)),safe="!$&'()*+,-./:=@_~").replace('/','\\').encode()
 return 'trash:///'+urllib.parse.quote(name,safe='')

class Drives:
 """Keeps the Trash folders of the drives and how much is in them, off the thread that answers requests."""
 def __init__(self,changed,watch=lambda tops,trash:None):
  self.changed=changed;self.watch=watch;self.places=[];self.total=0
  self.reader,self.writer=os.pipe();os.set_blocking(self.writer,False)
 def start(self):threading.Thread(target=self.run,daemon=True).start()
 def wake(self):
  try:os.write(self.writer,b'.')
  except BlockingIOError:pass
 def look(self):
  tops=drives(read('/proc/self/mountinfo'),read('/etc/fstab'))
  places=folders(tops);total=sum(count(folder) for _,folder in places)
  self.watch(tops,[folder for _,folder in places])
  different=total!=self.total;self.places,self.total=places,total
  if different:self.changed()
 def run(self):
  poll=select.poll();poll.register(self.reader,select.POLLIN)
  try:mounts=open('/proc/self/mountinfo');poll.register(mounts,select.POLLERR|select.POLLPRI) # a drive came or went
  except OSError:mounts=None
  while True:
   try:self.look()
   except OSError:pass
   poll.poll()
   threading.Event().wait(.1) # a drive is mounted, or a folder thrown away, in several steps
   if select.select([self.reader],[],[],0)[0]:os.read(self.reader,4096)
