import assert from 'node:assert/strict';
import { readFileSync, readdirSync, statSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = fileURLToPath(new URL('../', import.meta.url));
const read = (p) => readFileSync(join(root, p), 'utf8');

// AppGallery UX rules: in-app icons >= 8vp mandatory (12vp recommended on phone/tablet),
// title/icon contrast > 3:1, body text contrast > 4.5:1.
const ICON_MIN_VP = 12;
const DOT_MIN_VP = 8;

function etsFiles(dir) {
  let out = [];
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) {
      out = out.concat(etsFiles(p));
    } else if (name.endsWith('.ets')) {
      out.push(p);
    }
  }
  return out;
}

function snippet(lines, start, count) {
  return lines.slice(start, start + count).join('\n');
}

// --- Icon size audit -------------------------------------------------------
const errors = [];
const ICON_GLYPHS = new Set([
  '✕', '×', '✓', '⚙', '⑂', '⋯', '↻', '‹', '›', '⌕', '🌐', '⌨', '📁', '🧰', '🪝', '⚠', '＋', '−'
]);
for (const file of etsFiles(join(root, 'entry/src/main/ets'))) {
  const rel = relative(root, file);
  const lines = readFileSync(file, 'utf8').split('\n');
  for (let i = 0; i < lines.length; i++) {
    const line = lines[i];
    if (line.includes('SymbolGlyph(')) {
      const m = snippet(lines, i, 6).match(/\.fontSize\(\s*(\d+(?:\.\d+)?)\s*\)/);
      if (m && Number(m[1]) < ICON_MIN_VP) {
        errors.push(`${rel}:${i + 1}: SymbolGlyph fontSize ${m[1]}vp < ${ICON_MIN_VP}vp`);
      }
    }
    if (line.includes('LoadingProgress(')) {
      for (const m of snippet(lines, i, 5).matchAll(/\.(?:width|height)\(\s*(\d+(?:\.\d+)?)\s*\)/g)) {
        if (Number(m[1]) < ICON_MIN_VP) {
          errors.push(`${rel}:${i + 1}: LoadingProgress ${m[1]}vp < ${ICON_MIN_VP}vp`);
        }
      }
    }
    if (line.includes('Image(')) {
      for (const m of snippet(lines, i, 10).matchAll(/\.(?:width|height)\(\s*(\d+(?:\.\d+)?)\s*\)/g)) {
        if (Number(m[1]) < ICON_MIN_VP) {
          errors.push(`${rel}:${i + 1}: Image ${m[1]}vp < ${ICON_MIN_VP}vp`);
        }
      }
    }
    if (line.includes('Text(iconOf(')) {
      const m = snippet(lines, i, 4).match(/\.fontSize\(\s*(\d+(?:\.\d+)?)\s*\)/);
      if (m && Number(m[1]) < ICON_MIN_VP) {
        errors.push(`${rel}:${i + 1}: text icon ${m[1]}vp < ${ICON_MIN_VP}vp`);
      }
    }
    for (const m of line.matchAll(/Text\('([^']+)'\)/g)) {
      if (ICON_GLYPHS.has(m[1])) {
        const fm = snippet(lines, i, 4).match(/\.fontSize\(\s*(\d+(?:\.\d+)?)\s*\)/);
        if (fm && Number(fm[1]) < ICON_MIN_VP) {
          errors.push(`${rel}:${i + 1}: text glyph ${m[1]} ${fm[1]}vp < ${ICON_MIN_VP}vp`);
        }
      }
    }
    const c = line.match(/Circle\(\{\s*width:\s*(\d+),\s*height:\s*(\d+)/);
    if (c && (Number(c[1]) < DOT_MIN_VP || Number(c[2]) < DOT_MIN_VP)) {
      errors.push(`${rel}:${i + 1}: indicator dot ${c[1]}x${c[2]}vp < ${DOT_MIN_VP}vp`);
    }
    if (line.includes('Circle()')) {
      for (const m of snippet(lines, i, 5).matchAll(/\.(?:width|height)\(\s*(\d+)\s*\)/g)) {
        if (Number(m[1]) < DOT_MIN_VP) {
          errors.push(`${rel}:${i + 1}: indicator dot ${m[1]}vp < ${DOT_MIN_VP}vp`);
        }
      }
    }
  }
}

// Shared status marks clamp tiny callers to 8vp; CountBadge and status colors use tokens.
const statusDot = read('entry/src/main/ets/orca/ui/StatusDot.ets');
assert.match(statusDot, /MIN_STATE_MARK_DIAMETER:\s*number\s*=\s*8/, 'StateMark 8vp floor');
assert.doesNotMatch(statusDot, /#[0-9A-Fa-f]{6,8}/, 'StatusDot has no hardcoded hex colors');
assert.match(statusDot, /app\.color\.danger_fill/, 'CountBadge fresh fill token');
assert.match(statusDot, /app\.color\.badge_neutral/, 'CountBadge neutral fill token');

// App icon assets: 1024 layered foreground/background and >= 512 start icon.
function pngSize(p) {
  const b = readFileSync(join(root, p));
  assert.equal(b.subarray(0, 8).toString('hex'), '89504e470d0a1a0a', `${p} is a PNG`);
  return [b.readUInt32BE(16), b.readUInt32BE(20)];
}
for (const p of [
  'AppScope/resources/base/media/foreground.png',
  'AppScope/resources/base/media/background.png',
  'entry/src/main/resources/base/media/foreground.png',
  'entry/src/main/resources/base/media/background.png'
]) {
  const [w, h] = pngSize(p);
  assert.ok(w === 1024 && h === 1024, `${p} must be 1024x1024, got ${w}x${h}`);
}
for (const p of [
  'entry/src/main/resources/base/media/startIcon.png',
  'entry/src/main/resources/base/media/icon.png'
]) {
  const [w, h] = pngSize(p);
  assert.ok(w >= 512 && h >= 512, `${p} must be >= 512x512, got ${w}x${h}`);
}

// --- Color contrast audit --------------------------------------------------
function parseHex(hex) {
  let h = hex.replace('#', '');
  let a = 1;
  if (h.length === 8) {
    a = parseInt(h.slice(0, 2), 16) / 255;
    h = h.slice(2);
  }
  return {
    r: parseInt(h.slice(0, 2), 16), g: parseInt(h.slice(2, 4), 16),
    b: parseInt(h.slice(4, 6), 16), a
  };
}
function blend(fg, bg) {
  return {
    r: fg.r * fg.a + bg.r * (1 - fg.a),
    g: fg.g * fg.a + bg.g * (1 - fg.a),
    b: fg.b * fg.a + bg.b * (1 - fg.a),
    a: 1
  };
}
function luminance(c) {
  const f = (v) => {
    const x = v / 255;
    return x <= 0.03928 ? x / 12.92 : Math.pow((x + 0.055) / 1.055, 2.4);
  };
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}
function contrast(a, b) {
  const x = luminance(a);
  const y = luminance(b);
  return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05);
}
function tokens(path) {
  const list = JSON.parse(read(path)).color;
  return Object.fromEntries(list.map((x) => [x.name, x.value]));
}
const themes = {
  light: tokens('entry/src/main/resources/base/element/color.json'),
  dark: tokens('entry/src/main/resources/dark/element/color.json')
};
const surfaces = [
  'canvas', 'raised', 'dialog', 'subtle', 'tab_selected', 'pill_neutral', 'bubble',
  'error_surface', 'diff_add', 'diff_del', 'tool_surface', 'code_surface'
];
const textTokens = [
  'ink', 'ink_soft', 'muted', 'faint', 'muted_alt', 'danger', 'notice_warning',
  'notice_success', 'session_accent_text', 'accent_blue_text', 'transitioning', 'running',
  'error_text', 'error_icon', 'pill_neutral_text', 'bubble_text'
];
for (const [theme, t] of Object.entries(themes)) {
  for (const required of ['danger_fill', 'badge_neutral', 'accent_blue_text']) {
    assert.ok(t[required], `${theme}: missing token ${required}`);
  }
  const px = Object.fromEntries(Object.entries(t).map(([k, v]) => [k, parseHex(v)]));
  const surfaceColor = (name) => {
    const s = px[name];
    return s.a < 1 ? blend(s, px.canvas) : s;
  };
  for (const name of textTokens) {
    assert.ok(px[name], `${theme}: missing text token ${name}`);
    for (const s of surfaces) {
      const ratio = contrast(px[name], surfaceColor(s));
      assert.ok(ratio >= 4.5,
        `${theme}: ${name} on ${s} contrast ${ratio.toFixed(2)} < 4.5`);
    }
  }
  for (const s of surfaces) {
    if (s === 'diff_add' || s === 'diff_del') {
      continue;
    }
    const ratio = contrast(px.session_accent, surfaceColor(s));
    assert.ok(ratio >= 4.5,
      `${theme}: session_accent on ${s} contrast ${ratio.toFixed(2)} < 4.5`);
  }
  for (const s of surfaces) {
    const ratio = contrast(px.active_dot, surfaceColor(s));
    assert.ok(ratio >= 3, `${theme}: active_dot icon on ${s} contrast ${ratio.toFixed(2)} < 3`);
  }
  assert.ok(contrast(px.on_primary_action, px.primary_action) >= 4.5,
    `${theme}: primary action contrast < 4.5`);
  assert.ok(contrast(parseHex('#FFFFFF'), px.danger_fill) >= 4.5,
    `${theme}: white on danger_fill contrast < 4.5`);
  assert.ok(contrast(parseHex('#FFFFFF'), px.badge_neutral) >= 4.5,
    `${theme}: white on badge_neutral contrast < 4.5`);
  assert.ok(contrast(px.error_text, px.error_surface) >= 4.5,
    `${theme}: error_text on error_surface contrast < 4.5`);
  // WorkspacesTab green count pill tint (#1A18866A) over subtle.
  const tint = blend(parseHex('#1A18866A'), px.subtle);
  const tintRatio = contrast(px.session_accent_text, tint);
  assert.ok(tintRatio >= 4.5, `${theme}: session accent pill contrast ${tintRatio.toFixed(2)} < 4.5`);
}
// White text on accent_blue FAB icon and swipe tints.
for (const theme of ['light', 'dark']) {
  const t = themes[theme];
  const fabRatio = contrast(parseHex('#FFFFFF'), parseHex(t.accent_blue));
  assert.ok(fabRatio >= 3, `${theme}: FAB icon contrast ${fabRatio.toFixed(2)} < 3`);
}
for (const tint of ['#9A5B00', '#1D4ED8']) {
  assert.ok(contrast(parseHex('#FFFFFF'), parseHex(tint)) >= 4.5,
    `swipe tint ${tint} with white text contrast < 4.5`);
}
const workspacesTab = read('entry/src/main/ets/pages/home/WorkspacesTab.ets');
assert.ok(workspacesTab.includes("'#9A5B00'") && workspacesTab.includes("'#1D4ED8'"),
  'WorkspacesTab swipe buttons use accessible tints');
assert.ok(!workspacesTab.includes("'#F59E0B'") && !workspacesTab.includes("'#3B82F6'"),
  'WorkspacesTab has no old low-contrast swipe tints');

// Header dot and status marks use theme tokens, not literals.
const chatPage = read('entry/src/main/ets/pages/ChatPage.ets');
assert.ok(!chatPage.includes('#AAA8A2'), 'ChatPage header dot has no hardcoded idle hex');
assert.match(chatPage, /private headerDot\(\):\s*ResourceColor/, 'ChatPage headerDot returns ResourceColor');

if (errors.length > 0) {
  console.error('verify-market-ux: FAIL');
  for (const e of errors) {
    console.error('  ' + e);
  }
  process.exit(1);
}
console.log('verify-market-ux: ok (icons >= ' + ICON_MIN_VP + 'vp, dots >= ' + DOT_MIN_VP +
  'vp, contrast text >= 4.5:1 / icons >= 3:1)');