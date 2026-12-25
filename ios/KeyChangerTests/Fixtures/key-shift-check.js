// YouTube と同じ「細切れで届く動画」を機械で作った音で再現し、キーを変えた結果を測る(引数: tone)。
// 音は 0〜6 秒が 440Hz、6〜12 秒が 660Hz。
const sleep = ms => new Promise(r => setTimeout(r, ms));
// 実験用: どこに時間がかかっているかの記録
const timeline = [], T0 = performance.now(), mark = (...x) => timeline.push([Math.round(performance.now() - T0), ...x]);
{
  const original = BaseAudioContext.prototype.decodeAudioData;
  BaseAudioContext.prototype.decodeAudioData = function (data, ...rest) {
    const from = performance.now(), size = data.byteLength, promise = original.call(this, data, ...rest);
    promise.then(b => mark('decode', Math.round(performance.now() - from), size, +b.duration.toFixed(2)));
    return promise;
  };
  const process = PitchShifter.prototype.process;
  PitchShifter.prototype.process = function (...args) {
    const from = performance.now(), out = process.apply(this, args);
    if (timeline.filter(x => x[1] === 'shift').length < 12) mark('shift', Math.round(performance.now() - from), args[4]);
    return out;
  };
}
const watchStart = async label => {
  const from = performance.now();
  while (performance.now() - from < 8000) {
    const s = keyShift.status;
    if (s.running) { mark('running', label, Math.round(performance.now() - from)); return; }
    await sleep(15);
  }
  mark('not running', label);
};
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
for (const [semitones, at, rate = 1] of [[12, 1], [-5, 2.5], [3, 8, 1], [3, 2, 1.5]]) {
  video.playbackRate = rate;
  if (Math.abs(video.currentTime - at) > 1.5) video.currentTime = at;
  mark('set', semitones, rate, +video.currentTime.toFixed(2));
  keyShift.set(semitones);
  if (!result.steps.length) watchStart(semitones);
  await sleep(600);
  measure();
  await sleep(900);
  result.steps.push({ semitones, rate, time: video.currentTime, ...measure(), drift: keyShift.drift, muted: video.muted, reallyMuted: reallyMuted(), status: keyShift.status });
}
// 処理の遅い端末のように、鳴らし始めの音を作るのに時間がかかっても、音が二重に鳴らないか(元の音の大きさは 0.36 ほど)
{
  const process = PitchShifter.prototype.process, watch = new AnalyserNode(keyShift.output.context, { fftSize: 32768 }), x = new Float32Array(32768);
  keyShift.output.connect(watch);
  let slow = 0;
  PitchShifter.prototype.process = function (...args) { const until = performance.now() + (slow-- > 0 ? 150 : 0); while (performance.now() < until); return process.apply(this, args); };
  video.playbackRate = 1; video.currentTime = 1;
  result.loudestWhenSlow = 0;
  for (const semitones of [12, 5, -3]) { // 動画の 6 秒(音が変わる所)に入らない長さで
    slow = 3;
    keyShift.set(semitones);
    for (let i = 0; i < 10; i++) { await sleep(100); watch.getFloatTimeDomainData(x); result.loudestWhenSlow = x.reduce((m, v) => Math.max(m, Math.abs(v)), result.loudestWhenSlow); }
  }
  PitchShifter.prototype.process = process;
}
// 440Hz から 660Hz へ変わる瞬間が、動画の 6 秒の所に来るか
video.playbackRate = 1; video.currentTime = 4.8; keyShift.set(12);
meter.fftSize = 2048;
while (video.currentTime < 5.5) await sleep(20);
result.changeAt = null;
while (video.currentTime < 6.6) { if (measure().hz > 1100) { result.changeAt = video.currentTime; break; } await sleep(5); }
video.pause(); await sleep(400);
result.peakWhenPaused = measure().peak || 0;
await video.play(); keyShift.set(0); await sleep(600);
result.after = { muted: video.muted, reallyMuted: reallyMuted(), peak: measure().peak || 0 };
result.timeline = timeline.slice(0, 40);
return JSON.stringify(result);
