import os, runpy
os.environ["AROHA_RIFE_POLICY"] = "cpu-ane"
g = runpy.run_path(os.path.expanduser("~/Project/Aroha/aroha-lab/rt/rife_rt.vpy"), init_globals={"video_in": video_in, "container_fps": globals().get("container_fps", 0), "vs": __import__("vapoursynth")})
