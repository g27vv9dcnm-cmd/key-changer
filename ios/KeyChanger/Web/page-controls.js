// ページの中の動画の再生・5 秒の移動・速さ・くり返しを、アプリから操作する。音の高さ(key-shift.js)とは別に動く。
//   pageControls.toggle()      … 再生・一時停止
//   pageControls.skip(秒)      … いまの位置から動かす
//   pageControls.speed(倍)     … 1 のときは、ページ側で選んだ速さに触らない
//   pageControls.repeat(null か 'song' か { from, to })
//   pageControls.time          … いまの位置(秒)。広告の間は null
// 広告の間は、速さもくり返しも効かせず、飛ばしもしない。
(() => {
  'use strict';
  if (globalThis.pageControls) return;

  let rate = 1, repeat = null, video = null, timer = null, every = 0;
  let isRateOurs = false, isLoopOurs = false; // いまの速さ・くり返しは、こちらで入れたものか
  let last = 0;                               // ひとつ前に見た位置
  let told = null;

  const isAd = () => document.querySelector('.ad-showing') !== null;

  // 操作する相手: いま鳴っている動画、なければ最後に鳴っていた動画、それもなければ最初の動画
  function find() {
    const all = [...document.querySelectorAll('video')];
    const next = all.find(v => !v.paused && !v.ended) ?? (video?.isConnected ? video : all[0] ?? null);
    if (next !== video) { video = next; isRateOurs = isLoopOurs = false; last = 0; }
    return video;
  }

  const endOf = v => Number.isFinite(v.duration) ? v.duration : v.seekable.length ? v.seekable.end(v.seekable.length - 1) : v.currentTime;

  function tell(isPlaying) {
    if (told === isPlaying) return;
    told = isPlaying;
    globalThis.webkit?.messageHandlers?.pageControls?.postMessage(isPlaying);
  }

  // 選んだ速さとくり返しを、いまの動画に当てる。ページが元に戻しても、次に見たときにまた当てる。
  function tick() {
    const v = find();
    tell(Boolean(v && !v.paused && !v.ended));
    if (!v) return;
    const ad = isAd();

    const wantedRate = ad ? 1 : rate;
    if (wantedRate !== 1 || isRateOurs) {
      v.preservesPitch = true; // 速さを変えても、高さは変えない
      if (v.defaultPlaybackRate !== wantedRate) v.defaultPlaybackRate = wantedRate;
      if (v.playbackRate !== wantedRate) v.playbackRate = wantedRate;
      isRateOurs = wantedRate !== 1;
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
      if (v.paused || v.ended) v.play().catch(() => {}); else v.pause();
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
