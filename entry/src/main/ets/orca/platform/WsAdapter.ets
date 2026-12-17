import { webSocket } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { OrcaSocket } from '../protocol/rpc';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaWs';

/** OrcaSocket backed by @ohos.net.webSocket. Text frames only: the v2 channel is base64 text. */
export class WsAdapter implements OrcaSocket {
  private ws: webSocket.WebSocket = webSocket.createWebSocket();
  private openHandler: () => void = (): void => {};
  private messageHandler: (data: string | ArrayBuffer) => void = (data: string | ArrayBuffer): void => {};
  private errorHandler: (message: string) => void = (message: string): void => {};
  private closeHandler: (code: number, reason: string) => void = (code: number, reason: string): void => {};
  /** Opened and last-inbound clocks: a drop must say how long the socket lived and how quiet it was. */
  private openedAt: number = 0;
  private lastInboundAt: number = 0;

  /** `lifetime=... idle=...` for the drop log: how long this socket lived and how long it had been silent. */
  private clock(): string {
    const now = Date.now();
    if (this.openedAt === 0) {
      return 'lifetime=none idle=none';
    }
    return 'lifetime=' + (now - this.openedAt) + 'ms idle=' + (now - this.lastInboundAt) + 'ms';
  }

  connect(url: string): Promise<void> {
    this.ws.on('open', (err: BusinessError, value: Object): void => {
      this.openedAt = Date.now();
      this.lastInboundAt = this.openedAt;
      hilog.info(DOMAIN, TAG, 'ws open %{public}s', url);
      this.openHandler();
    });
    this.ws.on('message', (err: BusinessError, data: string | ArrayBuffer): void => {
      if (err === undefined || err === null) {
        this.lastInboundAt = Date.now();
        this.messageHandler(data);
      }
    });
    this.ws.on('error', (err: BusinessError): void => {
      hilog.warn(DOMAIN, TAG, 'ws error code=%{public}d message=%{public}s %{public}s',
        err.code, err.message, this.clock());
      this.errorHandler(err.code + ' ' + err.message);
    });
    this.ws.on('close', (err: BusinessError, res: webSocket.CloseResult): void => {
      hilog.warn(DOMAIN, TAG, 'ws close code=%{public}d reason=%{public}s %{public}s',
        res.code, res.reason, this.clock());
      this.closeHandler(res.code, res.reason);
    });
    return this.ws.connect(url).then((ok: boolean): void => {
      if (!ok) {
        throw new Error('websocket connect refused');
      }
    });
  }

  /**
   * The v2 AEAD nonce carries a strict per-direction counter, so the desktop can only open
   * frame N+1 after frame N. Issuing several sends in one tick let the native socket reorder
   * them; one swapped pair then desynced the counter for the rest of the socket and the
   * desktop closed with 4003. Chain the writes so the wire order is the seal order.
   */
  private tail: Promise<void> = Promise.resolve()

  send(data: string): Promise<void> {
    const next: Promise<void> = this.tail.then((): Promise<void> => this.write(data))
    this.tail = next.then((): void => {}, (): void => {})
    return next
  }

  private write(data: string): Promise<void> {
    return this.ws.send(data).then((ok: boolean): void => {
      if (!ok) {
        throw new Error('websocket send failed');
      }
    }, (err: BusinessError): void => {
      throw new Error('websocket send rejected: ' + err.code + ' ' + err.message);
    });
  }

  close(): void {
    this.ws.close().then((ok: boolean): void => {}, (err: BusinessError): void => {});
  }

  onOpen(handler: () => void): void {
    this.openHandler = handler;
  }

  onMessage(handler: (data: string | ArrayBuffer) => void): void {
    this.messageHandler = handler;
  }

  onError(handler: (message: string) => void): void {
    this.errorHandler = handler;
  }

  onClose(handler: (code: number, reason: string) => void): void {
    this.closeHandler = handler;
  }
}
