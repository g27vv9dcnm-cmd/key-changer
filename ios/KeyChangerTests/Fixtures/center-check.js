// 「声を小さくする」が効くかを、計算だけで測る。まん中・左・右に、別々の高さの音を置いた見本を使う。amounts は、小さくする強さの一覧
//   levels … 強さとキーごとに、声(まん中)・伴奏(左右)・低音(まん中)が、どれだけ小さくなったか(dB)
//   mono … 左右がまったく同じ音の曲で、いちばん小さくなった音(dB)。same … 使わないときの、元の計算との差
const RATE = 44100, COUNT = RATE * 2;
const voice = [500, 1000, 1500, 3000], left = [700, 1900], right = [850, 2300], bass = [80];
const mix = tones => new Float32Array(COUNT).map((_, i) => tones.reduce((sum, hz) => sum + 0.08 * Math.sin(2 * Math.PI * hz * i / RATE + hz), 0));
function shift(waves, semitones, amount) {
  const shifter = new PitchShifter(RATE), out = [new Float32Array(COUNT), new Float32Array(COUNT)];
  if (amount !== undefined) shifter.quietCenter(amount);
  shifter.setSemitones(semitones);
  shifter.reset();
  shifter.process(...waves, ...out, COUNT);
  return out;
}
function level(wave, hz) { // その高さの音の大きさ(元が 0dB)。落ち着いた後半だけを見る
  let re = 0, im = 0;
  const from = RATE, count = RATE * 0.9;
  for (let i = 0; i < count; i++) {
    const w = 0.5 - 0.5 * Math.cos(2 * Math.PI * i / count), turn = 2 * Math.PI * hz * i / RATE;
    re += w * wave[from + i] * Math.cos(turn);
    im += w * wave[from + i] * Math.sin(turn);
  }
  return 20 * Math.log10(Math.hypot(re, im) * 4 / count / 0.08 + 1e-9);
}
const stereo = [mix([...voice, ...bass, ...left]), mix([...voice, ...bass, ...right])], all = [...voice, ...bass, ...left, ...right], one = mix(all);
const result = { levels: [] };
for (const [amount, semitones] of [...amounts.map(amount => [amount, 3]), [amounts.at(-1), 0]]) {
  const out = shift(stereo, semitones, amount), worst = (wave, tones, pick) => pick(...tones.map(hz => level(wave, hz * 2 ** (semitones / 12))));
  result.levels.push({
    amount, semitones, voice: Math.max(worst(out[0], voice, Math.max), worst(out[1], voice, Math.max)),
    sides: Math.min(worst(out[0], left, Math.min), worst(out[1], right, Math.min)), bass: worst(out[0], bass, Math.min),
  });
}
const alone = shift([one, one], 3, amounts.at(-1))[0];
result.mono = Math.min(...all.map(hz => level(alone, hz * 2 ** (3 / 12))));
const usual = shift(stereo, 3), off = shift(stereo, 3, 0);
result.same = Math.max(...usual.map((wave, c) => wave.reduce((most, v, i) => Math.max(most, Math.abs(v - off[c][i])), 0)));
return JSON.stringify(result);
