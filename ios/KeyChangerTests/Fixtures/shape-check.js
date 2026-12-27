// 低音を強くする・響きを付ける部品(sound-shaper.js)を、計算だけで測る。音は、ここで作る。
//   levels: 低音の強さ(dB)の一覧。echoes: 響きの強さの一覧
const RATE = 44100, SECONDS = 6, COUNT = RATE * SECONDS;
let seed = 1;
const random = () => (seed = (seed * 1103515245 + 12345) & 0x7fffffff) / 0x3fffffff - 1;
const db = x => 20 * Math.log10(Math.max(x, 1e-9));
const largest = wave => wave.reduce((most, v) => Math.max(most, Math.abs(v)), 0);
const loudness = (wave, from, to) => Math.sqrt(wave.subarray(from * RATE, to * RATE).reduce((sum, v) => sum + v * v, 0) / ((to - from) * RATE));

// 市販の曲のように、低い音・太鼓・和音・高い音を足して、天井(1)のすぐ下まで大きくした音
function loudMusic() {
  const wave = new Float32Array(COUNT);
  let dull = 0;
  for (let i = 0; i < COUNT; i++) {
    const t = i / RATE, beat = t % 0.5, note = [55, 65.4, 49, 73.4][Math.floor(t) % 4], noise = random();
    dull = 0.7 * dull + 0.3 * noise;
    wave[i] = 0.45 * Math.sin(2 * Math.PI * note * t) + 0.12 * Math.sin(4 * Math.PI * note * t)
      + 0.8 * Math.exp(-beat * 18) * Math.sin(2 * Math.PI * (50 * beat + 6 * (1 - Math.exp(-beat * 40))))
      + 0.25 * (noise - dull) * Math.exp(-(t % 0.25) * 25);
    for (const hz of [261.6, 329.6, 392, 523.3, 784, 1046]) wave[i] += 0.09 * Math.sin(2 * Math.PI * hz * t + hz);
  }
  const loud = wave.map(v => Math.tanh(1.6 * v)), most = largest(loud);
  return loud.map(v => v * 0.985 / most);
}
const tone = (hz, size) => new Float32Array(COUNT).map((_, i) => size * Math.sin(2 * Math.PI * hz * i / RATE));

// その高さの音の大きさ。初めと終わりの 1 秒は使わない
function sizeAt(wave, hz) {
  let re = 0, im = 0;
  const count = COUNT - 2 * RATE;
  for (let i = 0; i < count; i++) {
    const v = wave[i + RATE] * (0.5 - 0.5 * Math.cos(2 * Math.PI * i / count)), angle = 2 * Math.PI * hz * i / RATE;
    re += v * Math.cos(angle);
    im += v * Math.sin(angle);
  }
  return Math.hypot(re, im) * 4 / count;
}

async function render(wave, effects, later) {
  const context = new OfflineAudioContext(2, COUNT, RATE), buffer = new AudioBuffer({ length: COUNT, numberOfChannels: 2, sampleRate: RATE });
  buffer.copyToChannel(wave, 0);
  buffer.copyToChannel(wave, 1);
  const source = new AudioBufferSourceNode(context, { buffer }), shaper = soundShaper(context, context.destination);
  source.connect(shaper.entry);
  shaper.set(effects);
  if (later) context.suspend(2).then(() => { shaper.set(later); context.resume(); });
  source.start();
  const out = await context.startRendering();
  return [out.getChannelData(0), out.getChannelData(1)];
}

const music = loudMusic(), result = { bass: [], echo: [] };
const [same] = await render(music, {});
result.off = largest(same.map((v, i) => v - music[i]));

for (const bass of levels) {
  const [wave] = await render(music, { bass }), [hum] = await render(tone(60, 0.7), { bass });
  const low = db(sizeAt(wave, 55) / sizeAt(music, 55)), middle = db(sizeAt(wave, 392) / sizeAt(music, 392));
  const extra = Math.hypot(...[2, 3, 4, 5].map(k => sizeAt(hum, 60 * k)));
  result.bass.push({ level: bass, low, middle, peak: largest(wave.subarray(RATE)), distortion: extra / sizeAt(hum, 60) });
}

// 響き: 0.1 秒だけ鳴らした雑音のあとに残る音の、大きさと消え方
const burst = new Float32Array(COUNT).map((_, i) => i > RATE && i < 1.1 * RATE ? 0.5 * random() : 0);
for (const echo of echoes) {
  const [left, right] = await render(burst, { echo }), [wave] = await render(music, { echo });
  const early = [left, right].map(w => w.subarray(1.15 * RATE, 1.65 * RATE));
  const product = (a, b) => a.reduce((sum, v, i) => sum + v * b[i], 0);
  result.echo.push({
    level: echo, tail: db(loudness(left, 1.15, 1.35) / loudness(left, 1.01, 1.09)),
    fall: db(loudness(left, 1.75, 1.95) / loudness(left, 1.15, 1.35)), end: loudness(left, 4.5, 5.5),
    alike: product(...early) / Math.sqrt(product(early[0], early[0]) * product(early[1], early[1])), peak: largest(wave), change: db(loudness(wave, 2, 5) / loudness(music, 2, 5)),
  });
}

// 鳴っている途中で切り替えても、プツッと鳴らない。隣り合う点の差の、いちばん大きい所で比べる
const jump = wave => { let most = 0; for (let i = 1.5 * RATE; i < 3 * RATE; i++) most = Math.max(most, Math.abs(wave[i] - wave[i - 1])); return most; };
const usual = jump(tone(220, 0.5)), all = { bass: 6, echo: 0.35 };
result.switching = Math.max(...await Promise.all([[{}, all], [all, {}], [{ bass: 3 }, { bass: 9 }]].map(async ([from, to]) => jump((await render(tone(220, 0.5), from, to))[0])))) / usual;
const [back] = await render(music, all, {});
result.back = largest(back.subarray(3 * RATE).map((v, i) => v - music[i + 3 * RATE])); // やめたら、元の音と同じに戻る(響きの残りも消える)
return JSON.stringify(result);
