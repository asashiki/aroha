import json, subprocess, urllib.parse
S = json.load(open("/tmp/aroha-secret/emby.json"))[0]
def get(path, **q):
    u = S["url"].rstrip("/") + path + "?" + urllib.parse.urlencode(q)
    out = subprocess.run(["curl", "-s", "--retry", "6", "--retry-all-errors", "--retry-delay", "2", "--max-time", "40",
                          "-H", f"X-Emby-Token: {S['token']}", u], capture_output=True, text=True, check=True).stdout
    return json.loads(out)
def stream_url(item_id, src_id=None):
    q = {"api_key": S["token"], "Static": "true"}
    if src_id: q["MediaSourceId"] = src_id
    return S["url"].rstrip("/") + f"/Videos/{item_id}/stream?" + urllib.parse.urlencode(q)
