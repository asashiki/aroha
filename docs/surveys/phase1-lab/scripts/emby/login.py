import json, urllib.request, os  # usage: EMBY_URL=… EMBY_USER=… EMBY_PW=… python3 login.py
BASE = os.environ["EMBY_URL"].rstrip("/")  # e.g. https://emby.example.com
H = {"Content-Type": "application/json", "User-Agent": "aroha-survey/0.1",
     "X-Emby-Authorization": 'MediaBrowser Client="Aroha", Device="Mac", DeviceId="aroha-survey-mac", Version="0.1"'}
body = json.dumps({"Username": os.environ["EMBY_USER"], "Pw": os.environ["EMBY_PW"]}).encode()
r = json.load(urllib.request.urlopen(urllib.request.Request(BASE + "/Users/AuthenticateByName", data=body, headers=H), timeout=30))
json.dump([{"url": BASE, "token": r["AccessToken"], "user": r["User"]["Id"], "name": r["User"]["Name"]}], open("emby.json", "w"))
os.chmod("emby.json", 0o600)
print("login ok:", r["User"]["Name"], "| server:", r.get("ServerId", "")[:6] + "…")
