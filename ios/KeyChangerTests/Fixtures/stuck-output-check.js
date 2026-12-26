// アプリを離れて戻ると、音の出口(AudioContext)が止まったままになることがある(WebKit bug 263627・276687)。
// その 3 通りの止まり方をまねて、変えた音がまた鳴るまでの時間を測る。再生できる動画か音声が 1 つあるページで動かす。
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

media.loop = true;
await media.play();
keyShift.set(3);
result.first = await until(isHeard, 30000);
await sleep(1000);
for (const [name, stop] of [
  ['frozen', async context => { await context.suspend(); pretend(context, { state: 'running', currentTime: context.currentTime }); context.resume = async () => {}; }],       // 「動いている」と言うのに、時計が進まない
  ['interrupted', async context => { await context.suspend(); pretend(context, { state: 'interrupted' }); context.resume = () => new Promise(() => {}); }],                    // 「中断中」から戻らない
  ['silent', async () => { document.dispatchEvent(new Event('visibilitychange')); }],                                                                                        // 時計も進むのに、音だけが出ない
]) {
  const old = keyShift.output.context;
  await stop(old);
  result[name] = await until(() => isHeard(old), 12000);
  await sleep(500);
}
return JSON.stringify(result);
