"""Run Tigerest's RIFE 4.25-lite VapourSynth plugin standalone on real frames; time per synthesized frame."""
import vapoursynth as vs, time, sys, os, json, subprocess, statistics
core = vs.core
core.std.LoadPlugin(path=os.path.join(os.path.dirname(os.path.abspath(__file__)), "tigerest-rife-vs.dylib"))
MODEL = "/Applications/Tigerest Theater.app/Contents/Resources/rife/model"
W, H = 1920, 1080
PS = W * H * 4
LASTN = [0]

def extract(src, start, n, out):
    if not os.path.exists(out):
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-ss", str(start), "-i", src, "-frames:v", str(n),
                        "-vf", "scale=in_range=tv:out_range=pc", "-pix_fmt", "gbrpf32le", "-f", "rawvideo", out], check=True)
    return os.path.getsize(out) // (PS * 3)

def make_clip(raw, n, fpsn=24000, fpsd=1001):
    LASTN[0] = n - 1
    blank = core.std.BlankClip(width=W, height=H, format=vs.RGBS, length=n, fpsnum=fpsn, fpsden=fpsd)
    fh = open(raw, "rb")
    def fill(n, f):
        fout = f.copy()
        fh.seek(n * PS * 3)
        g, b, r = fh.read(PS), fh.read(PS), fh.read(PS)
        for plane, data in ((0, r), (1, g), (2, b)):
            memoryview(fout[plane]).cast("B")[:] = data
        props = fout.props
        props["_Matrix"] = 0; props["_Transfer"] = 1; props["_Primaries"] = 1; props["_Range"] = 1; props["_FieldBased"] = 0; props["_TigerestColorKnown"] = 1; props["_TigerestLastFrame"] = 1 if n == LASTN[0] else 0; props["_TigerestRifeTimingAvailable"] = 1; props["_DurationNum"] = fpsd; props["_DurationDen"] = fpsn
        return fout
    return core.std.ModifyFrame(blank, blank, fill)

def bench(raw, n, pipeline, policy, dump=None):
    clip = make_clip(raw, n)
    out = core.tigerest.RIFE(clip, model_path=MODEL, fps_num=24000, fps_den=1001, compute_policy=policy,
                             pipeline=pipeline, generation=0, streaming=1, content_width=W, content_height=H)
    times, props_ms, synth = [], [], 0
    reasons = {}
    for i in range(out.num_frames):
        t = time.perf_counter(); f = out.get_frame(i); dt = (time.perf_counter() - t) * 1000
        p = dict(f.props)
        r = p.get("_TigerestRifeReason", b""); r = r.decode() if isinstance(r, bytes) else str(r); reasons[r] = reasons.get(r, 0) + 1
        if p.get("_TigerestRifeSynthesized"):
            synth += 1
            if synth > 8: props_ms.append(p.get("_TigerestRifeTimeMs", 0))
        if i >= 18: times.append(dt)   # skip warm-up
        if dump and i in dump:
            with open(f"{dump[i]}.rgbs", "wb") as fo:
                for pl in (0, 1, 2): fo.write(bytes(memoryview(f[pl]).cast("B")))
    return {"pipeline": pipeline, "policy": policy, "out_frames": out.num_frames, "synth": synth,
            "wall_ms_per_outframe_mean": round(statistics.mean(times), 2), "wall_p95": round(sorted(times)[int(len(times)*.95)], 2),
            "rife_ms_mean": round(statistics.mean(props_ms), 2) if props_ms else None,
            "rife_ms_p95": round(sorted(props_ms)[int(len(props_ms)*.95)], 2) if props_ms else None,
            "reasons": reasons, "last_props": {k: v for k, v in p.items() if k.startswith("_TigerestRife")}}

if __name__ == "__main__":
    src, start, n = sys.argv[1], float(sys.argv[2]), int(sys.argv[3])
    raw = f"/tmp/aroha_rife_{os.path.basename(src)}_{start}_{n}.raw"
    n = extract(src, start, n, raw)
    combos = [c.split(":") for c in sys.argv[4].split(",")]
    for pl, po in combos:
        try: print(json.dumps(bench(raw, n, pl, po), ensure_ascii=False), flush=True)
        except Exception as e: print(json.dumps({"pipeline": pl, "policy": po, "error": str(e)}), flush=True)
