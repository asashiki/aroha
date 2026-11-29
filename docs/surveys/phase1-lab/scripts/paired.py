import sys, os, json, statistics as st
sys.path.insert(0, "."); from off_bench import run, Macmon
mm = Macmon(interval=250); rows = {}
for rep in range(5):
    for size in ["2940x1654", "2560x1440"]:
        for cfg in ["ewa_lanczos", "chain_m5"]:
            w, h = map(int, size.split("x"))
            r = run(mm, "../footage-bd/bocchi_op.mkv", 10, 240, cfg, w, h, reps=1)["runs"][0]
            rows.setdefault(f"{cfg}@{size}", []).append((r["ms_actual"], r["ms_fullclock"]))
mm.close()
for k, v in rows.items():
    a = [x[0] for x in v]; f = [x[1] for x in v]
    print(f"{k:22s} actual median {st.median(a):6.2f} ms (min {min(a):.2f})   fullclock median {st.median(f):6.2f} ms")
json.dump(rows, open("../paired.json", "w"))
