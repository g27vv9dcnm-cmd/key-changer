// iOS 26 で「1つのファイル」が無音になった理由と、ほかの取り出し方を測る
const ctx = new AudioContext();
const wait = ms => new Promise(r => setTimeout(r, ms));
const send = object => globalThis.webkit ? webkit.messageHandlers.probe.postMessage(JSON.stringify(object)) : console.log(JSON.stringify(object));
const limit = (promise, ms, name) => Promise.race([promise, wait(ms).then(() => { throw new Error(`${name}: ${ms}ms 待っても終わらない`); })]);
const bytes = async url => new Uint8Array(await (await fetch(url)).arrayBuffer());
const loudest = wave => +wave.reduce((a, v) => Math.max(a, Math.abs(v)), 0).toFixed(4);

function element(kind, set) {
  const el = document.createElement(kind);
  el.playsInline = true; el.setAttribute('playsinline', ''); el.width = 160;
  document.body.append(el);
  set(el);
  return el;
}

function meter(node) {
  const an = new AnalyserNode(ctx, { fftSize: 8192, smoothingTimeConstant: 0 }), wave = new Float32Array(8192);
  node.connect(an); an.connect(ctx.destination);
  return async seconds => {
    let peak = 0;
    for (const end = performance.now() + seconds * 1000; performance.now() < end; await wait(50)) { an.getFloatTimeDomainData(wave); peak = Math.max(peak, loudest(wave)); }
    return peak;
  };
}

async function play(el, ms = 30000) {
  const start = performance.now();
  await limit(el.play(), ms, 'play');
  return Math.round(performance.now() - start);
}

async function listen(el) {
  const read = meter(ctx.createMediaElementSource(el)), started = await play(el), peak = await read(2.5);
  el.pause();
  return { peak, playTook: started, time: +el.currentTime.toFixed(2), state: ctx.state };
}

// mp4 の表を読み、音の切れ(AAC)を1つずつ取り出して、ADTS(そのまま並べて読める形)にする
function aacFrames(data) {
  const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
  const inside = (from, to) => {
    const map = {};
    for (let at = from; at + 8 <= to;) {
      const size = view.getUint32(at) || to - at, type = String.fromCharCode(...data.subarray(at + 4, at + 8));
      (map[type] ??= []).push([at + 8, at + size]); at += size;
    }
    return map;
  };
  const moov = inside(...inside(0, data.length).moov[0]);
  for (const trak of moov.trak) {
    const mdia = inside(...inside(...trak).mdia[0]);
    if (String.fromCharCode(...data.subarray(mdia.hdlr[0][0] + 8, mdia.hdlr[0][0] + 12)) !== 'soun') continue;
    const stbl = inside(...inside(...mdia.minf[0]).stbl[0]), u32 = (box, n) => view.getUint32(box[0][0] + 4 + n * 4);
    const entry = stbl.stsd[0][0] + 8, esds = inside(entry + 36, entry + view.getUint32(entry)).esds[0][0];
    let at = esds + 4;
    const tag = () => { const kind = data[at++]; let size = 0, b; do { b = data[at++]; size = size << 7 | b & 127; } while (b & 128); return [kind, size]; };
    tag(); at += 3; tag(); at += 13; tag();
    const object = data[at] >> 3, rate = (data[at] & 7) << 1 | data[at + 1] >> 7, channels = data[at + 1] >> 3 & 15;
    const count = u32(stbl.stsz, 1), size = i => u32(stbl.stsz, 0) || u32(stbl.stsz, 2 + i);
    const chunks = u32(stbl.stco, 0), runs = u32(stbl.stsc, 0), frames = [];
    for (let chunk = 0, run = 0, n = 0; chunk < chunks && n < count; chunk++) {
      while (run + 1 < runs && u32(stbl.stsc, 1 + (run + 1) * 3) <= chunk + 1) run++;
      let from = u32(stbl.stco, 1 + chunk);
      for (let k = u32(stbl.stsc, 2 + run * 3); k-- && n < count; n++) { frames.push(data.subarray(from, from + size(n))); from += size(n); }
    }
    const adts = list => {
      const all = new Uint8Array(list.reduce((a, f) => a + f.length + 7, 0));
      let to = 0;
      for (const f of list) {
        const n = f.length + 7;
        all.set([0xff, 0xf1, object - 1 << 6 | rate << 2 | channels >> 2, (channels & 3) << 6 | n >> 11, n >> 3 & 255, (n & 7) << 5 | 0x1f, 0xfc], to);
        all.set(f, to + 7); to += n;
      }
      return all;
    };
    return { frames, adts, object, rate, channels };
  }
}

