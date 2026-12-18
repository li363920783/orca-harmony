// Known-answer tests for the hand-ported crypto. Run at app start (logged to hilog) and
// from the Node harness. If any vector fails, the build must not trust the channel.

import {
  decodeBase64,
  encodeBase64,
  encodeBase64Url,
  utf8Encode
} from './bytes'
import { boxSharedKey, secretboxOpen, secretboxSeal, x25519 } from './nacl'
import { hkdfSha256, sha256 } from './sha256'
import { parsePairingInput } from '../protocol/pairing'
import type { PairingOffer } from '../protocol/pairing'
import { parseRelayHello, relayCredentialHash, relayHelloRefusal } from '../protocol/relay'
import type { RelayCredential } from '../protocol/relay'

export interface SelfTestResult {
  ok: boolean
  lines: string[]
}

let cachedSelfTest: SelfTestResult | undefined = undefined

/** Runs the known-answer vectors once per process; later connects reuse the first verdict. */
export function runSelfTests(): SelfTestResult {
  if (cachedSelfTest !== undefined) {
    return cachedSelfTest
  }
  const lines: string[] = []
  let ok = true

  ok = check(lines, 'secretbox seal (tweetnacl probe)', () => {
    const key = Uint8Array.from(SEQUENCE_32)
    const nonce = Uint8Array.from(SEQUENCE_24)
    const sealed = secretboxSeal(utf8Encode('ok'), nonce, key)
    return encodeBase64(sealed) === SECRETBOX_PROBE
  })

  ok = check(lines, 'secretbox open (tweetnacl probe)', () => {
    const key = Uint8Array.from(SEQUENCE_32)
    const nonce = Uint8Array.from(SEQUENCE_24)
    const opened = secretboxOpen(decodeBase64(SECRETBOX_PROBE), nonce, key)
    return opened !== null && opened.length === 2 && opened[0] === 0x6f && opened[1] === 0x6b
  }) && ok

  ok = check(lines, 'x25519 RFC 7748 public keys', () => {
    const aliceSecret = hexToBytes('77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a')
    const alicePublic = x25519(aliceSecret, NINE)
    const bobSecret = hexToBytes('5dab087e624a8a4b79e17f8b83800ee66f3bb1292618b6fd1c2f8b27ff88e0eb')
    const bobPublic = x25519(bobSecret, NINE)
    const alicePubExpected = hexToBytes('8520f0098930a754748b7ddcb43ef75a0dbf3a0d26381af4eba4a98eaa9b4e6a')
    const bobPubExpected = hexToBytes('de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f')
    return bytesEqual(alicePublic, alicePubExpected) && bytesEqual(bobPublic, bobPubExpected)
  }) && ok

  ok = check(lines, 'x25519 RFC 7748 shared secret', () => {
    const aliceSecret = hexToBytes('77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a')
    const bobPublic = hexToBytes('de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f')
    const shared = x25519(aliceSecret, bobPublic)
    const expected = hexToBytes('4a5d9d5ba4ce2de1728e3bf480350f25e07e21c947d19e3376f09b3c1e161742')
    return bytesEqual(shared, expected)
  }) && ok

  ok = check(lines, 'nacl box.before (HSalsa20 of X25519, tweetnacl probe)', () => {
    const aliceSecret = hexToBytes('77076d0a7318a57d3c16c17251b26645df4c2f87ebc0992ab177fba51db92c2a')
    const bobPublic = hexToBytes('de9edb7d7b7dc1b4d35b61c2ece435373f8343c85b78674dadfc7e146f882b4f')
    const shared = boxSharedKey(aliceSecret, bobPublic)
    return bytesToHex(shared) === '1b27556473e985d462cd51197a9a46c76009549eac6474f206c4ee0844f68389'
  }) && ok

  ok = check(lines, 'sha256 "abc"', () => {
    const digest = sha256(utf8Encode('abc'))
    return bytesToHex(digest) === 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'
  }) && ok

  ok = check(lines, 'hkdf-sha256 RFC 5869 case 1', () => {
    const ikm = hexToBytes('0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b0b')
    const salt = hexToBytes('000102030405060708090a0b0c')
    const info = hexToBytes('f0f1f2f3f4f5f6f7f8f9')
    const okm = hkdfSha256(ikm, salt, info, 42)
    return bytesToHex(okm) ===
      '3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865'
  }) && ok

  // The relay stores sha256(credential text) as base64url; a wrong hash installs a credential nobody can use.
  ok = check(lines, 'relay credential hash (sha256 of the token text, base64url)', () => {
    return relayCredentialHash('abc') === 'ungWv48Bz-pBQUDeXa4iI7ADYaOWF3qctBD_YfIAFa0'
  }) && ok

  ok = check(lines, 'relay hello: invite accepted, resume version checked, refusal reported', () => {
    const invite: RelayCredential = { kind: 'invite', token: 'x', version: 0 }
    const resume: RelayCredential = { kind: 'resume', token: 'y', version: 3 }
    const accepted = parseRelayHello('{"type":"relay-hello","ok":true,"credentialKind":"invite",' +
      '"leaseExpiresAt":1}')
    const resumed = parseRelayHello('{"type":"relay-hello","ok":true,"credentialKind":"resume",' +
      '"leaseExpiresAt":1,"acceptedCredentialVersion":3,"acceptedAs":"current","resumeExpiresAt":2}')
    const refused = parseRelayHello('{"type":"relay-hello","ok":false,"code":4401}')
    const stale = parseRelayHello('{"type":"relay-hello","ok":true,"credentialKind":"resume",' +
      '"leaseExpiresAt":1,"acceptedCredentialVersion":4,"acceptedAs":"current","resumeExpiresAt":2}')
    if (accepted === null || resumed === null || refused === null || stale === null) {
      return false
    }
    return parseRelayHello('{"type":"relay-moved"}') === null &&
      relayHelloRefusal(accepted, invite) === '' &&
      relayHelloRefusal(accepted, resume).indexOf('resolved as invite') >= 0 &&
      relayHelloRefusal(resumed, resume) === '' &&
      resumed.acceptedCredentialVersion === 3 && resumed.resumeExpiresAt === 2 &&
      relayHelloRefusal(stale, resume).indexOf('version mismatch') >= 0 &&
      relayHelloRefusal(refused, invite) === 'relay refused the invite credential: 4401'
  }) && ok

  ok = check(lines, 'pairing: web #pairing=, query params, orca:// and bare code parse v2 offers', () => {
    const key = encodeBase64(Uint8Array.from(SEQUENCE_32))
    const json = '{"v":2,"endpoint":"wss://demo.example","deviceToken":"fake-device-token",' +
      '"publicKeyB64":"' + key + '","pairedDeviceId":"demo-device","scope":"runtime"}'
    const code = encodeBase64Url(utf8Encode(json))
    const inner = 'orca://pair?code=' + code
    const offers: Array<PairingOffer | null> = [
      parsePairingInput('orca://pair?code=' + code),
      parsePairingInput(code),
      parsePairingInput('https://demo.example/web-index.html#pairing=' + encodeURIComponent(inner)),
      parsePairingInput('https://demo.example/web-index.html#pairing=' + inner),
      parsePairingInput('https://demo.example/web-index.html#' + inner),
      parsePairingInput('https://demo.example/web-index.html#pairing=' + code),
      parsePairingInput('https://demo.example/web-index.html?pairing=' + encodeURIComponent(inner)),
      parsePairingInput('https://demo.example/web-index.html?pair=' + encodeURIComponent(code)),
      parsePairingInput('https://demo.example/web-index.html?code=' + encodeURIComponent(code)),
      parsePairingInput('https://demo.example/web-index.html?token=' + encodeURIComponent(code))
    ]
    for (let i = 0; i < offers.length; i++) {
      const offer = offers[i]
      if (offer === null || offer.endpoint !== 'wss://demo.example' ||
        offer.deviceToken !== 'fake-device-token' || offer.scope !== 'runtime' ||
        offer.publicKeyB64 !== key || offer.relay !== undefined) {
        return false
      }
    }
    return true
  }) && ok

  ok = check(lines, 'pairing: invalid offers, bad keys and malformed web URLs are rejected', () => {
    const key = encodeBase64(Uint8Array.from(SEQUENCE_32))
    const key31 = encodeBase64(Uint8Array.from(range(31)))
    const badVersion = encodeBase64Url(utf8Encode('{"v":3,"endpoint":"wss://demo.example",' +
      '"deviceToken":"fake","publicKeyB64":"' + key + '"}'))
    const missingToken = encodeBase64Url(utf8Encode('{"v":2,"endpoint":"wss://demo.example",' +
      '"publicKeyB64":"' + key + '"}'))
    const badKey = encodeBase64Url(utf8Encode('{"v":2,"endpoint":"wss://demo.example",' +
      '"deviceToken":"fake","publicKeyB64":"not-a-key"}'))
    const shortKey = encodeBase64Url(utf8Encode('{"v":2,"endpoint":"wss://demo.example",' +
      '"deviceToken":"fake","publicKeyB64":"' + key31 + '"}'))
    const cases: string[] = [
      '   ',
      'https://',
      'https://?pairing=' + encodeURIComponent('orca://pair?code=' + badVersion),
      'https://demo.example/web-index.html#pairing=',
      'https://demo.example/web-index.html#pairing=not-a-code',
      'https://demo.example/web-index.html?pairing=' + encodeURIComponent(badVersion),
      'https://demo.example/web-index.html?code=' + encodeURIComponent(missingToken),
      'https://demo.example/web-index.html?token=' + encodeURIComponent(badKey),
      'https://demo.example/web-index.html#pairing=' +
        encodeURIComponent('orca://pair?code=' + shortKey),
      'orca://pair?code=not-a-code',
      'orca://other?code=' + encodeURIComponent(badVersion),
      'not a link'
    ]
    for (let i = 0; i < cases.length; i++) {
      if (parsePairingInput(cases[i]) !== null) {
        return false
      }
    }
    return true
  }) && ok

  cachedSelfTest = { ok: ok, lines: lines }
  return cachedSelfTest
}

