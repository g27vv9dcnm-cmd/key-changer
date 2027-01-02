// アプリが測った「頼んでから届くまでの秒数」が、本当にかかった秒数と合っているかを調べる。合っていないと、いつから鳴らせるかをまちがえる。
// 前に play-log.js・start-plan.js・pv-shifter.js・sound-shaper.js・key-engine.js をつないで動かす。
// 2 秒ずつの切れが並んだ音を、どれも頼んでから 0.3 秒で届ける。アプリは、先の切れを、要る前から頼んでおく。
// 途中で 1 回だけ、先に頼んだ分も、そのあとに頼み直した分も、通信が切れて届かない。
//   seen   … アプリの記録の「届いた」。[切れの番号, 秒]
//   real   … 本当に届いた分。[切れの番号, 秒]
//   failed … 届かなかった回数
const sleep = ms => new Promise(r => setTimeout(r, ms)), until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(20)) if (is()) return true; return false; };
// 2 秒の 440Hz(wav の形)
const RATE = 8000, COUNT = RATE * 2, sound = new Uint8Array(44 + COUNT * 2), view = new DataView(sound.buffer);
[...'RIFF'].forEach((c, i) => view.setUint8(i, c.charCodeAt(0)));
[...'WAVEfmt '].forEach((c, i) => view.setUint8(8 + i, c.charCodeAt(0)));
[...'data'].forEach((c, i) => view.setUint8(36 + i, c.charCodeAt(0)));
[[4, 36 + COUNT * 2], [16, 16], [24, RATE], [28, RATE * 2], [40, COUNT * 2]].forEach(([at, value]) => view.setUint32(at, value, true));
[[20, 1], [22, 1], [32, 2], [34, 16]].forEach(([at, value]) => view.setUint16(at, value, true));
for (let i = 0; i < COUNT; i++) view.setInt16(44 + i * 2, 9000 * Math.sin(2 * Math.PI * 440 / RATE * i), true);

const startedAt = performance.now(), video = Object.assign(new EventTarget(), { playbackRate: 1, paused: false, seeking: false, readyState: 4, duration: 60 });
Object.defineProperty(video, 'currentTime', { get: () => (performance.now() - startedAt) / 1000 });
const BROKEN = 5, pieces = Array.from({ length: 30 }, (_, i) => ({ from: i * 2, to: i * 2 + 2 })), real = [];
let failed = 0;
async function bring(piece) {
  const from = performance.now(), number = pieces.indexOf(piece);
  await sleep(300);
  if (number === BROKEN && failed < 2) { failed++; throw new Error('通信が切れた'); }
  real.push([number, (performance.now() - from) / 1000]);
  return sound.slice();
}
// 先に頼んだ 1 つ分だけを覚えておく(HlsTrack と同じ)
let coming = null;
const track = {
  pieces, isAll: () => true, endOf: piece => piece.to, at: time => pieces.find(p => time >= p.from && time < p.to), redo() {},
  async fetch(piece) { const mine = coming = { piece, data: bring(piece) }; try { await mine.data; } catch (error) { if (coming === mine) coming = null; throw error; } },
  fetchNext(piece) { const next = pieces[pieces.indexOf(piece) + 1]; return next && !next.sound ? this.fetch(next) : null; },
  encoded(piece) { const ready = coming?.piece === piece ? coming.data : bring(piece); if (coming?.piece === piece) coming = null; return ready; },
};
const engine = keyEngine({ current: () => video, trackOf: () => track, silence() {}, tell() {} });
engine.set(3);
const isDone = await until(() => pieces[BROKEN].ready && pieces[BROKEN + 2].ready, 25000); // 届かなかった分は、3 秒休んでから頼み直す
engine.set(0);
const seen = engine.log(200).map(line => /届いた 切れ=(\d+) 秒=([\d.]+)/.exec(line)).filter(Boolean).map(([, number, seconds]) => [Number(number), Number(seconds)]);
return JSON.stringify({ isDone, failed, seen, real });
