// 曲の終わりまで、変えたキーのまま聞こえるかを測る。終わりの直前だけ元の音に戻ったり、音が消えたりしないこと。
//   lateness … 音が耳に届くまでの遅れ(秒)。Bluetooth のイヤホンでは 0.2 秒くらいになる
//   back     … 元の音が聞こえた時間(秒)、silent … どちらの音も出ていなかった時間(秒)
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const clean = document.createElement('iframe'); // ページと同じ場所では muted を差し替えてあるので、まっさらなページから、本当の状態を読む道具を借りる
document.body.append(clean);
const isMuted = Object.getOwnPropertyDescriptor(clean.contentWindow.HTMLMediaElement.prototype, 'muted') ?? Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'muted');

await media.play();
keyShift.set(3);
result.started = await until(() => keyShift.status.running, 30000);
if (!result.started) return JSON.stringify(result);
const { context } = keyShift.output, size = 1024, wave = new Float32Array(size);
const meter = new AnalyserNode(context, { fftSize: size });
keyShift.output.connect(meter);

for (const lateness of [0, 0.25]) {
  Object.defineProperty(context, 'outputLatency', { get: () => lateness, configurable: true });
  media.currentTime = media.duration - 3;
  await until(() => !media.seeking && keyShift.status.running && media.currentTime > media.duration - 2.2, 10000);
  const seen = { back: 0, silent: 0 };
  let last = media.currentTime;
  while (!media.ended && !media.paused && media.currentTime >= last - 0.1) {
    meter.getFloatTimeDomainData(wave);
    const passed = media.currentTime - last, isHeard = Math.max(...wave) > 0.05;
    if (!isMuted.get.call(media)) seen.back += passed;
    else if (!isHeard) seen.silent += passed;
    last = media.currentTime;
    await sleep(10);
  }
  result[lateness ? 'late' : 'usual'] = { ...seen, last, ended: media.ended, duration: media.duration };
  if (media.paused) await media.play();
}
return JSON.stringify(result);
