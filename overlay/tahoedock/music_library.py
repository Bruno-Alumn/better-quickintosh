"""Private QuickGaming music collection. Never scan a folder before selection."""
from __future__ import annotations

from contextlib import suppress
import hashlib
import io
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
import time
import unicodedata
import urllib.parse

import mutagen
from PIL import Image, ImageOps

AUDIO = (".mp3",".flac",".mp4",".m4a",".aac",".ogg",".oga",".opus",".wav",".aif",".aiff",".wma",".ape",".wv")
LISTS = (".m3u",".m3u8",".pls")
VIDEO = re.compile(r"[A-Za-z0-9_-]{11}")
LIMIT = 25000
# Whose album it is: that of a compilation, or the singer of the song.
OWNER = "coalesce(nullif(owner,''),artist)"
BATCH = 40
SCHEMA = """
CREATE TABLE IF NOT EXISTS songs(
 id TEXT PRIMARY KEY, location TEXT NOT NULL UNIQUE, provider TEXT NOT NULL,
 title TEXT NOT NULL, artist TEXT NOT NULL, album TEXT NOT NULL, seconds REAL NOT NULL,
 position INTEGER NOT NULL, art TEXT NOT NULL, stamp INTEGER NOT NULL, query TEXT NOT NULL,
 liked INTEGER DEFAULT 0, played INTEGER DEFAULT 0, count INTEGER DEFAULT 0, saved INTEGER DEFAULT 0,
 owner TEXT NOT NULL DEFAULT '');
CREATE INDEX IF NOT EXISTS by_artist ON songs(artist,album,position);
CREATE INDEX IF NOT EXISTS by_played ON songs(played);
CREATE TABLE IF NOT EXISTS lists(id TEXT PRIMARY KEY,title TEXT NOT NULL);
CREATE TABLE IF NOT EXISTS contents(id TEXT REFERENCES lists(id) ON DELETE CASCADE,
 song TEXT REFERENCES songs(id) ON DELETE CASCADE, seq INTEGER, PRIMARY KEY(id,song));
CREATE TABLE IF NOT EXISTS folders(id TEXT PRIMARY KEY,path TEXT UNIQUE);
CREATE TABLE IF NOT EXISTS files(folder TEXT REFERENCES folders(id) ON DELETE CASCADE,
 song TEXT REFERENCES songs(id) ON DELETE CASCADE, PRIMARY KEY(folder,song));
CREATE TABLE IF NOT EXISTS preferences(key TEXT PRIMARY KEY, value TEXT NOT NULL);
"""


class MusicError(ValueError):
    pass


def state():
    path = Path(os.environ.get("XDG_STATE_HOME") or Path.home()/".local"/"state")/"quickintosh"/"music"
    path.mkdir(mode=0o700,parents=True,exist_ok=True)
    return path


def database():
    path = state()/"library.sqlite"
    db = sqlite3.connect(path,timeout=5)
    db.row_factory = sqlite3.Row
    path.chmod(0o600)
    db.execute("PRAGMA foreign_keys=ON")
    db.execute("PRAGMA journal_mode=WAL")
    db.executescript(SCHEMA)
    old=lambda:"owner" not in [row["name"] for row in db.execute("PRAGMA table_info(songs)")]
    if old():
        with db:
            db.execute("BEGIN IMMEDIATE")  # both or nothing
            if not old():return db  # another process was first
            db.execute("ALTER TABLE songs ADD COLUMN owner TEXT NOT NULL DEFAULT ''")
            # The next look at the folders reads the album artists and the discs.
            db.execute("UPDATE songs SET stamp=0 WHERE provider='local'")
    return db


def text(s,n=200):
    # isprintable() is false for the wide space of Japanese and the no-break space.
    return " ".join("".join(" " if c.isspace() else c for c in str(s or "") if c.isprintable() or c.isspace()).split())[:n]


