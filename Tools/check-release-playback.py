#!/usr/bin/env python3
"""macOS: probe a mounted release with a local moving video, one case at a time.

python3 Tools/check-release-playback.py /Volumes/Aroha/Aroha.app clip720.mp4 --expect-backend ane-m5
python3 Tools/check-release-playback.py APP VIDEO --tier artcnn --expect-backend ane-artcnn --interp off
python3 Tools/check-release-playback.py APP nonstandard-size.mp4 --tier artcnn --expect-backend glsl

Tests actual player telemetry, not screen pixels or audible sync. Use a stable clip with motion
and audio for interpolation and A/V checks. Only a disposable, locally re-signed copy is run.
"""
import argparse
import ctypes
import json
import os
from pathlib import Path
import plistlib
import signal
import socket
import statistics
import subprocess as sp
import sys
import tempfile
import time
from urllib.parse import unquote, urlparse
import uuid


def arguments():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("app", type=Path)
    p.add_argument("video", type=Path)
    p.add_argument("--tier", choices=["auto", "artcnn", "m5", "restore-s", "base"], default="auto")
    p.add_argument("--expect-backend", required=True, choices=["ane-m5", "ane-artcnn", "glsl", "base"])
    p.add_argument("--interp", choices=["off", "double", "display"], default="double")
    p.add_argument("--expect-vf", choices=["off", "ll", "frc"], help="Override the expected interpolation mode")
    p.add_argument("--seconds", type=float, default=6, help="Steady-state sampling time, excluding warm-up")
    p.add_argument("--max-drops", type=int, default=0, help="Maximum combined VO + decoder drops after warm-up")
    p.add_argument("--max-avsync-ms", type=float, default=120)
    audio = p.add_mutually_exclusive_group()
    audio.add_argument("--require-audio", action="store_true", help="Fail if no audio clock is available")
    audio.add_argument("--no-audio", action="store_true", help="Disable audio entirely; cannot check A/V sync")
    p.add_argument("--entitlements", type=Path, default=Path(__file__).resolve().parents[1] / "App/ArohaLocal.entitlements")
    a = p.parse_args()
    if sys.platform != "darwin" or not a.video.is_file() or not a.entitlements.is_file():
        p.error("Requires macOS, a local video and ArohaLocal.entitlements")
    if not 1 <= a.seconds <= 600 or a.max_drops < 0 or not 0 < a.max_avsync_ms < 10000:
        p.error("Invalid duration (1..600 seconds) or tolerance")
    a.video = a.video.resolve()
    if not a.expect_vf:
        a.expect_vf = {"off": "off", "double": "ll", "display": "active"}[a.interp]
    return a


def prepare(a, work, bundle_id):
    copy = work / "Aroha.app"
    sp.run(["/usr/bin/ditto", a.app.resolve(), copy], check=True)
    info = copy / "Contents/Info.plist"
    meta = plistlib.loads(info.read_bytes())
    exe = copy / "Contents/MacOS/Aroha"
    if (meta.get("CFBundleExecutable") != "Aroha" or not exe.is_file()
            or any(p.is_symlink() for p in (exe, exe.parent, info, info.parent))):
        raise ValueError("Expected an Aroha.app bundle")
    meta.update(CFBundleIdentifier=bundle_id, SUEnableAutomaticChecks=False, SUAutomaticallyUpdate=False)
    meta.pop("CFBundleURLTypes", None)
    info.write_bytes(plistlib.dumps(meta))
    sp.run(["/usr/bin/codesign", "--force", "--sign", "-", "--options", "runtime",
            "--entitlements", a.entitlements, copy], check=True)
    return copy, exe.resolve(), meta.get("CFBundleShortVersionString")


def copied_pids(exe):
    # LaunchServices owns the child. Match the kernel's executable path, never a process name.
    lib = ctypes.CDLL("/usr/lib/libproc.dylib")
    path = ctypes.create_string_buffer(4096)
    for pid in sp.check_output(["/bin/ps", "-ax", "-o", "pid="], text=True).split():
        if lib.proc_pidpath(int(pid), path, len(path)) > 0 and path.value == os.fsencode(exe):
            yield int(pid)


