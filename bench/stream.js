'use strict';

const SYNC = 2;
const join = (parts) => (parts.length === 1 ? Buffer.from(parts[0].buffer, parts[0].byteOffset, parts[0].length) : Buffer.concat(parts)).toString();
const zlibLike = (load) => async () => {
  const { Inflate } = await load();
  return () => {
    const inflate = new Inflate({ to: 'string' });
    return (packet) => {
      inflate.push(packet, SYNC);
      return inflate.result;
    };
  };
};
const pakoLike = (load) => async () => {
  const module = await load();
  const Inflate = module.Inflate ?? module.default.Inflate;
  return () => {
    const inflate = new Inflate();
    return (packet) => {
      inflate.push(packet, SYNC);
      const text = join(inflate.chunks);
      inflate.chunks = [];
      return text;
    };
  };
};

module.exports = {
  zinflate: zlibLike(() => require('..')),
  'zlib-sync': zlibLike(() => require('zlib-sync')),
  '@mineygg/zlibsync-rs': async () => {
    const { Inflate } = await import('@mineygg/zlibsync-rs');
    return () => {
      const inflate = new Inflate({ to: 'string' });
      return (packet) => {
        inflate.push(packet, SYNC);
        return inflate.result;
      };
    };
  },
  'fast-zlib': async () => {
    const { Inflate } = require('fast-zlib');
    return () => {
      const inflate = new Inflate();
      return (packet) => inflate.process(packet).toString();
    };
  },
  pako: pakoLike(() => require('pako')),
  fflate: async () => {
    const { Unzlib } = require('fflate');
    return () => {
      let parts = [];
      const inflate = new Unzlib((part) => parts.push(part));
      return (packet) => {
        inflate.push(packet, false);
        const text = join(parts);
        parts = [];
        return text;
      };
    };
  },
  minizlib: async () => {
    const { Inflate } = require('minizlib');
    return () => {
      const inflate = new Inflate({});
      return (packet) => {
        inflate.write(packet);
        inflate.flush(SYNC);
        const parts = [];
        for (let part; (part = inflate.read()); ) parts.push(part);
        return join(parts);
      };
    };
  },
  '@stardazed/zlib': async () => {
    const { Inflater } = require('./node_modules/@stardazed/zlib/dist/sd-zlib.umd.js');
    return () => {
      const inflate = new Inflater();
      return (packet) => join(inflate.append(packet));
    };
  },
  'node:zlib (async)': async () => {
    const zlib = require('node:zlib');
    return () => {
      const inflate = zlib.createInflate();
      let parts = [];
      inflate.on('data', (part) => parts.push(part));
      const decode = (packet) =>
        new Promise((resolve) => {
          inflate.write(packet);
          inflate.flush(SYNC, () => {
            const text = join(parts);
            parts = [];
            resolve(text);
          });
        });
      decode.waits = true;
      return decode;
    };
  },
};
