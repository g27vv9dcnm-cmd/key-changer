// 1つのファイル(mp4・m4a・mp3 など)や HLS の一覧から、音の切れの一覧(Pieces)を作る。
// 切れのデータは、鳴らす少し前に、必要な所だけを取りに行く。

// 通信して取ってくる切れの一覧
class FarPieces extends Pieces {
  get isLoading() { return RemoteFile.waiting > 0; }
  // 要るときになってから頼むと、返事が 1 回だけ 1 秒ほど遅れただけで、間に合わずに音が途切れる。
  // 返すのは、届いたら終わる約束。先に頼んだ分に失敗しても、ここでは何もしない。使うときに、もう一度頼む
  fetchNext(piece) {
    const next = this.pieces[this.pieces.indexOf(piece) + 1];
    return next && !next.sound ? this.fetch(next) : null;
  }
  // 切れのデータを取りに行き、すぐ使えるように覚えておく
  async fetch(piece) {}
}

const letters = (data, from, count) => String.fromCharCode(...data.subarray(from, from + count));

// count 個並んだ音の1つ1つを、2 秒ずつの切れにまとめる。time(i) は i 番目の始まり(秒)
function cut(count, time) {
  const pieces = [];
  for (let first = 0; first < count;) {
    let last = first + 1;
    while (last < count && time(last) < time(first) + 2) last++;
    pieces.push({ from: time(first), to: time(last), first, last });
    first = last;
  }
  return pieces;
}

async function openTrack(url, media) {
  if (media.duration === Infinity) throw new Refusal('live', '終わりがありません'); // ラジオなど。取りに行くと、いつまでも終わらない
  const file = new RemoteFile(url), head = await file.read(0, 65536);
  if (['ftyp', 'styp', 'moov', 'mdat', 'free', 'skip', 'wide'].includes(letters(head, 4, 4))) return openMp4(file);
  const text = new TextDecoder().decode(head.subarray(0, 64)).trimStart();
  if (text.startsWith('#EXTM3U')) return openHls(file, media);
  return await openMp3(file) ?? openWhole(file, media);
}

// ---- mp4・m4a ----

async function openMp4(file) {
  let moov = null;
  for (let at = 0; at < file.size && !moov;) { // 中身の表(moov)は、前にあることも後ろにあることもある
    const head = await file.read(at, at + 16);
    if (head.length < 8) break;
    const [box] = boxes(head), size = new DataView(head.buffer).getUint32(0) === 0 ? file.size - at : box.end;
    if (box.type === 'moov') moov = await file.read(at, at + size);
    at += size;
  }
  const init = moov && readInit(moov);
  if (!init) throw new Refusal('failed', 'MP4 の中に音がありません');
  if (init.isFragmented) { // 細切れを1つのファイルにつないだもの
    const track = new Track();
    track.append(await file.readAll());
    return track;
  }
  const mvhd = find(moov, ['moov', 'mvhd']);
  return new SampleTrack(file, init, mvhd.getUint32(mvhd.getUint8(0) === 1 ? 20 : 12));
}

