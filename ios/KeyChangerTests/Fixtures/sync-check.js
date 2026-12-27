// 映像と音のずれを直す値が、入れたとおりに効くかを測る。6 秒の所で音の高さが変わる見本を再生しているページで動かす。
//   plain・early・late … 音を 0・+0.2・−0.2 秒早めたとき、動画の何秒の所で音が変わるか
//   earphone           … 途中で、耳に届くまでの遅れが 0.25 秒に増えたとき(Bluetooth のイヤホンをつないだ)
//   lateness           … そのまえの、耳に届くまでの遅れ
//   backAgain          … 値を 0 に戻したとき
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };

media.loop = true;
await media.play();
keyShift.set(3);
result.started = await until(() => keyShift.status.running, 30000);
const { context } = keyShift.output, rate = context.sampleRate, size = 2048;
const meter = new AnalyserNode(context, { fftSize: size }), wave = new Float32Array(size);
keyShift.output.connect(meter);

// いま出ている音の高さ(0 を横切る回数から)
function pitch() {
  meter.getFloatTimeDomainData(wave);
  let first = -1, last = -1, count = 0;
  for (let i = 1; i < size; i++) if (wave[i - 1] < 0 && wave[i] >= 0) { if (first < 0) first = i; last = i; count++; }
  return count > 1 ? (count - 1) * rate / (last - first) : 0;
}
const middle = Math.sqrt(440 * 660) * 2 ** (3 / 12);

// 仮想の iPhone のページは、1 秒近く固まることがある。変わり目で固まると、変わってしばらくたってから気づくので、位置を正しく読めない。
// ひとつ前に見たときから 0.05 秒より長くあいた回は、測り直す(5 回まで。毎回そうなるなら、最後に測ったままを返す)。gap は、あいた秒数。
// ページは動いていても、音の出口の時計だけが 0.2 秒ほど止まったり、動画の時計だけが先へ飛んだりすることもある。そうなると音が動画とずれ、
// アプリが合わせ直す前に変わり目が来ると、ずれたまま聞こえる。音の時計(lag)か動画の時計(jump)が乱れた回も、測り直す。upset は、測り直した回の値(どれが乱れたかを、あとで調べるため)
async function changeAt(prepare) {
  for (let tries = 1, starts = 0, upset = []; ; tries++) {
    const found = await changeAtOnce(prepare);
    starts = Math.max(starts, found.starts); // 測り直す前に何度も鳴らし直していたら、それも見つける
    if (tries === 5 || found.at === null || found.gap < 0.05 && isSteady(found.lag) && Math.abs(found.jump) < 0.05) return { ...found, starts, tries, upset };
    upset.push({ at: found.at, gap: found.gap, lag: found.lag, jump: found.jump });
  }
}
// 音の高さが変わったとき、動画は何秒の所か。見ている長さ(size)の半分だけ、前に起きたことになる
async function changeAtOnce(prepare) {
  media.currentTime = 4;
  await until(() => !media.seeking && media.currentTime > 4.2, 8000);
  const before = keyShift.status.starts;
  await prepare();
  await until(() => media.currentTime > 4.8, 8000); // 位置を移したすぐあとは、動画の時計がまだ落ち着かない
  const lag = watchClock(), jump = watchMedia(media);
  await until(() => media.currentTime > 5.2, 8000);
  const starts = keyShift.status.starts - before;
  let seen = performance.now(), gap = 0;
  const isChanged = () => { const now = performance.now(); gap = (now - seen) / 1000; seen = now; return pitch() > middle; };
  if (!await until(isChanged, 3000)) return { at: null, starts };
  return { at: media.currentTime - size / 2 / rate, starts, drift: keyShift.drift, gap, lag: lag(), jump: jump(), restarts: keyShift.status.starts - before };
}

result.lateness = context.outputLatency || 0;
result.plain = await changeAt(() => {});
result.early = await changeAt(() => keyShift.lead(0.2));
result.late = await changeAt(() => keyShift.lead(-0.2));
result.backAgain = await changeAt(() => keyShift.lead(0));
result.earphone = await changeAt(() => Object.defineProperty(context, 'outputLatency', { get: () => 0.25, configurable: true }));
return JSON.stringify(result);
