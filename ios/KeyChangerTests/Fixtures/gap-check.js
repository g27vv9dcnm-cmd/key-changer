// 次の切れの正しい始まりが、データを読むまで分からないとき(mp3 の HLS は、一覧に書かれた時刻より少し早く始まる)に、
// 切れ目で音が途切れないかを測る。前に Web フォルダの pv-shifter.js・sound-shaper.js・key-engine.js をつないで動かす。
// 1 回に作る分が、一覧の上ではすき間に見える所でちょうど終わるように、切れ目の場所を、鳴らし始めてから決める。
//   wobble … 波の間隔の乱れ。quietest … いちばん小さい所(0.02 秒ごと。ふだんの大きさを 1 とする)
const RATE = 44100, sleep = ms => new Promise(r => setTimeout(r, ms)), CHUNK = 134 * 100; // key-engine.js が 1 回に作る長さ
const until = async (is, ms) => { for (const from = performance.now(); performance.now() - from < ms; await sleep(5)) if (is()) return true; return false; };
const tone = (from, to) => { // 曲の from 秒から to 秒まで、続けて鳴る 440Hz
  const start = Math.round(from * RATE), wave = Float32Array.from({ length: Math.round(to * RATE) - start }, (_, i) => 0.3 * Math.sin(2 * Math.PI * 440 / RATE * (start + i)));
  return { end: start + wave.length, length: wave.length, left: wave, right: wave };
};
async function measure() {
  const startedAt = performance.now(), video = Object.assign(new EventTarget(), { playbackRate: 1, paused: false, seeking: false, readyState: 4, duration: 60 });
  Object.defineProperty(video, 'currentTime', { get: () => (performance.now() - startedAt) / 1000 });
  const first = { from: 0, to: 30, sound: Promise.resolve() }, next = { from: 30, to: 60, sound: Promise.resolve(), ready: null };
  let begins = null; // 鳴らし始めた所(曲の初めから数えたサンプル数)
  const track = {
    pieces: [first, next], isAll: () => true, endOf: piece => piece.to, encoded: async () => null,
    at(time) {
      if (begins === null) { // 初めの 1 回は、音の高さを変える部品に、鳴らす所より少し手前から通す
        const shifter = new PitchShifter(RATE);
        begins = Math.round(time * RATE - 0.5) + shifter.N + Math.round(shifter.latency);
        const seam = (begins + 4 * CHUNK) / RATE; // 4 つ目に作る分の終わり
        Object.assign(first, { to: seam - 0.010, ready: tone(0, seam - 0.010) });
        Object.assign(next, { from: seam + 0.016, to: seam + 5.99 });
      }
      return this.pieces.find(p => time >= p.from && time < p.to);
    },
  };
  first.ready = tone(0, 1); // すぐに置きかわる
  const engine = keyEngine({ current: () => video, trackOf: () => track, silence() {}, tell() {} }), result = {};
  engine.set(3);
  result.started = await until(() => engine.status.running, 10000);
  if (!result.started) return { ...result, begins, status: engine.status };
  const runningAt = performance.now();

  const ready = tone(first.to, first.to + 6); // 録っている間に作ると、忙しくて録りこぼす
  const { context } = engine.output, wave = [], times = [], recorder = context.createScriptProcessor(4096, 1, 1);
  recorder.onaudioprocess = event => { wave.push(event.inputBuffer.getChannelData(0).slice()); times.push(event.playbackTime); };
  const heard = watchRecorder(recorder);
  engine.output.connect(recorder).connect(context.destination);
  await sleep(150);
  Object.assign(next, { from: first.to, ready }); // 次の切れのデータを読み終えて、正しい始まりが分かった
  const isInTime = performance.now() - runningAt < 450; // 忙しくてこれより遅れると、切れ目の分を作るのに間に合わない
  await sleep(1900);
  heard();
  recorder.disconnect();
  engine.set(0);

  const all = new Float32Array(wave.length * 4096), zero = [], sizes = [], step = 882;
  wave.forEach((part, i) => all.set(part, i * 4096));
  const sound = all.subarray(all.findIndex(x => Math.abs(x) > 0.2) + 2205); // 鳴り始めの 0.05 秒は、だんだん大きくなる所
  for (let i = 1; i < sound.length; i++) if (sound[i - 1] < 0 && sound[i] >= 0) zero.push(i - sound[i] / (sound[i] - sound[i - 1]));
  for (let i = 0; i + step <= sound.length; i += step) sizes.push(Math.sqrt(sound.subarray(i, i + step).reduce((sum, x) => sum + x * x, 0) / step));
  const spans = zero.slice(1).map((z, i) => z - zero[i]), middle = list => [...list].sort((a, b) => a - b)[list.length >> 1];
  const usual = middle(spans);
  // 録る順番が、時刻のとおりに続いていなければ、忙しくて録りこぼしている
  const isWhole = isInTime && times.every((time, i) => i === 0 || Math.abs(time - times[i - 1] - 4096 / context.sampleRate) < 0.05);
  return { ...result, isWhole, wobble: Math.max(...spans.map(s => Math.abs(s / usual - 1))), quietest: Math.min(...sizes) / middle(sizes),
    seconds: sound.length / RATE, starts: engine.status.starts, restarts: engine.status.restarts };
}
// 忙しくて録りこぼしたときの乱れは、調べたいものではないので、3 回まで測り直す
for (let tries = 1; ; tries++) {
  const result = { ...await measure(), tries };
  if (!result.started || result.isWhole || result.wobble < 0.02 || tries === 3) return JSON.stringify(result);
}
