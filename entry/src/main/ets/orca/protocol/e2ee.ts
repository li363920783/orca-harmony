// Orca mobile E2EE v2 client handshake and framing, mirroring
// src/shared/remote-runtime/e2ee (paired-e2ee-v2-client-session, mobile-e2ee-v2-contract,
// mobile-e2ee-v2-framing, paired-e2ee-v2-key-schedule).
//
// Flow: send plaintext e2ee_hello -> receive plaintext e2ee_ready -> derive keys ->
// send sealed e2ee_auth -> receive sealed e2ee_authenticated -> sealed RPC frames.
// Every sealed frame is base64 text on the wire (sealText returns base64).

import {
  concatBytes,
  decodeCanonicalBase64,
  encodeBase64,
  equalBytes,
  utf8Decode,
  utf8Encode
} from '../core/bytes'
import { hkdfSha256, sha256 } from '../core/sha256'
import { boxSharedKey, secretboxOpen, secretboxSeal, x25519Base } from '../core/nacl'

export const E2EE_PROTOCOL = 'orca-mobile-e2ee'
export const E2EE_TRANSCRIPT_DOMAIN = 'orca-mobile-e2ee/v2/transcript'
const SALT_LABEL = 'orca-mobile-e2ee/v2/salt\0'
const INFO_LABEL = 'orca-mobile-e2ee/v2/session\0'
const FRAME_VERSION = 2
const NONCE_LENGTH = 24
const SESSION_ID_LENGTH = 32
const HEADER_LENGTH = SESSION_ID_LENGTH + 1 + 1 + 8
const SECRETBOX_OVERHEAD = 16
const KEY_LENGTH = 32

export type E2EETransport = 'direct' | 'relay'

export type RandomSource = (length: number) => Uint8Array

export interface E2EEKeyPair {
  publicKey: Uint8Array
  secretKey: Uint8Array
}

export interface E2EEContext {
  protocol: string
  initiator: string
  responder: string
  transport: string
  relayHostId?: string
}

export interface E2EEHello {
  type: string
  v: number
  clientPublicKeyB64: string
  clientNonceB64: string
  capabilities: E2EECapabilities
  context: E2EEContext
}

export interface E2EECapabilities {
  framing: number[]
  payloadKinds: string[]
}

export interface E2EESelection {
  framing: number
  payloadKinds: string[]
}

export interface E2EEReady {
  type: string
  v: number
  desktopPublicKeyB64: string
  clientNonceB64: string
  desktopNonceB64: string
  selection: E2EESelection
  context: E2EEContext
}

export interface E2EEKeySchedule {
  mobileToDesktopKey: Uint8Array
  desktopToMobileKey: Uint8Array
  sessionId: Uint8Array
  transcriptHash: Uint8Array
}

/** A permissive view of JSON.parse output before the exact-shape checks run. */
export interface E2EReadyLike {
  type?: string
  v?: number
  desktopPublicKeyB64?: string
  clientNonceB64?: string
  desktopNonceB64?: string
  selection?: E2EESelection
  context?: E2EEContext
}

export interface E2EEAuthReply {
  type: string
  v: number
  transcriptHashB64: string
}

/** Fresh NaCl-style X25519 keypair: 32 random secret bytes, public = scalarmult_base(secret). */
export function createKeyPair(randomBytes: RandomSource): E2EEKeyPair {
  const secretKey = randomBytes(KEY_LENGTH)
  if (secretKey.length !== KEY_LENGTH) {
    throw new Error('random source returned the wrong key length')
  }
  return { publicKey: x25519Base(secretKey), secretKey: secretKey }
}

export function createClientNonce(randomBytes: RandomSource): Uint8Array {
  const nonce = randomBytes(32)
  if (nonce.length !== 32) {
    throw new Error('random source returned the wrong nonce length')
  }
  return nonce
}

