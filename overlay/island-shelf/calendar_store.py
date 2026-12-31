"""Local calendar storage and optional synchronization through configured vdirsyncer pairs."""
from pathlib import Path
from datetime import date,datetime,timedelta,timezone
import configparser,contextlib,fcntl,hashlib,json,os,re,signal,sqlite3,subprocess,sys,tempfile,threading,time,uuid

def text(value,limit,required=False):
 if not isinstance(value,str):raise ValueError('Expected text')
 value=value.strip()
 if len(value)>limit or (required and not value) or '\x00' in value:raise ValueError('Text is empty or too long')
 return value

def day(value):
 try:return date.fromisoformat(value).isoformat()
 except (TypeError,ValueError):raise ValueError('Use a valid date in YYYY-MM-DD format')

def clock(value):
 if not isinstance(value,str) or not re.fullmatch(r'(?:[01]\d|2[0-3]):[0-5]\d',value):raise ValueError('Use a valid time in HH:MM format')
 return value

def calendar_sync_pairs():
 config_dir=Path(os.environ.get('XDG_CONFIG_HOME') or Path.home()/'.config')
 legacy=Path.home()/'.vdirsyncer/config'
 default_path=legacy if legacy.exists() else config_dir/'vdirsyncer/config'
 path=Path(os.environ.get('VDIRSYNCER_CONFIG') or default_path)
 config=configparser.ConfigParser(interpolation=None)
 try:
  if not config.read(path):return {}
  pairs={}
  for section in config.sections():
   if not section.startswith('pair '):continue
   name=section[5:]
   if not re.fullmatch(r'[A-Za-z0-9_][A-Za-z0-9_.-]*',name):continue
   storages=[json.loads(config.get(section,key)) for key in ('a','b')]
   types={json.loads(config.get('storage '+storage,'type')) for storage in storages}
   if types=={'filesystem','caldav'}:
    local=next('storage '+key for key in storages if json.loads(config.get('storage '+key,'type'))=='filesystem')
    directory=Path(os.path.expandvars(json.loads(config.get(local,'path')))).expanduser()
    pairs[name]=directory
  return pairs
 except (OSError,ValueError,TypeError,configparser.Error):return {}

def synced_calendar_lists(pairs):
 lists={}
 for name,directory in pairs.items():
  if not directory.is_dir():continue
  children=[child for child in directory.iterdir() if child.is_dir() and not child.name.startswith('.')]
  directories=children if children and not any(directory.glob('*.ics')) else [directory]
  for folder in directories:
   identifier='caldav-list:'+hashlib.sha256(str(folder.resolve()).encode()).hexdigest()
   lists[identifier]=dict(id=identifier,name=name if folder==directory else name+' · '+folder.name,
                          color='#5dadff',external=True,visible=True,directory=folder)
 return lists

def after(start,event):
 # An event with a length instead of an end. Days are counted on the calendar, hours on the clock.
 try:length=event.decoded('DURATION',None)
 except (ValueError,TypeError,KeyError,AttributeError):length=None
 whole=not isinstance(start,datetime)
 if not isinstance(length,timedelta):length=timedelta(days=int(whole))
 if whole:return start+max(timedelta(days=1),length)
 return (start+timedelta(days=length.days)).astimezone(timezone.utc)+timedelta(seconds=length.seconds)
@contextlib.contextmanager
def within(seconds):
 """Some rules never end, or look for a 30 February until the year 9999. Only the main thread has the clock for it."""
 def stop(*_):raise TimeoutError
 if threading.current_thread() is not threading.main_thread():
  yield
  return
 before=signal.signal(signal.SIGALRM,stop);signal.setitimer(signal.ITIMER_REAL,seconds)
 try:yield
 finally:signal.setitimer(signal.ITIMER_REAL,0);signal.signal(signal.SIGALRM,before)
