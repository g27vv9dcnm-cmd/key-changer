// 落ちたわけを探すための記録(play-log.js)に、曲の名前やページの場所が入らないかを確かめる。
// 前に play-log.js をつなぎ、再生できる動画か音声が 1 つあるページで動かす。
// 名前の付いた曲を再生し、キーを変え、移動し、止める(その間の、アプリの記録は、TestPage の log で読む)。
//   kept  … 250 件書いたあとに残っている件数。oldest … そのうち、いちばん古いもの
//   odd   … 曲の名前やページの場所を、まちがって書こうとしたときに残るもの
const sleep = ms => new Promise(r => setTimeout(r, ms));
const media = document.querySelector('video, audio'), name = 'ひみつの曲';
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(20)) if (is()) return true; return false; };
document.title = media.title = name;
await media.play();
keyShift.set(3);
const isActive = await until(() => keyShift.status.running, 20000);
await sleep(500);
keyShift.set(-2);
await sleep(500);
media.currentTime = 1;
await until(() => !media.seeking && keyShift.status.running, 10000);
media.pause();
await sleep(300);

const log = playLog();
for (let i = 0; i < 250; i++) log.add('届いた', { 切れ: i, 秒: 0.5 });
const kept = log.last(1000);
log.add(name, { 秒: name, 位置: location.href, [location.href]: 1 });
return JSON.stringify({ isActive, kept: kept.length, oldest: kept[0], odd: log.last(1)[0] });
