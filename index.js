'use strict';

const native = require(`./prebuilds/${process.platform}-${process.arch}.node`);

if (!native.stateSize) throw new Error('this program does not provide the Node-API functions that zinflate needs');

const Z_NO_FLUSH = 0;
const Z_SYNC_FLUSH = 2;
const Z_FINISH = 4;
const Z_OK = 0;
const Z_STREAM_END = 1;
const Z_NEED_DICT = 2;
const Z_ERRNO = -1;
const Z_STREAM_ERROR = -2;
const Z_DATA_ERROR = -3;
const Z_MEM_ERROR = -4;
const Z_BUF_ERROR = -5;
const Z_VERSION_ERROR = -6;

const HISTORY = 32768;
const MARGIN = 1024;
const KEPT_CAPACITY = 1048576;
const COMPACT_AFTER = 131072;
const LARGEST_CHUNK = 1073741824;
const DEFAULT_LIMIT = 268435456;

const NEED_OUTPUT = 1;
const STREAM_END = 2;

const INPUT = 0;
const OUTPUT = 1;
const FLOOR = 2;
const PHASE = 3;
const FINISHED = 9;

function toBytes(data) {
  if (data instanceof Uint8Array) return data;
  if (data instanceof ArrayBuffer || Array.isArray(data)) return new Uint8Array(data);
  throw new TypeError('data must be a Uint8Array, an ArrayBuffer or an array of bytes');
}

function checkSize(name, value) {
  if (!Number.isSafeInteger(value) || value < 1 || value > LARGEST_CHUNK) throw new RangeError(`${name} must be an integer between 1 and ${LARGEST_CHUNK}`);
}

class Inflate {
  #state = new Uint8Array(native.stateSize);
  #cursor = new Uint32Array(this.#state.buffer, 0, 4);
  #output;
  #start = 0;
  #capacity;
  #text;
  #limit;

  constructor({ chunkSize = 65536, to = '', maxOutputLength = DEFAULT_LIMIT } = {}) {
    checkSize('chunkSize', chunkSize);
    checkSize('maxOutputLength', maxOutputLength);
    this.#limit = maxOutputLength;
    this.#capacity = HISTORY + MARGIN + chunkSize;
    this.#output = Buffer.allocUnsafeSlow(this.#capacity);
    this.#text = to === 'string';
    this.err = Z_OK;
    this.msg = null;
    this.result = null;
  }