def usable(path):
    """No control characters, and a name that can be written down."""
    return not any(unicodedata.category(c) in ("Cc","Cs") for c in str(path))


def normalize(value):
    return "".join(c for c in unicodedata.normalize("NFKD",value.casefold()) if not unicodedata.combining(c))


def uid(value):
    return hashlib.sha256(str(value).encode()).hexdigest()[:28]


def duration(seconds):
    try:
        return min(86400,max(0,round(float(seconds),3)))
    except (ValueError,TypeError,OverflowError):
        return 0


def values(path, provider, title, artist="", album="", seconds=0, position=0, art="", stamp=0, owner=""):
    title,artist,album,owner = text(title),text(artist),text(album),text(owner)
    return (uid(path),str(path),provider,title,artist,album,duration(seconds),position,art,
            stamp,normalize(" ".join((title,artist,album,"" if owner==artist else owner))),owner)


def write(db, rows, saved=True):
    db.executemany("""INSERT INTO songs(id,location,provider,title,artist,album,seconds,position,art,stamp,query,owner,saved)
        VALUES (?,?,?,?,?,?,?,?,?,?,?,?,?) ON CONFLICT(id) DO UPDATE SET
        title=excluded.title, artist=excluded.artist, album=excluded.album, seconds=excluded.seconds,
        position=excluded.position, art=excluded.art, stamp=excluded.stamp, query=excluded.query, owner=excluded.owner,
        saved=max(songs.saved,excluded.saved)""", ((*row,int(saved)) for row in rows))


def art_file(raw):
    if not raw or len(raw)>12*1024**2:
        return ""
    cache = Path(os.getenv("XDG_CACHE_HOME") or Path.home()/".cache")/"quickintosh"/"albums"
    cache.mkdir(parents=True,exist_ok=True,mode=0o700)
    dest = cache/(hashlib.sha256(raw).hexdigest()+".webp")
    if not dest.exists():
        with Image.open(io.BytesIO(raw)) as picture:
            if picture.width*picture.height>20_000_000:
                return ""
            picture.thumbnail((720,720))
            picture=ImageOps.exif_transpose(picture).convert("RGB")
            tmp = dest.with_suffix("."+str(os.getpid())+".tmp")
            try:
                picture.save(tmp,"WEBP",quality=89)
                tmp.replace(dest)
            finally:
                tmp.unlink(missing_ok=True)
    return dest.as_uri()


def embedded(path):
    original=mutagen.File(path)
    if getattr(original,"pictures",[]):
        return original.pictures[0].data
    tags=getattr(original,"tags",{}) or {}
    if tags.get("covr"):return bytes(tags["covr"][0])
    if hasattr(tags,"getall"):
        for item in tags.getall("APIC"):
            return item.data
    if tags.get("metadata_block_picture"):
        from mutagen.flac import Picture
        from base64 import b64decode
        return Picture(b64decode(tags["metadata_block_picture"][0])).data
    return b""


def folder_cover(folder, covers):
    """One directory lookup and at most one cover decode per import."""
    if folder not in covers:
        covers[folder]=None
        for name in ("cover.jpg","folder.jpg","cover.png","front.jpg","cover.webp"):
            item=folder/name
            with suppress(OSError):
                if item.is_symlink() or not item.is_file():continue
                info=item.stat()
                if info.st_size>12*1024**2:continue
                covers[folder]={"path":item,"stamp":(name,info.st_mtime_ns,info.st_size)}
                break
    return covers[folder]


def song_stamp(info, cover):
    if not cover:return info.st_mtime_ns
    # Detect artwork changes even if the recording itself has not changed.
    value=repr((info.st_mtime_ns,cover["stamp"])).encode("utf-8")
    return -1-int(hashlib.sha256(value).hexdigest()[:15],16)


def album_art(path, cover):
    if cover:
        if "url" not in cover:
            cover["url"]=""
            with suppress(OSError, ValueError, Image.DecompressionBombError):
                if not cover["path"].is_symlink():
                    cover["url"]=art_file(cover["path"].read_bytes())
        if cover["url"]:return cover["url"]
    return art_file(embedded(path))


