import sys, json, subprocess
sys.path.insert(0, "/tmp/aroha-secret")
from grab import direct, UA
picks = json.load(open("/tmp/aroha-secret/picks.json"))
picks.update({"bocchi_e2": "931586", "kon_s2e2": "966357"})
for name, item in picks.items():
    if name == "eva": continue
    try:
        url = direct(item)
        out = subprocess.run(["ffprobe", "-v", "error", "-user_agent", UA, "-rw_timeout", "60000000", "-show_chapters", "-show_entries",
                              "stream=codec_name,width,height,pix_fmt,r_frame_rate:format=duration", "-select_streams", "v:0", "-of", "json", url],
                             capture_output=True, text=True, timeout=180).stdout
        d = json.loads(out)
        s = d["streams"][0]
        ch = [(round(float(c["start_time"])), c.get("tags", {}).get("title", "")) for c in d.get("chapters", [])]
        print(name, item, s["codec_name"], f'{s["width"]}x{s["height"]}', s["pix_fmt"], s["r_frame_rate"], round(float(d["format"]["duration"])), "s | chapters:", ch[:10])
    except Exception as e:
        print(name, item, "ERR", str(e)[:80])
