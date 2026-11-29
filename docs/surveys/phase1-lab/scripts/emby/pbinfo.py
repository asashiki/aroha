import sys, json, subprocess, re
sys.path.insert(0, "/tmp/aroha-secret")
from emby import S
item = sys.argv[1]
AUTH = f'MediaBrowser Client="Aroha", Device="Mac", DeviceId="aroha-survey-mac", Version="0.1", Token="{S["token"]}"'
body = json.dumps({"DeviceProfile": {"MaxStreamingBitrate": 200000000, "DirectPlayProfiles": [{"Type": "Video"}]}})
out = subprocess.run(["curl", "-s", "--retry", "6", "--retry-all-errors", "--max-time", "40", "-X", "POST",
    "-H", "Content-Type: application/json", "-H", f"X-Emby-Authorization: {AUTH}",
    S["url"] + f"/Items/{item}/PlaybackInfo?UserId={S['user']}&IsPlayback=true&AutoOpenLiveStream=true", "-d", body],
    capture_output=True, text=True).stdout
d = json.loads(out)
for ms in d.get("MediaSources", []):
    u = ms.get("DirectStreamUrl") or ms.get("Path")
    print("source", ms.get("Id"), ms.get("Protocol"), ms.get("SupportsDirectPlay"), ms.get("SupportsDirectStream"), "| url:", re.sub(r"[0-9a-f]{32}", "<t>", (u or ""))[:110])
    json.dump({"session": d.get("PlaySessionId"), "url": u, "ms": ms.get("Id")}, open("/tmp/aroha-secret/pb.json", "w"))
