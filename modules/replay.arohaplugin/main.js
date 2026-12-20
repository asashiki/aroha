aroha.menu.add({ id: "replay", title: "回看一句", symbol: "gobackward" }, () => {
  if (!aroha.player.playing) return;
  const seconds = Math.max(1, Math.min(30, Number(aroha.settings.get("seconds")) || 5));
  const position = aroha.player.position;
  const target = Math.max(0, position - seconds);
  aroha.player.seek(target);
  aroha.toast("回看 " + Math.round(position - target) + " 秒");
});
