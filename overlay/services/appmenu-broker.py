"""Session appmenu registrar. Only menu metadata/actions; no message contents."""
import json,sys,os,socket
from pathlib import Path
from gi.repository import Gio,GLib
NAME='com.canonical.AppMenu.Registrar';PATH='/com/canonical/AppMenu/Registrar';IFACE=NAME
XML='''<node><interface name="com.canonical.AppMenu.Registrar">
<method name="RegisterWindow"><arg type="u" direction="in"/><arg type="o" direction="in"/></method>
<method name="UnregisterWindow"><arg type="u" direction="in"/></method>
<method name="GetMenuForWindow"><arg type="u" direction="in"/><arg type="s" direction="out"/><arg type="o" direction="out"/></method>
<method name="GetMenus"><arg type="a(uso)" direction="out"/></method>
<signal name="WindowRegistered"><arg type="u"/><arg type="s"/><arg type="o"/></signal>
<signal name="WindowUnregistered"><arg type="u"/></signal>
</interface></node>'''

def unpack(value):
 while isinstance(value,GLib.Variant):value=value.unpack()
 return value

def item(layout,owner):
 ident,props,children=unpack(layout);props={k:unpack(v) for k,v in props.items()}
 if props.get('visible') is False:return None
 label=str(props.get('label','')).replace('__','\x00').replace('_','').replace('\x00','_')
 node={'label':label,'nativeAction':str(ident),'nativeOwner':owner,'disabled':props.get('enabled') is False}
 if props.get('children-display')=='submenu':node['nativeSubmenu']=True
 if props.get('toggle-type'):node['nativeChecked']=props.get('toggle-state')==1
 shortcuts=props.get('shortcut',[])
 if shortcuts:
  symbols={'Control':'⌃','Ctrl':'⌃','Alt':'⌥','Shift':'⇧','Super':'⌘'}
  node['nativeShortcut']=''.join(symbols.get(str(key),str(key).upper()) for key in shortcuts[0])
 if props.get('type')=='separator':node['separator']=True
 nested=[entry for child in children if (entry:=item(child,owner)) is not None]
 if nested:node['submenu']=nested
 return node

