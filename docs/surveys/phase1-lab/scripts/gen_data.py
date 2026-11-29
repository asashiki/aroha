import json, os, sys
sys.path.insert(0, os.path.expanduser("~/Project/Aroha/aroha-lab/bench"))
from matrix import CONFIGS, FRAMES, FRAMES_BD
L = os.path.expanduser("~/Project/Aroha/aroha-lab")
ART = os.path.expanduser("~/Project/Aroha/aroha/.artideck/artifacts/html/visual-tinker")
bench = json.load(open(f"{L}/bench_results.json"))
metrics = json.load(open(f"{L}/metrics.json")); metrics.update(json.load(open(f"{L}/metrics_bd.json")))
robust = {k.split("|")[2]: v for k, v in json.load(open(f"{L}/robust.json")).items()}
chip = json.load(open(f"{L}/chip_model.json"))
desc = json.load(open(f"{L}/analysis/descriptions.json"))
GROUP = {"scaler": "缩放", "antiring": "抗振铃", "chroma": "色度", "upscaler": "超分", "restore": "修复", "chain": "链路", "deband": "去色带"}
configs = {}
for k, (g, label, extra, shaders) in CONFIGS.items():
    d = desc.get(k, {})
    configs[k] = {"group": GROUP[g], "label": label, "what": d.get("what", ""), "verdict": d.get("verdict", ""),
                  "shaders": shaders, "opts": extra}
images = {f: sorted(x[:-4] for x in os.listdir(f"{ART}/img/{f}") if x.endswith(".jpg")) for f in os.listdir(f"{ART}/img") if os.path.isdir(f"{ART}/img/{f}")}
short = {"himmel": "辛美尔·逆光", "walk": "石墙小路", "sky": "星空渐变", "band": "四人群像", "eye": "眼部特写", "ryo": "山田凉", "bebop": "星际牛仔"}
short.update({"bd_bocchi_eye": "BD·波奇特写", "bd_bocchi_street": "BD·街头", "bd_violet": "BD·紫罗兰", "bd_5cm_night": "BD·雪夜", "bd_5cm_class": "BD·教室", "bd_bebop_gate": "BD·收费站", "bd_bebop_man": "BD·太空", "bd_frieren_4k": "4K·森林"})
frames = {k: {"note": v[3], "short": short.get(k, k), "bd": False} for k, v in FRAMES.items()}
frames.update({k: {"note": v[3], "short": short.get(k, k), "bd": True} for k, v in FRAMES_BD.items()})
for f in metrics:
    for c in list(metrics[f]):
        if c.startswith("deband"): metrics[f][c] = {}
slim = {k: {kk: vv for kk, vv in v.items() if kk != "passes"} for k, v in bench.items()}
data = {
  "defaultFrame": "bd_violet", "frameOrder": [f for f in ["bd_violet", "bd_bocchi_eye", "bd_bocchi_street", "bd_5cm_class", "bd_5cm_night", "bd_bebop_gate", "bd_bebop_man", "bd_frieren_4k", "himmel", "walk", "eye", "band", "ryo", "bebop", "sky"] if f in images],
  "robust": robust, "rifeR": chip["R_ms"],
  "frames": frames, "configs": configs, "configOrder": list(CONFIGS), "images": images, "bench": slim, "metrics": metrics,
  "presets": desc["__presets"],
  "method": desc["__method"],
}
open(f"{ART}/data.js", "w").write("window.AROHA_TINKER = " + json.dumps(data, ensure_ascii=False) + ";\n")
print("ok", len(configs), {f: len(v) for f, v in images.items()})
