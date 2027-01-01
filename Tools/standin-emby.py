#!/usr/bin/env python3
"""A stand-in Emby server on 127.0.0.1 for checks of the apps. Its films exist nowhere: one test clip and colour pictures,
both made by ffmpeg.

  python3 Tools/standin-emby.py <folder for clip and pictures> [port]

Any name and password sign in. GET /standin/reports lists what the player reported.
"""
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import re
import shutil
import subprocess as sp
import sys
import threading
from urllib.parse import parse_qs, urlsplit

FOLDER = Path(sys.argv[1]).resolve()
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8096
# Longer than the walk plays an episode: past 90 % it would count as watched, and the show would open at the next one.
SECONDS, TICKS = 400, 10_000_000
USER, TOKEN = "standin-user", "standin-token"
FILMS = ["静默果园", "玻璃港", "七个安静的冬天", "制图师的猫", "苔藓与静电", "夜行电车", "盐田花园", "小雨地图", "铜色天空"]
SHOWS = ["纸灯塔", "云上邮局", "第十三号站台", "海边的修表匠", "月光图书馆"]
TEXT = "两个朋友守着一座旧灯塔，每晚点灯，记下路过的人。冬天来临前，他们收到一封没有署名的信，信里画着一条谁也没走过的航线。"
SPEECH = "Two friends keep an old lighthouse by the sea. Every evening they light the lamp. [[slnc 1500]] One winter a letter arrives without a name. [[slnc 3000]]"

reports = []


