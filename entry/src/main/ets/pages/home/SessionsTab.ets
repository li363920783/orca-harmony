/** Sessions tab: sub-agent rows grouped by status by default, with a native filter sheet. */
import {
  AgentSession, isRecentSession, relativeTime, SessionRef, sessionFacts, WorkspaceRow, collectSessions
} from '../../orca/app/WorkspaceModels';
import { SESSION_PAGE_SIZE, hiddenOlderCount, visibleFlags } from '../../orca/app/sessionWindow';
import { agentRowPreview } from '../../orca/app/androidLayout';
import { AgentStatusMark } from '../../orca/ui/AgentMark';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';

const GROUP_STATE: number = 0;
const GROUP_WORKSPACE: number = 1;
const GROUP_PROJECT: number = 2;
const GROUP_AGENT: number = 3;

/** One line of the list: a section header, a session, or the collapsed idle row. */
class SessionEntry {
  kind: string = 'row';
  title: string = '';
  count: number = 0;
  ref: SessionRef = new SessionRef();
}

function agentTitle(agent: AgentSession): string {
  if (agent.conversationName.length > 0) {
    return agent.conversationName;
  }
  if (agent.title.length > 0) {
    return agent.title;
  }
  if (agent.agentType.length > 0) {
    return agent.agentType;
  }
  return '会话';
}

function isNeeds(state: string): boolean {
  return state === 'blocked' || state === 'permission';
}

function isRunning(state: string): boolean {
  return state === 'working' || state === 'waiting';
}

function isDone(state: string): boolean {
  return state === 'done';
}

function isIdle(state: string): boolean {
  return !isNeeds(state) && !isRunning(state) && !isDone(state);
}

@ComponentV2
export struct SessionsTab {
  @Param rows: WorkspaceRow[] = [];
  @Param refreshing: boolean = false;
  @Param syncLabel: string = '';
  @Param syncStale: boolean = false;
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onOpenSession: (ref: SessionRef) => void = (ref: SessionRef): void => {};
  @Event onScrollY: (offset: number) => void = (offset: number): void => {};
  /** Status-bar height in vp, handed down from the window insets. */
  @Param topInset: number = 0;

  @Local showFilter: boolean = false;
  @Local groupBy: number = GROUP_STATE;
  @Local onlyNeeds: boolean = false;
  @Local hideIdle: boolean = false;
  @Local idleOpen: boolean = false;
  /** How many older-than-24h sessions 「加载更多」 has revealed so far. */
  @Local olderLimit: number = 0;
  @Local pressedKey: string = '';
  /** Flips once after first layout so the card lifts into place instead of snapping. */
  @Local appear: boolean = false;

  aboutToAppear(): void {
    setTimeout((): void => { this.appear = true; }, 80);
  }

  private filtered(): SessionRef[] {
    const all = collectSessions(this.rows);
    const out: SessionRef[] = [];
    for (let i = 0; i < all.length; i++) {
      const state = all[i].agent.state;
      if (this.onlyNeeds && !isNeeds(state)) {
        continue;
      }
      if (this.hideIdle && isIdle(state)) {
        continue;
      }
      out.push(all[i]);
    }
    return out;
  }

  /** Needs-you and running sessions show no matter how old; everything else waits for 24h or 加载更多. */
  private pinned(ref: SessionRef): boolean {
    const state = ref.agent.state;
    return isNeeds(state) || isRunning(state);
  }

  private windowFlags(list: SessionRef[], now: number): boolean[] {
    const pinnedFlags: boolean[] = [];
    const recentFlags: boolean[] = [];
    for (let i = 0; i < list.length; i++) {
      pinnedFlags.push(this.pinned(list[i]));
      recentFlags.push(isRecentSession(list[i], now));
    }
    return visibleFlags(pinnedFlags, recentFlags, this.olderLimit);
  }

  /** Filtered sessions limited to pinned + last-24h + the older ones already revealed. */
  private visibleFiltered(): SessionRef[] {
    const list = this.filtered();
    const flags = this.windowFlags(list, Date.now());
    const out: SessionRef[] = [];
    for (let i = 0; i < list.length; i++) {
      if (flags[i]) {
        out.push(list[i]);
      }
    }
    return out;
  }

  private olderRemaining(): number {
    const list = this.filtered();
    const now = Date.now();
    const pinnedFlags: boolean[] = [];
    const recentFlags: boolean[] = [];
    for (let i = 0; i < list.length; i++) {
      pinnedFlags.push(this.pinned(list[i]));
      recentFlags.push(isRecentSession(list[i], now));
    }
    return hiddenOlderCount(pinnedFlags, recentFlags, this.olderLimit);
  }

