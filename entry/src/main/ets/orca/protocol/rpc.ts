// Orca direct-rpc over the E2EE v2 channel.
//
// Socket access is injected so this file stays platform-free: the app supplies an
// @ohos.net.webSocket adapter, the Node harness supplies a WebSocket adapter.

import { E2EESession, E2EReadyLike, parseReady, RandomSource } from './e2ee'
import {
  buildRelayAuth,
  parseRelayHello,
  relayConnectWebSocketUrl,
  relayHelloRefusal
} from './relay'
import type { PairingRelay, RelayCredential } from './relay'

export interface OrcaSocket {
  connect(url: string): Promise<void>
  send(data: string): Promise<void>
  close(): void
  onOpen(handler: () => void): void
  onMessage(handler: (data: string | ArrayBuffer) => void): void
  onError(handler: (message: string) => void): void
  onClose(handler: (code: number, reason: string) => void): void
}

/** The bot failure main sends beside its English (`shared/bots/bot-failure-copy.ts`). */
export interface BotFailureRef {
  code: string
}

export interface RpcErrorData {
  botFailure?: BotFailureRef
}

export interface RpcErrorBody {
  code: string
  message: string
  data?: RpcErrorData
}

export interface RpcMeta {
  runtimeId: string
}

export interface RpcEnvelope {
  id: string
  ok: boolean
  result?: Object
  error?: RpcErrorBody
  _meta?: RpcMeta
}

/** Common fields of a host stream frame; each method fills a subset. */
export interface StreamFrame {
  type?: string
  chunk?: string
  serialized?: string
  streamId?: string
  message?: string
  displayMode?: string
  outputAck?: boolean
  streamToken?: string
  resumed?: boolean
}

export interface RpcCallResult<T> {
  result: T
  meta?: RpcMeta
}

export interface OrcaRequest {
  id: string
  deviceToken: string
  method: string
  params?: Object
  /** Top-level routing field: the host forwards the call to this relayed server. */
  executionHost?: string
  /** Orchestration methods must state the wire contract version; the host rejects mutations without it. */
  orchestrationContractVersion?: number
}

export interface OrcaRpcClientOptions {
  endpoint: string
  deviceToken: string
  hostPublicKeyB64: string
  randomBytes: RandomSource
  socket: OrcaSocket
  onLog?: (level: string, message: string) => void
  /** Called once when the session ends without close() being asked for. */
  onClosed?: (reason: string) => void
  /** A `--relay` offer: dial the relay cell instead of `endpoint`, then the same E2EE handshake. */
  relay?: PairingRelay
  /** The credential relay-auth presents; the offer's invite when omitted. */
  relayCredential?: RelayCredential
  /** Socket-open -> E2EE-ready budget; direct links use a short budget, relay links a longer one. */
  handshakeTimeoutMs?: number
}

/** A host that stops answering must surface as an error so the page can retry. */
const CALL_TIMEOUT_MS: number = 15000;
/** Must match the host's `ORCHESTRATION_CONTRACT_VERSION`; v1 is the current mutation contract. */
const ORCHESTRATION_CONTRACT_VERSION: number = 1;
/** A relayed call is two hops (desktop -> server); it needs more room than a local one. */
const RELAY_TIMEOUT_MS: number = 25000;
/**
 * The desktop pings every 15 s and reaps a socket after 3 unanswered pings (~60 s), so an idle
 * link must prove itself: a `status.get` probe after this much silence, answered in time or not.
 */
const LIVENESS_IDLE_MS: number = 20000;
const LIVENESS_PROBE_TIMEOUT_MS: number = 8000;
/** On foreground the link may already be gone: one miss is decisive, not three. */
const LIVENESS_DECISIVE_TIMEOUT_MS: number = 1800;
const DEFAULT_HANDSHAKE_TIMEOUT_MS: number = 15000;
const LIVENESS_MISS_LIMIT: number = 3;

class LivenessProbeParams {
  probe: boolean = true;
}

