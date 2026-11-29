"""Objective crop metrics vs ewa_lanczos baseline: edge sharpness (mean Sobel |grad| on luma), mean abs diff, and
'line darkness' (mean luma of strongest-edge pixels' dark side approximated by 5th percentile luma)."""
import json, os, sys, glob
import numpy as np
from PIL import Image
R = os.path.expanduser("~/Project/Aroha/aroha-lab/renders-bd")
def luma(p):
    a = np.asarray(Image.open(p).convert("RGB")).astype(np.float32) / 255.0
    return 0.2126 * a[..., 0] + 0.7152 * a[..., 1] + 0.0722 * a[..., 2], a
def sobel(y):
    gx = (y[1:-1, 2:] - y[1:-1, :-2]) * 2 + (y[:-2, 2:] - y[:-2, :-2]) + (y[2:, 2:] - y[2:, :-2])
    gy = (y[2:, 1:-1] - y[:-2, 1:-1]) * 2 + (y[2:, :-2] - y[:-2, :-2]) + (y[2:, 2:] - y[:-2, 2:])
    return np.hypot(gx, gy)
def banding(y):
    # count of distinct small steps in smooth areas: fraction of pixels with tiny nonzero gradient (staircase indicator)
    g = sobel(y); flat = g < 0.02
    d = np.abs(np.diff(np.round(y * 255), axis=1))[1:-1, :-1]
    return float(((d == 1) & flat[:, :d.shape[1]]).mean())
out = {}
for fr in sorted(os.listdir(R)):
    base = f"{R}/{fr}/ewa_lanczos.crop.png"
    if not os.path.exists(base): continue
    yb, ab = luma(base); sb = sobel(yb).mean()
    for p in sorted(glob.glob(f"{R}/{fr}/*.crop.png")):
        c = os.path.basename(p)[:-9]
        y, a = luma(p); s = sobel(y).mean()
        out.setdefault(fr, {})[c] = {"sharp_pct": round(float(s / sb - 1) * 100, 1),
                                    "diff": round(float(np.abs(a - ab).mean() * 255), 2),
                                    "dark_p5": round(float(np.percentile(y, 5) * 255), 1),
                                    "banding": round(banding(y) * 100, 2)}
json.dump(out, open(os.path.expanduser("~/Project/Aroha/aroha-lab/metrics_bd.json"), "w"), ensure_ascii=False, indent=1)
for fr in out:
    print(fr, {k: v["sharp_pct"] for k, v in out[fr].items() if k.startswith(("chain", "artcnn", "a4k_rs_m", "a4k_rs_ul", "ravu_zoom"))})