class SampleTrack extends FarPieces {
  constructor(file, init, movieScale) {
    super();
    const table = name => find(init.trak, ['trak', 'mdia', 'minf', 'stbl', name]);
    const stsz = table('stsz'), same = stsz.getUint32(4), count = stsz.getUint32(8);
    if (count > 3e6) throw new Refusal('failed', '音の数が多すぎます');
    const sizes = Uint32Array.from({ length: count }, (_, i) => same || stsz.getUint32(12 + i * 4));
    // それぞれの始まりの時刻
    const ticks = new Float64Array(count + 1), stts = table('stts');
    for (let run = 0, i = 0; run < stts.getUint32(4); run++) {
      for (let n = stts.getUint32(8 + run * 8); n > 0 && i < count; n--, i++) ticks[i + 1] = ticks[i] + stts.getUint32(12 + run * 8);
    }
    const [, , last] = wholeLast(init, [ticks[1], ticks[2] - ticks[1], ticks[count] - ticks[count - 1]]);
    ticks[count] = ticks[count - 1] + last;
    // それぞれの、ファイルの中の場所
    const places = new Float64Array(count), stsc = table('stsc'), stco = table('stco'), co64 = table('co64');
    const chunk = i => stco ? stco.getUint32(8 + i * 4) : co64.getUint32(8 + i * 8) * 2 ** 32 + co64.getUint32(12 + i * 8);
    for (let c = 0, run = 0, i = 0; c < (stco ?? co64).getUint32(4) && i < count; c++) {
      while (run + 1 < stsc.getUint32(4) && stsc.getUint32(8 + (run + 1) * 12) <= c + 1) run++;
      for (let n = stsc.getUint32(12 + run * 12), at = chunk(c); n > 0 && i < count; n--, i++) { places[i] = at; at += sizes[i]; }
    }
    // 頭の余分な所を飛ばす印(edit list)
    let shift = 0;
    const elst = find(init.trak, ['trak', 'edts', 'elst']);
    if (elst) {
      const wide = elst.getUint8(0) === 1;
      for (let i = 0; i < elst.getUint32(4); i++) {
        const at = 8 + i * (wide ? 20 : 12), length = wide ? Number(elst.getBigUint64(at)) : elst.getUint32(at);
        const start = wide ? Number(elst.getBigInt64(at + 8)) : elst.getInt32(at + 4);
        if (start >= 0) { shift -= start / init.timescale; break; }
        shift += length / movieScale;
      }
    }
    Object.assign(this, { file, init, sizes, ticks, places });
    this.pieces = cut(count, i => ticks[i] / init.timescale + shift);
    file.ahead = sizes.reduce((sum, s) => sum + s, 0) > file.size / 2 ? 8 : 1; // ほとんどが音なら、先の分もまとめて取る
  }
  async fetch({ first, last }) {
    const runs = []; // 続いている所は、まとめて取る
    for (let i = Math.max(first - LEAD, 0); i < last; i++) {
      if (runs.at(-1)?.[1] === this.places[i]) runs.at(-1)[1] += this.sizes[i];
      else runs.push([this.places[i], this.places[i] + this.sizes[i]]);
    }
    return join(await Promise.all(runs.map(([from, to]) => this.file.read(from, to))));
  }
  async encoded(piece) {
    const first = Math.max(piece.first - LEAD, 0), last = piece.last, bytes = await this.fetch(piece);
    const durations = Array.from({ length: last - first }, (_, i) => this.ticks[first + i + 1] - this.ticks[first + i]);
    return pack(this.init, [{ sizes: this.sizes.subarray(first, last), durations, bytes }]);
  }
}

// ---- mp3 ----

const KBPS = [[8, 16, 24, 32, 40, 48, 56, 64, 80, 96, 112, 128, 144, 160], [32, 40, 48, 56, 64, 80, 96, 112, 128, 160, 192, 224, 256, 320]];
// at にある1つ分の頭を読む。mp3 の頭でなければ null
function mp3Frame(data, at) {
  if (at + 4 > data.length || data[at] !== 0xff || (data[at + 1] & 0xe6) !== 0xe2) return null;
  const version = data[at + 1] >> 3 & 3, kbps = KBPS[version === 3 ? 1 : 0][(data[at + 2] >> 4) - 1], index = data[at + 2] >> 2 & 3;
  if (version === 1 || !kbps || index === 3) return null;
  const rate = [44100, 48000, 32000][index] / (version === 3 ? 1 : version === 2 ? 2 : 4), samples = version === 3 ? 1152 : 576;
  const exact = samples / 8 * kbps * 1000 / rate; // 端数のある長さ。端数は、ときどき1バイト足して合わせてある
  return { size: Math.floor(exact) + (data[at + 2] >> 1 & 1), exact, kbps, rate, samples, side: version === 3 ? (data[at + 3] >> 6 === 3 ? 17 : 32) : (data[at + 3] >> 6 === 3 ? 9 : 17) };
}
// iPhone は、mp3 を波に戻すとき、頭の 529 サンプルを切り落とし、その分だけ終わりを無音にする。
// 終わりが無音にならないように、mp3 の切れには、すぐ後ろの1つも余分に付けておく。
// count は、曲の頭から数えて、実際に何個目までを入れたか。ファイルの終わりに曲名などが付いていると、計算した数より少ないことがある。
function settle(piece, count, frame) {
  const end = count * frame.samples / frame.rate;
  piece.to = Math.max(Math.min(piece.to, end), piece.from);
  piece.extra = end - piece.to;
}
// 続けて3つ並んでいる所を探す
function mp3Start(data, from = 0, until = data.length) {
  for (let at = from; at < until; at++) {
    const one = mp3Frame(data, at), two = one && mp3Frame(data, at + one.size);
    if (two && two.rate === one.rate && (at + one.size + two.size + 4 > data.length || mp3Frame(data, at + one.size + two.size))) return at;
  }
  return -1;
}

