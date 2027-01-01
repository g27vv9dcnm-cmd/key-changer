// ページの中の動画を、アプリから操作できるか確かめる(引数: tone。12 秒の音)。
const sleep = ms => new Promise(r => setTimeout(r, ms));
const video = document.querySelector('video');
const result = {};
// まだ中身のない動画に頼むと、中身が見つかった時に 1 回だけ鳴らす。先に「止める」を頼んだら、鳴らさない
let plays = 0;
video.addEventListener('play', () => plays++);
pageControls.play(); await sleep(500);
pageControls.stop(); pageControls.play(); await sleep(500);
result.wish = { early: plays };
video.src = URL.createObjectURL(new Blob([Uint8Array.from(atob(tone), c => c.charCodeAt(0))], { type: 'video/mp4' }));
await new Promise(r => video.addEventListener('loadeddata', r, { once: true }));
await sleep(1000);
result.wish.found = plays; result.wish.isPlaying = !video.paused;
video.pause(); await sleep(1000);
result.wish.later = plays; // ページが止めたあと、こちらがまた鳴らしたりしない
video.removeAttribute('src'); video.load(); await sleep(300);
pageControls.play(); await sleep(300); pageControls.stop();
video.src = URL.createObjectURL(new Blob([Uint8Array.from(atob(tone), c => c.charCodeAt(0))], { type: 'video/mp4' }));
await new Promise(r => video.addEventListener('loadeddata', r, { once: true }));
await sleep(1000);
result.wish.canceled = plays;
let ended = 0;
video.addEventListener('ended', () => ended++);
const go = async time => { video.currentTime = time; await new Promise(r => video.addEventListener('seeked', r, { once: true })); };
// ms の間、位置を記録する。戻った回数と、いちばん後ろの位置を返す。
const watch = async ms => {
  let last = video.currentTime, latest = 0, wraps = 0;
  for (const start = performance.now(); performance.now() - start < ms;) {
    await sleep(10);
    const now = video.currentTime;
    if (now < last - 0.5) wraps++;
    latest = Math.max(latest, now);
    last = now;
  }
  return { latest, wraps, last, ended, paused: video.paused };
};

// 5 秒戻る・進む(曲の外には出ない)
result.skips = [];
for (const [from, seconds] of [[3, 5], [10, 5], [2, -5]]) { await go(from); pageControls.skip(seconds); await sleep(200); result.skips.push(video.currentTime); }
await go(1);
ended = 0;

// 再生と一時停止
pageControls.play(); pageControls.play(); await sleep(500);
result.playing = !video.paused;
pageControls.stop(); pageControls.stop(); await sleep(500);
result.pausedAgain = video.paused;
result.time = Math.abs(pageControls.time - video.currentTime);

// 速さ。ページが変えても、選んだ速さを保つ。100%のときも、必ず 1 倍にする
const speeds = () => [video.playbackRate, video.defaultPlaybackRate, video.preservesPitch];
pageControls.play();
video.playbackRate = 1.25; await sleep(1000);
result.pageSpeed = video.playbackRate;
pageControls.speed(0.7); await sleep(50);
result.speed = speeds();
video.playbackRate = 1; await sleep(500);
result.speedKept = speeds();
// すぐ前に速さを変えていると、次の速さになるまで、少し待たされる。1 秒以内に、頼んだ速さになること
const reach = async rate => { for (const from = performance.now(); video.playbackRate !== rate && performance.now() - from < 1000;) await sleep(20); };
pageControls.speed(1); await reach(1);
result.speedBack = speeds();

// 指で動かしているように、速さを続けて変える。動画の速さを変えた回数(sets)と、離したあとの速さ
{
  const real = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'playbackRate'), from = performance.now();
  let sets = 0;
  Object.defineProperty(video, 'playbackRate', { ...real, get: () => real.get.call(video), set(value) { sets++; real.set.call(video, value); }, configurable: true });
  await sleep(300);
  for (let i = 1; i <= 50; i++) { pageControls.speed(1 + i / 100); await sleep(16); }
  const took = performance.now() - from;
  await reach(1.5);
  result.slide = { sets, took, end: speeds() };
  pageControls.speed(1); await reach(1);
  result.slide.back = speeds();
  delete video.playbackRate;
}

// 区間のくり返し
pageControls.repeat({ from: 2, to: 4 });
await go(5); await sleep(300);
result.part = await watch(6000);
// 区間より前へ動かしたときは、そこから聴ける。遅い Mac では 0.3 秒のつもりが 1 秒を越え、自然に 2 秒の所まで進むことがあるので、
// 位置だけでなく、こちらが動かした 1 回のほかに位置が移っていないかを数える
let moves = 0;
const count = () => moves++;
video.addEventListener('seeking', count);
const left = performance.now();
await go(1); await sleep(300);
result.beforePart = video.currentTime;
result.beforePartMoves = moves;
result.beforePartTook = Math.round(performance.now() - left);
video.removeEventListener('seeking', count);
pageControls.repeat({ from: 10.8, to: 12 }); // 曲の終わりまでの区間
await go(10.8);
result.lastPart = await watch(5000);
result.lastPartTime = video.currentTime;

// 1 曲のくり返し
pageControls.repeat('song');
await go(11);
result.song = await watch(2000);

// 広告の間は、速さもくり返しも効かせず、飛ばしもしない
pageControls.repeat({ from: 2, to: 4 }); pageControls.speed(0.7); await go(2);
const ad = document.createElement('div');
ad.className = 'ad-showing';
document.body.append(ad); await sleep(400);
await go(6); pageControls.skip(5); await sleep(400);
result.ad = { time: video.currentTime, rate: video.playbackRate, loop: video.loop, hidesTime: pageControls.time === null };
ad.remove(); await sleep(500);
result.afterAd = { time: video.currentTime, rate: video.playbackRate };

// くり返しをやめたら、終わりで止まる
pageControls.repeat(null); pageControls.speed(1); await go(11.2);
result.off = await watch(2000);
return JSON.stringify(result);
