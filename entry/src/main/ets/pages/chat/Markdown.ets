/**
 * Lightweight Markdown for agent prose: headings, lists, fenced code, block
 * quotes, rules, plus inline bold and code spans. Parsed once per text value;
 * the cache avoids re-parsing when a row rebuilds for an unrelated reason.
 */
import { BODY_LINE, BODY_SIZE, CODE_LINE, CODE_SIZE } from './ChatTheme';

const KIND_P: string = 'p';
const KIND_H: string = 'h';
const KIND_CODE: string = 'code';
const KIND_LI: string = 'li';
const KIND_QUOTE: string = 'quote';
const KIND_RULE: string = 'rule';

export class InlineSeg {
  text: string = '';
  bold: boolean = false;
  code: boolean = false;
}

export class MdBlock {
  kind: string = KIND_P;
  text: string = '';
  level: number = 1;
  lang: string = '';
  marker: string = '';
  indent: number = 0;
}

/** ①–⑳ used by Chinese agents as section markers: a short line starting with one is a heading. */
function sectionMarker(line: string): boolean {
  const trimmed = line.trim();
  if (trimmed.length === 0 || trimmed.length > 48) {
    return false;
  }
  const code = trimmed.charCodeAt(0);
  return code >= 0x2460 && code <= 0x2473;
}

function headingLevel(line: string): number {
  const trimmed = line.trim();
  if (trimmed.length === 0 || trimmed.charAt(0) !== '#') {
    return 0;
  }
  let level = 0;
  while (level < trimmed.length && trimmed.charAt(level) === '#') {
    level++;
  }
  if (level > 6 || level >= trimmed.length || trimmed.charAt(level) !== ' ') {
    return 0;
  }
  return level;
}

function isFence(line: string): boolean {
  return line.trim().indexOf('```') === 0;
}

function fenceLang(line: string): string {
  return line.trim().substring(3).trim();
}

function isRule(line: string): boolean {
  const trimmed = line.trim();
  if (trimmed.length < 3) {
    return false;
  }
  const first = trimmed.charAt(0);
  if (first !== '-' && first !== '*' && first !== '_') {
    return false;
  }
  for (let i = 1; i < trimmed.length; i++) {
    if (trimmed.charAt(i) !== first) {
      return false;
    }
  }
  return true;
}

function isQuote(line: string): boolean {
  return line.trim().indexOf('>') === 0;
}

class ListMark {
  hit: boolean = false;
  marker: string = '';
  indent: number = 0;
  text: string = '';
}

/** `- item`, `* item`, `+ item`, `1. item`, with leading spaces as nesting depth. */
function listMark(line: string): ListMark {
  const out = new ListMark();
  const trimmed = line.trim();
  if (trimmed.length === 0) {
    return out;
  }
  let spaces = 0;
  while (spaces < line.length && line.charAt(spaces) === ' ') {
    spaces++;
  }
  if (trimmed.length >= 2 && (trimmed.charAt(0) === '-' || trimmed.charAt(0) === '*'
    || trimmed.charAt(0) === '+') && trimmed.charAt(1) === ' ') {
    out.hit = true;
    out.marker = '•';
    out.indent = Math.min(4, Math.floor(spaces / 2));
    out.text = trimmed.substring(2).trim();
    return out;
  }
  let dot = 0;
  while (dot < trimmed.length && trimmed.charAt(dot) >= '0' && trimmed.charAt(dot) <= '9') {
    dot++;
  }
  if (dot > 0 && dot + 1 < trimmed.length && trimmed.charAt(dot) === '.'
    && trimmed.charAt(dot + 1) === ' ') {
    out.hit = true;
    out.marker = trimmed.substring(0, dot) + '.';
    out.indent = Math.min(4, Math.floor(spaces / 2));
    out.text = trimmed.substring(dot + 2).trim();
  }
  return out;
}

