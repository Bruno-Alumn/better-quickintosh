"""Read-only watchlists, real series and one-shot local price-crossing alerts.
No execution of trades, synthetic prices or currency conversion is performed.
"""
from datetime import datetime,timezone
import math,re,time,uuid,os,fcntl
from urllib.parse import quote,urlencode

class Told(ValueError):
    """In words for the user: dashboard_tools.py shows it as it is, by the name of the class."""



def numeric(value):
    try:result=float(value)
    except (TypeError,ValueError):return None
    return result if not isinstance(value,bool) and math.isfinite(result) else None


def symbols(value):
    values=[s.strip().upper() for s in str(value).split(',') if s.strip()]
    if not 1<=len(values)<=20 or any(not re.fullmatch(r'[A-Z0-9.^:_-]{1,60}',s) for s in values):
        raise Told('Enter up to twenty symbols; use CRYPTO:BITCOIN for a CoinGecko coin ID.')
    if any(s.startswith('CRYPTO:') and not re.fullmatch('[A-Z0-9-]{1,50}',s[7:]) for s in values):raise Told('Use a valid CoinGecko coin ID.')
    return list(dict.fromkeys(values))


def series(values):
    result=[v for item in values if (v:=numeric(item)) is not None]
    if len(result)<2:return []
    if len(result)>120:
        step=(len(result)-1)/119;result=[result[round(i*step)] for i in range(120)]
    low=min(result);high=max(result)
    return [50.0 if high==low else (v-low)*100/(high-low) for v in result]


def yahoo(client,symbol):
    data=client.get('https://query1.finance.yahoo.com/v8/finance/chart/'+quote(symbol,safe='')+'?range=1d&interval=5m')
    result=data['chart']['result'][0];meta=result['meta'];price=numeric(meta.get('regularMarketPrice'));previous=numeric(meta.get('chartPreviousClose',meta.get('previousClose')))
    if price is None:raise Told('Quote unavailable.')
    raw=result.get('indicators',{}).get('quote',[{}])[0].get('close',[]);stamp=meta.get('regularMarketTime')
    as_of=datetime.fromtimestamp(stamp,timezone.utc).isoformat() if isinstance(stamp,(int,float)) else ''
    state=str(meta.get('marketState','')).upper()
    # Metadata does not always expose marketState; use its actual regular
    # session boundaries rather than guessing a US schedule for every exchange.
    session=meta.get('currentTradingPeriod',{}).get('regular',{})
    market_open=state=='REGULAR' if state else session.get('start',0)<=time.time()<session.get('end',0)
    return dict(price=price,currency=str(meta.get('currency','')),change=(price-previous)*100/previous if previous else None,chart=series(raw),rangeLabel='Intraday',asOf=as_of,provider='Yahoo Finance',marketOpen=market_open,marketStateKnown=bool(state or session.get('end')),displaySymbol=meta.get('shortName',symbol) if symbol.startswith('^') else symbol,name=str(meta.get('longName') or meta.get('exchangeName') or ''))


def alpha(client,symbol,config):
    key=client.require_key('stocks');base='https://www.alphavantage.co/query?'
    data=client.get(base+urlencode({'function':'GLOBAL_QUOTE','symbol':symbol,'apikey':key})).get('Global Quote',{})
    price=numeric(data.get('05. price'))
    if price is None:raise Told('Quote unavailable or provider rate limit reached.')
    result=dict(price=price,currency='',change=numeric(str(data.get('10. change percent','')).rstrip('%')),chart=[],rangeLabel='Intraday',asOf=str(data.get('07. latest trading day','')),provider='Alpha Vantage',marketOpen=False,marketStateKnown=False,displaySymbol=symbol,name='')
    if config.get('intraday'):
        try:
            response=client.get(base+urlencode({'function':'TIME_SERIES_INTRADAY','symbol':symbol,'interval':'5min','outputsize':'compact','apikey':key}))
            points=response.get('Time Series (5min)',{});result['chart']=series([v.get('4. close') for _,v in sorted(points.items()) if isinstance(v,dict)])
        except (ValueError,KeyError,TypeError,AttributeError):pass
    return result


