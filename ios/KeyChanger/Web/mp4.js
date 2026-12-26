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

// moov(中身の説明)から、音の流れの説明を読み、音だけの説明(data)に組み直す。音がなければ null
function readInit(moov) {
  const traks = [...boxes(moov, 8)].filter(b => b.type === 'trak').map(b => moov.subarray(b.from, b.end));
  const trak = traks.find(t => { const hdlr = find(t, ['trak', 'mdia', 'hdlr']); return hdlr && hdlr.getUint32(8) === 0x736f756e; }); // 'soun'
  if (!trak) return null;
  const tkhd = find(trak, ['trak', 'tkhd']), mdhd = find(trak, ['trak', 'mdia', 'mdhd']);
  const id = tkhd.getUint32(tkhd.getUint8(0) === 1 ? 20 : 12), timescale = mdhd.getUint32(mdhd.getUint8(0) === 1 ? 20 : 12);
  const mvex = [...boxes(moov, 8)].find(b => b.type === 'mvex');
  const trex = mvex && [...boxes(moov, mvex.body, mvex.end)].filter(b => b.type === 'trex')
    .map(b => new DataView(moov.buffer, moov.byteOffset + b.body, b.end - b.body)).find(v => v.getUint32(4) === id);
  const stsd = find(trak, ['trak', 'mdia', 'minf', 'stbl', 'stsd']), codec = stsd.getUint32(12);
  return { data: audioInit(moov, trak, id), id, timescale, trak, isFragmented: Boolean(mvex),
    isLossless: codec === 0x616c6163 || codec === 0x664c6143, // 'alac'・'fLaC'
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

// 曲の最後の1つは、余った無音を切るために、短い長さが書いてあることがある。
// iPhone は、それでも丸ごと波に戻す。終わりでそろえたときにずれないよう、ほかと同じ長さに直す。
function wholeLast(init, durations) {
  if (durations.length > 2) init.usual ??= durations[1]; // 曲の最初の1つには、続きまでの間を足した長い数が書いてあることがあるので、2つ目を見る
  const last = durations.length - 1;
  if (!init.isLossless && durations[last] < init.usual - 2) durations[last] = init.usual;
  return durations;
}

// 音の1つ1つ(sample)を、波に戻せる1つのデータにまとめる。sounds は { sizes, durations, bytes } の並び。
// 細切れをいくつも並べると、iPhone は初めの1つしか読まないことがあるので、必ず1つにする。
function pack(init, sounds) {
  const list = new Uint32Array(sounds.flatMap(s => Array.from(s.sizes, (size, i) => [s.durations[i], size])).flat());
  const moof = offset => box('moof', box('mfhd', u32(0, 1)), box('traf', box('tfhd', u32(0x020000, init.id)),
    box('tfdt', u32(0, 0)), box('trun', u32(0x301, list.length / 2, offset), u32(...list))));
  return join([FTYP, init.data, moof(moof(0).length + 8), box('mdat', ...sounds.map(s => s.bytes))]);
}

// 切れの始まりが乱れないように、前の切れの終わりの何個かを、余分に付ける(終わりでそろえるので、付けた分は使われない)。
// mp3 は、音の中身を最大 511 バイト前に置けるので、小さい mp3(32kbps)では 11 個ほど要る。
const LEAD = 16;
function ending({ sizes, durations, bytes }) {
  const last = sizes.slice(-LEAD);
  return { sizes: last, durations: durations.slice(-LEAD), bytes: bytes.slice(bytes.length - last.reduce((sum, size) => sum + size, 0)) };
}

// 細切れ1つから、音だけを抜き出す。{ start, length(秒), sizes, durations, bytes }。音がなければ null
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
    let next = 8; // mdat の中の位置
    for (const trun of inside.filter(b => b.type === 'trun').map(view)) {
      const f = trun.getUint32(0) & 0xffffff, count = trun.getUint32(4), from = f & 1 ? trun.getInt32(8) - moof.length : next;
      let at = 8 + (f & 1 ? 4 : 0) + (f & 4 ? 4 : 0), total = 0;
      for (let i = 0; i < count; i++) {
        const duration = f & 0x100 ? trun.getUint32(at) : each; at += f & 0x100 ? 4 : 0;
        const size = f & 0x200 ? trun.getUint32(at) : eachSize; at += (f & 0x200 ? 4 : 0) + (f & 0x400 ? 4 : 0) + (f & 0x800 ? 4 : 0);
        sizes.push(size); durations.push(duration);
        total += size;
      }
      next = from + total;
      cuts.push([from, next]);
    }
    if (!sizes.length) return null;
    const length = wholeLast(init, durations).reduce((sum, d) => sum + d, 0);
    return { start: start / init.timescale, length: length / init.timescale, sizes, durations, bytes: join(cuts.map(([a, b]) => mdat.subarray(a, b))) };
  }
  return null;
}

