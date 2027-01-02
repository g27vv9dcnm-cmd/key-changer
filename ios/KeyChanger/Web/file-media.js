// 1つのファイルや HLS で届く音のキーを変える。切り離した場所で動き、相手はページ側(page-media.js)が決める。
// chosen: いまの相手。{ media, kind: 届き方, isLoud: ページから見て音が出ているか, song: 曲が替わるたびに増える番号 }
let chosen = null, opened = null;

const fileEngine = keyEngine({
  current: () => chosen?.kind === 'file' && !chosen.media.paused && !chosen.media.ended ? chosen.media : null,
  trackOf(media, isWanted) {
    const src = media.currentSrc;
    if (opened?.media !== media || opened.src !== src) {
      if (!isWanted) return null; // キーを変えるまでは、何も取りに行かない
      const mine = opened = { media, src, track: new FarPieces() };
      openTrack(src, media).then(track => { mine.track = track; }, error => {
        fileEngine.note(error);
        mine.track = { pieces: [], problem: error.kind ?? 'failed' };
      });
    }
    return opened.track;
  },
  silence: (media, isOn) => media.dispatchEvent(new CustomEvent('keychanger-silence', { detail: isOn, bubbles: true, composed: true })),
  tell: state => webkit.messageHandlers.keyShift.postMessage(state),
});

addEventListener('keychanger-media', event => {
  const media = event.composedPath()[0], [kind, isLoud, song] = String(event.detail).split(' ');
  if (!(media instanceof HTMLMediaElement)) return;
  if (chosen?.song !== Number(song)) fileEngine.renew();
  chosen = { media, kind, isLoud: isLoud === '1', song: Number(song) };
  fileEngine.loud(chosen.isLoud);
}, true);

globalThis.keyShift = {
  set(value) {
    if (opened?.track.problem === 'failed') opened = null; // 通信に失敗しただけかもしれないので、キーを選び直したら、もう一度試す
    fileEngine.set(value);
  },
  slide: value => fileEngine.slide(value),
  lead: value => fileEngine.lead(value),
  effects: value => fileEngine.effects(value),
  log: count => fileEngine.log(count),
  get drift() { return fileEngine.drift; },
  get output() { return fileEngine.output; },
  get status() { return { kind: chosen?.kind ?? null, ...fileEngine.status }; },
};
webkit.messageHandlers.keyShift.postMessage('ready');
