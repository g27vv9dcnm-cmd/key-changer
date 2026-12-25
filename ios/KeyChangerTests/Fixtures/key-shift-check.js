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
  keyShift.set(semitones);
  await sleep(600);
  measure();
  await sleep(900);
  result.steps.push({ semitones, rate, time: video.currentTime, ...measure(), drift: keyShift.drift, muted: video.muted, reallyMuted: reallyMuted(), status: keyShift.status });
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
// 音を波に戻せないとき、渡し方のどこがいけないのかを見分ける
{
  const all = Uint8Array.from(atob(tone), c => c.charCodeAt(0)), at = [], c = new AudioContext();
  for (let i = 4; i < all.length; i++) if (String.fromCharCode(...all.subarray(i, i + 4)) === 'moof') at.push(i - 4);
  const ftyp = all.subarray(0, 28), moov = all.subarray(28, at[0]);
  result.decoding = {};
  for (const [name, parts] of [
    ['moov+1', [moov, all.subarray(at[1], at[2])]],
    ['ftyp+moov+1', [ftyp, moov, all.subarray(at[1], at[2])]],
    ['ftyp+moov+2', [ftyp, moov, all.subarray(at[1], at[3])]],
  ]) result.decoding[name] = await new Blob(parts).arrayBuffer().then(b => c.decodeAudioData(b)).then(b => b.duration, String);
  c.close();
}
return JSON.stringify(result);
