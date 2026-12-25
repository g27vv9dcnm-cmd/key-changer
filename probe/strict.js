// 外からのプログラムを厳しく禁じたページで、アプリが足したプログラムが音の加工部品を読み込めるか(ページと同じ場所/切り離した場所)
(async () => {
  if (!location.pathname.endsWith('/strict.html')) return;
  const send = object => webkit.messageHandlers.probe.postMessage(JSON.stringify(object));
  const code = `registerProcessor('half', class extends AudioWorkletProcessor { process(i, o) { for (let n = 0; n < o[0][0].length; n++) o[0][0][n] = 0.5; return true; } });`;
  const result = { name: '厳しいページ・' + PLACE };
  const attempt = async (name, run) => { try { result[name] = await Promise.race([run(), new Promise((_, no) => setTimeout(() => no('時間切れ'), 5000))]); } catch (error) { result[name] = String(error); } };
  const ctx = new AudioContext();
  await attempt('resume', () => ctx.resume());
  await attempt('worklet(blob)', async () => {
    await ctx.audioWorklet.addModule(URL.createObjectURL(new Blob([code], { type: 'text/javascript' })));
    const node = new AudioWorkletNode(ctx, 'half'), an = new AnalyserNode(ctx), wave = new Float32Array(an.fftSize);
    node.connect(an); an.connect(new GainNode(ctx, { gain: 0 })).connect(ctx.destination);
    await new Promise(r => setTimeout(r, 500));
    an.getFloatTimeDomainData(wave);
    return 'ok ' + wave[0];
  });
  const other = new AudioContext();
  await attempt('worklet(data)', async () => { await other.audioWorklet.addModule('data:text/javascript,' + encodeURIComponent(code)); return 'ok'; });
  await attempt('worker(blob)', () => new Promise((yes, no) => { const w = new Worker(URL.createObjectURL(new Blob(['postMessage(1)']))); w.onmessage = () => yes('ok'); w.onerror = e => no('error ' + e.message); }));
  await attempt('fetch(別の場所・許可なし)', async () => (await (await fetch('https://cdn.test/media/plain.mp3')).arrayBuffer()).byteLength);
  await attempt('fetch(別の場所・許可あり)', async () => (await (await fetch('https://cors.test/media/plain.mp3')).arrayBuffer()).byteLength);
  await attempt('fetch(アプリが代わりに)', async () => (await (await fetch('kc://get/?url=' + encodeURIComponent('https://cdn.test/media/plain.mp3'))).arrayBuffer()).byteLength);
  await attempt('processor', async () => typeof ctx.createScriptProcessor(1024, 2, 2));
  await attempt('eval', async () => new Function('return 1')());
  send(result);
})();
