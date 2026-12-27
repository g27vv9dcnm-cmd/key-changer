// 「声の感じを変えない」が、再生中の音に効くかを測る。0〜6 秒に音がある見本を再生しているページで動かす。
// 見本の音を、1500Hz のまわりが強い、声のような音に差しかえておき、強い所(山)が動いたかを見る。
//   moved … 使わないとき。kept … 使うとき。fast … 速さも変えたとき。linked … 速さとキーをいっしょに変えるとき(使っても効かない)
//   back … やめたとき。どれも、山の場所(Hz)
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const place = BaseAudioContext.prototype, original = place.decodeAudioData;
place.decodeAudioData = async function (data) {
  const buffer = await original.call(this, data);
  for (let c = 0; c < buffer.numberOfChannels; c++) {
    const wave = buffer.getChannelData(c);
    wave.fill(0);
    for (let k = 1; k <= 20; k++) { // 200Hz の声。倍音は、1500Hz に近いほど強い
      const size = 0.15 * Math.exp(-(((k * 200 - 1500) / 500) ** 2)), turn = 2 * Math.PI * k * 200 / buffer.sampleRate;
      for (let i = 0; i < wave.length; i++) wave[i] += size * Math.sin(turn * i + k * k);
    }
  }
  return buffer;
};
let meter;
async function mountain() { // いちばん強い所。高さごとの強さの、重みつきの平均
  const { output } = keyShift;
  if (meter?.context !== output.context) { meter = new AnalyserNode(output.context, { fftSize: 8192, smoothingTimeConstant: 0 }); output.connect(meter); await sleep(300); }
  const levels = new Float32Array(meter.frequencyBinCount);
  let sum = 0, weight = 0;
  for (let i = 0; i < 4; i++) {
    meter.getFloatFrequencyData(levels);
    levels.forEach((level, k) => { const power = 10 ** (level / 10), hz = k * meter.context.sampleRate / meter.fftSize; if (hz > 100 && hz < 5000) { sum += power * hz; weight += power; } });
    await sleep(60);
  }
  return sum / weight;
}

await media.play();
for (const [name, semitones, rate, effects] of [
  ['moved', -5, 1, {}], ['kept', -5, 1, { keepsVoice: true }], ['fast', 4, 1.25, { keepsVoice: true }],
  ['linked', 0, 1.25, { keepsVoice: true, isLinked: true }], ['back', -5, 1, {}],
]) {
  media.currentTime = 0.5;
  media.playbackRate = rate;
  keyShift.effects(effects);
  keyShift.set(semitones);
  if (!await until(() => keyShift.status.running && !media.seeking && media.currentTime > 0.7, 15000)) result.silent = `${name}: ${JSON.stringify(keyShift.status)}`; // 落ちたときに、原因を探すための記録
  await sleep(900);
  result[name] = await mountain();
}
place.decodeAudioData = original;
return JSON.stringify(result);