// mp3 の切れ目(フレームの頭)の位置を順に返す
function mp3Cuts(data) {
  const rates = [44100, 48000, 32000], bits = [0, 32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320], cuts = [];
  let at = String.fromCharCode(...data.subarray(0, 3)) === 'ID3' ? 10 + (data[6] << 21 | data[7] << 14 | data[8] << 7 | data[9]) : 0;
  while (at + 4 <= data.length && data[at] === 0xff && (data[at + 1] & 0xfe) === 0xfa) {
    cuts.push(at);
    at += Math.floor(144000 * bits[data[at + 2] >> 4] / rates[data[at + 2] >> 2 & 3]) + (data[at + 2] >> 1 & 1);
  }
  return cuts;
}

async function decode(data) {
  const start = performance.now(), copy = data.slice().buffer, buffer = await ctx.decodeAudioData(copy);
  return { seconds: +buffer.duration.toFixed(3), channels: buffer.numberOfChannels, peak: loudest(buffer.getChannelData(0)), took: Math.round(performance.now() - start) };
}

const cases = {
  '確かめ: 機械の音': async () => { const o = new OscillatorNode(ctx, { frequency: 440 }), read = meter(o); o.start(); const peak = await read(1); o.stop(); return { peak, state: ctx.state }; },
  'そのまま再生 mp4(Web Audio なし)': async () => { const el = element('video', v => v.src = '/media/plain.mp4'), playTook = await play(el, 60000); await wait(1500); el.pause(); return { playTook, time: +el.currentTime.toFixed(2) }; },
  '通す mp4': () => listen(element('video', v => v.src = '/media/plain.mp4')),
  '通す mp3': () => listen(element('audio', v => v.src = '/media/plain.mp3')),
  '通す m4a': () => listen(element('audio', v => v.src = '/media/plain.m4a')),
  '鳴り始めてから通す mp4': async () => { const el = element('video', v => v.src = '/media/plain.mp4'); await play(el); await wait(500); const peak = await meter(ctx.createMediaElementSource(el))(2); el.pause(); return { peak }; },
  'mp4 の音を1つずつ取り出して波に戻す: 全部': async () => { const a = aacFrames(await bytes('/media/plain.mp4')); return { frames: a.frames.length, object: a.object, rate: a.rate, ch: a.channels, ...await decode(a.adts(a.frames)) }; },
  'mp4 の音を1つずつ取り出して波に戻す: 途中の2秒': async () => { const a = aacFrames(await bytes('/media/plain.mp4')), n = a.frames.length; return decode(a.adts(a.frames.slice(n >> 1, (n >> 1) + 94))); },
  'm4a の途中の2秒を波に戻す': async () => { const a = aacFrames(await bytes('/media/plain.m4a')), n = a.frames.length; return decode(a.adts(a.frames.slice(n >> 1, (n >> 1) + 94))); },
  'mp3 の途中の2秒を、切れ目をそろえて波に戻す': async () => { const data = await bytes('/media/plain.mp3'), cuts = mp3Cuts(data), n = cuts.length >> 1; return { frames: cuts.length, ...await decode(data.subarray(cuts[n], cuts[n + 77])) }; },
  'アプリから文字で受け取る': async () => {
    const start = performance.now(), text = await webkit.messageHandlers.load.postMessage('https://cdn.test/media/plain.mp4');
    const data = Uint8Array.from(atob(text), c => c.charCodeAt(0)), took = Math.round(performance.now() - start);
    return { bytes: data.length, receiveTook: took, ...await decode(data) };
  },
};

(async () => {
  await limit(ctx.resume(), 5000, 'resume').catch(e => send({ name: 'AudioContext', error: String(e) }));
  send({ name: '環境', ua: navigator.userAgent, state: ctx.state, rate: ctx.sampleRate });
  for (const [name, run] of Object.entries(cases)) {
    try { send({ name, ...await limit(run(), 70000, '全体') }); } catch (error) { send({ name, error: String(error) }); }
  }
  send({ name: '終わり', next: '/probe1.html' });
})();