def until(event):
 """Where it starts and ends, with a time that has no zone only if the start has none."""
 start=event.decoded('DTSTART');end=event.decoded('DTEND',None) or after(start,event)
 if isinstance(start,datetime) and start.tzinfo is None and isinstance(end,datetime) and end.tzinfo:end=end.astimezone().replace(tzinfo=None)
 return start,end
def occurrences(events,first,last):
 """The days of a repeating event, from its rule, its exceptions and the ones that were moved: (event, start, end)."""
 from dateutil.rrule import rrulestr
 master=next((event for event in events if 'RECURRENCE-ID' not in event),None)
 moved=[event for event in events if 'RECURRENCE-ID' in event]
 result=[(event,*until(event)) for event in moved if 'DTSTART' in event and str(event.get('STATUS','')).upper()!='CANCELLED']
 if master is None:return result  # invited to one day of it
 start,end=until(master)
 whole=not isinstance(start,datetime);zone=None if whole else start.tzinfo
 def wall(value):
  # Counted on the clock where the event is: ten o'clock stays ten o'clock in summer.
  if not isinstance(value,datetime):return datetime.combine(value,datetime.min.time())
  return (value.astimezone(zone) if zone and value.tzinfo else value).replace(tzinfo=None)
 def back(value):
  if whole:return value.date()
  return zone.localize(value) if hasattr(zone,'localize') else value.replace(tzinfo=zone)
 def days(key):
  found=master.get(key,[])
  return [item.dt for part in (found if isinstance(found,list) else [found]) for item in part.dts]
 base=wall(start);length=wall(end)-base
 lowest=datetime.combine(first,datetime.min.time())-length-timedelta(days=1);highest=datetime.combine(last,datetime.max.time())
 lengths={}
 for value in days('RDATE'):
  if isinstance(value,tuple):lengths[wall(value[0])]=value[1] if isinstance(value[1],timedelta) else wall(value[1])-wall(value[0])
  else:lengths[wall(value)]=length
 found={base}|set(lengths)
 rules=master.get('RRULE',[])
 for rule in rules if isinstance(rules,list) else [rules]:
  if str((rule.get('FREQ') or [''])[0]).upper() in ('SECONDLY','MINUTELY','HOURLY'):return []  # khal shows the next days
  final=(rule.get('UNTIL') or [None])[0]
  if final is not None:final=wall(final)+(timedelta(0) if isinstance(final,datetime) else timedelta(days=1,seconds=-1))
  words=';'.join(part for part in rule.to_ical().decode().split(';') if not part.upper().startswith('UNTIL='))
  found|=set(rrulestr(words,dtstart=base).between(lowest,min(highest,final) if final else highest,inc=True))
 skipped=days('EXDATE')
 found-={wall(value) for value in skipped}
 whole_days={value for value in skipped if not isinstance(value,datetime)}
 found-={wall(event.decoded('RECURRENCE-ID')) for event in moved}
 return [(master,back(at),back(at+lengths.get(at,length))) for at in sorted(found) if lowest<=at<=highest and at.date() not in whole_days]+result
def event_times(start,end):
 if isinstance(start,datetime):
  start=start.astimezone()
  end=end.astimezone() if isinstance(end,datetime) else datetime.combine(end,datetime.min.time()).astimezone()
 # The end of whole days is the day after; some write the day itself.
 shown=end if isinstance(start,datetime) else max(start,end-timedelta(days=1))
 return dict(kind='event',day=start.date().isoformat() if isinstance(start,datetime) else start.isoformat(),
             end_day=shown.date().isoformat() if isinstance(shown,datetime) else shown.isoformat(),
             time=start.strftime('%H:%M') if isinstance(start,datetime) else '00:00',
             end_time=end.strftime('%H:%M') if isinstance(end,datetime) else '00:00',
             all_day=not isinstance(start,datetime))