def catalog():
    items = {}

    def add(key, name, kind, **more):
        n = sum(map(ord, key))
        items[key] = {
            "Id": key, "Name": name, "Type": kind, "ProductionYear": 2001 + n % 24, "CommunityRating": 6 + n % 35 / 10,
            "Genres": ["动画", "日常"], "Overview": TEXT, "ImageTags": {"Primary": "p"}, "BackdropImageTags": ["b"],
            "UserData": {"Played": False, "PlaybackPositionTicks": 0, "IsFavorite": False}, **more}

    for n, name in enumerate(FILMS):
        add(f"film{n}", name, "Movie", RunTimeTicks=SECONDS * TICKS)
    for n, name in enumerate(SHOWS):
        show = f"show{n}"
        add(show, name, "Series")
        for season in (1, 2):
            add(f"{show}s{season}", f"第 {season} 季", "Season", IndexNumber=season, SeriesId=show, SeriesName=name)
            for number in range(1, 13):
                add(f"{show}s{season}e{number}", f"第{number}盏灯", "Episode", RunTimeTicks=SECONDS * TICKS, SeriesId=show,
                    SeriesName=name, SeasonId=f"{show}s{season}", ParentIndexNumber=season, IndexNumber=number,
                    SeriesPrimaryImageTag="p", ParentBackdropItemId=show, ParentBackdropImageTags=["b"])
    for key in ("show0s1e1", "show0s1e2"):
        items[key]["UserData"]["Played"] = True
    for key in ("film0", "show1s1e4"):
        items[key]["UserData"] |= {"PlaybackPositionTicks": SECONDS * TICKS * 2 // 5, "PlayedPercentage": 40}
    return items


ITEMS = catalog()


def clip():
    file = FOLDER / "clip.mkv"
    if not file.is_file():
        lines = FOLDER / "clip.srt"
        lines.write_text("".join(f"{n + 1}\n00:{n * 5 // 60:02}:{n * 5 % 60:02},000 --> 00:{n * 5 // 60:02}:{n * 5 % 60 + 4:02},000\n"
                                 f"这是第 {n + 1} 句字幕\n\n" for n in range(SECONDS // 5)))
        # Spoken over and over where the system can speak: something to recognise.
        sound = ["-f", "lavfi", "-i", f"anullsrc=r=48000:cl=stereo:d={SECONDS}"]
        if shutil.which("say"):
            speech = FOLDER / "speech.aiff"
            sp.run(["say", "-v", "Samantha", "-o", speech, SPEECH], check=True, timeout=60)
            sound = ["-stream_loop", "-1", "-i", speech]
        part = FOLDER / "part.mkv"
        sp.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i", f"testsrc2=size=1280x720:rate=24:duration={SECONDS}",
                *sound, "-i", lines, "-map", "0", "-map", "1", "-map", "2", "-t", str(SECONDS),
                "-c:v", "libx264", "-preset", "ultrafast", "-crf", "30", "-pix_fmt", "yuv420p", "-g", "48", "-c:a", "aac", "-ar", "48000", "-ac", "2",
                "-c:s", "srt", "-disposition:s:0", "default", part], check=True, timeout=300)
        part.rename(file)
    return file


def picture(key, kind):
    is_tall = kind == "Primary" and "e" not in key.removeprefix("film").removeprefix("show")
    file = FOLDER / f"{key}-{'tall' if is_tall else 'wide'}.jpg"
    if not file.is_file():
        n = sum(map(ord, key))
        colours = [f"0x{(n * k * 2654435761) >> 8 & 0xffffff:06x}" for k in (1, 3, 7)]
        part = FOLDER / f"{threading.get_ident()}.part.jpg"
        sp.run(["ffmpeg", "-v", "error", "-y", "-f", "lavfi", "-i",
                f"gradients=s={'400x600' if is_tall else '1280x720'}:c0={colours[0]}:c1={colours[1]}:c2={colours[2]}:n=3:seed={n}",
                "-frames:v", "1", part], check=True, timeout=30)
        part.rename(file)
    return file.read_bytes()


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, *args):
        pass

    def send(self, status, body=b"", kind="application/json", **headers):
        self.send_response(status)
        for name, value in {"Content-Type": kind, "Content-Length": len(body), **headers}.items():
            self.send_header(name.replace("_", "-"), str(value))
        self.end_headers()
        if self.command != "HEAD":
            self.wfile.write(body)

    def json(self, value):
        self.send(200, json.dumps(value).encode())

    def page(self, items, query):
        items = list(items)
        start, limit = int(query.get("StartIndex", 0)), int(query.get("Limit", 1000))
        self.json({"Items": items[start:start + limit], "TotalRecordCount": len(items)})

    def parts(self):
        url = urlsplit(self.path)
        return url.path, {k: v[0] for k, v in parse_qs(url.query).items()}

    def is_signed_in(self, query):
        return TOKEN in (query.get("api_key"), self.headers.get("X-Emby-Token"))

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length") or 0))
        path, query = self.parts()
        if path == "/Users/AuthenticateByName":
            return self.json({"AccessToken": TOKEN, "ServerId": "standin", "User": {"Id": USER, "Name": json.loads(body)["Username"]}})
        if not self.is_signed_in(query):
            return self.send(401)
        if (match := re.fullmatch(r"/Items/([^/]+)/PlaybackInfo", path)) and match[1] in ITEMS:
            return self.json({"PlaySessionId": f"session-{match[1]}", "MediaSources": [{
                "Id": match[1], "Container": "mkv", "Protocol": "File", "SupportsDirectPlay": True, "SupportsDirectStream": True,
                "RunTimeTicks": SECONDS * TICKS, "MediaStreams": [
                    {"Type": "Video", "Index": 0, "Codec": "h264", "Width": 1280, "Height": 720, "IsDefault": True},
                    {"Type": "Audio", "Index": 1, "Codec": "aac", "Channels": 2, "IsDefault": True},
                    {"Type": "Subtitle", "Index": 2, "Codec": "subrip", "Language": "chi", "IsDefault": True}]}]})
        if path.startswith("/Sessions/Playing"):
            report = json.loads(body or b"{}")
            reports.append({"path": path, "item": report.get("ItemId"), "position": (report.get("PositionTicks") or 0) / TICKS})
            if path.endswith("/Stopped") and report.get("ItemId") in ITEMS:
                ITEMS[report["ItemId"]]["UserData"]["PlaybackPositionTicks"] = report.get("PositionTicks") or 0
        elif match := re.fullmatch(rf"/Users/{USER}/(PlayedItems|FavoriteItems)/([^/]+)", path):
            if match[2] in ITEMS:
                ITEMS[match[2]]["UserData"]["Played" if match[1] == "PlayedItems" else "IsFavorite"] = True
        self.send(204)

    def do_DELETE(self):
        self.send(204)

    def do_GET(self):
        path, query = self.parts()
        if path == "/System/Info/Public":
            return self.json({"Id": "standin", "ServerName": "示例服务器", "ProductName": "Emby Server"})
        if path == "/standin/reports":
            return self.json(reports)
        if match := re.fullmatch(r"/Items/([^/]+)/Images/([A-Za-z]+)(?:/\d+)?", path):
            if match[2] not in ("Primary", "Backdrop", "Thumb"):
                return self.send(404)
            return self.send(200, picture(match[1], match[2]), "image/jpeg")
        if not self.is_signed_in(query):
            return self.send(401)
        if re.fullmatch(r"/Videos/[^/]+/stream(\.\w+)?", path):
            return self.film()

        def kind(*kinds):
            return [i for i in ITEMS.values() if i["Type"] in kinds]

        home = f"/Users/{USER}/Items"
        if path == f"/Users/{USER}/Views":
            return self.page([{"Id": f"lib-{key}", "Name": name, "Type": "CollectionFolder", "CollectionType": type, "ImageTags": {"Primary": "p"}}
                              for key, name, type in (("films", "电影", "movies"), ("shows", "动画", "tvshows"))], query)
        if path == f"{home}/Latest":
            return self.json(kind("Movie") if query.get("ParentId") == "lib-films" else kind("Series"))
        if path == f"{home}/Resume":
            return self.page([i for i in ITEMS.values() if i["UserData"]["PlaybackPositionTicks"]], query)
        if path == "/Shows/NextUp":
            return self.page([ITEMS[k] for k in ("show0s1e3", "show2s1e1", "show3s1e1") if query.get("SeriesId") in (None, ITEMS[k]["SeriesId"])], query)
        if match := re.fullmatch(r"/Shows/([^/]+)/(Seasons|Episodes)", path):
            season = query.get("SeasonId")
            return self.page([i for i in kind(match[2][:-1]) if i["SeriesId"] == match[1] and season in (None, i.get("SeasonId"))], query)
        if re.fullmatch(r"/Items/[^/]+/Similar", path):
            return self.page(kind("Series"), query)
        if path == home:
            found = kind(*query.get("IncludeItemTypes", "Movie,Series").split(","))
            if term := query.get("SearchTerm"):
                found = [i for i in found if term in i["Name"]]
            if "IsFavorite" in query.get("Filters", ""):
                found = [i for i in found if i["UserData"]["IsFavorite"]]
            if parent := {"lib-films": "Movie", "lib-shows": "Series"}.get(query.get("ParentId")):
                found = [i for i in found if i["Type"] == parent]
            return self.page(found, query)
        item = ITEMS.get(path.removeprefix(f"{home}/"))
        return self.json(item) if item else self.page([], query)

    do_HEAD = do_GET

    def film(self):
        with clip().open("rb") as file:
            size = file.seek(0, 2)
            start, end, status = 0, size - 1, 200
            if match := re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", "")):
                start, end, status = int(match[1]), min(int(match[2] or end), end), 206
            if start > end:
                return self.send(416, Content_Range=f"bytes */{size}")
            self.send_response(status)
            for name, value in {"Content-Type": "video/x-matroska", "Accept-Ranges": "bytes", "Content-Length": end - start + 1}.items():
                self.send_header(name, str(value))
            if status == 206:
                self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
            self.end_headers()
            if self.command == "HEAD":
                return
            file.seek(start)
            left = end - start + 1
            while left and (chunk := file.read(min(left, 1 << 16))):
                self.wfile.write(chunk)
                left -= len(chunk)


class Server(ThreadingHTTPServer):
    daemon_threads = True

    def handle_error(self, request, client_address):
        # A player that goes away in the middle of a request is expected.
        if not isinstance(sys.exc_info()[1], ConnectionError):
            super().handle_error(request, client_address)


FOLDER.mkdir(parents=True, exist_ok=True)
clip()
print(f"http://127.0.0.1:{PORT}", flush=True)
Server(("127.0.0.1", PORT), Handler).serve_forever()
