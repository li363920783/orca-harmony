/** Workspaces tab: project headers (sticky, collapsible) and indented workspace rows with children. */
import { ProjectGroup, groupProjects, relativeTime, rowSubtitle, rowTitle, shortBranch, WorkspaceRow } from '../../orca/app/WorkspaceModels';
import { StateMark } from '../../orca/ui/StatusDot';
import { HomeHeader, IconButton } from '../../orca/ui/HomeHeader';
import { Haptics } from '../../orca/platform/Haptics';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, PRESS_SCALE, SPRING_SOFT } from '../../orca/ui/Chrome';

/** Distinct computers, first-seen order; an empty label reads as the paired desktop. */
function hostLabelsOf(rows: WorkspaceRow[]): string[] {
  const out: string[] = [];
  for (let i = 0; i < rows.length; i++) {
    const label = rows[i].hostLabel.length > 0 ? rows[i].hostLabel : '这台电脑';
    if (out.indexOf(label) < 0) {
      out.push(label);
    }
  }
  return out;
}

function rowsOn(rows: WorkspaceRow[], label: string): WorkspaceRow[] {
  const out: WorkspaceRow[] = [];
  for (let i = 0; i < rows.length; i++) {
    if ((rows[i].hostLabel.length > 0 ? rows[i].hostLabel : '这台电脑') === label) {
      out.push(rows[i]);
    }
  }
  return out;
}

/** Last path segment for a folder workspace's right-hand label. */
function pathTail(path: string): string {
  if (path.length === 0) {
    return '';
  }
  const trimmed: string = path.charAt(path.length - 1) === '/' ? path.substring(0, path.length - 1) : path;
  const slash: number = trimmed.lastIndexOf('/');
  return slash >= 0 ? trimmed.substring(slash + 1) : trimmed;
}

/** Right-hand label: branch for a worktree, folder tail for a folder workspace. */
function rightLabel(row: WorkspaceRow): string {
  if (row.workspaceKind === 'folder-workspace') {
    return pathTail(row.path);
  }
  const branch: string = shortBranch(row.branch);
  return branch.length > 0 ? branch : pathTail(row.path);
}

/** Under-title line that never repeats the right-hand label; empty means draw no second line. */
function rowSubtitleUnder(row: WorkspaceRow): string {
  const sub: string = rowSubtitle(row);
  return sub === rightLabel(row) ? '' : sub;
}

@ComponentV2
export struct WorkspacesTab {
  @Param rows: WorkspaceRow[] = [];
  @Param refreshing: boolean = false;
  @Event onRefresh: () => void = (): void => {};
  @Event onSettings: () => void = (): void => {};
  @Event onOpenWorkspace: (row: WorkspaceRow) => void = (row: WorkspaceRow): void => {};
  @Event onScrollY: (offset: number) => void = (offset: number): void => {};
  /** Status-bar height in vp, handed down from the window insets. */
  @Param topInset: number = 0;
  @Event onTogglePin: (row: WorkspaceRow) => void = (row: WorkspaceRow): void => {};
  @Event onToggleRead: (row: WorkspaceRow) => void = (row: WorkspaceRow): void => {};
  /** Pushed page (from 电脑 card / 更多) shows a back button instead of the tab header. */
  @Param showBack: boolean = false;
  @Event onBack: () => void = (): void => {};

  @Local collapsed: string[] = [];
  @Local expanded: string[] = [];
  @Local pressedId: string = '';
  /** Flips once after first layout so the card lifts into place instead of snapping. */
  @Local appear: boolean = false;

  aboutToAppear(): void {
    setTimeout((): void => { this.appear = true; }, 80);
  }

  private isCollapsed(repo: string): boolean {
    return this.collapsed.indexOf(repo) >= 0;
  }

  private toggleCollapsed(repo: string): void {
    const next: string[] = [];
    const removing: boolean = this.isCollapsed(repo);
    for (let i = 0; i < this.collapsed.length; i++) {
      if (this.collapsed[i] !== repo) {
        next.push(this.collapsed[i]);
      }
    }
    if (!removing) {
      next.push(repo);
    }
    this.collapsed = next;
  }

  private isExpanded(id: string): boolean {
    return this.expanded.indexOf(id) >= 0;
  }