  private appendMore(out: SessionEntry[]): void {
    const remaining = this.olderRemaining();
    if (remaining <= 0) {
      return;
    }
    const more = new SessionEntry();
    more.kind = 'more';
    more.title = '加载更多（剩余 ' + remaining + ' 个）';
    more.count = remaining;
    out.push(more);
  }

  private groupTitle(groupBy: number, ref: SessionRef): string {
    if (groupBy === GROUP_WORKSPACE) {
      return ref.workspaceName.length > 0 ? ref.workspaceName : '未命名工作区';
    }
    if (groupBy === GROUP_PROJECT) {
      return ref.repo.length > 0 ? ref.repo : '无项目';
    }
    if (groupBy === GROUP_AGENT) {
      return ref.agent.agentType.length > 0 ? ref.agent.agentType : '未知 agent';
    }
    return '';
  }

  private entries(): SessionEntry[] {
    const list = this.visibleFiltered();
    const out: SessionEntry[] = [];
    if (this.groupBy !== GROUP_STATE) {
      const order: string[] = [];
      for (let i = 0; i < list.length; i++) {
        const title = this.groupTitle(this.groupBy, list[i]);
        if (order.indexOf(title) < 0) {
          order.push(title);
        }
      }
      for (let g = 0; g < order.length; g++) {
        let count = 0;
        for (let i = 0; i < list.length; i++) {
          if (this.groupTitle(this.groupBy, list[i]) === order[g]) {
            count++;
          }
        }
        const header = new SessionEntry();
        header.kind = 'header';
        header.title = order[g];
        header.count = count;
        out.push(header);
        for (let i = 0; i < list.length; i++) {
          if (this.groupTitle(this.groupBy, list[i]) === order[g]) {
            const row = new SessionEntry();
            row.kind = 'row';
            row.ref = list[i];
            out.push(row);
          }
        }
      }
      this.appendMore(out);
      return out;
    }
    const sections: string[] = ['需要你', '进行中', '已完成'];
    for (let s = 0; s < sections.length; s++) {
      const matched: SessionRef[] = [];
      for (let i = 0; i < list.length; i++) {
        const state = list[i].agent.state;
        const hit = s === 0 ? isNeeds(state) : s === 1 ? isRunning(state) : isDone(state);
        if (hit) {
          matched.push(list[i]);
        }
      }
      if (matched.length === 0) {
        continue;
      }
      const header = new SessionEntry();
      header.kind = 'header';
      header.title = sections[s];
      header.count = matched.length;
      out.push(header);
      for (let i = 0; i < matched.length; i++) {
        const row = new SessionEntry();
        row.kind = 'row';
        row.ref = matched[i];
        out.push(row);
      }
    }
    let idle = 0;
    for (let i = 0; i < list.length; i++) {
      if (isIdle(list[i].agent.state)) {
        idle++;
      }
    }
    if (idle > 0) {
      const collapsed = new SessionEntry();
      collapsed.kind = 'idle';
      collapsed.title = idle + ' 个空闲';
      collapsed.count = idle;
      out.push(collapsed);
      if (this.idleOpen) {
        for (let i = 0; i < list.length; i++) {
          if (isIdle(list[i].agent.state)) {
            const row = new SessionEntry();
            row.kind = 'row';
            row.ref = list[i];
            out.push(row);
          }
        }
      }
    }
    this.appendMore(out);
    return out;
  }

  @Builder
  sectionHeader(entry: SessionEntry) {
    Row({ space: 6 }) {
      Text(entry.title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
      Text('' + entry.count)
        .fontSize(13)
        .fontColor($r('app.color.muted'))
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 6 })
  }

  @Builder
  idleRow(entry: SessionEntry) {
    Row({ space: 8 }) {
      Text(entry.title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(12)
        .fontColor([$r('app.color.faint')])
        .rotate({ angle: this.idleOpen ? 90 : 0 })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 12, bottom: 12 })
    .onClick((): void => {
      this.idleOpen = !this.idleOpen;
    })
  }

  @Builder
  moreRow(entry: SessionEntry) {
    Row() {
      Text(entry.title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.accent_blue_text'))
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 18, right: 18, top: 14, bottom: 14 })
    .onClick((): void => {
      this.olderLimit += SESSION_PAGE_SIZE;
    })
  }