export class OrcaRpcClient {
  private readonly endpointUrl: string
  private readonly session: E2EESession
  private readonly socket: OrcaSocket
  private readonly deviceToken: string
  private readonly relay: PairingRelay | undefined
  private readonly relayCredential: RelayCredential
  /** The relay's version of the resume credential it accepted; 0 for an invite or a refusal. */
  private acceptedVersion: number = 0
  private resumeExpiresAt: number = 0
  private readonly onLog: (level: string, message: string) => void
  private state: string = 'idle'
  private requestCounter: number = 0
  private handshakeResolve: (() => void) | null = null
  private handshakeReject: ((error: Error) => void) | null = null
  private readonly pending: Map<string, (envelope: RpcEnvelope) => void> = new Map()
  private readonly pendingReject: Map<string, (error: Error) => void> = new Map()
  private readonly pendingTimers: Map<string, number> = new Map()
  private readonly streams: Map<string, (envelope: RpcEnvelope) => void> = new Map()
  private readonly onClosed: (reason: string) => void
  private readonly handshakeTimeoutMs: number
  private decisiveProbeCallback: (() => void) | undefined = undefined
  private closedNotified: boolean = false
  private handshakeTimer: number = -1
  private idleTimer: number = -1
  private probeTimer: number = -1
  private probeId: string = ''
  private probeCounter: number = 0
  private missedProbes: number = 0
  private probingDecisively: boolean = false
  /**
   * The host key this socket was paired under (`''` for the primary desktop). A call that
   * names it is local to this socket, so it must not carry a relay envelope: a directly
   * paired server rejects an `executionHost` pointing at itself.
   */
  ownHostKey: string = ''

  constructor(options: OrcaRpcClientOptions) {
    this.relay = options.relay
    this.relayCredential = options.relayCredential !== undefined
      ? options.relayCredential
      : { kind: 'invite', token: this.relay !== undefined ? this.relay.inviteToken : '', version: 0 }
    this.endpointUrl = this.relay !== undefined
      ? relayConnectWebSocketUrl(this.relay.cellUrl, this.relay.relayHostId)
      : options.endpoint
    this.deviceToken = options.deviceToken
    this.socket = options.socket
    this.onLog = options.onLog !== undefined
      ? options.onLog
      : (level: string, message: string): void => {}
    this.onClosed = options.onClosed !== undefined
      ? options.onClosed
      : (reason: string): void => {}
    this.handshakeTimeoutMs = options.handshakeTimeoutMs !== undefined && options.handshakeTimeoutMs > 0
      ? options.handshakeTimeoutMs
      : DEFAULT_HANDSHAKE_TIMEOUT_MS
    this.session = E2EESession.create({
      hostPublicKeyB64: options.hostPublicKeyB64,
      transport: this.relay !== undefined ? 'relay' : 'direct',
      relayHostId: this.relay !== undefined ? this.relay.relayHostId : undefined,
      randomBytes: options.randomBytes
    })
  }

  get connectionState(): string {
    return this.state
  }

  get transcriptHashBase64(): string {
    return this.session.isReady ? this.session.transcriptHashB64 : ''
  }

  /** The version the relay numbered the accepted resume credential with; 0 when it was an invite. */
  get relayAcceptedVersion(): number {
    return this.acceptedVersion
  }

  /** The relay's own expiry for the accepted resume credential, epoch ms; 0 when unknown. */
  get relayResumeExpiresAt(): number {
    return this.resumeExpiresAt
  }

  connect(): Promise<void> {
    if (this.state !== 'idle') {
      return Promise.reject(new Error('client already started'))
    }
    this.state = 'connecting'
    this.socket.onOpen(() => this.handleOpen())
    this.socket.onMessage((data: string | ArrayBuffer) => this.handleMessage(data))
    this.socket.onError((message: string) => this.failAll(new Error('socket error: ' + message)))
    this.socket.onClose((code: number, reason: string) =>
      this.failAll(new Error('socket closed: ' + code + ' ' + reason))
    )

    return new Promise<void>((resolve, reject) => {
      this.handshakeResolve = resolve
      this.handshakeReject = reject
      // Each phase (dial, then socket-open -> auth) gets `handshakeTimeoutMs`; handleOpen re-arms it.
      this.armHandshakeTimer(this.handshakeTimeoutMs)
      // Only onOpen advances the handshake: a native adapter's connect() can resolve
      // before the socket is writable, and sending then throws.
      this.socket.connect(this.endpointUrl).catch((error: Error) => reject(error))
    })
  }

