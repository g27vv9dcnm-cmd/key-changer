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
// 仮想の iPhone では、速さを 1.5 倍から 0.8 倍へ変えても、動画だけが 1.5 倍のまま進むことがあった(iOS 18)。位置が合わないのはそのせいなので、
// わけ(common.js)を書いて測り直す。見るのは、動いている動画が、移動も速さの変更もなしに、1 秒の間、決めた速さの 1.3 倍より速く進んだときだけ
let pace = null;
for (const name of ['seeking', 'seeked', 'pause', 'play', 'ratechange']) media.addEventListener(name, () => { pace = null; });
setInterval(() => {
  const now = performance.now(), { currentTime: time, playbackRate: rate } = media;
  if (media.paused || media.seeking || media.ended || pace?.rate !== rate) { pace = { time, now, rate }; return; }
  if (now - pace.now < 1000) return;
  const seen = (time - pace.time) / ((now - pace.now) / 1000);
  if (seen > rate * 1.3) trouble(`動画が、決めた速さ ${rate} 倍ではなく、${seen.toFixed(2)} 倍で進んだ(位置 ${time.toFixed(2)})`);
  pace = { time, now, rate };
}, 100);
await play();
result.quietBeforeChange = keyShift.output === null; // キーを変えるまでは、何もしない

let from = performance.now();
keyShift.set(3);
result.started = await until(() => keyShift.status.running, 30000);
result.startTook = Math.round(performance.now() - from);
if (!result.started) return JSON.stringify({ ...result, note: `${JSON.stringify(keyShift.status)} readyState=${media.readyState} paused=${media.paused} time=${media.currentTime}` });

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
// 忙しい Mac では、音の出口の時計が、本当の時間より遅れて進むことがある。測る波がたまるのは、出口の時計で待つ
const listen = seconds => { const { context } = meter, from = context.currentTime; return until(() => context.currentTime - from >= seconds, 10000); };
// ページが固まっている間は、動画を止めたことも、元のキーに戻したことも、アプリのプログラムに届かないまま、音の時計だけが進む。
// 固まったすぐあとに測ると、まだ止める番が来ていないだけの音を測ってしまう。固まった回は、動き出してから、もう一度待つ(3 回まで)。
// 返すのは、待つ間にページが固まった長さ(ミリ秒)。落ちたときに原因を探すための記録
const listenAwake = async seconds => {
  for (const { context } = meter, freezes = []; ;) {
    const from = context.currentTime;
    let seen = performance.now(), longest = 0;
    await until(() => { const now = performance.now(); longest = Math.max(longest, now - seen); seen = now; return context.currentTime - from >= seconds; }, 10000);
    freezes.push(Math.round(longest));
    if (longest < 100 || freezes.length === 3) return freezes;
  }
};
for (const [semitones, at, rate] of [[3, null, 1], [-5, 7, 1.5], [4.4, 1, 0.8]]) {
  // 遅い Mac では、測っている 0.4 秒の間に、動画に合わせ直すこと、曲が終わること、音の高さが変わる 6 秒の所を通ることがある。
  // 音の時計が止まることもある(common.js)。そのときの乱れは調べたいものではないので、3 回まで測り直す。毎回そうなるなら、最後に測ったままを返す。
  for (let tries = 1, isClean = false; tries <= 3 && !isClean; tries++) {
    setSpeed(media, rate);
    if (at !== null || tries > 1) { media.currentTime = at ?? 1; await until(() => !media.seeking, 10000); }
    if (media.paused) await play();
    keyShift.set(semitones);
    await until(() => keyShift.status.running, 15000);
    await listen(0.9); // 測る波(0.37 秒)より前に始まった合わせ直しも、0.1 秒ほど遅れて波に入る。その分も含めて見張る
    const { starts } = keyShift.status, lag = watchClock();
    await listen(0.6);
    const step = { semitones, rate, tries, lag: lag(), time: media.currentTime, ...measure(), drift: keyShift.drift, reallyMuted: reallyMuted(), seenMuted: document.body.dataset.muted ?? null };
    isClean = keyShift.status.starts === starts && isSteady(step.lag) && !media.ended && !(step.time > 6 && step.time < 6 + 0.5 * rate);
    if (isClean || tries === 3) result.steps.push(step);
  }
}

// 440Hz から 660Hz へ変わる瞬間が、6 秒の所に来るか
setSpeed(media, 1);
keyShift.set(12);
meter.fftSize = 2048;
result.changeAt = null;
for (let tries = 1; tries <= 3; tries++) { // 鳴り始めが遅くて、もう 6 秒の近くまで進んでいたとき、音の時計やページが止まったときは、やり直す
  media.currentTime = 4.8;
  if (media.paused) await play();
  await until(() => !media.seeking, 10000);
  await until(() => media.currentTime >= 5.4 && keyShift.status.running, 15000);
  if (media.currentTime >= 5.8 && tries < 3) continue;
  Object.assign(result, await findChange(media, () => measure().hz));
  if (isExact(result)) break;
}

media.pause();
result.freezes = [await listenAwake(0.4)];
result.pausedAt = `paused=${media.paused} time=${media.currentTime}`;
result.peakWhenPaused = measure().peak;
await play();
keyShift.set(0);
result.freezes.push(await listenAwake(0.6));
result.after = { reallyMuted: reallyMuted(), seenMuted: document.body.dataset.muted ?? null, peak: measure().peak };
result.status = keyShift.status;
return JSON.stringify(result);
