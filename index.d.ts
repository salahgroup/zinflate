/// <reference types="node" />

export interface InflateOptions {
  chunkSize?: number;
  to?: 'string' | '';
  maxOutputLength?: number;
}

export class Inflate {
  constructor(options?: InflateOptions);
  err: number;
  msg: string | null;
  result: string | Buffer | null;
  push(data: Uint8Array | ArrayBuffer | readonly number[], flush?: boolean | number): boolean;
}

export interface InflateSyncOptions {
  maxOutputLength?: number;
}

export function inflateSync(data: Uint8Array | ArrayBuffer | readonly number[], options: InflateSyncOptions & { to: 'string' }): string;
export function inflateSync(data: Uint8Array | ArrayBuffer | readonly number[], options?: InflateSyncOptions): Buffer;

export const Z_NO_FLUSH: 0;
export const Z_SYNC_FLUSH: 2;
export const Z_FINISH: 4;
export const Z_OK: 0;
export const Z_STREAM_END: 1;
export const Z_STREAM_ERROR: -2;
export const Z_DATA_ERROR: -3;
export const Z_BUF_ERROR: -5;
