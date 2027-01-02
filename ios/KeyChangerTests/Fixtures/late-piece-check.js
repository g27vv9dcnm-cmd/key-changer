// 鳴っている途中で、次の切れが届くのが 1 回だけ遅れたときに、音がどうなるかを測る。再生できる動画か音声が 1 つあるページで動かす。
// 曲は約 2 秒ずつの切れに分かれる。2 つ目の切れだけを、曲がそこ(2.05 秒)へ来るまで止めておき、3 つ目からは、波に戻すのに長さの 45% の時間をかける。
//   wasted … 遅れた切れが届いてから、変えた音がまた聞こえるまでの秒数(音が切れなければ 0)
//   took   … 遅れた切れを待っている間にキーを変えて、そのキーで鳴り出すまでの秒数
//   original … 続きを待っている間に、消してあるはずの元の音(変える前のキー)が聞こえていた秒数
//   isBusy(渡す値) … true なら、音がなくなるころ(1.5〜1.9 秒)だけ、アプリの 1 回の仕事に 0.09 秒かかるようにする。
//     「まだ鳴っているから待たない」と決めたあと、同じ回のうちに音がなくなる、という短いすき間に、いつも当たる
//   isWaiting … 遅れた切れが届く前に、鳴り始めていたか(そうでなければ、まねたい場面になっていないので、測り直す)
//   silence … 音が切れていた秒数。ほかは、落ちたときに原因を探すための記録(replies は、始める前に、波に戻す部品の返事にかかったミリ秒)
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return (performance.now() - from) / 1000; return null; };

const decode = BaseAudioContext.prototype.decodeAudioData;
let asks = 0, arrivedAt = null;
result.replies = await untilDecoderIsQuick(30000); // 始めの切れで返事が遅いと、まねたい場面にならない
await media.play();
// 初めて再生したときは、波に戻す部品の下準備に 1 回使う。それを数えないように、済むのを待ってから、頭に戻って始める
await until(() => keyShift.status.warm, 2000);
// 音の出口を初めて作るときは、仮想の iPhone では 1 秒より長くかかることがある(段階 2 の 8 回目の検査の iOS 27 では、6 回続けて 1.3 秒ほど)。
// その間に曲が進むと、まねたい場面にならない。先に、離れた所(8 秒)で 1 回キーを変えて、出口を作っておく。初めの切れは、まだ波に戻していないまま
media.currentTime = 8;
await until(() => !media.seeking, 5000);
keyShift.set(3);
await until(() => keyShift.status.running, 10000);
keyShift.set(0);
await until(() => !keyShift.status.running, 2000);
media.currentTime = 0;
await until(() => !media.seeking, 5000);
BaseAudioContext.prototype.decodeAudioData = async function (...args) {
  const place = ++asks, from = performance.now(), wave = await decode.apply(this, args);
  if (place === 2) {
    await until(() => media.currentTime >= 2.05, 5000);
    arrivedAt = performance.now();
  } else if (place > 2) await sleep(wave.duration * 450 - (performance.now() - from));
  return wave;
};
keyShift.set(3);
result.started = await until(() => keyShift.status.running, 30000) !== null;
result.isWaiting = arrivedAt === null && media.currentTime < 1.3;
result.startedAt = `${media.currentTime} 秒、続きは ${arrivedAt === null ? 'まだ' : '届いた'}、用意にかかった秒数 ${keyShift.status.slowness}`;
if (!result.started || !result.isWaiting) {
  BaseAudioContext.prototype.decodeAudioData = decode;
  return JSON.stringify(result);
}

const real = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'muted'), clean = document.createElement('iframe');
document.body.append(clean); // 本当に消してあるかは、まっさらなページから借りた道具で読む(file-media-check と同じ)
const isMuted = Object.getOwnPropertyDescriptor(clean.contentWindow.HTMLMediaElement.prototype, 'muted') ?? real;
const { context } = keyShift.output, meter = new AnalyserNode(context, { fftSize: 1024 }), wave = new Float32Array(1024), seen = [];
keyShift.output.connect(meter);
let isOver = false;
const watching = (async () => { for (; !isOver; await sleep(10)) { meter.getFloatTimeDomainData(wave); seen.push({ at: performance.now(), size: Math.sqrt(wave.reduce((sum, v) => sum + v * v, 0) / wave.length), isOriginal: !isMuted.get.call(media) }); } })();
const paused = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'paused');
if (isBusy) Object.defineProperty(media, 'paused', { configurable: true, get() {
  if (media.currentTime > 1.5 && media.currentTime < 1.9) for (const from = performance.now(); performance.now() - from < 90;);
  return paused.get.call(media);
} });
if (changesKey) {
  await until(() => media.currentTime >= 1.3, 5000);
  const { starts } = keyShift.status;
  keyShift.set(5);
  result.took = await until(() => keyShift.status.starts > starts, 5000);
}
await until(() => arrivedAt !== null, 10000);
await sleep(2500);
isOver = true;
await watching;
delete media.paused;
BaseAudioContext.prototype.decodeAudioData = decode;

const usual = [...seen].map(s => s.size).sort((a, b) => b - a)[seen.length >> 3], isQuiet = s => s.size < usual / 2;
const first = seen.findIndex(s => !isQuiet(s)), after = seen.findIndex(s => s.at >= arrivedAt), back = seen.findIndex((s, i) => i >= after && !isQuiet(s));
result.wasted = back < 0 ? null : (seen[back].at - seen[after].at) / 1000;
result.silence = seen.slice(first).reduce((sum, s, i, all) => sum + (i && isQuiet(s) ? s.at - all[i - 1].at : 0), 0) / 1000;
const hidden = seen.findIndex(s => !s.isOriginal); // 鳴り始めに、元の音を消すまでの短い間は数えない
result.original = hidden < 0 ? null : seen.slice(hidden).reduce((sum, s, i, all) => sum + (i && s.isOriginal ? s.at - all[i - 1].at : 0), 0) / 1000;
const { restarts, late, slowness } = keyShift.status;
return JSON.stringify({ ...result, usual, restarts, late, slowness });