def twelve(client,symbol,config):
    key=client.require_key('stocks-twelve');params={'symbol':symbol,'apikey':key};base='https://api.twelvedata.com/'
    data=client.get(base+'quote?'+urlencode(params));price=numeric(data.get('close'))
    if price is None or data.get('status')=='error':raise Told('Twelve Data quote unavailable.')
    stamp=data.get('timestamp');as_of=datetime.fromtimestamp(stamp,timezone.utc).isoformat() if isinstance(stamp,(int,float)) else str(data.get('datetime') or '')
    market=data.get('is_market_open')
    result=dict(price=price,currency=str(data.get('currency') or ''),change=numeric(data.get('percent_change')),chart=[],rangeLabel='Recent 5-minute bars',asOf=as_of,provider='Twelve Data',marketOpen=market is True,marketStateKnown=isinstance(market,bool),displaySymbol=str(data.get('symbol') or symbol),name=str(data.get('name') or ''))
    if config.get('intraday',True):
        try:
            response=client.get(base+'time_series?'+urlencode(dict(params,interval='5min',outputsize=78,timezone='UTC')))
            values=response.get('values')
            if isinstance(values,list):result['chart']=series([value.get('close') for value in sorted((v for v in values if isinstance(v,dict)),key=lambda v:str(v.get('datetime','')))])
        except (ValueError,KeyError,TypeError,AttributeError):pass
    return result


def crypto(client,symbol,config):
    identifier=symbol[7:].lower();headers={}
    if config.get('cryptoKey'):headers['x-cg-demo-api-key']=client.secret('stocks-crypto')
    result=client.get('https://api.coingecko.com/api/v3/coins/markets?'+urlencode({'vs_currency':'usd','ids':identifier,'sparkline':'true'}),headers)
    if not isinstance(result,list) or not result:raise Told('Coin is unavailable.')
    item=result[0];price=numeric(item.get('current_price'))
    if price is None:raise Told('Coin price is unavailable.')
    chart=series((item.get('sparkline_in_7d') or {}).get('price',[]));label='7 days'
    if config.get('intraday',True):
        try:
            intraday=client.get('https://api.coingecko.com/api/v3/coins/'+quote(identifier,safe='')+'/market_chart?vs_currency=usd&days=1',headers)
            points=series([p[1] for p in intraday.get('prices',[]) if isinstance(p,list) and len(p)>1])
            if points:chart=points;label='24 hours'
        except (ValueError,KeyError,TypeError,AttributeError):pass
    return dict(price=price,currency='USD',change=numeric(item.get('price_change_percentage_24h')),chart=chart,rangeLabel=label,asOf=str(item.get('last_updated','')),provider='CoinGecko',marketOpen=True,marketStateKnown=True,displaySymbol=str(item.get('symbol',identifier)).upper(),name=str(item.get('name',identifier)))


def local_action(client,event):
    action=event.get('action');identifier=str(event.get('id',''))
    def update(data):
        config=data.get('stocks',{});alerts=list(config.get('alerts',[]))
        if action=='saveAlert':
            symbol=symbols(event.get('symbol',''))
            if len(symbol)!=1 or symbol[0] not in config.get('symbols',['IBM']):raise Told('Choose a watchlist symbol.')
            mode=event.get('mode');threshold=numeric(event.get('threshold'))
            if mode not in ('above','below','change') or threshold is None or threshold<0:raise Told('Choose a valid threshold.')
            if len(alerts)>=40:raise Told('Remove an alert before adding another.')
            alerts.append(dict(id=uuid.uuid4().hex,symbol=symbol[0],mode=mode,threshold=threshold,fired=False,previous=None));config['monitor']=True
        else:
            if not re.fullmatch('[a-f0-9]{32}',identifier):raise Told('Choose an alert.')
            found=next((a for a in alerts if a.get('id')==identifier),None)
            if not found:raise Told('Choose a saved alert.')
            if action=='deleteAlert':alerts=[a for a in alerts if a['id']!=identifier]
            elif action=='rearmAlert':found.update(fired=False,previous=None)
            else:raise Told('Unknown alert action.')
        config['alerts']=alerts;data['stocks']=config
        return {'alerts':alerts,'monitoring':bool(config.get('monitor') and (config.get('ticker') or any(not a.get('fired') for a in alerts)))}
    return client.mutate(update)


def query(client):
    client.root.mkdir(parents=True,exist_ok=True,mode=0o700)
    fd=os.open(client.root/'.market.lock',os.O_RDWR|os.O_CREAT|os.O_NOFOLLOW,0o600)
    with os.fdopen(fd,'r+') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        return _query(client)


