<div align="center">

<img src="https://raw.githubusercontent.com/salahgroup/zinflate/main/assets/logo.svg" width="112" alt="zinflate logo">

# zinflate

**Fast synchronous streaming zlib decompression for Node.js and Bun, written in Zig.**

[![npm version](https://img.shields.io/npm/v/zinflate?color=0a8f6e)](https://www.npmjs.com/package/zinflate)
[![License: MIT](https://img.shields.io/badge/license-MIT-0a8f6e)](https://github.com/salahgroup/zinflate/blob/main/LICENSE)
![Zero dependencies](https://img.shields.io/badge/dependencies-0-0a8f6e)
![TypeScript types included](https://img.shields.io/badge/types-included-3178c6)
![Linux, macOS and Windows](https://img.shields.io/badge/platform-Linux%20%7C%20macOS%20%7C%20Windows-475569)

[Install](#install) · [Quick start](#quick-start) · [API](#api) · [Performance](#performance) · [Security](#security)

</div>

zinflate decompresses many small messages that share one zlib stream, such as the Discord gateway with `compress=zlib-stream`. Each message is ready as soon as `push` returns: no callback, no promise, no event.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/salahgroup/zinflate/main/assets/benchmark-dark.svg">
  <img src="https://raw.githubusercontent.com/salahgroup/zinflate/main/assets/benchmark-light.svg" width="760" alt="Time per 725-byte chat message on one shared stream in Node.js: zinflate 4.06 µs, zlib-sync 5.07 µs, fast-zlib 6.07 µs, @mineygg/zlibsync-rs 6.38 µs, minizlib 8.58 µs, fflate 15.8 µs, @stardazed/zlib 24.9 µs, pako 30.9 µs, node:zlib 40.4 µs">
</picture>

## Features

- **Fast**: first in all 16 of our measurements, against 14 npm libraries and the built-in functions of Node.js and Bun.
- **Synchronous and streaming**: the state of the stream is kept from one message to the next.
- **Nothing to compile**: prebuilt binaries, no dependency, no install script.
- **Bounded memory**: a small packet cannot expand without limit.
- **Familiar**: same interface as [`zlib-sync`](https://www.npmjs.com/package/zlib-sync) for streams flushed after each message.

## Install

```sh
npm install zinflate
```

```sh
bun add zinflate
```

Requires Node.js 18 or later, or Bun.

| Platform | x64 | arm64 |
|---|---|---|
| Linux | Tested with Node.js 18, 24, 26 and Bun | Tested with Node.js 18 and 24 |
| macOS | Tested with Node.js 18 and 24 | Tested with Node.js 18, 24 and Bun |
| Windows | Tested with Node.js 18, 24 and Bun | Tested with Node.js 24 |

Alpine Linux is tested on x64.

## Quick start

### A stream of messages

```js
const { Inflate, Z_SYNC_FLUSH } = require('zinflate');

const inflate = new Inflate({ to: 'string' });

socket.on('message', (data) => {
  const complete = data.length >= 4 && data.readUInt32BE(data.length - 4) === 0x0000ffff;
  if (!inflate.push(data, complete && Z_SYNC_FLUSH)) throw new Error(inflate.msg);
  if (complete) handle(JSON.parse(inflate.result));
});
```

Use one `Inflate` per connection, and create a new one when the connection restarts.

### One complete buffer

```js
const { inflateSync } = require('zinflate');

const bytes = inflateSync(data);
const text = inflateSync(data, { to: 'string' });
```

### Coming from zlib-sync

```diff
- const { Inflate, Z_SYNC_FLUSH } = require('zlib-sync');
+ const { Inflate, Z_SYNC_FLUSH } = require('zinflate');
```

`push`, `result`, `err`, `msg`, `chunkSize` and `to: 'string'` work the same way for this use. Other `zlib-sync` options are ignored.

### With discord.js

discord.js and `@discordjs/ws` load `zlib-sync` by name. Install zinflate under that name, with no change to your code:

```sh
npm install zlib-sync@npm:zinflate
```

## API

### `new Inflate(options)`

| Option | Default | Description |
|---|---|---|
| `to` | `''` | `'string'` returns UTF-8 text, otherwise a `Buffer` |
| `chunkSize` | `65536` | Initial output space, in bytes. It grows when needed |
| `maxOutputLength` | `268435456` | Largest decompressed message, in bytes, up to 1 GiB |

### `inflate.push(data, flush)`

Takes a `Uint8Array`, an `ArrayBuffer` or an array of bytes. With `flush`, or at the end of the stream, `inflate.result` holds everything decompressed since the last result.

Returns `false` on error. `inflate.err` is then negative, `inflate.msg` describes the error and the stream refuses further data: create a new `Inflate`.

| `inflate.err` | Meaning |
|---|---|
| `Z_OK` | Ready for more data |
| `Z_STREAM_END` | The stream is finished |
| `Z_DATA_ERROR` | The data is not valid zlib |
| `Z_BUF_ERROR` | The message is larger than `maxOutputLength` |

### `inflateSync(data, options)`

Decompresses one complete zlib buffer and returns a `Buffer`, or text with `to: 'string'`. Accepts `maxOutputLength`. Throws an error whose `code` is `Z_DATA_ERROR` or `Z_BUF_ERROR`.

### Limits

zinflate reads the zlib format only. It does not compress, does not read gzip or raw deflate, and refuses preset dictionaries.

## Performance

In Node.js, zinflate is 1.1 to 1.5 times as fast as `zlib-sync` on a shared stream, and 1.3 to 1.6 times as fast as the built-in `node:zlib` on independent messages, depending on message size.

<details>
<summary><b>One stream shared by all messages, text output</b></summary>

**Node.js 26.15.1**

| | small, 210 B | chat, 725 B | medium, 6166 B | large, 596105 B |
|---|--:|--:|--:|--:|
| zinflate | **0.68 µs** | **4.06 µs** | **12.2 µs** | **907.2 µs** |
| zlib-sync | 0.78 µs | 5.07 µs | 17.9 µs | 1.05 ms |
| fast-zlib | 1.61 µs | 6.07 µs | 20.1 µs | 1.52 ms |
| @mineygg/zlibsync-rs | 1.60 µs | 6.38 µs | 20.1 µs | 1.08 ms |
| minizlib | 3.87 µs | 8.58 µs | 22.6 µs | 1.54 ms |
| fflate | 4.08 µs | 15.8 µs | 56.9 µs | 5.39 ms |
| @stardazed/zlib | 6.24 µs | 24.9 µs | 87.7 µs | 5.98 ms |
| pako | 22.9 µs | 30.9 µs | 74.5 µs | 5.21 ms |
| node:zlib (async) | 45.5 µs | 40.4 µs | 63.6 µs | 2.39 ms |

**Bun 1.4.4, where `zlib-sync` does not load**

| | small, 210 B | chat, 725 B | medium, 6166 B | large, 596105 B |
|---|--:|--:|--:|--:|
| zinflate | **0.98 µs** | **4.49 µs** | **14.4 µs** | **938.5 µs** |
| fast-zlib | 2.10 µs | 6.27 µs | 22.7 µs | 1.61 ms |
| @mineygg/zlibsync-rs | 1.77 µs | 9.10 µs | 23.5 µs | 1.16 ms |
| minizlib | 4.27 µs | 9.79 µs | 27.1 µs | 1.59 ms |
| @stardazed/zlib | 4.24 µs | 26.7 µs | 101.5 µs | 6.22 ms |
| pako | 21.7 µs | 37.6 µs | 72.8 µs | 4.52 ms |
| fflate | 10.4 µs | 43.4 µs | 230.8 µs | 17.00 ms |
| node:zlib (async) | 45.3 µs | 52.2 µs | 72.8 µs | 2.16 ms |

</details>

<details>
<summary><b>Independent messages, bytes output</b></summary>

**Node.js 26.15.1**

| | small, 210 B | chat, 725 B | medium, 6166 B | large, 596105 B |
|---|--:|--:|--:|--:|
| zinflate | **3.01 µs** | **4.98 µs** | **13.4 µs** | **875.9 µs** |
| node:zlib | 4.71 µs | 7.04 µs | 17.0 µs | 1.32 ms |
| libdeflate-wasm | 5.20 µs | 7.75 µs | 35.6 µs | 2.12 ms |
| @gmod/inflate (async) | 5.75 µs | 7.84 µs | 33.5 µs | 1.93 ms |
| @r1ck404/fast-pako | 6.01 µs | 8.27 µs | 19.5 µs | 1.12 ms |
| zlib-sync | 23.8 µs | 27.0 µs | 24.5 µs | 1.51 ms |
| tiny-inflate | 13.2 µs | 27.4 µs | 72.9 µs | 5.61 ms |
| browserify-zlib | 30.1 µs | 33.1 µs | 70.7 µs | 5.08 ms |
| @mineygg/zlibsync-rs | 35.4 µs | 39.6 µs | 49.8 µs | 1.66 ms |
| zlibjs | 30.0 µs | 44.5 µs | 81.1 µs | 5.60 ms |
| pako | 44.6 µs | 51.0 µs | 90.0 µs | 4.64 ms |
| @stardazed/zlib | 52.3 µs | 70.0 µs | 112.6 µs | 5.65 ms |
| fflate | 175.6 µs | 183.4 µs | 251.2 µs | 5.87 ms |
| uzip | 189.5 µs | 192.2 µs | 214.5 µs | 3.62 ms |

**Bun 1.4.4**

| | small, 210 B | chat, 725 B | medium, 6166 B | large, 596105 B |
|---|--:|--:|--:|--:|
| zinflate | **3.27 µs** | **5.06 µs** | **14.1 µs** | **817.7 µs** |
| Bun.inflateSync zlib | 4.04 µs | 6.38 µs | 18.6 µs | 983.9 µs |
| @gmod/inflate (async) | 4.46 µs | 6.67 µs | 35.8 µs | 2.21 ms |
| libdeflate-wasm | 4.40 µs | 7.01 µs | 39.7 µs | 2.34 ms |
| @r1ck404/fast-pako | 5.57 µs | 8.15 µs | 21.5 µs | 1.06 ms |
| node:zlib | 7.67 µs | 8.64 µs | 20.5 µs | 1.45 ms |
| Bun.inflateSync libdeflate | 10.8 µs | 18.0 µs | 33.7 µs | 1.61 ms |
| browserify-zlib | 22.4 µs | 20.7 µs | 71.3 µs | 5.65 ms |
| zlibjs | 24.9 µs | 26.1 µs | 72.1 µs | 6.34 ms |
| tiny-inflate | 12.2 µs | 30.6 µs | 90.2 µs | 6.18 ms |
| pako | 32.1 µs | 31.0 µs | 72.8 µs | 4.31 ms |
| @mineygg/zlibsync-rs | 35.4 µs | 38.3 µs | 49.0 µs | 1.68 ms |
| @stardazed/zlib | 46.6 µs | 69.8 µs | 125.2 µs | 6.09 ms |
| uzip | 87.6 µs | 88.9 µs | 121.6 µs | 3.47 ms |
| fflate | 99.4 µs | 122.8 µs | 269.1 µs | 18.21 ms |

</details>

<details>
<summary><b>How it was measured</b></summary>

- Machine: Xeon Gold 6230. Best of several rounds, each library alone in its own process.
- `chat` is a Discord message with accents and emojis.
- `@r1ck404/fast-pako` is missing from the shared stream because it only delivers output when its buffer is full or the stream ends.
- `@darkcord/zlib` does not compile on Node.js 26.
- `Bun.inflateSync` and `@gmod/inflate` read raw deflate, so they do not verify the zlib checksum here.
- On x64, a version for processors with AVX2 and BMI2 is chosen when the module loads.

</details>

Results depend on the processor and the data: measure with yours. From a clone of this repository:

```sh
cd bench && npm install && cd ..
npm run bench
```

## Security

- **Bounds checks stay on** in the released binaries, except in the main decoding loop, which checks the input, the output and the distance itself on every turn.
- **That loop is tested between forbidden memory pages**, where reading or writing one byte too far crashes the process: `npm run fuzz`, on Linux with Zig.
- **Output is limited** by `maxOutputLength`, so a small packet cannot fill the memory. Lower it if you know the size of your messages.
- **Tested against zlib** on damaged streams: what zlib accepts gives the same bytes, and what it refuses is refused. One exception: zinflate always allows the full 32 KiB window, even when the header declares a smaller one.
- **The Adler-32 checksum is verified** at the end of a stream. A stream that never ends, like the Discord gateway, has none to verify.

Please report vulnerabilities [privately](https://github.com/salahgroup/zinflate/security/advisories/new), not in a public issue.

## Development

Building needs [Zig 0.17.1](https://ziglang.org/download/). Testing does not.

| Command | |
|---|---|
| `npm test` | Run the tests |
| `npm run build` | Build the six binaries into `prebuilds/` |
| `npm run fuzz` | Test the decoding loop between forbidden memory pages (Linux) |
| `npm run bench` | Run the benchmark |
| `npm run compat` | Run `@discordjs/ws` on zinflate, after `npm install` in `compat/` |

Bug reports and pull requests are welcome.

## License

[MIT](https://github.com/salahgroup/zinflate/blob/main/LICENSE) © salahgroup
