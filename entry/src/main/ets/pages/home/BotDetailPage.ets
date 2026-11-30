/** Bot detail: big face, specialty, owning agent, its workspaces and its session tree. */
import { BotRow, relativeTime, SessionRef, WorkspaceRow, botWorkspaces, collectSessions } from '../../orca/app/WorkspaceModels';
import { BotAvatar } from '../../orca/ui/BotAvatar';
import { StateMark } from '../../orca/ui/StatusDot';
import { IconButton } from '../../orca/ui/HomeHeader';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin } from '../../orca/ui/Chrome';

@ComponentV2
export struct BotDetailPage {
  @Param bot: BotRow = new BotRow();
  @Param rows: WorkspaceRow[] = [];
  @Event onOpenWorkspace: (row: WorkspaceRow) => void = (row: WorkspaceRow): void => {};
  @Event onOpenSession: (ref: SessionRef) => void = (ref: SessionRef): void => {};
  @Event onBack: () => void = (): void => {};

  /** Only its own computer's rows: same-named bots on another server are different bots. */
  private hostRows(): WorkspaceRow[] {
    const out: WorkspaceRow[] = [];
    for (let i = 0; i < this.rows.length; i++) {
      if (this.rows[i].hostId === this.bot.hostId) {
        out.push(this.rows[i]);
      }
    }
    return out;
  }

  private botSessions(): SessionRef[] {
    return collectSessions(botWorkspaces(this.hostRows(), this.bot));
  }

  @Builder
  sectionTitle(title: string, count: number) {
    Row() {
      Text(title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
        .layoutWeight(1)
      Text('' + count)
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 14, bottom: 4 })
  }

  @Builder
  workspaceLine(row: WorkspaceRow) {
    Row({ space: 10 }) {
      StateMark({ state: row.sidebarStatus.length > 0 ? row.sidebarStatus : row.status, diameter: 9 })
      Column({ space: 2 }) {
        Text(row.displayName.length > 0 ? row.displayName : row.repo)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(row.botHome ? '机器人主页' : (row.branch.length > 0 ? row.branch : row.path))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(relativeTime(row.lastActivityAt))
        .fontSize(10)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .constraintSize({ minHeight: 56 })
    .padding({ left: 18, right: 18, top: 7, bottom: 7 })
    .onClick((): void => { this.onOpenWorkspace(row); })
  }

  @Builder
  sessionLine(ref: SessionRef) {
    Row({ space: 10 }) {
      StateMark({ state: ref.agent.state, diameter: 9 })
      Column({ space: 2 }) {
        Text(ref.agent.title.length > 0 ? ref.agent.title : ref.agent.agentType)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(ref.workspaceName + ' · ' + relativeTime(ref.agent.updatedAt))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .constraintSize({ minHeight: 52 })
    .padding({ left: 18, right: 18, top: 6, bottom: 6 })
    .onClick((): void => { this.onOpenSession(ref); })
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        IconButton({ icon: $r('sys.symbol.chevron_left'), label: '返回', onTap: this.onBack })
        Text(this.bot.name)
          .fontSize(20)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .width('100%')
      .padding({ left: 12, right: 18, top: 6, bottom: 6 })

      Scroll() {
        Column({ space: 12 }) {
          Row({ space: 14 }) {
            BotAvatar({ bot: this.bot, diameter: 64, surface: $r('app.color.canvas'), showStatus: false })
            Column({ space: 4 }) {
              Text(this.bot.name)
                .fontSize(18)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.ink'))
              Text(this.bot.specialty.length > 0 ? this.bot.specialty
                : (this.bot.paused ? '已暂停' : '没有写 SOUL 简介'))
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .maxLines(3)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Row({ space: 6 }) {
                Circle({ width: 8, height: 8 })
                  .fill(this.bot.paused ? $r('app.color.faint') : $r('app.color.running'))
                Text((this.bot.paused ? '暂停' : '运行中') + ' · ' + this.bot.agent)
                  .fontSize(11)
                  .fontColor($r('app.color.muted'))
              }
              Text('在 ' + (this.bot.hostLabel.length > 0 ? this.bot.hostLabel : '这台电脑'))
                .fontSize(11)
                .fontColor($r('app.color.faint'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding(16)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .systemMaterial(glassThin())
          .border({ width: 1, color: $r('app.color.card_border') })

          Column() {
            this.sectionTitle('它的工作区', botWorkspaces(this.hostRows(), this.bot).length)
            ForEach(botWorkspaces(this.hostRows(), this.bot), (row: WorkspaceRow): void => {
              this.workspaceLine(row);
            }, (row: WorkspaceRow): string => row.id)
            this.sectionTitle('会话树', this.botSessions().length)
            ForEach(this.botSessions(), (ref: SessionRef): void => {
              this.sessionLine(ref);
            }, (ref: SessionRef): string => ref.agent.paneKey + '|' + ref.agent.state)
          }
          .width('100%')
          .padding({ bottom: 10 })
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 40 })
      }
      .align(Alignment.Top)
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
  }
}