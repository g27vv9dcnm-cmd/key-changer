// 変えた音の、最後の仕上げ。低音を強くし、ライブ会場のような響きを付ける。どちらも使わないときは、音をそのまま通す。
//
//   入口(entry) ─┬──────────── そのまま ────────────┬─ 出口(exit)
//                └ 低音 → 響き → 音量 → 天井を超えない ┘
//
// 低音を足すと、大きく作ってある曲では天井(1)を超えて音が割れる。全部を足した分だけ下げると割れないが、
// 曲が小さく聞こえる。半分だけ下げ、それでも超える一瞬だけを押さえる(比べた結果は plan/0.5-chosa.md)。
function soundShaper(context, exit) {
  const LOW = 120;       // この高さ(Hz)から下を強くする
  const CEILING = -1.5;  // これより大きい音を押さえる(dB)
  const FADE = 0.03;     // 切り替えるときに音を重ねる長さ(秒)
  const entry = new GainNode(context), plain = new GainNode(context);
  entry.connect(plain).connect(exit);
  let chain = null, dropping = null, isShaping = false;

  // いまの値から、少しだけ時間をかけて変える(急に変えると、プツッと鳴る)
  function glide(param, value) {
    const now = context.currentTime;
    param.cancelScheduledValues(now);
    param.setValueAtTime(param.value, now);
    param.linearRampToValueAtTime(value, now + FADE);
  }

  function build() {
    const { sampleRate } = context;
    const bass = new BiquadFilterNode(context, { type: 'lowshelf', frequency: LOW, gain: 0 });
    const volume = new GainNode(context), wet = new GainNode(context, { gain: 0 }), out = new GainNode(context, { gain: 0 });
    const room = new ConvolverNode(context, { buffer: hall(sampleRate), disableNormalization: true });
    const limiter = new DynamicsCompressorNode(context, { threshold: CEILING, knee: 0, ratio: 20, attack: 0.002, release: 0.15 });
    // この部品は、押さえた分を見こして全体を少し大きくする(Web Audio の決まり)。その分を、元に戻す
    const trim = new GainNode(context, { gain: 10 ** ((CEILING - CEILING / 20) * 0.6 / 20) });
    entry.connect(bass).connect(volume).connect(limiter).connect(trim).connect(out).connect(exit);
    room.connect(wet).connect(volume);
    return { bass, room, wet, volume, out, hasRoom: false };
  }

  // 広い会場の響き。だんだん小さく、だんだんこもっていく雑音を、左右で別々に作る
  function hall(sampleRate) {
    const LONG = 1.8, WAIT = 0.025; // 響きが 1000 分の 1 になるまでの時間と、響き始めるまでの時間(秒)
    const buffer = new AudioBuffer({ length: Math.round((LONG + WAIT) * sampleRate), numberOfChannels: 2, sampleRate });
    let seed = 7;
    for (const channel of [0, 1]) {
      const wave = buffer.getChannelData(channel);
      let dull = 0, low = 0, power = 0;
      for (let i = Math.round(WAIT * sampleRate); i < wave.length; i++) {
        const t = i / sampleRate - WAIT, bright = 0.55 * Math.exp(-t * 2) + 0.08;
        seed = (seed * 1103515245 + 12345) & 0x7fffffff;
        dull += bright * (seed / 0x3fffffff - 1 - dull);
        low += 0.03 * (dull - low); // 低い音まで響かせると、もやもやするので除く
        wave[i] = (dull - low) * Math.min(t / 0.01, 1) * 10 ** (-3 * t / LONG);
        power += wave[i] ** 2;
      }
      // 響きの大きさを、元の音と同じにそろえる。低い音と高い音は弱くしてあるので、声や楽器の高さ(250〜4000Hz)で比べて 1.65 倍になる分も引く
      for (let i = 0; i < wave.length; i++) wave[i] /= Math.sqrt(power) * 1.65;
    }
    return buffer;
  }

  return {
    entry,
    // bass: 低音を何 dB 強くするか。echo: 元の音に対する、響きの大きさ(0〜1)
    set({ bass = 0, echo = 0 }) {
      const isOn = bass > 0 || echo > 0;
      if (isOn) {
        clearTimeout(dropping);
        chain ??= build();
        if (echo > 0 && !chain.hasRoom) { chain.bass.connect(chain.room); chain.hasRoom = true; }
        glide(chain.bass.gain, bass);
        glide(chain.wet.gain, echo);
        glide(chain.volume.gain, 10 ** (-bass / 2 / 20) / Math.sqrt(1 + echo ** 2));
      }
      if (isShaping === isOn) return;
      isShaping = isOn;
      glide(plain.gain, isOn ? 0 : 1);
      glide(chain.out.gain, isOn ? 1 : 0);
      if (!isOn) dropping = setTimeout(() => { entry.disconnect(chain.bass); chain.out.disconnect(); chain = null; }, 500);
    },
  };
}
