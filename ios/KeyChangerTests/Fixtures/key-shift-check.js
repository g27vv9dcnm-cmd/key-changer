// YouTube と同じ「細切れで届く動画」を機械で作った音で再現し、キーを変えた結果を測る(引数: tone)。
// 音は 0〜6 秒が 440Hz、6〜12 秒が 660Hz。
const sleep = ms => new Promise(r => setTimeout(r, ms));
const bytes = Uint8Array.from(atob(tone), c => c.charCodeAt(0));
const video = document.querySelector('video');
const Source = globalThis.ManagedMediaSource ?? MediaSource, source = new Source();
video.disableRemotePlayback = true;
video.src = URL.createObjectURL(source);
await new Promise(r => source.addEventListener('sourceopen', r, { once: true }));
URL.revokeObjectURL(video.src);
const buffer = source.addSourceBuffer('audio/mp4; codecs="mp4a.40.2"');
// ページは中身の区切りと関係なくデータを渡してくるので、半端な長さで渡す
for (let at = 0; at < bytes.length; at += 7001) {
  buffer.appendBuffer(bytes.subarray(at, at + 7001));
  await new Promise(r => buffer.addEventListener('updateend', r, { once: true }));
}
// 起動したばかりのシミュレーターは、音を波に戻すのに実時間の半分以上かかるほど遅いことがある。落ち着くまで待ってから測る
for (const from = performance.now(); performance.now() - from < 90000;) {
  const start = performance.now();
  await new OfflineAudioContext(2, 1, 44100).decodeAudioData(bytes.slice().buffer);
  if (performance.now() - start < 300) break;
  await sleep(1000);
}
// 再生する前からキーが決まっていることもある(マイキー帳から開いたとき)。そのときに、失敗と知らせないか
keyShift.set(5);
await sleep(300);
keyShift.set(0);
await video.play();
const reallyMuted = () => { const f = document.createElement('iframe'); document.body.append(f);
  const get = Object.getOwnPropertyDescriptor(f.contentWindow.HTMLMediaElement.prototype, 'muted').get; f.remove(); return get.call(video); };