def stop_copy(exe):
    for sig in (signal.SIGTERM, signal.SIGKILL):
        for pid in copied_pids(exe):
            try:
                os.kill(pid, sig)
            except ProcessLookupError:
                pass
        for _ in range(12):
            if not list(copied_pids(exe)):
                return
            time.sleep(.1)
    raise RuntimeError("Could not stop the isolated test process")


def launch(a, app, work, endpoint):
    home = work / "profile"
    home.mkdir(mode=0o700)
    sound = "audio=no" if a.no_audio else "ao=null\nmute=yes\nvolume=0"
    config = f"input-ipc-server={endpoint}\n{sound}\nloop-file=inf"
    # NSArgumentDomain treats YES/NO as strings. PluginSettings.bool requires a real Bool.
    sp.run(["/usr/bin/open", "-n", "-g", "-j", "-a", app, a.video,
            "--env", f"CFFIXED_USER_HOME={home}", "--args",
            "-SUEnableAutomaticChecks", "<false/>", "-NSQuitAlwaysKeepsWindows", "<false/>",
            "-playback.mpvConf", config, "-plugin.aroha.quality.tier", a.tier,
            "-plugin.aroha.quality.interp", "<false/>" if a.interp == "off" else "<true/>",
            "-plugin.aroha.quality.interpDisplay", "<true/>" if a.interp == "display" else "<false/>"],
           check=True, timeout=20)


def connect(endpoint):
    deadline = time.monotonic() + 18
    while time.monotonic() < deadline:
        client = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        client.settimeout(3)
        try:
            client.connect(str(endpoint))
            return client
        except (FileNotFoundError, ConnectionRefusedError):
            client.close()
            time.sleep(.15)
    raise RuntimeError("Player did not expose its private mpv socket")


PROPS = """time-pos duration pause seeking current-vo vo-configured hwdec-current video-codec width height
container-fps estimated-vf-fps aroha-sr glsl-shaders vf vf-metadata/interp frame-drop-count
decoder-frame-drop-count avsync current-ao aid mute path""".split()


def snapshot(client, reader):
    requests = [json.dumps({"command": ["get_property", key], "request_id": n}) for n, key in enumerate(PROPS)]
    client.sendall(("\n".join(requests) + "\n").encode())
    values = {}
    while len(values) < len(PROPS):
        line = reader.readline()
        if not line:
            raise RuntimeError("Player closed the IPC connection")
        reply = json.loads(line)
        if "request_id" in reply:
            values[PROPS[reply["request_id"]]] = reply.get("data")
    values["wall"] = time.monotonic()
    return values


def sample(client, reader):
    row = snapshot(client, reader)
    tags = row.pop("vf-metadata/interp") or {}
    installed = any(f.get("name") == "vtinterp" for f in row.pop("vf") or [])
    row["mode"] = tags.get("aroha-mode", "unknown" if installed else "off")
    row["fps"] = tags.get("aroha-fps")
    row["reason"] = tags.get("aroha-reason")
    for counter in ("synth", "still", "fail"):
        value = tags.get("aroha-" + counter)
        row[counter] = int(value) if value is not None else None
    return row


def measure(a, client, reader):
    # Ignore the first frames: both loading an ANE model and installing vf can reconfigure playback.
    deadline = time.monotonic() + 15
    started = None
    while True:
        row = sample(client, reader)
        if row["vo-configured"] and row["time-pos"] is not None and not row["pause"]:
            started = started or row["wall"]
            if row["wall"] - started >= 1.5 and row["aroha-sr"] != "pending" and not row["seeking"]:
                break
        if row["wall"] >= deadline:
            raise RuntimeError("No stable video playback during warm-up")
        time.sleep(.15)
    rows = [row]
    while rows[-1]["wall"] - rows[0]["wall"] < a.seconds:
        time.sleep(.25)
        rows.append(sample(client, reader))
    return rows


