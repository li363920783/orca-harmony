/**
 * Voice dictation against the paired host's speech runtime.
 *
 * Host contract (src/main/runtime/rpc/methods/speech/speech.ts):
 *   speech.models.list {worktreeId?}          → setup state; missing on desktops that predate mobile speech
 *   speech.dictation.start {dictationId, modelId?, worktreeId?} → {dictationId, modelId, dedupesResentChunks}
 *   speech.dictation.chunk {dictationId, audioBase64, sampleRate, seq?} → {dictationId, text?, audioLimitReached?}
 *   speech.dictation.finish {dictationId}     → {dictationId, text}   (runs AI cleanup, so it is slow)
 *   speech.dictation.cancel {dictationId}     → {dictationId}         (fire and forget)
 *
 * The phone streams 16 kHz mono PCM16 LE; the host transcribes. One dictation per phone at a time,
 * and the host drops a session that sends nothing for 30 s.
 */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { OrcaRpcClient } from '../protocol/rpc';
import { encodeBase64 } from '../core/bytes';
import { hostErrorText } from './hostErrors';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

export const DICTATION_SAMPLE_RATE: number = 16000;
/** MAX_DICTATION_AUDIO_CHUNK_BYTES in speech-params.ts (5 s of PCM16). */
export const MAX_DICTATION_AUDIO_CHUNK_BYTES: number = 160000;
/** Send partial audio every ~0.5 s so the host's partial text keeps up while the user talks. */
const FLUSH_BYTES: number = 16000;

/** Host finish deadline: max(60 s, 30 s + wavBytes/125 ms) + 15 s (dictation-finish-deadlines.ts). */
export function dictationFinishTimeoutMs(audioBytes: number): number {
  const wavBytes = audioBytes + 44;
  return Math.max(60000, 30000 + Math.ceil(wavBytes / 125)) + 15000;
}

export class DictationSupport {
  /** The host answered speech.models.list; false means an older desktop without mobile speech. */
  supported: boolean = false;
  /** The probe got an answer at all: a timeout proves nothing about support either way. */
  reachable: boolean = false;
  /** Enabled, a model is selected and that model is ready. */
  usable: boolean = false;
  /** What to tell the user when supported but not usable. */
  hint: string = '';
  /** The selected model; empty lets the host use its own setting. */
  modelId: string = '';
}

export class DictationOutcome {
  ok: boolean = false;
  text: string = '';
  message: string = '';
}

class WorktreeParams {
  worktreeId?: string = undefined;
}

class StartParams {
  dictationId: string = '';
  modelId?: string = undefined;
  worktreeId?: string = undefined;
}

class ChunkParams {
  dictationId: string = '';
  audioBase64: string = '';
  sampleRate: number = DICTATION_SAMPLE_RATE;
  seq?: number = undefined;
}

class HandleParams {
  dictationId: string = '';
}

interface WireModel {
  id?: string;
  status?: string;
  recommended?: boolean;
}

interface WireSetup {
  enabled?: boolean;
  selectedModelId?: string;
  models?: WireModel[];
}

interface WireStart {
  dictationId?: string;
  modelId?: string;
}

interface WireChunk {
  dictationId?: string;
  text?: string;
  audioLimitReached?: boolean;
}

interface WireFinish {
  dictationId?: string;
  text?: string;
}

function errorText(err: Object): string {
  return err instanceof Error ? err.message : '';
}

/** Host dictation codes → a Chinese sentence; unknown codes keep the generic host mapping. */
export function dictationErrorText(err: Object): string {
  const text = errorText(err);
  const at = text.indexOf(':');
  const code = at > 0 ? text.substring(0, at) : text;
  if (code === 'voice_dictation_disabled') {
    return '电脑上的语音听写已关闭，请在电脑的 Orca 设置里打开。';
  }
  if (code === 'voice_model_not_selected') {
    return '电脑上还没选语音模型，请在电脑的 Orca 设置里选一个。';
  }
  if (code.indexOf('voice_model_not_ready') === 0) {
    return '语音模型还没准备好（可能仍在下载），请稍后再试。';
  }
  if (code === 'voice_dictation_unavailable' || code.indexOf('speech_unavailable') === 0) {
    return '这台电脑的语音功能当前不可用。';
  }
  if (code === 'local_speech_unavailable') {
    return '电脑上的本地语音识别组件不可用，请在电脑上检查 Orca 的语音设置。';
  }
  // The host crashed starting the recognizer (e.g. a missing native module); the raw
  // `ERR_MODULE_NOT_FOUND` path is not something the user can act on.
  if (code === 'runtime_error') {
    return '电脑上的语音组件启动失败，请在电脑上重启 Orca 后再试。';
  }
  if (code === 'dictation_already_active') {
    return '已有一台设备正在听写，请稍后再试。';
  }
  if (code === 'dictation_session_limit') {
    return '电脑上同时听写的会话已满，请稍后再试。';
  }
  if (code === 'dictation_model_busy') {
    return '另一台设备正在用不同的语音模型听写，请稍后再试。';
  }
  if (code === 'dictation_requires_mobile_client') {
    return '请重新配对这个手机后再用听写。';
  }
  if (code === 'dictation_owner_mismatch' || code === 'dictation_stream_not_started'
    || code === 'dictation_stream_closing' || code === 'dictation_canceled') {
    return '听写与电脑的连接已断开，请重试。';
  }
  return hostErrorText(err);
}