def synced_items(pairs, include_sources=False):
 if not pairs:return []
 from icalendar import Calendar
 tasks=[]
 seen=set()
 first,last=date.today()-timedelta(days=62),date.today()+timedelta(days=186)
 often=[]
 patience=time.monotonic()+3
 remote_lists=synced_calendar_lists(pairs)
 for directory in set(pairs.values()):
  for pattern in ('*.ics','*/*.ics'):
   for path in directory.glob(pattern):
    if path in seen:continue
    seen.add(path)
    try:
     if path.stat().st_size>2_000_000:continue
     data=path.read_bytes()
     if b'BEGIN:VTODO' not in data.upper() and b'BEGIN:VEVENT' not in data.upper():continue
     repeating={}
     for todo in Calendar.from_ical(data).walk():
      if todo.name not in ('VTODO','VEVENT'):continue
      if todo.name=='VEVENT' and 'DTSTART' not in todo and 'RECURRENCE-ID' not in todo:continue
      if todo.name=='VEVENT' and any(key in todo for key in ('RRULE','RDATE','RECURRENCE-ID')):
       repeating.setdefault(str(todo.get('UID','')),[]).append(todo)
       continue
      due=(todo.get('DTSTART') if todo.name=='VEVENT' else todo.get('DUE')) or todo.get('DTSTART')
      when=due.dt if due else date.today()
      if isinstance(when,datetime):when=when.astimezone().date()
      if not isinstance(when,date):continue
      status=str(todo.get('STATUS','')).upper()
      if status=='CANCELLED':continue
      # Done long ago, and nobody knows when: it is not of today.
      if not due and status=='COMPLETED' and not include_sources:continue
      priority=int(todo.get('PRIORITY',0))
      identifier='caldav:'+hashlib.sha256((str(path.resolve())+'\0'+str(todo.get('UID',''))).encode()).hexdigest()
      list_id='caldav-list:'+hashlib.sha256(str(path.parent.resolve()).encode()).hexdigest()
      agenda=remote_lists.get(list_id)
      if agenda is None:continue
      row=dict(list_id=list_id,list_name=agenda['name'],id=identifier,revision=hashlib.sha256(data).hexdigest(),kind='task',external=True,title=str(todo.get('SUMMARY','')),
                        day=when.isoformat(),notes=str(todo.get('DESCRIPTION','')),completed=status=='COMPLETED',
                        priority=3 if 1<=priority<=4 else 2 if priority==5 else int(priority>5))
      row['uid']=str(todo.get('UID',''))
      if not due:row['undated']=True
      if 'RRULE' in todo or 'RECURRENCE-ID' in todo:row['repeats']=True
      if todo.name=='VEVENT':
       start=todo.decoded('DTSTART')
       end=todo.decoded('DTEND',None) or after(start,todo)
       row.update(event_times(start,end))
      if include_sources:row.update(path=path,uid=str(todo.get('UID','')))
      tasks.append(row)
     agenda=remote_lists.get('caldav-list:'+hashlib.sha256(str(path.parent.resolve()).encode()).hexdigest())
     if include_sources or agenda is None:continue
     for uid,events in repeating.items():
      if any('RECURRENCE-ID' not in event and str(event.get('STATUS','')).upper()=='CANCELLED' for event in events):continue
      try:
       if time.monotonic()>patience:raise TimeoutError
       with within(.5):days=occurrences(events,first,last)
      except (OSError,ValueError,TypeError,KeyError,AttributeError,OverflowError):continue
      for event,start,end in days:
       times=event_times(start,end)
       if times['end_day']<first.isoformat() or times['day']>last.isoformat():continue
       # Without an id it is only shown: saving one day would change them all.
       often.append(dict(times,list_id=agenda['id'],list_name=agenda['name'],id='',external=True,title=str(event.get('SUMMARY','')),
                         notes='',completed=False,priority=0,uid=uid))
    except (OSError,ValueError,TypeError,KeyError,AttributeError,OverflowError):continue
 return tasks+sorted(often,key=lambda row:(row['day'],row['time']))
