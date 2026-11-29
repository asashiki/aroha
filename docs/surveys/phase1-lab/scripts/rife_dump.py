"""Dump (prev, synthesized, next) triplets for visual inspection; pick the highest-motion pairs."""
import sys, os, subprocess, vapoursynth as vs
sys.argv = sys.argv  # src start n outdir
from rife_bench import extract, make_clip, MODEL, W, H, PS, core
src, start, n, outd = sys.argv[1], float(sys.argv[2]), int(sys.argv[3]), sys.argv[4]
os.makedirs(outd, exist_ok=True)
raw = f"/tmp/aroha_rife_dump_{os.path.basename(src)}_{start}_{n}.raw"
n = extract(src, start, n, raw)
clip = make_clip(raw, n)
out = core.tigerest.RIFE(clip, model_path=MODEL, fps_num=24000, fps_den=1001, compute_policy="cpu-ane",
                         pipeline="split-coarse-metal", generation=0, streaming=1, content_width=W, content_height=H)
def save(f, path):
    tmp = path + ".rgbs"
    with open(tmp, "wb") as fo:
        for pl in (1, 2, 0): fo.write(bytes(memoryview(f[pl]).cast("B")))   # back to G,B,R planar
    subprocess.run(["ffmpeg", "-v", "error", "-y", "-f", "rawvideo", "-pix_fmt", "gbrpf32le", "-s", f"{W}x{H}", "-i", tmp,
                    "-vf", "format=rgb24", path], check=True); os.remove(tmp)
for i in range(out.num_frames - 1):
    f = out.get_frame(i)
    if 10 <= i <= 2 * n - 4: save(f, f"{outd}/{i:03d}{'_rife' if i % 2 else '_src'}.png")
print("ok", out.num_frames)