  push(data, flush = false) {
    if (this.err < 0) return false;
    const input = toBytes(data);
    const cursor = this.#cursor;
    cursor[INPUT] = 0;
    let status = native.inflate(this.#state, input, this.#output, flush && this.#text ? this.#start : -1);
    if (typeof status === 'string') {
      if (this.#pending() > this.#limit) return this.#fail(Z_BUF_ERROR, 'output limit exceeded');
      this.err = cursor[PHASE] === FINISHED ? Z_STREAM_END : Z_OK;
      this.result = status;
      this.#release();
      return true;
    }
    while (status === NEED_OUTPUT && this.#pending() <= this.#limit) {
      this.#makeRoom(input.length);
      status = native.inflate(this.#state, input, this.#output, -1);
    }
    if (status < 0) return status === Z_DATA_ERROR ? this.#fail(Z_DATA_ERROR, 'data error') : this.#fail(Z_STREAM_ERROR, 'stream error');
    if (this.#pending() > this.#limit) return this.#fail(Z_BUF_ERROR, 'output limit exceeded');
    this.err = status === STREAM_END ? Z_STREAM_END : Z_OK;
    if (flush || status === STREAM_END) this.#finish();
    return true;
  }

  #pending() {
    return this.#cursor[OUTPUT] - this.#start;
  }

  #fail(code, message) {
    this.err = code;
    this.msg = message;
    this.result = null;
    this.#output = null;
    return false;
  }

  #finish() {
    const end = this.#cursor[OUTPUT];
    this.result = this.#text ? this.#output.toString('utf8', this.#start, end) : Buffer.from(this.#output.subarray(this.#start, end));
    this.#release();
  }

  #release() {
    const end = this.#cursor[OUTPUT];
    this.#start = end;
    if (this.#output.length > Math.max(KEPT_CAPACITY, this.#capacity)) this.#move(Buffer.allocUnsafeSlow(this.#capacity));
    else if (end > COMPACT_AFTER) this.#move(this.#output);
  }

  #makeRoom(size) {
    const pending = this.#pending();
    const large = pending > (this.#output.length - HISTORY) / 2;
    this.#move(large ? Buffer.allocUnsafeSlow(this.#nextLength(pending, size)) : this.#output);
  }

  #nextLength(pending, size) {
    const length = this.#output.length;
    const expected = HISTORY + MARGIN + Math.ceil((pending * size * 1.1) / Math.max(1, this.#cursor[INPUT]));
    return Math.max(length * 2, Math.min(expected, length * 16, HISTORY + MARGIN + this.#limit));
  }

  #move(target) {
    const cursor = this.#cursor;
    const drop = Math.max(0, this.#start - HISTORY);
    this.#output.copy(target, 0, drop, cursor[OUTPUT]);
    this.#output = target;
    this.#start -= drop;
    cursor[OUTPUT] -= drop;
    cursor[FLOOR] = Math.max(0, cursor[FLOOR] - drop);
  }
}

const HEADER = 20;
let shared = null;

function inflateSync(data, { to = '', maxOutputLength = DEFAULT_LIMIT } = {}) {
  const input = toBytes(data);
  checkSize('maxOutputLength', maxOutputLength);
  if (shared === null) {
    const state = new Uint8Array(native.stateSize);
    shared = { state, header: new Uint32Array(state.buffer, 0, HEADER), output: Buffer.allocUnsafeSlow(MARGIN + 65536) };
  }
  const { state, header } = shared;
  const text = to === 'string';
  let { output } = shared;
  header.fill(0);
  let status = native.inflate(state, input, output, text ? 0 : -1);
  while (status === NEED_OUTPUT && header[OUTPUT] <= maxOutputLength) {
    const expected = MARGIN + Math.ceil((header[OUTPUT] * input.length * 1.1) / Math.max(1, header[INPUT]));
    const larger = Buffer.allocUnsafeSlow(Math.max(output.length * 2, Math.min(expected, output.length * 32, MARGIN + maxOutputLength)));
    output.copy(larger, 0, 0, header[OUTPUT]);
    output = larger;
    if (output.length <= KEPT_CAPACITY) shared.output = output;
    status = native.inflate(state, input, output, text ? 0 : -1);
  }
  const size = header[OUTPUT];
  if (size > maxOutputLength) throw failure(Z_BUF_ERROR, 'output limit exceeded');
  if (typeof status === 'string' && header[PHASE] === FINISHED) return status;
  if (status !== STREAM_END) throw status < 0 ? failure(Z_DATA_ERROR, 'data error') : failure(Z_BUF_ERROR, 'unexpected end of data');
  if (text) return output.toString('utf8', 0, size);
  return output === shared.output ? Buffer.from(output.subarray(0, size)) : output.subarray(0, size);
}

function failure(errno, message) {
  return Object.assign(new Error(message), { errno, code: errno === Z_DATA_ERROR ? 'Z_DATA_ERROR' : 'Z_BUF_ERROR' });
}

module.exports = { Inflate, inflateSync, Z_NO_FLUSH, Z_SYNC_FLUSH, Z_FINISH, Z_OK, Z_STREAM_END, Z_NEED_DICT, Z_ERRNO, Z_STREAM_ERROR, Z_DATA_ERROR, Z_MEM_ERROR, Z_BUF_ERROR, Z_VERSION_ERROR };