export function buildClientHello(
  keyPair: E2EEKeyPair,
  clientNonce: Uint8Array,
  transport: E2EETransport,
  relayHostId?: string
): E2EEHello {
  const context: E2EEContext = {
    protocol: E2EE_PROTOCOL,
    initiator: 'mobile',
    responder: 'desktop',
    transport: transport
  }
  if (relayHostId !== undefined) {
    context.relayHostId = relayHostId
  }
  return {
    type: 'e2ee_hello',
    v: 2,
    clientPublicKeyB64: encodeBase64(keyPair.publicKey),
    clientNonceB64: encodeBase64(clientNonce),
    capabilities: { framing: [2], payloadKinds: ['text', 'binary'] },
    context: context
  }
}

export function serializeHello(hello: E2EEHello): string {
  return JSON.stringify(hello)
}

/** Parse a ready object; null unless it is exactly the shape a v2 hello accepts. */
export function parseReady(value: E2EReadyLike | null): E2EEReady | null {
  if (value === null) {
    return null
  }
  const v = value as E2EEReady
  if (v.type !== 'e2ee_ready' || v.v !== 2) {
    return null
  }
  if (v.selection === undefined || v.selection.framing !== 2) {
    return null
  }
  const kinds = v.selection.payloadKinds
  if (kinds === undefined || kinds.length !== 2 || kinds[0] !== 'text' || kinds[1] !== 'binary') {
    return null
  }
  if (v.context === undefined || v.context.protocol !== E2EE_PROTOCOL ||
    v.context.initiator !== 'mobile' || v.context.responder !== 'desktop') {
    return null
  }
  if (v.context.transport !== 'direct' && v.context.transport !== 'relay') {
    return null
  }
  return v
}

/** Transcript exactly as encodeMobileE2EEV2Transcript builds it. */
export function encodeTranscript(hello: E2EEHello, ready: E2EEReady): Uint8Array {
  const clientPublicKey = decodeCanonicalBase64(hello.clientPublicKeyB64)
  const clientNonce = decodeCanonicalBase64(hello.clientNonceB64)
  const desktopPublicKey = decodeCanonicalBase64(ready.desktopPublicKeyB64)
  const desktopNonce = decodeCanonicalBase64(ready.desktopNonceB64)
  if (clientPublicKey === null || clientNonce === null ||
    desktopPublicKey === null || desktopNonce === null) {
    throw new Error('handshake carries a non-canonical base64 key')
  }

  const parts: Uint8Array[] = []
  appendField(parts, 'domain', utf8Encode(E2EE_TRANSCRIPT_DOMAIN))
  appendField(parts, 'mobile-to-desktop.type', utf8Encode(hello.type))
  appendField(parts, 'mobile-to-desktop.version', uint32(hello.v))
  appendField(parts, 'mobile-to-desktop.client-public-key', clientPublicKey)
  appendField(parts, 'mobile-to-desktop.client-nonce', clientNonce)
  appendField(parts, 'mobile-to-desktop.capabilities.framing', encodeNumberList(hello.capabilities.framing))
  appendField(parts, 'mobile-to-desktop.capabilities.payload-kinds', encodeStringList(hello.capabilities.payloadKinds))
  appendField(parts, 'mobile-to-desktop.context.protocol', utf8Encode(hello.context.protocol))
  appendField(parts, 'mobile-to-desktop.context.initiator', utf8Encode(hello.context.initiator))
  appendField(parts, 'mobile-to-desktop.context.responder', utf8Encode(hello.context.responder))
  appendField(parts, 'mobile-to-desktop.context.transport', utf8Encode(hello.context.transport))
  appendField(parts, 'mobile-to-desktop.context.relay-host-id', utf8Encode(hello.context.relayHostId !== undefined ? hello.context.relayHostId : ''))
  appendField(parts, 'desktop-to-mobile.type', utf8Encode(ready.type))
  appendField(parts, 'desktop-to-mobile.version', uint32(ready.v))
  appendField(parts, 'desktop-to-mobile.desktop-public-key', desktopPublicKey)
  appendField(parts, 'desktop-to-mobile.client-nonce-echo', clientNonce)
  appendField(parts, 'desktop-to-mobile.desktop-nonce', desktopNonce)
  appendField(parts, 'desktop-to-mobile.selection.framing', uint32(ready.selection.framing))
  appendField(parts, 'desktop-to-mobile.selection.payload-kinds', encodeStringList(ready.selection.payloadKinds))
  appendField(parts, 'desktop-to-mobile.context.protocol', utf8Encode(ready.context.protocol))
  appendField(parts, 'desktop-to-mobile.context.initiator', utf8Encode(ready.context.initiator))
  appendField(parts, 'desktop-to-mobile.context.responder', utf8Encode(ready.context.responder))
  appendField(parts, 'desktop-to-mobile.context.transport', utf8Encode(ready.context.transport))
  appendField(parts, 'desktop-to-mobile.context.relay-host-id', utf8Encode(ready.context.relayHostId !== undefined ? ready.context.relayHostId : ''))
  return concatBytes(parts)
}

