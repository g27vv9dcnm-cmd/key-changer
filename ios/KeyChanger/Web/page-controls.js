// ページの中の動画や音声の再生・5 秒の移動・速さ・くり返しを、アプリから操作する。音の高さ(key-engine.js)とは別に動く。
// 相手は、ページ側(page-media.js)が決めたもの(file-media.js の chosen)。
//   pageControls.play(isCut)   … 再生。動画にまだ中身がなければ、見つかった時に 1 回だけ鳴らす。isCut が true なら、読み直してから、続きを鳴らす
//   pageControls.stop()        … 一時停止。まだ鳴らしていない頼みも、取り消す
//   pageControls.skip(秒)      … いまの位置から動かす
//   pageControls.speed(倍)     … ページ側で選んだ速さより、こちらを優先する。1 のときも、必ず 1 倍にする
//   pageControls.repeat(null か 'song' か { from, to })
//   pageControls.time          … いまの位置(秒)。広告の間は null
//   pageControls.isRunning     … 鳴っているものが、ページに 1 つでもあるか
// アプリへは { isPlaying: 再生中か, song: 音の出る再生が始まった曲の番号。まだなら 0, hasMedia: 鳴らせるものがあるか } を知らせる。
// 広告の間は、速さもくり返しも効かせず、飛ばしもしない。
(() => {
  'use strict';

  let rate = 1, repeat = null, video = null, timer = null, every = 0;
  let isLoopOurs = false;                     // いまのくり返しは、こちらで入れたものか
  let last = 0;                               // ひとつ前に見た位置
  let told = null;
  let playedAt = -Infinity;                   // 最後に、再生中なのを見た時刻

  const isAd = () => document.querySelector('.ad-showing') !== null;

  function find() {
    const next = chosen?.media ?? null;
    if (next !== video) { video = next; isLoopOurs = false; last = 0; }
    return video;
  }

  const endOf = v => Number.isFinite(v.duration) ? v.duration : v.seekable.length ? v.seekable.end(v.seekable.length - 1) : v.currentTime;

  let song = 0;
  function tell(isPlaying) {
    if (isPlaying) playedAt = performance.now();
    if (isPlaying && chosen.isLoud) song = chosen.song; // 音の出ない自動再生(広告など)は、曲として数えない
    const hasMedia = hasSource(video), text = `${isPlaying} ${song} ${hasMedia}`;
    if (told === text) return;
    told = text;
    webkit.messageHandlers.pageControls.postMessage({ isPlaying, song, hasMedia });
  }

  // 動画の速さを変える。
  // iPhone では、変えるたびに再生がほんの少し遅れる。指で動かしている間のように続けて変えると、遅れがたまって、
  // 動画の時計が止まって見え、変えた音も途切れる。そこで、続けて変えるのは 0.4 秒に 1 回までにし、最後の速さには必ずする
  const SPACING = 400;
  let rateSetAt = -SPACING, waiting = null;
  function setRate(v, value) {
    if (v.defaultPlaybackRate === value && v.playbackRate === value) return;
    const left = rateSetAt + SPACING - performance.now();
    clearTimeout(waiting);
    if (left > 0) { waiting = setTimeout(tick, left); return; }
    rateSetAt = performance.now();
    if (v.defaultPlaybackRate !== value) v.defaultPlaybackRate = value;
    if (v.playbackRate !== value) v.playbackRate = value;
  }

  // 再生を断られたわけを、記録(play-log.js)に残す
  const refused = error => record.add('断られた', { わけ: { NotAllowedError: '押さないと鳴らせない', AbortError: '取り消された', NotSupportedError: '鳴らせない形' }[error?.name] ?? 'ほか' });

  const hasSource = v => Boolean(v && (v.currentSrc || v.srcObject));
  // アプリに再生を頼まれたが、まだ動画に中身がない。{ until: いつまで待つか, seenAt: 中身が見つかった時刻, isReloaded: 読み直したか }
  let wish = null;
  function playIfReady() {
    const v = find(), now = performance.now();
    if (!wish) return;
    const isCut = (isBroken(v) || (wish.isCut && isLoadable(v))) && !wish.isReloaded;
    if (now > wish.until || (v && !v.paused && !v.ended && !isCut)) { wish = null; return; } // もう鳴っている
    if (!hasSource(v)) return;
    if (isCut) {
      wish.isReloaded = true;
      wish.seenAt = now;
      reload(v);
    }
    wish.seenAt ??= now;
    // 長さなどが分かるまで待つ。先に読み込んでおかない設定のものは、頼まないと読み込みが始まらないので、2 秒で頼む
    if (v.readyState < 1 && now - wish.seenAt < 2000) return;
    asked = { v, at: now, from: v.currentTime, left: 3, isReloaded: wish.isReloaded };
    wish = null;
    ask(v);
  }
  function ask(v) {
    record.add('再生を頼んだ', { だれ: 'アプリ' });
    v.play().then(tick, error => {
      if (error?.name !== 'AbortError' && !isBroken(v)) asked = null; // 断られたら、くり返し頼まない
      refused(error);
    });
  }

  // アプリが頼んで鳴り始めた動画が、すぐあとに、だれも頼んでいないのに止まることがある(開けなかったページの片付けと重なったとき。iOS 27)。
  // 押したのに鳴らないままにならないように、0.3 秒も進まないうちに止まったら、もう一度頼む。ページが自分で止めたときは、頼まない
  // 読み込みを切られていたこと(isBroken)に、鳴らし始めてから気づいたときは、読み直して、続きから鳴らす(playIfReady)。読み直すのは、頼まれるたびに 1 回まで
  let asked = null; // { v: 頼んだ動画, at: 頼んだ時刻, from: 頼んだ時の位置, left: あと何回まで頼むか, isReloaded: 読み直したか }
  function keepPlaying() {
    if (!asked) return;
    const { v, at, from, left, isReloaded } = asked;
    if (v === find() && isBroken(v) && !isReloaded) { asked = null; wish = { until: performance.now() + 20000, seenAt: null, isReloaded: false }; }
    else if (v !== find() || v.ended || left === 0 || performance.now() - at > 5000 || Math.abs(v.currentTime - from) > 0.3) asked = null;
    else if (v.paused) { asked.left--; ask(v); }
  }
  addEventListener('keychanger-paused', event => { if (asked?.v === event.composedPath()[0]) asked = null; }, true);

  // 次のページを開こうとすると、iPhone は、いまのページの読み込みを全部やめる。次のページが開けずに、いまのページが残ると、その動画は
  // 「読めなかった」ままで、頼んでも鳴らず、位置も 0 に戻っている。そこで読み直して、いた所の続きから鳴らす。
  // 細切れで届く動画(blob:。YouTube など)は、ページの部品が自分で読み直すので、触らない
  // 「読めなかった」という印が出ないまま、鳴らすとすぐ止まることもある(iOS 27。わけは未確認)。アプリが play(true) で伝えたら、印がなくても読み直す
  const isLoadable = v => /^https?:/.test(v?.currentSrc ?? '');
  const isBroken = v => Boolean(v?.error) && isLoadable(v);
  function reload(v) {
    const at = last;
    record.add('読み直した', { 位置: at });
    v.load();
    if (at > 0) v.addEventListener('loadedmetadata', () => { v.currentTime = at; }, { once: true });
  }

  // 選んだ速さとくり返しを、いまの動画に当てる。ページが元に戻しても、次に見たときにまた当てる。
  function tick() {
    keepPlaying();
    playIfReady();
    const v = find();
    tell(Boolean(v && !v.paused && !v.ended));
    if (!v) return;
    const ad = isAd();

    v.preservesPitch = true; // 速さを変えても、高さは変えない
    setRate(v, ad ? 1 : rate);

    const part = !ad && repeat instanceof Object ? repeat : null;
    // 区間の終わりが曲の終わりに近いときは、先に曲が終わって次の動画へ進まないように、曲のくり返しも使う
    const wantsLoop = !ad && (repeat === 'song' || (part !== null && part.to >= endOf(v) - 0.3));
    if (wantsLoop || isLoopOurs) { v.loop = wantsLoop; isLoopOurs = wantsLoop; }

    if (ad || v.seeking || isBroken(v)) return;
    const now = v.currentTime;
    const cameAround = wantsLoop && now < 1 && last >= endOf(v) - 1; // 曲のくり返しで頭まで戻った
    if (part && (now >= part.to || (now < part.from && cameAround))) { v.currentTime = part.from; last = part.from; }
    else last = now;
  }

  function apply() {
    const next = repeat instanceof Object ? 50 : 200; // 区間のくり返しは、行きすぎないように細かく見る
    if (next !== every) { every = next; clearInterval(timer); timer = setInterval(tick, every); }
    tick();
  }

  globalThis.pageControls = {
    // told を忘れて、いまの様子を必ずもう一度知らせる。止めてすぐ鳴らすと、見回りの間に元の様子へ戻り、アプリが「止まったまま」と思い込むため
    play(isCut = false) { told = null; wish = { until: performance.now() + 20000, seenAt: null, isReloaded: false, isCut }; tick(); },
    stop() {
      const wasPlaying = performance.now() - playedAt < 1000;
      playedAt = -Infinity;
      told = wish = asked = null;
      const v = find();
      if (v && (!v.paused || wasPlaying)) record.add('一時停止を頼んだ', { だれ: 'アプリ' }); // アプリは、先に iPhone にも頼むので、もう止まっていることがある
      if (v && !v.paused) v.pause();
      tick();
    },
    skip(seconds) {
      const v = find();
      if (v && !isAd()) v.currentTime = Math.min(Math.max(v.currentTime + seconds, 0), endOf(v));
    },
    speed(value) { rate = value; apply(); },
    repeat(value) { repeat = value; apply(); },
    get time() {
      const v = find();
      return !v || isAd() ? null : isBroken(v) ? last : v.currentTime;
    },
    // うまく鳴らないときに見る、動画の様子
    get state() {
      const v = find();
      return v && { error: v.error?.code ?? 0, network: v.networkState, ready: v.readyState, paused: v.paused, ended: v.ended, time: v.currentTime, duration: String(v.duration), last, isAsked: asked !== null };
    },
    get isRunning() { return [find(), ...document.querySelectorAll('video, audio')].some(v => v && !v.paused && !v.ended); },
  };
  apply();
})();
