// 忙しい端末では、動画の時計や、音が耳に届くまでの遅れの値が、細かくゆれることがある。
// そのたびに鳴らし直して、音がきざまれないかを測る。再生できる動画か音声が 1 つあるページで動かす。
//   clock … 動画の時計が、読むたびに ±0.1 秒ゆれる
//   delay … 耳に届くまでの遅れの値が、0 秒と 0.15 秒の間を行き来する
//   moved … ゆれではなく、本当に 0.3 秒ずれた
//   late … 速さを変えたあと、動画の時計が 0.25 秒だけ止まって見え、そのまま遅れて進む(iPhone で、速さを続けて変えるとこうなる)。
//          quietest は、その間のいちばん小さい音(ふだんを 1 とする)
// starts は 3 秒の間に鳴らし直した回数、drift は最後の(ゆれを除いた)ずれ。
// 仮想の iPhone では、この間に、本物の音の時計が止まることがある。そのたびに 1 回合わせ直すのは正しい動きで、ゆれのせいで鳴らし直した回数とは
// 分けられない(段階 2 の 3 回目の検査の iOS 18 で、0.07・0.07・0.05 秒の 3 回)。音の時計が遅れた回は数えず、5 回まで測り直す。tries は測った回数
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
const isPlaying = () => until(() => !media.seeking && keyShift.status.running, 10000);
async function watch(change, clean, prepare = () => {}) {
  for (let tries = 1; ; tries++) {
    await prepare();
    if (media.currentTime > 6) { media.currentTime = 1; await isPlaying(); await sleep(1500); } // 曲の終わりを通らないように
    const before = keyShift.status.starts, lag = watchClock();
    change();
    await sleep(2400);
    await steadyDrift(); // 残りの 0.6 秒。音の時計が止まっていたら、アプリが合わせ直すまで待つ
    const starts = keyShift.status.starts - before, late = lag();
    const moved = keyShift.drift; // 時計を本当にずらした場面では、戻す前のずれを見る
    clean();
    if (isSteady(late) || tries === 5) return { starts, moved, drift: keyShift.drift, running: keyShift.status.running, tries, late };
    await sleep(1000);
    await isPlaying();
    await sleep(1000);
  }
}
let reads = 0;
result.clock = await watch(() => readTime(t => t + (reads++ % 4 < 2 ? 0.1 : -0.1)), () => delete media.currentTime);
await sleep(1000);
result.delay = await watch(() => Object.defineProperty(context, 'outputLatency', { get: () => reads++ % 4 < 2 ? 0 : 0.15, configurable: true }), () => delete context.outputLatency);
await sleep(1000);
const real = await watch(() => readTime(t => t + 0.3), () => delete media.currentTime);
result.moved = { ...real, drift: real.moved };

await sleep(1000);
const meter = new AnalyserNode(context, { fftSize: 1024 }), wave = new Float32Array(1024);
keyShift.output.connect(meter);
const loudness = () => { meter.getFloatTimeDomainData(wave); return Math.sqrt(wave.reduce((sum, v) => sum + v * v, 0) / wave.length); };
let usual, quietest, isOver;
result.late = await watch(() => {
  const stopsAt = time.get.call(media);
  quietest = usual = loudness();
  isOver = false;
  (async () => { while (!isOver) { quietest = Math.min(quietest, loudness()); await sleep(10); } })();
  readTime(t => Math.max(stopsAt, t - 0.3));
}, () => { isOver = true; delete media.currentTime; }, async () => {
  setSpeed(media, 1); // 測り直すときも、速さを変えた直後から見る
  await sleep(500);
  setSpeed(media, 1.2);
  if (media.currentTime > 4) media.currentTime = 1;
  await sleep(300);
  await isPlaying();
  await sleep(700);
});
result.late.quietest = quietest / usual;
return JSON.stringify(result);