  /** (Re)arms the handshake timeout: the phase that is starting now must finish within `budgetMs`. */
  private armHandshakeTimer(budgetMs: number): void {
    if (this.handshakeTimer !== -1) {
      clearTimeout(this.handshakeTimer)
    }
    this.handshakeTimer = setTimeout(() => {
      this.failAll(new Error('handshake timed out'))
    }, budgetMs)
  }

  /** `timeoutMs` overrides the default budget for a method the host answers slowly (a history scan). */
  call<T>(method: string, params?: Object, executionHost?: string,
    timeoutMs?: number): Promise<RpcCallResult<T>> {
    if (this.state !== 'ready') {
      return Promise.reject(new Error('not connected: ' + this.state))
    }
    const id = 'rpc-' + (++this.requestCounter) + '-' + Date.now()
    const routed = this.envelopeHost(executionHost)
    const relayed = routed !== undefined
    const budget = timeoutMs !== undefined && timeoutMs > 0
      ? timeoutMs
      : (relayed ? RELAY_TIMEOUT_MS : CALL_TIMEOUT_MS)
    const hostText = routed !== undefined ? routed : 'local'
    this.log('info', 'rpc ' + method + ' host=' + hostText)
    const request = this.buildRequest(id, method, params, routed)
    const sealed = this.session.sealText(JSON.stringify(request))
    this.log('info', 'tx#' + this.session.sentCount + ' ' + method + ' len=' + sealed.length)
    const sent = this.socket.send(sealed)
    return new Promise<RpcCallResult<T>>((resolve, reject) => {
      this.pending.set(id, (envelope: RpcEnvelope) => {
        if (envelope.ok) {
          const result = envelope.result !== undefined ? (envelope.result as T) : ({} as T)
          resolve({ result: result, meta: envelope._meta })
        } else {
          reject(new Error(this.errorText(envelope)))
        }
      })
      this.pendingReject.set(id, reject)
      this.pendingTimers.set(id, setTimeout(() => {
        this.pendingTimers.delete(id)
        this.pending.delete(id)
        const rejecter = this.pendingReject.get(id)
        this.pendingReject.delete(id)
        if (rejecter !== undefined) {
          rejecter(new Error('rpc timeout: ' + method))
        }
      }, budget))
      sent.then(
        () => {},
        (error: Error) => {
          this.log('error', 'tx#' + this.session.sentCount + ' ' + method + ' send failed: ' + error.message)
          this.clearTimer(id)
          this.pending.delete(id)
          this.pendingReject.delete(id)
          reject(error)
        }
      )
    })
  }

  /** The envelope's routing host: empty for local, and never this socket's own key. */
  private envelopeHost(executionHost?: string): string | undefined {
    if (executionHost === undefined || executionHost.length === 0 ||
      executionHost === this.ownHostKey) {
      return undefined
    }
    return executionHost
  }

  /** `executionHost` must sit at the request's top level; inside params it would be a server argument. */
  private buildRequest(id: string, method: string, params: Object | undefined,
    executionHost: string | undefined): OrcaRequest {
    const request: OrcaRequest = { id: id, deviceToken: this.deviceToken, method: method }
    if (params !== undefined) {
      request.params = params
    }
    if (executionHost !== undefined && executionHost.length > 0) {
      request.executionHost = executionHost
    }
    if (method.startsWith('orchestration.')) {
      request.orchestrationContractVersion = ORCHESTRATION_CONTRACT_VERSION
    }
    return request
  }

  /**
   * Opens a host stream (terminal.subscribe / nativeChat.subscribe). The host answers every
   * frame with the request id, including the final `{type:'end'|'error'}` frame.
   */
  subscribe(method: string, params: Object, onFrame: (envelope: RpcEnvelope) => void,
    executionHost?: string): string {
    if (this.state !== 'ready') {
      throw new Error('not connected: ' + this.state)
    }
    const id = 'stream-' + (++this.requestCounter) + '-' + Date.now()
    const routed = this.envelopeHost(executionHost)
    const hostText = routed !== undefined ? routed : 'local'
    this.log('info', 'rpc stream ' + method + ' host=' + hostText)
    const request = this.buildRequest(id, method, params, routed)
    this.streams.set(id, onFrame)
    const sealedStream = this.session.sealText(JSON.stringify(request))
    this.log('info', 'tx#' + this.session.sentCount + ' stream ' + method + ' len=' + sealedStream.length)
    this.socket.send(sealedStream).catch((error: Error) => {
      this.streams.delete(id)
      this.failAll(error)
    })
    return id
  }