def assess(a, rows):
    failures = []

    def require(condition, message):
        if not condition:
            failures.append(message)

    def delta(key):
        observations = [r[key] for r in rows]
        if None in observations:
            return None
        # A loop can reset counters. Never let it cancel drops from a previous pass.
        return sum(y - x if y >= x else y for x, y in zip(observations, observations[1:]))

    for r in rows:
        path = r["path"] or ""
        if path.startswith("file://"):
            path = unquote(urlparse(path).path)
        if Path(path).resolve() != a.video:
            raise RuntimeError("The app did not open the requested local video")
    require(all(r["vo-configured"] and r["current-vo"] == "avfoundation" and r["video-codec"]
                and r["width"] and r["height"] for r in rows), "video output or decode unavailable")
    require(all(r["hwdec-current"] == "videotoolbox" for r in rows), "VideoToolbox decode not active")
    require(all(not r["pause"] for r in rows), "playback paused")
    elapsed = rows[-1]["wall"] - rows[0]["wall"]
    progress = 0
    for prev, cur in zip(rows, rows[1:]):
        if prev["time-pos"] is None or cur["time-pos"] is None:
            continue
        step = cur["time-pos"] - prev["time-pos"]
        if step < 0 and prev["duration"] and prev["time-pos"] >= prev["duration"] - 1:
            step += prev["duration"]
        progress += max(0, step)
    require(.8 * elapsed <= progress <= 1.2 * elapsed, "playback not advancing at normal speed")
    backends = sorted({str(r["aroha-sr"]) for r in rows})
    modes = sorted({r["mode"] for r in rows})
    require(backends == [a.expect_backend], "unexpected super-resolution backend")
    expected = {"ll", "frc"} if a.expect_vf == "active" else {a.expect_vf}
    require(set(modes) <= expected, "unexpected interpolation mode")
    if a.expect_vf != "off":
        require((delta("synth") or 0) > 0, "no new interpolated frames; use a moving source")
        require(delta("fail") == 0, "interpolation failure or missing failure counter")
    if a.interp == "double" and a.expect_vf != "off":
        require(all(r["fps"] and r["container-fps"] and abs(float(r["fps"]) - r["container-fps"] * 2) < .2
                    for r in rows), "not using the 2x grid")
    vo, decoder = delta("frame-drop-count"), delta("decoder-frame-drop-count")
    require(vo is not None and decoder is not None and vo + decoder <= a.max_drops, "drops over budget or missing counters")
    drift = [abs(r["avsync"]) * 1000 for r in rows if r["avsync"] is not None]
    if a.require_audio or any(r["current-ao"] or isinstance(r["aid"], int) and r["aid"] for r in rows):
        require(len(drift) == len(rows), "missing audio clock")
    require(all(not r["current-ao"] or r["current-ao"] == "null" or r["mute"] for r in rows), "audio not muted")
    if drift:
        require(max(drift) <= a.max_avsync_ms, "excessive A/V drift")
    last = rows[-1]
    return dict(ok=not failures, failures=failures, samples=len(rows), elapsed=round(elapsed, 3),
                advanced=round(progress, 3), size=[last["width"], last["height"]], codec=last["video-codec"],
                hwdec=last["hwdec-current"], vo=last["current-vo"], ao=last["current-ao"],
                tier=a.tier, shaders=[Path(s).name for s in last["glsl-shaders"] or []], backends=backends,
                interp=a.interp, modes=modes, bypass=last["reason"], source_fps=last["container-fps"],
                target_fps=last["fps"], estimated_fps=last["estimated-vf-fps"],
                synthesized=delta("synth"), still=delta("still"), vf_failures=delta("fail"),
                vo_drops=vo, decoder_drops=decoder, avsync_max_ms=round(max(drift), 2) if drift else None,
                avsync_median_ms=round(statistics.median(drift), 2) if drift else None)


def main():
    a = arguments()
    domain = "win.aroha.playbackcheck." + uuid.uuid4().hex
    with tempfile.TemporaryDirectory(prefix="aroha-play-", dir="/tmp") as tmp:
        work = Path(tmp)
        endpoint = work / "mpv.sock"
        app, exe, version = prepare(a, work, domain)
        try:
            launch(a, app, work, endpoint)
            with connect(endpoint) as client, client.makefile("rb") as reader:
                result = assess(a, measure(a, client, reader))
        finally:
            stop_copy(exe)
            sp.run(["/usr/bin/defaults", "delete", domain], stdout=sp.DEVNULL, stderr=sp.DEVNULL)
    print(json.dumps(dict(version=version, **result), ensure_ascii=False, indent=2))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(143))
    try:
        sys.exit(main())
    except (OSError, ValueError, RuntimeError, sp.SubprocessError) as error:
        print(f"Playback check failed: {error}", file=sys.stderr)
        sys.exit(1)
