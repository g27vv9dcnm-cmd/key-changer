// ページの中で再生中の動画の音を、pv-shifter.js(音の高さを変える部品)に通して鳴らす。
// アプリからは keyShift.set(半音の数) で操作する。結果は webkit.messageHandlers.keyShift に知らせる。
// 音は保存しない。キーを一度も変えていない動画には何もしない。
(() => {
  'use strict';
  if (globalThis.keyShift) return;
  const wired = new WeakMap(); // 動画 → 音の取り出し口(1つの動画から取り出せるのは1回だけ)
  let semitones = 0, engine = null, current = null;

  const tell = state => globalThis.webkit?.messageHandlers?.keyShift?.postMessage(state);

  // 音の高さを変える部品を1つだけ用意する
  async function start() {
    const ctx = new AudioContext({ latencyHint: 'playback' });
    const url = URL.createObjectURL(new Blob([globalThis.keyShiftWorklet], { type: 'text/javascript' }));
    try { await ctx.audioWorklet.addModule(url); } finally { URL.revokeObjectURL(url); }
    const node = new AudioWorkletNode(ctx, 'key-shift', { outputChannelCount: [2] });
    const input = new AnalyserNode(ctx, { fftSize: 2048 }); // 音が本当に届いているかを見る
    input.connect(node).connect(ctx.destination);
    return { ctx, node, input };
  }

  const playing = () => [...document.querySelectorAll('video')].find(v => !v.paused && !v.ended);

  async function apply() {
    const video = playing();
    if (!video || (semitones === 0 && !wired.has(video))) return;
    try {
      const { ctx, node, input } = await (engine ??= start());
      node.parameters.get('semitones').value = semitones;
      await ctx.resume();
      if (!wired.has(video)) {
        const source = ctx.createMediaElementSource(video);
        source.connect(input);
        wired.set(video, source);
      }
      if (current !== video) { current = video; watch(video, input); }
    } catch (error) {
      engine = null;
      console.error('keyShift', error);
      tell('failed');
    }
  }

  // 再生が進んでいるのに無音が続いたら、音を変えられていないと知らせる
  function watch(video, input) {
    const samples = new Float32Array(input.fftSize), from = video.currentTime;
    const timer = setInterval(() => {
      if (current !== video) { clearInterval(timer); return; }
      input.getFloatTimeDomainData(samples);
      if (samples.some(x => x !== 0)) { clearInterval(timer); tell('active'); return; }
      if (video.muted || video.volume === 0 || video.currentTime < from + 4) return;
      clearInterval(timer);
      current = null;
      tell('failed');
    }, 200);
  }

  document.addEventListener('playing', apply, true);
  document.addEventListener('seeking', async event => {
    if (event.target === current && engine) (await engine).node.port.postMessage({ type: 'flush' });
  }, true);

  globalThis.keyShift = { set(value) { semitones = value; return apply(); } };
  tell('ready');
})();