def nearest(rows,limit=2000):
 """The island reads all of it twice a minute: of the repeating events, the days around today matter most."""
 today=date.today()
 far=lambda row:abs((date.fromisoformat(row['day'])-today).days)
 often=[row for row in rows if not row['id']]
 if len(often)<=limit:return rows
 kept={id(row) for row in sorted(often,key=far)[:limit]}
 return [row for row in rows if row['id'] or id(row) in kept]

def set_event_dates(component,event):
 start_day=date.fromisoformat(day(event.get('day')))
 end_day=date.fromisoformat(day(event.get('endDay') or event.get('day')))
 if end_day<start_day:raise ValueError('End must be after start')
 if event.get('allDay') is True:
  start,end=start_day,end_day+timedelta(days=1)
 else:
  start=datetime.combine(start_day,datetime.strptime(clock(event.get('time','09:00')),'%H:%M').time()).astimezone()
  end=datetime.combine(end_day,datetime.strptime(clock(event.get('endTime','10:00')),'%H:%M').time()).astimezone()
  if end<=start:raise ValueError('End must be after start')
 for key in ('DTSTART','DTEND','DURATION'):component.pop(key,None)
 # In UTC: the name Python gives the zone here (CEST, -03) means nothing to another calendar.
 if isinstance(start,datetime):start,end=start.astimezone(timezone.utc),end.astimezone(timezone.utc)
 component.add('DTSTART',start)
 component.add('DTEND',end)

def create_synced_item(event):
 from icalendar import Calendar,Todo,Event
 from datetime import timezone
 if event.get('kind') not in ('task','event'):raise ValueError('Choose an event or task.')
 agenda=synced_calendar_lists(calendar_sync_pairs()).get(event.get('listId'))
 if agenda is None:raise ValueError('Calendar no longer exists. Refresh the calendar.')
 title=text(event.get('title',''),500,True)
 notes=text(event.get('notes',''),10000)
 due=date.fromisoformat(day(event.get('day')))
 priority=event.get('priority',0)
 if type(priority) is not int or priority not in (0,1,2,3):raise ValueError('Choose a valid priority')
 calendar=Calendar()
 calendar.add('PRODID','-//Quickintosh//Calendar//EN')
 calendar.add('VERSION','2.0')
 todo=Event() if event.get('kind')=='event' else Todo()
 identifier=str(uuid.uuid4())
 for key,value in [('UID',identifier),('DTSTAMP',datetime.now(timezone.utc)),
                   ('SUMMARY',title),('DESCRIPTION',notes),('DUE',due),
                   ('PRIORITY',[0,9,5,1][priority]),('STATUS','NEEDS-ACTION')]:
  todo.add(key,value)
 if event.get('kind')=='event':
  todo.pop('DUE',None)
  todo.pop('STATUS',None)
  set_event_dates(todo,event)
 calendar.add_component(todo)
 temporary=None
 try:
  with tempfile.NamedTemporaryFile(dir=agenda['directory'],prefix='.quickintosh-',delete=False) as stream:
   temporary=Path(stream.name)
   stream.write(calendar.to_ical())
   stream.flush()
   os.fsync(stream.fileno())
  os.link(temporary,agenda['directory']/(identifier+'.ics'))
 finally:
  if temporary and temporary.exists():temporary.unlink()

