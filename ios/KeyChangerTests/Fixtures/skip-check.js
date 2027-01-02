// 5 秒戻る・進むのあと、同じ所を 2 度鳴らさないかを測る。再生できる動画か音声が 1 つあるページで動かす。
//   real   … 本当に何度か移動して、そのたびに何回鳴らし始めたか(1 回でなければ、音が二重に聞こえる)
//   frozen … 移動のあと、再生中なのに動画の時計が 0.5 秒止まったままになる状態をまねて測る
//   landed … 移動が終わった時に、頼んだ所より少し先(0.08 秒)に着いて、そのまま止まっているとき(iPhone で起きる)
//   stall  … 移動していないのに、同じように時計が止まったとき
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = { real: [], clocks: [] };
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return Math.round(performance.now() - from); return null; };
const starts = () => keyShift.status.starts;

media.loop = true;
await media.play();
keyShift.set(3);
result.started = await until(() => keyShift.status.running, 30000);
const meter = new AnalyserNode(keyShift.output.context, { fftSize: 1024 }), wave = new Float32Array(1024);
keyShift.output.connect(meter);
const peak = () => { meter.getFloatTimeDomainData(wave); return Math.max(...wave); };

async function skip(by) {
  const before = starts(), done = new Promise(r => media.addEventListener('seeked', r, { once: true }));
  media.currentTime += by;
  await Promise.race([done, sleep(8000)]);
  return before;
}
await until(() => media.currentTime > 6 && media.currentTime < 7, 15000);
for (const by of [-5, 5, -5, 5, -5]) {
  const before = await skip(by), from = performance.now(), clock = [];
  while (performance.now() - from < 400) { clock.push([Math.round(performance.now() - from), Math.round(media.currentTime * 1000)]); await sleep(20); }
  const silence = await until(() => keyShift.status.running, 8000);
  await sleep(100);
  const drift = await steadyDrift();
  result.real.push({ by, starts: starts() - before, silence, drift });
  result.clocks.push(clock.map(c => c.join(':')).join(' '));
}

// 時計が止まっている間は鳴らさず、動き出してから 1 回だけ鳴らし始めること
const [time, seeking] = ['currentTime', 'seeking'].map(name => Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, name));
for (const name of ['frozen', 'landed', 'stall']) {
  const by = { frozen: -4, landed: -1 }[name], before = by ? await skip(by) : starts(), from = performance.now(), at = media.currentTime, meanwhile = [];
  const passed = () => performance.now() - from, isSeeking = () => name === 'landed' && passed() < 150;
  Object.defineProperty(media, 'currentTime', { ...time, get: () => at + (name === 'landed' && !isSeeking() ? 0.08 : 0) + Math.max(passed() - 500, 0) / 1000, configurable: true });
  Object.defineProperty(media, 'seeking', { ...seeking, get: () => isSeeking() || seeking.get.call(media), configurable: true });
  await sleep(by ? 100 : 300); // 時計が止まったと分かるまでの分は、数えない
  while (performance.now() - from < 500) { meanwhile.push(peak()); await sleep(10); }
  const waited = await until(() => peak() > 0.1, 5000);
  await sleep(700);
  result[name] = { starts: starts() - before, peakWhileFrozen: Math.max(...meanwhile), waited, drift: keyShift.drift };
  delete media.currentTime;
  delete media.seeking;
  await sleep(1000);
}
return JSON.stringify(result);
