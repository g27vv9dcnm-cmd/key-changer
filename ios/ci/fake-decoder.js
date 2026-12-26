// 音を波に戻す部品(decodeAudioData)が返事をしているかを、仮のページの中で見張り、画面には見えない文で知らせる。
//
// iOS 27 の仮想の iPhone では、この部品が何分も返事をしなくなることがある。アプリの外で起きることで、その間は変えた音が出ない。
// 画面のテストは、ページの中の文しか読めないので、アプリのせいで音が出ないのかどうかを、この文で見分ける。
//   「音の部品が止まっている」    … いま、返事がない
//   「音の部品が止まった回数 2」  … いまは動いているが、このページを開いてから止まったことがある
//   「詳しい様子: {…}」           … 12 秒続けて変えた音が出ていないときの、アプリのプログラムの様子(動画のページだけ)
//   「ページが固まった長さ 最長 3.2 秒」 … ページが 1 秒以上、何にも返事をできなかったことがある(遅い Mac では、画面の読み取りも、その分遅れる)
//   「指が届いた回数 2、取り消し 0、押せた回数 1」 … 指で触れた知らせが、このページに届いた数(遅い Mac では、押したのに届かないことがある)
// 一度も止まらず、音も出ていて、固まってもおらず、触れられてもいなければ、何も書かない。
//
// 見張るのは、このページで初めて再生が始まってから。再生しないページで音を戻し続けると、iOS 27 の仮想の iPhone で、
// 画面の操作が 80 秒ほど止まり、アプリも閉じなくなった(7・8 回目の検査で、同じ所で 1 回ずつ。見張りを足す前の 3 回では起きていない)。
(async () => {
  const notes = document.createElement('div'), [decoder, details, busy, touched] = [0, 1, 2, 3].map(() => notes.appendChild(document.createElement('p')));
  notes.style.cssText = 'position:absolute;top:0;left:0;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap';
  document.body.append(notes);
  const sleep = ms => new Promise(done => setTimeout(done, ms));

  // 触れた直後にページが書き換わると、押したことにならない場合がある。1 秒落ち着いてから書く
  const counts = { touchstart: 0, touchcancel: 0, click: 0 };
  let writing = null;
  for (const name of Object.keys(counts)) document.addEventListener(name, () => {
    counts[name]++;
    clearTimeout(writing);
    writing = setTimeout(() => { touched.textContent = `指が届いた回数 ${counts.touchstart}、取り消し ${counts.touchcancel}、押せた回数 ${counts.click}`; }, 1000);
  }, { capture: true, passive: true });

  await new Promise(done => document.addEventListener('playing', done, { capture: true, once: true }));

  // 見本の、初めの細切れ(約 2 秒)だけを使う
  const file = await (await fetch('/tone.mp4')).arrayBuffer(), view = new DataView(file), parts = [];
  for (let at = 0; at < file.byteLength; at += view.getUint32(at)) if (view.getUint32(at + 4) === 0x6d6f6f66) parts.push(at); // moof
  const sound = file.slice(0, parts[1]);

  // 0.25 秒ごとに動くはずの時計が、どれだけ遅れたか。ほかのアプリへ移っている間は数えない
  let last = performance.now(), longest = 0;
  setInterval(() => { const now = performance.now(); longest = Math.max(longest, now - last - 250); last = now; }, 250);
  document.addEventListener('visibilitychange', () => { last = performance.now(); });

  let stops = 0, silentSince = performance.now();
  for (;;) {
    const reply = new OfflineAudioContext(2, 1, 44100).decodeAudioData(sound.slice(0)).then(() => true, () => true);
    // ほかのアプリへ移っている間は、ページも止まる。戻った直後に取り違えないように、時間が来てからも少し待つ
    if (!await Promise.race([reply, sleep(2000).then(() => sleep(300)).then(() => false)])) {
      decoder.textContent = '音の部品が止まっている';
      await reply;
      decoder.textContent = `音の部品が止まった回数 ${++stops}`;
    }
    const heard = document.querySelector('#sound');
    if (!heard || heard.textContent === '変えた音が出ている') silentSince = performance.now();
    const isSilent = performance.now() - silentSince > 12000;
    if (isSilent !== Boolean(details.textContent)) details.textContent = isSilent ? '詳しい様子: ' + JSON.stringify(globalThis.keyShift?.status ?? null) : '';
    const frozen = longest > 1000 ? `ページが固まった長さ 最長 ${(longest / 1000).toFixed(1)} 秒` : '';
    if (frozen !== busy.textContent) busy.textContent = frozen;
    await sleep(4000);
  }
})().catch(error => console.log(String(error)));
