// 再生中の動画や音声の、音のキーを変えて鳴らす。どこから音のデータを受け取るかは、使う側が決める。
//
// 少し先の分まで音のデータを波に戻し、高さを変えて(pv-shifter.js)、動画の再生位置にそろえて鳴らす。その間、元の音は消す。
// 原曲キーのとき、YouTube の広告の間、または音を変えられないときは、元の音をそのまま鳴らす。
// いつから鳴らすかと、次にどこを用意するかは、start-plan.js だけが決める。ここでは、いまの様子を数にして渡し、答えのとおりに動く。
//
//   current()          … 鳴っている相手。ここで受け持つものでなければ null
//   trackOf(相手)       … 音の切れの一覧(Pieces)。まだ分からなければ null
//   silence(相手, 真偽) … 元の音を消す・戻す
//   tell(知らせ)        … ready・active・failed など
function keyEngine({ current, trackOf, silence, tell }) {
  // 何秒先まで用意しておくか(ahead)と、1回に作る長さ(size。100 サンプル単位)。
  // 動かしている間は、高さの変化がすぐ聞こえるように、短く区切って直前に作る。
  // drift は、動画とこれより長くずれたら合わせ直す秒数。動かしている間は、速さが変わるたびに少しずれるので、ゆるくする(離せばすぐ合う)。
  const STEADY = { ahead: 1.2, size: 134, every: 100, drift: 0.06 }, SLIDING = { ahead: 0.25, size: 18, every: 40, drift: 0.4 };
  const FADE = 0.02;      // 切り替えるときに音を重ねる長さ(秒)
  const RATE = 44100;     // 音を扱う細かさ(1秒あたりのサンプル数)

  let semitones = 0, plan = STEADY, timer = null, context = null, master = null, shaper = null, run = null, reported = null;
  let isLoud = true;           // ページから見て、音が出ているはずか
  let offset = 0;              // 音を、映像より何秒早く出すか(本人が合わせた分。負の値なら遅く出す)
  let effects = {}, turns = []; // キーのほかの変え方(下の effects() を参照)と、曲の途中で変える所
  const quiet = new Set();     // ここで元の音を消した相手
  const watched = new WeakSet();
  // うまく動かないときに、原因を探すための記録。starts: 鳴らし始めた回数、restarts: 鳴らし直した理由ごとの回数、
  // late: 作るのが間に合わず途切れた回数、retries: 波に戻す部品に頼み直した回数
  let lastError = null, starts = 0, late = 0, retries = 0;
  const restarts = {};
  const note = error => { lastError = String(error); console.warn('keyShift', error); };

  // 知らせと、鳴らし直した理由を、記録(play-log.js)に残すときの言葉
  const STATES = { active: '変えた', failed: '失敗', protected: '保護', live: '生放送', stream: '通話' };
  const REASONS = { song: '曲', choice: '選び直し', late: '途切れ', drift: 'ずれ' };
  const report = state => { if (reported !== state) { reported = state; record.add('知らせ', { わけ: STATES[state] }); tell(state); } };
  const hush = media => { if (!quiet.has(media)) { quiet.add(media); silence(media, true); } };
  const unhush = media => { if (quiet.delete(media)) silence(media, false); };

  function prepareContext() {
    if (navigator.audioSession) navigator.audioSession.type = 'playback'; // 消音スイッチが入っていても鳴らす
    context = new AudioContext({ sampleRate: RATE, latencyHint: 'playback' });
    master = new GainNode(context, { gain: isLoud ? 1 : 0 });
    master.connect(context.destination);
    shaper = soundShaper(context, master);
    shaper.set(effects);
  }

  // アプリを離れて戻ったときや電話のあと、音の出口が止まったままになることがある(WebKit bug 263627・276687)。
  // 「動いている」と言うのに時計が進まない、中断から戻らない、時計は進むのに音だけ出ない、の 3 通り。
  // 最後のものは見分けられないので、画面に戻ったときは必ず作り直す。
  let hasReturned = false;
  const pulse = { time: 0, movedAt: 0, seenAt: 0, patience: 1 };
  document.addEventListener('visibilitychange', () => { if (!document.hidden) hasReturned = Boolean(context); }, true);
  function isStuck() {
    const now = performance.now(), isRunning = context.state === 'running';
    if (now - pulse.seenAt > 1000) pulse.movedAt = now; // 見ていなかった間のことは数えない
    pulse.seenAt = now;
    if (isRunning && context.currentTime !== pulse.time) Object.assign(pulse, { time: context.currentTime, movedAt: now, patience: 1 });
    if (!hasReturned && now - pulse.movedAt < (isRunning ? 1000 : 3000) * pulse.patience) return false;
    pulse.movedAt = now;
    if (!hasReturned) pulse.patience = Math.min(pulse.patience * 2, 8); // 作り直しても動かないときは、間をあけて試す
    hasReturned = false;
    return true;
  }
  async function dropContext() {
    const old = context;
    record.add('出口の作り直し');
    end(run);
    run = context = master = shaper = null;
    await Promise.race([old.close().catch(note), new Promise(done => setTimeout(done, 500))]); // 閉じられないまま、待ち続けない
  }

  // 波に戻すのは、音の出口とは別の部品で行う(出口が止まっていても、作り直しても、続けられる)
  // 返事がなかなか来ないときは、新しい部品にも同じことを頼み、先に返ってきたほうを使う。大きなものは、時間がかかって当たり前なので、待つ。
  let decoder = null;
  // データが届いた。頼んでから(askedAt)何秒かかったかを覚える。待つ間に忘れた切れ(forget)でも、かかった秒数は正しいので、見込みには使う
  function arrived(track, piece, askedAt) {
    if (piece.gotAt) return;
    if (piece.askedAt === askedAt) piece.gotAt = performance.now();
    if (!track.isAtHand) fetching = Math.max(seconds(askedAt), fetching / 2);
    record.add('届いた', { 切れ: track.pieces.indexOf(piece), 秒: seconds(askedAt) });
  }
  // 先に頼んだ切れの、最後の 1 つ。データは、使うまで手元に残る
  let prefetched = null;
  function askAhead(track, piece) {
    if (prefetched === piece) prefetched = null; // いま使った
    const coming = track.fetchNext(piece);
    if (!coming) return;
    const next = prefetched = track.pieces[track.pieces.indexOf(piece) + 1], askedAt = next.askedAt ??= performance.now();
    coming.then(() => arrived(track, next, askedAt), () => { if (next.askedAt === askedAt) next.askedAt = null; }); // 届かなかった分は、使うときに、もう一度頼む
  }
  // isWanted: 届いたあとも、まだ要るか。要らなければ、波に戻さずに null を返す
  const toWave = async (track, piece, sound = {}, isWanted = () => true) => {
    const askedAt = piece.askedAt ??= performance.now();
    const data = await track.encoded(piece), number = track.pieces.indexOf(piece);
    arrived(track, piece, askedAt);
    sound.gotAt = progressAt = performance.now();
    askAhead(track, piece); // 波に戻している間に、次の切れを頼んでおく(通信が要るときだけ)
    if (!data || !isWanted()) return null;
    const ask = bytes => (decoder ??= new OfflineAudioContext(2, 1, RATE)).decodeAudioData(bytes.buffer);
    const timers = [], later = (ms, act) => new Promise((done, fail) => { timers.push(setTimeout(() => act().then(done, fail), ms)); });
    const spare = data.length < 2 ** 20 ? data.slice() : null, limit = 8000 + (piece.to - piece.from) * 100;
    const replies = [ask(data), later(limit, async () => { throw new Error('音を波に戻す部品が、返事をしない'); })];
    if (spare) replies.push(later(2000, () => { decoder = null; retries++; record.add('頼み直し', { 切れ: number }); return ask(spare); }));
    try { return await Promise.race(replies); }
    catch (error) { decoder = null; throw error; } // 次は、新しい部品で試す
    finally { timers.forEach(clearTimeout); }
  };

  // 波に戻す部品は、初めて使うときだけ起動に時間がかかる。再生が始まったら、キーを変える前に1度だけ動かしておく
  let isWarm = null; // null: まだ、false: 途中、true: 済んだ
  function warmUp(track) {
    if (isWarm !== null || !track.isAtHand) return;
    isWarm = false;
    toWave(track, track.pieces[0]).catch(note).finally(() => { isWarm = true; });
  }

  // 用意にかかる時間の見込み(秒)を、3 つに分けて測る。wave: 波に戻す、fetching: データを頼んでから届く、making: 鳴らし始める分の音を作る。
  // 1 つに混ぜると、通信が 1 回遅れただけで、波に戻すのも遅いと思い込む。遅くなったらすぐに合わせ、速くなったら半分ずつ戻す
  let wave = 0, fetching = 0, making = 0.2;
  const seconds = from => (performance.now() - from) / 1000;

  // 1切れを音の波に戻す。前の切れの端が付いていてもよいように、終わりの位置でそろえる。
  // working: いま用意している切れ。1 つずつ行い、終わったら、次の見回りを待たずに、すぐ考え直す。progressAt: 最後に用意が進んだ時刻
  let working = null, progressAt = 0;
  async function work(track, piece) {
    const from = performance.now(), sound = working = piece.sound = { piece, gotAt: null };
    piece.failedAt = null;
    const isCurrent = () => piece.sound === sound; // 戻している間に、要らなくなったか、やり直すことになったら、違うものになる
    try {
      // 届くのに時間がかかって、もう間に合わなくなっていたら、波に戻さずに、間に合う切れへ進む
      const buffer = await toWave(track, piece, sound, () => track.isAtHand || !isCurrent() || !isSkipped(track, piece));
      if (buffer) {
        record.add('戻した', { 切れ: track.pieces.indexOf(piece), 秒: seconds(sound.gotAt) });
        if (working === sound) { wave = Math.max(seconds(sound.gotAt), wave / 2); progressAt = performance.now(); } // あきらめた仕事の遅い返事は、数えない
      }
      if (buffer && isCurrent()) {
        if (piece.isWhole) piece.to = buffer.duration;
        piece.isRough = false;
        piece.ready = {
          end: Math.round(track.endOf(piece) * RATE), length: buffer.length,
          left: buffer.getChannelData(0), right: buffer.getChannelData(buffer.numberOfChannels > 1 ? 1 : 0),
        };
      }
    } catch (error) {
      note(error);
      record.add('戻せない', { 切れ: track.pieces.indexOf(piece) });
      if (isCurrent()) Object.assign(piece, { sound: null, askedAt: null, gotAt: null, failedAt: performance.now() }); // 通信がとぎれただけかもしれないので、3 秒休んだら、もう一度頼む
    }
    if (working !== sound) return;
    working = null;
    safeTick();
  }
  // 用意が進まなくなったら、いまの仕事をあきらめて、新しい部品で初めからやり直す。長いもの(丸ごと戻すファイル)は、時間がかかって当たり前なので、そのまま待つ
  function giveUpWork() {
    progressAt = performance.now();
    if (!working || working.piece.to - working.piece.from > 60) return;
    if (working.piece.sound === working) working.piece.sound = null;
    working = decoder = null;
  }
  // 用意している途中の切れより後ろから鳴らすことになったか
  function isSkipped(track, piece) {
    const video = current(), { start, next } = video ? decide(video, track) : {}, from = start ?? next;
    if (!from || track.pieces.indexOf(from) <= track.pieces.indexOf(piece)) return false;
    record.add('飛ばした', { 切れ: track.pieces.indexOf(piece) });
    return true;
  }
  const forget = piece => {
    piece.sound = piece.ready = null;
    if (piece !== prefetched) piece.askedAt = piece.gotAt = null; // 先に頼んだ分は、要るところ(6 秒先まで)に入る前から待っているので、いつ頼んだかを忘れない
  };

  // いまの様子を数にして、いつから鳴らせるか、次に何を用意するかを決めてもらう(start-plan.js)
  let ranOutAt = -Infinity, planned = null;
  function decide(video, track, now = video.currentTime) {
    const fetch = piece => track.isAtHand || piece.gotAt ? 0 : piece.askedAt ? Math.max(fetching - seconds(piece.askedAt), 0) : null;
    // 用意している途中の切れの、残りの見込み。見込みより遅れているときは、いままでにかかった時間の半分が、まだかかるとみなす
    const cost = Math.min(wave || 0.5, 3), left = ({ gotAt }, piece) => gotAt ? Math.max(cost - seconds(gotAt), seconds(gotAt) / 2, 0.05) : Math.max(fetch(piece) ?? fetching, 0.05) + cost;
    const isUrgent = Boolean(run) && !(playedOut(run) && performance.now() - ranOutAt < 10000); // 10 秒以内にまた途切れたら、途切れが続かないように、足りる分がそろうまで待つ
    // 頭の音が乱れたまま(isRough)の切れは、作り直しが終わるまで、まだ用意できていないとみなす。鳴っている途中か、作り直しに失敗したときは、途切れるよりはよいので、そのまま使う
    const isMessy = piece => piece.isRough && !piece.failedAt && !isUrgent && piece.from > now - 0.1;
    const last = track.pieces.at(-1), list = track.pieces.map(piece => ({
      piece, from: piece.from, to: piece.to, isReady: Boolean(piece.ready) && !isMessy(piece), needsWork: !piece.sound && working?.piece !== piece,
      left: working?.piece === piece ? left(working, piece) : null, fetch: fetch(piece),
      rest: piece.failedAt ? Math.max(3 - seconds(piece.failedAt), 0) : 0,
    }));
    const isOpen = Boolean(last) && !track.isAll() && !(last.to >= track.length - 0.1);
    const { start, next } = soundPlan({ now, rate: video.playbackRate, pieces: list, wave: cost, fetch: fetching, make: making, isOpen, isUrgent });
    const canStart = Boolean(start?.isReady) && start.from <= now + 0.05, number = found => found ? list.indexOf(found) : -1, answer = `${number(start)} ${number(next)} ${canStart}`;
    if (planned !== answer) { // 同じ数を渡せば、手元でも同じ答えになる。用意: 1 はできた、2 は途中、3 は休み、0 はまだ
      planned = answer;
      const near = list.filter(p => p.to > now && p.from < now + 6);
      record.add('計算', { 位置: now, 速さ: video.playbackRate, 戻す: cost, 届く: fetching, 作る: making, 続き: isOpen, 急ぎ: isUrgent, 切れ: number(near[0]),
        用意: near.map(p => p.isReady ? 1 : p.left !== null ? 2 : p.rest ? 3 : 0).join(''), から: number(start), 次: number(next), 鳴らせる: canStart });
    }
    return { start: start?.piece ?? null, next: next?.piece ?? null, canStart };
  }

  // 動画の本当の長さを覚える。iPhone では、長さの決まっていない細切れの動画は、duration が「いままでに届いた分の終わり」になる。
  // それを曲の終わりと取り違えると、続きが届くまでの間を無音で作ってしまう。届いた分より 1 秒以上長いときだけ、本当の長さとみなす
  function learnLength(track, video) {
    if (track.pieces.length && video.duration > track.pieces.at(-1).to + 1) track.length = video.duration;
  }

  // [from, from + count) の音をつないで返す。まだ届いていない所や、頭の音が乱れたままの所があれば null。急ぐときは、乱れていても使う。
  // 曲の終わりより後ろは、無音にする。先回りして作るので、終わる前から、終わりより後ろの分も要る。
  function read({ track }, from, count, isUrgent = false) {
    const left = new Float32Array(count), right = new Float32Array(count), rate = RATE;
    for (let done = 0; done < count;) {
      const at = from + done;
      if (at < 0) { done += Math.min(-at, count - done); continue; }
      const piece = track.at((at + 0.5) / rate);
      if (!piece) {
        // 曲の頭や切れ目のごく短い隙間は、無音として扱う。ただし、次の切れの正しい始まりは、波に戻すまで分からないことがあるので、それを待つ
        const next = track.pieces.find(p => p.from > at / rate);
        if (!next && (track.isAll() || at / rate > track.length - 0.1)) break;
        if (!next || next.from - at / rate > 0.1 || (!next.ready && !isUrgent)) return null;
        done += Math.min(Math.max(Math.round(next.from * rate) - at, 1), count - done);
        continue;
      }
      if (!piece.ready || (piece.isRough && !isUrgent && at < (piece.from + 0.1) * rate)) return null;
      const { end, length, left: l, right: r } = piece.ready, skip = length - (end - at);
      const n = Math.min(Math.max(Math.round(piece.to * rate) - at, 1), count - done); // 後ろに余分に付けた分(endOf)は使わない
      const lead = Math.max(-skip, 0); // 頭の、戻しきれなかった分
      if (lead < n) {
        left.set(l.subarray(skip + lead, skip + n), done + lead);
        right.set(r.subarray(skip + lead, skip + n), done + lead);
      }
      done += n;
    }
    return { left, right };
  }

  // いくつの半音ずらして作るか。再生速度を変えて鳴らすぶんの高さは、先に打ち消しておく。
  // 速さとキーをいっしょに変えるときは、打ち消さない。作り直さずに速く(遅く)鳴らすだけなので、音が悪くならない。
  // at は曲の中の位置(サンプル数)
  function shiftFor(rate, at) {
    const shift = effects.isLinked ? turnAt(at) : keyAt(at) - 12 * Math.log2(rate);
    return Math.abs(shift) < 1e-6 ? 0 : shift;
  }
  // 曲の途中で変えるように決めてあれば、その分を足す
  const turnAt = at => turns.findLast(turn => turn.at <= at)?.by ?? 0;
  const keyAt = at => Math.max(-12, Math.min(12, semitones + turnAt(at)));

  // 聞こえる高さが、元の何倍か。声の感じを変えないときに、音色の山をどれだけ戻すかになる(1 なら戻さない)。
  // 速さとキーをいっしょに変えるときは、高さを作り直さないので、使えない
  const voiceFor = at => effects.keepsVoice && !effects.isLinked ? 2 ** (keyAt(at) / 12) : 1;

  // 耳に届くまでに遅れる分(Bluetooth など。iOS 18.4 から分かる)と、本人が合わせた分だけ、先を鳴らす
  const early = () => (context.outputLatency || 0) + offset;

  // 動画のいまの位置に合わせて、音量 0 のまま鳴らし始める用意をする。聞こえるようにするのは fadeIn。
  function begin(video, track) {
    const sampleRate = context.sampleRate, rate = video.playbackRate, delay = 0.08;
    const startAt = Math.ceil((context.currentTime + delay) * sampleRate) / sampleRate;
    const heard = early();
    const first = Math.round((video.currentTime + (startAt - context.currentTime + heard) * rate) * sampleRate);
    const shifter = new PitchShifter(sampleRate);
    shifter.setSemitones(shiftFor(rate, first));
    shifter.keepVoice(voiceFor(first));
    shifter.quietCenter(effects.center ?? 0);
    shifter.reset();
    const latency = Math.round(shifter.latency), warm = shifter.N;
    // 音の高さを変える部品は少し遅れて音を出すので、その分だけ手前から通して、最初を捨てる
    const lead = read({ track }, first - warm, warm + latency);
    if (!lead) return null;
    const waste = new Float32Array(warm + latency);
    shifter.process(lead.left, lead.right, waste, new Float32Array(waste.length), waste.length);
    const gain = new GainNode(context, { gain: 0 });
    gain.connect(shaper.entry);
    return { video, track, recipe: recipe(rate), plan, chunk: chunkFor(rate), rate, shifter, gain, startAt, first, heard, offset, readFrom: first + latency, made: 0, off: 0, offTimes: 0, sources: new Set() };
  }
  // 作り方が変わったかを見分けるための印
  const recipe = rate => `${shiftFor(rate, -1)} ${effects.keepsVoice === true} ${effects.center ?? 0} ${JSON.stringify(turns)}`;
  // 元の音を 速さ(%)× size サンプルずつ使うと、鳴らす長さがちょうど 100 × size サンプルになり、つなぎ目がずれない
  const chunkFor = rate => Math.round(rate * 100) * plan.size;

  // 指で動かしている間に速さが変わったら、鳴らし直さず、次に作る分から変える(鳴らし直しが続くと、音が細かく途切れる)
  function followSlide(run) {
    if (run.plan !== SLIDING) return;
    const rate = run.video.playbackRate;
    if (run.rate !== rate) {
      run.startAt += run.made * run.chunk / run.rate / context.sampleRate;
      run.first += run.made * run.chunk;
      Object.assign(run, { made: 0, rate, chunk: chunkFor(rate) });
    }
  }

  // 1 回分の音の、高さを変える。途中に変わり目があれば、そこで分ける
  function shape(run, sound, buffer) {
    const from = run.first + run.made * run.chunk, parts = [sound.left, sound.right, buffer.getChannelData(0), buffer.getChannelData(1)];
    for (let done = 0; done < run.chunk;) {
      const at = from + done, next = turns.find(turn => turn.at > at), count = Math.min(run.chunk - done, next ? next.at - at : Infinity);
      run.shifter.setSemitones(shiftFor(run.rate, at));
      run.shifter.keepVoice(voiceFor(at));
      run.shifter.process(...parts.map(part => part.subarray(done, done + count)), count);
      done += count;
    }
  }

  // いまから予約しても確実に間に合う、一番早い時刻(時計は baseLatency くらいずつ飛び飛びに進む)
  const soon = () => context.currentTime + (context.baseLatency || 0) + 0.01;

  // 決めた長さ(ahead)になるまで作り足す。作れなければ false。
  function extend(run) {
    followSlide(run);
    const { sampleRate } = context, { chunk } = run, length = chunk / run.rate / sampleRate;
    while (run.startAt + run.made * length < context.currentTime + run.plan.ahead) {
      const when = run.startAt + run.made * length, sound = read(run, run.readFrom, chunk, when - context.currentTime < run.plan.ahead / 3);
      if (!sound) return false;
      const buffer = new AudioBuffer({ length: chunk, numberOfChannels: 2, sampleRate });
      shape(run, sound, buffer);
      const source = new AudioBufferSourceNode(context, { buffer, playbackRate: run.rate });
      source.connect(run.gain);
      // 作るのに時間がかかって遅れたときは、その分だけ途中から鳴らす(次の音と重ならず、動画ともずれない)
      const delay = Math.max(soon() - when, 0);
      if (delay > 0) late++;
      if (delay < length) {
        source.start(when + delay, delay * run.rate);
        source.stop(when + length); // 鳴り始めが少し遅れても、次の音が始まる時刻で必ず止める
        run.sources.add(source);
      }
      source.onended = () => { source.disconnect(); run.sources.delete(source); };
      run.readFrom += chunk;
      run.made++;
    }
    return true;
  }

  // いま鳴らせる分だけを作って、鳴らし始める用意をする。まだ鳴らせなければ null
  function prepare(video, track) {
    const from = performance.now(), next = begin(video, track);
    if (next && (extend(next) || next.made > 0)) { starts++; making = Math.max(seconds(from), making / 2); return next; }
    next?.gain.disconnect();
    return null;
  }

  // 用意ができた音を聞こえるようにする。聞こえ始める時刻を返す。
  function fadeIn(run) {
    const at = Math.max(run.startAt, soon());
    run.gain.gain.setValueAtTime(0, at);
    run.gain.gain.linearRampToValueAtTime(1, at + FADE);
    return at;
  }

  function end(old, at) {
    if (!old) return; // 初めて再生するまでは、音の出口(context)もまだない
    at ??= context.currentTime;
    old.gain.gain.cancelScheduledValues(at);
    old.gain.gain.setValueAtTime(1, at);
    old.gain.gain.linearRampToValueAtTime(0, at + FADE);
    for (const source of old.sources) source.stop(at + FADE);
    setTimeout(() => old.gain.disconnect(), (at + FADE - context.currentTime) * 1000 + 200);
  }

  // 動画の時計が、本当の時間に対してどれくらいの速さで進んでいるか(1 がふつう、0 は止まっている)。
  // 位置を移したすぐあとは、「再生中」なのに時計が止まっていることがある。そこで鳴らし始めると、
  // 動き出してから合わせ直すことになり、同じ所が 2 度聞こえる。
  // 移動が終わると、頼んだ所より少し先に着いて見えることがある。これを「動いた」と取り違えないように、移している間は測らず、着いてから測り始める。
  const clock = { media: null, time: 0, at: 0, pace: 0, movedAt: 0, rate: 1, rateChangedAt: -Infinity };
  function measurePace(video, time) {
    if (video.seeking) { Object.assign(clock, { media: null, pace: 0 }); return; }
    const now = performance.now(), passed = (now - clock.at) / 1000 * video.playbackRate;
    if (clock.rate !== video.playbackRate) Object.assign(clock, { rate: video.playbackRate, rateChangedAt: now });
    if (clock.media === video && passed < 0.06) return; // 短すぎて測れない
    watchClocks(video, time, passed, now);
    clock.pace = clock.media === video ? (time - clock.time) / passed : 0;
    if (clock.media !== video || time !== clock.time) clock.movedAt = now;
    Object.assign(clock, { media: video, time, at: now });
  }
  // 時計の乱れを、記録に残す(鳴らし方は変えない)。動画の時計が飛んだ・止まった・動き出した、音の時計が、ふつうの時計とずれた
  const beat = { context: null, time: 0, at: 0, isStill: false };
  function watchClocks(video, time, passed, now) {
    if (clock.media === video && passed < 1) {
      if (Math.abs(time - clock.time - passed) > 0.3 && time !== clock.time) record.add('動画が飛んだ', { 位置: time, 秒: time - clock.time - passed });
      if (time === clock.time && !beat.isStill && now - clock.movedAt > 500) { beat.isStill = true; record.add('動画が止まった', { 位置: time }); }
      if (time !== clock.time && beat.isStill) { beat.isStill = false; record.add('動画が動いた', { 位置: time, 秒: (now - clock.movedAt) / 1000 }); }
    }
    const isRunning = context?.state === 'running', slip = isRunning && beat.context === context ? (now - beat.at) / 1000 - (context.currentTime - beat.time) : 0;
    if (Math.abs(slip) > 0.05) record.add('音の時計がずれた', { 秒: slip });
    if (!isRunning || beat.context !== context || Math.abs(slip) > 0.05) Object.assign(beat, { context: isRunning ? context : null, time: context?.currentTime ?? 0, at: now });
  }
  const isMoving = () => clock.pace > 0.5 && clock.pace < 2;
  // iPhone では、速さを変えてから 1 秒ほどあとに、動画の時計だけが止まって見えることがある(速さを変えるたびに再生が少し遅れ、
  // 時計がそれにあとから気づいて、追いつかれるのを待つため)。そのときは音を止めずに待ち、動き出してから、ずれた分だけ合わせ直す。
  // データが足りなくて本当に止まったときは、readyState が下がるので、ここを待たずに止まる
  const isStopped = () => clock.pace === 0 && performance.now() - clock.movedAt > (clock.movedAt - clock.rateChangedAt < 2000 ? 1500 : 0);

  // 用意した音が動画の位置からどれだけずれているか(秒)
  const drift = (run, time = run.video.currentTime) => (run.first / RATE + (context.currentTime - run.heard - run.startAt) * run.rate) - time;
  // 耳に届く音が、動画とずれたままか。途中でイヤホンをつなぐと、届くまでの遅れ(early)が変わって、ずれることもある。
  // 忙しい端末では、動画の時計も遅れの値も細かくゆれる。そのたびに鳴らし直すと音がきざまれるので、同じだけずれたままなのを、3 回続けて確かめる。
  // 切れの用意が終わると、すぐに次の見回りをすることがある。同じゆれを何度も数えないように、0.05 秒はあける
  let driftSeenAt = 0;
  function checkDrift(run, time) {
    const times = [time, run.video.currentTime, run.video.currentTime]; // 続けて読んだだけで値が変わるなら、時計がゆれていて、ずれは測れない
    if (performance.now() - driftSeenAt < 50 || Math.max(...times) - Math.min(...times) > STEADY.drift / 2) return;
    driftSeenAt = performance.now();
    const off = drift(run, time) - (early() - run.heard) * run.rate, isSame = Math.abs(off - run.off) < STEADY.drift / 2;
    run.offTimes = context.currentTime <= run.startAt || Math.abs(off) <= run.plan.drift ? 0 : isSame ? run.offTimes + 1 : 1;
    run.off = off;
  }
  const ahead = run => run.startAt + run.made * run.chunk / run.rate / context.sampleRate - context.currentTime; // 何秒先の分まで作ってあるか
  const playedOut = run => ahead(run) < 0.05;

  function rest() { // 元の音に戻す
    if (run || quiet.size) record.add('元の音');
    end(run);
    run = null;
    [...quiet].forEach(unhush);
  }

  // 位置を移したときや止めたときは、鳴っている音をすぐ止める(元の音は消したまま、続きの用意ができるのを待つ)
  function watch(media) {
    if (watched.has(media)) return;
    watched.add(media);
    for (const name of ['seeking', 'pause', 'emptied']) {
      media.addEventListener(name, () => { if (run?.video === media) { record.add('止めた', { 位置: media.currentTime }); end(run); run = null; } });
    }
  }

  // いまの音を作り直す理由。作り直さなくてよければ null
  function staleness(run, video, track) {
    if (run.video !== video || run.track !== track) return 'song';
    if (run.plan !== plan || (plan === STEADY && (run.rate !== video.playbackRate || run.recipe !== recipe(run.rate))) || run.offset !== offset) return 'choice';
    return playedOut(run) ? 'late' : run.offTimes >= 3 && clock.pace !== 0 ? 'drift' : null;
  }

  const isAsItIs = () => plan === STEADY && !effects.center && !effects.bass && !effects.echo && !turns.length
    && (effects.isLinked ? (current()?.playbackRate ?? 1) === 1 : semitones === 0);
  const wantsOriginal = () => isAsItIs() || document.querySelector('.ad-showing') !== null;

  // 変えた音を鳴らせないまま、いつから待っているか(waitingSince)と、最後に何かの音が聞こえていた時刻(heardAt)
  let waitingSince = null, heardAt = 0, tickedAt = performance.now();
  const isNotWaiting = () => { waitingSince = null; heardAt = performance.now(); };
  // 止まっている間や、位置を移している間は、元の音も出ないので、その間だけ数えるのを休む。初めからは数え直さない(続けて位置が変わると、いつまでも無音になる)
  const pauseWaiting = passed => { waitingSince = null; heardAt = Math.min(heardAt + passed, performance.now()); };

  async function tick() {
    const video = current(), passed = performance.now() - tickedAt;
    tickedAt += passed;
    if (passed > 2000) pauseWaiting(passed); // アプリを離れていたなど、見回りができなかった間も、数えない
    for (const other of [...quiet]) if (other !== video && !other.paused) unhush(other);
    const time = video?.currentTime; // 動画の時計は細かくゆれるので、1 回の見回りでは 1 度だけ読み、同じ値で判断する
    if (video) measurePace(video, time);
    if (wantsOriginal()) {
      if (run || quiet.size) rest();
      isNotWaiting();
      const track = video && trackOf(video, false);
      if (track) warmUp(track);
      return;
    }
    const isSilent = !isLoud && !run; // 音の出ない自動再生(広告など)のために、データを取りに行かない
    if (!video || isSilent || video.seeking || video.readyState < 3) {
      end(run);
      run = null;
      if (video && !isSilent) pauseWaiting(passed);
      else isNotWaiting();
      return;
    }
    watch(video);

    const track = trackOf(video, true);
    if (track?.problem) { rest(); isNotWaiting(); report(track.problem); return; }
    if (context && isStuck()) await dropContext();
    if (run) checkDrift(run, time);
    if (!context) prepareContext();
    if (context.state !== 'running') context.resume().catch(note);
    let decided = null;
    if (track?.pieces.length) {
      learnLength(track, video);
      for (const piece of track.pieces) if (piece.to <= time - 1 || piece.from >= time + 6) forget(piece); // 使わない所の波は捨てる
      decided = decide(video, track, time);
      // 鳴らし始めるのに足りる分(2.5 秒)がそろい、音の出口が開くのを待つだけのときは、その先は、鳴らし始めてから用意する
      const isEnough = !run && decided.canStart && decided.next?.from >= time + 2.5 * video.playbackRate;
      if (decided.next && !working && !isEnough) work(track, decided.next);
      // 音を作る間は、ほかの仕事が止まる。次の切れは、作り始める前に、部品に渡しておく
      if (!run && decided.canStart && working) await new Promise(done => setTimeout(done));
    }
    if (video.paused || video.seeking || current() !== video || wantsOriginal()) { pauseWaiting(passed); return; } // 待っている間に止まった
    const reason = run && staleness(run, video, track), isRunning = track && context.state === 'running';
    if (run && isStopped() && Math.abs(drift(run, time)) > STEADY.drift) { // 動画が進んでいないので、動き出すまで待つ
      end(run);
      run = null;
    } else if (reason) {
      const next = isRunning && (reason !== 'late' || decided?.canStart) && prepare(video, track);
      if (next) {
        restarts[reason] = (restarts[reason] ?? 0) + 1;
        if (playedOut(run)) ranOutAt = performance.now();
        const at = fadeIn(next);
        end(run, at);
        record.add('鳴らし直し', { わけ: REASONS[reason], 位置: time, 先: ahead(next), ゆとり: at - context.currentTime }); // ゆとりが負なら、前の音を消す予約が間に合っていない
        run = next;
        hush(video);
      } else if (track !== run.track || video !== run.video) rest();
      else if (isRunning && !playedOut(run)) extend(run); // 続きが届くまで、いまの音を続ける
      // 音がなくなったら、元の音は消したまま、続きを待つ。いつまで待つかは、下で決める
    } else if (!run && isRunning && isMoving() && decided?.canStart) {
      const next = prepare(video, track);
      if (next) {
        run = next;
        record.add('鳴らし始め', { 位置: time, 先: ahead(next) });
        setTimeout(() => { if (run === next) hush(video); }, (fadeIn(next) - context.currentTime) * 1000);
      }
    } else if (run) extend(run);

    const now = performance.now(), isHeard = run && !playedOut(run);
    if (isHeard) { isNotWaiting(); report('active'); return; }
    // この見回りの途中で、ページが固まっていた(iPhone では、音の出口を作るだけで 5 秒ほど固まることがある)。見回りができなかった間と同じで、待った時間に数えない
    if (now - tickedAt > 2000) { pauseWaiting(now - tickedAt); return; }
    // 「再生中」でも、映像の用意などで、動画がなかなか動き出さないことがある。元の音も出ていないので、変えた音が出ないのは当たり前。待った時間に数えない
    if (!run && clock.pace === 0 && now - clock.movedAt > 500) { isNotWaiting(); return; }
    waitingSince ??= now;
    if (!quiet.size) heardAt = now;          // 元の音が聞こえている
    if (track?.isLoading) progressAt = now;  // 通信が遅いだけのときは、長めに待つ
    const isMute = now - heardAt > 4000, isStalled = now - Math.max(waitingSince, progressAt) > 4000;
    if (isMute) rest();                      // 何も聞こえないまま、待ち続けない
    if (isStalled) giveUpWork();
    if (isMute || isStalled || now - waitingSince > 20000) report('failed'); // このあとも用意は続け、できたら、変えた音に移る
  }

  let isBusy = false, lookedAt = performance.now();
  async function safeTick() {
    const now = performance.now(), gap = now - lookedAt - plan.every;
    lookedAt = now;
    if (gap > 300) record.add('見回りがあいた', { 秒: gap / 1000 }); // ページが固まっていた
    if (isReleased && !isSettling()) follow(STEADY);
    if (isBusy) return;
    isBusy = true;
    try { await tick(); }
    catch (error) { note(error); rest(); report('failed'); }
    isBusy = false;
  }
  function follow(next) {
    isReleased = false;
    if (plan === next && timer) return;
    plan = next;
    clearInterval(timer);
    timer = setInterval(safeTick, plan.every);
  }
  // 指を離した直後は、最後の速さがまだ動画に届いていないことがあり、動画の時計もゆれている。
  // 速さが変わらなくなって 0.6 秒たってから、1 回だけ鳴らし直す(それまでは、動かしている間の作り方のまま、高さと速さを追いかける)
  let isReleased = false;
  const isSettling = () => plan === SLIDING && performance.now() - clock.rateChangedAt < 600;
  function change(value, next) {
    if (semitones !== value) record.add('キー', { 半音: value });
    semitones = value;
    if (next === STEADY && isSettling()) isReleased = true;
    else follow(next);
    safeTick();
  }
  change(0, STEADY);

  return {
    // set: 決まったキーにする。slide: スライダーを指で動かしている間。音を途切れさせずに、高さだけを追いかける
    set(value) { reported = null; change(value, STEADY); },
    slide(value) { change(value, SLIDING); },
    // 相手か、その曲が替わった。うまくいったかどうかを、もう一度知らせる
    renew() { reported = null; isNotWaiting(); },
    // 音を映像より何秒早く出すか
    lead(value) { if (offset !== value) { offset = value; safeTick(); } },
    // キーのほかの変え方。使わないものは書かなくてよい
    //   isLinked … 速さとキーをいっしょに変える(テープを速く回したときのように、速さのとおりに高さも変わる。set の高さは使わない)
    //   keepsVoice … 高さを変えても、声の感じ(音色の山の場所)は変えない。isLinked のときは効かない
    //   center … まん中から聞こえる音(たいてい、歌の声)を、どれだけ小さくするか(0〜1)
    //   turns … 曲の途中でキーを変える所。from 秒から先は、キーを by だけさらに上げる(時刻の順に並べる)
    //   bass・echo … 低音の強さと、響きの大きさ(sound-shaper.js)
    effects(value) {
      if (JSON.stringify(effects) === JSON.stringify(value)) return;
      effects = value;
      turns = (value.turns ?? []).map(({ from, by }) => ({ at: Math.round(from * RATE), by }));
      shaper?.set(effects);
      safeTick();
    },
    // ページの消音ボタンに合わせる
    loud(value) { isLoud = value; if (master) master.gain.value = value ? 1 : 0; },
    note,
    // 起きたことの記録の、新しいほうから count 件(play-log.js)
    log: count => record.last(count),
    get drift() { return run ? drift(run) : null; },
    get output() { return master; },
    // うまく動かないときに原因を探すための情報
    get status() {
      const video = current(), track = video && trackOf(video, false);
      return {
        context: context && `${context.state} ${context.sampleRate}Hz ${context.currentTime} late=${context.outputLatency}`,
        video: video && `readyState=${video.readyState} paused=${video.paused} seeking=${video.seeking} time=${video.currentTime} rate=${video.playbackRate}`,
        pieces: track?.pieces.length ?? null, decoded: track?.pieces.filter(p => p.ready).length ?? null, problem: track?.problem ?? null,
        running: Boolean(run), starts, restarts, late, retries, slowness: Math.max(wave, fetching), warm: isWarm === true, lastError,
      };
    },
  };
}
