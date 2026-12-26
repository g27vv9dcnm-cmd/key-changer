// 忙しい端末では、動画の時計や、音が耳に届くまでの遅れの値が、細かくゆれることがある。
// そのたびに鳴らし直して、音がきざまれないかを測る。再生できる動画か音声が 1 つあるページで動かす。
//   clock … 動画の時計が、読むたびに ±0.1 秒ゆれる
//   delay … 耳に届くまでの遅れの値が、0 秒と 0.15 秒の間を行き来する
//   moved … ゆれではなく、本当に 0.3 秒ずれた
// starts は 3 秒の間に鳴らし直した回数、drift は最後の(ゆれを除いた)ずれ。
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };

media.loop = true;
await media.play();
keyShift.set(3);
result.started = await until(() => keyShift.status.running, 30000);
if (!result.started) return JSON.stringify(result);
await sleep(1500);

const time = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'currentTime'), { context } = keyShift.output;
const readTime = change => Object.defineProperty(media, 'currentTime', { ...time, get: () => change(time.get.call(media)), configurable: true });
async function watch(change, clean) {
  if (media.currentTime > 6) { media.currentTime = 1; await until(() => !media.seeking && keyShift.status.running, 10000); await sleep(1500); } // 曲の終わりを通らないように
  const before = keyShift.status.starts;
  change();
  await sleep(3000);
  const starts = keyShift.status.starts - before;
  clean();
  return { starts, drift: keyShift.drift, running: keyShift.status.running };
}
let reads = 0;
result.clock = await watch(() => readTime(t => t + (reads++ % 4 < 2 ? 0.1 : -0.1)), () => delete media.currentTime);
await sleep(1000);
result.delay = await watch(() => Object.defineProperty(context, 'outputLatency', { get: () => reads++ % 4 < 2 ? 0 : 0.15, configurable: true }), () => delete context.outputLatency);
await sleep(1000);
const real = await watch(() => readTime(t => t + 0.3), () => {});
delete media.currentTime;
result.moved = real;
return JSON.stringify(result);
