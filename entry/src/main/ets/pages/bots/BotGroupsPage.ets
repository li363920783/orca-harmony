/** Bot rooms: every group on this computer, one row each; tap opens the room, 新建 starts one. */
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotRow, relativeTime } from '../../orca/app/WorkspaceModels';
import {
  BotGroupInfo, createBotGroup, deleteBotGroup, listBotGroups
} from '../../orca/app/botGroupsApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

@ComponentV2
export struct BotGroupsPage {
  @Param bots: BotRow[] = [];
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};
  @Event onOpenGroup: (group: BotGroupInfo) => void = (group: BotGroupInfo): void => {};

  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local groups: BotGroupInfo[] = [];
  @Local creating: boolean = false;
  @Local newName: string = '';
  @Local picked: string[] = [];
  @Local showCreate: boolean = false;
  @Local pendingDeleteId: string = '';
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
    try {
      this.groups = await listBotGroups(this.service, this.hostId);
      this.errorText = '';
    } catch (err) {
      this.errorText = '读取房间失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.loading = false;
  }

  private togglePick(botId: string): void {
    const at = this.picked.indexOf(botId);
    if (at >= 0) {
      this.picked.splice(at, 1);
    } else {
      this.picked.push(botId);
    }
    this.picked = this.picked.slice();
  }

  private async submitCreate(): Promise<void> {
    if (this.creating || this.newName.trim().length === 0 || this.picked.length === 0) {
      return;
    }
    this.creating = true;
    this.errorText = '';
    try {
      const group = await createBotGroup(this.service, this.hostId, this.newName.trim(),
        this.picked.slice());
      this.showCreate = false;
      this.newName = '';
      this.picked = [];
      await this.load();
      this.onOpenGroup(group);
    } catch (err) {
      this.errorText = '新建失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.creating = false;
  }

  private async remove(group: BotGroupInfo): Promise<void> {
    this.pendingDeleteId = '';
    if (this.creating) {
      return;
    }
    this.creating = true;
    this.errorText = '';
    try {
      await deleteBotGroup(this.service, this.hostId, group.id);
      await this.load();
    } catch (err) {
      this.errorText = '删除失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.creating = false;
  }

  /** Rooms belong to one computer, so only that computer's bots can join. */
  private hostBots(): BotRow[] {
    if (this.hostId.length === 0) {
      return this.bots;
    }
    const out: BotRow[] = [];
    for (let i = 0; i < this.bots.length; i++) {
      if (this.bots[i].hostId === this.hostId) {
        out.push(this.bots[i]);
      }
    }
    return out;
  }

  private botName(botId: string): string {
    for (let i = 0; i < this.bots.length; i++) {
      if (this.bots[i].id === botId) {
        return this.bots[i].name.length > 0 ? this.bots[i].name : botId;
      }
    }
    return botId;
  }

  private memberLine(group: BotGroupInfo): string {
    const names: string[] = [];
    for (let i = 0; i < group.members.length; i++) {
      names.push(this.botName(group.members[i].botId));
    }
    return names.length > 0 ? names.join('、') : '还没有成员';
  }

  @Builder
  groupRow(group: BotGroupInfo) {
    Column({ space: 8 }) {
      Row({ space: 12 }) {
        Stack() {
          Text(group.name.substring(0, 1).toUpperCase())
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
        }
        .width(38)
        .height(38)
        .borderRadius(12)
        .backgroundColor($r('app.color.subtle'))

        Column({ space: 3 }) {
          Text(group.name.length > 0 ? group.name : '未命名房间')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(group.latestText.length > 0 ? group.latestText : this.memberLine(group))
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        if (group.latestAt > 0) {
          Text(relativeTime(group.latestAt))
            .fontSize(11)
            .fontColor($r('app.color.faint'))
        }
      }
      .width('100%')
      .onClick((): void => { this.onOpenGroup(group); })

      Row({ space: 8 }) {
        Text(this.memberLine(group))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.pendingDeleteId === group.id) {
          Button('取消')
            .height(28)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .backgroundColor(Color.Transparent)
            .onClick((): void => { this.pendingDeleteId = ''; })
          Button('确认删除')
            .height(28)
            .fontSize(12)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.danger'))
            .borderRadius(14)
            .onClick((): void => { this.remove(group); })
        } else {
          Button('删除')
            .height(28)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(14)
            .onClick((): void => { this.pendingDeleteId = group.id; })
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  createCard() {
    Column({ space: 10 }) {
      Text('新房间')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      TextInput({ text: this.newName, placeholder: '房间名字' })
        .height(42)
        .fontSize(14)
        .width('100%')
        .backgroundColor($r('app.color.subtle'))
        .borderRadius(12)
        .onChange((value: string): void => { this.newName = value; })
      Text('选机器人（至少一个）')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      if (this.hostBots().length === 0) {
        Text('这个电脑上还没有机器人。')
          .fontSize(13)
          .fontColor($r('app.color.faint'))
          .width('100%')
      } else {
        ForEach(this.hostBots(), (bot: BotRow): void => {
          Row({ space: 10 }) {
            Text(bot.name.length > 0 ? bot.name : bot.id)
              .fontSize(14)
              .fontColor($r('app.color.ink'))
              .layoutWeight(1)
              .maxLines(1)
            Text(this.picked.indexOf(bot.id) >= 0 ? '已选' : '选')
              .fontSize(12)
              .fontColor(this.picked.indexOf(bot.id) >= 0 ? $r('app.color.primary_action')
                : $r('app.color.muted'))
          }
          .width('100%')
          .padding({ top: 8, bottom: 8 })
          .onClick((): void => { this.togglePick(bot.id); })
        }, (bot: BotRow): string => 'pick|' + bot.id + '|' + (this.picked.indexOf(bot.id) >= 0))
      }
      Row({ space: 8 }) {
        Button('取消')
          .height(40)
          .layoutWeight(1)
          .fontSize(13)
          .fontColor($r('app.color.ink'))
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onClick((): void => {
            this.showCreate = false;
            this.newName = '';
            this.picked = [];
          })
        Button(this.creating ? '创建中' : '创建')
          .height(40)
          .layoutWeight(1)
          .fontSize(13)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(12)
          .enabled(!this.creating && this.newName.trim().length > 0 && this.picked.length > 0)
          .onClick((): void => { this.submitCreate(); })
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '群聊',
        topInset: this.topInset(),
        actionLabel: this.showCreate ? '' : '新建',
        onBack: this.onBack,
        onAction: (): void => { this.showCreate = true; }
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

          if (this.showCreate) {
            this.createCard()
          }

          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取房间…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.groups.length === 0) {
            Text('还没有群聊。新建一个，把几个机器人放进同一个房间，它们能看到彼此的发言。')
              .fontSize(13)
              .fontColor($r('app.color.muted'))
              .width('100%')
              .padding(16)
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
          } else {
            ForEach(this.groups, (group: BotGroupInfo): void => {
              this.groupRow(group)
            }, (group: BotGroupInfo): string => 'g|' + group.id + '|' + group.revision
              + '|' + group.latestText)
          }
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8, bottom: 40 })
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
