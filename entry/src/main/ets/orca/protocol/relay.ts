// Orca Cloud relay transport for a `--relay` pairing offer.
// Mirrors src/shared/remote-runtime/relay/mobile-relay-phone-protocol.ts and
// mobile/src/transport/relay/mobile-relay-connect-url.ts.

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
}

/** The plaintext frame a phone sends on the cell socket before the E2EE handshake. */
export function buildRelayAuth(inviteToken: string): string {
  return JSON.stringify({ type: 'relay-auth', v: 1, mode: 'connect', credential: inviteToken })
}

/** `https://cell` -> `wss://cell/v1/connect/<relayHostId>`; the cell's phone-connect route. */
export function relayConnectWebSocketUrl(cellUrl: string, relayHostId: string): string {
  return 'wss://' + cellUrl.substring('https://'.length) + '/v1/connect/' +
    encodeURIComponent(relayHostId)
}

/**
 * The cell's answer to relay-auth. `''` when the credential was accepted, otherwise the
 * refusal text. An invite credential must resolve as `credentialKind: 'invite'`.
 */
export function relayHelloRefusal(raw: string): string {
  let parsed: RelayHelloJson | null = null
  try {
    parsed = JSON.parse(raw) as RelayHelloJson
  } catch (err) {
    return 'invalid relay hello JSON'
  }
  if (parsed === null || parsed.type !== 'relay-hello') {
    return 'invalid relay hello'
  }
  if (parsed.ok !== true) {
    return 'relay refused the invite: ' + (parsed.code === undefined ? 'unknown' : parsed.code)
  }
  if (parsed.credentialKind !== 'invite') {
    return 'relay credential resolved as ' + parsed.credentialKind
  }
  return ''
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
