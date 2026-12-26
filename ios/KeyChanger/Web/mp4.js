// MP4(動画や音声の入れ物)の中の「箱」を読み、音だけの細切れに組み直す。
// 細切れで届く動画(YouTube など)、1つのファイル、HLS のどれも、ここで同じ形の「切れ」にそろえる。

// 箱(box)を順に返す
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
// 箱の中の箱を順にたどり、中身を返す。なければ null
function find(data, path) {
  let from = 0, to = data.length, box;
  for (const type of path) {
    box = [...boxes(data, from, to)].find(b => b.type === type);
    if (!box) return null;
    [from, to] = [box.body, box.end];
  }
  return new DataView(data.buffer, data.byteOffset + from, to - from);
}

const join = parts => {
  const all = new Uint8Array(parts.reduce((sum, p) => sum + p.length, 0));
  let at = 0;
  for (const part of parts) { all.set(part, at); at += part.length; }
  return all;
};
const u32 = (...values) => { const view = new DataView(new ArrayBuffer(values.length * 4)); values.forEach((v, i) => view.setUint32(i * 4, v)); return new Uint8Array(view.buffer); };
const box = (type, ...parts) => join([u32(parts.reduce((sum, p) => sum + p.length, 8)), Uint8Array.from(type, c => c.charCodeAt(0)), ...parts]);

// MP4 だと名乗る先頭の箱(ftyp)。これがないと、iPhone は音の波に戻せない
const FTYP = box('ftyp', Uint8Array.from('iso5\0\0\x02\0iso5iso6mp41', c => c.charCodeAt(0)));

// moov(中身の説明)から、音の流れの説明を読む。映像と一緒なら、音だけの説明に組み直す。音がなければ null
function readInit(moov) {
  const traks = [...boxes(moov, 8)].filter(b => b.type === 'trak').map(b => moov.subarray(b.from, b.end));
  const trak = traks.find(t => { const hdlr = find(t, ['trak', 'mdia', 'hdlr']); return hdlr && hdlr.getUint32(8) === 0x736f756e; }); // 'soun'
  if (!trak) return null;
  const tkhd = find(trak, ['trak', 'tkhd']), mdhd = find(trak, ['trak', 'mdia', 'mdhd']);
  const id = tkhd.getUint32(tkhd.getUint8(0) === 1 ? 20 : 12), timescale = mdhd.getUint32(mdhd.getUint8(0) === 1 ? 20 : 12);
  const mvex = [...boxes(moov, 8)].find(b => b.type === 'mvex');
  const trex = mvex && [...boxes(moov, mvex.body, mvex.end)].filter(b => b.type === 'trex')
    .map(b => new DataView(moov.buffer, moov.byteOffset + b.body, b.end - b.body)).find(v => v.getUint32(4) === id);
  const isAlone = traks.length === 1 && Boolean(mvex);
  return { data: isAlone ? moov : audioInit(moov, trak, id), isAlone, id, timescale, trak, isFragmented: Boolean(mvex),
    sampleDuration: trex ? trex.getUint32(12) : 0, sampleSize: trex ? trex.getUint32(16) : 0 };
}
function audioInit(moov, trak, id) {
  const body = (data, path) => { const v = find(data, path); return new Uint8Array(v.buffer, v.byteOffset, v.byteLength); };
  const copy = path => box(path.at(-1), body(trak, path)), none = type => box(type, u32(0, 0));
  const inMinf = [...boxes(trak)][0] && ['smhd', 'dinf'].filter(type => find(trak, ['trak', 'mdia', 'minf', type]));
  return box('moov', box('mvhd', body(moov, ['moov', 'mvhd'])),
    box('trak', copy(['trak', 'tkhd']), box('mdia', copy(['trak', 'mdia', 'mdhd']), copy(['trak', 'mdia', 'hdlr']),
      box('minf', ...inMinf.map(type => copy(['trak', 'mdia', 'minf', type])),
        box('stbl', copy(['trak', 'mdia', 'minf', 'stbl', 'stsd']), none('stts'), none('stsc'), box('stsz', u32(0, 0, 0)), none('stco'))))),
    box('mvex', box('trex', u32(0, id, 1, 0, 0, 0))));
}

// 音の1つ1つ(sample)から、細切れを1つ作る。time は始まりの時刻(timescale の数で)
function fragment(init, time, sizes, durations, bytes) {
  const list = new Uint32Array(sizes.length * 2);
  sizes.forEach((size, i) => { list[i * 2] = durations[i]; list[i * 2 + 1] = size; });
  const moof = offset => box('moof', box('mfhd', u32(0, 1)), box('traf', box('tfhd', u32(0x020000, init.id)),
    box('tfdt', u32(0x01000000, Math.floor(time / 2 ** 32), time >>> 0)), box('trun', u32(0x301, sizes.length, offset), u32(...list))));
  return [moof(moof(0).length + 8), box('mdat', bytes)];
}

