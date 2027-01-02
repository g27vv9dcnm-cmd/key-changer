// 曲の途中でキーを変えるとき、変わる時刻と高さが合っているか、途切れないかを測る。0〜6 秒が 440Hz の見本を再生しているページで動かす。
//   passes … 速さごとに、1 秒の所から流したときの [変わった時刻(曲の中の秒), 高さ(元の何半音上か)] の並び
//   back … 通り過ぎたあとに、前へ戻したときの高さ。linked … 速さとキーをいっしょに変えているときの並び
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = { passes: [] };
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const isRunning = () => keyShift.status.running;
let meter = null;
const wave = new Float32Array(2048);
function sound() {
  const { output } = keyShift, zero = [];
  if (!output) return {};
  if (meter?.context !== output.context) { meter = new AnalyserNode(output.context, { fftSize: 2048 }); output.connect(meter); }
  meter.getFloatTimeDomainData(wave);
  for (let i = 1; i < wave.length; i++) if (wave[i - 1] < 0 && wave[i] >= 0) zero.push(i - wave[i] / (wave[i] - wave[i - 1]));
  const hz = meter.context.sampleRate * (zero.length - 1) / (zero.at(-1) - zero[0]);
  return { by: 12 * Math.log2(hz / 440), size: Math.sqrt(wave.reduce((sum, v) => sum + v * v, 0) / wave.length) };
}
// 忙しい Mac では、変わり目と関係なく、映像とのずれを合わせ直したり、鳴り始めが遅れたりすることがある。
// ページが少しの間固まると、変わってしばらくたってから気づくので、変わった位置も正しく読めない(gap … 見る間が、いちばんあいた秒数)。
// そのときの記録は調べたいものではないので、音を波に戻す部品が落ち着くのを待って、6 回まで測り直す。毎回そうなるなら、最後に測ったままを返す。
async function follow(from, to) {
  for (let tries = 1; ; tries++) {
    const pass = { ...await followOnce(from, to), tries, slowness: keyShift.status.slowness };
    if (tries === 6 || pass.restarts === 0 && pass.gap < 0.15 && pass.seen[0]?.[0] < from + 1.2) return pass;
    await untilDecoderIsQuick(15000);
  }
}
async function followOnce(from, to) {
  media.currentTime = from;
  if (media.paused) await media.play();
  await until(() => isRunning() && !media.seeking && media.currentTime > from + 0.5, 15000);
  sound(); // 測る部品をつなぎ、音がたまるのを待つ
  await sleep(150);
  await until(() => sound().size > 0.1, 1000); // 忙しい Mac では、鳴らし始めた音が出口に届くまで、もっとかかる。1 秒待っても聞こえなければ、途切れとして数える
  const seen = [], { starts } = keyShift.status;
  let quietest = 1, quietAt = null, last = null, gap = 0, looked = performance.now();
  while (media.currentTime < to) {
    const { by, size } = sound(), now = Math.round(by * 10) / 10;
    if ((size ?? 0) < quietest) { quietest = size ?? 0; quietAt = media.currentTime; }
    gap = Math.max(gap, (performance.now() - looked) / 1000);
    looked = performance.now();
    // 変わる途中の高さは数えない。同じ高さが 2 回続いたら、そこで変わったことにする
    if (last && last.now === now && seen.at(-1)?.[1] !== now) seen.push([last.time, now]);
    if (!last || last.now !== now) last = { now, time: media.currentTime };
    await sleep(8);
  }
  return { seen, quietest, quietAt, gap, restarts: keyShift.status.starts - starts };
}

await media.play();
keyShift.set(2);
keyShift.effects({ turns: [{ from: 2.5, by: 5 }, { from: 3.5, by: -4 }] });
for (const rate of [1, 1.5]) {
  setSpeed(media, rate);
  result.passes.push({ rate, ...await follow(1, 4.6) });
}
setSpeed(media, 1);
result.back = (await follow(1, 2.2)).seen.map(([, by]) => by);
keyShift.effects({ isLinked: true, turns: [{ from: 2.5, by: 5 }] });
setSpeed(media, 1.5); // テープのように速く回すと、7 半音高くなる
result.linked = (await follow(1, 4.2)).seen;
setSpeed(media, 1);
keyShift.set(0); // 元の高さのまま始まり、途中だけ変わる曲
keyShift.effects({ turns: [{ from: 2.5, by: 1 }] });
result.fromOriginal = (await follow(1, 3.4)).seen;
return JSON.stringify(result);