def read_song(path, covers=None):
    if not path.is_absolute() or path.is_symlink() or not path.is_file() or path.suffix.lower() not in AUDIO:
        raise MusicError("audio")
    info=path.stat()
    if not 0<info.st_size<=8*1024**3 or not usable(path):
        raise MusicError("audio")
    tag=mutagen.File(path,easy=True)
    if tag is None or not hasattr(tag,"info"):
        raise MusicError("audio")
    def get(key,fallback=""):
        val=tag.get(key) or tag.get({"title":"TIT2","artist":"TPE1","album":"TALB","tracknumber":"TRCK",
                                  "albumartist":"TPE2","discnumber":"TPOS"}[key])
        return text(val[0] if isinstance(val,(tuple,list)) and val else val) or fallback
    artist,sep,name=path.stem.partition(" - ")
    def count(key):
        number=get(key).split("/")[0]
        return int(number) if number.isdecimal() and len(number)<6 else 0
    cover=folder_cover(path.parent,covers if covers is not None else {})
    art=""
    with suppress(mutagen.MutagenError, ValueError, TypeError, OSError, IndexError, Image.DecompressionBombError):
        art=album_art(path,cover)
    return values(path,"local",get("title",name if sep else path.stem),get("artist",artist if sep else ""),
                  get("album"),getattr(tag.info,"length",0),max(0,count("discnumber")-1)*1000+count("tracknumber"),
                  art,song_stamp(info,cover),get("albumartist"))


def local_lyrics(path):
    for suffix in (".lrc",".txt"):
        file = Path(path).with_suffix(suffix)
        if file.is_symlink() or not file.is_file() or file.stat().st_size>300_000:
            continue
        return {"syncedLyrics" if suffix==".lrc" else "plainLyrics":file.read_text("utf-8-sig",errors="replace")}
    return {}


def playlist(path):
    if path.is_symlink() or path.suffix.lower() not in LISTS or not path.is_file() or path.stat().st_size>4*1024**2:
        raise MusicError("playlist")
    for line in path.read_text("utf-8-sig",errors="replace").splitlines():
        line=line.strip()
        if path.suffix.lower()==".pls":
            match=re.fullmatch(r"File[0-9]+=(.*)",line,flags=re.I)
            if not match:continue
            line=match[1]
        if not line or line.startswith("#") or "://" in line or not usable(line):continue
        item=path.parent/line
        if item.suffix.lower() in AUDIO and not item.is_symlink() and item.is_file():
            yield item.resolve()


def local_paths(folder):
    for base,dirs,files in os.walk(folder):
        dirs[:]=sorted(d for d in dirs if not d.startswith(".") and not (Path(base)/d).is_symlink())
        for file in sorted(files):
            if file.startswith(".") or not file.lower().endswith(AUDIO):continue
            yield Path(base)/file


def import_music(db, value):
    path = Path(value)
    if not path.is_absolute() or path.is_symlink() or not usable(path):
        raise MusicError("path")
    path=path.resolve(strict=True)
    directory=path.is_dir()
    is_list=path.suffix.lower() in LISTS and not directory
    files=local_paths(path) if directory else playlist(path) if is_list else (path,)
    key=uid(path)
    entries=[]
    batch=[]
    skipped=0
    seen=set()
    covers={}
    for i,entry in enumerate(files):
        if i>=LIMIT:
            raise MusicError("size")
        try:
            song=uid(entry)
            if song in seen:continue
            seen.add(song)
            row=db.execute("SELECT stamp FROM songs WHERE id=? AND saved=1",(song,)).fetchone()
            if not row or row[0]!=song_stamp(entry.stat(),folder_cover(entry.parent,covers)):
                batch.append(read_song(entry,covers))
        except (mutagen.MutagenError, OSError, ValueError, IndexError, TypeError):
            skipped+=1
            continue
        entries.append(song)
    if not entries:raise MusicError("empty")
    with db:
        write(db,batch)
        if directory:
            db.execute("INSERT OR IGNORE INTO folders VALUES (?,?)",(key,str(path)))
            db.execute("DELETE FROM files WHERE folder=?",(key,))
            db.executemany("INSERT INTO files VALUES (?,?)",((key,s) for s in entries))
        if is_list:
            db.execute("INSERT OR IGNORE INTO lists VALUES (?,?)",(key,text(path.stem,80)))
            db.execute("DELETE FROM contents WHERE id=?",(key,))
            db.executemany("INSERT INTO contents VALUES (?,?,?)",((key,s,n) for n,s in enumerate(entries)))
        if directory:prune_local(db)
    return {"added":len(entries),"skipped":skipped,"playlist":key if is_list else "","first":entries[0]}


