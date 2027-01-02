// 1つのファイルや HLS を、鳴らすときと同じように切れごとに波に戻し、となりの切れとなめらかにつながるかを測る(引数: places)。
// どの切れにも、前の切れと重なる余分が頭に付いている。その重なった所が、前の切れの終わりと同じ波になっていればよい。
// 前に Web フォルダの mp4.js・remote-file.js・file-track.js をつないで、切り離した場所で動かす。
const RATE = 44100, OVERLAP = 1500, context = new OfflineAudioContext(2, 1, RATE), result = {};
for (const place of places) {
  const track = await openTrack(new URL(place, location).href, { duration: 12 });
  let before = null, worst = 0, seams = 0, pieces = 0, length = 0;
  for (const piece of track.pieces) {
    const data = await track.encoded(piece);
    if (piece.to <= piece.from) continue; // ファイルの終わりの、曲名などの情報だけの所。鳴らさない
    pieces++;
    length = piece.to;
    const wave = await context.decodeAudioData(data.buffer), samples = wave.getChannelData(0);
    const start = Math.round(track.endOf(piece) * RATE) - samples.length, seam = Math.round(piece.from * RATE); // 終わりでそろえる
    let compared = 0;
    for (let at = seam - OVERLAP; before && at < seam; at++) {
      const one = before.samples[at - before.start], other = samples[at - start];
      if (one === undefined || other === undefined) continue;
      worst = Math.max(worst, Math.abs(one - other));
      compared++;
    }
    if (compared > OVERLAP / 2) seams++;
    before = { samples, start };
  }
  result[place] = { pieces, seams, worst, length };
}
return JSON.stringify(result);
