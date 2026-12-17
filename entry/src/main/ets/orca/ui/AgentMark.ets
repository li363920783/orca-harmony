/**
 * Shared agent mark. Claude / Claude Agent Teams render the brand glyph from Android's
 * MobileAgentIcon (same SVG path and #D97757, no background tile); every other agent falls
 * back to Android's neutral letter chip so nothing reads as a green tile.
 */

/** Same agent ids Android's MobileAgentIcon maps to the Claude brand mark; accepts display labels too. */
export function isClaudeAgent(id: string): boolean {
  const lower = id.toLowerCase();
  return lower === 'claude' || lower === 'claude-agent-teams' || lower === 'claude code' || lower === 'claude agent teams';
}

@ComponentV2
export struct AgentMark {
  @Param agent: string = '';
  @Param markSize: number = 14;

  private letter(): string {
    return this.agent.length > 0 ? this.agent.substring(0, 1).toUpperCase() : '?';
  }

  build() {
    if (isClaudeAgent(this.agent)) {
      Image($r('app.media.agent_claude'))
        .width(this.markSize)
        .height(this.markSize)
        .objectFit(ImageFit.Contain)
    } else {
      Stack() {
        Text(this.letter())
          .fontSize(Math.max(9, Math.round(this.markSize * 0.62)))
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.on_subtle_text'))
      }
      .width(this.markSize)
      .height(this.markSize)
      .borderRadius(Math.max(4, Math.round(this.markSize * 0.34)))
      .backgroundColor($r('app.color.tab_selected'))
      .border({ width: 1, color: $r('app.color.card_border') })
    }
  }
}
