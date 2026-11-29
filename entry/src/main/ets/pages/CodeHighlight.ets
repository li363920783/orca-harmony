/** Minimal, dependency-free syntax highlighter and Markdown block parser for the preview page. */
import { extensionOf } from './FileTypes';

export const TOKEN_PLAIN: number = 0;
export const TOKEN_KEYWORD: number = 1;
export const TOKEN_STRING: number = 2;
export const TOKEN_COMMENT: number = 3;
export const TOKEN_NUMBER: number = 4;
export const TOKEN_BOLD: number = 5;
export const TOKEN_ITALIC: number = 6;
export const TOKEN_INLINE_CODE: number = 7;
export const TOKEN_LINK: number = 8;

export const MD_HEADING: number = 0;
export const MD_BULLET: number = 1;
export const MD_ORDERED: number = 2;
export const MD_QUOTE: number = 3;
export const MD_CODE: number = 4;
export const MD_RULE: number = 5;
export const MD_PARAGRAPH: number = 6;
export const MD_BLANK: number = 7;

export class Token {
  text: string = '';
  kind: number = TOKEN_PLAIN;

  constructor(text: string, kind: number) {
    this.text = text;
    this.kind = kind;
  }
}

export class MdBlock {
  kind: number = MD_PARAGRAPH;
  level: number = 0;
  text: string = '';
  lang: string = '';
  lines: string[] = [];
}

class ScanState {
  inBlockComment: boolean = false;
}

const KEYWORDS: string[] = [
  'abstract', 'as', 'async', 'await', 'bool', 'break', 'byte', 'case', 'catch', 'chan',
  'char', 'class', 'const', 'continue', 'crate', 'debugger', 'default', 'defer', 'def', 'del',
  'delete', 'do', 'double', 'elif', 'else', 'enum', 'except', 'export', 'extends', 'extern',
  'false', 'final', 'finally', 'float', 'fn', 'for', 'from', 'func', 'function', 'global',
  'go', 'if', 'impl', 'implements', 'import', 'in', 'instanceof', 'int', 'interface', 'is',
  'lambda', 'let', 'long', 'loop', 'match', 'mod', 'mut', 'namespace', 'new', 'nil', 'none',
  'not', 'null', 'or', 'override', 'package', 'pass', 'private', 'protected', 'pub', 'public',
  'raise', 'readonly', 'ref', 'return', 'select', 'self', 'short', 'static', 'struct', 'super',
  'switch', 'this', 'throw', 'trait', 'true', 'try', 'type', 'typedef', 'typeof', 'undefined',
  'union', 'unsafe', 'use', 'using', 'var', 'virtual', 'void', 'volatile', 'where', 'while',
  'with', 'yield', 'None', 'True', 'False'
];

function isKeyword(word: string): boolean {
  return KEYWORDS.indexOf(word) >= 0;
}

function isWordChar(ch: string): boolean {
  return (ch >= 'a' && ch <= 'z') || (ch >= 'A' && ch <= 'Z') ||
    (ch >= '0' && ch <= '9') || ch === '_' || ch === '$';
}

function isDigit(ch: string): boolean {
  return ch >= '0' && ch <= '9';
}

/** Language family decides comment markers; the keyword set is shared. */
export function languageOf(name: string): string {
  const ext = extensionOf(name);
  if (ext === 'py') {
    return 'py';
  }
  if (ext === 'sh' || ext === 'bash' || ext === 'zsh' || ext === 'fish') {
    return 'sh';
  }
  if (ext === 'yml' || ext === 'yaml' || ext === 'toml' || ext === 'ini' || ext === 'conf') {
    return 'shellLike';
  }
  if (ext === 'sql') {
    return 'sql';
  }
  if (ext === 'go') {
    return 'go';
  }
  if (ext === 'rs') {
    return 'rs';
  }
  if (ext === 'java' || ext === 'kt' || ext === 'kts' || ext === 'c' || ext === 'h' ||
    ext === 'cc' || ext === 'cpp' || ext === 'hpp' || ext === 'cs' || ext === 'swift' ||
    ext === 'dart' || ext === 'php' || ext === 'rb') {
    return 'c';
  }
  return 'js';
}

function expandTabs(line: string): string {
  return line.split('\t').join('  ');
}

