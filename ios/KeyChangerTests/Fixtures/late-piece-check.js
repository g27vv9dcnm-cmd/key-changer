// 鳴っている途中で、次の切れが届くのが 1 回だけ遅れたときに、音がどうなるかを測る。
// 再生できる動画か音声が 1 つあるページで動かす。1 切れを波に戻すのに長さの 45% の時間がかかる端末をまねて、3 つ目の切れだけを 1.75 秒に延ばす。
//   wasted … 遅れた切れが届いてから、変えた音がまた聞こえるまでの秒数(音が切れなければ 0)
//   took   … 遅れた切れを待っている間にキーを変えて、そのキーで鳴り出すまでの秒数
//   isWaiting … キーを変えたときに、まだ待っている途中だったか(そうでなければ、測ったことにならない)
//   silence … 音が切れていた秒数。ほかは、落ちたときに原因を探すための記録
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return (performance.now() - from) / 1000; return null; };

const decode = BaseAudioContext.prototype.decodeAudioData;
let asks = 0, arrivedAt = null;
BaseAudioContext.prototype.decodeAudioData = async function (...args) {
  const isLate = ++asks === 3, from = performance.now(), wave = await decode.apply(this, args);
  await sleep((isLate ? 1750 : wave.duration * 450) - (performance.now() - from));
  if (isLate) arrivedAt = performance.now();
  return wave;
};
media.currentTime = 0;
await media.play();
keyShift.set(3);
result.started = await until(() => keyShift.status.running, 30000) !== null;
if (!result.started) return JSON.stringify(result);

const { context } = keyShift.output, meter = new AnalyserNode(context, { fftSize: 1024 }), wave = new Float32Array(1024), seen = [];
keyShift.output.connect(meter);
let isOver = false;
const watching = (async () => { for (; !isOver; await sleep(10)) { meter.getFloatTimeDomainData(wave); seen.push({ at: performance.now(), size: Math.sqrt(wave.reduce((sum, v) => sum + v * v, 0) / wave.length) }); } })();
await sleep(250);
result.isWaiting = arrivedAt === null;
if (changesKey) {
  const { starts } = keyShift.status;
  keyShift.set(5);
  result.took = await until(() => keyShift.status.starts > starts, 5000);
}
await until(() => arrivedAt !== null, 10000);
await sleep(2500);
isOver = true;
await watching;
BaseAudioContext.prototype.decodeAudioData = decode;

const usual = [...seen].map(s => s.size).sort((a, b) => b - a)[seen.length >> 3], isQuiet = s => s.size < usual / 2;
const first = seen.findIndex(s => !isQuiet(s)), after = seen.findIndex(s => s.at >= arrivedAt), back = seen.findIndex((s, i) => i >= after && !isQuiet(s));
result.wasted = back < 0 ? null : (seen[back].at - seen[after].at) / 1000;
result.silence = seen.slice(first).reduce((sum, s, i, all) => sum + (i && isQuiet(s) ? s.at - all[i - 1].at : 0), 0) / 1000;
const { restarts, late, slowness } = keyShift.status;
return JSON.stringify({ ...result, usual, restarts, late, slowness });
