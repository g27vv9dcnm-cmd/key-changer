// 効果を全部いっしょに使っても、音が割れず、途切れず、映像とずれないかを測る。0〜6 秒に音がある見本を再生しているページで動かす。
// 見本の音を、天井の近くまで大きく作った、低音・まん中の声・左右の伴奏に差しかえておく。
//   peak … いちばん大きい波。quietest・usual … 短い区間ごとの大きさの、いちばん小さい所とふだん。restarts … 鳴らし直した回数
//   hz … 途中で変えたあとの、伴奏の高さ。busy … 音 1 秒を作るのにかかった時間(秒)。stops … 全部やめたら元の音に戻るか
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const place = BaseAudioContext.prototype, original = place.decodeAudioData;
place.decodeAudioData = async function (data) {
  const found = await original.call(this, data), buffer = this.createBuffer(2, found.length, found.sampleRate);
  [700, 1300].forEach((side, c) => {
    const wave = buffer.getChannelData(c), turn = 2 * Math.PI / found.sampleRate;
    for (let i = 0; i < wave.length; i++) wave[i] = 0.4 * Math.sin(80 * turn * i) + 0.25 * Math.sin(1000 * turn * i) + 0.33 * Math.sin(side * turn * i);
  });
  return buffer;
};
const process = PitchShifter.prototype.process;
let spent = 0, made = 0;
PitchShifter.prototype.process = function (...given) {
  const from = performance.now();
  process.apply(this, given);
  spent += performance.now() - from;
  made += given[4];
};

await media.play();
media.playbackRate = 1.25;
keyShift.effects({ keepsVoice: true, center: 0.75, bass: 8, echo: 0.5, turns: [{ from: 3.5, by: 2 }] });
keyShift.set(3);
let fine;
// 初めて鳴らすときに時間がかかって、測る所を過ぎていたら、前へ戻してやり直す。忙しい Mac では、効果と関係なく、映像とのずれを
// 合わせ直すこともあるので、そのときも 3 回まで測り直す。毎回そうなるなら、最後に測ったままを返す。
for (let tries = 1; tries <= 3; tries++) {
  media.currentTime = 0.5;
  if (media.paused) await media.play();
  await until(() => keyShift.status.running && !media.seeking && media.currentTime > 0.7, 15000);
  if (media.currentTime > 2 && tries < 3) continue;
  const { output } = keyShift, quick = new AnalyserNode(output.context, { fftSize: 2048 });
  fine = new AnalyserNode(output.context, { fftSize: 8192, smoothingTimeConstant: 0 });
  output.connect(quick);
  output.connect(fine);
  await sleep(700);
  const { starts } = keyShift.status, wave = new Float32Array(quick.fftSize), sizes = [];
  result.peak = 0;
  while (media.currentTime < 5) {
    quick.getFloatTimeDomainData(wave);
    result.peak = wave.reduce((most, v) => Math.max(most, Math.abs(v)), result.peak);
    sizes.push(Math.sqrt(wave.reduce((sum, v) => sum + v * v, 0) / wave.length));
    await sleep(20);
  }
  result.quietest = Math.min(...sizes);
  result.usual = sizes.sort((a, b) => a - b)[sizes.length >> 1];
  result.restarts = keyShift.status.starts - starts;
  result.drift = await steadyDrift();
  result.tries = tries;
  if (result.restarts === 0) break;
}
const { sampleRate } = fine.context;
const levels = new Float32Array(fine.frequencyBinCount), step = sampleRate / fine.fftSize;
fine.getFloatFrequencyData(levels);
let top = Math.round(800 / step); // 700Hz の伴奏は、+5 半音で 934Hz になる
for (let k = top; k * step < 1100; k++) if (levels[k] > levels[top]) top = k;
result.hz = top * step;
result.busy = spent / 1000 / (made / sampleRate);
keyShift.effects({});
keyShift.set(0);
result.stops = await until(() => !keyShift.status.running, 5000);
PitchShifter.prototype.process = process;
place.decodeAudioData = original;
return JSON.stringify(result);
