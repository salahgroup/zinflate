'use strict';

const fs = require('node:fs');
const zlib = require('node:zlib');

const { Z_DEFAULT_STRATEGY, Z_FILTERED, Z_FIXED, Z_HUFFMAN_ONLY, Z_RLE } = zlib.constants;

let seed = Number(process.argv[3] ?? 1);
const random = (limit) => (seed = (seed * 48271) % 2147483647) % limit;
const bytes = (size, limit) => Buffer.from(Array.from({ length: size }, () => random(limit)));

function skewed(size) {
  return Buffer.from(Array.from({ length: size }, () => {
    let value = 0;
    while (value < 200 && random(5) < 2) value += 1 + random(3);
    return value + random(2);
  }));
}

function periodic(size) {
  const pattern = bytes(1 + random(40), 256);
  return Buffer.from(Array.from({ length: size }, (_, i) => (random(300) === 0 ? random(256) : pattern[i % pattern.length])));
}

function json(size) {
  return Buffer.from(JSON.stringify(Array.from({ length: Math.ceil(size / 60) }, () => ({ id: String(1e18 + random(1e9)), name: `usér${random(1e4)}`, roles: Array.from({ length: random(4) }, () => random(1e9)) }))));
}

const makers = [skewed, periodic, json, (size) => bytes(size, 256), (size) => bytes(size, 4)];
const parts = [];
for (let i = 0; i < 150; i++) {
  const data = makers[i % makers.length](1 + random(i % 3 ? 3000 : 60000));
  const strategy = [Z_DEFAULT_STRATEGY, Z_DEFAULT_STRATEGY, Z_FILTERED, Z_HUFFMAN_ONLY, Z_RLE, Z_FIXED][random(6)];
  const packed = zlib.deflateSync(data, { level: 1 + random(9), strategy });
  const header = Buffer.alloc(8);
  header.writeUInt32LE(packed.length, 0);
  header.writeUInt32LE(data.length, 4);
  parts.push(header, packed, data);
}
fs.writeFileSync(process.argv[2], Buffer.concat(parts));
