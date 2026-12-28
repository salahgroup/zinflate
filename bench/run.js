'use strict';

const [, , mode, name, budget = '500', only] = process.argv;

(async () => {
  const results = {};
  try {
    const candidate = await require(`./${mode}.js`)[name]();
    for (const { name: set, messages, packets, bytes } of await require('./data.js').load(mode, only)) {
      const expected = messages.map((message) => (mode === 'stream' ? message.length : Buffer.byteLength(message)));
      let decode = mode === 'stream' ? candidate() : candidate;
      const checked = Math.min(300, packets.length);
      for (let i = 0; i < checked; i++) {
        const value = await decode(packets[i], expected[i]);
        const text = mode === 'stream' ? value : Buffer.from(value.buffer, value.byteOffset, value.length).toString();
        if (text !== messages[i]) throw new Error(`wrong result on ${set}`);
      }
      let best = Infinity;
      const limit = performance.now() + Number(budget);
      do {
        if (mode === 'stream') decode = candidate();
        const start = performance.now();
        let count = 0;
        if (decode.waits) for (; count < packets.length; count++) {
          if ((await decode(packets[count], expected[count])).length !== expected[count]) throw new Error(`wrong length on ${set}`);
          if ((count & 63) === 63 && performance.now() - start > 3000) { count++; break; }
        } else for (; count < packets.length; count++) {
          if (decode(packets[count], expected[count]).length !== expected[count]) throw new Error(`wrong length on ${set}`);
          if ((count & 63) === 63 && performance.now() - start > 3000) { count++; break; }
        }
        best = Math.min(best, ((performance.now() - start) / count) * 1000);
      } while (performance.now() < limit);
      results[set] = [best, bytes];
    }
  } catch (error) {
    results.error = String(error?.message ?? error).split('\n')[0].slice(0, 110);
  }
  console.log(JSON.stringify({ name, mode, results }));
  process.exit(0);
})();
