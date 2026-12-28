'use strict';

const zlib = require('node:zlib');

const words = 'message channel guild member roles nick avatar joined hello yes no maybe later thanks'.split(' ');
const french = 'salut ok été où ça marche déjà le serveur 🎉 demain peut être voilà jeu vocal merci 😂 lol bien fait quand même à plus'.split(' ');
let seed = 1;
const random = (limit) => (seed = (seed * 48271) % 2147483647) % limit;
const id = () => String(1e18 + random(1e9));
const sentence = (list) => Array.from({ length: 3 + random(20) }, () => list[random(list.length)]).join(' ');

function event(size) {
  const members = Array.from({ length: size }, () => ({ user: { id: id(), username: `user${random(1e6)}` }, roles: Array.from({ length: random(8) }, id) }));
  return { t: 'MESSAGE_CREATE', s: random(1e6), op: 0, d: { id: id(), channel_id: id(), content: sentence(words), members } };
}

function chat() {
  const author = { id: id(), username: `user${random(1e6)}`, global_name: `Zoé ${random(1e6)}`, avatar: random(1e9).toString(16) + random(1e9).toString(16), discriminator: '0', public_flags: random(4096), clan: null };
  const member = { roles: Array.from({ length: random(9) }, id), nick: null, joined_at: new Date(16e11 + random(1e9)).toISOString(), flags: 0 };
  return { t: 'MESSAGE_CREATE', s: random(1e6), op: 0, d: { type: 0, tts: false, timestamp: new Date(17e11 + random(1e9)).toISOString(), pinned: false, nonce: id(), mentions: [], mention_roles: [], member, id: id(), embeds: [], content: sentence(french), channel_id: id(), author, attachments: [], guild_id: id() } };
}

const sets = [
  ['small', 20000, () => event(0)],
  ['chat', 8000, chat],
  ['medium', 3000, () => event(40)],
  ['large', 40, () => event(4000)],
];

async function stream(messages) {
  const deflate = zlib.createDeflate();
  const packets = [];
  let parts = [];
  deflate.on('data', (part) => parts.push(part));
  for (const message of messages) {
    deflate.write(message);
    await new Promise((resolve) => deflate.flush(zlib.constants.Z_SYNC_FLUSH, resolve));
    packets.push(Buffer.concat(parts));
    parts = [];
  }
  return packets;
}

exports.load = async (mode, only) => {
  const result = [];
  for (const [name, count, make] of sets) {
    seed = 1;
    if (only && !only.includes(name)) continue;
    const messages = Array.from({ length: count }, () => JSON.stringify(make()));
    const packets = mode === 'stream' ? await stream(messages) : messages.map((message) => zlib.deflateSync(message));
    result.push({ name, messages, packets, bytes: Math.round(messages.reduce((sum, message) => sum + Buffer.byteLength(message), 0) / count) });
  }
  return result;
};
