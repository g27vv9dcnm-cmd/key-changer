// ページの中の動画や音声の再生・5 秒の移動・速さ・くり返しを、アプリから操作する。音の高さ(key-engine.js)とは別に動く。
// 相手は、ページ側(page-media.js)が決めたもの(file-media.js の chosen)。
//   pageControls.toggle()      … 再生・一時停止
//   pageControls.skip(秒)      … いまの位置から動かす
//   pageControls.speed(倍)     … 1 のときは、ページ側で選んだ速さに触らない
//   pageControls.repeat(null か 'song' か { from, to })
//   pageControls.time          … いまの位置(秒)。広告の間は null
// アプリへは { isPlaying: 再生中か, song: 音の出る再生が始まった曲の番号。まだなら 0 } を知らせる。
// 広告の間は、速さもくり返しも効かせず、飛ばしもしない。
(() => {
  'use strict';

  let rate = 1, repeat = null, video = null, timer = null, every = 0;
  let isRateOurs = false, isLoopOurs = false; // いまの速さ・くり返しは、こちらで入れたものか
  let last = 0;                               // ひとつ前に見た位置
  let told = null;

  const isAd = () => document.querySelector('.ad-showing') !== null;

  function find() {
    const next = chosen?.media ?? null;
    if (next !== video) { video = next; isRateOurs = isLoopOurs = false; last = 0; }
    return video;
  }

  const endOf = v => Number.isFinite(v.duration) ? v.duration : v.seekable.length ? v.seekable.end(v.seekable.length - 1) : v.currentTime;

  let song = 0;
  function tell(isPlaying) {
    if (isPlaying && chosen.isLoud) song = chosen.song; // 音の出ない自動再生(広告など)は、曲として数えない
    const text = `${isPlaying} ${song}`;
    if (told === text) return;
    told = text;
    webkit.messageHandlers.pageControls.postMessage({ isPlaying, song });
  }

  // 動画の速さを変える。変えたら true。
  // iPhone では、変えるたびに再生がほんの少し遅れる。指で動かしている間のように続けて変えると、遅れがたまって、
  // 動画の時計が止まって見え、変えた音も途切れる。そこで、続けて変えるのは 0.4 秒に 1 回までにし、最後の速さには必ずする
  const SPACING = 400;
  let rateSetAt = -SPACING, waiting = null;
  function setRate(v, value) {
    if (v.defaultPlaybackRate === value && v.playbackRate === value) return true;
    const left = rateSetAt + SPACING - performance.now();
    clearTimeout(waiting);
    if (left > 0) { waiting = setTimeout(tick, left); return false; }
    rateSetAt = performance.now();
    if (v.defaultPlaybackRate !== value) v.defaultPlaybackRate = value;
    if (v.playbackRate !== value) v.playbackRate = value;
    return true;
  }

  // 再生を断られたわけを、記録(play-log.js)に残す
  const refused = error => record.add('断られた', { わけ: { NotAllowedError: '押さないと鳴らせない', AbortError: '取り消された', NotSupportedError: '鳴らせない形' }[error?.name] ?? 'ほか' });

  // 選んだ速さとくり返しを、いまの動画に当てる。ページが元に戻しても、次に見たときにまた当てる。
  function tick() {
    const v = find();
    tell(Boolean(v && !v.paused && !v.ended));
    if (!v) return;
    const ad = isAd();

    const wantedRate = ad ? 1 : rate;
    if (wantedRate !== 1 || isRateOurs) {
      v.preservesPitch = true; // 速さを変えても、高さは変えない
      if (setRate(v, wantedRate)) isRateOurs = wantedRate !== 1;
    }

    const part = !ad && repeat instanceof Object ? repeat : null;
    // 区間の終わりが曲の終わりに近いときは、先に曲が終わって次の動画へ進まないように、曲のくり返しも使う
    const wantsLoop = !ad && (repeat === 'song' || (part !== null && part.to >= endOf(v) - 0.3));
    if (wantsLoop || isLoopOurs) { v.loop = wantsLoop; isLoopOurs = wantsLoop; }

    if (ad || v.seeking) return;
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
    toggle() {
      const v = find();
      if (!v) return;
      const isStopped = v.paused || v.ended;
      record.add(isStopped ? '再生を頼んだ' : '一時停止を頼んだ', { だれ: 'アプリ' });
      if (isStopped) v.play().catch(refused); else v.pause();
    },
    skip(seconds) {
      const v = find();
      if (v && !isAd()) v.currentTime = Math.min(Math.max(v.currentTime + seconds, 0), endOf(v));
    },
    speed(value) { rate = value; apply(); },
    repeat(value) { repeat = value; apply(); },
    get time() { return isAd() ? null : find()?.currentTime ?? null; },
  };
  apply();
})();