  private toggleExpanded(id: string): void {
    const next: string[] = [];
    const removing: boolean = this.isExpanded(id);
    for (let i = 0; i < this.expanded.length; i++) {
      if (this.expanded[i] !== id) {
        next.push(this.expanded[i]);
      }
    }
    if (!removing) {
      next.push(id);
    }
    this.expanded = next;
  }

  private childrenOf(group: ProjectGroup, parent: WorkspaceRow): WorkspaceRow[] {
    const out: WorkspaceRow[] = [];
    for (let i = 0; i < group.children.length; i++) {
      if (group.children[i].parentWorktreeId === parent.id) {
        out.push(group.children[i]);
      }
    }
    return out;
  }

  /** Rendered rows for one computer; bot home workspaces are folded away by groupProjects. */
  private hostCount(label: string): number {
    const groups: ProjectGroup[] = groupProjects(rowsOn(this.rows, label));
    let count = 0;
    for (let i = 0; i < groups.length; i++) {
      count += groups[i].rows.length + groups[i].children.length;
    }
    return count;
  }

  @Builder
  projectHeader(group: ProjectGroup) {
    Row({ space: 8 }) {
      SymbolGlyph(this.isCollapsed(group.repo)
        ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_down'))
        .fontSize(12)
        .fontColor([$r('app.color.faint')])
      // Project mark: a tinted tile, so a project never reads as just another row.
      Stack() {
        SymbolGlyph($r('sys.symbol.folder_fill'))
          .fontSize(12)
          .fontColor([$r('app.color.session_accent_text')])
      }
      .width(22)
      .height(22)
      .borderRadius(7)
      .backgroundColor('#1A18866A')
      Text(group.repo)
        .fontSize(13)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Text('' + (group.rows.length + group.children.length))
        .fontSize(10)
        .fontColor($r('app.color.session_accent_text'))
        .padding({ left: 7, right: 7, top: 2, bottom: 2 })
        .borderRadius(8)
        .backgroundColor('#1A18866A')
    }
    .width('100%')
    .height(38)
    .padding({ left: 10, right: 12 })
    .margin({ left: 4, right: 4, top: 4 })
    .borderRadius(13)
    .backgroundColor($r('app.color.subtle'))
    .onClick((): void => { this.toggleCollapsed(group.repo); })
  }

  @Builder
  swipeButton(icon: Resource, label: string, tint: string) {
    Column({ space: 3 }) {
      SymbolGlyph(icon)
        .fontSize(18)
        .fontColor([Color.White])
      Text(label)
        .fontSize(10)
        .fontColor(Color.White)
    }
    .width(72)
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .backgroundColor(tint)
  }

  @Builder
  rowMenu(row: WorkspaceRow) {
    Menu() {
      MenuItem({ content: '打开工作区' })
        .onClick((): void => { this.onOpenWorkspace(row); })
      MenuItem({ content: row.isPinned ? '取消置顶' : '置顶' })
        .onClick((): void => {
          Haptics.soft();
          this.onTogglePin(row);
        })
      MenuItem({ content: row.unread ? '标为已读' : '标为未读' })
        .onClick((): void => { this.onToggleRead(row); })
    }
  }

  @Builder
  workspaceRow(row: WorkspaceRow, isChild: boolean, children: number) {
    Row({ space: 10 }) {
      if (isChild) {
        Column()
          .width(2)
          .height(38)
          .backgroundColor($r('app.color.divider'))
          .borderRadius(1)
      }
      // Square tray, never a circle: workspaces stay square icons next to round bot faces.
      // The tray is tinted by live state, so two rows in the same project never look alike.
      Stack() {
        Stack() {
          if (row.workspaceKind === 'folder-workspace') {
            SymbolGlyph($r('sys.symbol.folder_fill'))
              .fontSize(15)
              .fontColor([$r('app.color.active_dot')])
          } else {
            SymbolGlyph($r('sys.symbol.arrow_triangle_merge'))
              .fontSize(14)
              .fontColor([$r('app.color.session_accent')])
          }
        }
        .width(32)
        .height(32)
        .borderRadius(10)
        .backgroundColor($r('app.color.subtle'))
        .border({ width: 1, color: $r('app.color.divider') })

        StateMark({ state: row.sidebarStatus.length > 0 ? row.sidebarStatus : row.status, diameter: 6 })
          .offset({ x: 10, y: 10 })
      }
      .width(32)
      .height(32)

      Column({ space: 4 }) {
        Row({ space: 6 }) {
          if (row.hostId.length > 0) {
            SymbolGlyph($r('sys.symbol.arrow_up_right'))
              .fontSize(12)
              .fontColor([$r('app.color.faint')])
          }
          Text(rowTitle(row))
            .fontSize(15)
            .fontWeight(row.unread ? FontWeight.Medium : FontWeight.Normal)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (row.unread) {
            SymbolGlyph($r('sys.symbol.bell_fill'))
              .fontSize(12)
              .fontColor([$r('app.color.notice_warning')])
          }
          if (row.isPinned) {
            SymbolGlyph($r('sys.symbol.pin_fill'))
              .fontSize(12)
              .fontColor([$r('app.color.faint')])
          }
          if (row.linkedPR !== null && row.linkedPR.number > 0) {
            Text('PR #' + row.linkedPR.number)
              .fontSize(10)
              .fontColor($r('app.color.session_accent_text'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .backgroundColor($r('app.color.subtle'))
              .borderRadius(6)
          }
          if (row.workspaceKind === 'folder-workspace') {
            Text('文件夹')
              .fontSize(10)
              .fontColor($r('app.color.faint'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .border({ width: 1, color: $r('app.color.divider') })
          }
        }
        .width('100%')
        Row({ space: 6 }) {
          if (isChild) {
            Text('子工作区')
              .fontSize(10)
              .fontColor($r('app.color.muted'))
          }
          Text(rowSubtitleUnder(row))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (children > 0) {
            Row({ space: 2 }) {
              Text(children + ' 个子工作区')
                .fontSize(10)
                .fontColor($r('app.color.session_accent_text'))
              SymbolGlyph(this.isExpanded(row.id)
                ? $r('sys.symbol.chevron_down') : $r('sys.symbol.chevron_right'))
                .fontSize(12)
                .fontColor([$r('app.color.session_accent_text')])
            }
            .onClick((): void => {
              this.toggleExpanded(row.id);
            })
          }
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column({ space: 2 }) {
        Text(rightLabel(row))
          .fontSize(10)
          .fontFamily('monospace')
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .constraintSize({ maxWidth: 104 })
        Text(relativeTime(row.lastActivityAt))
          .fontSize(10)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.End)
      .alignSelf(ItemAlign.Center)
    }
    .width('100%')
    .constraintSize({ minHeight: 62 })
    .padding({ left: 14, right: 18, top: 8, bottom: 8 })
    .opacity(this.pressedId === row.id ? 0.72 : 1)
    .scale({ x: this.pressedId === row.id ? PRESS_SCALE : 1, y: this.pressedId === row.id ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => { this.onOpenWorkspace(row); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedId = row.id;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedId = '';
      }
    })
    .gesture(LongPressGesture({ duration: 420 })
      .onAction((): void => { Haptics.soft(); }))
    .bindContextMenu(this.rowMenu(row), ResponseType.LongPress)
  }

  @Builder
  childItems(pg: ProjectGroup, pw: WorkspaceRow) {
    if (this.isExpanded(pw.id) && this.childrenOf(pg, pw).length > 0) {
      ForEach(this.childrenOf(pg, pw), (child: WorkspaceRow): void => {
        ListItem() {
          this.workspaceRow(child, true, 0);
        }
      }, (child: WorkspaceRow): string => 'child|' + child.id)
    }
  }

  /** Sticky per-computer header: ListItemGroup pins this under the HomeHeader. */
  @Builder
  hostHeader(label: string) {
    Row({ space: 8 }) {
      SymbolGlyph($r('sys.symbol.pc'))
        .fontSize(14)
        .fontColor([$r('app.color.ink_soft')])
      Text(label)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('' + this.hostCount(label))
        .fontSize(11)
        .fontColor($r('app.color.muted'))
        .padding({ left: 8, right: 8, top: 2, bottom: 2 })
        .borderRadius(9)
        .backgroundColor($r('app.color.subtle'))
    }
    .width('100%')
    .height(42)
    .padding({ left: 14, right: 14 })
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassThin())
    .border({ width: { bottom: 1 }, color: $r('app.color.divider') })
  }

  @Builder
  groupItems(group: ProjectGroup) {
    ListItem() {
      this.projectHeader(group);
    }
    if (!this.isCollapsed(group.repo)) {
      ForEach(group.rows, (row: WorkspaceRow): void => {
        ListItem() {
          this.workspaceRow(row, false, this.childrenOf(group, row).length);
        }
        .swipeAction({
          start: {
            builder: this.swipeButton($r('sys.symbol.pin'),
              row.isPinned ? '取消置顶' : '置顶', '#9A5B00'),
            onAction: (): void => {
              Haptics.soft();
              this.onTogglePin(row);
            }
          },
          end: {
            builder: this.swipeButton($r('sys.symbol.bell'),
              row.unread ? '标为已读' : '标为未读', '#1D4ED8'),
            onAction: (): void => { this.onToggleRead(row); }
          }
        })
      }, (row: WorkspaceRow): string => 'ws|' + row.id + '|' + row.unread + '|' + row.isPinned)
      ForEach(group.rows, (row: WorkspaceRow): void => {
        this.childItems(group, row);
      }, (row: WorkspaceRow): string => 'kid|' + row.id + '|' + this.isExpanded(row.id))
      ForEach(group.children, (orphan: WorkspaceRow): void => {
        if (orphan.parentWorktreeId.length === 0) {
          ListItem() {
            this.workspaceRow(orphan, true, 0);
          }
        }
      }, (orphan: WorkspaceRow): string => 'orphan|' + orphan.id)
    }
  }

  build() {
    Column() {
      if (this.showBack) {
        Row({ space: 6 }) {
          IconButton({ icon: $r('sys.symbol.chevron_left'), label: '返回', onTap: this.onBack })
          Column({ space: 1 }) {
            Text('工作区')
              .fontSize(20)
              .fontWeight(FontWeight.Bold)
              .fontColor($r('app.color.ink'))
            Text(this.rows.length + ' 个工作区 · ' + groupProjects(this.rows).length + ' 个项目')
              .fontSize(11)
              .fontColor($r('app.color.muted'))
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 12, right: 16, top: this.topInset + 6, bottom: 8 })
        .alignItems(VerticalAlign.Center)
      } else {
        HomeHeader({
          topInset: this.topInset,
          title: '工作区',
          subtitle: this.rows.length + ' 个工作区 · ' + groupProjects(this.rows).length + ' 个项目',
          refreshing: this.refreshing,
          showRefresh: true,
          showSettings: true,
          onRefresh: this.onRefresh,
          onSettings: this.onSettings
        })
      }
      Refresh({ refreshing: this.refreshing }) {
        List({ space: 0 }) {
          ForEach(hostLabelsOf(this.rows), (label: string): void => {
            // One ListItemGroup per computer so its header pins while that computer's rows scroll.
            ListItemGroup({ header: this.hostHeader(label), space: 0 }) {
              ForEach(groupProjects(rowsOn(this.rows, label)), (group: ProjectGroup): void => {
                this.groupItems(group);
              }, (group: ProjectGroup): string => 'grp|' + group.repo + '|'
                + group.rows.length + '|' + group.children.length + '|' + this.isCollapsed(group.repo))
            }
            .divider({
              strokeWidth: 1,
              color: $r('app.color.divider'),
              startMargin: 14,
              endMargin: 14
            })
          }, (label: string): string => 'host|' + label + '|' + this.rows.length)
        }
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .onScroll((offset: number): void => { this.onScrollY(offset); })
        .sticky(StickyStyle.Header)
        .padding({ bottom: 150 })
        .margin({ left: 12, right: 12 })
        .borderRadius(22)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .systemMaterial(glassThin())
        .opacity(this.appear ? 1 : 0)
        .translate({ y: this.appear ? 0 : 14 })
        .animation({ duration: 320, curve: SPRING_SOFT })
      }
      .onRefreshing((): void => { this.onRefresh(); })
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
  }
}