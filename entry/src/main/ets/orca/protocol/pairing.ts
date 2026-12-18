// Decode the pairing offer the desktop shows as `orca://pair?code=<base64url>`.
// Mirrors src/shared/remote-runtime/pairing/pairing.ts and mobile-relay-pairing-offer.ts.

import { decodeBase64Url, decodeCanonicalBase64, utf8Decode } from '../core/bytes'
import { parsePairingRelay } from './relay'
import type { PairingRelay, PairingRelayJson } from './relay'

export interface PairingHostDescriptor {
  installationId?: string
  machineBinding?: string
}

export interface PairingOffer {
  v: number
  endpoint: string
  deviceToken: string
  publicKeyB64: string
  pairedDeviceId?: string
  scope?: string
  hostDescriptor?: PairingHostDescriptor
  /** Present on an `orca pair --mobile --relay` offer; the socket then goes through the relay cell. */
  relay?: PairingRelay
}

interface PairingOfferJson {
  v?: number
  endpoint?: string
  deviceToken?: string
  publicKeyB64?: string
  pairedDeviceId?: string
  scope?: string
  hostDescriptor?: PairingHostDescriptor
  relay?: PairingRelayJson
}

const WEB_PAIRING_KEYS: string[] = ['pairing', 'pair', 'code', 'token']

/**
 * Accepts the copied deep link, the bare base64url code, or a desktop web pairing URL
 * (`https://<host>/web-index.html#pairing=<orca://pair?code=...>` and the web app's
 * `pairing` / `pair` / `code` / `token` query params). Returns null for anything that is
 * not a v2 offer with a canonical 32-byte public key.
 */
export function parsePairingInput(input: string): PairingOffer | null {
  const trimmed = input.trim()
  if (trimmed.length === 0) {
    return null
  }
  const lower = trimmed.toLowerCase()
  if (lower.startsWith('orca://')) {
    return decodeOfferUrl(trimmed)
  }
  if (lower.startsWith('http://') || lower.startsWith('https://')) {
    return decodeWebPairingUrl(trimmed)
  }
  return decodeCode(trimmed)
}

/**
 * Mirrors desktop `readPairingInputFromLocation` + `parseWebPairingInput`: query params
 * win over the hash, hash keys are read in the same order, and a raw `orca://pair...` or
 * bare code hash is accepted as-is.
 */
function decodeWebPairingUrl(url: string): PairingOffer | null {
  const schemeEnd = url.indexOf('://')
  if (schemeEnd < 0) {
    return null
  }
  const rest = url.substring(schemeEnd + 3)
  let hostEnd = rest.length
  for (let i = 0; i < rest.length; i++) {
    const ch = rest.charAt(i)
    if (ch === '/' || ch === '?' || ch === '#') {
      hostEnd = i
      break
    }
  }
  if (hostEnd === 0) {
    return null
  }
  const hashStart = rest.indexOf('#')
  const beforeHash = hashStart >= 0 ? rest.substring(0, hashStart) : rest
  const hash = hashStart >= 0 ? rest.substring(hashStart + 1).trim() : ''
  const queryStart = beforeHash.indexOf('?')
  const search = queryStart >= 0 ? beforeHash.substring(queryStart + 1) : ''

  const fromSearch = findWebParam(search)
  if (fromSearch !== null) {
    return decodeUnwrapped(fromSearch)
  }
  if (hash.length === 0) {
    return null
  }
  if (hash.toLowerCase().startsWith('orca://pair')) {
    return decodeOfferUrl(hash)
  }
  const fromHash = findWebParam(hash)
  if (fromHash !== null) {
    return decodeUnwrapped(fromHash)
  }
  return decodeUnwrapped(hash)
}

function decodeUnwrapped(value: string): PairingOffer | null {
  const trimmed = value.trim()
  if (trimmed.length === 0) {
    return null
  }
  if (trimmed.toLowerCase().startsWith('orca://')) {
    return decodeOfferUrl(trimmed)
  }
  return decodeCode(trimmed)
}

