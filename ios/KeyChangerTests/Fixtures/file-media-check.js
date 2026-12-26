// 1つのファイルや HLS などで届く音のキーを変えた結果を測る。その届き方を受け持つ場所(PageScript の page か apart)で動かす。
// 音は 0〜6 秒が 440Hz、6〜12 秒が 660Hz。相手は、ページにある最初の動画か音声。
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = { steps: [] };
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const real = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'muted'), clean = document.createElement('iframe');
document.body.append(clean); // ページと同じ場所では muted を差し替えてあるので、まっさらなページから、本当の状態を読む道具を借りる
const isMuted = Object.getOwnPropertyDescriptor(clean.contentWindow.HTMLMediaElement.prototype, 'muted') ?? real;
const reallyMuted = () => isMuted.get.call(media);
// 始まらないときに、いつまでも待たず、分かる形で落ちるようにする
const play = () => Promise.race([media.play(), sleep(20000).then(() => {
  const ready = [...Array(media.buffered.length).keys()].map(i => `${media.buffered.start(i)}〜${media.buffered.end(i)}`);
  throw new Error(`再生が始まらない: readyState=${media.readyState} 届いた所=${ready} error=${media.error?.message}`);
})]);
await play();
result.quietBeforeChange = keyShift.output === null; // キーを変えるまでは、何もしない

let from = performance.now();
keyShift.set(3);
result.started = await until(() => keyShift.status.running, 30000);
result.startTook = Math.round(performance.now() - from);
if (!result.started) return JSON.stringify({ ...result, status: keyShift.status });

const meter = new AnalyserNode(keyShift.output.context, { fftSize: 16384, smoothingTimeConstant: 0 });
keyShift.output.connect(meter);
const measure = () => {
  const x = new Float32Array(meter.fftSize), zero = [];
  let peak = 0;
  meter.getFloatTimeDomainData(x);
  for (let i = 1; i < x.length; i++) { peak = Math.max(peak, Math.abs(x[i])); if (x[i - 1] < 0 && x[i] >= 0) zero.push(i - x[i] / (x[i] - x[i - 1])); }
  const gaps = zero.slice(1).map((z, i) => z - zero[i]), mean = gaps.reduce((a, b) => a + b, 0) / gaps.length;
  // 音が途切れたり、つなぎ目で雑音が出たりすると、波の間隔が乱れる
  return { hz: meter.context.sampleRate / mean, wobble: Math.max(...gaps.map(g => Math.abs(g / mean - 1))), peak };
};
for (const [semitones, at, rate] of [[3, null, 1], [-5, 7, 1.5], [4.4, 1, 0.8]]) {
  media.playbackRate = rate;
  if (at !== null) { media.currentTime = at; await until(() => !media.seeking, 10000); }
  keyShift.set(semitones);
  await until(() => keyShift.status.running, 15000);
  await sleep(1500);
  result.steps.push({ semitones, rate, time: media.currentTime, ...measure(), drift: keyShift.drift, reallyMuted: reallyMuted(), seenMuted: document.body.dataset.muted ?? null });
}

// 440Hz から 660Hz へ変わる瞬間が、6 秒の所に来るか
media.playbackRate = 1; media.currentTime = 4.8;
keyShift.set(12);
meter.fftSize = 2048;
await until(() => media.currentTime >= 5.4 && keyShift.status.running, 15000);
result.changeAt = null;
await until(() => { const now = media.currentTime; if (measure().hz > 1100) { result.changeAt = now; return true; } return now > 6.6; }, 10000);

media.pause();
await sleep(400);
result.peakWhenPaused = measure().peak;
await play();
keyShift.set(0);
await sleep(600);
result.after = { reallyMuted: reallyMuted(), seenMuted: document.body.dataset.muted ?? null, peak: measure().peak };
result.status = keyShift.status;
return JSON.stringify(result);
