import re,sys,collections
def load(p,t):
    s=re.sub(r'\x1b\[[0-9;]*m','',open(p,errors='replace').read()); c=collections.OrderedDict()
    for l in s.splitlines():
        if not re.search(r'WARN|ERROR|caused by|^\s+@',l): continue
        l=l.replace('/work/'+t+'/','').replace('/run-'+t,'/run');
        if 'File does not exist' in l or 'dropped operation' in l or 'binary could not be found' in l or 'apple-icons/' in l or 'icons_desktop' in l: continue
        l=re.sub(r'0x[0-9a-f]+','0x',l); k=re.sub(r':\d+(:\d+)?|\[\d+(:-?\d+)?\]',':N',l); c.setdefault(k,[0,l]); c[k][0]+=1
    return c
S=sys.argv[1]; a=load(S+'/new.log','new'); b=load(S+'/newours.log','newours')
print('upstream',len(a),'ours',len(b)); 
for k,(n,l) in b.items():
    if k not in a: print(n,l.strip()[:330])
