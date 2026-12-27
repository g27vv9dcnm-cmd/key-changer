// アプリに頼んで、鳴っている動画や音声のデータを取ってきてもらう(MediaLoader.swift)。
// ページのプログラムは、よそのサイトのデータを読めない。ここは切り離した場所なので、受け取ったデータはページからは見えない。

// 音を変えられない理由。kind はアプリへ知らせる言葉
class Refusal extends Error {
  constructor(kind, reason) { super(reason); this.kind = kind; }
}

class RemoteFile {
  static BLOCK = 32768;         // この大きさに区切って覚えておく
  static KEEP = 24 * 2 ** 20;   // 覚えておく量。超えたら古いものから忘れる
  static MOST = 2 ** 20;        // 1回に頼む量
  static LIMIT = 50 * 2 ** 20;  // 丸ごと取るときの上限
  static waiting = 0;           // 返事を待っている数

  constructor(url) {
    this.url = url;
    this.size = Infinity;       // 全体の大きさ。最初の返事で分かる
    this.blocks = new Map();
    this.ahead = 1;             // 足りないとき、いくつ先までまとめて頼むか
  }

  static async ask(url, from, to) {
    RemoteFile.waiting++;
    try {
      if (/^(blob|data):/.test(url)) { // ページがメモリの中に持っているもの
        const data = new Uint8Array(await (await fetch(url)).arrayBuffer());
        return { data, from: 0, total: data.length };
      }
      const reply = await RemoteFile.request(url, from, to);
      return { data: Uint8Array.from(atob(reply.data), c => c.charCodeAt(0)), from: reply.from, total: reply.total };
    } finally { RemoteFile.waiting--; }
  }

  // 返事の来ない通信が 1 つあるだけで、いつまでも待たない(電波の悪い所や、Wi-Fi から切り替わったあとに起きる)。
  // しばらく来なければ、別のつながり(again)でも同じことを頼み、先に来たほうを使う。
  // 遅いだけで、もう届き始めているときは、アプリが頼み直しを断るので、そのまま初めの返事を待つ
  static async request(url, from, to) {
    const send = async again => webkit.messageHandlers.mediaLoader.postMessage({ url, from, to, agent: navigator.userAgent, again });
    const first = send(false), late = new Promise(done => setTimeout(done, 3000, 'late'));
    if (await Promise.race([first.catch(() => {}), late]) !== 'late') return first;
    return Promise.any([first, send(true)]).catch(both => { throw both.errors[0]; });
  }

  // first から last の手前までの区切りを頼む
  async load(first, last) {
    const { BLOCK, KEEP } = RemoteFile;
    const reply = RemoteFile.ask(this.url, first * BLOCK, last * BLOCK).then(({ data, from, total }) => {
      this.size = total;
      if (from === 0 && data.length === total) this.whole = data; // 一部だけを頼めない相手は、丸ごと返してくる
      return at => data.subarray(at * BLOCK - from, (at + 1) * BLOCK - from);
    });
    for (let i = first; i < last; i++) this.blocks.set(i, reply.then(cut => cut(i)));
    reply.catch(() => { for (let i = first; i < last; i++) this.blocks.delete(i); });
    for (const old of this.blocks.keys()) if (this.blocks.size * BLOCK > KEEP) this.blocks.delete(old); else break;
    return reply;
  }

  // from から to の手前まで。ファイルの終わりを越えた分は返さない
  async read(from, to) {
    const { BLOCK, MOST } = RemoteFile;
    if (this.size === Infinity && !this.whole) await (this.first ??= this.load(0, 2));
    if (this.whole) return this.whole.slice(from, to);
    to = Math.min(to, this.size);
    if (to <= from) return new Uint8Array(0);
    const first = Math.floor(from / BLOCK), last = Math.ceil(to / BLOCK), end = Math.ceil(this.size / BLOCK), parts = [];
    for (let i = first; i < last; i++) {
      if (!this.blocks.has(i)) {
        let stop = i;
        const enough = Math.min(Math.max(last, i + this.ahead), end, i + MOST / BLOCK);
        while (stop < enough && !this.blocks.has(stop)) stop++;
        this.load(i, stop).catch(() => {});
      }
      parts.push(this.blocks.get(i));
    }
    const all = join(await Promise.all(parts));
    return this.whole ? this.whole.slice(from, to) : all.slice(from - first * BLOCK, to - first * BLOCK);
  }

  async readAll() {
    await this.read(0, 1);
    if (this.size > RemoteFile.LIMIT) throw new Refusal('failed', `大きすぎます(${this.size} バイト)`);
    return this.read(0, this.size);
  }
}