def _query(client):
    data=client.load();config=data.get('stocks',{});watch=symbols(','.join(config.get('symbols',['IBM'])));cache=data.get('stockCache',{});now=time.time();updates={};rows=[];failures=0
    for symbol in watch:
        old=cache.get(symbol,{})
        fresh=old.get('quote') and now-old.get('fetchedAt',0)<45
        backoff=now<old.get('retryAfter',0)
        stale=False;error=''
        if fresh:result=dict(old['quote'])
        elif backoff:
            result=dict(old.get('quote') or {});stale=bool(result);error='Provider temporarily unavailable; waiting before retry.'
        else:
            try:
                if symbol.startswith('CRYPTO:'):result=crypto(client,symbol,config)
                elif config.get('provider','yahoo')=='alpha':result=alpha(client,symbol,config)
                else:
                    try:result=yahoo(client,symbol)
                    except (ValueError,KeyError,TypeError,IndexError,AttributeError):
                        if config.get('twelveKey'):
                            try:result=twelve(client,symbol,config)
                            except (ValueError,KeyError,TypeError,IndexError,AttributeError):
                                if not config.get('alphaKey'):raise
                                result=alpha(client,symbol,config)
                        elif config.get('alphaKey'):result=alpha(client,symbol,config)
                        else:raise
                updates[symbol]={'quote':result,'fetchedAt':now,'retryAfter':0}
            except (ValueError,KeyError,TypeError,IndexError,AttributeError,OverflowError):
                result=dict(old.get('quote') or {});stale=bool(result);error='Quote unavailable or rate limited. Retry after five minutes.';updates[symbol]=dict(old,retryAfter=now+300)
        price=numeric(result.get('price'))
        if price is None:
            failures+=1;rows.append(dict(id=symbol,title=symbol,value='Unavailable',error=error,chart=[]));continue
        change=numeric(result.get('change'));currency=str(result.get('currency',''));formatted=f'{price:,.2f}' if abs(price)>=1 else format(price,'.8g')
        rows.append(dict(result,id=symbol,title=symbol,value=(currency+' ' if currency else '')+formatted,price=price,change=change,stale=stale,error=error,detail=('%+.2f%%'%change if change is not None else '')+' · '+str(result.get('asOf',''))))
    def save(current):
        current.setdefault('stockCache',{}).update(updates)
        if len(current['stockCache'])>100:current['stockCache']=dict(sorted(current['stockCache'].items(),key=lambda item:item[1].get('fetchedAt',0),reverse=True)[:100])
        current_config=current.get('stocks',{});alerts=current_config.get('alerts',[]);activities=[]
        for alert in alerts:
            row=next((r for r in rows if r['id']==alert.get('symbol')),None)
            if not row or row.get('stale') or row.get('price') is None or alert.get('fired'):continue
            value=abs(row['change']) if alert.get('mode')=='change' and row.get('change') is not None else row['price'] if alert.get('mode')!='change' else None
            if value is None:continue
            threshold=numeric(alert.get('threshold'))
            if threshold is None:continue
            matched=value<=threshold if alert.get('mode')=='below' else value>=threshold
            if alert.get('previous') is False and matched:
                alert['fired']=True;activities.append(dict(id='stock-alert-'+alert['id'],kind='stocks',title=row['title']+' · Price alert',value='%+.2f%%'%row['change'] if row.get('change') is not None else row['value'],subtitle=alert['mode']+' '+str(threshold)+' · '+row['value'],color='#30d158' if (row.get('change') or 0)>=0 else '#ff453a',ttl=10))
            alert['previous']=matched
        ticker=current_config.get('ticker','');highlight=next((r for r in rows if r['id']==ticker and not r.get('stale') and r.get('marketOpen') and r.get('change') is not None),None)
        if highlight:activities.append(dict(id='stock-ticker',kind='stocks',title=highlight['title'],value='%+.2f%%'%highlight['change'],subtitle=highlight['value'],color='#30d158' if highlight['change']>=0 else '#ff453a',ttl=min(3600,max(120,current_config.get('refreshSeconds',300) or 300)*2)))
        else:activities.append(dict(id='stock-ticker',remove=True))
        return alerts,activities,bool(current_config.get('monitor') and (ticker or any(not a.get('fired') for a in alerts)))
    alerts,activities,monitoring=client.mutate(save)
    if failures==len(watch):raise Told('No quotes are available. Check provider access or wait for the rate limit to reset.')
    return {'title':'Stocks & Crypto','rows':rows,'alerts':alerts,'activities':activities,'monitoring':monitoring,'note':'Real provider quotes may be delayed. A missing series is left empty; the chart range and provider timestamp are shown. Cached quotes are marked stale after a failed refresh.'}