export function parseMarkdown(source: string): MdBlock[] {
  const lines = source.split('\r\n').join('\n').split('\r').join('\n').split('\n');
  const blocks: MdBlock[] = [];
  const para: string[] = [];

  const flushPara = (): void => {
    if (para.length === 0) {
      return;
    }
    const block = new MdBlock();
    block.kind = KIND_P;
    block.text = para.join('\n');
    blocks.push(block);
    para.length = 0;
  };

  let i = 0;
  while (i < lines.length) {
    const line = lines[i];
    if (line.trim().length === 0) {
      flushPara();
      i++;
      continue;
    }
    if (isFence(line)) {
      flushPara();
      const block = new MdBlock();
      block.kind = KIND_CODE;
      block.lang = fenceLang(line);
      const body: string[] = [];
      i++;
      while (i < lines.length && !isFence(lines[i])) {
        body.push(lines[i]);
        i++;
      }
      if (i < lines.length) {
        i++;
      }
      block.text = body.join('\n');
      blocks.push(block);
      continue;
    }
    const level = headingLevel(line);
    if (level > 0) {
      flushPara();
      const block = new MdBlock();
      block.kind = KIND_H;
      block.level = level;
      block.text = line.trim().substring(level).trim();
      blocks.push(block);
      i++;
      continue;
    }
    // A bare circled-number heading (①…⑳) is its own section, not body text; keep the marker.
    if (sectionMarker(line)) {
      flushPara();
      const block = new MdBlock();
      block.kind = KIND_H;
      block.level = 3;
      block.text = line.trim();
      blocks.push(block);
      i++;
      continue;
    }
    if (isRule(line)) {
      flushPara();
      const block = new MdBlock();
      block.kind = KIND_RULE;
      blocks.push(block);
      i++;
      continue;
    }
    if (isQuote(line)) {
      flushPara();
      const quoted: string[] = [];
      while (i < lines.length && isQuote(lines[i])) {
        quoted.push(lines[i].trim().substring(1).trim());
        i++;
      }
      const block = new MdBlock();
      block.kind = KIND_QUOTE;
      block.text = quoted.join('\n');
      blocks.push(block);
      continue;
    }
    const item = listMark(line);
    if (item.hit) {
      flushPara();
      const block = new MdBlock();
      block.kind = KIND_LI;
      block.marker = item.marker;
      block.indent = item.indent;
      block.text = item.text;
      blocks.push(block);
      i++;
      continue;
    }
    para.push(line);
    i++;
  }
  flushPara();
  return blocks;
}

/** Splits one line into bold/code/plain runs; malformed markers stay literal. */
export function parseInline(value: string): InlineSeg[] {
  const out: InlineSeg[] = [];
  let plain: string = '';
  const flushPlain = (): void => {
    if (plain.length === 0) {
      return;
    }
    const seg = new InlineSeg();
    seg.text = plain;
    out.push(seg);
    plain = '';
  };
  let i = 0;
  while (i < value.length) {
    const ch = value.charAt(i);
    if (ch === '`') {
      const close = value.indexOf('`', i + 1);
      if (close > i + 1) {
        flushPlain();
        const seg = new InlineSeg();
        seg.text = value.substring(i + 1, close);
        seg.code = true;
        out.push(seg);
        i = close + 1;
        continue;
      }
    } else if (ch === '*') {
      const close = value.indexOf('**', i + 1);
      if (value.charAt(i + 1) === '*' && close > i + 2) {
        flushPlain();
        const seg = new InlineSeg();
        seg.text = value.substring(i + 2, close);
        seg.bold = true;
        out.push(seg);
        i = close + 2;
        continue;
      }
    } else if (ch === '[') {
      const bracket = value.indexOf(']', i + 1);
      if (bracket > i + 1 && value.charAt(bracket + 1) === '(') {
        const paren = value.indexOf(')', bracket + 2);
        if (paren > bracket + 1) {
          plain += value.substring(i + 1, bracket);
          i = paren + 1;
          continue;
        }
      }
    }
    plain += ch;
    i++;
  }
  flushPlain();
  return out;
}

export function parseInlineKey(seg: InlineSeg, index: number): string {
  return index + '|' + seg.text.length + '|' + (seg.bold ? 'b' : '') + (seg.code ? 'c' : '');
}

function headingSize(level: number, base: number): number {
  if (level <= 1) {
    return base + 8;
  }
  if (level === 2) {
    return base + 5;
  }
  if (level === 3) {
    return base + 2.5;
  }
  return base + 1;
}

@ComponentV2
export struct MarkdownView {
  @Param text: string = '';
  @Param baseSize: number = BODY_SIZE;
  @Param lineHeightVp: number = BODY_LINE;
  @Param ink: ResourceColor = $r('app.color.ink');

  private lastText: string = '';
  private cached: MdBlock[] = [];

  private blocks(): MdBlock[] {
    if (this.lastText === this.text) {
      return this.cached;
    }
    this.lastText = this.text;
    this.cached = parseMarkdown(this.text);
    return this.cached;
  }