/** HKDF input order and labels from paired-e2ee-v2-key-schedule.ts. */
export function deriveKeySchedule(args: {
  sharedSecret: Uint8Array
  transcript: Uint8Array
  clientNonce: Uint8Array
  desktopNonce: Uint8Array
}): E2EEKeySchedule {
  const transcriptHash = sha256(args.transcript)
  const salt = sha256(concatBytes([utf8Encode(SALT_LABEL), args.clientNonce, args.desktopNonce]))
  const info = concatBytes([utf8Encode(INFO_LABEL), transcriptHash])
  const expanded = hkdfSha256(args.sharedSecret, salt, info, 96)
  return {
    mobileToDesktopKey: expanded.subarray(0, 32),
    desktopToMobileKey: expanded.subarray(32, 64),
    sessionId: expanded.subarray(64, 96),
    transcriptHash: transcriptHash
  }
}

export class E2EESession {
  readonly hello: E2EEHello
  private readonly clientSecretKey: Uint8Array
  private readonly pinnedDesktopPublicKey: Uint8Array
  private schedule: E2EEKeySchedule | null = null
  private inboundCounter: number = 0
  private outboundCounter: number = 0
  private transcriptHashBase64: string = ''

  private constructor(
    hello: E2EEHello,
    clientSecretKey: Uint8Array,
    pinnedDesktopPublicKey: Uint8Array
  ) {
    this.hello = hello
    this.clientSecretKey = clientSecretKey
    this.pinnedDesktopPublicKey = pinnedDesktopPublicKey
  }

  static create(args: {
    hostPublicKeyB64: string
    transport: E2EETransport
    relayHostId?: string
    randomBytes: RandomSource
    keyPair?: E2EEKeyPair
    clientNonce?: Uint8Array
  }): E2EESession {
    const pinned = decodeCanonicalBase64(args.hostPublicKeyB64)
    if (pinned === null || pinned.length !== KEY_LENGTH) {
      throw new Error('pairing offer public key is not canonical base64')
    }
    const keyPair = args.keyPair !== undefined ? args.keyPair : createKeyPair(args.randomBytes)
    const clientNonce = args.clientNonce !== undefined ? args.clientNonce : createClientNonce(args.randomBytes)
    const hello = buildClientHello(keyPair, clientNonce, args.transport, args.relayHostId)
    return new E2EESession(hello, keyPair.secretKey, pinned)
  }

  get isReady(): boolean {
    return this.schedule !== null
  }

  /** Frame counters, exposed so the transport can log what it sent and what it opened. */
  get sentCount(): number {
    return this.outboundCounter
  }

  get receivedCount(): number {
    return this.inboundCounter
  }

  get transcriptHashB64(): string {
    if (this.schedule === null) {
      throw new Error('E2EE v2 ready has not been accepted')
    }
    return this.transcriptHashBase64
  }

