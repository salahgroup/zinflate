'use strict';

const raw = (data) => data.subarray(2, data.length - 4);
const node = async () => {
  const zlib = require('node:zlib');
  return (data) => zlib.inflateSync(data);
};
const zlibLike = (load) => async () => {
  const { Inflate } = await load();
  return (data) => {
    const inflate = new Inflate({});
    inflate.push(data, 4);
    return inflate.result;
  };
};

module.exports = {
  zinflate: async () => {
    const { inflateSync } = require('..');
    return (data) => inflateSync(data);
  },
  'node:zlib': node,
  'Bun.inflateSync zlib': async () => (data) => Bun.inflateSync(raw(data), { library: 'zlib' }),
  'Bun.inflateSync libdeflate': async () => (data) => Bun.inflateSync(raw(data), { library: 'libdeflate' }),
  'libdeflate-wasm': async () => {
    const module = await import('libdeflate-wasm');
    module.initSync(require('fs').readFileSync(`${__dirname}/node_modules/libdeflate-wasm/dist/libdeflate.wasm`));
    return (data) => module.unzlib(data);
  },
  '@gmod/inflate (async)': async () => {
    const { inflateRawUnknownSize } = await import('@gmod/inflate');
    const decode = (data) => inflateRawUnknownSize(raw(data));
    decode.waits = true;
    return decode;
  },
  'zlib-sync': zlibLike(() => require('zlib-sync')),
  '@mineygg/zlibsync-rs': zlibLike(() => import('@mineygg/zlibsync-rs')),
  '@r1ck404/fast-pako': async () => {
    const module = await import('@r1ck404/fast-pako');
    const inflate = module.inflate ?? module.default.inflate;
    return (data) => inflate(data);
  },
  pako: async () => {
    const { inflate } = require('pako');
    return (data) => inflate(data);
  },
  fflate: async () => {
    const { unzlibSync } = require('fflate');
    return (data) => unzlibSync(data);
  },
  'tiny-inflate': async () => {
    const inflate = require('tiny-inflate');
    return (data, size) => inflate(raw(data), new Uint8Array(size));
  },
  uzip: async () => {
    const { inflate } = require('uzip');
    return (data) => inflate(data);
  },
  zlibjs: async () => {
    const { inflateSync } = require('zlibjs');
    return (data) => inflateSync(data);
  },
  'browserify-zlib': async () => {
    const { inflateSync } = require('browserify-zlib');
    return (data) => inflateSync(data);
  },
  '@stardazed/zlib': async () => {
    const { inflate } = require('./node_modules/@stardazed/zlib/dist/sd-zlib.umd.js');
    return (data) => inflate(data);
  },
};