// 細切れ1つの、音の始まりと長さ(秒)。映像と一緒の細切れなら、音だけを抜き出した切れも作る。音がなければ null
function readFragment(moof, mdat, init) {
  for (const traf of boxes(moof, 8)) {
    if (traf.type !== 'traf') continue;
    const inside = [...boxes(moof, traf.body, traf.end)], view = b => new DataView(moof.buffer, moof.byteOffset + b.body, b.end - b.body);
    const tfhd = view(inside.find(b => b.type === 'tfhd'));
    if (tfhd.getUint32(4) !== init.id) continue;
    const flags = tfhd.getUint32(0) & 0xffffff, tfdt = view(inside.find(b => b.type === 'tfdt'));
    const start = tfdt.getUint8(0) === 1 ? tfdt.getUint32(4) * 2 ** 32 + tfdt.getUint32(8) : tfdt.getUint32(4);
    let p = 8 + (flags & 1 ? 8 : 0) + (flags & 2 ? 4 : 0), each = init.sampleDuration, eachSize = init.sampleSize;
    if (flags & 8) { each = tfhd.getUint32(p); p += 4; }
    if (flags & 16) eachSize = tfhd.getUint32(p);
    const sizes = [], durations = [], cuts = [];
    let next = 8, length = 0; // next: mdat の中の位置
    for (const trun of inside.filter(b => b.type === 'trun').map(view)) {
      const f = trun.getUint32(0) & 0xffffff, count = trun.getUint32(4), from = f & 1 ? trun.getInt32(8) - moof.length : next;
      let at = 8 + (f & 1 ? 4 : 0) + (f & 4 ? 4 : 0), total = 0;
      for (let i = 0; i < count; i++) {
        const duration = f & 0x100 ? trun.getUint32(at) : each; at += f & 0x100 ? 4 : 0;
        const size = f & 0x200 ? trun.getUint32(at) : eachSize; at += (f & 0x200 ? 4 : 0) + (f & 0x400 ? 4 : 0) + (f & 0x800 ? 4 : 0);
        sizes.push(size); durations.push(duration);
        length += duration; total += size;
      }
      next = from + total;
      cuts.push([from, next]);
    }
    const parts = init.isAlone ? [moof, mdat] : fragment(init, start, sizes, durations, join(cuts.map(([a, b]) => mdat.subarray(a, b))));
    return { start: start / init.timescale, length: length / init.timescale, parts };
  }
  return null;
}

// 音の切れの一覧。切れは { from, to }(秒)で、encoded(切れ) が「波に戻せる形のデータ」を返す。
class Pieces {
  constructor(pieces = []) { this.pieces = pieces; }
  at(time) { return this.pieces.find(p => time >= p.from && time < p.to); }
}

// 細切れで届く、1本の音の流れ。好きな所で区切って渡されるので、つなぎ直して1切れずつにする。
class Track extends Pieces {
  constructor() { super(); this.init = null; this.reset(); }
  reset() { this.rest = new Uint8Array(0); this.moof = null; }
  append(data, offset = 0) {
    const all = join([this.rest, data]);
    let used = 0;
    for (const box of boxes(all)) {
      if (!box.whole) break;
      used = box.end;
      if (!['moov', 'moof', 'mdat'].includes(box.type)) continue;
      const bytes = all.slice(box.from, box.end);
      if (box.type === 'moov') this.init = readInit(bytes);
      else if (box.type === 'moof') this.moof = bytes;
      else if (this.moof && this.init) { this.add(bytes, offset); this.moof = null; }
    }
    this.rest = all.slice(used);
  }
  add(mdat, offset) {
    const found = readFragment(this.moof, mdat, this.init);
    if (!found || found.length <= 0) return;
    const from = found.start + offset, to = from + found.length;
    this.remove(from + 0.005, to - 0.005); // 同じ所が届き直したら入れ替える
    this.pieces.push({ from, to, init: this.init, parts: found.parts, sound: null });
    this.pieces.sort((a, b) => a.from - b.from);
  }
  remove(from, to) { this.pieces = this.pieces.filter(p => p.to <= from || p.from >= to); }
  // つなぎ目が切れないよう、1つ前の切れ端と続けて波に戻す
  async encoded(piece) {
    const before = this.pieces.find(p => p !== piece && p.init === piece.init && Math.abs(p.to - piece.from) < 0.01);
    return join([FTYP, piece.init.data, ...(before?.parts ?? []), ...piece.parts]);
  }
}
