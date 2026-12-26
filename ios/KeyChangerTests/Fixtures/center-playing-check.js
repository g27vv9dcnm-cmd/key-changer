// 「声を小さくする」が、再生中の音に効くかを測る。0〜6 秒に音がある見本を再生しているページで動かす。
// 見本の音を、まん中の 1000Hz と、左の 700Hz・右の 1600Hz に差しかえておく。
//   usual … 使わないとき(キーは +3)。quiet … 使うとき。original … キーは原曲のままで使うとき。linked … 速さとキーをいっしょに変えるとき
//   それぞれ、まん中(center)と左右(side)の大きさ(dB)。stops … やめたら、元の音に戻るか
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const place = BaseAudioContext.prototype, original = place.decodeAudioData;
place.decodeAudioData = async function (data) {
  const found = await original.call(this, data), buffer = this.createBuffer(2, found.length, found.sampleRate);
  [700, 1600].forEach((side, c) => {
    const wave = buffer.getChannelData(c), turn = 2 * Math.PI / found.sampleRate;
    for (let i = 0; i < wave.length; i++) wave[i] = 0.1 * Math.sin(1000 * turn * i) + 0.1 * Math.sin(side * turn * i);
  });
  return buffer;
};
let meter;
async function measure(ratio) {
  const { output } = keyShift;
  if (meter?.context !== output.context) { meter = new AnalyserNode(output.context, { fftSize: 8192, smoothingTimeConstant: 0 }); output.connect(meter); await sleep(300); }
  // 少しずつ間をあけて何度か測り、大きいほうを取る(始まったばかりの、まだ音のない所が混ざっても、正しく測れるように)
  const levels = new Float32Array(meter.frequencyBinCount).fill(-200), once = new Float32Array(levels.length);
  for (let i = 0; i < 5; i++) {
    meter.getFloatFrequencyData(once);
    once.forEach((level, k) => { levels[k] = Math.max(levels[k], level); });
    await sleep(60);
  }
  const near = hz => { const k = Math.round(hz * ratio * meter.fftSize / meter.context.sampleRate); return Math.max(...levels.subarray(k - 3, k + 4)); };
  return { center: near(1000), side: Math.min(near(700), near(1600)) };
}

await media.play();
for (const [name, semitones, rate, effects] of [
  ['usual', 3, 1, {}], ['quiet', 3, 1, { center: 0.75 }], ['original', 0, 1, { center: 0.75 }], ['linked', 0, 1.25, { center: 0.75, isLinked: true }],
]) {
  media.currentTime = 0.5;
  media.playbackRate = rate;
  keyShift.effects(effects);
  keyShift.set(semitones);
  await until(() => keyShift.status.running && !media.seeking && media.currentTime > 0.7, 15000);
  await sleep(700);
  result[name] = await measure(effects.isLinked ? rate : 2 ** (semitones / 12));
}
keyShift.effects({});
media.playbackRate = 1;
result.stops = await until(() => !keyShift.status.running, 5000);
place.decodeAudioData = original;
return JSON.stringify(result);
