"""Capture real gpu-next/macvk output (needed for ArtCNN, which legacy vf=gpu cannot run) via screencapture -l."""
import os, subprocess, sys, time
from mpvctl import Mpv, SH
from matrix import CONFIGS, FRAMES, BASE
OUT = os.path.expanduser("~/Project/Aroha/aroha-lab/renders")
WINID = os.path.join(os.path.dirname(os.path.abspath(__file__)), "winid")
def capture(cfg, frame, suffix=""):
    clip, t, (x, y, w, h), _ = FRAMES[frame]
    grp, label, extra, shaders = CONFIGS[cfg]
    opts = ["--video-sync=display-resample"] + BASE + extra + ["--glsl-shaders=" + ":".join(f"{SH}/{s}" for s in shaders), "--hwdec=no", "--hr-seek=yes"]
    m = Mpv(f"../footage/{clip}.mp4", opts, start=t, pause=True)
    time.sleep(2.5)
    od = m.get("osd-dimensions") or {}
    full = f"/tmp/cap_{frame}_{cfg}.png"
    for attempt in range(6):
        r = m.cmd("screenshot-to-file", full, "window")
        if r.get("error") == "success": break
        time.sleep(1.5)
        if attempt in (2, 4):
            m.cmd("seek", t, "absolute", "exact"); time.sleep(2.0)
    else:
        m.close(); raise RuntimeError(r)
    m.close()
    # video rect inside window: centered, mt/mb margins from osd-dimensions
    top = int(od.get("mt", 0))
    crop = f"{OUT}/{frame}/{cfg}{suffix}.crop.png"
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-i", full, "-vf", f"crop={w}:{h}:{x}:{y + top}", crop], check=True)
    return crop, od
if __name__ == "__main__":
    for f in sys.argv[2].split(","):
        for c in sys.argv[1].split(","):
            print(capture(c, f, sys.argv[3] if len(sys.argv) > 3 else ""), flush=True)
