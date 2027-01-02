// 音を波に戻す部品が、返事をしなくなったときのふるまいを測る。再生できる動画か音声が 1 つあるページで動かす。
//   hidden   … 変えた音が鳴っている間、元の音を消しているか
//   restored … 返事が来なくなってから、元の音が戻るまで(ミリ秒)
//   original … 返事が来ない間に原曲キーに戻して、元の音が戻るまで
//   again    … 部品が直ってから、変えた音がまた鳴るまで
//   lost     … 1 回だけ返事が来なかったとき、変えた音がまた鳴るまで
// どれも、戻らなければ null。
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(20)) if (is()) return Math.round(performance.now() - from); return null; };
const clean = document.createElement('iframe');
document.body.append(clean); // ページと同じ場所では muted を差し替えてあるので、まっさらなページから、本当の状態を読む道具を借りる
const isMuted = Object.getOwnPropertyDescriptor(clean.contentWindow.HTMLMediaElement.prototype, 'muted');
const isQuiet = () => isMuted.get.call(media), isRunning = () => keyShift.status.running;

media.loop = true;
await media.play();
keyShift.set(3);
result.started = await until(isRunning, 30000) !== null;
await until(isQuiet, 2000);
result.hidden = isQuiet();

const decode = BaseAudioContext.prototype.decodeAudioData;
const breakDecoder = () => { BaseAudioContext.prototype.decodeAudioData = () => new Promise(() => {}); };
const repairDecoder = () => { BaseAudioContext.prototype.decodeAudioData = decode; };

breakDecoder();
const brokeAt = performance.now();
media.currentTime = 10; // まだ波に戻していない所
await sleep(2000);
// 待っている間に、また位置が変わっても(曲の終わりから頭へ戻ったときなど)、聞こえない時間を数え直さない。移すのに 0.3 秒かかる場面を、必ず作る
const { get } = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'seeking'), arrivesAt = performance.now() + 300;
Object.defineProperty(media, 'seeking', { configurable: true, get: () => performance.now() < arrivesAt || get.call(media) });
media.currentTime = 7;
// 動画の移動が終わらない間は、アプリは「音が出ない時間」に数えない。仮想の iPhone が移動に 3 秒より長くかかったら、調べたいものではないので、測り直す
const movedAt = performance.now();
until(() => !get.call(media), 12000).then(ms => { if (!(ms < 3000)) trouble(`動画の移動に ${((performance.now() - movedAt) / 1000).toFixed(1)} 秒かかった`); });
result.restored = await until(() => !isQuiet(), 12000);
if (result.restored !== null) result.restored = Math.round(performance.now() - brokeAt);
repairDecoder();
result.again = await until(() => isRunning() && isQuiet(), 20000);

let isLost = true;
BaseAudioContext.prototype.decodeAudioData = function (...args) {
  if (isLost) return decode.apply(this, args);
  isLost = true;
  return new Promise(() => {});
};
// 通り過ぎた所の波は捨ててあるので、頭へ戻ると、また波に戻すことになる(曲の終わりを通らないように、まん中から戻る)
await until(() => media.currentTime > 4 && media.currentTime < 7, 15000);
isLost = false;
media.currentTime = 1;
await sleep(100);
result.lost = await until(() => isRunning() && isQuiet(), 20000);

await until(() => media.currentTime > 4 && media.currentTime < 7, 15000);
breakDecoder();
media.currentTime = 1;
await sleep(500);
keyShift.set(0);
result.original = await until(() => !isQuiet(), 5000);
repairDecoder();
return JSON.stringify(result);