  @Builder
  inline(value: string, size: number, line: number, color: ResourceColor) {
    Text() {
      ForEach(parseInline(value), (seg: InlineSeg): void => {
        if (seg.code) {
          Span(seg.text)
            .fontSize(size - 1)
            .fontFamily('monospace')
            .fontColor($r('app.color.session_accent_text'))
            .textBackgroundStyle({ color: $r('app.color.subtle'), radius: 4 })
        } else if (seg.bold) {
          Span(seg.text)
            .fontSize(size)
            .fontWeight(FontWeight.Bold)
            .fontColor(color)
        } else {
          Span(seg.text)
            .fontSize(size)
            .fontColor(color)
        }
      }, (seg: InlineSeg, index: number): string => parseInlineKey(seg, index))
    }
    .fontSize(size)
    .lineHeight(line)
    .fontColor(color)
    .width('100%')
    .textAlign(TextAlign.Start)
    .copyOption(CopyOptions.LocalDevice)
  }

  @Builder
  codeBlock(block: MdBlock) {
    Column({ space: 6 }) {
      if (block.lang.length > 0) {
        Text(block.lang)
          .fontSize(10)
          .fontFamily('monospace')
          .fontColor($r('app.color.faint'))
          .width('100%')
      }
      Scroll() {
        Text(block.text)
          .fontSize(CODE_SIZE)
          .lineHeight(CODE_LINE)
          .fontFamily('monospace')
          .fontColor($r('app.color.ink'))
          .copyOption(CopyOptions.LocalDevice)
      }
      .scrollable(ScrollDirection.Horizontal)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
    }
    .width('100%')
    .padding({ left: 12, right: 12, top: 10, bottom: 10 })
    .borderRadius(14)
    .backgroundColor($r('app.color.code_surface'))
    .border({ width: 1, color: $r('app.color.code_border') })
  }

  @Builder
  heading(block: MdBlock) {
    Column({ space: 3 }) {
      if (block.level <= 3) {
        Row() {
          Row()
            .width(3)
            .height(13)
            .borderRadius(2)
            .backgroundColor($r('app.color.session_accent'))
          Text(block.text)
            .fontSize(headingSize(block.level, this.baseSize))
            .fontWeight(FontWeight.Bold)
            .lineHeight(headingSize(block.level, this.baseSize) + 6)
            .fontColor(this.ink)
            .layoutWeight(1)
            .copyOption(CopyOptions.LocalDevice)
            .margin({ left: 8 })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
        .margin({ top: block.level <= 2 ? 10 : 6, bottom: 2 })
      } else {
        Text(block.text)
          .fontSize(headingSize(block.level, this.baseSize))
          .fontWeight(FontWeight.Bold)
          .lineHeight(headingSize(block.level, this.baseSize) + 8)
          .fontColor(this.ink)
          .width('100%')
          .copyOption(CopyOptions.LocalDevice)
          .margin({ top: 4 })
      }
    }
    .width('100%')
  }

  @Builder
  listItem(block: MdBlock) {
    Row({ space: 8 }) {
      Circle({ width: 5, height: 5 })
        .fill($r('app.color.session_accent'))
        .margin({ top: 8 })
      Column() {
        this.inline(block.text, this.baseSize, this.lineHeightVp, this.ink)
      }
      .layoutWeight(1)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
    .padding({ left: block.indent * 16 })
  }

  @Builder
  quote(block: MdBlock) {
    Column() {
      this.inline(block.text, this.baseSize, this.lineHeightVp, $r('app.color.muted'))
    }
    .width('100%')
    .padding({ left: 12 })
    .border({ width: { left: 3 }, color: $r('app.color.faint') })
    .opacity(0.9)
  }

  build() {
    Column({ space: 7 }) {
      ForEach(this.blocks(), (block: MdBlock): void => {
        if (block.kind === KIND_CODE) {
          this.codeBlock(block)
        } else if (block.kind === KIND_H) {
          this.heading(block)
        } else if (block.kind === KIND_LI) {
          this.listItem(block)
        } else if (block.kind === KIND_QUOTE) {
          this.quote(block)
        } else if (block.kind === KIND_RULE) {
          Divider()
            .color($r('app.color.divider'))
            .width('100%')
            .margin({ top: 4, bottom: 4 })
        } else {
          this.inline(block.text, this.baseSize, this.lineHeightVp, this.ink)
        }
      }, (block: MdBlock, index: number): string =>
        index + '|' + block.kind + '|' + block.level + '|' + block.text.length)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }
}