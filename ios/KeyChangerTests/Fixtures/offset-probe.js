// 実験用: だんだん高くなる音(300 + 120t Hz)で、波に戻したものが、曲のどこに当たるかを測る
const RATE = 44100, context = new OfflineAudioContext(2, 1, RATE), out = {};
const chirp = i => { const t = i / RATE; return Math.sin(2 * Math.PI * (300 * t + 60 * t * t)); };
// 波の真ん中あたりを、曲の guess + L の所と比べて、いちばん合う L を探す
function locate(x, at, guess) {
  let best = [0, -1];
  for (let L = -5000; L <= 5000; L++) { let sum = 0, a = 0; for (let i = 0; i < 8192; i += 8) { const v = x[at + i]; sum += v * chirp(guess + at + i + L); a += v * v; }
    const score = sum / Math.sqrt(a * 512 + 1e-9); if (score > best[1]) best = [L, score]; }
  return [best[0], Math.round(best[1] * 1000) / 1000];
}
async function measure(name, data, from, count) { // from: 頭に当たるはずの番号、count: 出てくるはずの長さ
  try {
    const x = (await context.decodeAudioData(data.slice().buffer)).getChannelData(0), late = Math.max(x.length - 10240, 0);
    (out[name] ??= []).push([x.length - count, ...locate(x, late, from)]);
  } catch (e) { (out[name] ??= []).push(String(e)); }
}
const info = (frame, count, size) => { // 数を書いた説明の1つ(Info)
  const one = new Uint8Array(size); one.set(frame.subarray(0, 4)); one[1] |= 1; one[2] &= ~2; const side = (frame[3] >> 6) === 3 ? 17 : 32;
  one.set([73, 110, 102, 111], 4 + side); new DataView(one.buffer).setUint32(8 + side, 1); new DataView(one.buffer).setUint32(12 + side, count); return one; };
const esds = () => { const text = [3, 25, 0, 1, 0, 4, 17, 0x6b, 0x15, 0, 0, 0, 0, 1, 0xf4, 0, 0, 1, 0x77, 0, 5, 0, 6, 1, 2]; return box('esds', u32(0), Uint8Array.from(text)); };
const esds2 = () => { const text = [3, 21, 0, 1, 0, 4, 13, 0x6b, 0x15, 0, 0, 0, 0, 1, 0xf4, 0, 0, 1, 0x77, 0, 6, 1, 2]; return box('esds', u32(0), Uint8Array.from(text)); };
const entry = (type, ...inside) => box(type, u32(0, 1), u32(0, 0), Uint8Array.from([0, 2, 0, 16, 0, 0, 0, 0]), u32(RATE * 65536), ...inside);
const matrix = [65536, 0, 0, 0, 65536, 0, 0, 0, 0x40000000];
const moovOf = e => box('moov', box('mvhd', u32(0, 0, 0, RATE, 0, 65536, 0x01000000, 0, 0, ...matrix, 0, 0, 0, 0, 0, 0, 2)),
  box('trak', box('tkhd', u32(7, 0, 0, 1, 0, 0, 0, 0, 0, 0x01000000, ...matrix, 0, 0)),
    box('mdia', box('mdhd', u32(0, 0, 0, RATE, 0, 0x55c40000)), box('hdlr', u32(0, 0, 0x736f756e, 0, 0, 0), new Uint8Array(1)),
      box('minf', box('smhd', u32(0, 0)), box('dinf', box('dref', u32(0, 1), box('url ', u32(1)))),
        box('stbl', box('stsd', u32(0, 1), e), box('stts', u32(0, 0)), box('stsc', u32(0, 0)), box('stsz', u32(0, 0, 0)), box('stco', u32(0, 0)))))),
  box('mvex', box('trex', u32(0, 1, 1, 0, 0, 0))));
for (const place of places) {
  const url = new URL(place, location).href, track = await openTrack(url, { duration: 12 });
  if (!place.endsWith('mp3')) {
    for (const piece of track.pieces) { const data = await track.encoded(piece), to = Math.round(piece.to * RATE);
      const x = (await context.decodeAudioData(data.slice().buffer)).getChannelData(0), at = Math.max(x.length - 10240, 0);
      (out[place] ??= []).push([x.length, Math.round((piece.to - piece.from) * RATE), ...locate(x, at, to - x.length)]); }
    continue;
  }
  const file = await new RemoteFile(url).readAll(), whole = await openMp3(new RemoteFile(url)), all = new VaryingMp3(file, mp3Start(file) + mp3Frame(file, mp3Start(file)).size, mp3Frame(file, mp3Start(file)));
  for (const { first, last } of all.pieces) {
    const begin = Math.max(first - 16, 0), cutAt = (a, b) => file.slice(all.places[a], all.places[Math.min(b, all.places.length - 1)]), n = last - begin, from = begin * 1152 - 1105, frames = cutAt(begin, last);
    await measure(place + ' そのまま', frames, from, n * 1152);
    await measure(place + ' 後ろに3つ足す', cutAt(begin, last + 3), from, n * 1152);
    await measure(place + ' 説明を足す', join([info(frames, n, 313), frames]), from, n * 1152);
    const sizes = Array.from({ length: n }, (_, i) => all.places[begin + i + 1] - all.places[begin + i]), durations = sizes.map(() => 1152);
    for (const [name, e] of [['mp4a 6b', entry('mp4a', esds())], ['mp4a 6b 短い', entry('mp4a', esds2())], ['.mp3', entry('.mp3')]])
      await measure(place + ' ' + name, pack({ id: 1, data: moovOf(e) }, [{ sizes, durations, bytes: frames }]), from, n * 1152);
  }
}
return JSON.stringify(out);
