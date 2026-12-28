'use strict';

const assert = require('node:assert/strict');
const { test } = require('node:test');
const zlib = require('node:zlib');
const { Inflate, inflateSync, Z_BUF_ERROR, Z_DATA_ERROR, Z_STREAM_END, Z_SYNC_FLUSH } = require('..');

const { constants } = zlib;

function generator(seed) {
  let value = seed;
  return (limit) => {
    value = (value * 48271) % 2147483647;
    return value % limit;
  };
}

async function compress(messages, options) {
  const stream = zlib.createDeflate(options);
  const packets = [];
  let parts = [];
  stream.on('data', (part) => parts.push(part));
  for (const message of messages) {
    stream.write(message);
    await new Promise((resolve) => stream.flush(constants.Z_SYNC_FLUSH, resolve));
    packets.push(Buffer.concat(parts));
    parts = [];
  }
  stream.destroy();
  return packets;
}

function message(random, size) {
  const kind = random(5);
  if (kind === 0) return Buffer.from(Array.from({ length: size }, () => random(256)));
  if (kind === 1) return Buffer.alloc(size, random(256));
  if (kind === 2) return Buffer.from(Array.from({ length: size }, () => 97 + random(3)));
  if (kind === 3) return Buffer.from('é🎉日本 '.repeat(Math.ceil(size / 14)));
  return Buffer.from(JSON.stringify({ t: 'MESSAGE_CREATE', s: random(1e6), d: Array.from({ length: Math.ceil(size / 40) }, () => ({ id: String(random(1e9)), name: `user${random(500)}` })) }));
}

function decodeAll(data, chunk) {
  const inflate = new Inflate({ chunkSize: 1 });
  for (let i = 0; i < data.length && inflate.err === 0; i += chunk) inflate.push(data.subarray(i, i + chunk));
  if (inflate.err === 0) inflate.push(Buffer.alloc(0), Z_SYNC_FLUSH);
  return inflate;
}

test('every level, strategy and window decodes to the original messages', async () => {
  const random = generator(7);
  for (const level of [0, 1, 6, 9]) {
    for (const strategy of [constants.Z_DEFAULT_STRATEGY, constants.Z_FILTERED, constants.Z_HUFFMAN_ONLY, constants.Z_RLE, constants.Z_FIXED]) {
      for (const windowBits of [9, 12, 15]) {
        const messages = Array.from({ length: 12 }, () => message(random, 1 + random(random(4) === 0 ? 90000 : 900)));
        const packets = await compress(messages, { level, strategy, windowBits });
        const inflate = new Inflate({ chunkSize: 1 + random(70000) });
        packets.forEach((packet, i) => {
          assert.equal(inflate.push(packet, Z_SYNC_FLUSH), true);
          assert.ok(messages[i].equals(inflate.result), `level ${level}, strategy ${strategy}, window ${windowBits}, message ${i}`);
        });
      }
    }
  }
});

test('packets can be cut anywhere', async () => {
  const random = generator(11);
  const messages = Array.from({ length: 60 }, () => message(random, 1 + random(3000)));
  const packets = await compress(messages);
  for (const largest of [1, 2, 7, 100]) {
    const inflate = new Inflate();
    packets.forEach((packet, i) => {
      for (let at = 0; at < packet.length; ) {
        const size = 1 + random(largest);
        inflate.push(packet.subarray(at, at + size), at + size >= packet.length && Z_SYNC_FLUSH);
        at += size;
      }
      assert.ok(messages[i].equals(inflate.result));
    });
  }
});

test('large messages, then small ones, then text split across packets', async () => {
  const random = generator(13);
  const large = Buffer.from(JSON.stringify(Array.from({ length: 200000 }, () => random(1e9))));
  const messages = [large, Buffer.from('small'), large, large.subarray(-20000), Buffer.from('é')];
  const packets = await compress(messages);
  const inflate = new Inflate({ to: 'string' });
  packets.forEach((packet, i) => {
    inflate.push(packet, Z_SYNC_FLUSH);
    assert.equal(inflate.result, messages[i].toString());
  });
});

test('thousands of messages share one stream', async () => {
  const random = generator(17);
  const messages = Array.from({ length: 5000 }, () => message(random, 1 + random(600)));
  const packets = await compress(messages);
  const inflate = new Inflate({ chunkSize: 4096 });
  packets.forEach((packet, i) => {
    inflate.push(packet, true);
    assert.ok(messages[i].equals(inflate.result));
  });
});

test('ArrayBuffer and array inputs are accepted', () => {
  const data = zlib.deflateSync('hello');
  for (const input of [Uint8Array.from(data).buffer, [...data], new Uint8Array(data)]) {
    const inflate = new Inflate({ to: 'string' });
    inflate.push(input, true);
    assert.equal(inflate.result, 'hello');
    assert.equal(inflate.err, Z_STREAM_END);
  }
});

test('invalid headers and references are refused', () => {
  const cases = [[0x79, 0x9c], [0x78, 0x9d], [0x88, 0x1c], [0x78, 0xbb], [0x78, 0x9c, 0x07], [0x78, 0x9c, 0x01, 0x01, 0x00, 0x00, 0x00], [0x78, 0x9c, 0x4b, 0x04, 0x13, 0x00]];
  for (const data of cases) {
    const inflate = new Inflate();
    assert.equal(inflate.push(data, true), false, String(data));
    assert.equal(inflate.err, Z_DATA_ERROR);
    assert.equal(inflate.result, null);
    assert.equal(inflate.push([0], true), false);
  }
});

