// ページの中の動画を、アプリから操作できるか確かめる(引数: tone。12 秒の音)。
const sleep = ms => new Promise(r => setTimeout(r, ms));
const result = {};
const newTone = () => URL.createObjectURL(new Blob([Uint8Array.from(atob(tone), c => c.charCodeAt(0))], { type: 'video/mp4' }));
// まだ中身のない動画に頼んで、中身が見つかる前に「止める」を頼んだら、鳴らさない
const first = document.querySelector('video');
let plays = 0;
first.addEventListener('play', () => plays++);
pageControls.play(); await sleep(500); pageControls.stop();
first.src = newTone();
await new Promise(r => first.addEventListener('loadeddata', r, { once: true }));
await sleep(1000);
result.wish = { canceled: plays };
// 止めずに待てば、中身が見つかった時に 1 回だけ鳴らす。ここから先は、新しい動画で確かめる
const video = document.createElement('video');
video.playsInline = true;
plays = 0;
video.addEventListener('play', () => plays++);
first.replaceWith(video); await sleep(500);
pageControls.play(); await sleep(500);
pageControls.stop(); pageControls.play(); await sleep(500);
result.wish.early = plays;
video.src = newTone();
await new Promise(r => video.addEventListener('loadeddata', r, { once: true }));
await sleep(1000);
result.wish.found = plays; result.wish.isPlaying = !video.paused;
for (const from = performance.now(); video.currentTime < 0.5 && performance.now() - from < 10000;) await sleep(20); // 鳴り始めてしばらくしてから、止める
video.pause(); await sleep(1000);
result.wish.later = plays; // ページが止めたあと、こちらがまた鳴らしたりしない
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
// アプリは、速さを続けて変えるとき、0.4 秒に 1 回までにする。Mac が固まって、上の 1 倍へ戻すのが遅れると、次の 0.7 倍も待たされるので、
// 速さが 0.5 秒変わらないのを見てから頼む。それなら、すぐに変わるはず
for (let rate = video.playbackRate, at = performance.now(); performance.now() - at < 500;) {
  await sleep(20);
  if (video.playbackRate !== rate) { rate = video.playbackRate; at = performance.now(); }
}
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

// アプリが頼んで鳴り始めたすぐあとに、だれも頼んでいないのに止まったら、もう一度鳴らす(iPhone が、別のページの片付けと重なって止めることがある)。
// ページが自分で止めたときは(page-media.js が keychanger-paused で知らせる)、鳴らさない
result.halted = {};
for (const [name, isByPage] of [['alone', false], ['byPage', true]]) {
  await go(3);
  plays = 0;
  video.addEventListener('playing', () => {
    if (isByPage) video.dispatchEvent(new CustomEvent('keychanger-paused', { bubbles: true, composed: true }));
    video.pause();
  }, { once: true });
  pageControls.play();
  for (const from = performance.now(); (video.paused || video.currentTime < 3.5) && performance.now() - from < (isByPage ? 1500 : 5000);) await sleep(20);
  result.halted[name] = { plays, isPlaying: !video.paused };
  pageControls.stop(); await sleep(300);
}

// 次のページを開こうとすると、iPhone は、いまのページの読み込みを全部やめる。その動画は、頼んでも鳴らず、位置も 0 に戻る。
// そのまねをして、読み直して、いた所の続きから鳴らすかを確かめる。切られたことが分かるのは、次の 3 通り
//   before: 頼む前 / after: 鳴り始めたすぐあと / late: ひとりでに止まったので、もう一度頼んだあと(「再生中」のまま、鳴らない)
result.revived = {};
for (const when of ['before', 'after', 'late']) {
  await go(6); await sleep(500);
  let loads = 0;
  const cut = isPaused => {
    const broken = {
      error: { get: () => ({ code: 4 }) }, currentSrc: { get: () => 'https://media.test/cut.mp4' }, readyState: { get: () => 0 }, paused: { get: () => isPaused },
      currentTime: { get: () => 0, set() {} }, play: { value: () => Promise.reject(new DOMException('', 'NotSupportedError')) },
    };
    for (const name in broken) Object.defineProperty(video, name, { ...broken[name], configurable: true });
    Object.defineProperty(video, 'load', { value() { loads++; for (const name of [...Object.keys(broken), 'load', 'play']) delete video[name]; video.load(); }, configurable: true });
  };
  if (when === 'before') { cut(true); await sleep(500); }
  else video.addEventListener('playing', () => {
    video.pause();
    if (when === 'after') cut(true);
    else Object.defineProperty(video, 'play', { value() { cut(false); return video.play(); }, configurable: true });
  }, { once: true });
  const time = pageControls.time;
  pageControls.play();
  for (const from = performance.now(); (loads === 0 || video.paused || video.currentTime < 6.2) && performance.now() - from < 5000;) await sleep(20);
  result.revived[when] = { loads, time, at: video.currentTime, isPlaying: !video.paused };
  if (loads === 0) video.load(); // 直っていないときも、次の場面を試せるように元へ戻す
  pageControls.stop(); await sleep(500);
}
// 次のページを開けなかったあと、動画には何の印も出ていないのに、鳴らすとすぐ止まることがある(iOS 27)。
// アプリが play(true) で「読み込みを切られた」と伝えたら、印がなくても、必ず読み直して、続きから鳴らす
await go(6); await sleep(500);
{
  let loads = 0;
  Object.defineProperty(video, 'currentSrc', { get: () => 'https://media.test/cut.mp4', configurable: true });
  Object.defineProperty(video, 'load', { value() { loads++; HTMLMediaElement.prototype.load.call(video); }, configurable: true });
  pageControls.play(true);
  for (const from = performance.now(); (loads === 0 || video.paused || video.currentTime < 6.2) && performance.now() - from < 5000;) await sleep(20);
  result.cutForSure = { loads, time: 6, at: video.currentTime, isPlaying: !video.paused };
  delete video.currentSrc; delete video.load;
  pageControls.stop(); await sleep(300);
}
return JSON.stringify(result);
