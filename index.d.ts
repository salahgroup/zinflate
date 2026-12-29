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

export const Z_NO_FLUSH: number;
export const Z_SYNC_FLUSH: number;
export const Z_FINISH: number;
export const Z_OK: number;
export const Z_STREAM_END: number;
export const Z_NEED_DICT: number;
export const Z_ERRNO: number;
export const Z_STREAM_ERROR: number;
export const Z_DATA_ERROR: number;
export const Z_MEM_ERROR: number;
export const Z_BUF_ERROR: number;
export const Z_VERSION_ERROR: number;
