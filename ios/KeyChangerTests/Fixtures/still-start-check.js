// 「再生中」なのに、動画の時計がなかなか動き出さない場面で、キーを変える。
// iPhone では、映像の用意に 4 秒ほどかかることがある。その間は元の音も出ていないので、変えた音が出ないのは当たり前。
//   before … 動き出す前に、変えた音を鳴らし始めていたか
//   took   … 動き出してから、変えた音が鳴るまで(ミリ秒)
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), result = {};
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return Math.round(performance.now() - from); return null; };

await media.play();
const real = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'currentTime'), still = media.currentTime;
Object.defineProperty(media, 'currentTime', { configurable: true, get: () => still, set: time => real.set.call(media, time) });
keyShift.set(3);
await sleep(6000);
result.before = keyShift.status.running;
delete media.currentTime;
result.took = await until(() => keyShift.status.running, 15000);
return JSON.stringify(result);
