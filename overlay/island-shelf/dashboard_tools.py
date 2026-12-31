"""Read-only Linux shelf adapters. Secrets live in Secret Service, never JSON.
The worker accepts one JSON request on stdin and returns one UI response.
No trading, payments, task mutation, uploads or account creation are performed.
"""
from pathlib import Path
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation
import json, os, re, shutil, subprocess, sys, time, tempfile, fcntl, math
from urllib.parse import urlencode, urlparse, quote
from urllib.request import Request, build_opener, HTTPRedirectHandler

class Told(ValueError):
    """In words for the user. Others can quote what they choked on, a key too."""

class SameOriginRedirect(HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        old=urlparse(req.full_url);new=urlparse(newurl)
        if (old.scheme,old.hostname,old.port)!=(new.scheme,new.hostname,new.port):
            raise Told('Cross-origin provider redirects are not allowed.')
        return super().redirect_request(req,fp,code,msg,headers,newurl)

def urlopen(request,timeout):
    return build_opener(SameOriginRedirect()).open(request,timeout=timeout)

TOOLS={'keys','openrouter','aiStats','plane','stocks','sales'}

def mapping(value):
    if not isinstance(value,dict):raise Told('Invalid provider response.')
    return value

class DashboardTools:
    def __init__(self, root=None):
        self.root=Path(root or Path.home()/'.local/state/quickintosh/dashboard-tools')
        self.path=self.root/'preferences.json'
        self.deadline=time.monotonic()+45
    def load(self,repair=False):
        try:
            value=json.loads(self.path.read_text())
            if isinstance(value,dict):return value
        except OSError:return {}
        except ValueError:pass
        if repair: # the save that follows would write over the list of licenses
            from file_ops import keep_broken
            keep_broken(self.path)
        return {}
    def save(self, data):
        self.root.mkdir(parents=True,exist_ok=True,mode=0o700)
        descriptor,name=tempfile.mkstemp(prefix='.preferences-',dir=self.root)
        tmp=Path(name)
        try:
            with os.fdopen(descriptor,'w') as file:json.dump(data,file)
            tmp.replace(self.path)
        finally:
            tmp.unlink(missing_ok=True)
    def mutate(self,operation):
        self.root.mkdir(parents=True,exist_ok=True,mode=0o700)
        fd=os.open(self.root/'.preferences.lock',os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
        with os.fdopen(fd,'r+') as lock:
            fcntl.flock(lock,fcntl.LOCK_EX);data=self.load(repair=True);result=operation(data);self.save(data);return result
    def plane_local(self,event):
        action=event.get('action');identifier=str(event.get('id',''))
        if action=='pinTask' and not re.fullmatch('[A-Za-z0-9_-]{1,128}',identifier):raise Told('Choose a task.')
        def update(data):
            state=mapping(data.get('planeState',{}))
            if action=='pinTask':
                pinned=set(state.get('pinned',[]));pinned.discard(identifier) if identifier in pinned else pinned.add(identifier);state['pinned']=sorted(pinned);result={'pinnedIds':state['pinned']}
            else:state['unread']=[];result={'readTaskIds':[]}
            data['planeState']=state;return result
        return self.mutate(update)
    def secret(self, tool, value=None, remove=False):
        binary=shutil.which('secret-tool')
        if not binary:raise Told('Secret Service is unavailable. Install libsecret and unlock your login keyring.')
        args=[binary]
        if remove:args+=['clear']
        elif value is None:args+=['lookup']
        else:args+=['store','--label=Quickintosh shelf '+tool]
        args+=['application','quickintosh-shelf','item',tool]
        try:r=subprocess.run(args,input=value,text=True,capture_output=True,timeout=10)
        except subprocess.TimeoutExpired:raise Told('Unlock your login keyring before saving credentials.') from None
        if value is not None and r.returncode:raise Told('The login keyring did not save the credential.')
        return r.stdout.strip() if value is None and not remove else ''
    def get(self, url, headers=None):
        return self.request_json(url,headers)
    def shopify_query(self,shop,key,query,variables):
        if not re.fullmatch(r'[a-z0-9][a-z0-9-]{0,61}\.myshopify\.com',shop):raise Told('Use your myshopify.com store domain.')
        if not query.startswith('query ShelfSales('):raise Told('Only the shelf sales query is supported.')
        return self.request_json('https://'+shop+'/admin/api/2026-10/graphql.json',{'X-Shopify-Access-Token':key,'Content-Type':'application/json'},{'query':query,'variables':variables})
    def request_json(self, url, headers=None, payload=None):
        # Only adapters construct URLs; no arbitrary URL fetch action is exposed.
        remaining=self.deadline-time.monotonic()
        if remaining<=0:raise Told('Provider refresh time limit reached.')
        request=Request(url,data=None if payload is None else json.dumps(payload).encode(),headers=dict({'User-Agent':'Quickintosh-Shelf/1.0','Accept':'application/json'},**(headers or {})))
        try:
            with urlopen(request,timeout=min(12,remaining)) as response:
                raw=response.read(2_000_001)
                if len(raw)>2_000_000:raise Told('Provider response is too large.')
                return json.loads(raw)
        except Exception:
            # Do not echo URLs, provider bodies or exception strings: some
            # providers require their API key in the query string.
            raise Told('Provider request failed. Check the connection, API key and permissions.') from None
    @staticmethod
    def base_url(value):
        value=str(value).strip().rstrip('/');parsed=urlparse(value)
        local=parsed.hostname in ('localhost','127.0.0.1','::1')
        if not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment or (parsed.scheme!='https' and not(local and parsed.scheme=='http')):
            raise Told('Use an HTTPS provider address, or HTTP on localhost.')
        return value
    def configure(self, tool, event):
        data=self.load();previous=mapping(data.get(tool,{}))
        fields={}
        if tool=='plane':
            fields['base']=self.base_url(event.get('base','https://api.plane.so'))
            fields['workspace']=str(event.get('workspace','')).strip()
            fields['project']=str(event.get('project','')).strip()
            for key in ['workspace','project']:
                if key=='project' and not fields[key]:continue
                if not re.fullmatch(r'[A-Za-z0-9_-]{1,100}',fields[key]):raise Told('Enter a valid workspace and project ID.')
        if tool=='stocks':
            import runpy
            helpers=runpy.run_path(str(Path(__file__).with_name('market_data.py')))
            fields['symbols']=helpers['symbols'](event.get('symbols',','.join(previous.get('symbols',['IBM']))))
            provider=event.get('provider',previous.get('provider','yahoo'))
            if provider not in ('yahoo','alpha'):raise Told('Choose a quote provider.')
            fields['provider']=provider;fields['intraday']=bool(event.get('intraday',previous.get('intraday',True)))
            ticker=str(event.get('ticker',previous.get('ticker',''))).upper()
            if ticker and ticker not in fields['symbols']:raise Told('Choose a watchlist symbol for the ticker.')
            fields['ticker']=ticker;fields['monitor']=bool(event.get('monitor',previous.get('monitor',False)))
            if str(event.get('credential','')).strip():fields['alphaKey']=True
            crypto_key=str(event.get('cryptoCredential','')).strip()
            if crypto_key:fields['cryptoKey']=True
            twelve_key=str(event.get('twelveCredential','')).strip()
            if twelve_key:fields['twelveKey']=True
        if tool=='aiStats':
            fields['currency']=str(event.get('currency',previous.get('currency','USD'))).strip().upper()
            if not re.fullmatch('[A-Z]{3}',fields['currency']):raise Told('Use a three-letter currency.')
            for name in ['inputRate','outputRate','monthlyPlan']:
                value=str(event.get(name,previous.get(name,''))).strip()
                if value:
                    try:number=Decimal(value)
                    except InvalidOperation:raise Told('Use a valid optional price.') from None
                    if not number.is_finite() or not 0<=number<=Decimal('1000000000000'):raise Told('Use a valid optional price.')
                    value=str(number)
                fields[name]=value
            fields['notifyReceipt']=bool(event.get('notifyReceipt',previous.get('notifyReceipt',False)))
            fields['receiptTime']=str(event.get('receiptTime',previous.get('receiptTime','21:00')))
            if not re.fullmatch(r'(?:[01]\d|2[0-3]):[0-5]\d',fields['receiptTime']):raise Told('Use local 24-hour time, HH:MM.')
            if str(event.get('credential','')).strip():raise Told('Local AI statistics do not use credentials.')
        if tool=='sales':
            providers=event.get('providers',previous.get('providers',['stripe']))
            if not isinstance(providers,list) or not providers or any(p not in ('stripe','polar','lemon','dodo','paddle','gumroad','shopify') for p in providers):raise Told('Choose a supported sales provider.')
            fields['providers']=list(dict.fromkeys(providers))
            fields['shop']=str(event.get('shop',previous.get('shop',''))).strip().lower()
            if ('shopify' in providers or fields['shop']) and not re.fullmatch(r'[a-z0-9][a-z0-9-]{0,61}\.myshopify\.com',fields['shop']):raise Told('Use your myshopify.com store domain.')
            for name in ['excludeFees','excludeTax','hideAmounts','hideWhileSharing','convertCurrency','monitor']:fields[name]=bool(event.get(name,previous.get(name,name=='hideWhileSharing')))
            fields['currency']=str(event.get('currency',previous.get('currency','USD'))).upper().strip()
            if not re.fullmatch('[A-Z]{3}',fields['currency']):raise Told('Choose a three-letter goal currency.')
            goal=str(event.get('goal',previous.get('goal','0'))).strip() or '0'
            try:number=Decimal(goal)
            except InvalidOperation:raise Told('Enter a valid goal.') from None
            if not number.is_finite() or number<0 or number>Decimal('1000000000000'):raise Told('Enter a valid goal.')
            fields['goal']=str(number)
            credential_provider=event.get('credentialProvider','stripe')
            if credential_provider not in ('stripe','polar','lemon','dodo','paddle','gumroad','shopify'):raise Told('Choose the provider for this credential.')
        interval=event.get('refreshSeconds',previous.get('refreshSeconds',0))
        if not isinstance(interval,int) or interval not in ((0,3600,21600,43200,86400) if tool=='aiStats' else (0,60,300,900)):raise Told('Choose an available refresh interval.')
        fields['refreshSeconds']=interval
        credential=str(event.get('credential','')).strip()
        if credential:self.secret('sales-'+credential_provider if tool=='sales' and credential_provider!='stripe' else tool,credential)
        if tool=='stocks' and crypto_key:self.secret('stocks-crypto',crypto_key)
        if tool=='stocks' and twelve_key:self.secret('stocks-twelve',twelve_key)
        def store(current):
            latest=mapping(current.get(tool,{}));current[tool]=dict(latest,**fields)
            if tool=='plane' and any(latest.get(k)!=fields.get(k) for k in ['base','workspace','project']):current.pop('planeState',None)
            if tool=='sales' and latest.get('providers',['stripe'])!=fields['providers']:current.pop('salesState',None)
            if tool=='stocks' and (credential or crypto_key or twelve_key or any(latest.get(k)!=fields.get(k) for k in ['provider','intraday'])):current.pop('stockCache',None)
        self.mutate(store)
        return {'message':'Configuration saved.'}
    def configuration(self, tool):
        config=mapping(self.load().get(tool,{}))
        return {'configuration':config,'keyringAvailable':bool(shutil.which('secret-tool')),'monitoring':bool(config.get('monitor') and (tool=='sales' or tool=='stocks' and (config.get('ticker') or any(not a.get('fired') for a in config.get('alerts',[])))))}
    def require_key(self, tool):
        key=self.secret(tool)
        if not key:raise Told('Configure this connection before refreshing.')
        return key
    def openrouter(self,event=None):
        event=event or {};headers={'Authorization':'Bearer '+self.require_key('openrouter')}
        payload=mapping(mapping(self.get('https://openrouter.ai/api/v1/key',headers)).get('data',{}))
        scopes=[];partial=False;account=False
        if payload.get('is_management_key') or payload.get('is_provisioning_key'):
            credits=mapping(mapping(self.get('https://openrouter.ai/api/v1/credits',headers)).get('data',{}))
            keys=[]
            for page in range(5):
                response=mapping(self.get('https://openrouter.ai/api/v1/keys?'+urlencode({'include_disabled':'true','include_expired':'true','offset':len(keys)}),headers))
                batch=response.get('data')
                if not isinstance(batch,list) or any(not isinstance(k,dict) for k in batch):raise Told('Invalid key list.')
                keys.extend(batch)
                if len(batch)<100:break
            else:partial=True
            scopes=[{'id':'account','title':'All keys'}]+[{'id':str(k['hash']),'title':str(k.get('name') or k.get('label') or 'API key')} for k in keys if k.get('hash')]
            selected=event.get('scope','account')
            if selected!='account':
                payload=next((k for k in keys if k.get('hash')==selected),None)
                if payload is None:raise Told('Choose an available API key.')
            else:
                account=True;payload={'label':'Account credits','usage':credits.get('total_usage',0),'limit':credits.get('total_credits')}
                for period in ['daily','weekly','monthly']:
                    payload['usage_'+period]=sum(k.get('usage_'+period,0) for k in keys if isinstance(k.get('usage_'+period),(int,float)))
        usage=payload.get('usage',0);limit=payload.get('limit');rows=[];remaining=None
        valid=lambda value:isinstance(value,(int,float)) and not isinstance(value,bool) and math.isfinite(value)
        if not valid(usage):raise Told('Invalid usage amount.')
        if limit is not None and not valid(limit):raise Told('Invalid spending limit.')
        for field,label in [('usage','Used'),('usage_daily','Today'),('usage_weekly','This week'),('usage_monthly','This month')]:
            if valid(payload.get(field)):rows.append({'title':label,'value':'USD %.4f'%payload[field]})
        progress=None
        if valid(limit) and valid(usage):
            remaining=payload.get('limit_remaining',max(0,limit-usage))
            if not valid(remaining):remaining=max(0,limit-usage)
            rows.insert(0,{'title':'Available credits' if account else 'Remaining limit','value':'USD %.4f'%remaining})
            if limit>0:progress=max(0,min(1,usage/limit))
        return {'title':'OpenRouter Usage','rows':rows,'scopes':scopes,'progress':progress,'balance':remaining,'used':usage,'limit':limit,'periods':{period:payload.get(field) if valid(payload.get(field)) else None for period,field in [('today','usage_daily'),('week','usage_weekly'),('month','usage_monthly')]},'updatedAt':datetime.now(timezone.utc).isoformat(),'label':str(payload.get('name') or payload.get('label','OpenRouter')),'note':'Read-only usage; this key is sent only to openrouter.ai. '+('Per-key period totals are partial (first 500 keys).' if partial else '')}
    def plane(self):
        config=mapping(self.load().get('plane',{}))
        if not config.get('workspace'):raise Told('Configure your Plane workspace.')
        base=self.base_url(config.get('base','https://api.plane.so'));headers={'X-API-Key':self.require_key('plane')}
        me=mapping(self.get(base+'/api/v1/users/me/',headers));identifier=me.get('id')
        if not identifier:raise Told('Plane did not identify the account.')
        workspace=base+'/api/v1/workspaces/'+quote(config['workspace'],safe='')
        if config.get('project'):projects=[{'id':config['project'],'name':config['project']}]
        else:
            data=self.get(workspace+'/projects/?per_page=100',headers)
            projects=data.get('results',[]) if isinstance(data,dict) else data
            if not isinstance(projects,list):raise Told('Invalid project list.')
        items=[];partial=len(projects)>20
        for project in projects[:20]:
            project=mapping(project)
            if not project.get('id'):continue
            url=workspace+'/projects/'+quote(str(project['id']),safe='')+'/issues/?'+urlencode({'assignees':identifier,'per_page':100})
            data=self.get(url,headers);tasks=data.get('results',[]) if isinstance(data,dict) else data
            if not isinstance(tasks,list):raise Told('Plane returned an invalid task list.')
            if isinstance(data,dict) and data.get('next_page_results'):partial=True
            for task in tasks:
                task=mapping(task);task=dict(task,project_name=project.get('name',''),project_id=project['id']);items.append(task)
        items.sort(key=lambda i:str(i.get('updated_at','')),reverse=True)
        rows=[]
        for item in items:
            state=(item.get('state_detail') if isinstance(item.get('state_detail'),dict) else {}).get('name','')
            rows.append({'id':str(item.get('id','')),'title':str(item.get('name','Untitled task')),'value':str(state),'detail':str(item.get('project_name',''))+' · '+str(item.get('priority','')),'description':str(item.get('description_stripped',''))[:12000],'dueDate':str(item.get('target_date') or ''),'project':str(item.get('project_name',''))})
        def record(data):
            state=mapping(data.get('planeState',{}));ids={r['id'] for r in rows if r['id']};seen=set(state.get('seen',[]));unread=set(state.get('unread',[])) & ids
            new=ids-seen if state.get('initialized') and not partial and not state.get('partial') else set();unread.update(new)
            pinned=set(state.get('pinned',[]));data['planeState']=dict(state,initialized=True,partial=partial,seen=sorted(seen|ids if partial else ids),unread=sorted(unread))
            return pinned,sorted(unread),sorted(new)
        pinned,unread,new=self.mutate(record)
        for row in rows:row['pinned']=row['id'] in pinned
        return {'title':'Plane Tasks','rows':rows,'states':sorted({r['value'] for r in rows if r['value']}),'newTasks':unread,'notifyTasks':new,'note':'Assigned to your account, newest first. '+('Results are partial (20 projects / first 100 tasks per project).' if partial else 'Read-only; descriptions are plain text and never load remote content.')}
    def stocks(self):
        import runpy
        return runpy.run_path(str(Path(__file__).with_name('market_data.py')))['query'](self)
    def sales(self):
        import runpy
        return runpy.run_path(str(Path(__file__).with_name('sales_data.py')))['query'](self)
    def ai_stats(self,event=None):
        import runpy
        scanner=runpy.run_path(str(Path(__file__).with_name('ai_usage.py')))['scan']
        result=scanner(scope=(event or {}).get('scope','all'));config=mapping(self.load().get('aiStats',{}));receipt=result['receipt']
        if config.get('inputRate') and config.get('outputRate'):
            estimate=(Decimal(receipt['inputTokens'])*Decimal(config['inputRate'])+Decimal(receipt['outputTokens'])*Decimal(config['outputRate']))/Decimal(1000000)
            result['rows'].append({'title':'Token estimate at your rates','value':config.get('currency','USD')+' '+format(estimate,'.2f')})
            result['note']+=' Estimate uses your blended input/output rates; cache tiers, tools, subscription limits and provider invoices are not reconstructed.'
        if config.get('monthlyPlan'):
            result['rows'].append({'title':'Your monthly plan price','value':config.get('currency','USD')+' '+format(Decimal(config['monthlyPlan']),'.2f')})
        return result
    def due_receipt(self):
        data=self.load();config=mapping(data.get('aiStats',{}));now=datetime.now().astimezone();day=now.date().isoformat()
        if not config.get('notifyReceipt') or now.strftime('%H:%M')<config.get('receiptTime','21:00') or data.get('aiReceiptDay')==day:return {'receiptReady':False}
        result=self.ai_stats({'scope':'today'});receipt=result['receipt'];active=receipt['activeSeconds']
        def claim(current):
            latest=current.get('aiStats',{})
            if current.get('aiReceiptDay')==day or not latest.get('notifyReceipt') or now.strftime('%H:%M')<latest.get('receiptTime','21:00'):return False
            current['aiReceiptDay']=day;return True
        if not self.mutate(claim):return {'receiptReady':False}
        return {'receiptReady':True,'activity':{'id':'ai-daily-receipt','kind':'aiStats','title':'Your daily AI receipt','value':'%dh %02dm'%(int(active//3600),int(active%3600//60)),'subtitle':str(receipt['outputTokens'])+' output tokens · '+day,'ttl':12}}

    def licenses(self, event):
        data=self.load();items=data.get('keys',[]);action=event.get('action')
        if not isinstance(items,list) or any(not isinstance(i,dict) or not re.fullmatch('[a-f0-9]{32}',str(i.get('id',''))) or not isinstance(i.get('name'),str) for i in items):raise Told('Invalid license index.')
        if action=='saveLicense':
            name=str(event.get('name','')).strip();identifier=str(event.get('id') or __import__('uuid').uuid4().hex)
            if not name or len(name)>120 or not re.fullmatch('[a-f0-9]{32}',identifier):raise Told('Enter a license name.')
            value=str(event.get('credential','')).strip()
            existing=next((i for i in items if i.get('id')==identifier),None)
            if not value and not existing:raise Told('Enter the product key.')
            metadata={}
            for key,limit in [('vendor',200),('email',320),('notes',3000),('url',2000)]:
                text=str(event.get(key,(existing or {}).get(key,''))).strip()
                if len(text)>limit:raise Told('License details are too long.')
                metadata[key]=text
            if metadata['url']:
                parsed=urlparse(metadata['url'])
                if parsed.scheme not in ('https','http') or not parsed.hostname or parsed.username or parsed.password:raise Told('Use a valid product/download URL.')
            currency=str(event.get('currency',(existing or {}).get('currency','USD'))).upper().strip()
            if not re.fullmatch('[A-Z]{3}',currency):raise Told('Use a three-letter currency code.')
            metadata['currency']=currency
            for key in ['paid','retail']:
                text=str(event.get(key,(existing or {}).get(key,''))).strip()
                if text:
                    try:number=Decimal(text)
                    except InvalidOperation:raise Told('Enter a valid price.') from None
                    if not number.is_finite() or number<0 or number>Decimal('1000000000000'):raise Told('Enter a valid price.')
                    text=format(number.quantize(Decimal('.01')),'f')
                metadata[key]=text
            if value:self.secret('license-'+identifier,value)
            entry=dict(id=identifier,name=name,**metadata)
            def put(data):data['keys']=[i for i in data.get('keys',[]) if i.get('id')!=identifier]+[entry];return data['keys']
            items=self.mutate(put)
        elif action in ('revealLicense','copyLicense','deleteLicense'):
            identifier=event.get('id');item=next((i for i in items if i.get('id')==identifier),None)
            if not item:raise Told('Choose a saved license.')
            if action=='revealLicense':return {'secret':self.secret('license-'+identifier),'id':identifier}
            if action=='copyLicense':
                binary=shutil.which('wl-copy')
                if not binary:raise Told('Wayland clipboard is unavailable.')
                # Not --paste-once: a clipboard history takes that one paste. And wl-copy stays behind with the pipes it got.
                key=self.secret('license-'+identifier)
                for extra in (['--sensitive'],[]): # before 2.3 it does not know that one
                    result=subprocess.run([binary,*extra,'--type','text/plain;charset=utf-8'],input=key,text=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=5)
                    if not result.returncode:break
                if result.returncode:raise Told('Unable to copy this license.')
                return {'message':'Copied.'}
            self.secret('license-'+identifier,remove=True)
            def drop(data):data['keys']=[i for i in data.get('keys',[]) if i.get('id')!=identifier];return data['keys']
            items=self.mutate(drop)
        totals={}
        for item in items:
            currency=item.get('currency','USD');group=totals.setdefault(currency,{'paid':Decimal(0),'retail':Decimal(0)})
            for key in ['paid','retail']:
                if item.get(key):
                    try:group[key]+=Decimal(item[key])
                    except InvalidOperation:pass
        summary=' · '.join(currency+' paid '+format(value['paid'],'.2f')+' / retail '+format(value['retail'],'.2f') for currency,value in sorted(totals.items()) if value['paid'] or value['retail'])
        return {'title':'License Keys','rows':[dict(i,title=i['name'],value='••••••••',detail=i.get('vendor','')) for i in items],'summary':summary,'note':'Keys stay in the login keyring. Names, purchase details and links stay in your local preferences only.'}
    def handle(self,event):
        event=mapping(event)
        tool=event.get('tool');action=event.get('action','query')
        if tool not in TOOLS:raise Told('Unknown shelf tool.')
        if tool=='stocks' and action in ('saveAlert','deleteAlert','rearmAlert'):
            import runpy
            return runpy.run_path(str(Path(__file__).with_name('market_data.py')))['local_action'](self,event)
        if tool=='plane' and action in ('pinTask','readTasks'):return self.plane_local(event)
        if tool=='aiStats' and action=='dueReceipt':return self.due_receipt()
        if tool=='aiStats' and action not in ('query','configuration','configure'):raise Told('Unknown local statistics action.')
        if action=='configuration':return self.configuration(tool)
        if tool=='keys':
            if action not in ('query','saveLicense','revealLicense','copyLicense','deleteLicense'):raise Told('Unknown license action.')
            return self.licenses(event)
        if action=='configure':return self.configure(tool,event)
        if action!='query':raise Told('Unknown shelf action.')
        result=self.openrouter(event) if tool=='openrouter' else self.ai_stats(event) if tool=='aiStats' else getattr(self,tool)()
        config=mapping(self.load().get(tool,{}));interval=config.get('refreshSeconds',0)
        result['refreshSeconds']=interval if interval in ((0,3600,21600,43200,86400) if tool=='aiStats' else (0,60,300,900)) else 0
        return result

def main():
    try:
        raw=sys.stdin.readline(131073)
        if len(raw)>131072:raise Told('Request is too large.')
        print(json.dumps(DashboardTools().handle(json.loads(raw))))
    except (ValueError,OSError,KeyError,TypeError,AttributeError,subprocess.SubprocessError) as problem:
        # Of this file, of market_data.py or of sales_data.py: each run has its own class.
        if type(problem).__name__=='Told':
            print(json.dumps({'error':str(problem)}));return
        # Public, non-sensitive wording only; credentials never appear in logs.
        print(json.dumps({'error':'Unable to complete this request. Check the configuration, provider availability and unlocked login keyring.'}))

if __name__=='__main__':main()
