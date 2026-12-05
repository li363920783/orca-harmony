// Small byte/UTF-8/base64 helpers shared by the Orca E2EE v2 client.
// Deliberately platform-free so the same code runs in ArkTS and in the Node test harness.

export function concatBytes(parts: Uint8Array[]): Uint8Array {
  let total = 0
  for (let i = 0; i < parts.length; i++) {
    total += parts[i].length
  }
  const out = new Uint8Array(total)
  let offset = 0
  for (let i = 0; i < parts.length; i++) {
    out.set(parts[i], offset)
    offset += parts[i].length
  }
  return out
}

export function equalBytes(left: Uint8Array, right: Uint8Array): boolean {
  if (left.length !== right.length) {
    return false
  }
  let difference = 0
  for (let i = 0; i < left.length; i++) {
    difference |= left[i] ^ right[i]
  }
  return difference === 0
}

export function utf8Encode(value: string): Uint8Array {
  const bytes: number[] = []
  for (let i = 0; i < value.length; i++) {
    let code = value.charCodeAt(i)
    if (code < 0x80) {
      bytes.push(code)
    } else if (code < 0x800) {
      bytes.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f))
    } else if (code >= 0xd800 && code <= 0xdbff && i + 1 < value.length) {
      const next = value.charCodeAt(i + 1)
      if (next >= 0xdc00 && next <= 0xdfff) {
        const point = 0x10000 + ((code - 0xd800) << 10) + (next - 0xdc00)
        bytes.push(
          0xf0 | (point >> 18),
          0x80 | ((point >> 12) & 0x3f),
          0x80 | ((point >> 6) & 0x3f),
          0x80 | (point & 0x3f)
        )
        i++
        continue
      }
      bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f))
    } else {
      bytes.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f))
    }
  }
  return Uint8Array.from(bytes)
}

export function utf8Decode(input: Uint8Array): string {
  let out = ''
  let i = 0
  while (i < input.length) {
    const first = input[i]
    if (first < 0x80) {
      out += String.fromCharCode(first)
      i++
      continue
    }
    let needed = 0
    let point = 0
    let mask = 0
    if ((first & 0xe0) === 0xc0) {
      needed = 1
      point = first & 0x1f
      mask = 0x3f
    } else if ((first & 0xf0) === 0xe0) {
      needed = 2
      point = first & 0x0f
      mask = 0x3f
    } else if ((first & 0xf8) === 0xf0) {
      needed = 3
      point = first & 0x07
      mask = 0x3f
    } else {
      // Invalid lead byte: skip it rather than throwing on a host payload.
      i++
      continue
    }
    if (i + needed >= input.length) {
      i++
      continue
    }
    let ok = true
    for (let k = 1; k <= needed; k++) {
      const b = input[i + k]
      if ((b & 0xc0) !== 0x80) {
        ok = false
        break
      }
      point = (point << 6) | (b & mask)
    }
    i += needed + 1
    if (!ok) {
      continue
    }
    if (point >= 0x10000) {
      const adjusted = point - 0x10000
      out += String.fromCharCode(0xd800 + (adjusted >> 10), 0xdc00 + (adjusted & 0x3ff))
    } else {
      out += String.fromCharCode(point)
    }
  }
  return out
}

const BASE64_ALPHABET = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/'

/** Standard padded base64 (the form every Orca v2 handshake field uses). */
export function encodeBase64(bytes: Uint8Array): string {
  let out = ''
  let i = 0
  while (i < bytes.length) {
    const b0 = bytes[i]
    const b1 = i + 1 < bytes.length ? bytes[i + 1] : 0
    const b2 = i + 2 < bytes.length ? bytes[i + 2] : 0
    const triplet = (b0 << 16) | (b1 << 8) | b2
    out += BASE64_ALPHABET[(triplet >> 18) & 0x3f]
    out += BASE64_ALPHABET[(triplet >> 12) & 0x3f]
    out += i + 1 < bytes.length ? BASE64_ALPHABET[(triplet >> 6) & 0x3f] : '='
    out += i + 2 < bytes.length ? BASE64_ALPHABET[triplet & 0x3f] : '='
    i += 3
  }
  return out
}

/** Throws on anything that is not canonical padded base64. */
export function decodeBase64(value: string): Uint8Array {
  if (value.length % 4 !== 0) {
    throw new Error('Invalid base64 length')
  }
  if (!/^(?:[A-Za-z0-9+/]{4})*(?:[A-Za-z0-9+/]{2}==|[A-Za-z0-9+/]{3}=)?$/.test(value)) {
    throw new Error('Invalid base64 text')
  }
  let padding = 0
  if (value.endsWith('==')) {
    padding = 2
  } else if (value.endsWith('=')) {
    padding = 1
  }
  const out = new Uint8Array((value.length / 4) * 3 - padding)
  let offset = 0
  for (let i = 0; i < value.length; i += 4) {
    const c0 = BASE64_ALPHABET.indexOf(value[i])
    const c1 = BASE64_ALPHABET.indexOf(value[i + 1])
    const c2 = value[i + 2] === '=' ? 0 : BASE64_ALPHABET.indexOf(value[i + 2])
    const c3 = value[i + 3] === '=' ? 0 : BASE64_ALPHABET.indexOf(value[i + 3])
    out[offset++] = (c0 << 2) | (c1 >> 4)
    if (offset < out.length) {
      out[offset++] = ((c1 & 0x0f) << 4) | (c2 >> 2)
    }
    if (offset < out.length) {
      out[offset++] = ((c2 & 0x03) << 6) | c3
    }
  }
  return out
}

/** Canonical padded base64 only; null for anything else, including non-canonical aliases. */
export function decodeCanonicalBase64(value: string): Uint8Array | null {
  try {
    const bytes = decodeBase64(value)
    return encodeBase64(bytes) === value ? bytes : null
  } catch (err) {
    return null
  }
}

/** base64url without padding; the relay credential fields use this alphabet. */
export function encodeBase64Url(bytes: Uint8Array): string {
  return encodeBase64(bytes).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '')
}

/** base64url (unpadded) decode; the pairing offer code uses this alphabet. */
export function decodeBase64Url(value: string): Uint8Array {
  let normalized = value.replace(/-/g, '+').replace(/_/g, '/')
  while (normalized.length % 4 !== 0) {
    normalized += '='
  }
  return decodeBase64(normalized)
}