const NINE = new Uint8Array(32)
NINE[0] = 9

// tweetnacl's own probe: secretbox("ok") under key 0..31 and nonce 0..23.
const SECRETBOX_PROBE = 'sqQBX9c2fQaZ4F6j8gHDpjGU'

const SEQUENCE_32: number[] = range(32)
const SEQUENCE_24: number[] = range(24)

function range(count: number): number[] {
  const values: number[] = []
  for (let i = 0; i < count; i++) {
    values.push(i)
  }
  return values
}

function check(lines: string[], name: string, run: () => boolean): boolean {
  let passed = false
  try {
    passed = run()
  } catch (err) {
    passed = false
  }
  lines.push((passed ? 'PASS ' : 'FAIL ') + name)
  return passed
}

function bytesEqual(left: Uint8Array, right: Uint8Array): boolean {
  if (left.length !== right.length) {
    return false
  }
  for (let i = 0; i < left.length; i++) {
    if (left[i] !== right[i]) {
      return false
    }
  }
  return true
}

export function bytesToHex(bytes: Uint8Array): string {
  let out = ''
  for (let i = 0; i < bytes.length; i++) {
    const value = bytes[i]
    out += (value < 16 ? '0' : '') + value.toString(16)
  }
  return out
}

function hexToBytes(hex: string): Uint8Array {
  const out = new Uint8Array(hex.length / 2)
  for (let i = 0; i < out.length; i++) {
    out[i] = parseInt(hex.substring(i * 2, i * 2 + 2), 16)
  }
  return out
}
