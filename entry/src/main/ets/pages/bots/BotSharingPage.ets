/**
 * Sharing a bot by link: the one live link, 生成/更新链接, 停止分享.
 * `bots.share.prepare` builds a candidate and `bots.share.publish` makes the link (or moves the
 * existing one onto the new candidate). A blocked candidate is shown but cannot be published.
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { BotRow, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotShareCandidate, BotShareLink, BotShareOutcome, prepareBotShare, publishBotShare,
  readBotShare, stopBotShare
} from '../../orca/app/botsShareApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

function kb(bytes: number): string {
  if (bytes <= 0) {
    return '';
  }
  return (bytes / 1024).toFixed(1) + ' KB';
}

@ComponentV2
export struct BotSharingPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local busy: boolean = false;
  @Local errorText: string = '';
  @Local link: BotShareLink = new BotShareLink();
  @Local candidate: BotShareCandidate = new BotShareCandidate();
  @Local hasCandidate: boolean = false;
  @Local pendingStop: boolean = false;
  @Local insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    this.load();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private async load(): Promise<boolean> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return false;
    }
    this.loading = true;
    try {
      this.link = await readBotShare(this.service, this.hostId, this.bot.id);
      this.errorText = '';
      this.loading = false;
      return true;
    } catch (err) {
      this.errorText = '读取分享状态失败：' + hostErrorText(err);
      this.loading = false;
      return false;
    }
  }

  /** Build the candidate first, so a blocked bot is never published. */
  private async startShare(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      this.candidate = await prepareBotShare(this.service, this.hostId, this.bot.id, false);
    } catch (err) {
      this.errorText = '准备分享失败：' + hostErrorText(err);
      this.busy = false;
      return;
    }
    this.hasCandidate = this.candidate.candidateId.length > 0;
    if (this.hasCandidate && !this.candidate.blocked) {
      await this.publish();
    }
    this.busy = false;
  }

  /** The publish RPC is the only failure that may be called 发布失败; refresh is separate. */
  private async publish(): Promise<void> {
    const wasShared = this.link.shared;
    let outcome: BotShareOutcome = new BotShareOutcome();
    try {
      outcome = await publishBotShare(this.service, this.hostId, this.bot.id,
        this.candidate.candidateId, '', this.link);
    } catch (err) {
      this.errorText = '发布失败：' + hostErrorText(err);
      return;
    }
    if (!outcome.ok) {
      this.errorText = outcome.problem.length > 0 ? outcome.problem : '发布失败';
      promptAction.showToast({ message: this.errorText });
      return;
    }
    // Published on the host: clear the candidate before the read-back so a refresh failure
    // never invites a second publish.
    this.hasCandidate = false;
    promptAction.showToast({ message: wasShared ? '链接已更新' : '链接已生成' });
    const ok = await this.load();
    if (!ok) {
      this.errorText = '链接已发布，但刷新状态失败：' + this.errorText;
    }
  }

  private async stop(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.pendingStop = false;
    this.busy = true;
    this.errorText = '';
    let outcome: BotShareOutcome = new BotShareOutcome();
    try {
      outcome = await stopBotShare(this.service, this.hostId, this.link.shareId, this.bot.id);
    } catch (err) {
      this.errorText = '停止分享失败：' + hostErrorText(err);
      this.busy = false;
      return;
    }
    if (!outcome.ok) {
      this.errorText = outcome.problem.length > 0 ? outcome.problem : '停止分享失败';
      this.busy = false;
      return;
    }
    promptAction.showToast({ message: '已停止分享' });
    const ok = await this.load();
    if (!ok) {
      this.errorText = '已停止分享，但刷新状态失败：' + this.errorText;
    }
    this.busy = false;
  }

  private async copy(): Promise<void> {
    if (this.link.url.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.link.url);
      await pasteboard.getSystemPasteboard().setData(data);
      promptAction.showToast({ message: '链接已复制' });
    } catch (err) {
      promptAction.showToast({ message: '复制失败，请长按链接手动复制' });
    }
  }

  private partsLine(): string {
    const parts: string[] = [];
    if (this.candidate.soulLines > 0) {
      parts.push('灵魂 ' + this.candidate.soulLines + ' 行');
    }
    if (this.candidate.skillCount > 0) {
      parts.push('技能 ' + this.candidate.skillCount);
    }
    if (this.candidate.toolCount > 0) {
      parts.push('工具 ' + this.candidate.toolCount);
    }
    if (this.candidate.scheduleCount > 0) {
      parts.push('日程 ' + this.candidate.scheduleCount);
    }
    if (this.candidate.eventCount > 0) {
      parts.push('事件 ' + this.candidate.eventCount);
    }
    if (this.candidate.memoryCount > 0) {
      parts.push('记忆 ' + this.candidate.memoryCount);
    }
    return parts.length > 0 ? parts.join(' · ') : '空包';
  }

  @Builder
  statusCard() {
    Column({ space: 10 }) {
      Text('分享链接')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      if (this.link.shared) {
        Text(this.link.url)
          .fontSize(13)
          .fontColor($r('app.color.ink'))
          .width('100%')
          .copyOption(CopyOptions.LocalDevice)
        Row({ space: 8 }) {
          Text('复制')
            .fontSize(12)
            .fontColor($r('app.color.primary_action'))
            .padding({ left: 10, right: 10, top: 6, bottom: 6 })
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(10)
            .onClick((): void => { this.copy(); })
          if (this.link.updatedAt.length > 0) {
            Text(relativeTime(Date.parse(this.link.updatedAt)))
              .fontSize(11)
              .fontColor($r('app.color.faint'))
          }
        }
        .width('100%')
        if (this.link.olderLinks > 0) {
          Text('另有 ' + this.link.olderLinks + ' 条旧链接还在线上。')
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .width('100%')
        }
      } else {
        Text('还没有链接。生成后把这个机器人发给别人，对方不用装 Orca 也能用。')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  candidateCard() {
    Column({ space: 8 }) {
      Text(this.candidate.blocked ? '发现密钥，不能发布' : '这一版要分享的内容')
        .fontSize(12)
        .fontColor(this.candidate.blocked ? $r('app.color.error_text') : $r('app.color.muted'))
        .width('100%')
      Text(this.partsLine())
        .fontSize(13)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text(this.candidate.fileCount + ' 个文件 · ' + kb(this.candidate.totalBytes)
        + (this.candidate.compressedBytes > 0
          ? '（压缩后 ' + kb(this.candidate.compressedBytes) + '）' : ''))
        .fontSize(11)
        .fontColor($r('app.color.faint'))
        .width('100%')
      if (this.candidate.leftOut.length > 0) {
        Text('不会分享：' + this.candidate.leftOut.join('、'))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
      }
      if (this.candidate.rewritten.length > 0) {
        Text('内容已改写：' + this.candidate.rewritten.join('、'))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
      }
      if (this.candidate.blocked) {
        Text('把密钥从机器人里删掉再试。')
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundColor(this.candidate.blocked ? $r('app.color.error_surface')
      : $r('app.color.subtle'))
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '分享',
        topInset: this.topInset(),
        actionLabel: '',
        onBack: this.onBack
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
              Text('正在读取分享状态…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            this.statusCard()

            if (this.hasCandidate) {
              this.candidateCard()
            }

            Button(this.busy ? '处理中' : (this.link.shared ? '更新链接' : '生成链接'))
              .width('100%')
              .height(46)
              .fontSize(14)
              .fontColor($r('app.color.on_primary_action'))
              .backgroundColor($r('app.color.primary_action'))
              .borderRadius(14)
              .enabled(!this.busy)
              .onClick((): void => { this.startShare(); })

            if (this.link.shared) {
              if (this.pendingStop) {
                Row({ space: 8 }) {
                  Button('取消')
                    .height(44)
                    .layoutWeight(1)
                    .fontSize(13)
                    .fontColor($r('app.color.ink'))
                    .backgroundColor($r('app.color.subtle'))
                    .borderRadius(14)
                    .onClick((): void => { this.pendingStop = false; })
                  Button('确认停止')
                    .height(44)
                    .layoutWeight(1)
                    .fontSize(13)
                    .fontColor(Color.White)
                    .backgroundColor($r('app.color.danger_fill'))
                    .borderRadius(14)
                    .onClick((): void => { this.stop(); })
                }
                .width('100%')
              } else {
                Button('停止分享')
                  .width('100%')
                  .height(44)
                  .fontSize(13)
                  .fontColor($r('app.color.danger'))
                  .backgroundColor($r('app.color.subtle'))
                  .borderRadius(14)
                  .onClick((): void => { this.pendingStop = true; })
              }
            }

            Text('拿到链接的人可以和你分享的机器人对话，但看不到这台电脑上的文件。更新链接让新内容生效；停止分享后旧链接立刻失效。')
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .width('100%')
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