def prune_local(db, removed=None):
    if removed is None:
        missing=[(r["id"],) for r in db.execute("SELECT id,location FROM songs WHERE provider='local' AND saved=1")
                 if not Path(r["location"]).is_file()]
    else:
        missing=[(s,) for s in removed]
    db.executemany("""UPDATE songs SET saved=0 WHERE id=? AND NOT EXISTS(SELECT 1 FROM files WHERE files.song=songs.id)
            AND NOT EXISTS(SELECT 1 FROM contents WHERE contents.song=songs.id)""",missing)


def public(row):
    return {key:row[key] for key in ("id","title","artist","album","seconds","art","provider","liked","saved")}|{"owner":row["owner"] or row["artist"]}


def by_id(db, key):
    hit=db.execute("SELECT * FROM songs WHERE id=?",(key,)).fetchone()
    if not hit:raise MusicError("missing")
    return hit


def listening_shelf(db):
    # Unplayed web search results are transient. Never present them as saved music.
    # Choose a single representative per album, preferring the last track played.
    picks,seen=[],set()
    for condition,order in (("played>0","played DESC,rowid DESC"),
                            ("played=0 AND (saved=1 OR liked=1)","rowid DESC")):
        cursor=db.execute(f"""SELECT * FROM songs WHERE {condition} ORDER BY {order} LIMIT 256""")
        for song in cursor:
            album=bool(song["album"] and (song["saved"] or song["liked"]))
            key=(song["owner"] or song["artist"],song["album"]) if album else song["id"]
            if key in seen:continue
            seen.add(key)
            picks.append({**public(song),"isAlbum":album,"heard":song["played"]>0})
            if len(picks)==18:return picks
    return picks


def music_home(db):
    # Never recommend transient search hits. Prefer unheard songs from artists
    # the listener has played, then likes and least recently played saves.
    rows = db.execute("""WITH history AS (
        SELECT artist, max(played) AS last_play FROM songs
        WHERE played>0 AND artist!='' GROUP BY artist
    )
    SELECT songs.* FROM songs LEFT JOIN history USING(artist)
    WHERE saved=1 OR liked=1
    ORDER BY (played=0) DESC, last_play IS NOT NULL DESC, liked DESC,
             played ASC, last_play DESC, songs.rowid DESC LIMIT 18""")
    return {"suggestions":[public(r) for r in rows],
            "history":query(db,{"view":"recent"},batch=18)["items"],
            "releases":query(db,{"view":"albums"},batch=18)["items"]}


