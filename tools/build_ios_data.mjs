// iPhoneアプリ用の路線データ (ios/EkiKoko/Resources/lines.json) を stations.js から作る。
// 使い方: node tools/build_ios_data.mjs
// stations.js を再生成したら、これも実行し直す。
import fs from "node:fs";
import path from "node:path";
import vm from "node:vm";
import { fileURLToPath } from "node:url";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const ctx = { window: {} };
vm.runInNewContext(fs.readFileSync(path.join(root, "stations.js"), "utf8"), ctx);
const { STATIONS, LINE_ORDER, LINE_META } = ctx.window;

const R = 6371000;
const rad = (d) => (d * Math.PI) / 180;
function dist(a, b) {
  const dLat = rad(b.la - a.la), dLon = rad(b.lo - a.lo);
  const h = Math.sin(dLat / 2) ** 2 +
    Math.cos(rad(a.la)) * Math.cos(rad(b.la)) * Math.sin(dLon / 2) ** 2;
  return 2 * R * Math.asin(Math.sqrt(h));
}

const lines = [];
for (const [line, order] of Object.entries(LINE_ORDER)) {
  const stations = [];
  for (const name of order) {
    // 対象エリア外の駅 (stations.js に無い駅) は路線の端として打ち切る
    const s = STATIONS.find((x) => x.name === name && x.lines.includes(line));
    if (!s) continue;
    stations.push({
      n: s.name.replace(/\(.+?\)$/, ""),
      k: s.nameKana || "",
      r: s.r || "",
      la: s.lat,
      lo: s.lng,
    });
  }
  if (stations.length < 2) continue;
  // 環状線: 最初と最後の駅が近いもの (山手線・大阪環状線など)
  const loop = stations.length > 6 && dist(stations[0], stations.at(-1)) < 2500;
  lines.push({
    name: line,
    kana: LINE_META[line]?.k || "",
    color: LINE_META[line]?.c || "#145BE0",
    loop,
    stations,
  });
}

const out = path.join(root, "ios/EkiKoko/Resources/lines.json");
fs.writeFileSync(out, JSON.stringify(lines));
console.log(`${lines.length}路線 / 環状: ${lines.filter((l) => l.loop).map((l) => l.name).join("、")}`);
console.log(`${out} (${Math.round(fs.statSync(out).size / 1024)}KB)`);
