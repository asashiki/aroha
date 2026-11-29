"""Offscreen renders of BD frames (vf=gpu, exact frame, software decode). usage: render_bd.py cfg1,cfg2 frame1,frame2 [--full]"""
import os, subprocess, sys
from matrix import CONFIGS, FRAMES_BD, BASE
from mpvctl import SH
OUT = os.path.expanduser("~/Project/Aroha/aroha-lab/renders-bd")
def render(cfg, frame, keep_full=False):
    clip, t, crop, _ = FRAMES_BD[frame]
    grp, label, extra, shaders = CONFIGS[cfg]
    d = f"{OUT}/{frame}"; os.makedirs(d, exist_ok=True)
    full, cp = f"{d}/{cfg}.png", f"{d}/{cfg}.crop.png"
    if (crop and os.path.exists(cp)) or (not crop and os.path.exists(full)): return
    subprocess.run(["nice", "mpv", clip, "--no-config", "--really-quiet", "--no-audio", "--hwdec=no", f"--start={t}", "--hr-seek=yes",
                    "--frames=1", "--vf=gpu=w=2940:h=1654", "--glsl-shaders=" + ":".join(f"{SH}/{s}" for s in shaders),
                    f"--o={full}", "--ovc=png"] + BASE + extra, check=True, timeout=300)
    if crop:
        x, y, w, h = crop
        subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", full, "-vf", f"crop={w}:{h}:{x}:{y}", cp], check=True)
        if not keep_full: os.remove(full)
if __name__ == "__main__":
    for f in sys.argv[2].split(","):
        for c in sys.argv[1].split(","):
            render(c, f, "--full" in sys.argv); print(f, c, flush=True)
