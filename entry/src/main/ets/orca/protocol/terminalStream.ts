// Mobile terminal streams are binary frames, not JSON envelopes:
// 16-byte header (kind 0x74, version 1, opcode, reserved, streamId u32 LE, seq u64 LE) + payload.
import { utf8Decode } from '../core/bytes';

const TERMINAL_STREAM_KIND: number = 0x74;
const TERMINAL_STREAM_VERSION: number = 1;
const HEADER_BYTES: number = 16;

export const TERMINAL_OP_OUTPUT: number = 1;
export const TERMINAL_OP_SNAPSHOT_START: number = 2;
export const TERMINAL_OP_SNAPSHOT_CHUNK: number = 3;
export const TERMINAL_OP_SNAPSHOT_END: number = 4;
export const TERMINAL_OP_RESIZED: number = 5;
export const TERMINAL_OP_ERROR: number = 6;

export class TerminalStreamFrame {
  opcode: number = 0;
  streamId: number = 0;
  seq: number = 0;
  payload: Uint8Array = new Uint8Array(0);
}

export function decodeTerminalStreamFrame(bytes: Uint8Array): TerminalStreamFrame | null {
  if (bytes.length < HEADER_BYTES || bytes[0] !== TERMINAL_STREAM_KIND ||
    bytes[1] !== TERMINAL_STREAM_VERSION) {
    return null;
  }
  const frame = new TerminalStreamFrame();
  frame.opcode = bytes[2];
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  frame.streamId = view.getUint32(4, true);
  frame.seq = view.getUint32(8, true) * 0x100000000 + view.getUint32(12, true);
  frame.payload = bytes.subarray(HEADER_BYTES);
  return frame;
}

export function frameText(frame: TerminalStreamFrame): string {
  return utf8Decode(frame.payload);
}