test('corrupted streams behave like zlib', async () => {
  const random = generator(19);
  let refused = 0;
  for (let round = 0; round < 20000; round++) {
    if (round % 500 === 0) await new Promise((resolve) => setImmediate(resolve));
    const original = message(random, 1 + random(400));
    const level = [1, 6, 9][random(3)];
    const strategy = [constants.Z_DEFAULT_STRATEGY, constants.Z_FIXED, constants.Z_HUFFMAN_ONLY][random(3)];
    const data = Buffer.from(zlib.deflateSync(original, { level, strategy }));
    for (let i = 0; i <= random(3); i++) data[random(data.length)] ^= 1 << random(8);
    let expected = null;
    try {
      expected = zlib.inflateSync(data, { finishFlush: constants.Z_SYNC_FLUSH });
    } catch {}
    const inflate = decodeAll(data, 1 + random(data.length));
    if (expected) {
      assert.ok(inflate.err >= 0, `round ${round}: ${inflate.msg}`);
      assert.ok(expected.equals(inflate.result), `round ${round}`);
    } else {
      refused++;
      assert.equal(inflate.err, Z_DATA_ERROR, `round ${round}`);
    }
  }
  assert.ok(refused > 1000);
});

test('random bytes never crash', () => {
  const random = generator(23);
  for (let round = 0; round < 50000; round++) {
    const data = Buffer.from(Array.from({ length: 3 + random(120) }, () => random(256)));
    data[0] = 0x78;
    data[1] = 0x9c;
    decodeAll(data, 1 + random(40));
  }
});

test('output is limited, whatever the way packets are cut', () => {
  const data = zlib.deflateSync(Buffer.alloc(20000000), { level: 9 });
  for (const chunk of [100, 5000, data.length]) {
    const inflate = new Inflate({ maxOutputLength: 1000000 });
    for (let i = 0; i < data.length && inflate.err === 0; i += chunk) inflate.push(data.subarray(i, i + chunk));
    assert.equal(inflate.err, Z_BUF_ERROR);
    assert.equal(inflate.result, null);
    assert.equal(inflate.push(data, true), false);
  }
  const exact = zlib.deflateSync(Buffer.alloc(50000));
  for (const [limit, accepted] of [[50000, true], [49999, false]]) assert.equal(new Inflate({ maxOutputLength: limit }).push(exact, true), accepted);
});

test('the limit applies to each message, not to the stream', async () => {
  const messages = Array.from({ length: 50 }, (_, i) => Buffer.alloc(9000, i));
  const inflate = new Inflate({ maxOutputLength: 9000 });
  for (const [i, packet] of (await compress(messages)).entries()) {
    assert.equal(inflate.push(packet, Z_SYNC_FLUSH), true);
    assert.ok(messages[i].equals(inflate.result));
  }
});

test('invalid arguments throw', () => {
  for (const value of [5, 1e9, 'text', null, undefined, {}]) assert.throws(() => new Inflate().push(value, true), TypeError);
  for (const value of [0, -1, 1.5, NaN, Infinity, 2 ** 31, '10']) {
    assert.throws(() => new Inflate({ chunkSize: value }), RangeError);
    assert.throws(() => new Inflate({ maxOutputLength: value }), RangeError);
  }
});

test('checksums are verified for every length', () => {
  const random = generator(29);
  const data = Buffer.from(Array.from({ length: 9000 }, () => 128 + random(128)));
  for (const size of [...Array(140).keys(), 4095, 4096, 4097, 8191, 8192, 8193, 9000]) {
    const good = zlib.deflateSync(data.subarray(0, size));
    assert.ok(inflateSync(good).equals(data.subarray(0, size)), `size ${size}`);
    good[good.length - 1 - random(4)] ^= 1 << random(8);
    assert.throws(() => inflateSync(good), { code: 'Z_DATA_ERROR' });
  }
  const white = Buffer.alloc(3000000, 255);
  assert.ok(inflateSync(zlib.deflateSync(white)).equals(white));
});

test('text is decoded like a Buffer does', async () => {
  const texts = ['a', 'plain text', 'é', 'déjà vu 🎉', `${'x'.repeat(63)}é`, `${'x'.repeat(200)}日本`, '🎉'.repeat(5000), 'x'.repeat(100000)];
  const bytes = [...texts.map((text) => Buffer.from(text)), Buffer.from([0xff, 0xfe, 0x41, 0xe9]), Buffer.from([0xf0, 0x9f, 0x8e])];
  const inflate = new Inflate({ to: 'string' });
  const packets = await compress(bytes);
  packets.forEach((packet, i) => {
    assert.equal(inflate.push(packet, Z_SYNC_FLUSH), true);
    assert.equal(inflate.result, bytes[i].toString());
  });
  for (const value of [Buffer.alloc(0), ...bytes]) assert.equal(inflateSync(zlib.deflateSync(value), { to: 'string' }), value.toString());
});

test('inflateSync decodes, refuses and limits', () => {
  const random = generator(31);
  for (let i = 0; i < 300; i++) {
    const data = message(random, 1 + random(i % 10 === 0 ? 300000 : 3000));
    const packed = zlib.deflateSync(data, { level: 1 + random(9) });
    const result = inflateSync(packed);
    assert.ok(result.equals(data));
    inflateSync(zlib.deflateSync('something else'));
    assert.ok(result.equals(data));
    assert.throws(() => inflateSync(packed.subarray(0, random(packed.length))), { code: 'Z_BUF_ERROR' });
  }
  const bomb = zlib.deflateSync(Buffer.alloc(20000000));
  assert.throws(() => inflateSync(bomb, { maxOutputLength: 1000000 }), { code: 'Z_BUF_ERROR' });
  assert.throws(() => inflateSync([1, 2, 3]), { code: 'Z_DATA_ERROR' });
  assert.throws(() => inflateSync('text'), TypeError);
  assert.equal(inflateSync(zlib.deflateSync('after errors'), { to: 'string' }), 'after errors');
});
