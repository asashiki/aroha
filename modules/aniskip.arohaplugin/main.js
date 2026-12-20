// AniSkip v2. Only look up the missing interval(s) by numeric MAL and episode IDs.
// The player owns selection, countdown, cancellation and seek, including post-credit scenes.
(() => {
  function malId(item) {
    const key = item.seriesTitle && item.seriesTitle.trim() + "#" + item.season;
    if (key) {
      const rows = String(aroha.settings.get("mappings") || "").split(/[;；\n]/);
      for (const row of rows) {
        const split = row.lastIndexOf("=");
        if (split >= 0 && row.slice(0, split).trim() === key) return row.slice(split + 1).trim();
      }
    }
    for (const ids of [item.seasonProviderIds, item.providerIds]) {
      if (!ids) continue;
      const match = Object.keys(ids).find(k => /^(mal|myanimelist)$/i.test(k));
      if (match) return String(ids[match]).trim();
    }
    return "";
  }

  aroha.markers.provide(async ({ item, duration, missing }) => {
    if (!item || item.kind !== "episode" || !Number.isSafeInteger(item.episode) || item.episode < 1 ||
        !Number.isSafeInteger(item.season) || item.season < 1 || !Number.isFinite(duration) || duration <= 0) return [];
    const id = malId(item);
    if (!/^[1-9]\d{0,8}$/.test(id)) return [];
    const kinds = { op: "intro", ed: "credits" };
    const types = Object.keys(kinds).filter(type => missing.includes(kinds[type]));
    if (!types.length) return [];
    // Ask for original, unscaled timestamps. Reject mismatched cuts locally.
    const url = "https://api.aniskip.com/v2/skip-times/" + id + "/" + item.episode +
                "?types=" + types.join("&types=") + "&episodeLength=0";
    try {
      const response = await aroha.fetch(url);
      if (response.status !== 200) return [];
      const payload = JSON.parse(response.text);
      if (!payload.found || !Array.isArray(payload.results)) return [];
      const markers = [];
      for (const row of payload.results) {
        if (!row || !types.includes(row.skipType) || !row.interval || !Number.isFinite(row.episodeLength) ||
            Math.abs(row.episodeLength - duration) > 2) continue;
        const { startTime: start, endTime: end } = row.interval;
        if (!Number.isFinite(start) || !Number.isFinite(end) || start < 0 || start >= end ||
            end > duration || end - start > 240) continue;
        markers.push({ kind: kinds[row.skipType], start, end });
      }
      return markers;
    } catch (_) {
      return [];
    }
  });
})();
