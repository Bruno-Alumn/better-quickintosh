import re,subprocess,sys,collections
S=sys.argv[1]; import os; R=os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
def ipc(p):
    d=set();t=None
    for l in open(p):
        if l.startswith('target '): t=l.split()[1]
        elif 'function ' in l: d.add((t,re.search(r'function (\w+)',l)[1]))
    return d
o,n=ipc(S+'/newours.ipc'),ipc(S+'/new.ipc'); print('lost against upstream',sorted(n-o)); print('added',sorted(o-n))
T={t for t,_ in o|n}
out=subprocess.run(['grep','-rnoE',r'(ipc call|\bcall) +"?[a-zA-Z]+"? +"?[a-zA-Z]+|"?ipc"?, *"call", *"[a-zA-Z]+", *"[a-zA-Z]+"',R,'--include=*.lua','--include=*.sh','--include=*.rs','--include=*.py','--include=*.qml','--include=*.conf','--include=*.c','--include=*.js'],capture_output=True,text=True).stdout
seen=collections.defaultdict(set)
for l in out.splitlines():
    if '/target/' in l: continue
    f,_,m=l.split(':',2); w=re.findall(r'[a-zA-Z]+',m.split('call',1)[1]); 
    if len(w)>1: seen[tuple(w[:2])].add(f.replace(R+'/',''))
for k,v in sorted(seen.items()):
    if k not in o: print('MISSING',k,sorted(v)[:3])
print(len(seen),'calls checked')
g=set(re.findall(r'quickintosh:([\w-]+)',subprocess.run(['grep','-rhoE','quickintosh:[a-zA-Z-]+',R+'/hypr',R+'/rust'],capture_output=True,text=True).stdout))
q=set(re.findall(r'name: *"([\w-]+)"',subprocess.run('grep -rh -A4 GlobalShortcut '+S+'/new '+S+'/merged --include=*.qml',shell=True,capture_output=True,text=True).stdout))
print('shortcuts used',len(g),'not in shell',sorted(g-q))
