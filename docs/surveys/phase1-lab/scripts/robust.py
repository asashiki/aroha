"""Round-robin, 5 reps each, median: reduces drift from background load. Writes ../robust.json"""
import sys, json, statistics as st
sys.path.insert(0, "."); from off_bench import run, Macmon
clip, start, size, cfgs = sys.argv[1], float(sys.argv[2]), sys.argv[3], sys.argv[4].split(",")
w, h = map(int, size.split("x")); OUT = "../robust.json"
try: res = json.load(open(OUT))
except Exception: res = {}
mm = Macmon(interval=250); rows = {c: [] for c in cfgs}
for rep in range(5):
    for c in cfgs:
        r = run(mm, clip, start, 240, c, w, h, reps=1)["runs"][0]; rows[c].append(r)
mm.close()
for c, v in rows.items():
    key = f"{clip.split('/')[-1]}|{size}|{c}"
    res[key] = {"actual_med": round(st.median(x["ms_actual"] for x in v), 2), "actual_min": round(min(x["ms_actual"] for x in v), 2),
                "full_med": round(st.median(x["ms_fullclock"] for x in v), 2), "freq_med": st.median(x["freq"] for x in v),
                "gpu_w_med": round(st.median(x["gpu_w"] for x in v), 2), "runs": v}
    print(f'{key:52s} actual {res[key]["actual_med"]:7.2f} (min {res[key]["actual_min"]:.2f})  full {res[key]["full_med"]:7.2f}', flush=True)
json.dump(res, open(OUT, "w"), indent=1)
