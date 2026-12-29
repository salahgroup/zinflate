import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createRequire } from 'node:module';
import test from 'node:test';
import zlib from 'node:zlib';
import { WebSocketServer } from 'ws';

const COUNT = 300;
const session_start_limit = { total: 1000, remaining: 1000, reset_after: 0, max_concurrency: 1 };
const content = (index) => `été 🎉 ${'x'.repeat(index * 20)}`;

async function gateway(afterIdentify) {
  const server = new WebSocketServer({ port: 0, host: '127.0.0.1' });
  await once(server, 'listening');
  const url = `ws://127.0.0.1:${server.address().port}`;
  const requests = [];
  server.on('connection', (socket, request) => {
    requests.push(request.url);
    const deflate = zlib.createDeflate();
    let parts = [];
    deflate.on('data', (part) => parts.push(part));
    const send = (payload, split) => new Promise((resolve) => {
      deflate.write(JSON.stringify(payload));
      deflate.flush(zlib.constants.Z_SYNC_FLUSH, () => {
        const packet = Buffer.concat(parts);
        parts = [];
        if (split) {
          socket.send(packet.subarray(0, 9));
          socket.send(packet.subarray(9));
        } else socket.send(packet);
        resolve();
      });
    });
    socket.on('message', async (data) => {
      if (JSON.parse(data).op !== 2) return;
      await send({ op: 0, t: 'READY', s: 1, d: { session_id: 'x', resume_gateway_url: url, user: { id: '1' }, guilds: [] } });
      await afterIdentify(socket, send);
    });
    send({ op: 10, d: { heartbeat_interval: 45000 } });
  });
  return { url, server, requests };
}

function connect(library, url) {
  const gatewayInformation = { url, shards: 1, session_start_limit };
  const compression = library.CompressionMethod.ZlibSync ?? library.CompressionMethod.ZlibStream;
  const manager = new library.WebSocketManager({ token: 'test', intents: 0, shardCount: 1, compression, rest: { get: async () => gatewayInformation } });
  return { manager, ready: () => manager.connect({ gatewayInformation }) };
}

async function close(manager, server) {
  await manager.destroy();
  for (const client of server.clients) client.terminate();
  server.close();
}

test('zlib-sync is zinflate', () => {
  assert.equal(createRequire(import.meta.url)('zlib-sync/package.json').name, 'zinflate');
});

for (const name of ['discordjs-ws-1', 'discordjs-ws-2']) {
  const library = await import(name);

  test(`${name} receives every message`, { timeout: 30000 }, async () => {
    const { url, server, requests } = await gateway(async (socket, send) => {
      for (let index = 0; index < COUNT; index++) await send({ op: 0, t: 'MESSAGE_CREATE', s: index + 2, d: { content: content(index) } }, index % 3 === 0);
    });
    const { manager, ready } = connect(library, url);
    const received = [];
    const done = new Promise((resolve) => {
      manager.on(library.WebSocketShardEvents.Dispatch, (event) => {
        const payload = event.data ?? event;
        if (payload.t === 'MESSAGE_CREATE' && received.push(payload.d.content) === COUNT) resolve();
      });
    });
    await ready();
    await done;
    await close(manager, server);
    assert.match(requests[0], /compress=zlib-stream/);
    assert.deepEqual(received, Array.from({ length: COUNT }, (_, index) => content(index)));
  });
}
