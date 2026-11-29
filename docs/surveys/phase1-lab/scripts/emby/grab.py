"""Emby PlaybackInfo -> DirectStreamUrl -> 302 (115 CDN, UA-bound) -> ffmpeg video-only segment. Token/links never printed."""
import sys, json, subprocess, time, os, re
sys.path.insert(0, "/tmp/aroha-secret")
from emby import S
UA = "Aroha/0.1 (Macintosh; research)"
AUTH = f'MediaBrowser Client="Aroha", Device="Mac", DeviceId="aroha-survey-mac", Version="0.1", Token="{S["token"]}"'
def direct(item):
    body = json.dumps({"DeviceProfile": {"MaxStreamingBitrate": 200000000, "DirectPlayProfiles": [{"Type": "Video"}]}})
    d = json.loads(subprocess.run(["curl", "-s", "--retry", "6", "--retry-all-errors", "--max-time", "40", "-A", UA, "-X", "POST",
        "-H", "Content-Type: application/json", "-H", f"X-Emby-Authorization: {AUTH}",
        S["url"] + f"/Items/{item}/PlaybackInfo?UserId={S['user']}&IsPlayback=true", "-d", body], capture_output=True, text=True).stdout)
    p = d["MediaSources"][0]["DirectStreamUrl"]
    p = S["url"] + p if p.startswith("/") else p
    loc = subprocess.run(["curl", "-s", "-o", "/dev/null", "-r", "0-100", "--retry", "6", "--retry-all-errors", "--max-time", "40", "-A", UA,
                          "-H", f"X-Emby-Token: {S['token']}", "-w", "%{redirect_url}", p], capture_output=True, text=True).stdout
    return loc or p
def grab(item, start, dur, out):
    for attempt in range(5):
        url = direct(item)
        t0 = time.time()
        r = subprocess.run(["nice", "ffmpeg", "-v", "error", "-y", "-user_agent", UA, "-reconnect", "1", "-reconnect_on_network_error", "1",
                            "-rw_timeout", "60000000", "-ss", str(start), "-i", url, "-t", str(dur), "-map", "0:v:0", "-c", "copy", out],
                           capture_output=True, text=True)
        if r.returncode == 0 and os.path.exists(out) and os.path.getsize(out) > 100000:
            mb = os.path.getsize(out) / 2**20
            print(f"ok {os.path.basename(out)} {mb:.0f}MB in {time.time()-t0:.0f}s ({mb*8/(time.time()-t0):.1f} Mbps)", flush=True); return True
        print("retry", attempt + 1, re.sub(r"https?://\S+", "<url>", (r.stderr or "?").strip().splitlines()[-1] if r.stderr else "?")[:120], flush=True)
        time.sleep(3)
    return False
if __name__ == "__main__":
    grab(sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4])
