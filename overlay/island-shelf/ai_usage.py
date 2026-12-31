"""Local usage receipts. Persist/transmit no message text; count metadata only."""
from collections import defaultdict
from datetime import datetime, timedelta
from pathlib import Path
import hashlib
import json
import os
import re
import subprocess
import time


def timestamp(value):
    try:
        parsed=datetime.fromisoformat(str(value).replace('Z','+00:00'))
        return parsed.astimezone()
    except (ValueError,TypeError,OverflowError):return None


def number(value):
    return max(0,value) if isinstance(value,int) and not isinstance(value,bool) else 0


def git_counts(home,candidates,start=None,selected_day=None,seconds=2):
    """Read only commit metadata for repositories named in local AI sessions.
    Co-author trailers establish assisted commits, never surviving AI attribution.
    Paths, commit messages, author names and source contents are not returned.
    """
    result=dict(repositories=0,commits=0,aiCoauthoredCommits=0,partial=False)
    deadline=time.monotonic()+seconds;seen=set()
    for candidate in sorted(candidates)[:20]:
        try:
            path=Path(candidate).resolve()
            if not path.is_relative_to(home.resolve()) or not path.is_dir():continue
            remaining=deadline-time.monotonic()
            if remaining<=0:result['partial']=True;break
            env=dict(os.environ,GIT_NO_REPLACE_OBJECTS='1',GIT_OPTIONAL_LOCKS='0',GIT_TERMINAL_PROMPT='0',GIT_CONFIG_GLOBAL='/dev/null',GIT_CONFIG_SYSTEM='/dev/null')
            command=['git','--no-pager','-C',str(path),'-c','core.hooksPath=/dev/null','-c','core.fsmonitor=false']
            top=subprocess.run(command+['rev-parse','--show-toplevel'],capture_output=True,text=True,timeout=min(1,remaining),env=env)
            if top.returncode:continue
            root=Path(top.stdout.strip()).resolve()
            if root in seen or not root.is_relative_to(home.resolve()):continue
            seen.add(root);result['repositories']+=1
            remaining=deadline-time.monotonic()
            if remaining<=0:result['partial']=True;break
            log=subprocess.run(command+['log','--no-show-signature','--max-count=2000','--format=%aI%x00%(trailers:key=Co-authored-by)%x1e'],capture_output=True,text=True,timeout=min(1,remaining),env=env)
            if log.returncode or len(log.stdout)>2_000_000:result['partial']=True;continue
            entries=[entry for entry in log.stdout.split('\x1e') if '\x00' in entry]
            if len(entries)>=2000:result['partial']=True
            for entry in entries:
                stamp,body=entry.strip().split('\x00',1);moment=timestamp(stamp)
                if not moment or (start and moment.date()<start) or (selected_day and moment.date()!=selected_day):continue
                result['commits']+=1
                if any(re.match(r'(?i)^co-authored-by:\s*.*(?:claude|codex|copilot|cursor|aider|openai|anthropic)',line) for line in body.splitlines()):result['aiCoauthoredCommits']+=1
        except (OSError,ValueError,UnicodeError,subprocess.SubprocessError):result['partial']=True
    if len(candidates)>20:result['partial']=True
    return result


def milestones(days):
    """Deterministic local stamps derived from counts, not synthetic rewards."""
    earned=[]
    for title,metric,levels in [('Time together','activeSeconds',[3600,10800,21600]),('Conversation','assistantWords',[1000,10000,50000]),('Tokens','output',[10000,100000,1000000])]:
        for tier,threshold in zip(['Silver','Gold','Platinum'],levels):
            dates=[day for day,value in days.items() if value[metric]>=threshold]
            earned.append(dict(title=title,tier=tier,threshold=threshold,earnedOn=min(dates) if dates else '',progress=min(1,max([value[metric]/threshold for value in days.values()] or [0]))))
    return earned


