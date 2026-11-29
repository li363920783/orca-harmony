/** File-kind classification, formatting and sorting for the files browser. */
import { FileEntry } from '../orca/app/filesApi';

export const KIND_DIRECTORY: number = 0;
export const KIND_CODE: number = 1;
export const KIND_MARKDOWN: number = 2;
export const KIND_IMAGE: number = 3;
export const KIND_TEXT: number = 4;
export const KIND_BINARY: number = 5;
export const KIND_LINK: number = 6;

export const FILTER_ALL: number = 0;
export const FILTER_DIRECTORY: number = 1;
export const FILTER_CODE: number = 2;
export const FILTER_IMAGE: number = 3;
export const FILTER_TEXT: number = 4;

export const SORT_NAME: number = 0;
export const SORT_TIME: number = 1;
export const SORT_SIZE: number = 2;

const CODE_EXTENSIONS: string[] = [
  'ts', 'tsx', 'js', 'jsx', 'mjs', 'cjs', 'ets', 'arkts', 'json', 'json5', 'py', 'go', 'rs',
  'java', 'kt', 'kts', 'swift', 'c', 'h', 'cc', 'cpp', 'cxx', 'hpp', 'cs', 'rb', 'php', 'sh',
  'bash', 'zsh', 'fish', 'ps1', 'bat', 'sql', 'css', 'scss', 'less', 'html', 'htm', 'xml',
  'yml', 'yaml', 'toml', 'ini', 'conf', 'lua', 'dart', 'vue', 'svelte', 'gradle', 'mk'
];
const MARKDOWN_EXTENSIONS: string[] = ['md', 'markdown', 'mdx', 'mdc'];
const IMAGE_EXTENSIONS: string[] = ['png', 'jpg', 'jpeg', 'gif', 'webp', 'bmp', 'svg', 'ico', 'heic', 'tif', 'tiff'];
const BINARY_EXTENSIONS: string[] = [
  'zip', 'tar', 'gz', 'tgz', 'bz2', 'xz', '7z', 'rar', 'pdf', 'doc', 'docx', 'xls', 'xlsx',
  'ppt', 'pptx', 'exe', 'dll', 'so', 'dylib', 'a', 'o', 'class', 'jar', 'wasm', 'bin', 'dat',
  'mp3', 'wav', 'flac', 'aac', 'ogg', 'mp4', 'mov', 'avi', 'mkv', 'webm', 'ttf', 'otf', 'woff',
  'woff2', 'eot', 'db', 'sqlite', 'lockb'
];
const SPECIAL_CODE_NAMES: string[] = [
  'dockerfile', 'makefile', 'cmakelists.txt', '.gitignore', '.gitattributes', '.env',
  '.editorconfig', '.npmrc', '.bashrc', '.zshrc', 'procfile', 'license'
];

export function extensionOf(name: string): string {
  const slash = name.lastIndexOf('/');
  const base = slash < 0 ? name : name.substring(slash + 1);
  const dot = base.lastIndexOf('.');
  return dot <= 0 ? '' : base.substring(dot + 1).toLowerCase();
}

export function baseNameOf(path: string): string {
  const slash = path.lastIndexOf('/');
  return slash < 0 ? path : path.substring(slash + 1);
}

function has(values: string[], value: string): boolean {
  return values.indexOf(value) >= 0;
}

export function classify(entry: FileEntry): number {
  if (entry.isDirectory) {
    return KIND_DIRECTORY;
  }
  if (entry.isSymlink) {
    return KIND_LINK;
  }
  const name = baseNameOf(entry.name);
  const lower = name.toLowerCase();
  if (has(SPECIAL_CODE_NAMES, lower)) {
    return KIND_CODE;
  }
  const ext = extensionOf(name);
  if (has(MARKDOWN_EXTENSIONS, ext)) {
    return KIND_MARKDOWN;
  }
  if (has(IMAGE_EXTENSIONS, ext)) {
    return KIND_IMAGE;
  }
  if (has(CODE_EXTENSIONS, ext)) {
    return KIND_CODE;
  }
  if (has(BINARY_EXTENSIONS, ext)) {
    return KIND_BINARY;
  }
  return KIND_TEXT;
}

