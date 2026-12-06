// Orca Cloud relay transport for a `--relay` pairing offer.
// Mirrors src/shared/remote-runtime/relay/mobile-relay-phone-protocol.ts and
// mobile/src/transport/relay/mobile-relay-connect-url.ts.

import { encodeBase64Url, utf8Encode } from '../core/bytes'
import { sha256 } from '../core/sha256'

const RELAY_URL_MAX_CHARACTERS: number = 2048
const RELAY_HOST_ID_PATTERN: RegExp = new RegExp('^[A-Za-z0-9_-]{16}$')
const RELAY_INVITE_TOKEN_PATTERN: RegExp = new RegExp('^[A-Za-z0-9_-]{43}$')

/** The offer's `relay` object; the cell routes this socket by `relayHostId`. */
export interface PairingRelay {
  v: number
  directorUrl: string
  cellUrl: string
  assignmentEpoch: number
  relayHostId: string
  inviteToken: string
  e2eeFraming: number
  inviteExpiresAt?: number
}

/** A permissive view of the JSON `relay` object before the exact-shape checks run. */
export interface PairingRelayJson {
  v?: number
  directorUrl?: string
  cellUrl?: string
  assignmentEpoch?: number
  relayHostId?: string
  inviteToken?: string
  e2eeFraming?: number
  inviteExpiresAt?: number
}

interface RelayHelloJson {
  type?: string
  ok?: boolean
  code?: number
  credentialKind?: string
  acceptedCredentialVersion?: number
  resumeExpiresAt?: number
  leaseExpiresAt?: number
}

/**
 * What the phone presents in relay-auth: the offer's one-shot invite, or a resume credential
 * this phone installed earlier (`mobile-relay-credential-bundle` on the phone).
 */
export interface RelayCredential {
  /** `invite` or `resume`. */
  kind: string
  token: string
  /** The relay's version of a resume credential; 0 when unknown (an install whose reply was lost). */
  version: number
}

/** The cell's answer to relay-auth, flattened; `ok:false` carries the refusal close code. */
export interface RelayHello {
  ok: boolean
  code: number
  credentialKind: string
  acceptedCredentialVersion: number
  resumeExpiresAt: number
  leaseExpiresAt: number
}

/** One relay host's resume credential, kept across restarts so a link needs no fresh invite. */
export interface RelayResumeRecord {
  relayHostId: string
  token: string
  version: number
  expiresAt: number
  reqId: string
  cellUrl: string
  directorUrl: string
  assignmentEpoch: number
}

/** Where a phone keeps its relay resume credentials; `OfferStore` implements it over preferences. */
export interface RelayResumeStore {
  loadResume(relayHostId: string): Promise<RelayResumeRecord | undefined>
  saveResume(record: RelayResumeRecord): Promise<void>
  removeResume(relayHostId: string): Promise<void>
}

/**
 * Which installation each relay link reaches, by `relayHostId`. The offer a relay link carries
 * does not name its installation, so this is learned over the socket and kept for the next connect.
 */
export interface RelayInstallationStore {
  loadRelayInstallation(relayHostId: string): Promise<string>
  saveRelayInstallation(relayHostId: string, installationId: string): Promise<void>
}

/** The plaintext frame a phone sends on the cell socket before the E2EE handshake. */
export function buildRelayAuth(credential: string): string {
  return JSON.stringify({ type: 'relay-auth', v: 1, mode: 'connect', credential: credential })
}

/** `https://cell` -> `wss://cell/v1/connect/<relayHostId>`; the cell's phone-connect route. */
export function relayConnectWebSocketUrl(cellUrl: string, relayHostId: string): string {
  return 'wss://' + cellUrl.substring('https://'.length) + '/v1/connect/' +
    encodeURIComponent(relayHostId)
}

