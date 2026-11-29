"""Drive mpv (gpu-next / macvk) over JSON IPC: screenshot rendered output & sample per-pass GPU timings."""
import json, os, socket, subprocess, time, sys

import glob
# Shader set: reuse the GLSL bundle shipped in a local Tigerest Theater profile (override with AROHA_SHADERS).
SH = os.environ.get("AROHA_SHADERS") or (glob.glob(os.path.expanduser("~/Library/Application Support/Tigerest Theater/profiles/*/mpv/shaders")) or [""])[0]

class Mpv:
    def __init__(self, src, opts, start=None, pause=True, w=2940, h=1654):
        self.sock = f"/tmp/aroha-mpv-{os.getpid()}.sock"
        if os.path.exists(self.sock): os.remove(self.sock)
        args = ["mpv", src, "--no-config", "--vo=gpu-next", "--gpu-api=vulkan", "--gpu-context=macvk",
                "--no-audio", "--no-border", "--ontop=yes", "--fs", "--native-fs=no", f"--geometry={w}x{h}+0+0", "--keepaspect-window=no",
                "--no-osc", "--osd-level=0", "--no-input-default-bindings", "--loop-file=inf",
                "--hwdec=videotoolbox", "--icc-profile-auto=no", "--target-colorspace-hint=no",
                f"--input-ipc-server={self.sock}", "--idle=no", "--log-file=/tmp/aroha-mpv.log"]
        if start is not None: args.append(f"--start={start}")
        if pause: args.append("--pause")
        args += opts
        self.p = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE)
        for _ in range(100):
            if os.path.exists(self.sock): break
            time.sleep(0.1)
        self.s = socket.socket(socket.AF_UNIX); self.s.connect(self.sock); self.f = self.s.makefile("rb"); self.rid = 0

    def cmd(self, *a):
        self.rid += 1
        self.s.sendall((json.dumps({"command": list(a), "request_id": self.rid}) + "\n").encode())
        while True:
            m = json.loads(self.f.readline())
            if m.get("request_id") == self.rid: return m

    def get(self, p): return self.cmd("get_property", p).get("data")

    def wait_ready(self, t=15):
        t0 = time.time()
        while time.time() - t0 < t:
            if self.get("estimated-vf-fps") is not None or (self.get("video-params") and self.get("vo-passes")): break
            time.sleep(0.2)
        time.sleep(1.5)

    def close(self):
        try: self.cmd("quit")
        except Exception: pass
        try: self.p.wait(5)
        except Exception: self.p.kill()

def chain(*names):
    return "--glsl-shaders=" + ":".join(f"{SH}/{n}" for n in names) if names else "--glsl-shaders="

if __name__ == "__main__":
    m = Mpv(sys.argv[1], [], start=10)
    m.wait_ready()
    print("osd", m.get("osd-dimensions"), "vo", m.get("current-vo"), "gpu", m.get("current-gpu-context"))
    print(json.dumps(m.get("vo-passes"))[:800])
    m.close()