  /** Derive keys from a parsed ready; false when the ready is malformed or pins another key. */
  acceptReady(ready: E2EEReady): boolean {
    if (ready.clientNonceB64 !== this.hello.clientNonceB64) {
      return false
    }
    const desktopPublicKey = decodeCanonicalBase64(ready.desktopPublicKeyB64)
    const clientNonce = decodeCanonicalBase64(ready.clientNonceB64)
    const desktopNonce = decodeCanonicalBase64(ready.desktopNonceB64)
    if (desktopPublicKey === null || clientNonce === null || desktopNonce === null) {
      return false
    }
    if (!equalBytes(desktopPublicKey, this.pinnedDesktopPublicKey)) {
      return false
    }
    const sharedSecret = boxSharedKey(this.clientSecretKey, this.pinnedDesktopPublicKey)
    this.schedule = deriveKeySchedule({
      sharedSecret: sharedSecret,
      transcript: encodeTranscript(this.hello, ready),
      clientNonce: clientNonce,
      desktopNonce: desktopNonce
    })
    this.transcriptHashBase64 = encodeBase64(this.schedule.transcriptHash)
    return true
  }

  /** Sealed text frame, returned as the base64 string the socket carries. */
  sealText(plaintext: string): string {
    if (this.schedule === null) {
      throw new Error('E2EE v2 ready has not been accepted')
    }
    const frame = sealFrame(
      utf8Encode(plaintext),
      this.schedule.mobileToDesktopKey,
      this.schedule.sessionId,
      'mobile-to-desktop',
      'text',
      this.outboundCounter
    )
    this.outboundCounter++
    return encodeBase64(frame)
  }

  /** Decode a base64 frame from the desktop. Null for a frame that fails authentication or ordering. */
  openText(frameBase64: string): string | null {
    if (this.schedule === null) {
      return null
    }
    const frame = decodeCanonicalBase64(frameBase64)
    if (frame === null) {
      return null
    }
    const plaintext = openFrame(
      frame,
      this.schedule.desktopToMobileKey,
      this.schedule.sessionId,
      'desktop-to-mobile',
      'text',
      this.inboundCounter
    )
    if (plaintext === null) {
      return null
    }
    this.inboundCounter++
    return utf8Decode(plaintext)
  }

  /** Opens a binary-kind frame; mobile terminal streams arrive this way. */
  openBinary(frame: Uint8Array): Uint8Array | null {
    if (this.schedule === null) {
      return null
    }
    const plaintext = openFrame(
      frame,
      this.schedule.desktopToMobileKey,
      this.schedule.sessionId,
      'desktop-to-mobile',
      'binary',
      this.inboundCounter
    )
    if (plaintext === null) {
      return null
    }
    this.inboundCounter++
    return plaintext
  }

  /** Sealed auth frame carrying this session's transcript hash and the device token. */
  sealAuth(deviceToken: string): string {
    return this.sealText(JSON.stringify({
      type: 'e2ee_auth',
      v: 2,
      transcriptHashB64: this.transcriptHashB64,
      deviceToken: deviceToken
    }))
  }

  /** True only for the authenticated reply that echoes this session's transcript. */
  classifyAuthReply(plaintext: string): boolean {
    try {
      const reply = JSON.parse(plaintext) as E2EEAuthReply
      return reply.type === 'e2ee_authenticated' &&
        reply.v === 2 &&
        reply.transcriptHashB64 === this.transcriptHashB64
    } catch (err) {
      return false
    }
  }
}

// ---- Frame layout ---------------------------------------------------------

export function sealFrame(
  payload: Uint8Array,
  key: Uint8Array,
  sessionId: Uint8Array,
  direction: string,
  payloadKind: string,
  counter: number
): Uint8Array {
  const nonce = encodeNonce(sessionId, direction, payloadKind, counter)
  const header = encodeHeader(sessionId, direction, payloadKind, counter)
  const plaintext = concatBytes([header, payload])
  return concatBytes([nonce, secretboxSeal(plaintext, nonce, key)])
}