def update_synced_item(event):
 from icalendar import Calendar
 rows=synced_items(calendar_sync_pairs(),include_sources=True)
 row=next((item for item in rows if item['id']==event.get('id')),None)
 if row is None:raise ValueError('Task no longer exists. Refresh the calendar.')
 path=row['path']
 with path.with_suffix(path.suffix+'.quickintosh-lock').open('a') as lock:
  fcntl.flock(lock,fcntl.LOCK_EX)
  data=path.read_bytes()
  if hashlib.sha256(data).hexdigest()!=event.get('revision'):
   raise ValueError('This task changed elsewhere. Refresh before trying again.')
  calendar=Calendar.from_ical(data)
  matches=[todo for todo in calendar.walk('VEVENT' if row['kind']=='event' else 'VTODO') if str(todo.get('UID',''))==row['uid']]
  if len(matches)!=1:raise ValueError('This task requires editing in its calendar application.')
  todo=matches[0]
  if event.get('operation')=='delete':
   calendar.subcomponents.remove(todo)
   if not any(component.name in ('VEVENT','VTODO','VJOURNAL') for component in calendar.subcomponents):
    path.unlink()
    return
  elif event.get('operation')=='save':
   title=text(event.get('title',''),500,True)
   notes=text(event.get('notes',''),10000)
   due=date.fromisoformat(day(event.get('day'))) if event.get('day') or not row.get('undated') else None
   priority=event.get('priority',0)
   if type(priority) is not int or priority not in (0,1,2,3):raise ValueError('Choose a valid priority')
   todo['SUMMARY']=title
   todo['DESCRIPTION']=notes
   todo['PRIORITY']=[0,9,5,1][priority]
   if row['kind']=='event':
    set_event_dates(todo,event)
   else:
    # The list shows the day it is here. The same day leaves the date alone, and a task without one stays without.
    if due and (row.get('undated') or due.isoformat()!=row['day']):
     previous=todo.get('DUE')
     if previous and isinstance(previous.dt,datetime):
      if previous.dt.tzinfo:due=datetime.combine(due,previous.dt.astimezone().time()).astimezone().astimezone(previous.dt.tzinfo)
      else:due=datetime.combine(due,previous.dt.time())
     todo.pop('DUE',None)
     todo.add('DUE',due)
  else:
   if row['kind']!='task':raise ValueError('Only tasks can be completed')
   if 'RRULE' in todo:raise ValueError('This task requires editing in its calendar application.')
   todo['STATUS']='COMPLETED' if event.get('completed') is True else 'NEEDS-ACTION'
   todo['PERCENT-COMPLETE']=100 if event.get('completed') is True else 0
   todo.pop('COMPLETED',None)
   if event.get('completed') is True:
    from datetime import timezone
    todo.add('COMPLETED',datetime.now(timezone.utc))
  temporary=None
  try:
   with tempfile.NamedTemporaryFile(dir=path.parent,prefix='.quickintosh-',delete=False) as stream:
    temporary=Path(stream.name)
    stream.write(calendar.to_ical())
    stream.flush()
    os.fsync(stream.fileno())
   os.chmod(temporary,path.stat().st_mode & 0o777)
   os.replace(temporary,path)
  finally:
   if temporary and temporary.exists():temporary.unlink()

