// ページの中で起きたことを、時刻と数だけで残す係。検査で落ちたときや、うまく鳴らないときに、どこが悪かったかを見分けるために使う。
// 新しいものから 200 件までをメモリに持ち、古いものは捨てる。ファイルには保存せず、外へも送らない。
// 曲の名前・ページの場所・住所は残さない。まちがって渡されても入らないように、数と、下に並べた言葉のほかは「?」にする。
const LOG_WORDS = new Set(`
  計算 届いた 戻した 戻せない 飛ばした 頼み直し 鳴らし始め 鳴らし直し 止めた 元の音 知らせ 出口の作り直し
  見回りがあいた 動画が飛んだ 動画が止まった 動画が動いた 音の時計がずれた
  キー 再生を頼んだ 一時停止を頼んだ 断られた 読めなくなった 読み直した 再生 一時停止 移動 相手
  戻す 届く 作る 続き 急ぎ 用意 から 次 鳴らせる
  切れ 秒 位置 速さ 半音 先 わけ ゆとり だれ 番号 音
  曲 選び直し 途切れ ずれ 出口
  アプリ ページ 押さないと鳴らせない 取り消された 鳴らせない形 ほか
  準備できた 変えた 失敗 保護 生放送 通話 動画なし 細切れ ファイル
`.trim().split(/\s+/));

function playLog(limit = 200) {
  const list = [], word = text => LOG_WORDS.has(text) ? text : '?';
  const plain = value => typeof value === 'number' ? String(Math.round(value * 1000) / 1000) : typeof value === 'boolean' ? String(Number(value)) : /^[0-3]+$/.test(value) ? value : word(value);
  return {
    // 何が起きたかと、そのときの数を書く。例: add('届いた', { 切れ: 3, 秒: 0.45 }) は「12.34 届いた 切れ=3 秒=0.45」になる
    add(what, values = {}) {
      const parts = Object.entries(values).map(([name, value]) => `${word(name)}=${plain(value)}`);
      list.push([(performance.now() / 1000).toFixed(2), word(what), ...parts].join(' '));
      if (list.length > limit) list.shift();
    },
    // 新しいほうから count 件を、起きた順に返す
    last: count => list.slice(-count),
  };
}
const record = playLog();