def list_state(db):
    lists=[dict(r) for r in db.execute("""SELECT l.*,count(c.song) AS count,coalesce(sum(s.seconds),0) AS seconds,
        (SELECT art FROM contents first JOIN songs song ON song.id=first.song WHERE first.id=l.id
            AND art!='' ORDER BY first.seq LIMIT 1) AS art
        FROM lists l LEFT JOIN contents c ON l.id=c.id LEFT JOIN songs s ON c.song=s.id
        GROUP BY l.id ORDER BY l.title COLLATE NOCASE LIMIT 250""")]
    folders=[dict(r) for r in db.execute("""SELECT f.*,count(x.song) AS count FROM folders f LEFT JOIN files x
        ON x.folder=f.id GROUP BY f.id ORDER BY f.path COLLATE NOCASE""")]
    songs,liked,albums,artists=db.execute("""SELECT count(*),sum(liked),count(distinct nullif(album,'')),
        count(distinct nullif(artist,'')) FROM songs WHERE saved=1 OR liked=1""").fetchone()
    return {"lists":lists,"folders":folders,"songs":songs,"liked":liked or 0,"albums":albums,"artists":artists,
            "picks":listening_shelf(db),**music_home(db)}


def query(db, options, *, batch=BATCH):
    view=options.get("view","all")
    start=max(0,min(LIMIT,int(options.get("start",0))))
    value=text(options.get("query"))
    label=options.get("label","")
    saved="(saved=1 OR liked=1)"
    order="artist COLLATE NOCASE,album COLLATE NOCASE,position,title COLLATE NOCASE"
    args=[]
    table="songs"
    group=""
    test=saved
    if view=="recent":
        test="played>0"
        order="played DESC"
    elif view=="liked":test="liked=1"
    elif view=="radio":
        item=by_id(db,options.get("id"))
        test=saved+" AND id!=?"
        order="(artist=? AND artist!='') DESC, abs(seconds-?)<90 DESC,random()"
        args=[item["id"],item["artist"],item["seconds"]]
    elif view=="playlist":
        table="songs JOIN contents c ON c.song=songs.id"
        test="c.id=?"
        args=[label]
        order="c.seq"
    elif view in ("albums","artists"):
        group="album" if view=="albums" else "artist"
        test=saved+" AND "+group+"!=''"
        order=group+" COLLATE NOCASE"
    elif view in ("artist","album"):
        test=saved+" AND "+view+"=?"
        args=[label]
        if view=="album" and options.get("artist"):
            # From an album its owner comes, from a song its singer: then it is the album that song is on.
            whose=OWNER if db.execute(f"SELECT 1 FROM songs WHERE {test} AND {OWNER}=? LIMIT 1",(label,options["artist"])).fetchone() else "artist"
            test+=f" AND {OWNER} IN (SELECT {OWNER} FROM songs WHERE album=? AND {whose}=?)"
            args+=[label,options["artist"]]
        if view=="album":order="position,title COLLATE NOCASE"
    elif view=="search":
        test=saved+" AND instr(query,?)"
        args=[normalize(value)]
    elif view!="all":raise MusicError("command")
    if group:
        by=" GROUP BY "+(OWNER+",album" if group=="album" else "artist")
        fields=f"songs.*,{OWNER} AS whose,count(*) AS size"
    else:
        by=""
        fields="songs.*"
    sql=f"SELECT {fields} FROM {table} WHERE {test}{by} ORDER BY {order} LIMIT ? OFFSET ?"
    rows=db.execute(sql,(*args,batch+1,start)).fetchall()
    result=[{**public(r),**({"size":r["size"]} if group else {}),**({"artist":r["whose"],"owner":r["whose"]} if group=="album" else {})} for r in rows[:batch]]
    return {"items":result,"more":len(rows)>batch,"start":start}


def provider(url):
    if not isinstance(url,str) or not url.isprintable() or len(url)>2048 or any(c.isspace() for c in url):
        raise MusicError("link")
    parsed=urllib.parse.urlsplit(url)
    host=parsed.hostname
    if parsed.scheme!="https" or parsed.username is not None or parsed.password is not None or parsed.port is not None:
        raise MusicError("link")
    if host in ("youtube.com","www.youtube.com","music.youtube.com","m.youtube.com","youtu.be"):
        return "youtube"
    if host in ("www.soundcloud.com","soundcloud.com","on.soundcloud.com"):
        return "soundcloud"
    if host and (host=="bandcamp.com" or host.endswith(".bandcamp.com")) and re.fullmatch(r"[a-z0-9.-]+",host):
        return "bandcamp"
    raise MusicError("link")


