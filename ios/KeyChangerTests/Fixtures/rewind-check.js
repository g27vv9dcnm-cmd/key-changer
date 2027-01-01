// 曲の途中から聴き始めて、前へ戻る。始めに波に戻した切れと、あとから届いたその前の切れとのつなぎ目(2 秒の所)で、
// 音が乱れないかを測る。再生できる動画か音声が 1 つあるページで動かす。
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = { tries: 0, wobble: null };
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const seek = async time => { const done = new Promise(r => media.addEventListener('seeked', r, { once: true })); media.currentTime = time; await Promise.race([done, sleep(8000)]); };
const isRunning = () => keyShift.status.running;

const canSeek = () => media.seekable.length > 0 && media.seekable.end(0) > 2.5; // 届いていない所へは移れない
const play = () => Promise.race([media.play(), sleep(20000).then(() => { throw new Error(`再生が始まらない: readyState=${media.readyState} error=${media.error?.message}`); })]);
const isHeadMissing = location.search.includes('late'); // 曲の頭がまだ届いていないページでは、頭からは再生できない
// 初めて前へ戻ったときに、波に戻すのを 2 回だけ遅くする。頭の音が乱れたままの切れを、作り直す前に使っていないかを見る
const isTired = location.search.includes('tired'), decode = BaseAudioContext.prototype.decodeAudioData;
let slowReplies = 0;
if (isTired) BaseAudioContext.prototype.decodeAudioData = async function (...args) {
  if (slowReplies > 0) { slowReplies--; await sleep(700); }
  return decode.apply(this, args);
};
// iPhone は、HLS の再生が始まる前に位置を移すと、そのまま動かなくなることがある(iOS 18・27 のシミュレーター)。先に少し再生してから移す
if (!isHeadMissing) {
  await play();
  await until(() => media.currentTime > 0.1, 10000);
}
await until(canSeek, 10000);
await seek(2.5);
if (isHeadMissing) await play();
if (!await until(() => !media.seeking && media.currentTime > 2.55, 20000)) throw new Error(`位置を移したあと、再生が進まない: readyState=${media.readyState} seeking=${media.seeking} time=${media.currentTime}`);
keyShift.set(3);
result.started = await until(isRunning, 30000);
if (!result.started) return JSON.stringify(result);
await sleep(300);
const { context } = keyShift.output, size = 32768, wave = new Float32Array(size), step = 882; // 0.74 秒分を、0.02 秒ずつ
const meter = new AnalyserNode(context, { fftSize: size });
keyShift.output.connect(meter);

// 測っている間に鳴らし直した回は、つなぎ目とは別の乱れが入るので、もう一度測る
while (result.wobble === null && result.tries < 4) {
  result.tries++;
  if (isTired && result.tries === 1) slowReplies = 2;
  await seek(0.3);
  await until(() => isRunning() && media.currentTime > 1.5, 10000);
  const { starts } = keyShift.status, isInTime = media.currentTime < 1.6;
  await until(() => media.currentTime > 2.35, 3000);
  meter.getFloatTimeDomainData(wave);
  if (!isInTime || !isRunning() || keyShift.status.starts !== starts) continue;
  const sizes = [];
  for (let i = 0; i + step <= size; i += step) sizes.push(Math.sqrt(wave.subarray(i, i + step).reduce((sum, x) => sum + x * x, 0) / step));
  const mean = sizes.reduce((a, b) => a + b) / sizes.length;
  result.wobble = Math.max(...sizes.map(s => Math.abs(s / mean - 1)));
  result.sizes = sizes.map(s => Math.round(s * 1000)).join(' ');
}
return JSON.stringify(result);
