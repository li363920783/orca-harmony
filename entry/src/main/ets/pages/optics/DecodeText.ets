/**
 * 等宽字符解码矩阵：目标文字逐字定格，未定格的槽位显示浅灰乱码并偶尔闪一下天蓝。
 * 等宽字体 + 字槽数量恒定 = 全程零横向抖动，替换掉「正在连接…」这种干等的静态文案。
 */
const SCRAMBLE: string = 'ABCDEFGHJKLMNPQRSTUVWXYZ0123456789#%&*<>/';
const TICK_MS: number = 48;
const STAGGER_MS: number = 42;
const FLASH_TICKS: number = 2;

@ComponentV2
export struct DecodeText {
  @Param text: string = '';
  /** false 时直接显示最终文字，不跑循环。 */
  @Param active: boolean = false;
  @Param textSize: number = 12;
  /** 标题位要 Bold，正文位保持默认；字重是唯一需要跟着场景走的排版属性。 */
  @Param weight: FontWeight = FontWeight.Normal;
  @Param settledColor: ResourceColor = $r('app.color.ink_soft');
  @Param flashColor: ResourceColor = $r('app.color.transitioning');

  @Local glyphs: string[] = [];
  @Local hot: boolean[] = [];
  private startedAt: number = 0;
  private timer: number = -1;

  aboutToAppear(): void {
    this.restart();
  }

  aboutToDisappear(): void {
    this.stop();
  }

  @Monitor('text', 'active')
  onInputChanged(): void {
    this.restart();
  }

  private stop(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  /** 目标文字本身：空格保留，其余原样。 */
  private settled(): void {
    const next: string[] = [];
    const flags: boolean[] = [];
    for (let i = 0; i < this.text.length; i++) {
      next.push(this.text.charAt(i));
      flags.push(false);
    }
    this.glyphs = next;
    this.hot = flags;
  }

  private restart(): void {
    this.stop();
    this.settled();
    if (!this.active || this.text.length === 0) {
      return;
    }
    this.startedAt = Date.now();
    this.timer = setInterval((): void => { this.tick(); }, TICK_MS);
  }

  private tick(): void {
    const elapsed = Date.now() - this.startedAt;
    const next: string[] = [];
    const flags: boolean[] = [];
    let pending = false;
    for (let i = 0; i < this.text.length; i++) {
      const target = this.text.charAt(i);
      const due = i * STAGGER_MS;
      if (target === ' ' || elapsed >= due) {
        next.push(target);
        flags.push(false);
        continue;
      }
      pending = true;
      const slot = Math.floor(elapsed / TICK_MS) + i * 7;
      next.push(SCRAMBLE.charAt(slot % SCRAMBLE.length));
      flags.push(slot % 5 < FLASH_TICKS);
    }
    this.glyphs = next;
    this.hot = flags;
    if (!pending) {
      this.stop();
    }
  }

  build() {
    Text() {
      ForEach(this.glyphs, (glyph: string, index: number): void => {
        Span(glyph)
          .fontFamily('monospace')
          .fontWeight(this.weight)
          .fontSize(this.textSize)
          .fontColor(this.hot[index] ? this.flashColor : this.settledColor)
      }, (glyph: string, index: number): string => index + '|' + glyph + '|' + (this.hot[index] ? 1 : 0))
    }
    .fontFamily('monospace')
    .fontWeight(this.weight)
    .fontSize(this.textSize)
    .fontColor(this.settledColor)
  }
}