class CalendarStore:
 def __init__(self,root=None):
  self.root=Path(root or Path.home()/'.local/state/quickintosh/island-shelf');self.root.mkdir(mode=0o700,parents=True,exist_ok=True)
  self.db=sqlite3.connect(self.root/'calendar.sqlite',timeout=3);self.db.row_factory=sqlite3.Row
  self.db.execute('PRAGMA foreign_keys=ON');self.db.executescript('''CREATE TABLE IF NOT EXISTS lists(id TEXT PRIMARY KEY,name TEXT NOT NULL,color TEXT NOT NULL,visible INTEGER NOT NULL DEFAULT 1);
CREATE TABLE IF NOT EXISTS entries(id TEXT PRIMARY KEY,list_id TEXT NOT NULL REFERENCES lists(id),kind TEXT NOT NULL,title TEXT NOT NULL,day TEXT NOT NULL,time TEXT NOT NULL,end_day TEXT NOT NULL,end_time TEXT NOT NULL,all_day INTEGER NOT NULL,completed INTEGER NOT NULL DEFAULT 0,priority INTEGER NOT NULL DEFAULT 0,notes TEXT NOT NULL DEFAULT '',revision INTEGER NOT NULL DEFAULT 1);
CREATE INDEX IF NOT EXISTS entries_day ON entries(day);''')
  self.db.execute("INSERT OR IGNORE INTO lists(id,name,color) VALUES('personal','Personal','#5dadff')");self.db.commit()
 def close(self):self.db.close()
 def natural(self,value,today=None):
  title=text(value,500,True);base=today or date.today();chosen=base
  list_id='personal'
  mention=re.search(r'(?<!\S)@(?=\S)',title)
  if mention:
   names=self.db.execute('SELECT id,name FROM lists ORDER BY length(name) DESC,id')
   for row in names:
    matched=re.match(re.escape(row['name'])+r'(?=\s|$)',title[mention.end():],re.IGNORECASE)
    if matched:
     list_id=row['id']
     title=(title[:mention.start()]+title[mention.end()+matched.end():]).strip()
     break
   else:raise ValueError('Choose an existing list after @')
  # Not "por la mañana" and "esta mañana": there it is the morning.
  match=re.search(r'(?i)\b(day after tomorrow|pasado mañana|depois de amanhã|depois de amanha|today|tomorrow|hoy|(?<!\bla )(?<!\besta )mañana|hoje|amanhã|amanha)\b',title)
  if match:
   word=match[1].lower();chosen=base+timedelta(days=0 if word in ('today','hoy','hoje') else 2 if ' ' in word else 1);title=(title[:match.start()]+title[match.end():]).strip()
  match=re.search(r'\b\d{4}-\d{2}-\d{2}\b',title)
  if match:chosen=date.fromisoformat(day(match[0]));title=(title[:match.start()]+title[match.end():]).strip()
  return dict(title=text(title,500,True),day=chosen.isoformat(),listId=list_id)
 def handle(self,event):
  action=event.get('operation','query')
  with self.db:
   if action=='saveList':
    name=text(event.get('name',''),80,True);color=event.get('color','#5dadff')
    if not isinstance(color,str) or not re.fullmatch(r'#[0-9a-fA-F]{6}',color):raise ValueError('Use a six-digit list color')
    identifier=event.get('id') or str(uuid.uuid4());existing=self.db.execute('SELECT id FROM lists WHERE id=?',(identifier,)).fetchone()
    if existing:self.db.execute('UPDATE lists SET name=?,color=? WHERE id=?',(name,color,identifier))
    else:self.db.execute('INSERT INTO lists(id,name,color) VALUES(?,?,?)',(identifier,name,color))
   elif action=='visibility':
    cursor=self.db.execute('UPDATE lists SET visible=? WHERE id=?',(1 if event.get('visible') is True else 0,text(event.get('id',''),80,True)))
    if cursor.rowcount!=1:raise ValueError('List no longer exists')
   elif action=='save' and not event.get('id') and str(event.get('listId','')).startswith('caldav-list:'):
    create_synced_item(event)
   elif action=='save' and str(event.get('id','')).startswith('caldav:'):
    update_synced_item(event)
   elif action=='save':
    kind=event.get('kind','event')
    if kind not in ('event','task'):raise ValueError('Unknown calendar item')
    title=text(event.get('title',''),500,True);start=day(event.get('day'));end=day(event.get('endDay') or start);start_time=clock(event.get('time','09:00'));end_time=clock(event.get('endTime','10:00'));all_day=event.get('allDay') is True
    if kind=='event' and ((end<start) or (not all_day and end==start and end_time<=start_time)):raise ValueError('End must be after start')
    if kind=='task':end=start
    priority=event.get('priority',0)
    if type(priority) is not int or priority not in (0,1,2,3):raise ValueError('Choose a valid priority')
    list_id=text(event.get('listId','personal'),80,True)
    if not self.db.execute('SELECT id FROM lists WHERE id=?',(list_id,)).fetchone():raise ValueError('Choose an existing calendar')
    identifier=event.get('id') or str(uuid.uuid4());notes=text(event.get('notes',''),10000);values=(list_id,kind,title,start,start_time,end,end_time,int(all_day),priority,notes)
    if event.get('id'):
     cursor=self.db.execute('UPDATE entries SET list_id=?,kind=?,title=?,day=?,time=?,end_day=?,end_time=?,all_day=?,priority=?,notes=?,revision=revision+1 WHERE id=? AND revision=?',values+(identifier,event.get('revision')))
     if cursor.rowcount!=1:raise ValueError('This item changed elsewhere; reopen it before saving')
    else:self.db.execute('INSERT INTO entries(list_id,kind,title,day,time,end_day,end_time,all_day,priority,notes,id) VALUES(?,?,?,?,?,?,?,?,?,?,?)',values+(identifier,))
   elif action=='complete' and str(event.get('id','')).startswith('caldav:'):
    update_synced_item(event)
   elif action=='delete' and str(event.get('id','')).startswith('caldav:'):
    update_synced_item(event)
   elif action in ('delete','complete'):
    identifier=text(event.get('id',''),80,True);revision=event.get('revision')
    if action=='delete':cursor=self.db.execute('DELETE FROM entries WHERE id=? AND revision=?',(identifier,revision))
    else:cursor=self.db.execute("UPDATE entries SET completed=?,revision=revision+1 WHERE id=? AND revision=? AND kind='task'",(int(event.get('completed') is True),identifier,revision))
    if cursor.rowcount!=1:raise ValueError('This item changed elsewhere; refresh before trying again')
   elif action=='capture':
    parsed=self.natural(event.get('text',''));result=self.handle(dict(parsed,operation='save',kind='task',priority=event.get('priority',0)));result['capturedDay']=parsed['day'];return result
   elif action=='sync':
    pairs=calendar_sync_pairs()
    if not pairs:raise ValueError('No filesystem and CalDAV calendar pair configured')
    try:
     subprocess.run(['vdirsyncer','sync',*pairs],stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,timeout=90,check=True)
    except (OSError,subprocess.SubprocessError):
     raise ValueError('Calendar sync failed. Check the connection and vdirsyncer configuration.')
   elif action!='query':raise ValueError('Unknown calendar operation')
  pairs=calendar_sync_pairs()
  remote_lists=synced_calendar_lists(pairs)
  with self.db:
   for agenda in remote_lists.values():
    self.db.execute('INSERT INTO lists(id,name,color) VALUES(?,?,?) ON CONFLICT(id) DO UPDATE SET name=excluded.name',
                    (agenda['id'],agenda['name'],agenda['color']))
  lists=[dict(row) for row in self.db.execute('SELECT * FROM lists ORDER BY name COLLATE NOCASE,id')]
  # Fixed bounds keep a malformed imported collection from blocking the shell.
  rows=[dict(row) for row in self.db.execute('SELECT e.*,l.name AS list_name,l.color FROM entries e JOIN lists l ON l.id=e.list_id WHERE l.visible=1 ORDER BY day,completed,priority DESC,time,title LIMIT 2000')]
  for row in rows:row.update(all_day=bool(row['all_day']),completed=bool(row['completed']))
  for agenda in lists:
   agenda['external']=agenda['id'] in remote_lists
  visibility={agenda['id']:agenda['visible'] for agenda in lists}
  remote_items=synced_items(pairs)
  remote_rows=nearest([task for task in remote_items if visibility.get(task['list_id'])])
  return dict(entries=rows+remote_rows,lists=lists,canSync=bool(pairs),managedEventUids=sorted({item['uid'] for item in remote_items if item['kind']=='event'}))

def main():
 store=CalendarStore()
 try:
  raw=sys.stdin.readline(131073)
  if len(raw)>131072:raise ValueError('Calendar request is too large')
  event=json.loads(raw)
  if not isinstance(event,dict):raise ValueError('Expected a calendar request')
  print(json.dumps(store.handle(event),ensure_ascii=False))
 except (ValueError,TypeError,sqlite3.Error) as exc:print(json.dumps(dict(error=str(exc)[:240]),ensure_ascii=False))
 finally:store.close()
if __name__=='__main__':main()
