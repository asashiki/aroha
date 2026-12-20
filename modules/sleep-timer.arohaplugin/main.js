// Wall-clock sleep timer. The host cancels timers on deactivation.
let pending = null;
aroha.menu.add({ id: "sleep", title: "睡眠定时 · 开始或取消", symbol: "moon.zzz" }, () => {
  if (pending !== null) {
    clearTimeout(pending);
    pending = null;
    aroha.toast("睡眠定时已取消");
    return;
  }
  const minutes = Math.max(1, Math.min(120, Math.round(Number(aroha.settings.get("minutes")) || 30)));
  pending = setTimeout(() => {
    pending = null;
    if (aroha.player.playing && !aroha.player.paused) {
      aroha.player.pause();
      aroha.toast("定时结束，已暂停播放");
    }
  }, minutes * 60000);
  aroha.toast(minutes + " 分钟后暂停播放");
});