/** Short glyph drawn in the row's icon tile; a folder symbol covers directories. */
export function iconOf(kind: number): string {
  if (kind === KIND_DIRECTORY) {
    return '';
  }
  if (kind === KIND_CODE) {
    return '</>';
  }
  if (kind === KIND_MARKDOWN) {
    return 'M↓';
  }
  if (kind === KIND_IMAGE) {
    return '▧';
  }
  if (kind === KIND_BINARY) {
    return '01';
  }
  if (kind === KIND_LINK) {
    return '↗';
  }
  return '≡';
}

export function kindLabel(kind: number): string {
  if (kind === KIND_DIRECTORY) {
    return '目录';
  }
  if (kind === KIND_CODE) {
    return '代码';
  }
  if (kind === KIND_MARKDOWN) {
    return 'Markdown';
  }
  if (kind === KIND_IMAGE) {
    return '图片';
  }
  if (kind === KIND_BINARY) {
    return '二进制';
  }
  if (kind === KIND_LINK) {
    return '链接';
  }
  return '文本';
}

export function formatSize(size: number): string {
  if (size < 0) {
    return '';
  }
  if (size < 1024) {
    return size + ' B';
  }
  if (size < 1024 * 1024) {
    return (size / 1024).toFixed(1) + ' KB';
  }
  if (size < 1024 * 1024 * 1024) {
    return (size / (1024 * 1024)).toFixed(1) + ' MB';
  }
  return (size / (1024 * 1024 * 1024)).toFixed(2) + ' GB';
}

function pad2(value: number): string {
  return value < 10 ? '0' + value : '' + value;
}

export function formatTime(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const date = new Date(ms);
  return date.getFullYear() + '-' + pad2(date.getMonth() + 1) + '-' + pad2(date.getDate()) +
    ' ' + pad2(date.getHours()) + ':' + pad2(date.getMinutes());
}

export function relativeTimeOf(ms: number): string {
  if (ms <= 0) {
    return '';
  }
  const delta = Date.now() - ms;
  if (delta < 60000) {
    return '刚刚';
  }
  if (delta < 3600000) {
    return Math.floor(delta / 60000) + ' 分钟前';
  }
  if (delta < 86400000) {
    return Math.floor(delta / 3600000) + ' 小时前';
  }
  if (delta < 2592000000) {
    return Math.floor(delta / 86400000) + ' 天前';
  }
  return formatTime(ms);
}

function matchesFilter(kind: number, filter: number): boolean {
  if (filter === FILTER_ALL) {
    return true;
  }
  if (filter === FILTER_DIRECTORY) {
    return kind === KIND_DIRECTORY;
  }
  if (filter === FILTER_CODE) {
    return kind === KIND_CODE;
  }
  if (filter === FILTER_IMAGE) {
    return kind === KIND_IMAGE;
  }
  return kind === KIND_TEXT || kind === KIND_MARKDOWN || kind === KIND_LINK ||
    kind === KIND_BINARY;
}

function compareName(left: FileEntry, right: FileEntry): number {
  const a = left.name.toLowerCase();
  const b = right.name.toLowerCase();
  return a < b ? -1 : (a > b ? 1 : 0);
}

/** Directories stay above files; the chosen key orders rows inside each group. */
export function visibleEntries(entries: FileEntry[], query: string, filter: number,
  sort: number, ascending: boolean): FileEntry[] {
  const needle = query.trim().toLowerCase();
  const out: FileEntry[] = [];
  for (let i = 0; i < entries.length; i++) {
    const entry = entries[i];
    if (needle.length > 0 && entry.name.toLowerCase().indexOf(needle) < 0) {
      continue;
    }
    if (!matchesFilter(classify(entry), filter)) {
      continue;
    }
    out.push(entry);
  }
  out.sort((left: FileEntry, right: FileEntry): number => {
    if (left.isDirectory !== right.isDirectory) {
      return left.isDirectory ? -1 : 1;
    }
    let order: number = 0;
    if (sort === SORT_TIME) {
      order = left.mtimeMs - right.mtimeMs;
    } else if (sort === SORT_SIZE) {
      order = left.size - right.size;
    } else {
      order = compareName(left, right);
    }
    if (order === 0) {
      order = compareName(left, right);
    }
    return ascending ? order : -order;
  });
  return out;
}

export function breadcrumbSegments(path: string): string[] {
  if (path.length === 0) {
    return [];
  }
  return path.split('/');
}

export function pathAtSegments(segments: string[], count: number): string {
  const out: string[] = [];
  for (let i = 0; i < count && i < segments.length; i++) {
    out.push(segments[i]);
  }
  return out.join('/');
}