function pushToken(out: Token[], text: string, kind: number): void {
  if (text.length === 0) {
    return;
  }
  if (kind === TOKEN_PLAIN && out.length > 0 && out[out.length - 1].kind === TOKEN_PLAIN) {
    out[out.length - 1].text += text;
    return;
  }
  out.push(new Token(text, kind));
}

function tokenizeLine(line: string, lang: string, state: ScanState): Token[] {
  const out: Token[] = [];
  const hashComment: boolean = lang === 'py' || lang === 'sh' || lang === 'shellLike';
  const dashComment: boolean = lang === 'sql';
  let i: number = 0;
  while (i < line.length) {
    if (state.inBlockComment) {
      const end = line.indexOf('*/', i);
      if (end < 0) {
        pushToken(out, line.substring(i), TOKEN_COMMENT);
        return out;
      }
      pushToken(out, line.substring(i, end + 2), TOKEN_COMMENT);
      state.inBlockComment = false;
      i = end + 2;
      continue;
    }
    const ch = line.charAt(i);
    const two = line.substring(i, i + 2);
    if (two === '/*' && !hashComment) {
      const end = line.indexOf('*/', i + 2);
      if (end < 0) {
        pushToken(out, line.substring(i), TOKEN_COMMENT);
        state.inBlockComment = true;
        return out;
      }
      pushToken(out, line.substring(i, end + 2), TOKEN_COMMENT);
      i = end + 2;
      continue;
    }
    if ((two === '//' && !hashComment && !dashComment) ||
      (ch === '#' && hashComment) || (two === '--' && dashComment)) {
      pushToken(out, line.substring(i), TOKEN_COMMENT);
      return out;
    }
    if (ch === '"' || ch === '\'' || ch === '`') {
      let j = i + 1;
      while (j < line.length) {
        const next = line.charAt(j);
        if (next === '\\') {
          j += 2;
          continue;
        }
        if (next === ch) {
          j++;
          break;
        }
        j++;
      }
      pushToken(out, line.substring(i, j), TOKEN_STRING);
      i = j;
      continue;
    }
    if (isDigit(ch) && (i === 0 || !isWordChar(line.charAt(i - 1)))) {
      let j = i + 1;
      while (j < line.length) {
        const next = line.charAt(j);
        if (isDigit(next) || next === '.' || next === 'x' || next === 'X' ||
          (next >= 'a' && next <= 'f') || (next >= 'A' && next <= 'F')) {
          j++;
        } else {
          break;
        }
      }
      pushToken(out, line.substring(i, j), TOKEN_NUMBER);
      i = j;
      continue;
    }
    if (isWordChar(ch)) {
      let j = i + 1;
      while (j < line.length && isWordChar(line.charAt(j))) {
        j++;
      }
      const word = line.substring(i, j);
      pushToken(out, word, isKeyword(word) ? TOKEN_KEYWORD : TOKEN_PLAIN);
      i = j;
      continue;
    }
    pushToken(out, ch, TOKEN_PLAIN);
    i++;
  }
  return out;
}

/** Highlight a whole document; block comments carry across lines. */
export function tokenizeDocument(lines: string[], lang: string): Token[][] {
  const out: Token[][] = [];
  const state = new ScanState();
  for (let i = 0; i < lines.length; i++) {
    const tokens = tokenizeLine(expandTabs(lines[i]), lang, state);
    if (tokens.length === 0) {
      tokens.push(new Token(' ', TOKEN_PLAIN));
    }
    out.push(tokens);
  }
  return out;
}

function flushParagraph(out: MdBlock[], buffer: string[]): void {
  if (buffer.length === 0) {
    return;
  }
  const block = new MdBlock();
  block.kind = MD_PARAGRAPH;
  block.text = buffer.join(' ');
  out.push(block);
  buffer.splice(0, buffer.length);
}

