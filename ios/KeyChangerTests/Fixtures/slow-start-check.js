// 音のデータが届くのが遅い(通信が遅い、端末が忙しい)ときに、キーを変えた直後の音が途切れないかを測る。
// 再生できる動画か音声が 1 つあるページで動かす。音を波に戻すのに、長さの 45% の時間がかかる端末をまねる(割合は、ページの pace で変えられる)。
//   quietest … 鳴り始めてから 3 秒間の、いちばん小さい所(0.02 秒ごと)。ふだんの大きさを 1 とする
//   wobble   … その間の、波の間隔の乱れ(途切れたり、つなぎ目がずれたりすると大きくなる)
//   gaps     … その間に、変えた音が鳴っていなかった回数
//   pace     … 1 切れを波に戻すのに本当にかかった時間が、切れの長さの何倍だったか(いちばん遅いとき)。
//              0.45 よりずっと大きければ、テストを動かしている端末のほうが遅く、まねたい場面になっていない
//   chase    … 初めの 1 切れを波に戻し始めてから、変えた音が鳴るまで(ミリ秒)。間に合わない切れを追いかけていると、長くなる
//   ほかは、落ちたときに原因を探すための記録。restarts・late … 鳴らし直した理由と、作るのが遅れた回数。
//   slowness … 1 切れを用意するのにかかった秒数。longest … ページ全体が固まっていた、いちばん長い時間(ミリ秒)。
//   clock … その間に、音の出口の時計が進んだ秒数
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return Math.round(performance.now() - from); return null; };

const decode = BaseAudioContext.prototype.decodeAudioData, pace = Number(new URLSearchParams(location.search).get('pace') ?? 0.45);
let first = null; // キーを変えてから、初めに波に戻し始めた時刻
BaseAudioContext.prototype.decodeAudioData = async function (...args) {
  const from = performance.now();
  first ??= from;
  const wave = await decode.apply(this, args);
  await sleep(wave.duration * pace * 1000 - (performance.now() - from));
  result.pace = Math.max(result.pace ?? 0, (performance.now() - from) / 1000 / wave.duration);
  return wave;
};
media.currentTime = 0;
await media.play();
// 続きが、波に戻している最中に届く場面(soon)。しばらく聴いてからキーを変えると、初めの分を波に戻し終わったら、すぐに鳴らし始められる
if (location.search.includes('soon')) await until(() => media.currentTime > 0.3, 10000);
first = null;
keyShift.set(3);
result.startTook = await until(() => keyShift.status.running, 30000);
result.startedAt = media.currentTime;
if (result.startTook === null) { // なぜ鳴らないかを、あとから調べられるように、動画とアプリの様子を残す
  const { duration, paused, ended, readyState, buffered } = media, { restarts, late, slowness, pieces, decoded, problem, context, lastError } = keyShift.status;
  Object.assign(result, { video: { duration, paused, ended, readyState, arrived: buffered.length && buffered.end(buffered.length - 1) }, status: { restarts, late, slowness, pieces, decoded, problem, context, lastError } });
  return JSON.stringify(result);
}
result.chase = Math.round(performance.now() - first);

// 出口の音を、すき間なく書き留める
const { context } = keyShift.output, wave = [], recorder = context.createScriptProcessor(4096, 1, 1);
recorder.onaudioprocess = event => wave.push(event.inputBuffer.getChannelData(0).slice());
const heard = watchRecorder(recorder);
keyShift.output.connect(recorder).connect(context.destination);
result.gaps = result.longest = 0;
let last = performance.now();
for (const from = last; performance.now() - from < 3000; await sleep(10)) {
  if (!keyShift.status.running) result.gaps++;
  result.longest = Math.max(result.longest, Math.round(performance.now() - last));
  last = performance.now();
}
result.longest = Math.max(result.longest, Math.round(performance.now() - last)); // 最後の眠りの間に固まったときも
{ const { restarts, late, slowness } = keyShift.status; Object.assign(result, { restarts, late, slowness }); }
result.clock = heard();
recorder.disconnect();
BaseAudioContext.prototype.decodeAudioData = decode;

const all = new Float32Array(wave.length * 4096), step = 882, sizes = [], zero = [];
wave.forEach((part, i) => all.set(part, i * 4096));
const sound = all.subarray(all.findIndex(x => Math.abs(x) > 0.2) + 2205); // 鳴り始めの 0.05 秒は、だんだん大きくなる所
for (let i = 0; i + step <= sound.length; i += step) sizes.push(Math.sqrt(sound.subarray(i, i + step).reduce((sum, x) => sum + x * x, 0) / step));
for (let i = 1; i < sound.length; i++) if (sound[i - 1] < 0 && sound[i] >= 0) zero.push(i - sound[i] / (sound[i] - sound[i - 1]));
const spans = zero.slice(1).map((z, i) => z - zero[i]), usual = [...spans].sort((a, b) => a - b)[spans.length >> 1], size = [...sizes].sort((a, b) => a - b)[sizes.length >> 1];
Object.assign(result, { quietest: Math.min(...sizes) / size, wobble: Math.max(...spans.map(s => Math.abs(s / usual - 1))), starts: keyShift.status.starts, seconds: sound.length / context.sampleRate });
return JSON.stringify(result);