async function openMp3(file) {
  const id3 = await file.read(0, 10);
  const skip = letters(id3, 0, 3) === 'ID3' ? 10 + (id3[6] << 21 | id3[7] << 14 | id3[8] << 7 | id3[9]) : 0; // 曲名や絵
  const head = await file.read(skip, skip + 65536), at = mp3Start(head, 0, 8192);
  if (at < 0) return null;
  let start = skip + at;
  const frame = mp3Frame(head, at), mark = letters(head, at + 4 + frame.side, 4), isVbri = letters(head, at + 36, 4) === 'VBRI';
  if (mark === 'Xing' || mark === 'Info' || isVbri) start += frame.size; // 最初の1つは、音ではなく説明
  let isSteady = mark === 'Info';
  if (!isSteady && mark !== 'Xing' && !isVbri) {
    isSteady = true;
    for (let i = 0, p = at, f; i < 100 && (f = mp3Frame(head, p)); i++, p += f.size) if (f.kbps !== frame.kbps) isSteady = false;
  }
  return isSteady ? new SteadyMp3(file, start, frame) : new VaryingMp3(await file.readAll(), start, frame);
}

// 1秒あたりの大きさが一定の mp3。何番目がどこにあるかを計算できるので、必要な所だけを取る
class SteadyMp3 extends FarPieces {
  constructor(file, start, frame) {
    const count = Math.floor((file.size - start) / frame.exact);
    super(cut(count, i => i * frame.samples / frame.rate));
    Object.assign(this, { file, start, frame, count });
    file.ahead = 8;
  }
  range(piece) { return { first: Math.max(piece.first - LEAD, 0), last: Math.min(piece.last + 1, this.count) }; }
  async fetch(piece) {
    const { first, last } = this.range(piece), from = Math.max(this.start + Math.floor(first * this.frame.exact) - 1, this.start);
    return this.file.read(from, this.start + Math.ceil(last * this.frame.exact) + 1);
  }
  async encoded(piece) {
    const { first, last } = this.range(piece), data = await this.fetch(piece);
    const at = mp3Start(data, 0, this.frame.exact);
    if (at < 0) {
      if (first === 0) throw new Error('mp3 の切れ目が見つかりません');
      settle(piece, first, this.frame);
      return null; // 曲はもう終わっていて、曲名などの情報しかない
    }
    let end = at, count = first;
    for (let f; count < last && (f = mp3Frame(data, end)) && end + f.size <= data.length; count++) end += f.size;
    settle(piece, count, this.frame);
    return data.slice(at, end);
  }
}

// 1秒あたりの大きさが変わる mp3。初めから順に数えないと場所が分からないので、丸ごと取る
class VaryingMp3 extends Pieces {
  constructor(data, start, frame) {
    const places = [];
    let at = start;
    for (let f; (f = mp3Frame(data, at)) && at + f.size <= data.length; at += f.size) places.push(at);
    super(cut(places.length, i => i * frame.samples / frame.rate));
    Object.assign(this, { data, frame, places: [...places, at], isAtHand: true });
  }
  async encoded(piece) {
    const last = Math.min(piece.last + 1, this.places.length - 1);
    settle(piece, last, this.frame);
    return this.data.slice(this.places[Math.max(piece.first - LEAD, 0)], this.places[last]);
  }
}

// ---- そのほか(wav・flac など)は、丸ごと波に戻す ----

async function openWhole(file, media) {
  if (media.duration > 900) throw new Refusal('failed', `長すぎます(${Math.round(media.duration)} 秒)`);
  const data = await file.readAll(), track = new FarPieces([{ from: 0, to: media.duration, isWhole: true }]);
  track.encoded = async () => data.slice();
  return track;
}