/** Headings, lists, quotes, fenced code and rules; inline styling is applied by the renderer. */
export function parseMarkdown(lines: string[]): MdBlock[] {
  const out: MdBlock[] = [];
  const paragraph: string[] = [];
  let i: number = 0;
  while (i < lines.length) {
    const raw = lines[i];
    const trimmed = raw.trim();
    if (trimmed.length === 0) {
      flushParagraph(out, paragraph);
      const blank = new MdBlock();
      blank.kind = MD_BLANK;
      out.push(blank);
      i++;
      continue;
    }
    if (trimmed.substring(0, 3) === '```') {
      flushParagraph(out, paragraph);
      const block = new MdBlock();
      block.kind = MD_CODE;
      block.lang = trimmed.substring(3).trim();
      const code: string[] = [];
      i++;
      while (i < lines.length && lines[i].trim().substring(0, 3) !== '```') {
        code.push(lines[i]);
        i++;
      }
      if (i < lines.length) {
        i++;
      }
      block.lines = code;
      out.push(block);
      continue;
    }
    if (trimmed === '---' || trimmed === '***' || trimmed === '___') {
      flushParagraph(out, paragraph);
      const rule = new MdBlock();
      rule.kind = MD_RULE;
      out.push(rule);
      i++;
      continue;
    }
    if (trimmed.charAt(0) === '#') {
      flushParagraph(out, paragraph);
      let level: number = 0;
      while (level < trimmed.length && trimmed.charAt(level) === '#' && level < 6) {
        level++;
      }
      const heading = new MdBlock();
      heading.kind = MD_HEADING;
      heading.level = level;
      heading.text = trimmed.substring(level).trim();
      out.push(heading);
      i++;
      continue;
    }
    if (trimmed.charAt(0) === '>') {
      flushParagraph(out, paragraph);
      const quote = new MdBlock();
      quote.kind = MD_QUOTE;
      quote.text = trimmed.substring(1).trim();
      out.push(quote);
      i++;
      continue;
    }
    const bullet = trimmed.substring(0, 2);
    if (bullet === '- ' || bullet === '* ' || bullet === '+ ') {
      flushParagraph(out, paragraph);
      const indent = raw.length - raw.trimStart().length;
      const item = new MdBlock();
      item.kind = MD_BULLET;
      item.level = Math.floor(indent / 2);
      item.text = trimmed.substring(2).trim();
      out.push(item);
      i++;
      continue;
    }
    const dot = trimmed.indexOf('. ');
    let ordered: boolean = dot > 0 && dot <= 4;
    if (ordered) {
      for (let k = 0; k < dot; k++) {
        if (!isDigit(trimmed.charAt(k))) {
          ordered = false;
        }
      }
    }
    if (ordered) {
      flushParagraph(out, paragraph);
      const item = new MdBlock();
      item.kind = MD_ORDERED;
      item.text = trimmed.substring(dot + 2).trim();
      item.level = Number(trimmed.substring(0, dot));
      out.push(item);
      i++;
      continue;
    }
    paragraph.push(trimmed);
    i++;
  }
  flushParagraph(out, paragraph);
  return out;
}

function pushInline(out: Token[], text: string, kind: number): void {
  if (text.length > 0) {
    out.push(new Token(text, kind));
  }
}

/** Bold, italic, inline code and `[label](url)` inside one Markdown paragraph. */
export function inlineTokens(text: string): Token[] {
  const out: Token[] = [];
  let i: number = 0;
  while (i < text.length) {
    const ch = text.charAt(i);
    if (ch === '`') {
      const end = text.indexOf('`', i + 1);
      if (end > i) {
        pushInline(out, text.substring(i + 1, end), TOKEN_INLINE_CODE);
        i = end + 1;
        continue;
      }
    }
    if (text.substring(i, i + 2) === '**') {
      const end = text.indexOf('**', i + 2);
      if (end > i + 1) {
        pushInline(out, text.substring(i + 2, end), TOKEN_BOLD);
        i = end + 2;
        continue;
      }
    }
    if (ch === '*') {
      const end = text.indexOf('*', i + 1);
      if (end > i + 1) {
        pushInline(out, text.substring(i + 1, end), TOKEN_ITALIC);
        i = end + 1;
        continue;
      }
    }
    if (ch === '[') {
      const close = text.indexOf(']', i + 1);
      if (close > i && text.substring(close, close + 2) === '](') {
        const urlEnd = text.indexOf(')', close + 2);
        if (urlEnd > close) {
          pushInline(out, text.substring(i + 1, close), TOKEN_LINK);
          const url = text.substring(close + 2, urlEnd);
          if (url.length > 0) {
            pushInline(out, ' (' + url + ')', TOKEN_PLAIN);
          }
          i = urlEnd + 1;
          continue;
        }
      }
    }
    let next: number = i + 1;
    while (next < text.length) {
      const nch = text.charAt(next);
      if (nch === '`' || nch === '*' || nch === '[') {
        break;
      }
      next++;
    }
    pushInline(out, text.substring(i, next), TOKEN_PLAIN);
    i = next;
  }
  return out;
}