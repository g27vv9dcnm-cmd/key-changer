// いろいろな届き方の音を、Web Audio(ページの中で音を加工する仕組み)に通せるかを測る
const wait = ms => new Promise(r => setTimeout(r, ms));
const send = object => globalThis.webkit ? webkit.messageHandlers.probe.postMessage(JSON.stringify(object)) : console.log(JSON.stringify(object));
const limit = (promise, ms, name) => Promise.race([promise, wait(ms).then(() => { throw new Error(`${name}: ${ms}ms 待っても終わらない`); })]);
const ctx = new AudioContext();
const event = (el, name) => new Promise(r => el.addEventListener(name, r, { once: true }));
const bytes = async url => new Uint8Array(await (await fetch(url)).arrayBuffer());

function element(kind, set) {
  const el = document.createElement(kind);
  el.playsInline = true; el.setAttribute('playsinline', ''); el.width = 160;
  document.body.append(el);
  set(el);
  return el;
}

// 再生しながら Web Audio に通し、音の大きさと高さを測る
async function listen(el, seconds = 2.5) {
  const node = ctx.createMediaElementSource(el), an = new AnalyserNode(ctx, { fftSize: 8192, smoothingTimeConstant: 0 });
  node.connect(an); an.connect(ctx.destination);
  await limit(el.play(), 8000, 'play');
  const wave = new Float32Array(an.fftSize), bins = new Float32Array(an.frequencyBinCount);
  let peak = 0, hz = null;
  for (const end = performance.now() + seconds * 1000; performance.now() < end; await wait(50)) {
    an.getFloatTimeDomainData(wave);
    const now = wave.reduce((a, v) => Math.max(a, Math.abs(v)), 0);
    if (now > peak) { peak = now; an.getFloatFrequencyData(bins); hz = Math.round(bins.indexOf(Math.max(...bins)) * ctx.sampleRate / an.fftSize); }
  }
  const result = { peak: +peak.toFixed(4), hz: peak > 0.001 ? hz : null, time: +el.currentTime.toFixed(2), error: el.error?.message };
  el.pause();
  return result;
}

const loudest = buffer => +buffer.getChannelData(0).reduce((a, v) => Math.max(a, Math.abs(v)), 0).toFixed(4);
async function decodeInfo(data) {
  const buffer = await ctx.decodeAudioData(data.buffer.slice(data.byteOffset, data.byteOffset + data.byteLength));
  return { seconds: +buffer.duration.toFixed(3), channels: buffer.numberOfChannels, peak: loudest(buffer) };
}
function boxes(data) {
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength), list = [];
  for (let at = 0; at + 8 <= data.length;) {
    const size = view.getUint32(at), type = String.fromCharCode(...data.subarray(at + 4, at + 8));
    list.push({ type, bytes: data.subarray(at, at + size) });
    at += size;
  }
  return list;
}
const join = parts => { const all = new Uint8Array(parts.reduce((n, p) => n + p.length, 0)); let at = 0; for (const p of parts) { all.set(p, at); at += p.length; } return all; };

const Source = globalThis.ManagedMediaSource ?? globalThis.MediaSource;
async function throughSource(type, url) {
  const source = new Source(), video = element('video', v => { v.disableRemotePlayback = true; v.src = URL.createObjectURL(source); });
  await limit(event(source, 'sourceopen'), 5000, 'sourceopen');
  const buffer = source.addSourceBuffer(type);
  buffer.appendBuffer(await bytes(url));
  await limit(event(buffer, 'updateend'), 5000, 'updateend');
  return video;
}

