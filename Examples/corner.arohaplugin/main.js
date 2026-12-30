// 四种能力各一个最小例子，都只用脚本。

// 皮肤：每边四个颜色就够，其他的由 Aroha 推算。
aroha.skins.add({
  id: "mint",
  name: "薄荷",
  light: { background: "#F4FAF7", surface: "#FFFFFF", text: "#12231C", accent: "#1F7A5A" },
  dark: { background: "#0D1512", surface: "#17221D", text: "#EDF7F2", accent: "#7FDDB8" },
  panel: "#0F1814",
  roundness: 1.2,
});

// 播放器按钮：点一下执行。
aroha.buttons.add({ id: "end", title: "几点看完", symbol: "clock" }, () => {
  const { playing, position, duration, speed } = aroha.player;
  if (!playing || !duration) throw new Error("没有正在播放的内容");
  const end = new Date(Date.now() + ((duration - position) / speed) * 1000);
  aroha.toast(`${end.getHours()}:${String(end.getMinutes()).padStart(2, "0")} 看完`);
});

// 播放器按钮：弹出面板。
let count = 0;
aroha.buttons.add({ id: "laugh", title: "笑点", symbol: "face.smiling", panel: true }, (page) => {
  page.show(() => [
    { type: "text", text: `这部片笑了 ${count} 次`, style: "heading" },
    {
      type: "button", title: "又笑了一次", onTap: () => {
        count += 1;
        aroha.buttons.light("laugh", true);
        page.redraw();
      },
    },
  ]);
});

// 首页栏目：每个零件是一张卡片，从左往右排。
aroha.home.add({ id: "recent", title: "看得最多" }, async (page) => {
  const { works } = await aroha.history.summary();
  page.show(works.slice(0, 12).map((work) => ({
    type: "column", width: 138, children: [
      { type: "poster", image: { work: work.work } },
      { type: "text", text: work.title, style: "label", lines: 1 },
      { type: "text", text: `${Math.round(work.minutes)} 分钟`, style: "small", tone: "tertiary" },
    ],
  })));
});

// 详情页：换一部作品就重新调用一次。
aroha.detail.add({ id: "links", title: "在 Bangumi 上看看" }, (page, { work }) => {
  if (!work.subject) return page.show([]);
  page.show({
    type: "button", title: work.title, symbol: "arrow.up.right",
    onTap: () => aroha.open({ url: `https://bgm.tv/subject/${work.subject}` }),
  });
});