class Registrar:
 def __init__(self):
  self.bus=Gio.bus_get_sync(Gio.BusType.SESSION,None);self.electron={};self.entries={};self.pid=0;self.last=None;self.serial=0;self.pending=0;self.unread=b'';self.action_pending={}
  self.start_electron()
  self.bus.register_object(PATH,Gio.DBusNodeInfo.new_for_xml(XML).interfaces[0],self.method,None,None)
  Gio.bus_own_name_on_connection(self.bus,NAME,Gio.BusNameOwnerFlags.NONE,None,None)
  self.bus.signal_subscribe(None,'com.canonical.dbusmenu',None,None,None,Gio.DBusSignalFlags.NONE,self.changed)
  self.bus.signal_subscribe('org.freedesktop.DBus','org.freedesktop.DBus','NameOwnerChanged',None,None,Gio.DBusSignalFlags.NONE,self.owner_changed)
 def start_electron(self):
  runtime=Path(os.environ.get('XDG_RUNTIME_DIR','/run/user/'+str(os.getuid())));path=runtime/'quickintosh-appmenu.sock'
  self.menu_socket=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM)
  if path.exists():
   probe=socket.socket(socket.AF_UNIX,socket.SOCK_STREAM)
   try:probe.connect(str(path));probe.close();return
   except OSError:path.unlink(missing_ok=True)
  self.menu_socket.bind(str(path));path.chmod(0o600);self.menu_socket.listen(16);self.menu_socket.setblocking(False)
  GLib.io_add_watch(self.menu_socket.fileno(),GLib.IO_IN,self.accept_electron)
 def accept_electron(self,source,condition):
  import struct
  client,_=self.menu_socket.accept();pid,uid,gid=struct.unpack('3i',client.getsockopt(socket.SOL_SOCKET,socket.SO_PEERCRED,12))
  if uid!=os.getuid():client.close();return True
  entry={'socket':client,'menus':[],'buffer':b''};self.electron[pid]=entry
  def incoming(fd,flags):
   try:
    data=client.recv(131072)
    if not data:raise OSError('closed')
    entry['buffer']+=data
    if len(entry['buffer'])>131072:raise OSError('Too large')
    while b'\n' in entry['buffer']:
     line,entry['buffer']=entry['buffer'].split(b'\n',1);packet=json.loads(line)
     if 'actionResult' in packet:
      token=packet['actionResult'];request=self.action_pending.pop(token,None)
      if request and request.get('owner')=='electron:'+str(pid):self.action_result(request,packet.get('ok') is True,packet.get('error','Action failed'))
      continue
     entry['version']=int(packet.get('version',1));menus=packet.get('menus',[])
     if not isinstance(menus,list) or len(menus)>64:raise ValueError('Invalid menus')
     def validate(nodes,depth=0):
      if depth>8 or len(nodes)>512:raise ValueError('Invalid menu depth')
      for node in nodes:
       if not isinstance(node,dict):raise ValueError('Invalid item')
       node['nativeOwner']='electron:'+str(pid)
       if 'submenu' in node:validate(node['submenu'],depth+1)
     validate(menus);entry['menus']=menus;self.refresh()
    return True
   except (OSError,ValueError,TypeError):
    if self.electron.get(pid) is entry:self.electron.pop(pid,None)
    client.close();self.refresh();return False
  GLib.io_add_watch(client.fileno(),GLib.IO_IN|GLib.IO_HUP,incoming);return True
 def focus_owners(self,target=None):
  owners=[];pid=self.pid if target is None else target
  for _ in range(12):
   if pid<=1 or pid in owners:break
   owners.append(pid)
   try:
    stat=Path('/proc',str(pid),'stat').read_text();pid=int(stat[stat.rfind(')')+2:].split()[1])
   except (OSError,ValueError,IndexError):break
  return owners
 def selected_electron(self,target=None):return next(((pid,self.electron[pid]) for pid in self.focus_owners(target) if pid in self.electron),None)
 def emit(self,menus):
  data={'pid':self.pid,'menus':menus};text=json.dumps(data,ensure_ascii=False)
  if text!=self.last:self.last=text;print(text,flush=True)
 def method(self,bus,sender,path,interface,name,parameters,call):
  values=parameters.unpack()
  if name=='RegisterWindow':
   window,path=values
   try:pid=self.bus.call_sync('org.freedesktop.DBus','/org/freedesktop/DBus','org.freedesktop.DBus','GetConnectionUnixProcessID',GLib.Variant('(s)',(sender,)),None,Gio.DBusCallFlags.NONE,1000,None).unpack()[0]
   except GLib.Error:call.return_dbus_error(IFACE+'.InvalidOwner','Owner unavailable');return
   self.entries[window]=(sender,path,pid);self.bus.emit_signal(None,PATH,IFACE,'WindowRegistered',GLib.Variant('(uso)',(window,sender,path)));self.refresh()
  elif name=='UnregisterWindow':
   window=values[0]
   if window in self.entries and self.entries[window][0]==sender:self.entries.pop(window);self.bus.emit_signal(None,PATH,IFACE,'WindowUnregistered',GLib.Variant('(u)',(window,)));self.refresh()
  elif name=='GetMenuForWindow':
   entry=self.entries.get(values[0],('', '/',0));call.return_value(GLib.Variant('(so)',entry[:2]));return
  elif name=='GetMenus':call.return_value(GLib.Variant('(a(uso))',([(k,v[0],v[1]) for k,v in self.entries.items()],)));return
  call.return_value(None)
 def owner_changed(self,bus,sender,path,interface,signal,parameters):
  name,old,new=parameters.unpack()
  if not new:
   if any(v[0]==name for v in self.entries.values()):
    self.entries={k:v for k,v in self.entries.items() if v[0]!=name};self.refresh()
 def changed(self,bus,sender,path,interface,signal,parameters):
  entry=self.selected()
  if signal in ('LayoutUpdated','ItemsPropertiesUpdated') and entry and entry[:2]==(sender,path):self.refresh()
 def selected(self,target=None):return next((v for pid in self.focus_owners(target) for v in reversed(list(self.entries.values())) if v[2]==pid),None)
 def refresh(self):
  # Coalesce property/layout bursts without polling or fetching on unrelated bus traffic.
  if not self.pending:self.pending=GLib.idle_add(self.fetch)
 def fetch(self):
  self.pending=0
  self.serial+=1;serial=self.serial;electron=self.selected_electron()
  if electron:self.emit(electron[1]['menus']);return
  entry=self.selected()
  if not entry:self.emit([]);return
  sender,path,pid=entry
  def done(bus,result):
   if serial!=self.serial:return
   try:
    _,layout=bus.call_finish(result).unpack();root=item(layout,sender);menus=[]
    for child in (root or {}).get('submenu',[]):
     if not child.get('separator'):menus.append(dict(child,items=child.get('submenu',[])))
    self.emit(menus)
   except (GLib.Error,ValueError,TypeError):self.emit([])
  self.bus.call(sender,path,'com.canonical.dbusmenu','GetLayout',GLib.Variant('(iias)',(0,-1,[])),None,Gio.DBusCallFlags.NONE,2000,None,done)
 def action_result(self,data,success,error=''):
  if data.get('token') is not None:print(json.dumps({'actionResult':data['token'],'ok':success,'error':error if not success else ''}),flush=True)
 def command(self,data):
  # The shell forgot its menus with the focus: also the same ones are news to it.
  if 'focus' in data:self.pid=int(data['focus'] or 0);self.last=None;self.refresh();return
  target=int(data.get('targetPid',self.pid) or 0)
  electron=self.selected_electron(target)
  if electron and data.get('owner')=='electron:'+str(electron[0]):
   confirmed=electron[1].get('version',1)>=2
   if data.get('token') is not None and confirmed:self.action_pending[data['token']]=data
   electron[1]['socket'].sendall((json.dumps({'action':data.get('action'),'id':str(data.get('id','')),'token':data.get('token')})+'\n').encode())
   def timeout():
    request=self.action_pending.pop(data.get('token'),None)
    if request:self.action_result(request,False,'The action timed out')
    return False
   if data.get('token') is not None:
    if confirmed:GLib.timeout_add(2500,timeout)
    else:self.action_result(data,True)
   return
  entry=self.selected(target)
  if not entry or data.get('owner')!=entry[0]:self.action_result(data,False,'The original application is no longer available');return
  ident=int(data.get('id',0));sender,path,pid=entry
  if data.get('action')=='open':
   def shown(bus,result):
    try:bus.call_finish(result)
    except GLib.Error:return
    if self.selected()==entry:self.refresh()
   self.bus.call(sender,path,'com.canonical.dbusmenu','AboutToShow',GLib.Variant('(i)',(ident,)),None,Gio.DBusCallFlags.NONE,1000,None,shown)
  elif data.get('action')=='invoke':
   def invoked(bus,result):
    try:bus.call_finish(result);self.action_result(data,True)
    except GLib.Error:self.action_result(data,False,'The application rejected the menu action')
   self.bus.call(sender,path,'com.canonical.dbusmenu','Event',GLib.Variant('(isvu)',(ident,'clicked',GLib.Variant('i',0),0)),None,Gio.DBusCallFlags.NONE,1000,None,invoked)
 def stdin(self,source,condition):
  # Not readline: it takes several lines out of the pipe and hands out one, and the last focus waits for the next.
  data=os.read(sys.stdin.fileno(),65536)
  if not data:loop.quit();return False
  *lines,self.unread=(self.unread+data).split(b'\n')
  for line in lines:
   try:self.command(json.loads(line))
   except (ValueError,TypeError,OSError,GLib.Error):pass
  return True
if __name__=='__main__':
 loop=GLib.MainLoop();registrar=Registrar();GLib.io_add_watch(sys.stdin,GLib.IO_IN|GLib.IO_HUP,registrar.stdin);loop.run()