export function openFrame(
  frame: Uint8Array,
  key: Uint8Array,
  sessionId: Uint8Array,
  direction: string,
  payloadKind: string,
  expectedCounter: number
): Uint8Array | null {
  if (frame.length < NONCE_LENGTH + SECRETBOX_OVERHEAD + HEADER_LENGTH) {
    return null
  }
  const nonce = encodeNonce(sessionId, direction, payloadKind, expectedCounter)
  const actualNonce = frame.subarray(0, NONCE_LENGTH)
  for (let i = 0; i < NONCE_LENGTH; i++) {
    if (actualNonce[i] !== nonce[i]) {
      return null
    }
  }
  const plaintext = secretboxOpen(frame.subarray(NONCE_LENGTH), nonce, key)
  if (plaintext === null) {
    return null
  }
  const header = encodeHeader(sessionId, direction, payloadKind, expectedCounter)
  if (plaintext.length < HEADER_LENGTH) {
    return null
  }
  for (let i = 0; i < HEADER_LENGTH; i++) {
    if (plaintext[i] !== header[i]) {
      return null
    }
  }
  return plaintext.subarray(HEADER_LENGTH)
}

function encodeHeader(
  sessionId: Uint8Array,
  direction: string,
  payloadKind: string,
  counter: number
): Uint8Array {
  const header = new Uint8Array(HEADER_LENGTH)
  header.set(sessionId, 0)
  header[SESSION_ID_LENGTH] = directionByte(direction)
  header[SESSION_ID_LENGTH + 1] = payloadKindByte(payloadKind)
  writeUint64(header, SESSION_ID_LENGTH + 2, counter)
  return header
}

function encodeNonce(
  sessionId: Uint8Array,
  direction: string,
  payloadKind: string,
  counter: number
): Uint8Array {
  const nonce = new Uint8Array(NONCE_LENGTH)
  nonce.set(sessionId.subarray(0, 12), 0)
  nonce[12] = FRAME_VERSION
  nonce[13] = directionByte(direction)
  nonce[14] = payloadKindByte(payloadKind)
  nonce[15] = 0
  writeUint64(nonce, 16, counter)
  return nonce
}

function directionByte(direction: string): number {
  return direction === 'mobile-to-desktop' ? 0 : 1
}

function payloadKindByte(kind: string): number {
  return kind === 'text' ? 0 : 1
}

function writeUint64(target: Uint8Array, offset: number, value: number): void {
  let remaining = value
  for (let index = 7; index >= 0; index--) {
    target[offset + index] = remaining % 256
    remaining = Math.floor(remaining / 256)
  }
}

// ---- Transcript encoding helpers -----------------------------------------

function appendField(parts: Uint8Array[], name: string, value: Uint8Array): void {
  const encodedName = utf8Encode(name)
  parts.push(uint32(encodedName.length), encodedName, uint32(value.length), value)
}

function encodeNumberList(values: number[]): Uint8Array {
  const parts: Uint8Array[] = [uint32(values.length)]
  for (let i = 0; i < values.length; i++) {
    parts.push(uint32(values[i]))
  }
  return concatBytes(parts)
}

function encodeStringList(values: string[]): Uint8Array {
  const parts: Uint8Array[] = [uint32(values.length)]
  for (let i = 0; i < values.length; i++) {
    const bytes = utf8Encode(values[i])
    parts.push(uint32(bytes.length), bytes)
  }
  return concatBytes(parts)
}

function uint32(value: number): Uint8Array {
  const bytes = new Uint8Array(4)
  bytes[0] = (value >>> 24) & 0xff
  bytes[1] = (value >>> 16) & 0xff
  bytes[2] = (value >>> 8) & 0xff
  bytes[3] = value & 0xff
  return bytes
}