def scan(home=None,scope='all',seconds=3):
    home=Path(home or Path.home());now=datetime.now().astimezone();deadline=time.monotonic()+seconds
    selected_day=None
    if re.fullmatch(r'\d{4}-\d{2}-\d{2}',str(scope)):
        try:selected_day=datetime.strptime(scope,'%Y-%m-%d').date()
        except ValueError:scope='all'
    elif scope not in ('all','today','week','month'):scope='all'
    start={'today':now.date(),'week':(now-timedelta(days=now.weekday())).date(),'month':now.date().replace(day=1)}.get(scope)
    days=defaultdict(lambda:dict(input=0,output=0,userWords=0,assistantWords=0,prompts=0,toolCalls=0,events=0,activeSeconds=0))
    available_days=set();repositories=set();models=defaultdict(int);first_prompt=last_prompt=None;hours=defaultdict(int);sessions=0;input_total=output_total=0;partial=False;longest=0;undated=0;files=0
    for root,kind in [(home/'.codex/sessions','codex'),(home/'.claude/projects','claude')]:
        for path in root.rglob('*.jsonl') if root.exists() else []:
            if time.monotonic()>deadline or files>=1000:partial=True;break
            files+=1
            try:
                if path.is_symlink() or path.stat().st_size>20_000_000:partial=True;continue
                previous_in=previous_out=0;seen={};words_seen={};prompt_seen=set();tools_seen=set();current_model='';first=last=None;session_used=False;session_undated=False
                with path.open() as stream:
                    for line_index,line in enumerate(stream):
                        if time.monotonic()>deadline:partial=True;break
                        if len(line)>2_000_000:partial=True;continue
                        try:event=json.loads(line)
                        except ValueError:continue
                        if not isinstance(event,dict):continue
                        moment=timestamp(event.get('timestamp'));date=moment.date() if moment else None
                        if date:available_days.add(date.isoformat())
                        included=(date==selected_day) if selected_day else (not start or (date is not None and date>=start))
                        candidate=event.get('cwd') or (event.get('payload',{}).get('cwd') if isinstance(event.get('payload'),dict) else None)
                        if isinstance(candidate,str) and len(repositories)<21:repositories.add(candidate)
                        if moment:
                            if first is None:first=moment
                            if included:
                                day=days[date.isoformat()];day['events']+=1;hours[moment.hour]+=1
                                if last and last.date()==date:
                                    gap=(moment-last).total_seconds()
                                    if 0<gap<=300:day['activeSeconds']+=gap
                            last=moment
                        delta_in=delta_out=0;text='';role='';tools=[];word_identifier=event.get('id') or event.get('timestamp') or line_index
                        if kind=='codex':
                            payload=event.get('payload')
                            if not isinstance(payload,dict):continue
                            model=payload.get('model')
                            if isinstance(model,str) and re.fullmatch(r'[A-Za-z0-9._:/-]{1,100}',model):current_model=model
                            if event.get('type')=='response_item' and payload.get('type') in ('function_call','custom_tool_call'):tools=[str(payload.get('call_id') or payload.get('id') or line_index)]
                            info=payload.get('info') or {};usage=info.get('total_token_usage') if isinstance(info,dict) else None
                            if payload.get('type')=='token_count' and isinstance(usage,dict):
                                current_in=number(usage.get('input_tokens'));current_out=number(usage.get('output_tokens'))
                                delta_in=current_in-previous_in if current_in>=previous_in else current_in
                                delta_out=current_out-previous_out if current_out>=previous_out else current_out
                                previous_in=current_in;previous_out=current_out
                            if event.get('type')=='event_msg' and payload.get('type') in ('agent_message','user_message'):
                                role='assistant' if payload['type']=='agent_message' else 'user';text=payload.get('message','');word_identifier=payload.get('id') or word_identifier
                        else:
                            message=event.get('message')
                            if not isinstance(message,dict):continue
                            model=message.get('model')
                            if isinstance(model,str) and re.fullmatch(r'[A-Za-z0-9._:/-]{1,100}',model):current_model=model
                            usage=message.get('usage') or {};identifier=message.get('id');word_identifier=identifier or word_identifier;role=message.get('role',event.get('type',''))
                            if identifier and isinstance(usage,dict):
                                current=(number(usage.get('input_tokens')),number(usage.get('output_tokens')));old=seen.get(identifier,(0,0))
                                delta_in=max(0,current[0]-old[0]);delta_out=max(0,current[1]-old[1]);seen[identifier]=(max(old[0],current[0]),max(old[1],current[1]))
                            content=message.get('content','')
                            if isinstance(content,list):tools=[str(block.get('id') or str(line_index)+'-'+str(index)) for index,block in enumerate(content) if isinstance(block,dict) and block.get('type')=='tool_use']
                            text=content if isinstance(content,str) else ' '.join(block.get('text','') for block in content if isinstance(block,dict) and isinstance(block.get('text'),str)) if isinstance(content,list) else ''
                        if not included:continue
                        session_used=True;input_total+=delta_in;output_total+=delta_out
                        if current_model:models[current_model]+=delta_in+delta_out
                        if date:
                            day=days[date.isoformat()];day['input']+=delta_in;day['output']+=delta_out
                            for identifier in tools:
                                if identifier not in tools_seen:day['toolCalls']+=1;tools_seen.add(identifier)
                            if role=='user' and isinstance(text,str) and text.strip(): # results of tools come as the user too, without a text
                                identifier=str(word_identifier)
                                if identifier not in prompt_seen:
                                    day['prompts']+=1;prompt_seen.add(identifier)
                                    if moment:first_prompt=min(first_prompt,moment) if first_prompt else moment;last_prompt=max(last_prompt,moment) if last_prompt else moment
                            if isinstance(text,str) and role in ('user','assistant'):
                                fingerprint=hashlib.sha256((role+'\0'+str(word_identifier)).encode()).digest()
                                count=len(text.split());previous=words_seen.get(fingerprint,0)
                                day[role+'Words']+=max(0,count-previous);words_seen[fingerprint]=max(previous,count)
                        elif delta_in or delta_out:session_undated=True
                if session_used:sessions+=1
                if session_undated:undated+=1
                if first and last:longest=max(longest,max(0,(last-first).total_seconds()))
            except (OSError,ValueError,TypeError,OverflowError):partial=True;continue
    git=git_counts(home,repositories,start,selected_day)
    stamps=milestones(days)
    streak=longest_streak=0;previous_day=None
    for day in sorted(days):
        current=datetime.strptime(day,'%Y-%m-%d').date()
        streak=streak+1 if previous_day and current-previous_day==timedelta(days=1) else 1
        longest_streak=max(longest_streak,streak);previous_day=current
    active=sum(d['activeSeconds'] for d in days.values());user_words=sum(d['userWords'] for d in days.values());assistant_words=sum(d['assistantWords'] for d in days.values())
    rows=[{'title':'Sessions scanned','value':str(sessions)},{'title':'Input tokens','value':str(input_total)},{'title':'Output tokens','value':str(output_total)},
          {'title':'Active event time','value':'%dh %02dm'%(int(active//3600),int(active%3600//60))},
          {'title':'Your words','value':str(user_words)},{'title':'Assistant words','value':str(assistant_words)}]
    rows.extend([{'title':'Longest activity streak','value':str(longest_streak)+' days'},{'title':'Local git commits','value':str(git['commits'])},{'title':'AI co-authored commits','value':str(git['aiCoauthoredCommits'])}])
    rows.extend([{'title':'Prompts','value':str(sum(d['prompts'] for d in days.values()))},{'title':'Tool calls','value':str(sum(d['toolCalls'] for d in days.values()))}])
    if first_prompt and last_prompt:rows.append({'title':'First to last prompt','value':first_prompt.strftime('%H:%M')+' – '+last_prompt.strftime('%H:%M')})
    if models:rows.append({'title':'Most used recorded model','value':max(models,key=models.get)})
    if hours:rows.append({'title':'Busiest local hour','value':'%02d:00'%max(hours,key=hours.get)})
    if days:rows.append({'title':'Busiest day','value':max(days,key=lambda day:days[day]['events'])})
    if longest and scope=='all':rows.append({'title':'Longest observed session span','value':'%.1f h'%(longest/3600)})
    note='Local counters only; no conversation text is saved or transmitted. Active time sums gaps of up to five minutes between events. '
    if undated:note+='Undated usage is included only in all-time totals. '
    if partial:note+='Scan limit reached; this receipt is partial. '
    if git['partial']:note+='Git scan is partial. '
    note+='Costs and surviving AI code are not inferred. Git counts only repositories named in local sessions and AI co-author trailers, not ownership of individual lines.'
    return {'title':'Local AI Stats','scope':scope,'rows':rows,'days':[dict(date=date,**value) for date,value in sorted(days.items())],
            'availableDays':sorted(available_days),'git':git,'rewards':stamps,'receipt':{'activeSeconds':round(active),'inputTokens':input_total,'outputTokens':output_total,'userWords':user_words,'assistantWords':assistant_words,'sessions':sessions,'partial':partial},'note':note}
