/** Skills: the bot's own skills and each linked project's, as its agent loads them. Read-only. */
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { readBot } from '../../orca/app/botApi';
import { SkillInfo, SkillProjectInfo, SkillsScanInfo, scanSkills } from '../../orca/app/botSettingsApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';
import { hostErrorText } from '../../orca/app/hostErrors';

function projectStatusText(status: string): string {
  if (status === 'missing') {
    return '已不在 Orca 里';
  }
  if (status === 'remote') {
    return '在另一台电脑上，机器人暂时读不到';
  }
  return '';
}

@ComponentV2
export struct BotSkillsPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local scan: SkillsScanInfo = new SkillsScanInfo();
  @Local insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    this.load();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      if (config === null) {
        this.errorText = '服务端没有这个机器人，可能需要更新服务端';
      } else {
        this.scan = await scanSkills(this.service, this.hostId, this.bot.id, config.skillProjects);
      }
    } catch (err) {
      this.errorText = '读取技能失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private totalSkills(): number {
    let total = this.scan.own.length + this.scan.agentOnly.length;
    for (let i = 0; i < this.scan.projects.length; i++) {
      total += this.scan.projects[i].skills.length;
    }
    return total;
  }

  @Builder
  skillRow(skill: SkillInfo) {
    Column({ space: 2 }) {
      Row({ space: 6 }) {
        Text(skill.name)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
        if (skill.loadedBy.length > 0) {
          Text(skill.loadedBy.join(' · '))
            .fontSize(10)
            .fontColor($r('app.color.faint'))
        }
      }
      .width('100%')
      if (skill.description.length > 0) {
        Text(skill.description)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding({ left: 16, right: 16, top: 9, bottom: 9 })
  }

  @Builder
  ownSection() {
    if (this.scan.own.length > 0) {
      Column({ space: 8 }) {
        Text('它自己的技能 · ' + this.scan.own.length)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ left: 4 })
        Column({ space: 0 }) {
          ForEach(this.scan.own, (skill: SkillInfo): void => {
            this.skillRow(skill)
          }, (skill: SkillInfo): string => 'own|' + skill.name)
        }
        .width('100%')
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .clip(true)
      }
      .width('100%')
    }
    if (this.scan.agentOnly.length > 0) {
      Column({ space: 8 }) {
        Text('Agent 文件夹里的技能 · ' + this.scan.agentOnly.length)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ left: 4 })
        Column({ space: 0 }) {
          ForEach(this.scan.agentOnly, (skill: SkillInfo): void => {
            this.skillRow(skill)
          }, (skill: SkillInfo): string => 'agent|' + skill.name)
        }
        .width('100%')
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .clip(true)
      }
      .width('100%')
    }
  }

  @Builder
  projectSection(project: SkillProjectInfo) {
    Column({ space: 8 }) {
      Row() {
        Text(project.name.length > 0 ? project.name : project.repoId)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .layoutWeight(1)
        Text(project.skills.length + ' 个技能')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')
      .padding({ left: 4 })

      if (projectStatusText(project.status).length > 0) {
        Text(projectStatusText(project.status))
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding({ left: 4 })
      }
      if (project.skills.length === 0) {
        Text('这个项目里没有技能。')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding(14)
          .borderRadius(14)
          .backgroundColor($r('app.color.subtle'))
      } else {
        Column({ space: 0 }) {
          ForEach(project.skills, (skill: SkillInfo): void => {
            this.skillRow(skill)
          }, (skill: SkillInfo): string => project.repoId + '|' + skill.name)
        }
        .width('100%')
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .clip(true)
      }
    }
    .width('100%')
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '技能',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.loading,
        actionEnabled: !this.loading,
        onBack: this.onBack,
        onAction: (): void => { this.load(); }
      })

      Scroll() {
        Column({ space: 12 }) {
          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.error_surface'))
          }

          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在扫描技能…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.totalSkills() === 0 && this.scan.projects.length === 0) {
            Text('这个机器人还没有任何技能。在电脑上的 Orca 里给它关联带技能的项目。')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
              .padding(14)
              .borderRadius(14)
              .backgroundColor($r('app.color.subtle'))
          } else {
            this.ownSection()
            ForEach(this.scan.projects, (project: SkillProjectInfo): void => {
              this.projectSection(project)
            }, (project: SkillProjectInfo): string => 'project|' + project.repoId)
            Text('只读：这里显示它启动时会加载哪些技能，改动在电脑上的 Orca 里做。')
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .width('100%')
              .padding({ left: 6, right: 6 })
          }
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
