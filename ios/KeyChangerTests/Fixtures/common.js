// すべての測るプログラムの前に付ける、共通の道具(TestPage の measure が付ける)。
// 遅い Mac では、音の出口の時計が 0.1〜0.2 秒止まり、その分だけ音が遅れることがある。アプリは 0.3 秒ほどで合わせ直すが、
// 合わせ直す前を測ってしまうと、調べたいずれは分からない。そこで、測る間に、音の時計が本当の時間より何秒遅れたか(lag)も見る。
// 何度やっても遅れるなら、最後に測ったままを使う(アプリの処理が重すぎて止まっているのなら、そこで落ちて分かる)

/** 音の時計を見始める。返ってくる関数を呼ぶと、そこまでに何秒遅れたかが分かる */
const watchClock = () => {
  const { context } = keyShift.output, from = performance.now(), at = context.currentTime;
  return () => (performance.now() - from) / 1000 - (context.currentTime - at);
};
const isSteady = lag => Math.abs(lag) < 0.03;

/** 動画の時計を見始める(いまの速さのまま再生している間だけ使う)。返ってくる関数を呼ぶと、本当の時間より何秒遅れたかが分かる(先へ飛んだら、負の数) */
const watchMedia = media => {
  const from = performance.now(), at = media.currentTime;
  return () => (performance.now() - from) / 1000 - (media.currentTime - at) / media.playbackRate;
};

/** ページが、速さを続けて変えるのをまねる。iPhone は、続けて変えると再生が遅れていくので、変えるのは 0.4 秒に 1 回まで。最後の速さには、必ずする */
const speed = { setAt: -Infinity, waiting: null };
const askSpeed = rate => {
  const media = document.querySelector('video, audio'), left = speed.setAt + 400 - performance.now();
  clearTimeout(speed.waiting);
  if (media.playbackRate === rate) return;
  if (left > 0) speed.waiting = globalThis.setTimeout(askSpeed, left, rate);
  else setSpeed(media, rate);
};
/** 速さを、いますぐ変える */
const setSpeed = (media, rate) => { clearTimeout(speed.waiting); speed.setAt = performance.now(); media.playbackRate = rate; };

/** 0.6 秒続けて音の時計が止まらなかったあとの、動画とのずれ。止まったら、3 回まで見直す */
const steadyDrift = async () => {
  for (let tries = 1; ; tries++) {
    const lag = watchClock();
    await new Promise(r => setTimeout(r, 600));
    if (isSteady(lag()) || tries === 3) return keyShift.drift;
  }
};

/** 音が 1100Hz より高く変わった瞬間の、動画の位置(changeAt)を見つける。動画が 6.6 秒まで進んでも変わらなければ null。
 *  changeGap は、ひとつ前に見たときからの秒数。ページが固まると、変わってしばらくたってから気づくので、長いときは正しく測れていない */
const findChange = async (media, hz) => {
  const lag = watchClock(), from = performance.now();
  for (let seen = from; media.currentTime < 6.6 && performance.now() - from < 10000; await new Promise(r => setTimeout(r, 5))) {
    const changeAt = media.currentTime, now = performance.now();
    if (hz() > 1100) return { changeAt, changeLag: lag(), changeGap: (now - seen) / 1000 };
    seen = now;
  }
  return { changeAt: null, changeLag: lag(), changeGap: 0 };
};
const isExact = found => isSteady(found.changeLag) && found.changeGap < 0.05;

// 波に戻す部品は、初めて使うときや、仮想の iPhone が忙しいときには、返事が何秒も遅れる。そうなると、アプリはゆとりを見て鳴らし始めるのを遅らせる。
// このページから頼んで、3 回続けてすぐに返事が来るまで待つ(limit ミリ秒まで)。返すのは、返事にかかったミリ秒の並び
const untilDecoderIsQuick = async limit => {
  const file = await (await fetch(new URLSearchParams(location.search).get('src'))).arrayBuffer(), from = performance.now(), replies = [];
  while (!(replies.length > 2 && replies.slice(-3).every(ms => ms < 400)) && performance.now() - from < limit) {
    const asked = performance.now();
    await Promise.race([new OfflineAudioContext(2, 1, 44100).decodeAudioData(file.slice(0)), new Promise(done => globalThis.setTimeout(done, 5000))]);
    replies.push(Math.round(performance.now() - asked));
  }
  return replies;
};

