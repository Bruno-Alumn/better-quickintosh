"""A single QuickGaming audio session, shared over MPRIS with the Island.

No media daemon is started at login. Only a chosen track starts mpv, using
an inherited socket pair. No IPC server, user scripts, video window or URL
on the player's command line. All state changes run on GLib's main thread.
"""
from __future__ import annotations

from contextlib import suppress
import hashlib
import json
import os
import random
import secrets
import signal
import socket
import subprocess
import sys
import threading
import time

from gi.repository import GLib, GLibUnix

import music_library as library
from music_library import MusicError
import music_mpris

FREQUENCIES = (32,64,125,250,500,1000,2000,4000,8000,16000)
PRESETS = {
    "flat":[0]*10,
    "voice":[-4,-3,-2,0,2,3,4,2,0,-2],
    "bass":[5,5,3,1,0,0,0,0,1,1],
    "acoustic":[0,1,3,2,0,0,2,3,2,0],
    "night":[-6,-4,-2,0,1,2,1,0,-1,-4],
    "electronic":[3,4,1,0,-2,0,2,1,3,2],
}
SPEEDS=(.5,.75,.9,1.,1.1,1.25,1.5,1.75,2.)
DEFAULTS={"volume":65,"speed":1.,"loop":"None","shuffle":False,"normalize":False,
          "gains":[0]*10,"eq":True,"sleep":0,"pitch":0,"custom":{}}
MAX_QUEUE=200


def clean_settings(raw):
    prefs={**DEFAULTS}
    if not isinstance(raw,dict):return prefs
    for key in prefs:
        value=raw.get(key)
        if key=="volume" and type(value) is int and 0<=value<=100:prefs[key]=value
        if key=="speed" and value in SPEEDS:prefs[key]=value
        if key=="loop" and value in ("None","Playlist","Track"):prefs[key]=value
        if key in ("eq","shuffle","normalize") and type(value) is bool:prefs[key]=value
        if key=="pitch" and type(value) is int and -6<=value<=6:prefs[key]=value
        if key=="gains" and valid_gains(value):prefs[key]=value
        if key=="custom" and isinstance(value,dict):
            prefs[key]={library.text(k,30):v for k,v in list(value.items())[:12] if valid_gains(v) and library.text(k,30)}
    return prefs


def valid_gains(gains):
    return isinstance(gains,list) and len(gains)==10 and all(type(g) is int and -12<=g<=12 for g in gains)


def audio_filter(prefs):
    filters=[]
    if prefs["normalize"]:filters.append("dynaudnorm=f=150:g=7:m=5")
    if prefs["pitch"]:
        # Compensate tempo to leave the song duration unchanged.
        ratio=pow(2,prefs["pitch"]/12)
        filters+=["aresample=48000",f"asetrate={round(48000*ratio)}","aresample=48000",f"atempo={1/ratio:.6f}"]
    gains=prefs["gains"]
    if prefs["eq"] and any(gains):
        if max(gains)>0:filters.append("volume=-"+str(max(gains))+"dB")
        filters += [f"equalizer=f={f}:t=o:w=1:g={g}" for f,g in zip(FREQUENCIES,gains) if g]
    return "lavfi=["+",".join(filters)+"]" if filters else ""


