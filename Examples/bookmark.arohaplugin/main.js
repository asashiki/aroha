// 登记两个动作。「语音口令」、终端和 AI 助手都会自动认得，不用改 Aroha。
let mark = null;

aroha.actions.add({
  name: "mark",
  summary: "记住现在播放到的位置",
  phrases: ["记住这里", "标记这里"],
}, () => {
  const { film, position } = aroha.player;
  if (!film) throw new Error("没有正在播放的内容");
  mark = { film, position };
  aroha.toast("记住了");
  return { position };
});

aroha.actions.add({
  name: "return",
  summary: "回到记住的位置",
  phrases: ["回到标记", "回到记住的地方"],
}, async () => {
  if (!mark || mark.film !== aroha.player.film) throw new Error("这部影片还没有标记");
  await aroha.actions.run("seek", { position: mark.position });
});
