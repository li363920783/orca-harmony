/** Sessions tab: sub-agent rows grouped by status by default, with a native filter sheet. */
import { AgentSession, relativeTime, SessionRef, WorkspaceRow, collectSessions } from '../../orca/app/WorkspaceModels';
import { StateMark } from '../../orca/ui/StatusDot';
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

/** Stable agent colour: the same agent name always gets the same left-hand accent bar. */
function agentTint(agent: AgentSession): ResourceColor {
  const key: string = agent.agent.length > 0 ? agent.agent
    : (agent.agentType.length > 0 ? agent.agentType : 'agent');
  let hash = 0;
  for (let i = 0; i < key.length; i++) {
    hash = (hash * 33 + key.charCodeAt(i)) % 9973;
  }
  const pick = hash % 5;
  if (pick === 0) {
    return $r('app.color.running');
  }
  if (pick === 1) {
    return $r('app.color.transitioning');
  }
  if (pick === 2) {
    return $r('app.color.active_dot');
  }
  if (pick === 3) {
    return $r('app.color.session_accent');
  }
  return $r('app.color.notice_warning');
}

@ComponentV2
export struct SessionsTab {
  @Param rows: WorkspaceRow[] = [];
  @Param refreshing: boolean = false;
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
    const list = this.filtered();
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
      return out;
    }
    const sections: string[] = ['待你处理', '进行中', '已完成'];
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
    return out;
  }

  @Builder
  sectionHeader(entry: SessionEntry) {
    Row() {
      Text(entry.title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      Text('' + entry.count)
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 12, bottom: 6 })
  }

  @Builder
  idleRow(entry: SessionEntry) {
    Row({ space: 8 }) {
      Circle({ width: 7, height: 7 })
        .fill($r('app.color.faint'))
      Text(entry.title)
        .fontSize(13)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      Text(this.idleOpen ? '收起' : '展开')
        .fontSize(11)
        .fontColor($r('app.color.primary_action'))
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 10, bottom: 10 })
    .onClick((): void => {
      this.idleOpen = !this.idleOpen;
    })
  }

  @Builder
  sessionRow(ref: SessionRef) {
    Row({ space: 11 }) {
      Column()
        .width(2)
        .height(30)
        .borderRadius(1)
        .backgroundColor(agentTint(ref.agent))
      StateMark({ state: ref.agent.state, diameter: 9 })
      Column({ space: 2 }) {
        Text(agentTitle(ref.agent))
          .fontSize(15)
          .fontWeight(isNeeds(ref.agent.state) ? FontWeight.Medium : FontWeight.Normal)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(ref.workspaceName + (ref.agent.agentType.length > 0 ? ' · ' + ref.agent.agentType : ''))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      // 同一 id 出现在详情页头部：这一块「标题+副标题」从行位置连续长到头部。
      .geometryTransition(ref.agent.paneKey.length > 0 ? 'chat-head-' + ref.agent.paneKey : '')
      Text(relativeTime(ref.agent.updatedAt))
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .constraintSize({ minHeight: 58 })
    .padding({ left: 14, right: 18, top: 8, bottom: 8 })
    .opacity(this.pressedKey === ref.agent.paneKey ? 0.7 : 1)
    .scale({ x: this.pressedKey === ref.agent.paneKey ? PRESS_SCALE : 1, y: this.pressedKey === ref.agent.paneKey ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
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
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .borderRadius(16)

      Row() {
        Text('只看待你处理')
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
        title: '会话',
        subtitle: this.filtered().length + ' 个会话',
        refreshing: this.refreshing,
        showRefresh: true,
        showFilter: true,
        showSettings: false,
        onRefresh: this.onRefresh,
        onFilter: (): void => { this.showFilter = true; }
      })
      if (this.filtered().length > 0) {
        List() {
          ForEach(this.entries(), (entry: SessionEntry, index: number): void => {
            ListItem() {
              if (entry.kind === 'header') {
                this.sectionHeader(entry);
              } else if (entry.kind === 'idle') {
                this.idleRow(entry);
              } else {
                this.sessionRow(entry.ref);
              }
            }
          }, (entry: SessionEntry, index: number): string => entry.kind + '|' + entry.title + '|'
            + entry.ref.agent.paneKey + '|' + index)
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .onScroll((offset: number): void => { this.onScrollY(offset); })
        .divider({
          strokeWidth: 1,
          color: $r('app.color.divider'),
          startMargin: 46,
          endMargin: 18
        })
        .padding({ bottom: 150 })
        .margin({ left: 12, right: 12 })
        .borderRadius(22)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .systemMaterial(glassThin())
        .opacity(this.appear ? 1 : 0)
        .translate({ y: this.appear ? 0 : 14 })
        .animation({ duration: 320, curve: SPRING_SOFT })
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