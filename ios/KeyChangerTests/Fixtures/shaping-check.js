// 低音や響きだけを使うとき(キーは原曲のまま)も、変えた音に切り替わり、強さを変えても鳴らし直さないかを測る。
// 0〜6 秒が 440Hz の見本を再生しているページで動かす。
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const isRunning = () => keyShift.status.running;

await media.play();
await sleep(700);
result.plain = !isRunning();
keyShift.effects({ bass: 6 });
result.starts = await until(isRunning, 15000);
await sleep(900);
const { context } = keyShift.output, meter = new AnalyserNode(context, { fftSize: 8192 }), wave = new Float32Array(meter.fftSize);
const quick = new AnalyserNode(context, { fftSize: 1024 }), short = new Float32Array(quick.fftSize); // 短い途切れも見つけられるように
keyShift.output.connect(meter);
keyShift.output.connect(quick);
await sleep(400);
const loudness = () => { quick.getFloatTimeDomainData(short); return Math.sqrt(short.reduce((sum, v) => sum + v * v, 0) / short.length); };
const pitch = () => {
  const zero = [];
  meter.getFloatTimeDomainData(wave);
  for (let i = 1; i < wave.length; i++) if (wave[i - 1] < 0 && wave[i] >= 0) zero.push(i - wave[i] / (wave[i] - wave[i - 1]));
  return context.sampleRate * (zero.length - 1) / (zero.at(-1) - zero[0]);
};
result.usual = loudness();
result.hz = pitch();
result.drift = keyShift.drift;

// 忙しい Mac では、効果と関係なく、映像とのずれを合わせ直すことがある。そのときは、3 回まで測り直す
for (let tries = 1; tries <= 3 && result.restarts !== 0; tries++) {
  if (tries > 1) {
    keyShift.effects({ bass: 6 });
    media.currentTime = 1;
    await until(() => isRunning() && !media.seeking && media.currentTime > 1.6, 15000);
  }
  const { starts } = keyShift.status;
  result.quietest = result.usual;
  for (const effects of [{ bass: 3 }, { bass: 3, echo: 0.2 }, { echo: 0.2 }, { bass: 8 }]) {
    keyShift.effects(effects);
    for (let i = 0; i < 12; i++) { await sleep(25); result.quietest = Math.min(result.quietest, loudness()); }
  }
  result.restarts = keyShift.status.starts - starts;
}

keyShift.set(3); // 途中でキーも変える
await sleep(1300);
result.changedHz = media.currentTime < 5.8 ? pitch() : null;
keyShift.set(0);
keyShift.effects({});
result.stops = await until(() => !isRunning(), 5000);
return JSON.stringify(result);
