import subprocess, sys, os
from matrix import *
from mpvctl import SH
OUT = os.path.expanduser("~/Project/Aroha/aroha-lab/renders")
def render(cfg, frame, out=None):
    clip, t, _, _ = FRAMES[frame]
    grp, label, extra, shaders = CONFIGS[cfg]
    out = out or f"{OUT}/{frame}/{cfg}.png"
    os.makedirs(os.path.dirname(out), exist_ok=True)
    if os.path.exists(out): return out
    args = ["nice", "mpv", f"../footage/{clip}.mp4", "--no-config", "--really-quiet", "--no-audio", "--hwdec=no",
            f"--start={t}", "--hr-seek=yes", "--frames=1", "--vf=gpu=w=2940:h=1654",
            "--glsl-shaders=" + ":".join(f"{SH}/{s}" for s in shaders), f"--o={out}", "--ovc=png"] + BASE + extra
    subprocess.run(args, check=True, timeout=120)
    return out
if __name__ == "__main__":
    cfgs = sys.argv[1].split(",") ; frames = sys.argv[2].split(",")
    for f in frames:
        for c in cfgs: print(render(c, f))
