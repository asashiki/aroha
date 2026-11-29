"""Cross-chip GPU budget model calibrated on MacBook Air 13 M5 (8-core GPU).
U = (S * f_out + R * f_synth) / 1000 / C / theta ; S,R in full-clock ms on the reference chip."""
import json
REF = 65600  # Geekbench 6 Metal, Air 13 M5 8-core
CHIPS = [  # name, GB6 Metal, sustained factor (fanless Air ~0.82 per Notebookcheck loop; fans ~1.0)
  ("Air 13 M5 8核（本机）", 65600, 0.82), ("Air 13/15 M5 10核", 70697, 0.80), ("Pro 14 M5 10核", 72846, 1.0),
  ("M2 Pro 19核", 82857, 1.0), ("M3 Pro 18核", 77201, 1.0), ("M6 12核", 90430, 1.0),
  ("M1 Max 32核", 108837, 1.0), ("M4 Pro 20核", 115308, 1.0), ("M5 Pro 20核", 136355, 1.0), ("M5 Max 40核", 239262, 1.0)]
S = {"M5 基线链": 12.63, "Restore L 链": 17.21, "Restore VL 单开": 22.76, "Restore UL 单开": 60.40, "Tigerest 默认": 11.63,
     "激进 UL 链": 110.7, "ArtCNN C4F16 链（估）": 16.0}
R = {"cpu-ane": 6.0, "cpu-gpu": 11.5}
SCEN = [("M5 基线链", False), ("M5 基线链", True), ("Restore L 链", False), ("Restore L 链", True), ("Restore VL 单开", False),
        ("Restore VL 单开", True), ("ArtCNN C4F16 链（估）", True), ("Restore UL 单开", False), ("激进 UL 链", True)]
def U(s, rife, C, th, pol="cpu-ane"):
    dem = s * (48 if rife else 24) + (R[pol] * 24 if rife else 0)
    return dem / 1000 / (C / REF) / th
rows = []
for name, gb, th in CHIPS:
    rows.append({"chip": name, "C": round(gb / REF, 2), "theta": th, **{f"{k}{'+RIFE' if r else ''}": round(U(S[k], r, gb, th) * 100) for k, r in SCEN}})
json.dump({"S_ms_fullclock_ref": S, "R_ms": R, "rows": rows}, open("chip_model.json", "w"), ensure_ascii=False, indent=1)
hdr = ["chip", "C"] + [f"{k}{'+RIFE' if r else ''}" for k, r in SCEN]
print(" | ".join(hdr))
for r in rows: print(" | ".join(str(r[h]) for h in hdr))