/** The cell's relay-hello, or null when the frame is not one (`RelayPhoneHelloSchema`). */
export function parseRelayHello(raw: string): RelayHello | null {
  let parsed: RelayHelloJson | null = null
  try {
    parsed = JSON.parse(raw) as RelayHelloJson
  } catch (err) {
    return null
  }
  if (parsed === null || parsed.type !== 'relay-hello' || typeof parsed.ok !== 'boolean') {
    return null
  }
  const hello = new RelayHelloValue()
  hello.ok = parsed.ok
  hello.code = parsed.code === undefined ? 0 : parsed.code
  hello.credentialKind = parsed.credentialKind === undefined ? '' : parsed.credentialKind
  hello.acceptedCredentialVersion = parsed.acceptedCredentialVersion === undefined
    ? 0 : parsed.acceptedCredentialVersion
  hello.resumeExpiresAt = parsed.resumeExpiresAt === undefined ? 0 : parsed.resumeExpiresAt
  hello.leaseExpiresAt = parsed.leaseExpiresAt === undefined ? 0 : parsed.leaseExpiresAt
  return hello
}

class RelayHelloValue implements RelayHello {
  ok: boolean = false
  code: number = 0
  credentialKind: string = ''
  acceptedCredentialVersion: number = 0
  resumeExpiresAt: number = 0
  leaseExpiresAt: number = 0
}

/**
 * `''` when the cell accepted the credential, otherwise the refusal text. A resume credential
 * must resolve as `resume` at the version the relay numbered it with.
 */
export function relayHelloRefusal(hello: RelayHello, credential: RelayCredential): string {
  if (!hello.ok) {
    return 'relay refused the ' + credential.kind + ' credential: ' +
      (hello.code === 0 ? 'unknown' : hello.code)
  }
  if (hello.credentialKind !== credential.kind) {
    return 'relay credential resolved as ' + hello.credentialKind
  }
  if (credential.kind === 'resume' && credential.version > 0 &&
    hello.acceptedCredentialVersion !== credential.version) {
    return 'relay resume credential version mismatch: ' + hello.acceptedCredentialVersion +
      ' != ' + credential.version
  }
  return ''
}

/** The relay stores sha256 of the credential text, base64url (`hashMobileRelayCredential`). */
export function relayCredentialHash(token: string): string {
  return encodeBase64Url(sha256(utf8Encode(token)))
}

/** The relay object of an offer, or null when it is not a canonical relay v1 invite. */
export function parsePairingRelay(raw: PairingRelayJson | undefined): PairingRelay | null {
  if (raw === undefined || raw === null) {
    return null
  }
  if (raw.v !== 1 || raw.e2eeFraming !== 2) {
    return null
  }
  if (raw.cellUrl === undefined || raw.directorUrl === undefined || raw.relayHostId === undefined ||
    raw.inviteToken === undefined || raw.assignmentEpoch === undefined) {
    return null
  }
  if (!isCanonicalHttpsOrigin(raw.cellUrl) || !isCanonicalHttpsOrigin(raw.directorUrl)) {
    return null
  }
  if (!RELAY_HOST_ID_PATTERN.test(raw.relayHostId) ||
    !RELAY_INVITE_TOKEN_PATTERN.test(raw.inviteToken)) {
    return null
  }
  if (!Number.isInteger(raw.assignmentEpoch) || raw.assignmentEpoch < 0) {
    return null
  }
  const relay: PairingRelay = {
    v: 1,
    directorUrl: raw.directorUrl,
    cellUrl: raw.cellUrl,
    assignmentEpoch: raw.assignmentEpoch,
    relayHostId: raw.relayHostId,
    inviteToken: raw.inviteToken,
    e2eeFraming: 2
  }
  if (raw.inviteExpiresAt !== undefined) {
    relay.inviteExpiresAt = raw.inviteExpiresAt
  }
  return relay
}

/** An https origin and nothing else: no path, query, fragment, credentials or trailing slash. */
function isCanonicalHttpsOrigin(value: string): boolean {
  if (value.length > RELAY_URL_MAX_CHARACTERS || !value.startsWith('https://')) {
    return false
  }
  const origin = value.substring('https://'.length)
  if (origin.length === 0 || origin.indexOf('/') >= 0 || origin.indexOf('?') >= 0 ||
    origin.indexOf('#') >= 0 || origin.indexOf('@') >= 0) {
    return false
  }
  return origin.indexOf('.') > 0 && !origin.endsWith('.')
}