// 音の切れの一覧。切れは { from, to }(秒)で、encoded(切れ) が「波に戻せる形のデータ」を返す。音のない所なら null。
class Pieces {
  constructor(pieces = []) { this.pieces = pieces; }
  // 曲の終わりまでの切れが、一覧にそろっているか(細切れで届くものは、まだ届いていないことがある)
  isAll() { return this.pieces.length > 0; }
  at(time) { return this.pieces.find(p => time >= p.from && time < p.to); }
  // 波に戻したものの終わりが、曲の何秒に当たるか。終わりにも余分(extra 秒)を付けてあれば、その分だけ後ろになる
  endOf(piece) { return piece.to + (piece.extra ?? 0); }
  // 前の切れがないまま波に戻した切れ(isBare)は、頭の音が乱れる。前の切れが手に入ったら、もう一度波に戻させる(isRough: まだ乱れたまま)
  redo(piece) { if (piece?.isBare) Object.assign(piece, { isBare: false, isRough: true, sound: null }); }
  // この切れを波に戻している間に、次の切れのデータを取りに行っておく。初めから手元にあるときは、することがない(FarPieces を参照)
  fetchNext(piece) {}
}

// 細切れで届く、1本の音の流れ。好きな所で区切って渡されるので、つなぎ直して1切れずつにする。
class Track extends Pieces {
  constructor(init = null) { super(); this.init = init; this.reset(); }
  reset() { this.rest = new Uint8Array(0); this.moof = null; }
  append(data, offset = 0) {
    const all = join([this.rest, data]);
    let used = 0;
    for (const box of boxes(all)) {
      if (!box.whole) break;
      used = box.end;
      if (!['moov', 'moof', 'mdat'].includes(box.type)) continue;
      const bytes = all.slice(box.from, box.end);
      if (box.type === 'moov') { // 位置を移すと、同じ説明がもう一度届くことがある。別の音だと思わないようにする
        if (this.moov?.length === bytes.length && bytes.every((byte, i) => byte === this.moov[i])) continue;
        this.init = readInit(this.moov = bytes);
      } else if (box.type === 'moof') this.moof = bytes;
      else if (this.moof && this.init) { this.add(bytes, offset); this.moof = null; }
    }
    this.rest = all.slice(used);
  }
  add(mdat, offset) {
    const found = readFragment(this.moof, mdat, this.init);
    if (!found || found.length <= 0) return;
    const { start, length, ...data } = found, from = start + offset, to = from + length;
    this.clear(from, to);
    this.pieces.push({ from, to, init: this.init, data, sound: null });
    this.pieces.sort((a, b) => a.from - b.from);
    this.redo(this.pieces.find(p => p.init === this.init && Math.abs(p.from - to) < 0.01));
  }
  // 新しく届いた切れと重なる所だけを、前の切れから取り除く(同じ所が届き直したら、入れ替わる)。
  // 画質が切り替わったときなどは、前の切れと少しだけ重なって届く。前の切れを丸ごと捨てると、その分の音がなくなってしまう。
  // 波は終わりでそろえるので、終わりを縮めた分は、余分(extra)として覚えておく
  clear(from, to) {
    this.pieces = this.pieces.flatMap(piece => {
      if (piece.to <= from + 0.005 || piece.from >= to - 0.005) return [piece];
      const hasHead = piece.from < from - 0.005, hasTail = piece.to > to + 0.005;
      const rest = hasTail ? [hasHead ? { ...piece, sound: null } : piece] : []; // まん中だけが入れ替わるときは、後ろの分を別の切れにする
      if (hasTail) rest[0].from = to;
      if (hasHead) rest.push(Object.assign(piece, { extra: this.endOf(piece) - from, to: from }));
      return rest;
    });
  }
  remove(from, to) { this.pieces = this.pieces.filter(p => p.to <= from || p.from >= to); }
  // つなぎ目が切れないよう、1つ前の切れ端と続けて波に戻す
  async encoded(piece) {
    const before = this.pieces.find(p => p !== piece && p.init === piece.init && Math.abs(p.to - piece.from) < 0.01);
    piece.isBare = !before;
    return pack(piece.init, before ? [ending(before.data), piece.data] : [piece.data]);
  }
}