/** Whether an error means this host simply has no mobile dictation (legacy desktop). */
function isUnsupported(err: Object): boolean {
  const text = errorText(err);
  const at = text.indexOf(':');
  const code = at > 0 ? text.substring(0, at) : '';
  return code === 'method_not_found' || text.indexOf('not available to mobile clients') >= 0;
}

/** Probe support and readiness; never throws. */
export async function readDictationSupport(client: OrcaRpcClient, worktreeId: string,
  executionHost?: string): Promise<DictationSupport> {
  const out = new DictationSupport();
  const params = new WorktreeParams();
  if (worktreeId.length > 0) {
    params.worktreeId = worktreeId;
  }
  try {
    const call = await client.call<WireSetup>('speech.models.list', params, executionHost);
    const reply = call.result;
    out.supported = true;
    out.reachable = true;
    const modelId = reply.selectedModelId !== undefined ? reply.selectedModelId : '';
    out.modelId = modelId;
    const models = reply.models !== undefined ? reply.models : [];
    let selectedStatus: string = '';
    for (let i = 0; i < models.length; i++) {
      if (models[i].id === modelId) {
        selectedStatus = models[i].status !== undefined ? models[i].status : '';
        break;
      }
    }
    out.usable = reply.enabled === true && modelId.length > 0 && selectedStatus === 'ready';
    if (reply.enabled !== true) {
      out.hint = '电脑上的语音听写已关闭，请在电脑的 Orca 设置里打开。';
    } else if (modelId.length === 0) {
      out.hint = '电脑上还没选语音模型，请在电脑的 Orca 设置里选一个。';
    } else if (selectedStatus !== 'ready') {
      out.hint = '语音模型还没准备好（可能仍在下载），请稍后再试。';
    }
  } catch (err) {
    // Any failure leaves the button hidden: a legacy host has no speech RPCs, and a dropped
    // connection cannot prove support either way.
    out.supported = false;
    if (!isUnsupported(err)) {
      hilog.warn(DOMAIN, TAG, 'dictation probe failed: %{public}s', errorText(err));
    }
  }
  return out;
}

export function newDictationId(): string {
  let suffix: string = '';
  for (let i = 0; i < 3; i++) {
    let part = Math.floor(Math.random() * 0xffffffff).toString(16);
    while (part.length < 8) {
      part = '0' + part;
    }
    suffix += part;
  }
  return 'harmony-' + Date.now().toString() + '-' + suffix;
}

/** One live dictation: buffers capture audio, keeps one chunk in flight, reports partial text. */
export class DictationRunner {
  private client: OrcaRpcClient;
  private executionHost: string = '';
  private worktreeId: string = '';
  private modelId: string = '';
  private dictationId: string = '';
  private seq: number = 0;
  private pending: Uint8Array[] = [];
  private pendingBytes: number = 0;
  private audioBytes: number = 0;
  private closed: boolean = false;
  private failure: string = '';
  private lastPump: Promise<void> = Promise.resolve();

  onText: (text: string) => void = (text: string): void => {};
  /** A chunk failed or the host ended the session; the caller should stop capture and abort. */
  onError: (message: string) => void = (message: string): void => {};
  /** Cloud upload cap reached: stop recording, the kept text is all that will arrive. */
  onLimit: () => void = (): void => {};

  constructor(client: OrcaRpcClient, executionHost: string, worktreeId: string, modelId: string) {
    this.client = client;
    this.executionHost = executionHost;
    this.worktreeId = worktreeId;
    this.modelId = modelId;
  }

  failed(): boolean {
    return this.failure.length > 0;
  }

