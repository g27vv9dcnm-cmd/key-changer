// ページの中で再生中の動画の音のキーを変える。アプリからは次の2つで操作する。
//   keyShift.set(半音の数)   … 決まったキーにする
//   keyShift.slide(半音の数) … スライダーを指で動かしている間。音を途切れさせずに、高さだけを追いかける
//
// iPhone のブラウザ部品には、細切れで届く動画(YouTube など)の音を加工用に取り出すと無音になる不具合がある
// (WebKit bug 180696)。そこで、ページが動画の再生用に受け取った音のデータを一時的に写しておき、
// 少し先の分まで音の高さを変えて(pv-shifter.js)、動画の再生位置にそろえて鳴らす。その間、動画の元の音は消す。
//   - 写すのはメモリの中だけ。保存はしない。ページが捨てた分は、こちらも捨てる。
//   - 原曲キーのとき、広告の間、または音を変えられないときは、動画の元の音をそのまま鳴らす。
//   - 暗号で保護された動画には対応しない。
(() => {
  'use strict';
  if (globalThis.keyShift || !/(^|\.)youtube\.com$/.test(location.hostname)) return;

  // 何秒先まで用意しておくか(ahead)と、1回に作る長さ(size。100 サンプル単位)。
  // 動かしている間は、高さの変化がすぐ聞こえるように、短く区切って直前に作る。
  const STEADY = { ahead: 1.2, size: 134, every: 100 }, SLIDING = { ahead: 0.25, size: 18, every: 40 };
  const NEAR = 0.6;       // 何秒先の分まで波に戻せたら、鳴らし始めるか
  const FADE = 0.02;      // 切り替えるときに音を重ねる長さ(秒)
  const MAX_DRIFT = 0.06; // 動画とこれより長くずれたら合わせ直す(秒)

  const tell = state => globalThis.webkit?.messageHandlers?.keyShift?.postMessage(state);
  const owner = (object, name) => { while (object && !Object.hasOwn(object, name)) object = Object.getPrototypeOf(object); return object; };

  // ---- 1. ページが受け取った音のデータを写す ----

  // MP4 の中の箱(box)を順に返す
  function* boxes(data, from = 0, to = data.length) {
    const view = new DataView(data.buffer, data.byteOffset, data.byteLength);
    while (from + 8 <= to) {
      let size = view.getUint32(from), head = 8;
      const type = String.fromCharCode(...data.subarray(from + 4, from + 8));
      if (size === 1) { if (from + 16 > to) return; size = view.getUint32(from + 8) * 2 ** 32 + view.getUint32(from + 12); head = 16; }
      if (size < head) throw new Error('MP4 の形が正しくありません');
      yield { type, from, body: from + head, end: from + size, whole: from + size <= to };
      from += size;
    }
  }
  function find(data, path) {
    let from = 0, to = data.length, box;
    for (const type of path) {
      box = [...boxes(data, from, to)].find(b => b.type === type);
      if (!box) return null;
      [from, to] = [box.body, box.end];
    }
    return new DataView(data.buffer, data.byteOffset + from, to - from);
  }
  function readInit(data) {
    const mdhd = find(data, ['moov', 'trak', 'mdia', 'mdhd']), trex = find(data, ['moov', 'mvex', 'trex']);
    return { data, timescale: mdhd.getUint32(mdhd.getUint8(0) === 1 ? 20 : 12), sampleDuration: trex ? trex.getUint32(12) : 0 };
  }
  // 1切れの始まりと長さ(秒)
  function readTiming(moof, init) {
    const tfhd = find(moof, ['moof', 'traf', 'tfhd']), tfdt = find(moof, ['moof', 'traf', 'tfdt']);
    const flags = tfhd.getUint32(0) & 0xffffff;
    let each = init.sampleDuration;
    if (flags & 8) each = tfhd.getUint32(8 + (flags & 1 ? 8 : 0) + (flags & 2 ? 4 : 0));
    const start = tfdt.getUint8(0) === 1 ? tfdt.getUint32(4) * 2 ** 32 + tfdt.getUint32(8) : tfdt.getUint32(4);
    let length = 0;
    const traf = [...boxes(moof, 8)].find(b => b.type === 'traf');
    for (const box of boxes(moof, traf.body, traf.end)) {
      if (box.type !== 'trun') continue;
      const v = new DataView(moof.buffer, moof.byteOffset + box.body, box.end - box.body), f = v.getUint32(0) & 0xffffff, count = v.getUint32(4);
      if (!(f & 0x100)) { length += each * count; continue; }
      const stride = 4 * [0x100, 0x200, 0x400, 0x800].filter(bit => f & bit).length;
      for (let i = 0, p = 8 + (f & 1 ? 4 : 0) + (f & 4 ? 4 : 0); i < count; i++, p += stride) length += v.getUint32(p);
    }
    return { start: start / init.timescale, length: length / init.timescale };
  }

  // 1本の音の流れ。ページは好きな所で区切って渡してくるので、つなぎ直して1切れずつにする。
  class Track {
    constructor() { this.pieces = []; this.init = null; this.reset(); }
    reset() { this.rest = new Uint8Array(0); this.moof = null; }
    append(data, offset) {
      const all = new Uint8Array(this.rest.length + data.length);
      all.set(this.rest); all.set(data, this.rest.length);
      let used = 0;
      for (const box of boxes(all)) {
        if (!box.whole) break;
        used = box.end;
        const bytes = all.slice(box.from, box.end);
        if (box.type === 'moov') this.init = readInit(bytes);
        else if (box.type === 'moof') this.moof = bytes;
        else if (box.type === 'mdat' && this.moof && this.init) { this.add(bytes, offset); this.moof = null; }
      }
      this.rest = all.slice(used);
    }
    add(mdat, offset) {
      const { start, length } = readTiming(this.moof, this.init), from = start + offset, to = from + length;
      this.remove(from + 0.005, to - 0.005); // 同じ所が届き直したら入れ替える
      this.pieces.push({ from, to, init: this.init, parts: [this.moof, mdat], sound: null });
      this.pieces.sort((a, b) => a.from - b.from);
    }
    remove(from, to) { this.pieces = this.pieces.filter(p => p.to <= from || p.from >= to); }
    at(time) { return this.pieces.find(p => time >= p.from && time < p.to); }
  }

  const tracks = new WeakMap();       // SourceBuffer → Track
  const tracksOf = new WeakMap();     // MediaSource → [Track]
  const sourceOfURL = new Map();      // blob: の URL → MediaSource
  let lastError = null;
  const note = error => { lastError = String(error); console.warn('keyShift', error); };
  const safely = f => { try { f(); } catch (error) { note(error); } };

  const MediaSourceClass = globalThis.ManagedMediaSource ?? globalThis.MediaSource;
  if (MediaSourceClass) {
    const isAudio = type => /^\s*audio\//i.test(type);
    // こちらで読める形式(AAC)の音を、ページに選んでもらう
    const support = owner(MediaSourceClass, 'isTypeSupported'), isTypeSupported = support.isTypeSupported;
    support.isTypeSupported = function (type) {
      return (!isAudio(type) || /mp4a\.40/i.test(type)) && isTypeSupported.call(this, type);
    };
    const proto = owner(MediaSourceClass.prototype, 'addSourceBuffer'), addSourceBuffer = proto.addSourceBuffer;
    proto.addSourceBuffer = function (type) {
      const buffer = addSourceBuffer.call(this, type);
      if (isAudio(type)) {
        wrapBuffer(buffer);
        const track = new Track();
        tracks.set(buffer, track);
        tracksOf.set(this, [...(tracksOf.get(this) ?? []), track]);
      }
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
      if (tracksOf.has(object) || object instanceof MediaSourceClass) sourceOfURL.set(url, object);
      return url;
    };
    // URL を無効にしても再生は続くので、対応は動画が別の URL に移るまで覚えておく
    URL.revokeObjectURL = function (url) {
      if (![...document.querySelectorAll('video')].some(v => v.src === url)) sourceOfURL.delete(url);
      return revokeObjectURL.call(this, url);
    };
  }
  const trackOf = video => {
    const source = video.srcObject ?? sourceOfURL.get(video.currentSrc || video.src);
    return source && tracksOf.get(source)?.find(t => t.pieces.length > 0);
  };

  // ---- 2. 動画の元の音を消す(ページの消音ボタンの表示は変えない) ----

  const muted = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'muted');
  const silenced = new Map(); // 動画 → ページから見た消音の状態
  Object.defineProperty(HTMLMediaElement.prototype, 'muted', {
    ...muted,
    get() { return silenced.has(this) ? silenced.get(this) : muted.get.call(this); },
    set(value) {
      if (!silenced.has(this)) { muted.set.call(this, value); return; }
      silenced.set(this, Boolean(value));
      if (master) master.gain.value = value ? 0 : 1;
      this.dispatchEvent(new Event('volumechange'));
    },
  });
  addEventListener('volumechange', event => { // こちらで消したことによる知らせは、ページに見せない
    if (event.isTrusted && silenced.has(event.target)) event.stopImmediatePropagation();
  }, true);
  function silence(video) {
    if (silenced.has(video)) return;
    silenced.set(video, muted.get.call(video));
    master.gain.value = silenced.get(video) ? 0 : 1;
    muted.set.call(video, true);
  }
  function unsilence(video) {
    if (!silenced.has(video)) return;
    const was = silenced.get(video);
    silenced.delete(video);
    muted.set.call(video, was);
  }

  // ---- 3. キーを変えた音を先に作り、動画に合わせて鳴らす ----

  let semitones = 0, plan = STEADY, timer = null, context = null, master = null, run = null, waitingSince = null, reported = null, busy = false;

  const report = state => { if (reported !== state) { reported = state; tell(state); } };

  function prepareContext() {
    if (navigator.audioSession) navigator.audioSession.type = 'playback'; // 消音スイッチが入っていても鳴らす
    context = new AudioContext({ sampleRate: 44100, latencyHint: 'playback' });
    master = new GainNode(context);
    master.connect(context.destination);
  }

  // MP4 だと名乗る先頭の箱(ftyp)。これがないと、iPhone は音の波に戻せない
  const FTYP = Uint8Array.from('\0\0\0\x1cftypiso5\0\0\x02\0iso5iso6mp41', c => c.charCodeAt(0));

  const toWave = async (audio, init, parts) => audio.decodeAudioData(await new Blob([FTYP, init.data, ...parts]).arrayBuffer());

  // 波に戻す部品は、初めて使うときだけ起動に時間がかかる。再生が始まったら、キーを変える前に1度だけ動かしておく
  let isWarm = null; // null: まだ、false: 途中、true: 済んだ
  function warmUp({ pieces: [piece] }) {
    if (isWarm !== null) return;
    isWarm = false;
    toWave(new OfflineAudioContext(2, 1, 44100), piece.init, piece.parts).catch(note).finally(() => { isWarm = true; });
  }

  // 1切れを音の波に戻す。つなぎ目が切れないよう、1つ前の切れ端と続けて戻し、終わりの位置でそろえる。
  function decode(track, piece) {
    piece.sound ??= (async () => {
      const before = track.pieces.find(p => p !== piece && p.init === piece.init && Math.abs(p.to - piece.from) < 0.01);
      const buffer = await toWave(context, piece.init, [...(before?.parts ?? []), ...piece.parts]);
      piece.ready = {
        end: Math.round(piece.to * context.sampleRate), length: buffer.length,
        left: buffer.getChannelData(0), right: buffer.getChannelData(buffer.numberOfChannels > 1 ? 1 : 0),
      };
    })();
    return piece.sound;
  }

  // 6 秒先までの分を、1つずつ波に戻しておく。鳴らし始めるのを遅らせないよう、終わるのは待たない。
  let decodingNext = false;
  function decodeNext(track, now) {
    const piece = !decodingNext && track.pieces.find(p => !p.sound && p.to > now && p.from < now + 6);
    if (!piece) return;
    decodingNext = true;
    decode(track, piece).catch(note).finally(() => { decodingNext = false; });
  }

  // [from, from + count) の音をつないで返す。まだ届いていない所があれば null。
  function read(track, from, count) {
    const left = new Float32Array(count), right = new Float32Array(count), rate = context.sampleRate;
    for (let done = 0; done < count;) {
      const at = from + done;
      if (at < 0) { done += Math.min(-at, count - done); continue; }
      const piece = track.at((at + 0.5) / rate);
      if (!piece) {
        const next = track.pieces.find(p => p.from > at / rate); // 曲の頭や切れ目のごく短い隙間は、無音として扱う
        if (!next || next.from - at / rate > 0.1) return null;
        done += Math.min(Math.max(Math.round(next.from * rate) - at, 1), count - done);
        continue;
      }
      if (!piece.ready) return null;
      const { end, length, left: l, right: r } = piece.ready, n = Math.min(Math.max(end - at, 1), count - done), skip = length - (end - at);
      const lead = Math.max(-skip, 0); // 頭の、戻しきれなかった分
      if (lead < n) {
        left.set(l.subarray(skip + lead, skip + n), done + lead);
        right.set(r.subarray(skip + lead, skip + n), done + lead);
      }
      done += n;
    }
    return { left, right };
  }

  // 動画のいまの位置に合わせて、音量 0 のまま鳴らし始める用意をする。聞こえるようにするのは fadeIn。
  function begin(video, track) {
    const sampleRate = context.sampleRate, rate = video.playbackRate, delay = 0.08;
    const shifter = new PitchShifter(sampleRate);
    shifter.setSemitones(semitones - 12 * Math.log2(rate)); // 再生速度を変えて鳴らすぶんの高さを、先に打ち消しておく
    shifter.reset();
    const latency = Math.round(shifter.latency), warm = shifter.N;
    const startAt = Math.ceil((context.currentTime + delay) * sampleRate) / sampleRate;
    const heard = context.outputLatency || 0; // Bluetooth などで遅れて聞こえる分だけ、先を鳴らす
    const first = Math.round((video.currentTime + (startAt - context.currentTime + heard) * rate) * sampleRate);
    // 音の高さを変える部品は少し遅れて音を出すので、その分だけ手前から通して、最初を捨てる
    const lead = read(track, first - warm, warm + latency);
    if (!lead) return null;
    const waste = new Float32Array(warm + latency);
    shifter.process(lead.left, lead.right, waste, new Float32Array(waste.length), waste.length);
    const gain = new GainNode(context, { gain: 0 });
    gain.connect(master);
    // 元の音を 速さ(%)× size サンプルずつ使うと、鳴らす長さがちょうど 100 × size サンプルになり、つなぎ目がずれない
    const chunk = Math.round(rate * 100) * plan.size;
    return { video, track, semitones, plan, chunk, rate, shifter, gain, startAt, first, heard, readFrom: first + latency, made: 0, sources: new Set() };
  }

  // いまから予約しても確実に間に合う、一番早い時刻(時計は baseLatency くらいずつ飛び飛びに進む)
  const soon = () => context.currentTime + (context.baseLatency || 0) + 0.01;

  // 決めた長さ(ahead)になるまで作り足す。作れなければ false。
  function extend(run) {
    const { sampleRate } = context, { chunk } = run, length = chunk / run.rate / sampleRate;
    while (run.startAt + run.made * length < context.currentTime + run.plan.ahead) {
      const sound = read(run.track, run.readFrom, chunk);
      if (!sound) return false;
      const buffer = new AudioBuffer({ length: chunk, numberOfChannels: 2, sampleRate });
      run.shifter.process(sound.left, sound.right, buffer.getChannelData(0), buffer.getChannelData(1), chunk);
      const source = new AudioBufferSourceNode(context, { buffer, playbackRate: run.rate });
      source.connect(run.gain);
      // 作るのに時間がかかって遅れたときは、その分だけ途中から鳴らす(次の音と重ならず、動画ともずれない)
      const when = run.startAt + run.made * length, late = Math.max(soon() - when, 0);
      if (late < length) {
        source.start(when + late, late * run.rate);
        source.stop(when + length); // 鳴り始めが少し遅れても、次の音が始まる時刻で必ず止める
        run.sources.add(source);
      }
      source.onended = () => { source.disconnect(); run.sources.delete(source); };
      run.readFrom += chunk;
      run.made++;
    }
    return true;
  }

  // 用意ができた音を聞こえるようにする。聞こえ始める時刻を返す。
  function fadeIn(run) {
    const at = Math.max(run.startAt, soon());
    run.gain.gain.setValueAtTime(0, at);
    run.gain.gain.linearRampToValueAtTime(1, at + FADE);
    return at;
  }

  function end(old, at) {
    if (!old) return; // 初めて再生するまでは、音の出口(context)もまだない
    at ??= context.currentTime;
    old.gain.gain.cancelScheduledValues(at);
    old.gain.gain.setValueAtTime(1, at);
    old.gain.gain.linearRampToValueAtTime(0, at + FADE);
    for (const source of old.sources) source.stop(at + FADE);
    setTimeout(() => old.gain.disconnect(), (at + FADE - context.currentTime) * 1000 + 200);
  }

  // 用意した音が動画の位置からどれだけずれているか(秒)
  const drift = run => (run.first / context.sampleRate + (context.currentTime - run.heard - run.startAt) * run.rate) - run.video.currentTime;
  const playedOut = run => run.startAt + run.made * run.chunk / run.rate / context.sampleRate < context.currentTime + 0.05;

  function rest(video) { // 元の音に戻す
    end(run);
    run = null;
    if (video) unsilence(video);
  }

  // 位置を移したときや止めたときは、鳴っている音をすぐ止める(元の音は消したまま、続きの用意ができるのを待つ)
  for (const name of ['seeking', 'pause']) {
    document.addEventListener(name, event => { if (run?.video === event.target) { end(run); run = null; } }, true);
  }

  // いまの音を作り直す必要があるか
  const isStale = (run, video, track) => run.video !== video || run.track !== track || run.plan !== plan || run.rate !== video.playbackRate
    || (plan === STEADY && run.semitones !== semitones)
    || (context.currentTime > run.startAt && Math.abs(drift(run)) > MAX_DRIFT) || playedOut(run);

  async function tick() {
    const video = [...document.querySelectorAll('video')].find(v => !v.paused && !v.ended);
    for (const other of [...silenced.keys()]) if (other !== video && !other.paused) unsilence(other);
    const isOriginal = (semitones === 0 && plan === STEADY) || document.querySelector('.ad-showing');
    if (isOriginal) {
      if (run || silenced.size) { rest(); [...silenced.keys()].forEach(unsilence); }
      waitingSince = null;
      const track = video && trackOf(video);
      if (track) warmUp(track);
      return;
    }
    if (!video || video.seeking || video.readyState < 3) { end(run); run = null; waitingSince = null; return; }
    if (!context) prepareContext();
    if (context.state !== 'running') { context.resume(); }

    const track = trackOf(video);
    if (track) {
      const mustWait = !run || isStale(run, video, track); // 鳴っている間は、待たずに作り足しを続ける
      for (const piece of track.pieces) {
        const now = video.currentTime; // 待っている間にも動画は進む
        if (piece.to <= now - 1 || piece.from >= now + 6) { piece.sound = null; piece.ready = null; } // 使わない所の波は捨てる
        else if (mustWait && piece.to > now - 0.2 && piece.from < now + NEAR * Math.max(video.playbackRate, 1)) await decode(track, piece);
      }
      decodeNext(track, video.currentTime);
    }
    if (video.paused || video.seeking) return; // 待っている間に止まった
    if (run && isStale(run, video, track)) {
      const next = track && context.state === 'running' && begin(video, track);
      if (next && (extend(next) || next.made > 0)) { end(run, fadeIn(next)); run = next; silence(video); }
      else rest(video);
    } else if (!run && track && context.state === 'running') {
      const next = begin(video, track);
      if (next && (extend(next) || next.made > 0)) {
        run = next;
        setTimeout(() => { if (run === next) silence(video); }, (fadeIn(next) - context.currentTime) * 1000);
      }
    } else if (run) extend(run);

    if (run) { waitingSince = null; report('active'); return; }
    waitingSince ??= performance.now();
    if (performance.now() - waitingSince > 4000) { unsilence(video); report('failed'); }
  }

  async function safeTick() {
    if (busy) return;
    busy = true;
    try { await tick(); }
    catch (error) { note(error); if (context) rest(run?.video); [...silenced.keys()].forEach(unsilence); report('failed'); }
    busy = false;
  }
  function change(value, next) {
    semitones = value;
    if (plan !== next || !timer) {
      plan = next;
      clearInterval(timer);
      timer = setInterval(safeTick, plan.every);
    }
    // 動かしている間は、鳴っている音の高さをそのまま変える
    if (plan === SLIDING && run?.plan === SLIDING) run.shifter.setSemitones(semitones - 12 * Math.log2(run.rate));
    safeTick();
  }
  change(0, STEADY);

  globalThis.keyShift = {
    set(value) { reported = null; change(value, STEADY); },
    slide(value) { change(value, SLIDING); },
    get drift() { return run ? drift(run) : null; },
    get output() { return master; },
    // うまく動かないときに原因を探すための情報
    get status() {
      const video = document.querySelector('video'), track = video && trackOf(video);
      return {
        context: context && `${context.state} ${context.sampleRate}Hz ${context.currentTime}`,
        video: video && `readyState=${video.readyState} paused=${video.paused} seeking=${video.seeking} time=${video.currentTime} rate=${video.playbackRate}`,
        pieces: track?.pieces.length ?? null, decoded: track?.pieces.filter(p => p.ready).length ?? null,
        sources: sourceOfURL.size, running: Boolean(run), warm: isWarm === true, lastError,
      };
    },
  };
  tell('ready');
})();
