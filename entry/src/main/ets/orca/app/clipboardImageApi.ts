/**
 * Composer image attachments: photo picker, base64 reads, and the host's chunked
 * clipboard image upload. Host paths are what the agent session receives; the phone
 * URI is kept beside it for the chip and for rendering the sent message.
 */
import { common } from '@kit.AbilityKit';
import { camera, cameraPicker } from '@kit.CameraKit';
import { fileIo, fileUri, picker } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { OrcaRpcClient } from '../protocol/rpc';

/** Matches the host's StartImageUpload / SaveImageAsTempFile ceiling (24MB base64 chars). */
const MAX_BASE64_CHARS: number = 24 * 1024 * 1024;
/** CLIPBOARD_IMAGE_UPLOAD_CHUNK_BASE64_CHARS from clipboard-params.ts. */
const CHUNK_BASE64_CHARS: number = 512 * 1024;
/** Older hosts answering only saveImageAsTempFile fall back under this limit. */
const SINGLE_FRAME_FALLBACK_CHARS: number = 256 * 1024;

const DATA_URL_PREFIX: RegExp = /^data:image\/[a-z0-9.+-]+;base64,/i;

export class PendingChatImage {
  id: string = '';
  /** Host path returned by commit/start fallback; goes into the send body. */
  path: string = '';
  /** Phone file URI for the chip and for the sent transcript row. */
  previewUri: string = '';
}

/** One picked document uploaded to the host, waiting as an attachment chip in the composer. */
export class PendingChatFile {
  id: string = '';
  /** The picked name shown on the chip; the host temp path keeps the same basename. */
  name: string = '';
  /** Host temp path; the send body references it as an `@path` token. */
  path: string = '';
}

class StartParams {
  expectedBase64Length: number = 0;
  /** Older hosts drop the key and name the temp file .png; newer ones keep the picked name. */
  fileName?: string;
}

class AppendParams {
  uploadId: string = '';
  offset: number = 0;
  contentBase64: string = '';
}

class UploadIdParams {
  uploadId: string = '';
}

class SaveParams {
  contentBase64: string = '';
  connectionId: string | null = null;
}

interface StartReply {
  uploadId?: string;
}

function isMethodMissing(message: string): boolean {
  return message.indexOf('method_not_found') >= 0 || message.indexOf('Unknown method') >= 0;
}

function normalizeBase64(data: string): string {
  const content = data.replace(DATA_URL_PREFIX, '');
  if (content.length > MAX_BASE64_CHARS) {
    throw new Error('图片过大（base64 超过 24MB）');
  }
  return content;
}

/** PhotoViewPicker needs no album permission; only the picked URIs are readable. */
export async function pickPhotoUris(maxSelectNumber: number): Promise<string[]> {
  const options = new photoAccessHelper.PhotoSelectOptions();
  options.MIMEType = photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE;
  options.maxSelectNumber = maxSelectNumber;
  const result: photoAccessHelper.PhotoSelectResult =
    await new photoAccessHelper.PhotoViewPicker().select(options);
  const out: string[] = [];
  for (let i = 0; i < result.photoUris.length; i++) {
    out.push(result.photoUris[i]);
  }
  return out;
}

/**
 * The system camera UI, no camera permission needed: it runs out of process and returns a media
 * URI. Undefined when the user backs out, which the caller treats as "nothing picked".
 */
export async function pickCameraPhotoUri(context: common.UIAbilityContext): Promise<string | undefined> {
  const profile: cameraPicker.PickerProfile = {
    cameraPosition: camera.CameraPosition.CAMERA_POSITION_BACK
  };
  const result: cameraPicker.PickerResult =
    await cameraPicker.pick(context, [cameraPicker.PickerMediaType.PHOTO], profile);
  if (result.resultCode !== 0 || result.resultUri.length === 0) {
    return undefined;
  }
  return result.resultUri;
}

/** One picked document: its base64 bytes plus the name the host should keep on the temp file. */
export class PickedDocument {
  name: string = '';
  base64: string = '';
}

/** DocumentViewPicker exposes only what the user taps; no storage permission is asked for. */
export async function pickDocuments(context: common.UIAbilityContext,
  maxSelectNumber: number): Promise<PickedDocument[]> {
  const options = new picker.DocumentSelectOptions();
  options.maxSelectNumber = maxSelectNumber;
  const uris: string[] = await new picker.DocumentViewPicker(context).select(options);
  const out: PickedDocument[] = [];
  for (let i = 0; i < uris.length; i++) {
    const uri = uris[i];
    let name = '';
    try {
      name = new fileUri.FileUri(uri).name;
    } catch (err) {
      name = '';
    }
    const picked = new PickedDocument();
    picked.name = name;
    picked.base64 = readUriBase64(uri);
    out.push(picked);
  }
  return out;
}

/** The picked media URI's bytes, base64-encoded by the system helper. */
export function readUriBase64(uri: string): string {
  const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
  try {
    const info = fileIo.statSync(file.fd);
    const buffer = new ArrayBuffer(info.size);
    const read = fileIo.readSync(file.fd, buffer);
    const bytes = new Uint8Array(buffer.slice(0, read));
    return new util.Base64Helper().encodeToStringSync(bytes);
  } finally {
    fileIo.closeSync(file);
  }
}

/**
 * clipboard.startImageUpload → appendImageUploadChunk (512KB base64 chars) → commitImageUpload,
 * aborting on failure so the host slot frees immediately. Older hosts without the chunked
 * methods get one saveImageAsTempFile frame for small images. Host errors keep their text.
 */
export async function uploadClipboardImage(client: OrcaRpcClient, data: string,
  executionHost?: string, fileName?: string): Promise<string> {
  const content = normalizeBase64(data);
  try {
    const startParams = new StartParams();
    startParams.expectedBase64Length = content.length;
    if (fileName !== undefined && fileName.length > 0) {
      startParams.fileName = fileName;
    }
    const start = await client.call<StartReply>('clipboard.startImageUpload', startParams, executionHost);
    const uploadId = start.result.uploadId;
    if (uploadId === undefined || uploadId.length === 0) {
      throw new Error('宿主未返回 uploadId');
    }
    try {
      for (let offset = 0; offset < content.length; offset += CHUNK_BASE64_CHARS) {
        const append = new AppendParams();
        append.uploadId = uploadId;
        append.offset = offset;
        append.contentBase64 = content.substring(offset, offset + CHUNK_BASE64_CHARS);
        await client.call<Object>('clipboard.appendImageUploadChunk', append, executionHost);
      }
      const commitParams = new UploadIdParams();
      commitParams.uploadId = uploadId;
      const commit = await client.call<string>('clipboard.commitImageUpload', commitParams, executionHost);
      if (commit.result.length === 0) {
        throw new Error('宿主未返回图片路径');
      }
      return commit.result;
    } catch (err) {
      const abortParams = new UploadIdParams();
      abortParams.uploadId = uploadId;
      client.call<Object>('clipboard.abortImageUpload', abortParams, executionHost)
        .then((): void => {}, (): void => {});
      throw err;
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : 'unknown';
    if (!isMethodMissing(message) || content.length > SINGLE_FRAME_FALLBACK_CHARS) {
      throw new Error(message);
    }
    const save = new SaveParams();
    save.contentBase64 = content;
    const saved = await client.call<string>('clipboard.saveImageAsTempFile', save, executionHost);
    if (saved.result.length === 0) {
      throw new Error('宿主未返回图片路径');
    }
    return saved.result;
  }
}