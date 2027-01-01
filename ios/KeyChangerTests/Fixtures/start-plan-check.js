// 「いつから鳴らすか」の計算(start-plan.js)を、数だけで確かめる。音も時計も使わないので、Mac が遅くても、結果はいつも同じになる。
// 前に start-plan.js をつないで動かす。checks.名前() が、調べた結果を返す。
const checks = (() => {
  // 決めた並びの、でたらめな数(0〜1)。何度動かしても同じ並びになる
  const dice = seed => () => (seed = (seed * 1103515245 + 12345) % 2147483648) / 2147483648;
  // 2 秒ずつの切れを count 個。change(番号) で、切れごとの様子を変える。ふだんは、データは手元にあって、まだ波に戻していない
  const line = (count, change = () => ({}), length = 2) => Array.from({ length: count }, (_, i) => ({
    number: i, from: i * length, to: (i + 1) * length, isReady: false, needsWork: true, left: null, fetch: 0, rest: 0, ...change(i) }));
  const ready = { isReady: true, needsWork: false };
  const plan = given => {
    const { start, next } = soundPlan({ now: 0, rate: 1, wave: 0.5, fetch: 0, make: 0.2, isOpen: false, isUrgent: false, ...given });
    return { start: start?.number ?? null, next: next?.number ?? null };
  };

  // 見込みどおりに用意できる端末をまねて、0.05 秒ずつ進める。波に戻すのは 1 つずつ、データを頼むのは、前の切れが届いてから。
  // 返すのは、鳴り始めるまでの秒数(鳴らなければ null)と、鳴り始めたあとに音がなくなったか
  function play({ wave, fetch, rate, from, isAtHand, count = 15 }) {
    const pieces = Array.from({ length: count }, (_, i) => ({ number: i, from: i * 2, to: i * 2 + 2, askedAt: null, gotAt: isAtHand ? 0 : null, doneAt: null }));
    let working = null, startedAt = null;
    const ask = (piece, at) => { if (piece && !isAtHand) piece.askedAt ??= at; };
    for (let t = 0; from + t * rate < count * 2 - 3 && t < 20; t += 0.05) {
      const now = from + t * rate;
      for (const p of pieces) if (p.gotAt === null && p.askedAt !== null && t >= p.askedAt + fetch) { p.gotAt = p.askedAt + fetch; ask(pieces[p.number + 1], p.gotAt); }
      if (working && working.gotAt !== null) {
        working.beganAt ??= Math.max(working.gotAt, working.takenAt);
        if (t >= working.beganAt + wave) { working.doneAt = t; working = null; }
      }
      const { start, next } = soundPlan({ now, rate, wave, fetch, make: 0.2, isOpen: false, isUrgent: false, pieces: pieces.map(p => ({
        number: p.number, from: p.from, to: p.to, isReady: p.doneAt !== null, needsWork: p.doneAt === null && p !== working, rest: 0,
        fetch: p.gotAt !== null ? 0 : p.askedAt !== null ? p.askedAt + fetch - t : null,
        left: p !== working ? null : (p.gotAt !== null ? 0 : p.askedAt + fetch - t) + wave - (p.beganAt === undefined ? 0 : t - p.beganAt) })) });
      if (startedAt === null && start?.isReady && start.from <= now) startedAt = t;
      if (!working && next) { working = pieces[next.number]; working.takenAt = t; ask(working, t); }
      // 鳴っている間は、0.3 秒先の分まで作ってある。その所の波がまだなければ、音がなくなる
      if (startedAt !== null && t > startedAt + 0.1) {
        const at = now + 0.3 * rate, here = pieces.find(p => at >= p.from && at < p.to);
        if (here && here.doneAt === null) return { startedAt, ranDryAt: t };
      }
    }
    return { startedAt, ranDryAt: null };
  }

  return {
    // 用意が要る切れがあるのに「することがない」と答えた回数と、その初めの 1 つ
    alwaysPicksNext() {
      const roll = dice(7), pick = list => list[Math.floor(roll() * list.length)];
      let stuck = 0, example = null;
      for (let n = 0; n < 5000; n++) {
        const now = roll() * 8, length = pick([2, 2, 5, 10]);
        const pieces = line(Math.ceil(20 / length), () => roll() < 0.3 ? ready : { fetch: pick([0, null, roll() * 5]), rest: roll() < 0.1 ? roll() * 3 : 0 }, length);
        const given = { now, pieces, rate: pick([0.5, 1, 1.5, 2]), wave: 0.02 + roll() * 2.98, fetch: roll() * 5, make: roll() * 0.5, isOpen: roll() < 0.3, isUrgent: roll() < 0.2 };
        const answer = plan(given);
        // まるごと先にあり、6 秒以内に始まる切れのうち、休んでいないもの。鳴らす所が決まっているなら、それより手前は、間に合わないので飛ばした切れ
        const wanted = pieces.filter(p => p.needsWork && !p.rest && p.number >= (answer.start ?? 0) && p.from >= now && p.from < now + 6);
        if (wanted.length && answer.next === null) { stuck++; example ??= JSON.stringify({ given, answer }); }
      }
      return { stuck, example };
    },

    // 見込みどおりに用意できるときに、鳴り始めたあとで音がなくなった回数と、鳴らないままだった回数
    neverRunsDry() {
      const roll = dice(11), pick = list => list[Math.floor(roll() * list.length)];
      let runs = 0, dry = 0, silent = 0, slowest = 0, example = null;
      while (runs < 600) {
        const isAtHand = roll() < 0.5, given = { wave: 0.02 + roll() * 1.4, fetch: isAtHand ? 0 : roll() * 1.5, rate: pick([0.5, 1, 1.25, 2]), from: roll() * 6, isAtHand };
        if (Math.max(given.wave, given.fetch) * given.rate > 1.4) continue; // 用意するより、動画が進むほうが速いときは、どうやっても途切れる
        const result = play(given);
        runs++;
        if (result.startedAt === null) silent++; else slowest = Math.max(slowest, result.startedAt);
        if (result.ranDryAt !== null) dry++;
        if (result.startedAt === null || result.ranDryAt !== null) example ??= JSON.stringify({ given, result });
      }
      return { runs, dry, silent, slowest, example };
    },

    // 全部そろっているときの答え。速さを変えても同じ
    allReady: () => [0.5, 1, 2].map(rate => plan({ rate, now: 3, pieces: line(6, () => ready) })),

    // 次の用意を、鳴らし始めてからにしてよいか。次の切れは、いまの 2.6 秒先か 4.6 秒先から。波に戻すのが速い(0.03 秒)ときと、遅い(1.05 秒)とき
    canWait: () => {
      const ask = (wave, now) => soundPlan({ now, rate: 1, wave, fetch: 0, make: 0.2, isOpen: false, isUrgent: false, pieces: line(6, i => i < 3 ? ready : {}) }).canWait;
      return { quick: ask(0.03, 3.4), slow: ask(1.05, 3.4), slowButFar: ask(1.05, 1.4) };
    },

    // 1 つ目は、あと 0.7 秒で終わる。波に戻すのに 1 秒かかるので、間に合わない
    tooLate: () => plan({ now: 1.3, wave: 1, pieces: line(6) }),

    // 手元には 1 つしかない。「あと 0.5 秒で終わり、続きがまだ届くはず」「続きはもうない」「あと 1.5 秒あり、届いてから波に戻しても間に合う」
    moreIsComing: () => ({
      short: plan({ now: 1.5, isOpen: true, pieces: line(1, () => ready) }),
      last: plan({ now: 1.5, isOpen: false, pieces: line(1, () => ready) }),
      long: plan({ now: 0.5, isOpen: true, pieces: line(1, () => ready) }),
    }),

    // 1 つ目だけできていて、2 つ目の初めには間に合わない。元の音が聞こえている(これから切り替える)ときと、変えた音が途切れて、何も聞こえないとき
    ranOut: () => ({
      original: plan({ now: 0.5, wave: 2.5, pieces: line(6, i => i === 0 ? ready : {}) }),
      silent: plan({ now: 0.5, wave: 2.5, isUrgent: true, pieces: line(6, i => i === 0 ? ready : {}) }),
    }),
  };
})();
