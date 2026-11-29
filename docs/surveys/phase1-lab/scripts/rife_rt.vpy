# Real-time RIFE inside mpv (vf=vapoursynth). Reuses Tigerest's 4.25-lite Core ML plugin; adds the frame props its mpv bridge normally sets.
import vapoursynth as vs, os
core = vs.core
core.num_threads = 2
core.max_cache_size = 256
HERE = os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else os.path.expanduser("~/Project/Aroha/aroha-lab/rt")
if not any(p.identifier == "io.github.tigerest.rife" for p in core.plugins()):
    core.std.LoadPlugin(path=os.path.join(HERE, "tigerest-rife-vs.dylib"))
MODEL = "/Applications/Tigerest Theater.app/Contents/Resources/rife/model"
POLICY = os.environ.get("AROHA_RIFE_POLICY", "cpu-ane")
src = globals()['video_in']
cfps = float(globals().get("container_fps", 0) or 0)
if abs(cfps - 23.976) < 0.01: fn, fd = 24000, 1001
elif abs(cfps - 29.97) < 0.01: fn, fd = 30000, 1001
elif cfps > 0: fn, fd = int(round(cfps * 1000)), 1000
else: fn, fd = 24000, 1001
src = core.std.AssumeFPS(src, fpsnum=fn, fpsden=fd)
def tag(n, f):
    o = f.copy(); p = o.props
    p["_TigerestLastFrame"] = 0; p["_TigerestColorKnown"] = 1; p["_TigerestRifeTimingAvailable"] = 1
    p["_Matrix"] = 0; p["_Transfer"] = 1; p["_Primaries"] = 1; p["_Range"] = 1; p["_FieldBased"] = 0; p["_DurationNum"] = fd; p["_DurationDen"] = fn
    return o
rgb = core.resize.Bicubic(src, format=vs.RGBS, matrix_in_s="709", range_in_s="limited", range_s="full")
rgb = core.std.ModifyFrame(rgb, rgb, tag)
native = core.tigerest.RIFE(rgb, model_path=MODEL, fps_num=fn, fps_den=fd, compute_policy=POLICY, pipeline="split-coarse-metal",
                            generation=0, streaming=1, content_width=src.width, content_height=src.height)
import json, time
STATS = {"frames": 0, "synth": 0, "ms": [], "reasons": {}, "t0": time.time()}
SPATH = os.environ.get("AROHA_RIFE_STATS", "/tmp/aroha_rife_rt.json")
def stat(n, f):
    p = f.props; STATS["frames"] += 1
    r = p.get("_TigerestRifeReason", b""); r = r.decode() if isinstance(r, bytes) else str(r)
    STATS["reasons"][r] = STATS["reasons"].get(r, 0) + 1
    if p.get("_TigerestRifeSynthesized"): STATS["synth"] += 1; STATS["ms"].append(round(float(p.get("_TigerestRifeTimeMs", 0)), 2))
    if STATS["frames"] % 24 == 0:
        json.dump({**STATS, "ms": STATS["ms"][-2000:], "elapsed": time.time() - STATS["t0"]}, open(SPATH, "w"))
    return f
native = core.std.ModifyFrame(native, native, stat)
out = core.resize.Bicubic(native, format=src.format.id, matrix_s="709", range_in_s="full", range_s="limited")
out.set_output()
