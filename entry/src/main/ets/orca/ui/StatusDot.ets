/** Native status marks shared by feed, bot, session and workspace rows. */

/** Huawei UX minimum visible icon size is 8vp; status marks never shrink below it. */
const MIN_STATE_MARK_DIAMETER: number = 8;

/** Dot colour for one host state; `active`/empty reads idle. Theme tokens follow light/dark. */
export function stateColor(state: string): ResourceColor {
  if (state === 'working' || state === 'active') {
    return $r('app.color.running');
  }
  if (state === 'blocked' || state === 'permission') {
    return $r('app.color.notice_warning');
  }
  if (state === 'waiting') {
    return $r('app.color.transitioning');
  }
  if (state === 'done') {
    return $r('app.color.notice_success');
  }
  return $r('app.color.faint');
}

/** Working states spin; blocked/waiting/done/idle stay a fixed mark. */
export function stateSpins(state: string): boolean {
  return state === 'working' || state === 'active';
}

/** States that draw a state badge over an agent brand mark. */
export function stateHasBadge(state: string): boolean {
  return stateSpins(state) || state === 'waiting' || state === 'blocked'
    || state === 'permission' || state === 'done';
}

/**
 * One agent/session status mark: native spinner while working, a blue pause glyph while
 * waiting, an amber alert glyph when the row needs you, a green check when done, and a
 * hollow ring when idle. Vector glyphs keep the same weight across devices.
 */
@ComponentV2
export struct StateMark {
  @Param state: string = '';
  @Param diameter: number = 10;

  /** Clamp tiny badge callers up to the 8vp icon floor. */
  private markDiameter(): number {
    return Math.max(this.diameter, MIN_STATE_MARK_DIAMETER);
  }

  build() {
    Stack() {
      if (stateSpins(this.state)) {
        LoadingProgress()
          .width(this.markDiameter() + 6)
          .height(this.markDiameter() + 6)
          .color(stateColor(this.state))
      } else if (this.state === 'waiting') {
        SymbolGlyph($r('sys.symbol.pause_circle_fill'))
          .fontSize(this.markDiameter() + 5)
          .fontColor([stateColor(this.state)])
      } else if (this.state === 'blocked' || this.state === 'permission') {
        SymbolGlyph($r('sys.symbol.exclamationmark_circle_fill'))
          .fontSize(this.markDiameter() + 5)
          .fontColor([stateColor(this.state)])
      } else if (this.state === 'done') {
        SymbolGlyph($r('sys.symbol.checkmark_circle_fill'))
          .fontSize(this.markDiameter() + 5)
          .fontColor([stateColor(this.state)])
      } else {
        Circle({ width: this.markDiameter(), height: this.markDiameter() })
          .fill(Color.Transparent)
          .stroke($r('app.color.faint'))
          .strokeWidth(1.5)
      }
    }
    .width(this.markDiameter() + 6)
    .height(this.markDiameter() + 6)
    .alignContent(Alignment.Center)
  }
}

/** Vector glyph + tint for a bot item status; replaces the system colour emoji. */
export function itemStatusTint(status: string): ResourceColor {
  if (status === 'needs_you') {
    return $r('app.color.notice_warning');
  }
  if (status === 'working') {
    return $r('app.color.running');
  }
  if (status === 'waiting') {
    return $r('app.color.transitioning');
  }
  if (status === 'done') {
    return $r('app.color.notice_success');
  }
  if (status === 'canceled') {
    return $r('app.color.faint');
  }
  return $r('app.color.muted');
}

export function itemStatusSymbol(status: string): Resource {
  if (status === 'needs_you') {
    return $r('sys.symbol.exclamationmark_circle_fill');
  }
  if (status === 'working') {
    return $r('sys.symbol.play_circle_fill');
  }
  if (status === 'waiting') {
    return $r('sys.symbol.pause_circle_fill');
  }
  if (status === 'done') {
    return $r('sys.symbol.checkmark_circle_fill');
  }
  if (status === 'canceled') {
    return $r('sys.symbol.xmark_circle_fill');
  }
  return $r('sys.symbol.doc_plaintext');
}

/** Vector glyph, or an animated spinner while working, for a bot item status. */
@ComponentV2
export struct ItemStatusGlyph {
  @Param status: string = '';
  @Param glyphSize: number = 16;
  @Param muted: boolean = false;

  build() {
    if (this.status === 'working') {
      LoadingProgress()
        .width(this.glyphSize + 2)
        .height(this.glyphSize + 2)
        .color(this.muted ? $r('app.color.muted') : itemStatusTint('working'))
    } else {
      SymbolGlyph(itemStatusSymbol(this.status))
        .fontSize(this.glyphSize)
        .fontColor([this.muted ? $r('app.color.muted') : itemStatusTint(this.status)])
    }
  }
}

/** Todo / inbox status tile: tinted vector glyph or animated working ring on the same rounded tile. */
@ComponentV2
export struct ItemStatusMark {
  @Param status: string = '';
  @Param tileSize: number = 30;
  @Param glyphSize: number = 16;

  build() {
    Stack() {
      ItemStatusGlyph({ status: this.status, glyphSize: this.glyphSize })
    }
    .width(this.tileSize)
    .height(this.tileSize)
    .borderRadius(10)
    .backgroundColor($r('app.color.subtle'))
    .border({ width: 1, color: $r('app.color.card_border') })
    .alignContent(Alignment.Center)
  }
}

/**
 * Small count that says how many asks wait for you. Red while some of them are unopened; once
 * the inbox has been read the same count turns quiet, the way the desktop dot does — the asks
 * are still open, they just are not news.
 */
@ComponentV2
export struct CountBadge {
  @Param count: number = 0;
  /** False = already read: the number stays, the red goes. Defaults to new for older callers. */
  @Param fresh: boolean = true;

  build() {
    if (this.count > 0) {
      Text(this.count > 99 ? '99+' : '' + this.count)
        .fontSize(11)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .textAlign(TextAlign.Center)
        .constraintSize({ minWidth: 20 })
        .height(20)
        .padding({ left: 5, right: 5 })
        .backgroundColor(this.fresh ? $r('app.color.danger_fill') : $r('app.color.badge_neutral'))
        .borderRadius(10)
    }
  }
}