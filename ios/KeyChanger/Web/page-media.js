// ページと同じ場所で動く部分。次の 3 つを受け持つ。
//   1. ページが再生用に受け取った、細切れの音のデータを写す(YouTube など)
//   2. 動画の元の音を、ページの消音ボタンの見た目を変えずに消す
//   3. いま鳴っている動画や音声のうち、どれを相手にするかを決めて、切り離した場所(file-media.js、page-controls.js)へ知らせる
//
// iPhone のブラウザ部品には、細切れで届く動画の音を加工用に取り出すと無音になる不具合がある(WebKit bug 180696)。
// そのため、ページが受け取ったデータをメモリの中に一時的に写して使う。保存はしない。ページが捨てた分は、こちらも捨てる。
// コピー防止の付いた動画には対応しない。
if (!globalThis.keyShift) (() => {
  'use strict';
  const owner = (object, name) => { while (object && !Object.hasOwn(object, name)) object = Object.getPrototypeOf(object); return object; };
  const isYouTube = /(^|\.)youtube(-nocookie)?\.com$/.test(location.hostname);

  // ---- 1. 細切れの音のデータを写す ----

  const tracks = new WeakMap();       // SourceBuffer → Track
  const tracksOf = new WeakMap();     // MediaSource → [Track]
  const sourceOfURL = new Map();      // blob: の URL → MediaSource
  const safely = f => { try { f(); } catch (error) { engine.note(error); } };

  const MediaSourceClass = globalThis.ManagedMediaSource ?? globalThis.MediaSource;
  if (MediaSourceClass) {
    if (isYouTube) { // こちらで読める形式(AAC)の音を、ページに選んでもらう。ほかのサイトでは、再生できなくなることがあるので触らない
      const support = owner(MediaSourceClass, 'isTypeSupported'), isTypeSupported = support.isTypeSupported;
      support.isTypeSupported = function (type) {
        return (!/^\s*audio\//i.test(type) || /mp4a\.40/i.test(type)) && isTypeSupported.call(this, type);
      };
    }
    const hasSound = type => /^\s*(audio|video)\/mp4/i.test(type) && /mp4a|[ae]c-3|opus|flac|alac/i.test(type);
    const proto = owner(MediaSourceClass.prototype, 'addSourceBuffer'), addSourceBuffer = proto.addSourceBuffer;
    proto.addSourceBuffer = function (type) {
      const buffer = addSourceBuffer.call(this, type);
      if (hasSound(type)) safely(() => {
        wrapBuffer(buffer);
        const track = new Track();
        track.isAtHand = true; // 通信しなくても、すぐ波に戻せる
        track.isAll = () => track.pieces.length > 0 && this.readyState === 'ended';
        tracks.set(buffer, track);
        tracksOf.set(this, [...(tracksOf.get(this) ?? []), track]);
      });
      return buffer;
    };
    // iPhone では SourceBuffer という名前がページから見えないので、最初の1つが作られたときに実物から探す
    let isWrapped = false;
    const wrapBuffer = buffer => {
      if (isWrapped) return;
      isWrapped = true;
      const wrap = (name, after) => {
        const place = owner(buffer, name), original = place[name];
        place[name] = function (...args) {
          const track = tracks.get(this), offset = this.timestampOffset;
          const result = original.apply(this, args); // 失敗したときは、写さずにそのままページへ返す
          if (track) safely(() => after(track, offset, ...args));
          return result;
        };
      };
      wrap('appendBuffer', (track, offset, data) => track.append(
        ArrayBuffer.isView(data) ? new Uint8Array(data.buffer, data.byteOffset, data.byteLength) : new Uint8Array(data), offset));
      wrap('abort', track => track.reset());
      wrap('remove', (track, _, from, to) => track.remove(from, to));
    };
    const { createObjectURL, revokeObjectURL } = URL;
    URL.createObjectURL = function (object) {
      const url = createObjectURL.call(this, object);
      if (object instanceof MediaSourceClass) sourceOfURL.set(url, object);
      return url;
    };
    // URL を無効にしても再生は続くので、対応は動画が別の URL に移るまで覚えておく
    URL.revokeObjectURL = function (url) {
      if (!all().some(m => m.src === url)) sourceOfURL.delete(url);
      return revokeObjectURL.call(this, url);
    };
  }
  const sourceOf = media => sourceOfURL.get(media.currentSrc || media.src) ?? (tracksOf.has(media.srcObject) ? media.srcObject : null);
  const trackOf = media => tracksOf.get(sourceOf(media))?.find(t => t.pieces.length > 0) ?? null;

  // ---- 2. 元の音を消す ----

  const muted = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'muted');
  const silenced = new Map(); // 動画 → { was: ページから見た消音の状態、by: 消すように頼んだ場所 }
  Object.defineProperty(HTMLMediaElement.prototype, 'muted', {
    ...muted,
    get() { return silenced.has(this) ? silenced.get(this).was : muted.get.call(this); },
    set(value) {
      if (!silenced.has(this)) { muted.set.call(this, value); return; }
      silenced.get(this).was = Boolean(value);
      this.dispatchEvent(new Event('volumechange'));
      look();
    },
  });
  addEventListener('volumechange', event => { // こちらで消したことによる知らせは、ページに見せない
    if (event.isTrusted && silenced.has(event.target)) event.stopImmediatePropagation();
  }, true);
  function silence(media, isOn, by) {
    const state = silenced.get(media);
    if (isOn && state) state.by.add(by);
    else if (isOn) { silenced.set(media, { was: muted.get.call(media), by: new Set([by]) }); muted.set.call(media, true); }
    else if (state?.by.delete(by) && state.by.size === 0) { silenced.delete(media); muted.set.call(media, state.was); }
  }
  addEventListener('keychanger-silence', event => {
    event.stopImmediatePropagation();
    const media = event.composedPath()[0];
    if (media instanceof HTMLMediaElement) silence(media, event.detail === true, 'file');
  }, true);

  // ---- 3. 相手を決めて、知らせる ----

  const known = new Set();          // document から探せないもの(部品の中に隠れた動画など)
  const startedAt = new WeakMap();  // いつ再生が始まったか
  const isProtected = new WeakSet();
  const all = () => [...new Set([...document.querySelectorAll('video, audio'), ...known])];
  let media = null, kind = null, song = 0, source = null, told = null;

  const kindOf = m => m.mediaKeys || m.webkitKeys || isProtected.has(m) ? 'protected'
    : sourceOf(m) ? 'mse' : m.srcObject ? 'stream' : m.currentSrc ? 'file' : null;

  // 音の出ている再生中のもの。いくつもあれば、最後に鳴り始めたもの(短い効果音は除く)。なければ、いままでの相手か、最初の動画
  function pick() {
    const list = all(), playing = list.filter(m => !m.paused && !m.ended), heard = playing.filter(m => !m.muted);
    const long = heard.filter(m => !(m.duration < 5)), order = m => startedAt.get(m) ?? 0;
    return (long.length ? long : heard).sort((a, b) => order(b) - order(a))[0]
      ?? (list.includes(media) ? media : playing[0] ?? list.find(m => m.tagName === 'VIDEO') ?? list[0] ?? null);
  }
  function look() {
    for (const m of known) if (!m.isConnected) known.delete(m);
    media = pick();
    if (!media) return;
    kind = kindOf(media);
    const now = media.srcObject ?? media.currentSrc;
    if (told?.media !== media || source !== now) { source = now; song++; engine.renew(); }
    const text = `${kind} ${media.muted ? 0 : 1} ${song}`;
    if (told?.media === media && told.text === text) return;
    told = { media, text };
    record.add('相手', { わけ: { file: 'ファイル', mse: '細切れ', stream: '通話', protected: '保護' }[kind] ?? '動画なし', 音: !media.muted, 番号: song });
    engine.loud(!media.muted);
    media.dispatchEvent(new CustomEvent('keychanger-media', { detail: text, bubbles: true, composed: true }));
  }

  // 再生が始まったものに気づく。画面に置かずに鳴らす音声は、切り離した場所からも見えるように、見えない形で置く
  function noticed(m) {
    startedAt.set(m, performance.now());
    if (!m.isConnected && m.tagName === 'AUDIO' && !m.controls) document.documentElement?.append(m);
    if (m.isConnected && !document.contains(m)) known.add(m);
    setTimeout(look, 0);
  }
  // 本人が、ページの中のボタンなどを押した時刻。プログラムが押したことにしたもの(isTrusted が false)は数えない。
  // navigator.userActivation は使えない。アプリがページに何かを頼むだけでも、「押した」ことになるため
  let pressedAt = -Infinity;
  for (const name of ['touchend', 'click', 'keydown']) addEventListener(name, event => { if (event.isTrusted) pressedAt = performance.now(); }, true);
  const { play, pause } = HTMLMediaElement.prototype;
  HTMLMediaElement.prototype.play = function () {
    safely(() => noticed(this));
    if (this.paused) record.add('再生を頼んだ', { だれ: 'ページ' });
    const isPressed = performance.now() - pressedAt < 1000, answer = play.call(this);
    // ファイルを鳴らしている間などは、ページが鳴れないように、アプリが封じている。本人が押したのに断られたら、アプリに知らせて、替わってもらう
    if (isPressed) answer?.catch(error => {
      if (error?.name !== 'NotAllowedError') return;
      media = this;
      look();
      tell('pressed');
    });
    return answer;
  };
  // だれが止めたかが分かるように、記録(play-log.js)に残す。頼んだ記録のない「一時停止」は、iPhone か、動画の部品に付いたボタンが止めたもの
  HTMLMediaElement.prototype.pause = function () {
    if (!this.paused) {
      record.add('一時停止を頼んだ', { だれ: 'ページ' });
      this.dispatchEvent(new CustomEvent('keychanger-paused', { bubbles: true, composed: true })); // page-controls.js が、ひとりでに止まったのと見分けるため
    }
    return pause.call(this);
  };
  for (const [name, word] of [['play', '再生'], ['pause', '一時停止'], ['seeking', '移動'], ['error', '読めなくなった']]) {
    addEventListener(name, ({ target }) => { if (target instanceof HTMLMediaElement) record.add(word, { 位置: target.currentTime, 音: !target.muted }); }, true);
  }
  for (const name of ['play', 'playing', 'loadedmetadata']) {
    addEventListener(name, event => { if (event.target instanceof HTMLMediaElement) { if (name === 'play') noticed(event.target); else look(); } }, true);
  }
  for (const name of ['encrypted', 'webkitneedkey']) {
    addEventListener(name, event => { isProtected.add(event.target); look(); }, true);
  }
  setInterval(look, 200);

  // ---- キーを変える ----

  const tell = state => globalThis.webkit?.messageHandlers?.keyShift?.postMessage(state);
  const refused = kind => ({ pieces: [], problem: kind });
  const engine = keyEngine({
    current: () => media && !media.paused && !media.ended && kind !== 'file' && kind ? media : null,
    trackOf: m => ['protected', 'stream'].includes(kind) ? refused(kind) : trackOf(m),
    silence: (m, isOn) => silence(m, isOn, 'mse'),
    tell,
  });
  globalThis.keyShift = engine;
  tell('ready');
})();