def web_track(row, expected):
    if not isinstance(row,dict) or row.get("availability") in ("private","premium_only","subscriber_only","needs_auth"):
        return None
    url=row.get("webpage_url") or row.get("url") or ""
    if expected=="youtube" and VIDEO.fullmatch(str(row.get("id"))):
        url="https://www.youtube.com/watch?v="+row["id"]
    if not row.get("title") or not url:return None
    try:
        if provider(url)!=expected:return None
    except ValueError:
        return None
    art=""
    for candidate in reversed((row.get("thumbnails") or [])[:24]):
        if isinstance(candidate,dict) and isinstance(candidate.get("url"),str):
            trial=candidate["url"]
            if trial.startswith("https://") and len(trial)<1500:
                art=trial
                break
    return values(url,expected,row.get("track") or row["title"],row.get("artist") or row.get("uploader") or row.get("channel"),
                  row.get("album"),row.get("duration"),art=art)


def extractor(args, url, timeout=22):
    try:
        return subprocess.run(["yt-dlp","--ignore-config","--no-plugin-dirs","--no-cache-dir","--no-warnings","--quiet",
            "--socket-timeout","7","--retries","1","--extractor-retries","1","--no-progress","--skip-download",
            *args,"--",url],stdout=subprocess.PIPE,stderr=subprocess.DEVNULL,check=True,timeout=timeout).stdout
    except (OSError,subprocess.SubprocessError) as exc:
        raise MusicError("network") from exc


def lookup(db, options):
    value=text(options.get("query"),400)
    if not value:raise MusicError("query")
    source=options.get("provider")
    importing=source=="url"
    if importing:
        source=provider(value)
        url=value
    elif source in ("youtube","soundcloud"):
        url=("ytsearch16:" if source=="youtube" else "scsearch16:")+value
    else:raise MusicError("provider")
    raw=extractor(["--flat-playlist","--playlist-end","100" if importing else "16","--dump-json"],url)
    items=[]
    seen=set()
    for line in raw.splitlines():
        song=web_track(json.loads(line),source)
        if song and song[0] not in seen:
            items.append(song)
            seen.add(song[0])
    if not items:raise MusicError("noresult")
    with db:
        write(db,items,saved=importing)
        if importing and len(items)>1:
            key=uid(value)
            title=text(options.get("title") or items[0][5] or items[0][3],80)
            db.execute("INSERT OR IGNORE INTO lists VALUES (?,?)",(key,title))
            db.execute("DELETE FROM contents WHERE id=?",(key,))
            db.executemany("INSERT INTO contents VALUES (?,?,?)",((key,item[0],i) for i,item in enumerate(items)))
        # Discard older search results which were never saved or played.
        db.execute("""DELETE FROM songs WHERE rowid IN (SELECT rowid FROM songs WHERE saved=0 AND liked=0 AND played=0
             AND provider!='local' AND NOT EXISTS(SELECT 1 FROM contents WHERE song=songs.id)
             ORDER BY rowid DESC LIMIT -1 OFFSET 1200)""")
    return {"items":[public(by_id(db,t[0])) for t in items],"start":0,"more":False}


def playable(row):
    if row["provider"]=="local":
        file=Path(row["location"])
        if file.suffix.lower() not in AUDIO or not file.is_absolute() or file.is_symlink() or not file.is_file():
            raise MusicError("missing")
        return str(file)
    if provider(row["location"])!=row["provider"]:
        raise MusicError("provider")
    raw=extractor(["--no-playlist","-f","bestaudio[protocol=https]/best[protocol=https]","--get-url"],row["location"])
    url=raw.decode().strip()
    parsed=urllib.parse.urlsplit(url)
    if (parsed.scheme!="https" or parsed.username is not None or parsed.password is not None or
            not parsed.hostname or not url.isprintable() or len(url)>16000):
        raise MusicError("stream")
    return url