  unsubscribeStream(id: string): void {
    this.streams.delete(id)
  }

  /** True while this exact stream subscription is still registered on the live socket. */
  hasStream(id: string): boolean {
    return this.streams.has(id)
  }

  close(): void {
    this.closedNotified = true
    this.state = 'closed'
    this.stopLiveness()
    this.socket.close()
    this.failAll(new Error('client closed'))
  }

  /**
   * Called when the app returns to the foreground: a link the OS froze while backgrounded must
   * fail here so the page reconnects, instead of staying "ready" and timing out every call.
   */
  probeNow(onLive?: () => void): void {
    if (this.state !== 'ready') {
      return
    }
    this.decisiveProbeCallback = onLive
    this.sendProbe(true)
  }

  /** Idle for a while with no inbound frame: ask the host to prove the link is still up. */
  private startLiveness(): void {
    this.stopLiveness()
    this.armIdle()
  }

  private stopLiveness(): void {
    if (this.idleTimer !== -1) {
      clearTimeout(this.idleTimer)
      this.idleTimer = -1
    }
    if (this.probeTimer !== -1) {
      clearTimeout(this.probeTimer)
      this.probeTimer = -1
    }
    this.probeId = ''
    this.missedProbes = 0
    this.probingDecisively = false
  }

  private armIdle(): void {
    if (this.idleTimer !== -1) {
      clearTimeout(this.idleTimer)
    }
    this.idleTimer = setTimeout(() => {
      this.idleTimer = -1
      this.sendProbe(false)
    }, LIVENESS_IDLE_MS)
  }

  /** Any frame from the host proves it is alive; the next probe waits for a fresh idle. */
  private noteInbound(probeReply: boolean = false): void {
    if (this.state !== 'ready') {
      return
    }
    this.missedProbes = 0
    const decisive = this.probingDecisively
    const callback = decisive ? this.decisiveProbeCallback : undefined
    if (this.probeTimer !== -1) {
      clearTimeout(this.probeTimer)
      this.probeTimer = -1
    }
    this.probeId = ''
    this.probingDecisively = false
    this.armIdle()
    // The foreground probe's own reply runs the callback in handleSealedResponse; any other
    // inbound frame also proves the link live, so fire the callback here rather than losing it.
    if (decisive && !probeReply && callback !== undefined) {
      this.decisiveProbeCallback = undefined
      callback()
    }
  }

  private sendProbe(decisive: boolean): void {
    if (this.state !== 'ready') {
      return
    }
    if (this.probeId.length > 0 && !decisive) {
      return
    }
    if (this.idleTimer !== -1) {
      clearTimeout(this.idleTimer)
      this.idleTimer = -1
    }
    if (this.probeTimer !== -1) {
      clearTimeout(this.probeTimer)
      this.probeTimer = -1
    }
    this.probeId = 'probe-' + (++this.probeCounter) + '-' + Date.now()
    this.probingDecisively = decisive
    const params = new LivenessProbeParams()
    const request = this.buildRequest(this.probeId, 'status.get', params, undefined)
    const sealed = this.session.sealText(JSON.stringify(request))
    this.log('info', 'liveness probe host=local decisive=' + decisive)
    this.socket.send(sealed).catch((error: Error) => {
      this.failAll(error)
    })
    this.probeTimer = setTimeout(() => {
      this.probeTimer = -1
      const wasDecisive = this.probingDecisively
      this.probeId = ''
      this.probingDecisively = false
      const missed = this.missedProbes + 1
      if (wasDecisive || missed >= LIVENESS_MISS_LIMIT) {
        this.failAll(new Error('socket error: liveness probe timed out'))
        return
      }
      this.missedProbes = missed
      this.log('warn', 'liveness probe missed (' + missed + '/' + LIVENESS_MISS_LIMIT + ')')
      this.armIdle()
    }, decisive ? LIVENESS_DECISIVE_TIMEOUT_MS : LIVENESS_PROBE_TIMEOUT_MS)
  }