const result = { before: { muted: video.muted, reallyMuted: reallyMuted() }, steps: [] };
let meter;
const measure = () => {
  meter ??= (() => { const m = new AnalyserNode(keyShift.output.context, { fftSize: 16384, smoothingTimeConstant: 0 }); keyShift.output.connect(m); return m; })();
  const x = new Float32Array(meter.fftSize); meter.getFloatTimeDomainData(x);
  const rate = meter.context.sampleRate, zero = [];
  let peak = 0;
  for (let i = 1; i < x.length; i++) { peak = Math.max(peak, Math.abs(x[i])); if (x[i - 1] < 0 && x[i] >= 0) zero.push(i - x[i] / (x[i] - x[i - 1])); }
  const gaps = zero.slice(1).map((z, i) => z - zero[i]), mean = gaps.reduce((a, b) => a + b, 0) / gaps.length;
  // 音が途切れたり、つなぎ目で雑音が出たりすると、波の間隔が乱れる
  return { hz: rate / mean, wobble: Math.max(...gaps.map(g => Math.abs(g / mean - 1))), peak };
};
// 遅い端末では、測るまでに元の音が 6 秒の所で変わることがある。変わり目を避けて、測った位置と一緒に残す。
const measureAwayFromChange = async () => {
  while (video.currentTime > 5.8 && video.currentTime < 6.5) await sleep(20);
  return { time: video.currentTime, ...measure() };
};
// 初めて音を波に戻すときは、部品の起動に時間がかかる(iOS 27 のシミュレーターで 0.1〜1.8 秒)。
// 再生が始まったら、キーを変える前に済ませておくか。
for (const from = performance.now(); !keyShift.status.warm && performance.now() - from < 8000;) await sleep(50);
result.warm = keyShift.status.warm;
result.quietBeforeChange = keyShift.output === null; // まだ音の出口は作らない
// 最初にキーを変えたとき、すぐ要る所だけを波に戻して鳴らし始めるか。
// 何秒も先の分まで待つと、波に戻すのが遅い端末では、キーを変えても音がなかなか変わらない。
{
  const decode = BaseAudioContext.prototype.decodeAudioData, from = performance.now();
  let decoded = 0;
  BaseAudioContext.prototype.decodeAudioData = function (...args) { return decode.apply(this, args).finally(() => decoded++); };
  keyShift.set(12);
  while (!keyShift.status.running && performance.now() - from < 15000) await sleep(5);
  result.decodedAtStart = decoded;
  result.startTook = Math.round(performance.now() - from);
  BaseAudioContext.prototype.decodeAudioData = decode;
}
for (const [semitones, at, rate = 1] of [[12, 1], [-5, 2.5], [3, 8, 1], [3, 2, 1.5],
  [-5, 1, 0.7], [4.4, 2, 0.85], [-2, 1, 1.37], [12, 1, 0.5], [-12, 7, 2]]) {
  for (let tries = 1; tries <= 3; tries++) { // 音の時計が止まったら測り直す(common.js)
    setSpeed(video, rate);
    if (tries > 1 || Math.abs(video.currentTime - at) > 1.5) video.currentTime = at;
    keyShift.set(semitones);
    await sleep(600);
    measure();
    const lag = watchClock();
    await sleep(900);
    const step = { semitones, rate, tries, lag: lag(), time: video.currentTime, ...measure(), drift: keyShift.drift, muted: video.muted, reallyMuted: reallyMuted(), status: keyShift.status };
    if (!isSteady(step.lag) && tries < 3) continue;
    result.steps.push(step);
    break;
  }
}
// スライダーを動かしている間、音が途切れずに高さだけが変わるか
{
  const watch = new AnalyserNode(keyShift.output.context, { fftSize: 1024 }), x = new Float32Array(1024);
  keyShift.output.connect(watch);
  const loudness = () => { watch.getFloatTimeDomainData(x); return Math.sqrt(x.reduce((sum, v) => sum + v * v, 0) / x.length); };
  setSpeed(video, 1); video.currentTime = 0.5; keyShift.set(0); await sleep(300);
  keyShift.slide?.(0); // 指が触れた(まだ原曲キーのまま)
  const from = performance.now();
  while (!keyShift.status.running && performance.now() - from < 5000) await sleep(5);
  await sleep(300);
  const usual = loudness(), slide = result.slide = { usual, quietest: usual, readyAfterTouch: keyShift.status.running };
  const watching = async (ms, f = () => {}) => {
    for (const start = performance.now(); performance.now() - start < ms;) {
      f((performance.now() - start) / ms);
      await sleep(16);
      slide.quietest = Math.min(slide.quietest, loudness());
    }
  };
  await watching(1000, t => keyShift.slide?.(7 * t));
  await watching(1000, t => keyShift.slide?.(7 - 12 * t));
  keyShift.slide?.(-5);
  await watching(700);
  slide.held = await measureAwayFromChange();
  keyShift.set(-4.6); // 指を離した(半音の間で止める)
  for (let tries = 1; tries <= 3; tries++) {
    const lag = watchClock();
    await watching(900);
    slide.released = await measureAwayFromChange();
    slide.drift = keyShift.drift;
    slide.lag = lag();
    if (isSteady(slide.lag)) break;
  }
  // 広告の間は、元の音のままにする
  const ad = document.createElement('div');
  ad.className = 'ad-showing';
  document.body.append(ad); await sleep(500);
  result.ad = { runningDuring: keyShift.status.running, mutedDuring: reallyMuted() };
  ad.remove(); await sleep(1000);
  result.ad.runningAfter = keyShift.status.running;
}
// 処理の遅い端末のように、鳴らし始めの音を作るのに時間がかかっても、音が二重に鳴らないか(元の音の大きさは 0.36 ほど)
{
  const process = PitchShifter.prototype.process, watch = new AnalyserNode(keyShift.output.context, { fftSize: 32768 }), x = new Float32Array(32768);
  keyShift.output.connect(watch);
  let slow = 0;
  PitchShifter.prototype.process = function (...args) { const until = performance.now() + (slow-- > 0 ? 150 : 0); while (performance.now() < until); return process.apply(this, args); };
  setSpeed(video, 1); video.currentTime = 1;
  result.loudestWhenSlow = 0;
  // 動画の 6 秒(見本の音が変わる所)を通ると、そこで音が一瞬大きくなる。遅い Mac では 3 つ目で届くことがあるので、
  // 先へ進みすぎていたら 1 秒の所へ戻して鳴り始めるのを待ち、6 秒に近づいたら測らない
  for (const semitones of [12, 5, -3]) {
    if (video.currentTime > 3.5 && !video.seeking) {
      video.currentTime = 1;
      for (const from = performance.now(); (video.seeking || !keyShift.status.running || video.currentTime > 3.5) && performance.now() - from < 10000;) await sleep(20);
      await sleep(200);
    }
    slow = 3;
    keyShift.set(semitones);
    for (let i = 0; i < 10; i++) { await sleep(100); if (video.currentTime > 5.7) break; watch.getFloatTimeDomainData(x); result.loudestWhenSlow = x.reduce((m, v) => Math.max(m, Math.abs(v)), result.loudestWhenSlow); }
  }
  PitchShifter.prototype.process = process;
}
// 440Hz から 660Hz へ変わる瞬間が、動画の 6 秒の所に来るか
// (位置を移した瞬間に、前の位置の音が止まるかも、ここで見る)
const stopped = new Promise(r => video.addEventListener('seeking', () => r(!keyShift.status.running), { once: true }));
result.runningBeforeSeek = keyShift.status.running;
setSpeed(video, 1); video.currentTime = 4.8;
result.stopsWhenSeeking = await stopped;
keyShift.set(12);
meter.fftSize = 2048;
for (let tries = 1; tries <= 3; tries++) {
  if (tries > 1) video.currentTime = 4.8;
  while (video.currentTime < 5.5) await sleep(20);
  Object.assign(result, await findChange(video, () => measure().hz));
  if (isExact(result)) break;
}
result.tellsPause = false;
document.addEventListener('keychanger-paused', () => { result.tellsPause = true; }, { once: true });
video.pause();
result.runningWhenPaused = await new Promise(r => setTimeout(() => r(keyShift.status.running), 50));
for (const from = performance.now(); performance.now() - from < 1500;) { await sleep(100); result.peakWhenPaused = measure().peak || 0; if (result.peakWhenPaused < 0.001) break; }
await video.play(); keyShift.set(0); await sleep(600);
result.after = { muted: video.muted, reallyMuted: reallyMuted(), peak: measure().peak || 0 };
return JSON.stringify(result);
