// 音を波に戻す部品(decodeAudioData)が返事をしているかを、仮のページの中で見張り、画面には見えない文で知らせる。
//
// iOS 27 の仮想の iPhone では、この部品が何分も返事をしなくなることがある。アプリの外で起きることで、その間は変えた音が出ない。
// 画面のテストは、ページの中の文しか読めないので、アプリのせいで音が出ないのかどうかを、この文で見分ける。
//   「音の部品が止まっている」    … いま、返事がない
//   「音の部品が止まった回数 2」  … いまは動いているが、このページを開いてから止まったことがある
//   「詳しい様子: {…}」           … 12 秒続けて変えた音が出ていないときの、アプリのプログラムの様子(動画のページだけ)
// 一度も止まらず、音も出ていれば、何も書かない。
(async () => {
  const notes = document.createElement('div'), [decoder, details] = [0, 1].map(() => notes.appendChild(document.createElement('p')));
  notes.style.cssText = 'position:absolute;top:0;left:0;width:1px;height:1px;overflow:hidden;clip-path:inset(50%);white-space:nowrap';
  document.body.append(notes);
  const sleep = ms => new Promise(done => setTimeout(done, ms));

  // 見本の、初めの細切れ(約 2 秒)だけを使う
  const file = await (await fetch('/tone.mp4')).arrayBuffer(), view = new DataView(file), parts = [];
  for (let at = 0; at < file.byteLength; at += view.getUint32(at)) if (view.getUint32(at + 4) === 0x6d6f6f66) parts.push(at); // moof
  const sound = file.slice(0, parts[1]);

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
    await sleep(4000);
  }
})().catch(error => console.log(String(error)));