// 始めの再生だけを見張る。仮想の iPhone では、動画の情報が 1 つも読み込まれないまま、再生が始まらないことがある(11 回目の検査の iOS 18)。
// アプリはまだ何もしていない所なので、TestPage の measure が、この文を見て、ページを開き直す。
// 情報が読み込まれているのに始まらないときは、アプリのせいかもしれないので、見張らない。
// iOS 27 では、位置を移しながら頼むと、曲の終わりまで鳴っているのに、「鳴り始めた」という返事だけが来ないことがある(段階 2 の 2 回目の検査)。
// 測るプログラムがいつまでも待たないように、動画が 0.3 秒進んだら、鳴り始めたとみなす
{
  const { play } = HTMLMediaElement.prototype;
  HTMLMediaElement.prototype.play = function () {
    HTMLMediaElement.prototype.play = play;
    const from = this.currentTime;
    let look;
    return Promise.race([play.call(this), new Promise(done => {
      look = globalThis.setInterval(() => { if (!this.paused && this.currentTime > from + 0.3) done(); }, 50);
    }), new Promise((_, fail) => globalThis.setTimeout(() => {
      if (this.readyState === 0 && !this.error) fail(new Error('動画の情報が 1 つも読み込まれず、始めの再生が始まらない'));
    }, 15000))]).finally(() => clearInterval(look));
  };
}

// 測っている間に、仮想の iPhone のほうが止まっていなかったかを見張る。止まっていたら、わけを <html data-trouble> に書く。
// それを見て、TestPage の measure が、新しい画面で測り直す(4 回まで。合格の条件は変えない。アプリのせいなら、何度測っても同じになって、落ちる)
//   ページの固まり … 眠り(setTimeout)から起きるのが、1 秒より遅れた。アプリが先に用意しておく音は 1.2 秒分なので、それより長く固まると、音は必ず途切れる
//   動画の止まり   … 10 秒続けて、移動が終わらないか、データがあって再生中なのに時計が進まないか、だれも頼んでいないのに一時停止している
//                    (だれも頼んでいないことは、TestPage が、ページとアプリの両方の pause() を見張って確かめ、<html data-alone-now> に書く)
//   部品の止まり   … 音を波に戻す部品(decodeAudioData)そのものが、2 秒たっても返事をしない。ふだんは 0.1 秒ほどで、アプリも 2 秒で「止まった」とみなして頼み直す。
//                    鳴らし始めたすぐあとは、先の分が 1.5 秒ほどしかないので、そこで 2 秒止まると、音は必ず途切れる(段階 3 の 1・2 回目の検査の iOS 27)。
//                    測るプログラムがわざと遅らせる分は、この見張りの外側に付くので、数えない
const { dataset } = document.documentElement;
const trouble = text => { dataset.trouble ||= text; };
delete dataset.trouble;
if (!globalThis.watchesDecoder) { // 同じページで 2 回測っても、見張りを重ねない
  globalThis.watchesDecoder = true;
  const { decodeAudioData } = BaseAudioContext.prototype, clock = globalThis.setTimeout;
  BaseAudioContext.prototype.decodeAudioData = function (...args) {
    const reply = decodeAudioData.apply(this, args), from = performance.now();
    const timer = clock(() => { dataset.trouble ||= `音を波に戻す部品が、${((performance.now() - from) / 1000).toFixed(1)} 秒たっても返事をしなかった`; }, 2000);
    const end = () => clearTimeout(timer);
    reply.then(end, end);
    return reply;
  };
}
function setTimeout(act, ms = 0, ...rest) { // この名前にしておくと、測るプログラムの眠りだけが、ここを通る(アプリのプログラムは通らない)
  const due = performance.now() + ms;
  return globalThis.setTimeout((...given) => {
    const late = (performance.now() - due) / 1000;
    if (late > 1) trouble(`ページが ${late.toFixed(1)} 秒固まった`);
    act(...given);
  }, ms, ...rest);
}
/** 音を書き留める部品(ScriptProcessorNode)を見始める。返ってくる関数を、書き留め終わったときに呼ぶ。返すのは、その間に音の出口の時計が進んだ秒数。
 *  時計が進んでいたのに、部品が 1 度も呼ばれなければ、測る側の問題なので、わけを書く。時計も止まっていたら、アプリのせいかもしれないので、書かない */
const watchRecorder = recorder => {
  const { context } = recorder, at = context.currentTime;
  let calls = 0;
  recorder.addEventListener('audioprocess', () => { calls++; });
  return () => {
    const passed = context.currentTime - at;
    if (calls === 0 && passed > 1) trouble(`音は出ているのに、書き留める部品が ${passed.toFixed(1)} 秒の間、1 度も動かなかった`);
    return passed;
  };
};
{
  clearInterval(globalThis.stillWatch);
  const seen = new Map(); // 動画ごとの、最後に見た位置と、動いているのを見た時刻
  globalThis.stillWatch = setInterval(() => {
    for (const media of document.querySelectorAll('video, audio')) {
      const { currentTime: time, seeking, ended, readyState } = media, last = seen.get(media), now = performance.now();
      const isAlone = media.paused && !ended && dataset.aloneNow, paused = media.paused && !isAlone;
      if (!last || (!seeking && (time !== last.time || paused || ended || readyState < 3))) { seen.set(media, { time, at: now }); continue; }
      if (now - last.at > 10000) trouble(`動画が 10 秒以上止まっていた(${seeking ? '移動が終わらない' : isAlone ? 'だれも頼んでいないのに一時停止した' : '再生中なのに進まない'}、位置 ${time.toFixed(2)})`);
    }
  }, 250);
}