const viaApp = url => 'kc://get/?url=' + encodeURIComponent(url);
const cases = {
  '1つのファイル mp4(同じ場所)': () => listen(element('video', v => v.src = '/media/plain.mp4')),
  '1つのファイル mp3(同じ場所)': () => listen(element('audio', v => v.src = '/media/plain.mp3')),
  '1つのファイル mp4(別の場所・許可なし)': () => listen(element('video', v => v.src = 'https://cdn.test/media/plain.mp4')),
  '1つのファイル mp4(別の場所・許可あり・crossorigin なし)': () => listen(element('video', v => v.src = 'https://cors.test/media/plain.mp4')),
  '1つのファイル mp4(別の場所・許可あり・crossorigin あり)': () => listen(element('video', v => { v.crossOrigin = 'anonymous'; v.src = 'https://cors.test/media/plain.mp4'; })),
  'アプリが代わりに取りに行く mp4': () => listen(element('video', v => { v.crossOrigin = 'anonymous'; v.src = viaApp('https://cdn.test/media/plain.mp4'); })),
  'アプリが代わりに取りに行く mp3(fetch)': async () => decodeInfo(await bytes(viaApp('https://cdn.test/media/plain.mp3'))),
  'HLS(ts)': () => listen(element('video', v => v.src = '/media/ts/index.m3u8')),
  'HLS(fmp4)': () => listen(element('video', v => v.src = '/media/fmp4/index.m3u8')),
  'HLS(音が別)': () => listen(element('video', v => v.src = '/media/split/master.m3u8')),
  '細切れ(映像と音が一緒)を通す': async () => listen(await throughSource('video/mp4; codecs="avc1.4d400c, mp4a.40.2"', '/media/muxed.mp4')),
  '細切れ(映像と音が一緒)を波に戻す: 全部': async () => decodeInfo(await bytes('/media/muxed.mp4')),
  '細切れ(映像と音が一緒)を波に戻す: 3つ目だけ': async () => {
    const all = boxes(await bytes('/media/muxed.mp4')), head = all.filter(b => ['ftyp', 'moov'].includes(b.type));
    const moofs = all.map((b, i) => b.type === 'moof' ? i : -1).filter(i => i >= 0), at = moofs[2];
    return { kinds: all.map(b => b.type).join(' '), ...await decodeInfo(join([...head, all[at], all[at + 1]].map(b => b.bytes))) };
  },
  '波に戻す: ts の1切れ': async () => decodeInfo(await bytes('/media/ts/s1.ts')),
  '波に戻す: mp3': async () => decodeInfo(await bytes('/media/plain.mp3')),
  '波に戻す: 映像つき mp4': async () => decodeInfo(await bytes('/media/plain.mp4')),
};
for (const kind of ['ts/index', 'fmp4/index', 'split/master']) {
  cases[`hls.js で ${kind}`] = async () => {
    const types = [], sounds = [], place = Source.prototype, add = place.addSourceBuffer;
    place.addSourceBuffer = function (type) {
      const buffer = add.call(this, type), put = buffer.appendBuffer;
      types.push(type);
      buffer.appendBuffer = function (data) { if (/^audio/.test(type)) sounds.push(new Uint8Array(data.slice?.() ?? data)); return put.call(this, data); };
      return buffer;
    };
    try {
      if (!globalThis.Hls) return { missing: 'hls.js' };
      const video = element('video', v => v.disableRemotePlayback = true), hls = new Hls(), errors = [];
      hls.on(Hls.Events.ERROR, (_, e) => errors.push(`${e.type}/${e.details}/${e.fatal}`));
      hls.loadSource(`/media/${kind}.m3u8`); hls.attachMedia(video);
      await limit(event(video, 'canplay'), 8000, 'canplay: ' + errors.join(',')).catch(e => errors.push(String(e)));
      await limit(video.play(), 5000, 'play').catch(e => errors.push(String(e)));
      await wait(1500);
      const flat = sounds.map(s => new Uint8Array(s.buffer ?? s));
      const decoded = flat.length ? await decodeInfo(join(flat)).catch(e => String(e)) : null;
      return { supported: Hls.isSupported(), types, time: +video.currentTime.toFixed(2), errors, decoded };
    } finally { place.addSourceBuffer = add; document.querySelectorAll('video').forEach(v => v.pause()); }
  };
}

(async () => {
  await limit(ctx.resume(), 5000, 'resume').catch(e => send({ name: 'AudioContext', error: String(e) }));
  const v = document.createElement('video');
  send({ name: '環境', ua: navigator.userAgent, state: ctx.state, rate: ctx.sampleRate, hls: v.canPlayType('application/vnd.apple.mpegurl'),
    managed: typeof ManagedMediaSource, plainMSE: typeof MediaSource, worklet: typeof AudioWorkletNode, processor: typeof ctx.createScriptProcessor,
    capture: typeof v.captureStream, preservesPitch: v.preservesPitch });
  for (const [name, run] of Object.entries(cases)) {
    try { send({ name, ...await limit(run(), 20000, '全体') }); } catch (error) { send({ name, error: String(error) }); }
  }
  send({ name: '終わり', next: '/strict.html' });
})();