/** First non-empty value for the web app's pairing keys, in key order. */
function findWebParam(params: string): string | null {
  if (params.length === 0) {
    return null
  }
  const pairs = params.split('&')
  for (let k = 0; k < WEB_PAIRING_KEYS.length; k++) {
    const key = WEB_PAIRING_KEYS[k]
    for (let i = 0; i < pairs.length; i++) {
      const part = pairs[i]
      const equals = part.indexOf('=')
      const name = decodeFormComponent(equals >= 0 ? part.substring(0, equals) : part)
      if (name === key && equals >= 0) {
        const value = decodeFormComponent(part.substring(equals + 1)).trim()
        if (value.length > 0) {
          return value
        }
      }
    }
  }
  return null
}

function decodeFormComponent(value: string): string {
  return decodeURIComponentSafe(value.replace(/\+/g, ' '))
}

export function decodeOfferUrl(url: string): PairingOffer | null {
  if (!url.toLowerCase().startsWith('orca://pair')) {
    return null
  }
  const rest = url.substring('orca://'.length)
  let hostEnd = rest.length
  for (let i = 0; i < rest.length; i++) {
    const ch = rest.charAt(i)
    if (ch === '?' || ch === '#' || ch === '/') {
      hostEnd = i
      break
    }
  }
  const host = rest.substring(0, hostEnd)
  const tail = rest.substring(hostEnd)
  if (host !== 'pair' && host !== 'pairing') {
    return null
  }
  const queryStart = tail.indexOf('?')
  const hashStart = tail.indexOf('#')
  if (queryStart >= 0) {
    const queryEnd = hashStart >= 0 && hashStart > queryStart ? hashStart : tail.length
    const query = tail.substring(queryStart + 1, queryEnd)
    const code = findQueryValue(query, 'code')
    return code !== null ? decodeCode(code) : null
  }
  if (hashStart >= 0) {
    const hash = tail.substring(hashStart + 1)
    return hash.length > 0 ? decodeCode(hash) : null
  }
  return null
}

function findQueryValue(query: string, key: string): string | null {
  const pairs = query.split('&')
  for (let i = 0; i < pairs.length; i++) {
    const part = pairs[i]
    const equals = part.indexOf('=')
    const name = equals >= 0 ? part.substring(0, equals) : part
    if (name === key) {
      const value = equals >= 0 ? part.substring(equals + 1) : ''
      return value.length > 0 ? decodeURIComponentSafe(value) : null
    }
  }
  return null
}

function decodeURIComponentSafe(value: string): string {
  try {
    return decodeURIComponent(value)
  } catch (err) {
    return value
  }
}

export function decodeCode(code: string): PairingOffer | null {
  try {
    const json = utf8Decode(decodeBase64Url(code))
    const parsed = JSON.parse(json) as PairingOfferJson
    if (parsed.v !== 2) {
      return null
    }
    if (parsed.endpoint === undefined || parsed.deviceToken === undefined ||
      parsed.publicKeyB64 === undefined) {
      return null
    }
    if (parsed.scope !== undefined && parsed.scope !== 'mobile' && parsed.scope !== 'runtime') {
      return null
    }
    const publicKey = decodeCanonicalBase64(parsed.publicKeyB64)
    if (publicKey === null || publicKey.length !== 32) {
      return null
    }
    const offer: PairingOffer = {
      v: 2,
      endpoint: parsed.endpoint,
      deviceToken: parsed.deviceToken,
      publicKeyB64: parsed.publicKeyB64
    }
    if (parsed.pairedDeviceId !== undefined) {
      offer.pairedDeviceId = parsed.pairedDeviceId
    }
    if (parsed.scope !== undefined) {
      offer.scope = parsed.scope
    }
    if (parsed.hostDescriptor !== undefined) {
      offer.hostDescriptor = parsed.hostDescriptor
    }
    // A relay offer is only usable through its cell: a malformed one must not silently fall back
    // to the offer's tailnet endpoint, which is unreachable off the tailnet.
    if (parsed.relay !== undefined) {
      const relay = parsePairingRelay(parsed.relay)
      if (relay === null || parsed.scope === 'runtime') {
        return null
      }
      offer.relay = relay
    }
    return offer
  } catch (err) {
    return null
  }
}
