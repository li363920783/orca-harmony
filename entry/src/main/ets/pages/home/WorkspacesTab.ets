/** Workspaces tab: project headers (sticky, collapsible) and indented workspace rows with children. */
import { curves } from '@kit.ArkUI';
import { ProjectGroup, groupProjects, relativeTime, rowSubtitle, rowTitle, WorkspaceRow } from '../../orca/app/WorkspaceModels';
import { StateMark } from '../../orca/ui/StatusDot';
import { HomeHeader } from '../../orca/ui/HomeHeader';
import { Haptics } from '../../orca/platform/Haptics';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, SPRING_SOFT } from '../../orca/ui/Chrome';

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

  @Local collapsed: string[] = [];
  @Local expanded: string[] = [];
  @Local pressedId: string = '';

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

  @Builder
  projectHeader(group: ProjectGroup) {
    Row({ space: 8 }) {
      SymbolGlyph(this.isCollapsed(group.repo)
        ? $r('sys.symbol.chevron_right') : $r('sys.symbol.chevron_down'))
        .fontSize(13)
        .fontColor([$r('app.color.muted')])
      SymbolGlyph($r('sys.symbol.folder'))
        .fontSize(15)
        .fontColor([$r('app.color.ink_soft')])
      Text(group.repo)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
      Text('' + (group.rows.length + group.children.length))
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .height(44)
    .padding({ left: 10, right: 18 })
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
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
      Column({ space: 3 }) {
        StateMark({ state: row.sidebarStatus.length > 0 ? row.sidebarStatus : row.status, diameter: 9 })
        if (row.unread) {
          SymbolGlyph($r('sys.symbol.bell_fill'))
            .fontSize(9)
            .fontColor([$r('app.color.notice_warning')])
        }
      }
      .width(16)
      .alignItems(HorizontalAlign.Center)

      Column({ space: 4 }) {
        Row({ space: 6 }) {
          if (row.hostId.length > 0) {
            SymbolGlyph($r('sys.symbol.arrow_up_right'))
              .fontSize(11)
              .fontColor([$r('app.color.faint')])
          }
          if (row.repo.length > 0) {
            Text(row.repo)
              .fontSize(10)
              .fontColor($r('app.color.ink_soft'))
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .backgroundColor($r('app.color.subtle'))
              .borderRadius(6)
          }
          Text(rowTitle(row))
            .fontSize(15)
            .fontWeight(row.unread ? FontWeight.Medium : FontWeight.Normal)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (row.isPinned) {
            SymbolGlyph($r('sys.symbol.pin_fill'))
              .fontSize(11)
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
          Text(rowSubtitle(row))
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
                .fontSize(10)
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

      Text(relativeTime(row.lastActivityAt))
        .fontSize(10)
        .fontColor($r('app.color.faint'))
        .alignSelf(ItemAlign.End)
    }
    .width('100%')
    .constraintSize({ minHeight: 62 })
    .padding({ left: 18, right: 18, top: 8, bottom: 8 })
    .opacity(this.pressedId === row.id ? 0.72 : 1)
    .scale({ x: this.pressedId === row.id ? 0.97 : 1, y: this.pressedId === row.id ? 0.97 : 1 })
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

  @Builder
  hostHeader(label: string, count: number) {
    Row() {
      Text(label)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
        .maxLines(1)
      Text('' + count)
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 12, bottom: 2 })
  }

  @Builder
  groupItem(group: ProjectGroup) {
    ListItemGroup({ header: this.projectHeader(group), space: 0 }) {
      if (!this.isCollapsed(group.repo)) {
        ForEach(group.rows, (row: WorkspaceRow): void => {
          ListItem() {
            this.workspaceRow(row, false, this.childrenOf(group, row).length);
          }
          .swipeAction({
            start: {
              builder: this.swipeButton($r('sys.symbol.pin'),
                row.isPinned ? '取消置顶' : '置顶', '#F59E0B'),
              onAction: (): void => {
                Haptics.soft();
                this.onTogglePin(row);
              }
            },
            end: {
              builder: this.swipeButton($r('sys.symbol.bell'),
                row.unread ? '标为已读' : '标为未读', '#3B82F6'),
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
    .divider({
      strokeWidth: 1,
      color: $r('app.color.divider'),
      startMargin: 18,
      endMargin: 18
    })
  }

  build() {
    Column() {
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
      List({ space: 0 }) {
        if (hostLabelsOf(this.rows).length > 1) {
          ForEach(hostLabelsOf(this.rows), (label: string): void => {
            ListItem() {
              this.hostHeader(label, rowsOn(this.rows, label).length);
            }
            ForEach(groupProjects(rowsOn(this.rows, label)), (group: ProjectGroup): void => {
              this.groupItem(group);
            }, (group: ProjectGroup): string => 'h|' + label + '|' + group.repo + '|'
              + group.rows.length + '|' + this.isCollapsed(group.repo))
          }, (label: string): string => 'host|' + label)
        } else {
          ForEach(groupProjects(this.rows), (group: ProjectGroup): void => {
            this.groupItem(group);
          }, (group: ProjectGroup): string => 'grp|' + group.repo + '|'
            + group.rows.length + '|' + group.children.length + '|' + this.isCollapsed(group.repo))
        }
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
        .onScroll((offset: number): void => { this.onScrollY(offset); })
      .sticky(StickyStyle.Header)
      .padding({ bottom: 120 })
      .margin({ left: 12, right: 12 })
      .borderRadius(22)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .animation({ curve: curves.springMotion(0.5, 0.85) })
    }
    .width('100%')
    .height('100%')
  }
}