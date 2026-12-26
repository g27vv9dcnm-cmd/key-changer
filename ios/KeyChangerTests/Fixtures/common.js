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

/** 0.6 秒続けて音の時計が止まらなかったあとの、動画とのずれ。止まったら、3 回まで見直す */
const steadyDrift = async () => {
  for (let tries = 1; ; tries++) {
    const lag = watchClock();
    await new Promise(r => setTimeout(r, 600));
    if (isSteady(lag()) || tries === 3) return keyShift.drift;
  }
};
