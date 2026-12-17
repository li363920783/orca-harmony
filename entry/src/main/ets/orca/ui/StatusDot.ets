/** Native status marks shared by feed, bot, session and workspace rows. */

export const C_WORKING: string = '#10B981';
export const C_BLOCKED: string = '#F59E0B';
export const C_WAITING: string = '#3B82F6';
export const C_DONE: string = '#16A34A';
export const C_IDLE: string = '#AAA8A2';

/** Dot colour for one host state; `active`/empty reads idle. */
export function stateColor(state: string): string {
  if (state === 'working' || state === 'active') {
    return C_WORKING;
  }
  if (state === 'blocked' || state === 'permission') {
    return C_BLOCKED;
  }
  if (state === 'waiting') {
    return C_WAITING;
  }
  if (state === 'done') {
    return C_DONE;
  }
  return C_IDLE;
}

/** Working states spin; blocked/done/idle stay a dot. */
export function stateSpins(state: string): boolean {
  return state === 'working' || state === 'waiting' || state === 'active';
}

/**
 * One agent/session status mark: a native spinner while working, an amber dot when
 * the row needs you, a green dot when done, a hollow dot when idle.
 */
@ComponentV2
export struct StateMark {
  @Param state: string = '';
  @Param diameter: number = 10;

  build() {
    if (stateSpins(this.state)) {
      LoadingProgress()
        .width(this.diameter + 6)
        .height(this.diameter + 6)
        .color(C_WORKING)
    } else if (this.state === 'blocked' || this.state === 'permission') {
      Circle({ width: this.diameter, height: this.diameter })
        .fill(C_BLOCKED)
        .shadow({ radius: 5, color: '#66F59E0B' })
    } else if (this.state === 'done') {
      Circle({ width: this.diameter, height: this.diameter })
        .fill(C_DONE)
    } else {
      Circle({ width: this.diameter, height: this.diameter })
        .fill(Color.Transparent)
        .stroke($r('app.color.faint'))
        .strokeWidth(1.5)
    }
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
        .backgroundColor(this.fresh ? '#EF4444' : '#C4C2BC')
        .borderRadius(10)
    }
  }
}