  private errorText(envelope: RpcEnvelope): string {
    const error = envelope.error
    if (error === undefined) {
      return 'rpc failed'
    }
    // Main keeps `runtime_error` for older clients but names the real refusal in `data.botFailure`;
    // that code is what pages branch on, so put it where the code normally goes.
    const data = error.data
    if (data !== undefined && data.botFailure !== undefined && data.botFailure.code.length > 0) {
      return data.botFailure.code + ': ' + error.message
    }
    return error.code + ': ' + error.message
  }

  private handleOpen(): void {
    if (this.state !== 'connecting') {
      return
    }
    this.armHandshakeTimer(this.handshakeTimeoutMs)
    if (this.relay !== undefined) {
      // The cell answers relay-auth with a plaintext relay-hello before it forwards anything.
      this.state = 'awaiting-relay-hello'
      this.log('info', 'relay cell open, sending ' + this.relayCredential.kind + ' credential')
      this.socket.send(buildRelayAuth(this.relayCredential.token)).catch((error: Error) => {
        this.failAll(error)
      })
      return
    }
    this.state = 'awaiting-ready'
    this.log('info', 'socket open, sending e2ee_hello')
    this.socket.send(JSON.stringify(this.session.hello)).catch((error: Error) => {
      this.failAll(error)
    })
  }

  /** Relay only: the cell accepted the credential, so the ordinary E2EE handshake starts. */
  private handleRelayHello(raw: string): void {
    const hello = parseRelayHello(raw)
    if (hello === null) {
      this.failAll(new Error('invalid relay hello'))
      return
    }
    const refusal = relayHelloRefusal(hello, this.relayCredential)
    if (refusal.length > 0) {
      this.failAll(new Error(refusal))
      return
    }
    this.acceptedVersion = hello.acceptedCredentialVersion
    this.resumeExpiresAt = hello.resumeExpiresAt
    this.state = 'awaiting-ready'
    this.log('info', 'relay cell accepted the ' + this.relayCredential.kind + ' credential' +
      (hello.acceptedCredentialVersion > 0 ? ' (version ' + hello.acceptedCredentialVersion + ')' : '') +
      ', sending e2ee_hello')
    this.socket.send(JSON.stringify(this.session.hello)).catch((error: Error) => {
      this.failAll(error)
    })
  }

  private binaryHandler: ((bytes: Uint8Array) => void) | undefined = undefined

  /** Terminal output arrives as binary-kind frames; the owner parses the inner stream header. */
  setBinaryHandler(handler: ((bytes: Uint8Array) => void) | undefined): void {
    this.binaryHandler = handler
  }

  private handleMessage(data: string | ArrayBuffer): void {
    if (typeof data !== 'string') {
      this.noteInbound()
      if (this.state !== 'ready' || this.binaryHandler === undefined) {
        this.log('warn', 'ignored a binary frame: no terminal stream is open (rx#' +
          this.session.receivedCount + ')')
        return
      }
      const plaintext = this.session.openBinary(new Uint8Array(data))
      if (plaintext === null) {
        this.log('warn', 'dropped a binary frame that failed to open (rx#' +
          this.session.receivedCount + ')')
        return
      }
      this.binaryHandler(plaintext)
      return
    }
    if (this.state === 'awaiting-relay-hello') {
      if (typeof data !== 'string') {
        this.failAll(new Error('expected a plaintext relay hello'))
        return
      }
      this.handleRelayHello(data)
      return
    }
    if (this.state === 'awaiting-ready') {
      this.handleReady(data)
      return
    }
    if (this.state === 'authenticating') {
      this.handleAuthReply(data)
      return
    }
    if (this.state === 'ready') {
      this.handleSealedResponse(data)
    }
  }

  private handleReady(raw: string): void {
    let parsed: E2EReadyLike | null = null
    try {
      parsed = JSON.parse(raw) as E2EReadyLike
    } catch (err) {
      this.failAll(new Error('invalid e2ee_ready JSON'))
      return
    }
    const ready = parseReady(parsed)
    if (ready === null || !this.session.acceptReady(ready)) {
      this.failAll(new Error('invalid e2ee_ready'))
      return
    }
    this.state = 'authenticating'
    this.log('info', 'e2ee_ready accepted, sending device token')
    this.socket.send(this.session.sealAuth(this.deviceToken)).catch((error: Error) => {
      this.failAll(error)
    })
  }

