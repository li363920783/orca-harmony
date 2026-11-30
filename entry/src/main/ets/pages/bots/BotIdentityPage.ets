/** Name and picture: mascot grid, colour swatches, and the read-only SOUL description. */
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotConfig, BotIdentityInput, BOT_NAME_MAX_LENGTH, mascotAvatar, mascotIdOf, readBot, saveIdentity
} from '../../orca/app/botApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { BotAvatar, mascotResource } from '../../orca/ui/BotAvatar';
import { GLASS_BLUR, glassSurface, glassThin } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

const MASCOTS: string[] = [
  'A1', 'B1', 'D1', 'E1', 'F1', 'G1', 'H1', 'H2', 'I1', 'J1',
  'K2', 'L2', 'M1', 'N1', 'O1', 'P3', 'Q1', 'R3', 'S2', 'T1'
];
const COLORS: string[] = [
  '#b3dbf4', '#ffffff', '#c9b8e8', '#f4c4cf', '#f8cfa8', '#f6e3a1',
  '#c5dfb5', '#b5e3d8', '#8fa3b8', '#3a3f4b', '#1f2126'
];

@ComponentV2
export struct BotIdentityPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local name: string = '';
  @Local avatar: string = '';
  @Local color: string = '#b3dbf4';
  @Local insets: WindowInsets = windowInsets();

  private openedAvatar: string = '';
  private openedColor: string = '#b3dbf4';
  private loaded: boolean = false;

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
      const config = await readBot(this.service, this.hostId, this.bot.id);
      if (config === null) {
        this.errorText = '服务端没有这个机器人，可能需要更新服务端';
      } else {
        this.applyConfig(config);
      }
    } catch (err) {
      this.errorText = '读取失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private applyConfig(config: BotConfig): void {
    this.openedAvatar = config.avatar;
    this.openedColor = config.avatarColor;
    this.name = config.name;
    this.avatar = config.avatar;
    this.color = config.avatarColor;
    this.loaded = true;
  }

  private currentMascot(): string {
    return mascotIdOf(this.avatar);
  }

  private draftBot(): BotRow {
    const row = new BotRow();
    row.id = this.bot.id;
    row.hostId = this.bot.hostId;
    row.hostLabel = this.bot.hostLabel;
    row.name = this.name.length > 0 ? this.name : this.bot.name;
    row.agent = this.bot.agent;
    row.avatar = this.avatar;
    row.avatarColor = this.color;
    row.specialty = this.bot.specialty;
    row.paused = this.bot.paused;
    row.status = this.bot.status;
    row.png = this.bot.png;
    return row;
  }

  private canDone(): boolean {
    return !this.saving && !this.loading && this.name.trim().length > 0;
  }

  private async done(): Promise<void> {
    const trimmed = this.name.trim();
    if (trimmed.length === 0) {
      return;
    }
    const avatarChanged = this.avatar !== this.openedAvatar;
    const colorChanged = this.currentMascot().length > 0 && this.color !== this.openedColor;
    if (trimmed === this.bot.name && !avatarChanged && !colorChanged) {
      this.onBack();
      return;
    }
    this.saving = true;
    this.errorText = '';
    try {
      const input = new BotIdentityInput();
      input.name = trimmed;
      input.avatar = this.avatar;
      input.avatarColor = this.color;
      input.avatarChanged = avatarChanged;
      input.colorChanged = colorChanged;
      await saveIdentity(this.service, this.hostId, this.bot.id, input);
      this.saving = false;
      this.onBack();
    } catch (err) {
      this.saving = false;
      this.errorText = '保存失败：' + hostErrorText(err);
    }
  }

  @Builder
  tile(id: string) {
    Stack() {
      Image(mascotResource(id))
        .width(48)
        .height(48)
        .objectFit(ImageFit.Cover)
        .borderRadius(12)
    }
    .width(56)
    .height(56)
    .borderRadius(14)
    .border({
      width: this.currentMascot() === id ? 2 : 1,
      color: this.currentMascot() === id ? $r('app.color.ink') : Color.Transparent
    })
    .onClick((): void => {
      this.avatar = mascotAvatar(id);
    })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '名称与头像',
        topInset: this.topInset(),
        actionLabel: '完成',
        actionBusy: this.saving,
        actionEnabled: this.canDone(),
        onBack: this.onBack,
        onAction: (): void => { this.done(); }
      })

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 10 }) {
            BotAvatar({
              bot: this.draftBot(),
              diameter: 88,
              surface: $r('app.color.canvas'),
              showStatus: false
            })
            TextInput({ text: this.name, placeholder: '机器人名字' })
              .height(46)
              .fontSize(16)
              .maxLength(BOT_NAME_MAX_LENGTH)
              .backgroundColor($r('app.color.subtle'))
              .borderRadius(14)
              .padding({ left: 14, right: 14 })
              .onChange((value: string): void => { this.name = value; })
          }
          .width('100%')
          .padding(18)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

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
              Text('正在读取机器人…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            Column({ space: 10 }) {
              Text('头像')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
              Grid() {
                ForEach(MASCOTS, (id: string): void => {
                  GridItem() {
                    this.tile(id)
                  }
                }, (id: string): string => id)
              }
              .columnsTemplate('repeat(5, 1fr)')
              .columnsGap(8)
              .rowsGap(8)
              .height(4 * 64)

              if (this.currentMascot().length > 0) {
                Text('底色')
                  .fontSize(12)
                  .fontColor($r('app.color.muted'))
                  .width('100%')
                Scroll() {
                  Row({ space: 10 }) {
                    ForEach(COLORS, (swatch: string): void => {
                      Stack() {
                        Circle({ width: 34, height: 34 })
                          .fill(swatch)
                      }
                      .width(40)
                      .height(40)
                      .borderRadius(20)
                      .border({
                        width: this.color === swatch ? 2 : 1,
                        color: this.color === swatch ? $r('app.color.ink') : $r('app.color.border')
                      })
                      .onClick((): void => { this.color = swatch; })
                    }, (swatch: string): string => swatch)
                  }
                }
                .scrollable(ScrollDirection.Horizontal)
                .scrollBar(BarState.Off)
              }
            }
            .width('100%')
            .padding(18)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })

            Column({ space: 6 }) {
              Text('描述')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
              Text(this.bot.specialty.length > 0 ? this.bot.specialty : '还没有写 SOUL 描述')
                .fontSize(14)
                .fontColor($r('app.color.ink_soft'))
                .width('100%')
              Text('描述来自机器人的 SOUL.md，在桌面端的 Soul 页面编辑。')
                .fontSize(11)
                .fontColor($r('app.color.faint'))
                .width('100%')
            }
            .width('100%')
            .padding(18)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })

            Text('更换照片需要系统相册权限，本页只提供内置头像与底色。')
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .width('100%')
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
