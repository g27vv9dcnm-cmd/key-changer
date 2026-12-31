// 音の用意に 1 回だけ長くかかったあと、変えた音が鳴るようになるかを測る。再生できる動画か音声が 1 つあるページで動かす。
// キーを変えてから 3.5 秒の間は、音を波に戻す部品が返事をせず、そのあとは、ふつうに返事をする(4 秒より長いと、アプリは 1 つ目をあきらめて
// 次の分も頼むので、別の場面になる)。速さは 1.5 倍。ふつうの速さでも、ページが 4 秒より長く固まると、同じことが起きる。
//   slowest … 部品の返事に、いちばん長くかかった秒数。3 秒より短ければ、まねたい場面になっていない
//   took    … 部品が返事をするようになってから、変えた音が鳴るまで(ミリ秒)。鳴らなければ null
//   status  … 鳴らなかったときに、原因を探すための記録
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = { slowest: 0, took: null };

const decode = BaseAudioContext.prototype.decodeAudioData;
let answersFrom = Infinity; // 部品が返事をするようになる時刻
BaseAudioContext.prototype.decodeAudioData = async function (...args) {
  const from = performance.now(), wave = await decode.apply(this, args);
  while (performance.now() < answersFrom) await sleep(20);
  result.slowest = Math.max(result.slowest, (performance.now() - from) / 1000);
  return wave;
};
media.loop = true; // 見本は 12 秒しかないので、くり返して流し続ける
media.playbackRate = 1.5;
await media.play();
keyShift.set(3);
answersFrom = performance.now() + 3500;
// 曲の終わりでは、波に戻した分が 1 つもなくても、終わりより後ろの無音を鳴らし始めることがある。変えた音が鳴ったとは数えない
const isHeard = () => { const { running, decoded } = keyShift.status; return running && decoded > 0; };
for (const from = performance.now(); result.took === null && performance.now() - from < 20000; await sleep(20)) {
  if (isHeard()) result.took = Math.round(performance.now() - answersFrom);
}
if (result.took === null) result.status = JSON.stringify(keyShift.status);
BaseAudioContext.prototype.decodeAudioData = decode;
return JSON.stringify(result);
