// 細切れの音が、前の切れと少し重なって届いても、音の欠ける所ができないかを測る(画質が切り替わったときなどに起きる)。
// 切れの一覧(mp4.js の Track)に、約 2 秒ずつの細切れを、次の 3 通りで渡す。
//   plain … 重ならない / slight … 1 つごとに 0.03 秒ずつ重なる / middle … 2 つにまたがる所へ、もう 1 つ届く
// hole は、切れと切れの間のいちばん長いすき間(秒)。length は、頭から終わりまでの長さ。
// tone は、一部だけを入れかえられた切れの、残った所の波が、入れかえる前とどれだけ違うか(いちばん大きい差)。その切れがなければ null。
const data = new Uint8Array(await (await fetch('/media/mixed.mp4')).arrayBuffer()), parts = [];
for (const box of boxes(data)) if (box.type === 'moof') parts.push(box.from);
const part = i => data.subarray(parts[i], parts[i + 1] ?? data.length);

function build(offsets) {
  const track = new Track();
  track.append(data.subarray(0, parts[0]));
  offsets.forEach(([i, offset]) => track.append(part(i), offset));
  return track;
}
const seen = track => {
  const list = [...track.pieces].sort((a, b) => a.from - b.from);
  return { pieces: list.length, hole: Math.max(0, ...list.slice(1).map((p, i) => p.from - list[i].to)), overlap: Math.max(0, ...list.slice(1).map((p, i) => list[i].to - p.from)),
    length: list.at(-1).to - list[0].from };
};
const all = parts.map((_, i) => i), size = build([[0, 0]]).pieces[0].to;
const result = {
  plain: seen(build(all.map(i => [i, 0]))),
  slight: seen(build(all.map(i => [i, -0.03 * i]))),
  middle: seen(build([...all.map(i => [i, 0]), [1, size / 2]])),
  tone: null,
};

// 縮めた切れも、正しい場所の音のままか
const wave = async (track, piece) => {
  const buffer = await new OfflineAudioContext(2, 1, 44100).decodeAudioData((await track.encoded(piece)).buffer);
  return { sound: buffer.getChannelData(0), start: track.endOf(piece) - buffer.duration };
};
const usual = build(all.map(i => [i, 0])), cut = build([...all.map(i => [i, 0]), [1, size / 2]]);
const whole = usual.pieces[1], left = cut.pieces.find(p => Math.abs(p.from - whole.from) < 0.01);
if (left) {
  const before = await wave(usual, whole), after = await wave(cut, left);
  for (let t = whole.from + 0.1; t < left.to; t += 0.001) {
    result.tone = Math.max(result.tone, Math.abs(before.sound[Math.round((t - before.start) * 44100)] - after.sound[Math.round((t - after.start) * 44100)]));
  }
}
return JSON.stringify(result);
