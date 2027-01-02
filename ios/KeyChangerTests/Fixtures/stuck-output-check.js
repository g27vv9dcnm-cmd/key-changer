// アプリを離れて戻ると、音の出口(AudioContext)が止まったままになることがある(WebKit bug 263627・276687)。
// その 3 通りの止まり方をまねて、変えた音がまた鳴るまでの時間を測る。再生できる動画か音声が 1 つあるページで動かす。
// 忙しい iPhone では、出口を作り直すだけで、ページが 5 秒ほど固まることがある(段階 2 の 3 回目の検査の iOS 27)。最後に、それもまねる
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(20)) if (is()) return Math.round(performance.now() - from); return null; };

// いま、変えた音が本当に出ているか。時計が進み、波があること
let meter = null, clock = -1;
function isHeard(except = null) {
  const output = keyShift.output;
  if (!output || output.context === except) return false;
  if (meter?.context !== output.context) { meter = new AnalyserNode(output.context, { fftSize: 2048 }); output.connect(meter); }
  const wave = new Float32Array(meter.fftSize), isMoving = output.context.currentTime !== clock;
  clock = output.context.currentTime;
  meter.getFloatTimeDomainData(wave);
  return isMoving && Math.max(...wave) > 0.1;
}
const pretend = (context, values) => { for (const [name, value] of Object.entries(values)) Object.defineProperty(context, name, { get: () => value, configurable: true }); };

async function freeze(context) {
  await context.suspend();
  pretend(context, { state: 'running', currentTime: context.currentTime });
  context.resume = async () => {};
}
let cleaned = null; // わざと固めた印を、消し終わる約束
let isHeavy = false; // 次に作る出口は、作り終わるまでに 4.5 秒かかる
const Output = AudioContext;
globalThis.AudioContext = class extends Output {
  constructor(...values) {
    super(...values);
    if (!isHeavy) return;
    isHeavy = false;
    const isOurs = !dataset.trouble;
    for (const from = performance.now(); performance.now() - from < 4500;);
    pretend(this, { state: 'suspended' }); // 作ったばかりの出口は、動き出すまでに、少し間がある
    globalThis.setTimeout(() => { delete this.state; }, 300);
    if (isOurs) cleaned = new Promise(done => globalThis.setTimeout(() => { delete dataset.trouble; done(); }, 1500)); // わざと固めた分は、測り直すわけ(common.js)に数えない
  }
};

media.loop = true;
await media.play();
keyShift.set(3);
result.first = await until(isHeard, 30000);
await sleep(1000);
for (const [name, stop] of [
  ['frozen', freeze],                                                                                                                                                         // 「動いている」と言うのに、時計が進まない
  ['interrupted', async context => { await context.suspend(); pretend(context, { state: 'interrupted' }); context.resume = () => new Promise(() => {}); }],                    // 「中断中」から戻らない
  ['silent', async () => { document.dispatchEvent(new Event('visibilitychange')); }],                                                                                        // 時計も進むのに、音だけが出ない
  ['blocked', async context => { await freeze(context); isHeavy = true; }],                                                                                                  // 作り直す間、ページが固まる
]) {
  // 見本は 12 秒しかない。細切れで届く動画は、終わりまで行くと止まったままになることがある(iOS 18)ので、1 つ試すごとに、頭へ戻しておく
  media.currentTime = 0.3;
  await until(() => !media.seeking && isHeard(), 12000);
  await sleep(500);
  const old = keyShift.output.context;
  await stop(old);
  result[name] = await until(() => isHeard(old), 12000);
  await sleep(500);
}
globalThis.AudioContext = Output;
await cleaned; // 印が残ったまま終わると、毎回、むだに測り直す
return JSON.stringify(result);
