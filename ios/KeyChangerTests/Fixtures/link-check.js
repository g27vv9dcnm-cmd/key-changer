// 「速さとキーをいっしょに変える」が効くかを測る。0〜6 秒が 440Hz の見本を再生しているページで動かす。
//   steps … 速さごとの、音の高さ(hz)と波の乱れ(wobble)、動画とのずれ(drift)
//   slide … 速さを 1 倍から 1.5 倍まで、指で動かすように少しずつ変えた間の、いちばん小さい音(quietest)と、鳴らし直した回数。
//           アプリと同じように、page-controls.js に頼んで速さを変える。
//           clock は、原因を探すための、[動かし始めてからのミリ秒, 動画の位置] の記録
//   both … 別々に変えるとき、速さ(1 → 1.25)とキー(+2 → −3)を、1 つの点で動かすように同時に変えた間
//   plain … 速さが 1 倍なら、元の音のままか。apart … やめたら、高さが元に戻るか
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = { steps: [] };
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const isRunning = () => keyShift.status.running;
let meter;
async function measure() {
  const { output } = keyShift;
  if (meter?.context !== output.context) { meter = new AnalyserNode(output.context, { fftSize: 16384 }); output.connect(meter); await sleep(450); }
  const wave = new Float32Array(meter.fftSize), zero = [];
  meter.getFloatTimeDomainData(wave);
  for (let i = 1; i < wave.length; i++) if (wave[i - 1] < 0 && wave[i] >= 0) zero.push(i - wave[i] / (wave[i] - wave[i - 1]));
  const gaps = zero.slice(1).map((z, i) => z - zero[i]), mean = gaps.reduce((a, b) => a + b, 0) / gaps.length;
  return { hz: meter.context.sampleRate / mean, wobble: Math.max(...gaps.map(g => Math.abs(g / mean - 1))) };
}

await media.play();
keyShift.effects({ isLinked: true });
await sleep(700);
result.plain = !isRunning();
for (const rate of [1.25, 0.8, 2, 0.5]) {
  for (let tries = 1, isClean = false; tries <= 3 && !isClean; tries++) { // 測っている間に合わせ直した回と、音の時計が止まった回は、測り直す
    media.currentTime = 0.5;
    setSpeed(media, rate);
    await until(() => isRunning() && !media.seeking && media.currentTime > 0.6, 15000);
    await sleep(900);
    const { starts } = keyShift.status, lag = watchClock();
    await sleep(600);
    const step = { rate, tries, lag: lag(), ...await measure(), drift: keyShift.drift, time: media.currentTime };
    isClean = keyShift.status.starts === starts && isSteady(step.lag) && media.currentTime < 5.8;
    if (isClean || tries === 3) result.steps.push(step);
  }
}

setSpeed(media, 1);
media.currentTime = 0.5;
keyShift.slide(0);
await until(() => isRunning() && media.currentTime > 0.8, 15000);
await sleep(400);
const watch = new AnalyserNode(keyShift.output.context, { fftSize: 1024 }), x = new Float32Array(1024);
keyShift.output.connect(watch);
await sleep(100);
const loudness = () => { watch.getFloatTimeDomainData(x); return Math.sqrt(x.reduce((sum, v) => sum + v * v, 0) / x.length); };
async function slide(move, last) {
  const usual = loudness(), before = keyShift.status.starts, from = performance.now(), clock = [];
  let quietest = usual, heardAt = from, longest = 0;
  const listen = async () => {
    await sleep(16);
    longest = Math.max(longest, performance.now() - heardAt);
    heardAt = performance.now();
    quietest = Math.min(quietest, loudness());
    const now = Math.round(performance.now() - from);
    if (now - (clock.at(-1)?.[0] ?? -100) >= 100) clock.push([now, Math.round(media.currentTime * 1000) / 1000]);
  };
  for (let i = 1; i <= 100; i++) {
    if (i % 2 === 0) move(i / 100);
    await listen();
  }
  const released = keyShift.status.starts;
  keyShift.set(last); // 指を離した
  while (performance.now() - from < 2500) await listen(); // 動画の時計は、指を離した少しあとに止まることもある
  // アプリは、指を離してから最後の速さが動画に届き(0.4 秒まで)、さらに 0.6 秒たってから、1 回だけ鳴らし直す。遅い Mac では、
  // ここまでにまだ済んでいないことがある。その前の音は、高さを追いかけている途中なので、最後の音ではない。5 秒待っても済まなければ、そのまま測る
  await until(() => keyShift.status.starts > released, 5000);
  // 遅れた分に動画の時計が気づいて止まり、動き出すと、もう 1 回合わせ直すことがある。それが済んだあとの、最後の音を測る
  const end = {};
  let isSettled = false;
  for (let tries = 1; tries <= 8 && !isSettled; tries++) {
    await until(() => isRunning() && Math.abs(keyShift.drift) < 0.08 && !(media.currentTime > 4.8 && media.currentTime < 6.6), 5000); // 6 秒の所で、見本の高さが変わる。1.5 倍で 0.5 秒測る分と、遅い Mac の分をあける
    const { starts } = keyShift.status, time = media.currentTime;
    await sleep(500);
    Object.assign(end, await measure(), { drift: keyShift.drift, time: media.currentTime, tries });
    if (time > 6) end.hz *= 440 / 660; // 6 秒より先は、660Hz の見本
    isSettled = keyShift.status.starts === starts && media.currentTime > time + 0.3 && Math.abs(keyShift.drift) < 0.08;
  }
  return { usual, quietest, starts: keyShift.status.starts - before, clock, end, longest };
}
// 混んだ Mac で、ページ全体が 0.2 秒より長く固まった回は、アプリの良し悪しが分からないので、8 回まで測り直す。
// 測り始めのすぐ前に固まって、比べるもとの大きさ(usual)が 0 になった回も同じ
async function slideFrom(start, move, last) {
  let measured;
  for (let tries = 1; tries <= 8 && !(measured?.longest < 200 && measured.usual > 0); tries++) {
    askSpeed(1);
    await until(() => media.playbackRate === 1, 3000);
    media.currentTime = 0.5;
    keyShift.slide(start);
    await until(() => isRunning() && !media.seeking && media.currentTime > 0.8, 15000);
    await sleep(400);
    measured = { ...await slide(move, last), tries };
  }
  return measured;
}
result.slide = await slideFrom(0, share => askSpeed(1 + share / 2), 0);

media.currentTime = 0.5;
keyShift.effects({});
keyShift.set(2);
await sleep(1500);
result.apart = { ...await measure(), time: media.currentTime };

result.both = await slideFrom(2, share => { askSpeed(1 + share / 4); keyShift.slide(2 - 5 * share); }, -3);
return JSON.stringify(result);
