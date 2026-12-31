// One connection over a VM's socket, with its end said in words: both sides use this file. A closing side can
// lose the last of what it sent there (msb 0.8.7: 64 of 200 connections came short), so nobody closes before the
// other has said that it has it all. Each piece is a length and that many bytes; 0 is "that was all"; and at last
// the box says BYE, after which the Mac closes.
const BYE = 0xffffffff, MOST = 1 << 24;
const word = (n) => { const b = Buffer.alloc(4); b.writeUInt32BE(n); return b; };

/** Joins `tunnel`, the shared socket, and `plain`, an ordinary connection. `had`: what was read of the
 *  tunnel already. `ended` is told that the other side has sent all. */
export function framed(tunnel, plain, { mac, had = Buffer.alloc(0), ended = () => {} }) {
  let sent = false, got = false, bye = false;
  const both = () => { if (sent && got && !mac && !bye) { bye = true; tunnel.write(word(BYE)); } };
  const end = () => { if (sent) return; sent = true; if (!tunnel.destroyed) tunnel.write(word(0)); both(); };
  plain.on('data', (data) => {
    if (tunnel.destroyed || sent) return;
    for (let at = 0; at < data.length; at += MOST) {
      const piece = data.subarray(at, at + MOST);
      tunnel.write(word(piece.length));
      if (!tunnel.write(piece)) { plain.pause(); tunnel.once('drain', () => plain.resume()); }
    }
  });
  for (const event of ['end', 'close', 'error']) plain.on(event, end);

  let parts = [had], size = had.length;
  const take = (n) => { // the next n bytes; there are as many
    let all = parts.length === 1 ? parts[0] : Buffer.concat(parts);
    parts = [all.subarray(n)]; size -= n;
    return all.subarray(0, n);
  };
  let need = 4, head = true;
  const read = () => {
    while (size >= need) {
      if (!head) {
        const piece = take(need);
        need = 4; head = true;
        if (plain.destroyed || plain.writableEnded || plain.write(piece)) continue;
        tunnel.pause();
        const go = () => { plain.off('drain', go); plain.off('close', go); tunnel.resume(); };
        plain.on('drain', go); plain.on('close', go);
        continue;
      }
      const n = take(4).readUInt32BE(0);
      if (n === 0) { got = true; plain.end(); both(); ended(); }
      else if (n > MOST) return tunnel.destroy(); // BYE, or nonsense
      else { need = n; head = false; }
    }
  };
  tunnel.on('data', (data) => { parts.push(data); size += data.length; read(); });
  tunnel.on('error', () => {});
  tunnel.on('close', () => { sent = true; if (got) plain.end(); else plain.destroy(); });
  read();
}