// ---- HLS(短いファイルを並べた一覧) ----

const attributes = line => Object.fromEntries([...line.matchAll(/([A-Z0-9-]+)=("[^"]*"|[^,]*)/g)].map(([, name, value]) => [name, value.replace(/"/g, '')]));
const readText = async url => new TextDecoder().decode(await new RemoteFile(url).readAll());

async function openHls(file, media) {
  let url = file.url, text = new TextDecoder().decode(await file.readAll());
  if (text.includes('#EXT-X-STREAM-INF')) { url = chooseStream(text, url, media); text = await readText(url); }
  const pieces = readPlaylist(text, url);
  if (!/#EXT-X-ENDLIST/.test(text)) throw new Refusal('live', '生放送です');
  if (!pieces.length) throw new Refusal('failed', 'HLS の一覧に中身がありません');
  return new HlsTrack(pieces);
}

// 画質ごとの一覧から、音を取るものを選ぶ。音はどれも同じなので、小さめの画質にする
function chooseStream(text, url, media) {
  const lines = text.split(/\r?\n/).map(line => line.trim()), streams = [], sounds = [];
  lines.forEach((line, i) => {
    if (line.startsWith('#EXT-X-STREAM-INF:')) streams.push({ ...attributes(line), url: lines.slice(i + 1).find(l => l && !l.startsWith('#')) });
    else if (line.startsWith('#EXT-X-MEDIA:')) sounds.push(attributes(line));
  });
  const good = streams.filter(s => s.url && (s.AUDIO || !s.CODECS || /mp4a|[ae]c-3/.test(s.CODECS))).sort((a, b) => a.BANDWIDTH - b.BANDWIDTH);
  const stream = good.find(s => s.BANDWIDTH >= 500000) ?? good.at(-1);
  if (!stream) throw new Refusal('failed', 'HLS の中に、変えられる音がありません');
  const group = sounds.filter(s => s.TYPE === 'AUDIO' && s['GROUP-ID'] === stream.AUDIO), chosen = [...media.audioTracks ?? []].find(t => t.enabled);
  const sound = group.find(s => chosen && s.NAME === chosen.label) ?? group.find(s => s.DEFAULT === 'YES') ?? group[0];
  return new URL(sound?.URI ?? stream.url, url).href;
}

function readPlaylist(text, url) {
  const pieces = [], range = (value, after) => { const [length, from] = value.split('@').map(Number); return [from ?? after, (from ?? after) + length]; };
  let time = 0, length = 0, bytes = null, map = null, key = null, group = 0, number = Number(/#EXT-X-MEDIA-SEQUENCE:(\d+)/.exec(text)?.[1] ?? 0);
  for (const line of text.split(/\r?\n/).map(line => line.trim())) {
    if (line.startsWith('#EXTINF:')) length = parseFloat(line.slice(8));
    else if (line.startsWith('#EXT-X-BYTERANGE:')) bytes = range(line.slice(17), pieces.at(-1)?.bytes?.[1] ?? 0);
    else if (line.startsWith('#EXT-X-DISCONTINUITY') && !line.includes('SEQUENCE')) group++;
    else if (line.startsWith('#EXT-X-MAP:')) {
      const a = attributes(line);
      map = { url: new URL(a.URI, url).href, bytes: a.BYTERANGE ? range(a.BYTERANGE, 0) : null };
    } else if (line.startsWith('#EXT-X-KEY:')) {
      const a = attributes(line);
      if (a.METHOD !== 'NONE' && (a.METHOD !== 'AES-128' || (a.KEYFORMAT ?? 'identity') !== 'identity')) throw new Refusal('protected', 'コピー防止が付いています');
      key = a.METHOD === 'NONE' ? null : { url: new URL(a.URI, url).href, iv: a.IV };
    } else if (line && !line.startsWith('#')) {
      pieces.push({ from: time, to: time + length, url: new URL(line, url).href, bytes, map, key, group, number: number++ });
      time += length;
      bytes = null;
    }
  }
  return pieces;
}

class HlsTrack extends FarPieces {
  constructor(pieces) {
    super(pieces);
    this.maps = new Map();
    this.keys = new Map();
    this.starts = new Map(); // つながった一続き(group)ごとの、時計の始まり
    this.coming = null;      // 先に取りに行った切れと、そのデータ。1 つだけ覚えておく
  }

  async fetch(piece) {
    const coming = this.coming?.piece === piece ? this.coming : this.coming = { piece, data: this.data(piece) };
    try { await coming.data; } catch (error) { if (this.coming === coming) this.coming = null; throw error; }
  }
  // 先に取りに行ってあれば、それを使う
  take(piece) {
    const { coming } = this;
    if (coming?.piece !== piece) return this.data(piece);
    this.coming = null;
    return coming.data;
  }

  async data({ url, bytes, key, number }) {
    const file = new RemoteFile(url), data = bytes ? await file.read(...bytes) : await file.readAll();
    if (!key) return data;
    if (!this.keys.has(key.url)) this.keys.set(key.url, new RemoteFile(key.url).readAll().then(k => crypto.subtle.importKey('raw', k, 'AES-CBC', false, ['decrypt'])));
    const hex = (key.iv?.replace(/^0x/i, '') ?? number.toString(16)).padStart(32, '0');
    const iv = Uint8Array.from(hex.match(/../g), h => parseInt(h, 16));
    return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-CBC', iv }, await this.keys.get(key.url), data));
  }

  // 1つ分を取ってきて、音だけを取り出す。
  // { first: いちばん早い時刻, from, to(その中の時計で), kind: 音の種類, tail: 次の切れの前に付ける終わりの所, encode(前の切れの tail) }
  async open(piece) {
    if (piece.map) {
      const name = JSON.stringify(piece.map);
      if (!this.maps.has(name)) this.maps.set(name, this.data({ ...piece.map, key: null }).then(data => { const track = new Track(); track.append(data); return track.init; }));
      return readMp4Segment(await this.maps.get(name), await this.take(piece));
    }
    return readSegment(await this.take(piece));
  }

  async encoded(piece) {
    const opening = this.open(piece);
    if (!this.starts.has(piece.group)) { // 時計の始まりは、いっしょに調べる(順に頼むと、途中から鳴らし始めるときに、2 回分待つことになる)
      const first = this.pieces.find(p => p.group === piece.group);
      this.starts.set(piece.group, (first === piece ? opening : this.open(first)).then(s => first.from - s.first));
      this.starts.get(piece.group).catch(() => this.starts.delete(piece.group));
    }
    const sound = await opening;
    // 一覧に書かれた長さはおおよそなので、中の時計で正しい時刻に直す
    const from = sound.from + await this.starts.get(piece.group), length = sound.to - sound.from;
    if (Math.abs(from - piece.from) < 2) piece.from = from;
    piece.to = piece.from + length;
    piece.tail = sound.tail;
    piece.kind = sound.kind;
    const place = this.pieces.indexOf(piece), before = this.pieces[place - 1], tail = before?.kind === sound.kind ? before.tail : null;
    piece.isBare = Boolean(before) && !tail;
    this.redo(this.pieces[place + 1]);
    if (sound.margin) { // mp3 の終わりの無音になる所は、次の切れが頭に付けた余分のほうを使う
      if (tail) piece.from -= sound.margin;
      piece.extra = this.pieces[place + 1]?.group === piece.group ? sound.margin : 0;
      piece.to -= piece.extra;
    }
    return sound.encode(tail);
  }
}

function readMp4Segment(init, data) {
  const track = new Track(init);
  track.append(data);
  if (!track.pieces.length) throw new Refusal('failed', 'HLS の中に音がありません');
  const [first] = track.pieces, last = track.pieces.at(-1);
  return { first: first.from, from: first.from, to: last.to, kind: track.init, tail: ending(last.data),
    encode: tail => pack(track.init, [...(tail ? [tail] : []), ...track.pieces.map(p => p.data)]) };
}

// ts か、音だけを並べたもの(頭に時刻の付いた aac・mp3)
function readSegment(data) {
  const { stream, pts, first } = data[0] === 0x47 ? readTs(data) : readPacked(data);
  const places = [];
  let at = 0, length = 0;
  while (at < stream.length && !soundFrame(stream, at)) at++;
  for (let f; (f = soundFrame(stream, at)) && at + f.size <= stream.length; at += f.size) { places.push(at); length += f.samples / f.rate; }
  if (!places.length) throw new Refusal('failed', 'HLS の中に、変えられる音がありません');
  const one = mp3Frame(stream, places[0]), margin = one ? one.samples / one.rate : 0;
  return { first, margin, from: pts, to: pts + length, kind: 'frames', tail: stream.slice(places.at(-LEAD) ?? places[0], at),
    encode: tail => join([tail ?? new Uint8Array(0), stream.subarray(places[0], at)]) };
}
// ADTS(頭の付いた AAC)か mp3 の、1つ分
function soundFrame(data, at) {
  if (at + 7 > data.length || data[at] !== 0xff) return null;
  if ((data[at + 1] & 0xf6) !== 0xf0) return mp3Frame(data, at);
  const rate = [96000, 88200, 64000, 48000, 44100, 32000, 24000, 22050, 16000, 12000, 11025, 8000, 7350][data[at + 2] >> 2 & 15];
  const size = (data[at + 3] & 3) << 11 | data[at + 4] << 3 | data[at + 5] >> 5;
  return rate && size > 7 ? { size, rate, samples: 1024 * ((data[at + 6] & 3) + 1) } : null;
}
function readPacked(data) {
  let at = 0, pts = 0;
  while (letters(data, at, 3) === 'ID3') {
    const size = 10 + (data[at + 6] << 21 | data[at + 7] << 14 | data[at + 8] << 7 | data[at + 9]);
    const name = 'com.apple.streaming.transportStreamTimestamp\0', place = letters(data, at, Math.min(size, 1024)).indexOf(name);
    if (place >= 0) pts = Number(new DataView(data.buffer, data.byteOffset + at + place + name.length, 8).getBigUint64(0)) / 90000;
    at += size;
  }
  return { stream: data.subarray(at), pts, first: pts };
}
function readTs(data) {
  const parts = [], firsts = new Map();
  let table = -1, sound = -1;
  for (let at = 0; at + 188 <= data.length; at += 188) {
    if (data[at] !== 0x47) throw new Error('ts の形が正しくありません');
    const id = (data[at + 1] & 31) << 8 | data[at + 2], isStart = data[at + 1] & 64, flags = data[at + 3] >> 4 & 3, end = at + 188;
    let p = at + 4 + (flags & 2 ? 1 + data[at + 4] : 0);
    if (!(flags & 1) || p >= end) continue;
    if (id === 0 && isStart) { // 番組の一覧
      p += 1 + data[p];
      for (let q = p + 8; q + 4 <= p + 3 + ((data[p + 1] & 15) << 8 | data[p + 2]) - 4; q += 4) if (data[q] << 8 | data[q + 1]) { table = (data[q + 2] & 31) << 8 | data[q + 3]; break; }
    } else if (id === table && isStart) { // 番組の中身
      p += 1 + data[p];
      const last = Math.min(p + 3 + ((data[p + 1] & 15) << 8 | data[p + 2]) - 4, end);
      for (let q = p + 12 + ((data[p + 10] & 15) << 8 | data[p + 11]); q + 5 <= last; q += 5 + ((data[q + 3] & 15) << 8 | data[q + 4])) {
        if (data[q] === 0xcf) throw new Refusal('protected', 'コピー防止が付いています');
        if (sound < 0 && [0x0f, 0x03, 0x04].includes(data[q])) sound = (data[q + 1] & 31) << 8 | data[q + 2];
      }
    } else if (id !== 0 && id !== table) {
      if (isStart && data[p] === 0 && data[p + 1] === 0 && data[p + 2] === 1) {
        if (data[p + 7] & 0x80 && !firsts.has(id)) firsts.set(id, ((data[p + 9] >> 1 & 7) * 2 ** 30 + (data[p + 10] << 22 | data[p + 11] >> 1 << 15 | data[p + 12] << 7 | data[p + 13] >> 1)) / 90000);
        p += 9 + data[p + 8];
      }
      if (id === sound) parts.push(data.subarray(p, end));
    }
  }
  if (!firsts.has(sound)) throw new Refusal('failed', 'HLS の中に、変えられる音がありません');
  return { stream: join(parts), pts: firsts.get(sound), first: Math.min(...firsts.values()) };
}
