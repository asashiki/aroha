"""RIFE 4.25-lite cost per synthesized frame, clock-independent: (GPU scaled load - bg) x wall / synth frames; plus ANE/GPU power."""
import json, os, subprocess, sys, time
sys.path.insert(0, os.path.expanduser("~/Project/Aroha/aroha-lab/rt"))
from rt_bench import Macmon, summarize
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gputime import proc_gpu_ns
OUT = os.path.expanduser("~/Project/Aroha/aroha-lab/rife_power.json")
clip, start, n = sys.argv[1], sys.argv[2], sys.argv[3]
res = []
mm = Macmon(interval=250)
for pol in ["cpu-ane", "cpu-gpu", "cpu-ane", "cpu-gpu"]:
    bg = summarize(mm.window(4))
    mm.buf, mm.on = [], True; t0 = time.time()
    pr = subprocess.Popen(["/opt/homebrew/bin/python3.15", os.path.expanduser("~/Project/Aroha/aroha-lab/rife/rife_bench.py"), clip, start, n,
                        f"split-coarse-metal:{pol}"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True)
    gns = 0
    while pr.poll() is None:
        gns = max(gns, proc_gpu_ns(pr.pid)); time.sleep(0.2)
    o = pr.stdout.read().strip().splitlines()[-1]
    wall = time.time() - t0; mm.on = False; on = summarize(mm.buf)
    r = json.loads(o); synth = r["synth"]
    net = max(0, on["scaled"] - bg["scaled"]) / 100
    row = {"policy": pol, "synth": synth, "wall": round(wall, 1), "rife_ms": r["rife_ms_mean"], "rife_p95": r["rife_ms_p95"],
           "gpu_load": on["scaled"], "bg": bg["scaled"], "gpu_ms_fullclock_per_synth": round(net * wall * 1000 / synth, 2), "proc_gpu_ms_per_synth_actual": round(gns / 1e6 / synth, 2), "proc_gpu_ms_per_synth_full": round(gns / 1e6 / synth * on["freq"] / 1578, 2), "freq": on["freq"],
           "gpu_w": on["gpu_w"], "ane_w": on["ane_w"], "cpu_w": on["cpu_w"], "all_w": on["all_w"], "gpu_temp": on["gpu_temp"]}
    res.append(row); print(json.dumps(row, ensure_ascii=False), flush=True)
mm.close(); json.dump(res, open(OUT, "w"), indent=1)