  private handleAuthReply(raw: string): void {
    const plaintext = this.session.openText(raw)
    if (plaintext === null) {
      this.failAll(new Error('e2ee auth reply failed to open'))
      return
    }
    if (!this.session.classifyAuthReply(plaintext)) {
      this.failAll(new Error('e2ee device authentication rejected'))
      return
    }
    this.state = 'ready'
    this.log('info', 'e2ee authenticated')
    this.startLiveness()
    if (this.handshakeTimer !== -1) {
      clearTimeout(this.handshakeTimer)
      this.handshakeTimer = -1
    }
    const resolve = this.handshakeResolve
    this.handshakeResolve = null
    this.handshakeReject = null
    if (resolve !== null) {
      resolve()
    }
  }

  private handleSealedResponse(raw: string): void {
    const plaintextPre = this.session.openText(raw)
    let preEnvelope: RpcEnvelope | null = null
    if (plaintextPre !== null) {
      try {
        preEnvelope = JSON.parse(plaintextPre) as RpcEnvelope
      } catch (err) {
        preEnvelope = null
      }
    }
    const isProbeReply = preEnvelope !== null && this.probeId.length > 0
      && preEnvelope.id === this.probeId
    const wasDecisiveProbe = isProbeReply && this.probingDecisively
    const probeOk = wasDecisiveProbe && preEnvelope !== null && preEnvelope.ok
    const callback = this.decisiveProbeCallback
    this.noteInbound(isProbeReply)
    const plaintext = plaintextPre
    if (plaintext === null) {
      this.log('warn', 'dropped a frame that failed to open (rx#' + this.session.receivedCount +
        ' len=' + raw.length + ')')
      return
    }
    let envelope: RpcEnvelope
    if (preEnvelope !== null) {
      envelope = preEnvelope
    } else {
      try {
        envelope = JSON.parse(plaintext) as RpcEnvelope
      } catch (err) {
        this.log('warn', 'dropped a non-JSON payload')
        return
      }
    }
    if (wasDecisiveProbe) {
      this.decisiveProbeCallback = undefined
      if (probeOk && callback !== undefined) {
        callback()
      }
    }
    // Read the pending entry before deleting it: delete-then-get made every reply look unsolicited.
    const settle = this.pending.get(envelope.id)
    this.clearTimer(envelope.id)
    this.pending.delete(envelope.id)
    this.pendingReject.delete(envelope.id)
    const settleStream = this.streams.get(envelope.id)
    if (settleStream !== undefined) {
      const frame = envelope.result as StreamFrame
      const isEnd = !envelope.ok || frame === undefined || frame.type === 'end' || frame.type === 'error'
      if (isEnd) {
        this.streams.delete(envelope.id)
      }
      settleStream(envelope)
      return
    }
    if (settle === undefined) {
      // Host-initiated event we did not subscribe to.
      return
    }
    settle(envelope)
  }

  private clearTimer(id: string): void {
    const timer = this.pendingTimers.get(id)
    if (timer !== undefined) {
      clearTimeout(timer)
      this.pendingTimers.delete(id)
    }
  }

  private failAll(error: Error): void {
    this.stopLiveness()
    if (this.handshakeTimer !== -1) {
      clearTimeout(this.handshakeTimer)
      this.handshakeTimer = -1
    }
    const wasLive = this.state !== 'closed'
    if (this.state !== 'closed') {
      this.state = 'closed'
    }
    const rejectHandshake = this.handshakeReject
    this.handshakeResolve = null
    this.handshakeReject = null
    if (rejectHandshake !== null) {
      rejectHandshake(error)
    }
    this.binaryHandler = undefined
    this.pending.clear()
    this.pendingTimers.forEach((timer: number) => clearTimeout(timer))
    this.pendingTimers.clear()
    this.streams.clear()
    const rejecters = this.pendingReject
    rejecters.forEach((reject: (error: Error) => void) => reject(error))
    this.pendingReject.clear()
    this.log('error', error.message)
    if (wasLive && !this.closedNotified) {
      this.closedNotified = true
      this.onClosed(error.message)
    }
  }

  private log(level: string, message: string): void {
    this.onLog(level, message)
  }
}