  @Builder
  sessionRow(ref: SessionRef) {
    Row({ space: 12 }) {
      Stack() {
        AgentStatusMark({
          agent: ref.agent.agentType.length > 0 ? ref.agent.agentType : ref.agent.agent,
          state: ref.agent.state,
          markSize: 20
        })
      }
      .width(26)
      .height(26)
      .alignContent(Alignment.Top)

      Column({ space: 2 }) {
        Row({ space: 8 }) {
          Text(agentTitle(ref.agent))
            .fontSize(15)
            .fontWeight(isNeeds(ref.agent.state) ? FontWeight.Medium : FontWeight.Normal)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          Text(relativeTime(ref.agent.updatedAt))
            .fontSize(12)
            .fontColor($r('app.color.faint'))
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)

        Text((isNeeds(ref.agent.state) ? '需要你 · ' : '')
          + agentRowPreview(ref.agent.toolName, ref.agent.toolInput, ref.agent.lastAssistantMessage,
            ref.agent.prompt))
          .fontSize(13)
          .lineHeight(18)
          .fontColor(isNeeds(ref.agent.state) ? $r('app.color.notice_warning') : $r('app.color.muted'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')

        Row({ space: 6 }) {
          Text(sessionFacts(ref, agentTitle(ref.agent)))
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .layoutWeight(1)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .width('100%')
        .alignItems(VerticalAlign.Center)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 68 })
    .padding({ left: 16, right: 16, top: 8, bottom: 8 })
    .opacity(this.pressedKey === ref.agent.paneKey ? 0.7 : 1)
    .onClick((): void => { this.onOpenSession(ref); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedKey = ref.agent.paneKey;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedKey = '';
      }
    })
  }

  @Builder
  filterSheet() {
    Column({ space: 14 }) {
      Text('筛选与分组')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text('分组方式')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      Column() {
        ForEach([GROUP_STATE, GROUP_WORKSPACE, GROUP_PROJECT, GROUP_AGENT], (mode: number): void => {
          Row() {
            Text(mode === GROUP_STATE ? '状态' : mode === GROUP_WORKSPACE ? '工作区'
              : mode === GROUP_PROJECT ? '项目' : 'agent')
              .fontSize(14)
              .fontColor($r('app.color.ink'))
              .layoutWeight(1)
            if (this.groupBy === mode) {
              SymbolGlyph($r('sys.symbol.checkmark'))
                .fontSize(16)
                .fontColor([$r('app.color.primary_action')])
            }
          }
          .width('100%')
          .height(44)
          .padding({ left: 12, right: 12 })
          .onClick((): void => { this.groupBy = mode; })
        }, (mode: number): string => '' + mode)
      }
      .width('100%')
      .backgroundColor($r('app.color.raised'))
      .borderRadius(16)

      Row() {
        Text('只看需要你')
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.onlyNeeds })
          .onChange((on: boolean): void => { this.onlyNeeds = on; })
      }
      .width('100%')
      Row() {
        Text('隐藏空闲')
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Toggle({ type: ToggleType.Switch, isOn: this.hideIdle })
          .onChange((on: boolean): void => { this.hideIdle = on; })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 8, bottom: 24 })
  }

  build() {
    Column() {
      HomeHeader({
        topInset: this.topInset,
        title: '智能体',
        subtitle: this.filtered().length + ' 个智能体',
        syncLabel: this.syncLabel,
        syncStale: this.syncStale,
        refreshing: this.refreshing,
        showRefresh: true,
        showFilter: true,
        showSettings: false,
        onRefresh: this.onRefresh,
        onFilter: (): void => { this.showFilter = true; }
      })
      if (this.filtered().length > 0) {
        Refresh({ refreshing: this.refreshing }) {
          List() {
            ForEach(this.entries(), (entry: SessionEntry, index: number): void => {
              ListItem() {
                if (entry.kind === 'header') {
                  this.sectionHeader(entry);
                } else if (entry.kind === 'idle') {
                  this.idleRow(entry);
                } else if (entry.kind === 'more') {
                  this.moreRow(entry);
                } else {
                  this.sessionRow(entry.ref);
                }
              }
            }, (entry: SessionEntry, index: number): string => entry.kind + '|' + entry.title + '|'
              + entry.ref.agent.paneKey + '|' + index)
          }
          .width('100%')
          .height('100%')
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
          .onScroll((offset: number): void => { this.onScrollY(offset); })
          .divider({
            strokeWidth: 1,
            color: $r('app.color.divider'),
            startMargin: 52,
            endMargin: 0
          })
          .padding({ bottom: 150 })
          .margin({ left: 16, right: 16, top: 4 })
          .backgroundColor($r('app.color.raised'))
          .borderRadius(16)
          .clip(true)
          .border({ width: 1, color: $r('app.color.divider') })
          .opacity(this.appear ? 1 : 0)
          .translate({ y: this.appear ? 0 : 12 })
          .animation({ duration: 260, curve: SPRING_SOFT })
        }
        .onRefreshing((): void => { this.onRefresh(); })
        .width('100%')
        .layoutWeight(1)
      } else {
        Column({ space: 6 }) {
          Text('没有符合条件的会话')
            .fontSize(14)
            .fontColor($r('app.color.muted'))
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showFilter, this.filterSheet(), {
      height: 380,
      dragBar: true,
      showClose: true,
      backgroundColor: $r('app.color.dialog'),
      onDisappear: (): void => { this.showFilter = false; }
    })
  }
}