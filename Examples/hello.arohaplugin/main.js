// 你好 Aroha — a minimal script plugin: a menu item, a playback hook, a toast and an overlay line.
// Install: copy this folder to ~/Library/Application Support/Aroha/Plugins/ (or use 模块 → 安装插件).

aroha.log(`loaded ${aroha.manifest.name} v${aroha.manifest.version}`);

aroha.menu.add({ id: "hello", title: "打个招呼", symbol: "hand.wave", placement: "both" }, () => {
  const n = (aroha.settings.get("count") || 0) + 1;
  aroha.settings.set("count", n);
  const where = aroha.player.playing ? ` · ${Math.floor(aroha.player.position)} 秒` : "";
  aroha.toast(`${aroha.settings.get("greeting")}，Aroha！第 ${n} 次${where}`);
});

aroha.onPlayback((e) => {
  switch (e.type) {
    case "started":
      if (aroha.settings.get("greetOnStart")) aroha.toast(`${aroha.settings.get("greeting")}！开始播放：${e.title}`);
      aroha.overlay.text("now", `▶ ${e.item && e.item.seriesTitle ? e.item.seriesTitle + " · " : ""}${e.title}`);
      setTimeout(() => aroha.overlay.text("now", null), 4000);
      break;
    case "ended":
      aroha.overlay.text("now", null);
      break;
  }
});
