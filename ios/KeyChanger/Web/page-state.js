// ページの様子をアプリに知らせ、アプリに頼まれたら止める。音を変える部品(page-media.js・key-engine.js)には手を加えない。
//   アプリへ送るもの … { isPlaying: 音の出る再生をしているか, cannot: 変えられない届き方の音なら、そのわけ(live か file)。なければ null }
//   pageState.stop() … 鳴っているものを止める
(() => {
  'use strict';
  const { pause } = HTMLMediaElement.prototype; // page-media.js が差し替える前のもの。記録に残る「だれが止めたか」を、ページの分と分けるため
  let media = null, kind = null, loud = null, told = null;

  // いまの相手は page-media.js が決めて、「種類 音が出るか 曲の番号」の形で知らせる
  addEventListener('keychanger-media', event => {
    media = event.composedPath()[0];
    [kind, loud] = event.detail.split(' ');
    look();
  }, true);

  // 細切れでなく、1 つのファイルや HLS で届く音(file)は、音を変える部品が相手にせず、何も言わない。終わりのないものは生放送。広告のことは言わない
  function reason() {
    if (kind !== 'file' || loud !== '1' || !(media.duration > 0) || document.querySelector('.ad-showing')) return null;
    return media.duration === Infinity ? 'live' : 'file';
  }
  function look() {
    if (!media) return;
    const state = { isPlaying: loud === '1' && !media.paused && !media.ended, cannot: reason() }, text = JSON.stringify(state);
    if (told === text) return;
    told = text;
    globalThis.webkit?.messageHandlers?.pageState?.postMessage(state);
  }
  setInterval(look, 200);
  // 「戻る」で、前のページがそのまま出てきたとき。アプリは、ページが替わると様子を忘れるので、もう一度知らせる
  addEventListener('pageshow', event => { if (event.persisted) { told = null; look(); } });

  globalThis.pageState = {
    stop() {
      for (const playing of document.querySelectorAll('video, audio')) {
        if (playing.paused) continue;
        record.add('一時停止を頼んだ', { だれ: 'アプリ' });
        pause.call(playing);
      }
      look();
    },
  };
})();