class Playback:
    def __init__(self,db,send,now=time.monotonic):
        self.db=db
        self.send=send
        self.clock=now
        self.queue=[]
        self.current=""
        self.original=[]
        self.bus=None
        self.status="Stopped"
        self.socket=None
        self.child=None
        self.watcher=None
        self.buffer=b""
        self.pending=False
        self.serial=0
        self.paused=False
        self.error=""
        self.sleep=0
        self.position=0
        self.length=0
        self.origin=now()
        self.target=0
        self.write_later=0
        self.preferences=clean_settings(self.read("effects"))
        self.loop=GLib.MainLoop()
        self.restore()
        self.finished=False
        self.advancing=False
        self.failures=0

    @property
    def index(self):
        return next((i for i,t in enumerate(self.queue) if t["handle"]==self.current),-1)

    @property
    def track(self):
        idx=self.index
        return self.queue[idx] if idx>=0 else None

    @property
    def revision(self):
        return hashlib.sha256(",".join(item["handle"] for item in self.queue).encode()).hexdigest()[:24]

    def read(self,key):
        row=self.db.execute("SELECT value FROM preferences WHERE key=?",(key,)).fetchone()
        if row:
            with suppress(ValueError):return json.loads(row[0])
        return None

    def save(self):
        self.write_later=0
        with self.db:
            state={"queue":[song["id"] for song in self.queue],"index":self.index,"position":self.seconds()}
            prefs={**self.preferences,"sleep":0}
            self.db.executemany("INSERT OR REPLACE INTO preferences VALUES (?,?)",
                                ((k,json.dumps(v)) for k,v in (("effects",prefs),("session",state))))
        return False

    def restore(self):
        session=self.read("session")
        if not isinstance(session,dict) or not isinstance(session.get("queue"),list):return
        for i,item in enumerate(session["queue"][:MAX_QUEUE]):
            with suppress(MusicError):
                if not isinstance(item,str):continue
                song=self.song(item)
                self.queue.append(song)
                if i==session.get("index"):
                    self.current=song["handle"]
                    self.length=song["seconds"]
                    self.position=library.duration(session.get("position"))

    def song(self,key):
        row=dict(library.by_id(self.db,key))
        row["handle"]="/org/mpris/MediaPlayer2/Track/t"+secrets.token_hex(12)
        return row

    def snapshot(self):
        items=[{**library.public(item),"handle":item["handle"]} for item in self.queue]
        return dict(queue=items,current=self.current,position=self.seconds(),duration=self.length,
                    status=self.status,pending=self.pending,preferences=self.preferences,revision=self.revision,
                    presets=list(PRESETS),frequencies=FREQUENCIES,speeds=SPEEDS,error=self.error)

    def publish(self, *, queue=False, metadata=False, seek=False):
        if self.finished:return
        self.send(self.snapshot())
        if self.bus:self.bus.notify(queue,metadata,seek)
        if not self.write_later:self.write_later=GLib.timeout_add(1500,self.save)

    def seconds(self):
        delta=(self.clock()-self.origin)*self.preferences["speed"] if self.status=="Playing" else 0
        return max(0,min(self.length or 86400,self.position+delta))

    def process(self):
        if self.child and self.child.poll() is None:return
        self.disconnect()
        parent,child=socket.socketpair()
        args=["mpv","--no-config","--no-terminal","--idle=yes","--force-window=no","--video=no",
              "--load-scripts=no","--no-ytdl","--no-input-default-bindings","--no-input-vo-keyboard",
              "--audio-client-name=QuickGaming","--audio-display=no","--sub-auto=no","--audio-file-auto=no",
              "--autoload-files=no","--access-references=no","--load-unsafe-playlists=no","--osc=no",
              "--cache-secs=6","--demuxer-max-bytes=16MiB","--demuxer-max-back-bytes=2MiB",
              "--network-timeout=12","--audio-pitch-correction=yes","--volume-max=100",
              "--input-ipc-client=fd://"+str(child.fileno())]
        # The packaged desktop also sets QUICKINTOSH_ISOLATED for its runtime.
        if os.getenv("WLR_BACKENDS")=="headless":args.append("--ao=null")
        try:
            self.child=subprocess.Popen(args,stdin=subprocess.DEVNULL,stdout=subprocess.DEVNULL,
                 stderr=subprocess.DEVNULL,pass_fds=[child.fileno()])
        except OSError:
            parent.close()
            raise MusicError("playback")
        finally:child.close()
        self.socket=parent
        self.socket.settimeout(.3)
        self.buffer=b""
        self.watcher=GLib.io_add_watch(parent.fileno(),GLib.PRIORITY_DEFAULT,GLib.IO_IN|GLib.IO_HUP|GLib.IO_ERR,self.receive)
        self.apply("volume")
        self.apply("speed")
        self.apply("gains")

    def command(self,*cmd,request=0):
        if not self.socket:return
        try:self.socket.sendall((json.dumps({"command":cmd,"request_id":request})+"\n").encode())
        except OSError:raise MusicError("playback")

    def disconnect(self):
        if self.watcher:
            GLib.source_remove(self.watcher)
            self.watcher=None
        if self.socket:
            with suppress(OSError,MusicError):self.command("quit")
            self.socket.close()
            self.socket=None
        if self.child:
            try:self.child.wait(timeout=.7)
            except subprocess.TimeoutExpired:
                self.child.kill()
                self.child.wait()
            self.child=None

    def receive(self,fd,mask):
        try:
            data=self.socket.recv(65536)
            if not data or len(self.buffer)>1024**2:raise MusicError("playback")
            self.buffer+=data
            while b"\n" in self.buffer:
                line,self.buffer=self.buffer.split(b"\n",1)
                self.event(json.loads(line))
            return True
        except (TypeError,ValueError,KeyError,AttributeError,OSError):
            self.watcher=None
            self.disconnect()
            self.status="Stopped"
            self.pending=False
            self.error="playback"
            self.publish(metadata=True)
            return False

    def event(self,ev):
        event=ev.get("event")
        if event=="file-loaded" and self.pending and self.track:
            self.pending=False
            self.status="Paused" if self.paused else "Playing"
            self.position=self.target
            self.origin=self.clock()
            self.command("get_property","duration",request=self.serial*10+1)
            if self.target:self.command("seek",self.target,"absolute+exact")
            with self.db:
                self.db.execute("UPDATE songs SET played=?,count=count+1 WHERE id=?",(time.time_ns(),self.track["id"]))
            self.publish(metadata=True,seek=True)
        elif event=="end-file" and ev.get("reason") in ("eof","error") and self.track:
            if ev["reason"]=="error":self.failed("playback")
            elif not self.pending:
                self.failures=0
                self.next(1,auto=True)
        elif event=="playback-restart" and not self.pending:
            self.command("get_property","time-pos",request=self.serial*10+2)
        elif ev.get("request_id")==self.serial*10+1 and ev.get("data"):
            self.length=library.duration(ev["data"])
            if self.track:self.track["seconds"]=self.length
            self.publish(metadata=True)
        elif ev.get("request_id")==self.serial*10+2 and isinstance(ev.get("data"),(int,float)):
            self.position=library.duration(ev["data"])
            self.origin=self.clock()
        elif ev.get("request_id")==self.serial*10+3 and ev.get("error")!="success":
            self.error="effects"
            self.publish()

    def resolve(self,item,serial):
        location=""
        try:location=library.playable(item)
        except (OSError,ValueError):pass
        GLib.idle_add(self.start,serial,location)

    def start(self,serial,location):
        if serial!=self.serial or self.finished:return False
        try:
            if not location:
                self.failed("stream")
                return False
            self.process()
            self.command("set_property","pause",self.paused)
            self.command("loadfile",location,"replace")
        except MusicError as exc:
            self.pending=False
            self.error=str(exc)
            self.publish(metadata=True)
        return False

    def failed(self,error):
        """This song cannot be played. The queue goes on without it, unless it was asked for or nothing works."""
        self.pending=False
        self.status="Stopped"
        self.error=error
        self.failures+=1
        if self.advancing and self.failures<min(len(self.queue),10):self.next(1,auto=True)
        else:self.publish(metadata=True)

    def load(self,handle,at=0,auto=False):
        track=next((t for t in self.queue if t["handle"]==handle),None)
        if not track:raise MusicError("missing")
        if not self.bus:self.bus=music_mpris.Service(self)
        self.error=""
        self.advancing=auto
        if not auto:self.failures=0
        self.pending=True
        self.paused=False
        self.current=handle
        self.target=self.position=at
        self.length=track["seconds"]
        self.serial+=1
        self.status="Stopped"
        if self.socket:self.command("stop")
        self.publish(queue=True,metadata=True)
        if track["provider"]=="local":
            try:location=library.playable(track)
            except MusicError as exc:
                if auto:
                    self.failed(str(exc))
                    return
                self.pending=False
                raise
            self.start(self.serial,location)
        else:
            threading.Thread(target=self.resolve,args=(track,self.serial),daemon=True,name="music-stream").start()

    def pause(self,paused):
        if self.pending:
            self.paused=paused
            self.command("set_property","pause",paused)
            return
        if self.status=="Stopped":
            if not paused and self.queue:
                self.load(self.current or self.queue[0]["handle"],self.position)
            return
        self.position=self.seconds()
        self.origin=self.clock()
        self.paused=paused
        self.status="Paused" if paused else "Playing"
        self.command("set_property","pause",paused)
        self.publish()

    def seek(self,seconds):
        self.position=max(0,min(self.length or 86400,float(seconds)))
        self.origin=self.clock()
        self.target=self.position
        if self.status!="Stopped":self.command("seek",self.position,"absolute+exact")
        self.publish(seek=True)

    def stop(self,reset=True):
        self.serial+=1
        self.position=0 if reset else self.seconds()
        self.status="Stopped"
        self.pending=False
        self.paused=False
        if self.socket:self.command("stop")
        self.publish(seek=True)

    def next(self,direction,auto=False):
        if auto and self.preferences["sleep"]=="track":
            self.set("sleep",0)
            self.stop()
            return
        if auto and self.preferences["loop"]=="Track":
            self.load(self.current)
            return
        if direction<0 and self.seconds()>5:
            self.seek(0)
            return
        index=self.index+direction
        if not 0<=index<len(self.queue):
            if self.preferences["sleep"]=="queue":
                self.set("sleep",0)
                self.stop()
                return
            if self.preferences["loop"]!="Playlist" or not self.queue:
                self.stop()
                return
            index%=len(self.queue)
        self.load(self.queue[index]["handle"],auto=auto)

    def insert(self,keys,mode="append",after=None):
        if not isinstance(keys,list) or not keys or len(keys)>MAX_QUEUE:raise MusicError("queue")
        new=[self.song(key) for key in keys]
        if mode=="play":
            self.queue=new
            self.original=[]
            if self.preferences["shuffle"] and len(new)>1:self.shuffle(True,1)
            self.load(new[0]["handle"])
            return
        if len(self.queue)+len(new)>MAX_QUEUE:raise MusicError("queue")
        index=self.index+1 if mode=="next" else len(self.queue)
        if after is not None:
            handles=[s["handle"] for s in self.queue]
            if after!=music_mpris.NONE and after not in handles:raise MusicError("missing")
            index=0 if after==music_mpris.NONE else handles.index(after)+1
        self.queue[index:index]=new
        if not self.current:self.current=self.queue[0]["handle"]
        self.publish(queue=True,metadata=True)
        return new[0]["handle"]

    def beyond(self,ids,view):
        """The songs of a list from the chosen one on, then those before it: the hub knows only one page."""
        if not isinstance(view,dict) or not ids:return ids
        try:
            at=int(view.get("start",0))
            rows=library.query(self.db,view,batch=MAX_QUEUE)["items"]
            if at and len(rows)<MAX_QUEUE:
                rows+=library.query(self.db,{**view,"start":0},batch=min(at,MAX_QUEUE-len(rows)))["items"]
        except (MusicError,TypeError,ValueError):return ids
        # The list has changed since it was shown.
        return [row["id"] for row in rows] if rows and rows[0]["id"]==ids[0] else ids

    def shuffle(self,enabled,start=None):
        start=self.index+1 if start is None else start
        tail=self.queue[start:]
        if enabled:
            self.original=[t["handle"] for t in self.queue]
            random.SystemRandom().shuffle(tail)
        else:
            order={key:i for i,key in enumerate(self.original)}
            tail.sort(key=lambda s:order.get(s["handle"],MAX_QUEUE+1))
            self.original=[]
        self.queue[start:]=tail

    def move(self,key,anchor,position,revision):
        tracks=[row["handle"] for row in self.queue]
        if (revision!=self.revision or key==anchor or key not in tracks or anchor not in tracks
                or position not in ("before","after")):raise MusicError("queue")
        song=self.queue.pop(tracks.index(key))
        tracks.remove(key)
        self.queue.insert(tracks.index(anchor)+int(position=="after"),song)
        self.publish(queue=True)

    def remove(self,key):
        index=next((i for i,t in enumerate(self.queue) if t["handle"]==key),-1)
        if index<0:raise MusicError("missing")
        self.queue.pop(index)
        if key==self.current:
            playing=self.status=="Playing" or self.pending
            self.current=self.queue[min(index,len(self.queue)-1)]["handle"] if self.queue else ""
            if self.current and playing:
                self.load(self.current)
                return
            self.stop()
            self.length=self.track["seconds"] if self.track else 0
        self.publish(queue=True,metadata=True)

    def apply(self,key):
        if key=="volume":self.command("set_property","volume",self.preferences["volume"])
        elif key=="speed":self.command("set_property","speed",self.preferences["speed"])
        elif key in ("normalize","gains","eq","pitch"):
            self.command("set_property_string","af",audio_filter(self.preferences),request=self.serial*10+3)

    def asleep(self):
        self.sleep=0
        self.preferences["sleep"]=0
        self.pause(True)
        return False

    def set(self,key,value):
        if key=="preset":
            value=PRESETS.get(value) or self.preferences["custom"].get(value)
            key="gains"
        if key=="sleep":
            if value not in (0,10,15,30,45,60,90,120,"track","queue"):raise MusicError("setting")
            if self.sleep:GLib.source_remove(self.sleep)
            self.sleep=GLib.timeout_add_seconds(value*60,self.asleep) if type(value) is int and value else 0
        elif key=="gain":
            if not isinstance(value,dict) or type(value.get("index")) is not int or not 0<=value["index"]<len(FREQUENCIES):
                raise MusicError("setting")
            gains=self.preferences["gains"][:]
            index=value["index"]
            if type(value.get("delta")) is int and abs(value["delta"])==1:
                gains[index]=max(-12,min(12,gains[index]+value["delta"]))
            elif type(value.get("db")) is int and abs(value["db"])<=12:
                gains[index]=value["db"]
            else:raise MusicError("setting")
            value=gains
            key="gains"
        elif key=="custom":
            name=library.text(value,30)
            if not name or len(self.preferences["custom"])>=12 or name in PRESETS:raise MusicError("setting")
            value={**self.preferences["custom"],name:self.preferences["gains"]}
        elif key=="delete":
            key="custom"
            value={n:gains for n,gains in self.preferences[key].items() if n!=value}
        elif key not in DEFAULTS or clean_settings({key:value}).get(key)!=value:raise MusicError("setting")
        if key=="speed":
            self.position=self.seconds()
            self.origin=self.clock()
        self.preferences[key]=value
        if key=="shuffle":self.shuffle(value)
        if key=="gains":self.preferences["eq"]=True
        self.apply(key)
        self.publish(queue=key=="shuffle")

    def action(self,data):
        op=data.get("op")
        self.error=""
        if op=="play":self.insert(self.beyond(data["ids"],data.get("view")),op)
        elif op in ("next","append"):self.insert(data["ids"],op)
        elif op=="jump":self.load(data["handle"])
        elif op=="remove":self.remove(data["handle"])
        elif op=="set":self.set(data["key"],data["value"])
        elif op=="toggle":self.pause(self.status=="Playing" or self.pending and not self.paused)
        elif op=="skip":self.next(-1 if data["delta"]<0 else 1)
        elif op=="seek":self.seek(data["seconds"])
        elif op=="move":self.move(data["handle"],data["anchor"],data["position"],data["revision"])
        elif op=="stop":self.stop()
        elif op=="clear":
            self.queue=[]
            self.current=""
            self.length=0
            self.stop()
            self.publish(queue=True,metadata=True)
        elif op=="refresh":
            for song in self.queue:
                with suppress(MusicError):
                    song.update(dict(library.by_id(self.db,song["id"])))
            self.publish(queue=True,metadata=True)
        elif op=="state":self.send(self.snapshot())
        elif op=="quit":self.loop.quit()
        else:raise MusicError("command")

    def run(self):
        pending=b""
        def handle(fd,mask):
            nonlocal pending
            chunk=os.read(fd,65536)
            if not chunk or len(pending)>1024**2:
                self.loop.quit()
                return False
            pending+=chunk
            while b"\n" in pending:
                command,pending=pending.split(b"\n",1)
                try:self.action(json.loads(command))
                except (OSError,ValueError,KeyError,TypeError,AttributeError,library.sqlite3.Error) as exc:
                    self.error=str(exc) if isinstance(exc,MusicError) else "command"
                    self.publish()
            return True
        GLib.io_add_watch(sys.stdin.fileno(),GLib.PRIORITY_DEFAULT,GLib.IO_IN|GLib.IO_HUP|GLib.IO_ERR,handle)
        GLibUnix.signal_add(GLib.PRIORITY_HIGH,signal.SIGTERM,self.loop.quit)
        GLibUnix.signal_add(GLib.PRIORITY_HIGH,signal.SIGINT,self.loop.quit)
        try:self.loop.run()
        finally:
            self.finished=True
            self.save()
            self.disconnect()
            if self.bus:self.bus.close()


if __name__=="__main__":
    os.umask(0o077)
    def output(data):
        print(json.dumps(data,separators=(",",":")),flush=True)
    Playback(library.database(),output).run()
