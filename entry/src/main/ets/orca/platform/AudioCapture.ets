/**
 * 16 kHz mono PCM16 microphone capture for host-side dictation.
 *
 * readData fires with a reused buffer, so this copies before handing bytes on; the caller
 * batches and base64s them (dictationApi's DictationRunner).
 */
import { audio } from '@kit.AudioKit';
import { hilog } from '@kit.PerformanceAnalysisKit';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

export class AudioCapture {
  private capturer: audio.AudioCapturer | null = null;
  private active: boolean = false;

  /** Called with a private copy of each PCM16 LE buffer. */
  onAudio: (pcm: Uint8Array) => void = (pcm: Uint8Array): void => {};
  onError: (message: string) => void = (message: string): void => {};

  async start(): Promise<boolean> {
    if (this.active) {
      return true;
    }
    const options: audio.AudioCapturerOptions = {
      streamInfo: {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      },
      capturerInfo: {
        source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION,
        capturerFlags: 0
      }
    };
    try {
      const capturer = await audio.createAudioCapturer(options);
      capturer.on('readData', (buffer: ArrayBuffer): void => {
        this.onAudio(new Uint8Array(buffer.slice(0)));
      });
      await capturer.start();
      this.capturer = capturer;
      this.active = true;
      return true;
    } catch (err) {
      hilog.error(DOMAIN, TAG, 'audio capture start failed: %{public}s', JSON.stringify(err));
      this.onError('麦克风启动失败，请检查麦克风权限后重试。');
      await this.stop();
      return false;
    }
  }

  async stop(): Promise<void> {
    this.active = false;
    const capturer = this.capturer;
    this.capturer = null;
    if (capturer === null) {
      return;
    }
    try {
      capturer.off('readData');
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'audio capture off failed: %{public}s', JSON.stringify(err));
    }
    try {
      await capturer.stop();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'audio capture stop failed: %{public}s', JSON.stringify(err));
    }
    try {
      await capturer.release();
    } catch (err) {
      hilog.warn(DOMAIN, TAG, 'audio capture release failed: %{public}s', JSON.stringify(err));
    }
  }
}
