#!/bin/zsh
# M1 acceptance run (docs/handoff/PHASE2_KICKOFF.md). Needs: unlocked screen, Aroha window visible on the
# current Space, nobody using the Mac (it goes fullscreen). Writes build/acceptance-<time>.json + .log.
# usage: scripts/acceptance.sh [clip]   (default: aroha-lab BD clip of Bocchi the Rock! OP)
set -u
CLIP=${1:-$HOME/Project/Aroha/aroha-lab/footage-bd/bocchi_op.mkv}
OUT=build/acceptance-$(date +%Y%m%d-%H%M%S)
mkdir -p build
exec > >(tee "$OUT.log") 2>&1
j() { aroha doctor --json; }
field() { python3 -c "import json,sys; d=json.load(sys.stdin); print(eval('d'+sys.argv[1]))" "$1"; }
delayed() { j | field "['frames']['delayed'] + d['frames']['dropped']"; }   # late OR dropped frames
echo "== Aroha M1 acceptance · $(date) · $(sysctl -n hw.model) · clip: $(basename $CLIP)"
pmset -g batt | grep -q "AC Power" || echo "⚠️ 正在用电池供电（$(pmset -g batt | grep -o '[0-9]*%')）：性能可能受限，结果不可作为验收依据"
echo "后台负载（前 5 个进程 %CPU）："; ps -Ao %cpu,comm -r | sed -n 2,6p | cut -c1-100
BG=$(ps -Ao %cpu -r | sed -n 2,40p | awk '{s+=$1} END {printf "%d", s}')
[ "$BG" -gt 150 ] && echo "⚠️ 后台进程合计约 ${BG}% CPU：延迟帧结果会受干扰（第一阶段在安静后台下测得 0 延迟帧）"

echo "\n[1] 播放 + 默认配方 m5 + RIFE，全屏"
aroha play "$CLIP" --recipe m5 --rife --fs || exit 1
sleep 20
j > "$OUT-rife.json"; aroha doctor
python3 - "$OUT-rife.json" <<'PY'
import json,sys
d=json.load(open(sys.argv[1])); p=d["pipeline"]; r=p["rife"]
ok=lambda c: "✅" if c else "❌"
print(ok(p["vo"]=="gpu-next" and p["gpuContext"]=="macvk"), "gpu-next / macvk 激活:", p["vo"], p["gpuContext"])
print(ok(p["anime4kPasses"]>0), "Anime4K 实际出 Pass:", p["anime4kPasses"])
out=d["fps"].get("output") or 0
print(ok(abs(out-47.952)<0.5), "RIFE 输出帧率 ≈ 47.95:", round(out,3))
sr=r.get("synthRatio") or 0
print(ok(0.45<=sr<=0.52 and r["effective"]), "RIFE 生效且合成率≈49%:", r["effective"], round(sr*100,1), "%", "旁路原因:", r.get("bypassReason"))
PY

echo "\n[1b] M5 + RIFE 持续 20 秒的延迟帧"
D0=$(delayed); sleep 20; D1=$(delayed)
echo "M5 + RIFE 20 秒延迟+丢帧增量: $((D1 - D0))  $([ $((D1 - D0)) -eq 0 ] && echo ✅ || echo ❌)"

echo "\n[2] HUD / 全屏切换 / 窗口缩放 时的延迟帧（关 RIFE，只测操作本身）"
aroha rife off; sleep 6
D0=$(delayed)
aroha hud on; sleep 3; aroha hud off; sleep 2
aroha fullscreen off; sleep 3; aroha window-scale 0.6; sleep 3; aroha window-scale 1.0; sleep 3; aroha fullscreen on; sleep 4
D1=$(delayed)
echo "延迟+丢帧增量（HUD + 全屏切换 + 缩放）: $((D1 - D0))  $([ $((D1 - D0)) -eq 0 ] && echo ✅ || echo ❌)"

echo "\n[3] 暂停 10 秒后的进程 CPU"
PID=$(j | field "['pid']")
aroha pause pause; sleep 10
top -l 3 -s 2 -pid $PID -stats pid,cpu,command | tail -1
CPU=$(top -l 3 -s 2 -pid $PID -stats cpu | tail -1 | tr -d ' ')
echo "暂停后进程 CPU: ${CPU}%  $(python3 -c "print('✅' if float('$CPU')<2 else '❌')")"
aroha pause resume

echo "\n[4] doctor 与 HUD 同源：两者都读同一个 PerfSnapshot（HUD 每秒一帧，doctor 按需取最新一帧）"
aroha hud on; sleep 2; j > "$OUT-hud.json"; aroha hud off
aroha stop
echo "\n完成：$OUT.log / $OUT-rife.json"
