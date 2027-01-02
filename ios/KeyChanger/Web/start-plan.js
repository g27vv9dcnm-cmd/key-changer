// いつから鳴らせるか、次にどの切れを用意するかを、1 か所で決める。音にも時計にも触らないので、数を渡すだけで試せる(StartPlanTests)。
//   now・rate … 動画の位置と速さ
//   pieces    … 音の切れ。{ from, to: 曲の中の始まりと終わり、isReady: 波に戻してある、needsWork: 波に戻す仕事がまだ要る、
//                 left: いま用意している途中なら、終わるまでの見込み(ほかは null)、fetch: データが届くまでの見込み(手元にあれば 0、まだ頼んでいなければ null)、
//                 rest: 失敗したので休んでいる途中なら、終わるまで(ほかは 0) }
//   wave・fetch・make … 1 つを波に戻す・頼んでから届く・鳴らし始める分の音を作る、のにかかる見込み
//   isOpen    … 一覧の後ろに、まだ続きが届くはずか
//   isUrgent  … もう変えた音で鳴らしている(元の音は消してある)。足りなくなると何も聞こえないので、続きが全部間に合うかは見ずに、いちばん近い所から続ける
// 時間は、どれも秒。返すのは { start: ここから鳴らせる切れ(用意できるのを待つ分も含む。なければ null)、next: 次に用意する切れ(なければ null)、
//   canWait: 次の用意は、鳴らし始めてからでも間に合うか }。
//
// 動画は待ってくれないので、切れごとに「この時刻までに用意できれば間に合う」という期限がある。続きが全部間に合う切れのうち、いちばん早いものから鳴らす。
function soundPlan({ now, rate, pieces, wave, fetch, make, isOpen, isUrgent }) {
  const AHEAD = 6;           // 何秒先の分まで見るか(曲の中の秒数)
  const ENOUGH = 2.5;        // 鳴らし始めるのに、何秒分あれば足りるか(そのあとの用意にかかる時間は、別に足す)
  const spare = 0.4 + make;  // 期限より、どれだけ早く用意できていればよいか。音は 0.3 秒ずつ作り、端数は次の切れがないと作れない。作る間は、ほかの仕事も止まる
  const list = pieces.filter(p => p.to > now && p.from < now + AHEAD), until = time => (time - now) / rate;
  const canWork = p => p.needsWork && p.rest === 0;

  // first 番目から鳴らし始めたら、そのあとも途切れないか。波に戻すのは 1 つずつ、データを頼むのは、前の切れが届いてから、として数える
  function isOnTime(first) {
    let isFree = Math.max(0, ...pieces.map(p => p.left ?? 0)), arrives = 0; // 波に戻す部品が空くまでと、ひとつ前の切れが届くまで
    for (let i = first; i < list.length; i++) {
      const p = list[i];
      let isDone = 0; // 用意できるまで
      if (!p.isReady) {
        arrives = p.left !== null ? Math.max(p.left - wave, 0) : p.fetch ?? arrives + fetch;
        isDone = p.left ?? (isFree = Math.max(isFree, arrives, p.rest) + wave);
        if (isDone + spare > until(i === first ? p.to : p.from)) return false; // 初めの切れは、途中からでも鳴らせる
      }
      if (isUrgent) return true;
    }
    const end = list.at(-1).to;
    return !isOpen || end >= now + AHEAD || wave + spare <= until(end);
  }

  const first = list.findIndex((_, i) => isOnTime(i));
  if (first >= 0) {
    const next = list.slice(first).find(canWork) ?? null;
    return { start: list[first], next, canWait: next !== null && until(next.from) >= ENOUGH + (next.fetch ?? fetch) + wave };
  }
  // どこから始めても間に合わない見込みのとき。何もしないと、見込みを測り直せず、ずっと鳴らせなくなるので、いちばん先の分を用意する
  return { start: null, next: list.findLast(canWork) ?? null, canWait: false };
}
