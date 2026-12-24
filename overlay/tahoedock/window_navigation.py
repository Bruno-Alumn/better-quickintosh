"""Focus a Dock or notification target through the existing workspace animation policy."""
import json,re,subprocess,sys
from pathlib import Path

SPECIALS={'special','public','left','right','supertop','superbottom','superleft','superright'}

def query(kind):
 return json.loads(subprocess.check_output(['hyprctl',kind,'-j'],text=True,timeout=4))

def evaluate(expression):
 subprocess.run(['hyprctl','eval',expression],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=5)

def dispatch(expression):
 evaluate('hl.dispatch('+expression+')')

def toggle(name):
 if name in SPECIALS:
  subprocess.run(['bash',str(Path(__file__).with_name('special-toggle.sh')),name],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.PIPE,timeout=6)
 else:dispatch('hl.dsp.workspace.toggle_special('+json.dumps(name)+')')

def normalize_address(address):
 if not isinstance(address,str):raise ValueError('Invalid window address')
 raw=address[2:] if address.lower().startswith('0x') else address
 if not re.fullmatch(r'[0-9a-fA-F]+',raw):raise ValueError('Invalid window address')
 return '0x'+raw.lower()

def focus_window(address):
 address=normalize_address(address)
 clients=query('clients');client=next((c for c in clients if normalize_address(c.get('address',''))==address),None)
 if client is None:raise ValueError('The notification sender window has closed')
 # Finder's normal restore path also understands legacy hidden workspaces.
 helpers=Path(__file__).resolve().parent
 if (helpers/'finder_windows.py').exists():
  from finder_windows import restore_window
  if restore_window(client):
   clients=query('clients');client=next(c for c in clients if normalize_address(c.get('address',''))==address)
 focus_client(client,clients)
 dispatch('hl.dsp.window.alter_zorder({mode="top",window='+json.dumps('address:'+address)+'})')

def hidden(client):
 # Cmd+H tags every window of the application; a minimized window has no tag.
 return any(tag in ('quickintosh-hidden','quickintosh-hidden*') for tag in client.get('tags') or [])

def bring_back(client,clients,workspace):
 """Move a minimized or hidden window to the workspace, with the windows hidden together with it."""
 address=normalize_address(client['address']);application=client.get('class') or client.get('initialClass')
 if hidden(client) and application:
  for other in clients:
   if not other.get('address') or normalize_address(other['address'])==address or (other.get('class') or other.get('initialClass'))!=application or not hidden(other):continue
   selector=json.dumps('address:'+normalize_address(other['address']))
   if int((other.get('workspace') or {}).get('id') or 0)<0:dispatch('hl.dsp.window.move({workspace='+str(workspace)+',window='+selector+',follow=false})')
   dispatch('hl.dsp.window.tag({tag="-quickintosh-hidden",window='+selector+'})')
 selector=json.dumps('address:'+address)
 dispatch('hl.dsp.window.tag({tag="-quickintosh-hidden",window='+selector+'})')
 dispatch('hl.dsp.window.move({workspace='+str(workspace)+',window='+selector+',follow=false})')

def focus_client(client,clients=()):
 address=normalize_address(client['address'])
 monitors=query('monitors');focused=next((m for m in monitors if m.get('focused')),monitors[0] if monitors else {})
 workspace=client.get('workspace') or {};name=workspace.get('name','');wid=workspace.get('id',0)
 if name=='special:desktop_reveal':
  evaluate('if MACOS_REVEAL and MACOS_REVEAL.is_active() then MACOS_REVEAL.exit('+json.dumps(address)+') end');return
 if name.startswith('special:hidden_qimin_'):
  evaluate('assert(hl._quickintoshWM).restore('+json.dumps(address)+')');return
 # Only minimized and hidden windows come to the active workspace. Every special workspace has a
 # negative id, so the id alone would also pull windows out of scratchpads.
 if name.startswith(('special:minimized','special:hidden_')) or (wid<0 and not name.startswith('special:')):
  bring_back(client,clients,int((focused.get('activeWorkspace') or {}).get('id') or 1))
 elif name.startswith('special:'):
  # Never toggle an already visible workspace: that would close the destination.
  if not any((m.get('specialWorkspace') or {}).get('name')==name for m in monitors):toggle(name.split(':',1)[1])
 else:
  outgoing=(focused.get('specialWorkspace') or {}).get('name','')
  if outgoing.startswith('special:'):toggle(outgoing.split(':',1)[1])
  if wid>0 and (focused.get('activeWorkspace') or {}).get('id')!=wid:dispatch('hl.dsp.focus({workspace='+str(int(wid))+'})')
 dispatch('hl.dsp.focus({window='+json.dumps('address:'+address)+'})')

if __name__=='__main__':
 try:
  if len(sys.argv)!=2:raise ValueError('Expected a window address')
  focus_window(sys.argv[1])
 except (ValueError,OSError,subprocess.SubprocessError,StopIteration) as error:
  print('Notification navigation: '+str(error),file=sys.stderr);sys.exit(1)