  async start(): Promise<DictationOutcome> {
    const outcome = new DictationOutcome();
    this.dictationId = newDictationId();
    const params = new StartParams();
    params.dictationId = this.dictationId;
    if (this.modelId.length > 0) {
      params.modelId = this.modelId;
    }
    if (this.worktreeId.length > 0) {
      params.worktreeId = this.worktreeId;
    }
    try {
      const reply = (await this.client.call<WireStart>('speech.dictation.start', params, this.executionHost)).result;
      if (reply.modelId !== undefined && reply.modelId.length > 0) {
        this.modelId = reply.modelId;
      }
      outcome.ok = true;
      return outcome;
    } catch (err) {
      outcome.message = dictationErrorText(err);
      hilog.warn(DOMAIN, TAG, 'dictation.start failed: %{public}s', outcome.message);
      return outcome;
    }
  }

  /** Capture callback: queue PCM and send whatever is due, one chunk in flight at a time. */
  push(pcm: Uint8Array): void {
    if (this.closed || pcm.length === 0) {
      return;
    }
    this.pending.push(pcm);
    this.pendingBytes += pcm.length;
    this.audioBytes += pcm.length;
    this.lastPump = this.lastPump.then((): Promise<void> => this.pump(false));
  }

  /** Flush the tail, then finish (host runs cleanup, hence the long timeout). */
  async finish(): Promise<DictationOutcome> {
    const outcome = new DictationOutcome();
    this.lastPump = this.lastPump.then((): Promise<void> => this.pump(true));
    await this.lastPump;
    if (this.failure.length > 0) {
      outcome.message = this.failure;
      return outcome;
    }
    if (this.closed) {
      outcome.message = '听写已结束';
      return outcome;
    }
    const params = new HandleParams();
    params.dictationId = this.dictationId;
    try {
      const timeout = dictationFinishTimeoutMs(this.audioBytes);
      const reply = (await this.client.call<WireFinish>('speech.dictation.finish', params,
        this.executionHost, timeout)).result;
      outcome.ok = true;
      outcome.text = reply.text !== undefined ? reply.text : '';
      this.closed = true;
      return outcome;
    } catch (err) {
      outcome.message = dictationErrorText(err);
      hilog.warn(DOMAIN, TAG, 'dictation.finish failed: %{public}s', outcome.message);
      return outcome;
    }
  }

  /** Give up: stop sending and tell the host to discard the session. */
  abort(): void {
    this.closed = true;
    this.pending = [];
    this.pendingBytes = 0;
    if (this.dictationId.length === 0) {
      return;
    }
    const params = new HandleParams();
    params.dictationId = this.dictationId;
    this.client.call<WireFinish>('speech.dictation.cancel', params, this.executionHost)
      .then((): void => {}, (): void => {});
  }

  private async pump(force: boolean): Promise<void> {
    if (this.closed || this.failure.length > 0) {
      return;
    }
    if (!force && this.pendingBytes < FLUSH_BYTES) {
      return;
    }
    while (!this.closed && this.pendingBytes > 0) {
      const take = Math.min(this.pendingBytes, MAX_DICTATION_AUDIO_CHUNK_BYTES);
      const bytes = this.take(take);
      const params = new ChunkParams();
      params.dictationId = this.dictationId;
      params.audioBase64 = encodeBase64(bytes);
      params.seq = this.seq;
      this.seq++;
      try {
        const reply = (await this.client.call<WireChunk>('speech.dictation.chunk', params,
          this.executionHost)).result;
        if (reply.text !== undefined && reply.text.length > 0) {
          this.onText(reply.text);
        }
        if (reply.audioLimitReached === true) {
          this.closed = true;
          this.pending = [];
          this.pendingBytes = 0;
          this.onLimit();
          return;
        }
      } catch (err) {
        this.failure = dictationErrorText(err);
        this.closed = true;
        this.pending = [];
        this.pendingBytes = 0;
        hilog.warn(DOMAIN, TAG, 'dictation.chunk failed: %{public}s', this.failure);
        this.onError(this.failure);
        return;
      }
    }
  }

  private take(count: number): Uint8Array {
    const out = new Uint8Array(count);
    let filled = 0;
    while (filled < count && this.pending.length > 0) {
      const head = this.pending[0];
      const need = count - filled;
      if (head.length <= need) {
        out.set(head, filled);
        filled += head.length;
        this.pending.shift();
      } else {
        out.set(head.subarray(0, need), filled);
        this.pending[0] = head.subarray(need);
        filled += need;
      }
    }
    this.pendingBytes -= count;
    if (this.pendingBytes < 0) {
      this.pendingBytes = 0;
    }
    return filled === count ? out : out.subarray(0, filled);
  }
}