def request(db, data):
    if not isinstance(data,dict):raise MusicError("command")
    op,key=data.get("op"),data.get("id")
    if op=="browse":return query(db,data)
    if op=="shelf":
        return {"samples":{view:query(db,{"view":view},batch=7)["items"]
                           for view in ("liked","recent","albums","artists","all")}}
    if op=="lyrics":
        song=by_id(db,key)
        return {"lyrics":local_lyrics(song["location"]) if song["provider"]=="local" else {}}
    result={}
    if op=="import":result=import_music(db,data.get("path"))
    elif op=="scan":
        folder=db.execute("SELECT path FROM folders WHERE id=?",(key,)).fetchone()
        if not folder:raise MusicError("missing")
        result=import_music(db,folder[0])
    elif op=="forget":
        with db:
            removed=[row[0] for row in db.execute("SELECT song FROM files WHERE folder=?",(key,))]
            db.execute("DELETE FROM folders WHERE id=?",(key,))
            prune_local(db, removed)
    elif op=="web":result=lookup(db,data)
    elif op=="reorder":
        target=data.get("list")
        offset=data.get("delta")
        if type(offset) is not int or abs(offset)!=1:raise MusicError("playlist")
        with db:
            db.execute("BEGIN IMMEDIATE")
            hit=db.execute("SELECT seq FROM contents WHERE id=? AND song=?",(target,key)).fetchone()
            if not hit:raise MusicError("playlist")
            order="seq DESC" if offset==-1 else "seq ASC"
            comparison="<" if offset==-1 else ">"
            other=db.execute(f"SELECT seq,song FROM contents WHERE id=? AND seq{comparison}? ORDER BY {order} LIMIT 1",
                             (target,hit[0])).fetchone()
            if other:
                db.executemany("UPDATE contents SET seq=? WHERE id=? AND song=?",
                               [(other[0],target,key),(hit[0],target,other[1])])
    elif op in ("like","save","add","drop"):
        song=by_id(db,key)
        with db:
            if op=="like":db.execute("UPDATE songs SET liked=1-liked WHERE id=?",(key,))
            elif op=="save":db.execute("UPDATE songs SET saved=1-saved WHERE id=?",(key,))
            elif op=="add":
                target=data.get("list")
                db.execute("INSERT OR IGNORE INTO contents VALUES (?,?,(SELECT coalesce(max(seq),0)+1 FROM contents WHERE id=?))",
                           (target,key,target))
            else:db.execute("DELETE FROM contents WHERE id=? AND song=?",(data.get("list"),key))
        result={"song":public(by_id(db,key))}
    elif op in ("make","rename","delete"):
        title=text(data.get("name"),80)
        if not title and op!="delete":raise MusicError("name")
        with db:
            if op=="make":
                key=uid(title+str(time.time_ns()))
                db.execute("INSERT INTO lists VALUES (?,?)",(key,title))
                if data.get("song"):
                    db.execute("INSERT INTO contents VALUES (?,?,1)",(key,by_id(db,data["song"])["id"]))
            elif op=="rename":db.execute("UPDATE lists SET title=? WHERE id=?",(title,key))
            else:db.execute("DELETE FROM lists WHERE id=?",(key,))
        result={"list":key}
    elif op!="state":raise MusicError("command")
    return {**result,**list_state(db)}


def main():
    os.umask(0o077)
    try:
        db=database()
        result=request(db,json.loads(sys.stdin.buffer.readline(32769)))
    except MusicError as error:result={"error":str(error)}
    except (OSError,ValueError,TypeError,KeyError,OverflowError,RecursionError,IndexError,sqlite3.Error):result={"error":"path"}
    print(json.dumps(result,separators=(",",":")),flush=True)


if __name__=="__main__":main()
