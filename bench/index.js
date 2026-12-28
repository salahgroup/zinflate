'use strict';

const { spawnSync } = require('node:child_process');

const passes = Number(process.argv[2] ?? 3);
const modes = process.argv[3] ? [process.argv[3]] : ['stream', 'once'];
const wanted = process.argv[4]?.split(',');
const runtime = process.versions.bun ? `Bun ${process.versions.bun}` : `Node.js ${process.versions.node}`;
const format = (value) => (value >= 1000 ? `${(value / 1000).toFixed(2)} ms` : `${value.toFixed(value < 10 ? 2 : 1)} µs`);

for (const mode of modes) {
  const names = Object.keys(require(`./${mode}.js`)).filter((name) => (!name.startsWith('Bun') || process.versions.bun) && (!wanted || wanted.includes(name)));
  const table = new Map();
  for (let pass = 0; pass < passes; pass++) {
    for (const name of names) {
      const row = table.get(name) ?? {};
      table.set(name, row);
      if (row.error) continue;
      const { stdout } = spawnSync(process.execPath, [`${__dirname}/run.js`, mode, name, '300'], { encoding: 'utf8', timeout: 60000 });
      let results = { error: 'stopped' };
      try {
        ({ results } = JSON.parse(stdout.trim().split('\n').pop()));
      } catch {}
      for (const [set, value] of Object.entries(results)) {
        if (set === 'error') row.error = value;
        else if (!row[set] || value[0] < row[set][0]) row[set] = value;
      }
    }
  }
  const rows = [...table].filter(([, row]) => !row.error).sort((a, b) => a[1].chat[0] - b[1].chat[0]);
  const sets = Object.keys(rows[0][1]);
  const best = Object.fromEntries(sets.map((set) => [set, Math.min(...rows.map(([, row]) => row[set][0]))]));
  console.log(`\n${runtime}, ${mode === 'stream' ? 'one stream shared by all messages' : 'independent messages'}\n`);
  console.log(`| | ${sets.map((set) => `${set}, ${rows[0][1][set][1]} B`).join(' | ')} |\n|---|${sets.map(() => '--:').join('|')}|`);
  for (const [name, row] of rows) console.log(`| ${name} | ${sets.map((set) => (row[set][0] === best[set] ? `**${format(row[set][0])}**` : format(row[set][0]))).join(' | ')} |`);
  for (const [name, row] of table) if (row.error) console.log(`\n${name}: ${row.error}`);
}
