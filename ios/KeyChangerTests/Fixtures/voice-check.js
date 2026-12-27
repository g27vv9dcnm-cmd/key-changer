// 「声の感じを変えない」が効くかを、計算だけで測る。口の形(音色の山)を決めて歌声を作り、高さを変えたあとも、山が元の場所にあるかを見る。
//   voices … 直さないとき(plain)と直したとき(kept)の、元の山との差(dB)。hz は、聞こえる高さが、決めた高さの何倍か(1 なら合っている)
//   same … 高さを変えないときや、使わないときの、元の計算との差。lone … 1 つの高さだけの音が、どれだけ小さくなるか(dB)
const RATE = 44100, COUNT = Math.round(RATE * 1.4), START = Math.round(RATE * 0.35), SIZE = 4096;
const mouths = { あ: [[730, 90], [1090, 110], [2440, 120], [3400, 180]], い: [[270, 60], [2290, 100], [3010, 120], [3600, 180]] };
const strength = (mouth, hz) => mouth.reduce((all, [center, width]) => all * center * center / Math.hypot(center * center - hz * hz, width * hz), 1) / (1 + hz / 400);
const ratio = semitones => 2 ** (semitones / 12);

function sing(mouth, usual) {
  const wave = new Float32Array(COUNT);
  for (let i = 0, angle = 0; i < COUNT; i++) {
    const hz = usual * (1 + 0.01 * Math.sin(2 * Math.PI * 5.5 * i / RATE)); // 声のゆれ
    angle += 2 * Math.PI * hz / RATE;
    for (let k = 1; k * usual < 6000; k++) wave[i] += 0.1 * strength(mouth, k * hz) * Math.sin(k * angle + k * k);
  }
  return wave;
}
function shift(wave, semitones, voice) {
  const shifter = new PitchShifter(RATE), left = new Float32Array(COUNT), right = new Float32Array(COUNT);
  if (voice !== undefined) shifter.keepVoice(voice);
  shifter.setSemitones(semitones);
  shifter.reset();
  shifter.process(wave, wave, left, right, COUNT);
  return left.subarray(Math.round(shifter.latency));
}
// 高さごとの大きさ(パワー)。短い区間ごとに測って平均する
const { fft } = new PitchShifter(RATE);
function spectrum(wave) {
  const power = new Float64Array(SIZE / 2);
  for (let at = START; at + SIZE < COUNT - RATE * 0.2; at += 6000) {
    const re = new Float64Array(SIZE), im = new Float64Array(SIZE);
    for (let i = 0; i < SIZE; i++) re[i] = wave[at + i] * (0.5 - 0.5 * Math.cos(2 * Math.PI * i / SIZE));
    fft.transform(re, im);
    for (let k = 0; k < SIZE / 2; k++) power[k] += re[k] ** 2 + im[k] ** 2;
  }
  return power;
}
const around = (power, hz, reach) => { // hz のまわりの大きさ(dB)
  let sum = 0;
  for (let k = Math.ceil((hz - reach) * SIZE / RATE); k <= (hz + reach) * SIZE / RATE; k++) sum += power[k] * (1 - Math.abs(k * RATE / SIZE - hz) / (reach * 1.04));
  return 10 * Math.log10(sum + 1e-12);
};
const mountains = wave => { const power = spectrum(wave); return Array.from({ length: 38 }, (_, i) => around(power, 300 + i * 100, 250)); };
function difference(got, wanted) { // 全体の大きさの違いは除く。いちばん大きい所より 35dB 以上小さい所は、聞こえにくいので見ない
  const top = Math.max(...wanted), gaps = got.map((v, i) => v - wanted[i]).filter((_, i) => wanted[i] > top - 35);
  const mean = gaps.reduce((a, b) => a + b, 0) / gaps.length;
  return Math.sqrt(gaps.reduce((sum, gap) => sum + (gap - mean) ** 2, 0) / gaps.length);
}

const result = { voices: [] };
for (const [name, mouth] of Object.entries(mouths)) {
  const voice = sing(mouth, 220);
  for (const semitones of [-5, 4]) {
    const wanted = mountains(sing(mouth, 220 * ratio(semitones))), kept = shift(voice, semitones, ratio(semitones));
    // 高さ: 決めた高さのまわりで、いちばん強い所を探す
    const power = spectrum(kept), first = 220 * ratio(semitones), low = Math.floor(first * 0.9 * SIZE / RATE), high = Math.ceil(first * 1.1 * SIZE / RATE);
    let sum = 0, weight = 0;
    for (let k = low; k <= high; k++) { sum += k * power[k]; weight += power[k]; }
    result.voices.push({ name, semitones, plain: difference(mountains(shift(voice, semitones)), wanted), kept: difference(mountains(kept), wanted), hz: sum / weight * RATE / SIZE / first });
  }
}
const voice = sing(mouths.あ, 220), largest = wave => wave.reduce((most, v) => Math.max(most, Math.abs(v)), 0);
const usual = shift(voice, 3), off = shift(voice, 3, 1);
result.same = largest(usual.map((v, i) => v - off[i]));
result.lone = Math.min(...[-7, 7].map(semitones => {
  const flute = new Float32Array(COUNT).map((_, i) => 0.3 * Math.sin(2 * Math.PI * 880 * i / RATE)), hz = 880 * ratio(semitones);
  return around(spectrum(shift(flute, semitones, ratio(semitones))), hz, 100) - around(spectrum(flute), 880, 100);
}));
return JSON.stringify(result);
