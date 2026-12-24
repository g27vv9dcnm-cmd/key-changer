// 調査用: WebKit で、どの方法なら動画の音を取り出して加工できるかを調べる(引数: toneBase64, shifterSource)
const out = {};
const bytes = Uint8Array.from(atob(toneBase64), c => c.charCodeAt(0));
const sleep = ms => new Promise(r => setTimeout(r, ms));
const guard = async (name, f) => {
  try { out[name] = await Promise.race([f(), sleep(9000).then(() => "timeout")]); }
  catch (e) { out[name] = "error: " + (e && (e.name + " " + e.message)); }
};
const ctx = new AudioContext();
await Promise.race([ctx.resume(), sleep(2000)]);
out.context = ctx.state + " " + ctx.sampleRate + " secure=" + isSecureContext;
out.api = { mse: typeof MediaSource, mms: typeof ManagedMediaSource, decoder: typeof AudioDecoder, worklet: typeof AudioWorkletNode };
const measure = node => {
  const an = new AnalyserNode(ctx, { fftSize: 8192 }); node.connect(an);
  const b = new Float32Array(8192); an.getFloatTimeDomainData(b);
  return sleep(1500).then(() => {
    an.getFloatTimeDomainData(b);
    let n = 0, first = -1, last = -1, sum = 0;
    for (let i = 1; i < b.length; i++) { sum += b[i] * b[i]; if (b[i - 1] < 0 && b[i] >= 0) { if (first < 0) first = i; last = i; n++; } }
    return { hz: n > 1 ? Math.round((n - 1) / (last - first) * ctx.sampleRate) : 0, rms: +Math.sqrt(sum / b.length).toFixed(4) };
  });
};
const makeVideo = () => { const v = document.createElement("video"); v.playsInline = true; v.disableRemotePlayback = true; document.body.append(v); return v; };
await guard("progressive", async () => {
  const v = makeVideo(); v.src = URL.createObjectURL(new Blob([bytes], { type: "video/mp4" }));
  const s = ctx.createMediaElementSource(v); s.connect(ctx.destination); await v.play();
  const m = await measure(s); v.pause(); return { ...m, t: v.currentTime };
});
for (const [name, MS] of [["managed", globalThis.ManagedMediaSource], ["mse", globalThis.MediaSource]]) {
  if (!MS) continue;
  await guard(name, async () => {
    const v = makeVideo(), ms = new MS(); v.src = URL.createObjectURL(ms);
    await new Promise(r => ms.addEventListener("sourceopen", r, { once: true }));
    const sb = ms.addSourceBuffer('audio/mp4; codecs="mp4a.40.2"');
    sb.appendBuffer(bytes); await new Promise(r => sb.addEventListener("updateend", r, { once: true }));
    const s = ctx.createMediaElementSource(v); s.connect(ctx.destination); await v.play();
    const m = await measure(s); v.pause(); return { ...m, t: v.currentTime };
  });
}
// 細切れの先頭(初期化情報)+ 途中の1切れだけで音に戻せるか
await guard("decodeAll", async () => { const b = await ctx.decodeAudioData(bytes.slice().buffer); return b.duration; });
await guard("decodePiece", async () => {
  const parts = []; const dv = new DataView(bytes.buffer);
  for (let p = 0; p < bytes.length;) { const n = dv.getUint32(p), t = String.fromCharCode(...bytes.subarray(p + 4, p + 8)); parts.push([t, p, n]); p += n; }
  const i = parts.findIndex(x => x[0] === "moof"), init = bytes.subarray(0, parts[i][1]);
  const moofs = parts.filter(x => x[0] === "moof"), m = moofs[3], end = m[1] + m[2] + parts[parts.indexOf(m) + 1][2];
  const b = await ctx.decodeAudioData(await new Blob([init, bytes.subarray(m[1], end)]).arrayBuffer());
  return { duration: b.duration, pieces: moofs.length };
});
await guard("worklet", async () => {
  await ctx.audioWorklet.addModule(URL.createObjectURL(new Blob([shifterSource], { type: "text/javascript" })));
  const n = new AudioWorkletNode(ctx, "key-shift", { outputChannelCount: [2] }); n.parameters.get("semitones").value = 12;
  const o = new OscillatorNode(ctx, { frequency: 440 }); o.connect(n); o.start(); n.connect(ctx.destination);
  const m = await measure(n); o.stop(); return m;
});
return JSON.stringify(out);
