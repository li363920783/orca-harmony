/**
 * Webhooks: the bot's hooks as rows, and one hook as a page — the masked URL with Copy (revealed
 * only on the click), Checks / Starts / Only when / Quotes, Recent calls, and the owner's actions
 * (sample, pause, rotate key, signing secret, delete). Hooks are made and filtered in chat.
 */
import { pasteboard } from '@kit.BasicServicesKit';
import { promptAction } from '@kit.ArkUI';
import { BotRow, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  WebhookCall, WebhookCallLine, WebhookSummary, deleteWebhook, listWebhooks, newWebhookOperationId,
  readWebhookCalls, revealWebhookUrl, rotateWebhookKey, sendWebhookSample, setWebhookPaused,
  setWebhookSecret, webhookAdapterGeneratesSecret, webhookAdapterName, webhookCallLine,
  webhookChecksLabel, webhookErrorCode, webhookErrorMessage, webhookOnlyWhenLabel,
  webhookResultsToLabel, webhookStateLabel
} from '../../orca/app/webhooksApi';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS, BOT_ROW_ICON_BG } from './BotPageHeader';

const URL_KEY_MASK: string = '••••••••';
/** A closed list shows this many calls; 显示全部 reveals the rest the host returned. */
const SHOWN_CALLS: number = 5;

@ComponentV2
export struct BotWebhooksPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};
  /** Puts a draft in the bot's chat: hooks are made and filtered in chat, like Android. */
  @Event onAsk: (ask: string) => void = (ask: string): void => {};

  @Local loading: boolean = true;
  @Local busy: boolean = false;
  @Local revealing: boolean = false;
  @Local errorText: string = '';
  @Local hooks: WebhookSummary[] = [];
  @Local hookOpen: boolean = false;
  @Local opened: WebhookSummary = new WebhookSummary();
  @Local calls: WebhookCall[] = [];
  @Local callsError: string = '';
  @Local showAllCalls: boolean = false;
  @Local secretDraft: string = '';
  /** A generated signing secret, shown once, until the owner leaves the hook's page. */
  @Local shownSecret: string = '';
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
      this.hooks = await listWebhooks(this.service, this.hostId, this.bot.id);
      this.errorText = '';
      if (this.hookOpen) {
        const fresh = this.byId(this.opened.hookId);
        if (fresh === undefined) {
          this.closeHook();
        } else {
          this.opened = fresh;
        }
      }
    } catch (err) {
      this.errorText = webhookErrorMessage(webhookErrorCode(asError(err)));
    }
    this.loading = false;
  }

  private byId(hookId: string): WebhookSummary | undefined {
    for (let i = 0; i < this.hooks.length; i++) {
      if (this.hooks[i].hookId === hookId) {
        return this.hooks[i];
      }
    }
    return undefined;
  }

  /** Every action waits while the hook's computer is unreachable, like Android's `ready`. */
  private ready(): boolean {
    return this.opened.host === 'online' && this.service.isConnected() && !this.busy;
  }

  /** One owner action: a toast for its outcome, and every read again after a change. */
  private async act(send: () => Promise<void>, done: string): Promise<boolean> {
    if (this.busy) {
      return false;
    }
    this.busy = true;
    try {
      await send();
      await this.load();
      if (this.hookOpen) {
        await this.loadCalls(this.opened.hookId);
      }
      if (done.length > 0) {
        promptAction.showToast({ message: done });
      }
      return true;
    } catch (err) {
      promptAction.showToast({ message: webhookErrorMessage(webhookErrorCode(asError(err))) });
      return false;
    } finally {
      this.busy = false;
    }
  }

  private async loadCalls(hookId: string): Promise<void> {
    try {
      this.calls = await readWebhookCalls(this.service, this.hostId, hookId);
      this.callsError = '';
    } catch (err) {
      this.callsError = webhookErrorMessage(webhookErrorCode(asError(err)));
    }
  }

  private openHook(hook: WebhookSummary): void {
    this.opened = hook;
    this.hookOpen = true;
    this.calls = [];
    this.callsError = '';
    this.showAllCalls = false;
    this.shownSecret = '';
    this.secretDraft = '';
    this.loadCalls(hook.hookId);
  }

  private closeHook(): void {
    this.hookOpen = false;
    this.calls = [];
    this.callsError = '';
    this.shownSecret = '';
    this.secretDraft = '';
  }

  /** Copy fetches the key-bearing URL and never shows it. */
  private async copyUrl(): Promise<void> {
    if (this.revealing) {
      return;
    }
    this.revealing = true;
    try {
      const url = await revealWebhookUrl(this.service, this.hostId, this.opened.hookId);
      if (url.length === 0) {
        promptAction.showToast({ message: '没拿到 URL，再试一次。' });
      } else {
        const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, url);
        await pasteboard.getSystemPasteboard().setData(data);
        promptAction.showToast({ message: 'URL 已复制' });
      }
    } catch (err) {
      promptAction.showToast({ message: webhookErrorMessage(webhookErrorCode(asError(err))) });
    }
    this.revealing = false;
  }

  private pause(): void {
    const paused = this.opened.state !== 'paused';
    this.act(async (): Promise<void> => {
      await setWebhookPaused(this.service, this.hostId, this.opened.hookId, paused);
    }, paused ? '已暂停 webhook' : '已恢复 webhook');
  }

  private sample(): void {
    this.act(async (): Promise<void> => {
      await sendWebhookSample(this.service, this.hostId, this.opened.hookId,
        newWebhookOperationId());
    }, '已发一次样本调用');
  }

  private rotateNote(): string {
    const note = '旧 URL 里的密钥会多留一会儿，让在路上的调用还能进；这里选「立刻换」就马上失效。';
    return this.opened.pendingCalls > 0
      ? note + '还有 ' + this.opened.pendingCalls + ' 个排队中的调用会被取消。'
      : note;
  }

  private rotateKey(): void {
    AlertDialog.show({
      title: '换一个密钥？',
      message: this.rotateNote(),
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '立刻换',
        action: (): void => {
          this.act(async (): Promise<void> => {
            await rotateWebhookKey(this.service, this.hostId, this.opened.hookId,
              newWebhookOperationId(), true);
          }, '密钥已换，请重新复制 URL');
        }
      }
    });
  }

  private saveSecret(secret: string, generate: boolean): void {
    if (this.busy) {
      return;
    }
    this.busy = true;
    const adapter = this.opened.adapter.length > 0 ? this.opened.adapter : 'standard';
    setWebhookSecret(this.service, this.hostId, this.opened.hookId, newWebhookOperationId(),
      adapter, secret, generate).then((made: string): void => {
      this.busy = false;
      this.shownSecret = made;
      this.secretDraft = '';
      this.load();
      if (made.length === 0) {
        promptAction.showToast({ message: '签名密钥已保存' });
      }
    }, (err: Error): void => {
      this.busy = false;
      promptAction.showToast({ message: webhookErrorMessage(webhookErrorCode(err)) });
    });
  }

  private remove(): void {
    const deletesAutomation = this.opened.deletesAutomation;
    AlertDialog.show({
      title: deletesAutomation
        ? '删除「' + this.opened.automationName + '」和它的 webhook？'
        : '删除「' + this.opened.automationName + '」的 webhook？',
      message: deletesAutomation
        ? '没有别的触发器来启动这个自动化，所以它和运行记录一起删掉。webhook 的 URL 会失效，排队中的调用会被取消。'
        : '它的 URL 会失效，排队中的调用会被取消。以后再建 webhook 会拿到新 URL。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: deletesAutomation ? '两个都删' : '删除 webhook',
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.act(async (): Promise<void> => {
            await deleteWebhook(this.service, this.hostId, this.opened.hookId);
          }, 'webhook 已删除').then((ok: boolean): void => {
            if (ok) {
              this.closeHook();
            }
          });
        }
      }
    });
  }

  private lastCallLower(hook: WebhookSummary): string {
    return hook.lastCallAt > 0 ? '上次调用 ' + relativeTime(hook.lastCallAt) : '还没有调用';
  }

  private shownCalls(): WebhookCall[] {
    if (this.showAllCalls || this.calls.length <= SHOWN_CALLS) {
      return this.calls;
    }
    const out: WebhookCall[] = [];
    for (let i = 0; i < SHOWN_CALLS; i++) {
      out.push(this.calls[i]);
    }
    return out;
  }

  private adapterLabel(): string {
    return webhookAdapterName(this.opened.adapter.length > 0 ? this.opened.adapter : 'standard');
  }

  @Builder
  divider() {
    Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 14 })
  }

  @Builder
  field(title: string, value: string) {
    Row({ space: 12 }) {
      Text(title)
        .fontSize(14)
        .fontColor($r('app.color.ink'))
      Text(value)
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .layoutWeight(1)
        .textAlign(TextAlign.End)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
  }

  @Builder
  actionButton(label: string, enabled: boolean, primary: boolean, run: () => void) {
    Button(label)
      .height(32)
      .fontSize(12)
      .fontColor(primary ? $r('app.color.on_primary_action') : $r('app.color.ink_soft'))
      .backgroundColor(primary ? $r('app.color.primary_action') : $r('app.color.subtle'))
      .borderRadius(16)
      .enabled(enabled)
      .opacity(enabled ? 1 : 0.5)
      .onClick(run)
  }

  @Builder
  listRow(hook: WebhookSummary) {
    Row({ space: 12 }) {
      Stack() {
        Text('🪝').fontSize(16)
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor(BOT_ROW_ICON_BG)

      Column({ space: 2 }) {
        Text(hook.automationName.length > 0 ? hook.automationName : '没名字的自动化')
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(webhookResultsToLabel(hook.resultsTo) + ' · ' + this.lastCallLower(hook))
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(webhookStateLabel(hook.state))
        .fontSize(12)
        .fontColor($r('app.color.muted'))
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
    .onClick((): void => { this.openHook(hook); })
  }

  @Builder
  callRow(call: WebhookCall, line: WebhookCallLine) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(line.label)
          .fontSize(13)
          .fontColor($r('app.color.ink'))
        if (line.detail.length > 0) {
          Text(line.detail)
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Text(relativeTime(call.kind === 'call' ? call.receivedAt : call.minute))
        .fontSize(11)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 9, bottom: 9 })
  }

  @Builder
  secretBox() {
    Column({ space: 8 }) {
      Text('签名密钥（' + this.adapterLabel() + '）')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      if (this.shownSecret.length > 0) {
        Text(this.shownSecret)
          .fontSize(12)
          .fontColor($r('app.color.ink'))
          .width('100%')
          .padding(10)
          .borderRadius(10)
          .backgroundColor($r('app.color.subtle'))
        Text('只显示这一次，离开本页就看不到了。把它填到 ' + this.adapterLabel()
          + ' 的设置里，再让它发签名。')
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
      } else if (webhookAdapterGeneratesSecret(this.opened.adapter)) {
        Row({ space: 8 }) {
          this.actionButton('生成签名密钥', this.ready(), true, (): void => {
            this.saveSecret('', true);
          })
        }
      } else {
        TextInput({ placeholder: '粘贴 ' + this.adapterLabel() + ' 的签名密钥' })
          .height(40)
          .fontSize(13)
          .borderRadius(12)
          .backgroundColor($r('app.color.subtle'))
          .onChange((value: string): void => { this.secretDraft = value; })
        Row({ space: 8 }) {
          this.actionButton('保存密钥', this.ready() && this.secretDraft.length > 0, true,
            (): void => { this.saveSecret(this.secretDraft, false); })
        }
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 12 })
  }

  @Builder
  hookPage() {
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
        if (this.opened.host !== 'online') {
          Text(this.bot.name + ' 的电脑离线了')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.subtle'))
        }
        if (this.opened.state === 'orphaned') {
          Text('你的 Orca 里已经没有这个自动化了，所以调用不会跑。')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.subtle'))
        }

        // URL, Checks, Starts, Only when, Quotes.
        Column({ space: 0 }) {
          Row({ space: 12 }) {
            Column({ space: 2 }) {
              Text('URL')
                .fontSize(14)
                .fontColor($r('app.color.ink'))
              Text(this.opened.url + '/' + URL_KEY_MASK)
                .fontSize(11)
                .fontColor($r('app.color.muted'))
                .maxLines(2)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            this.actionButton(this.revealing ? '复制中…' : '复制',
              this.ready() && !this.revealing, false, (): void => { this.copyUrl(); })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 11, bottom: 11 })

          this.divider()
          this.field('检查', webhookChecksLabel(this.opened.adapter))
          this.divider()
          this.field('启动', '「' + this.opened.automationName + '」 · '
            + webhookResultsToLabel(this.opened.resultsTo))
          this.divider()

          Row({ space: 12 }) {
            Text('只在')
              .fontSize(14)
              .fontColor($r('app.color.ink'))
            Text(webhookOnlyWhenLabel(this.opened))
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .maxLines(4)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)
              .textAlign(TextAlign.End)
            this.actionButton('在对话里改', true, false, (): void => {
              this.onAsk('改一下「' + this.opened.automationName + '」什么时候跑：');
            })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 11, bottom: 11 })

          if (this.opened.pick.length > 0) {
            this.divider()
            this.field('引用', this.opened.pick.join('、'))
          }
        }
        .width('100%')
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .clip(true)

        Row({ space: 8 }) {
          this.actionButton('发个样本', this.ready() && this.opened.state === 'live', true,
            (): void => { this.sample(); })
          this.actionButton(this.opened.state === 'paused' ? '继续' : '暂停',
            this.ready() && this.opened.state !== 'orphaned', false,
            (): void => { this.pause(); })
          this.actionButton('换密钥', this.ready(), false, (): void => { this.rotateKey(); })
        }
        .width('100%')

        Column({ space: 0 }) {
          this.secretBox()
          this.divider()
          Row() {
            Text('删除 webhook')
              .fontSize(14)
              .fontColor($r('app.color.danger'))
              .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 14, bottom: 14 })
          .enabled(!this.busy)
          .onClick((): void => { this.remove(); })
        }
        .width('100%')
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })
        .clip(true)

        Row({ space: 8 }) {
          Text('最近的调用')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.muted'))
            .layoutWeight(1)
          if (this.calls.length > SHOWN_CALLS) {
            Text(this.showAllCalls ? '收起' : '显示全部')
              .fontSize(12)
              .fontColor($r('app.color.session_accent'))
              .onClick((): void => { this.showAllCalls = !this.showAllCalls; })
          }
        }
        .width('100%')
        .padding({ left: 6, right: 6 })

        if (this.callsError.length > 0) {
          Text(this.callsError)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.error_surface'))
        } else if (this.calls.length === 0) {
          Text('还没有调用。')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.subtle'))
        } else {
          Column({ space: 0 }) {
            ForEach(this.shownCalls(), (call: WebhookCall): void => {
              this.callRow(call, webhookCallLine(call, this.opened.resultsTo))
              this.divider()
            }, (call: WebhookCall): string => call.key())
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
      .padding({ left: 12, right: 12, bottom: 40 })
    }
    .align(Alignment.Top)
    .width('100%')
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  hookList() {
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
            Text('正在读取 webhooks…').fontSize(13).fontColor($r('app.color.muted'))
          }
          .width('100%')
          .padding(16)
        } else {
          Column({ space: 0 }) {
            ForEach(this.hooks, (hook: WebhookSummary): void => {
              this.listRow(hook)
              this.divider()
            }, (hook: WebhookSummary): string => hook.hookId)

            Row({ space: 12 }) {
              Stack() {
                Text('＋').fontSize(16).fontColor($r('app.color.muted'))
              }
              .width(34)
              .height(34)
              .borderRadius(11)
              .backgroundColor(BOT_ROW_ICON_BG)
              Text('在对话里加')
                .fontSize(15)
                .fontColor($r('app.color.ink'))
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 10, bottom: 10 })
            .onClick((): void => { this.onAsk('建一个 webhook，'); })
          }
          .width('100%')
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })
          .clip(true)

          Text('webhook 在对话里创建，筛选条件也在对话里改；这里可以复制地址、发样本、暂停、换密钥、设签名密钥和删除。')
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

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: this.hookOpen ? this.opened.automationName : 'Webhooks',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.busy,
        onBack: (): void => {
          if (this.hookOpen) {
            this.closeHook();
          } else {
            this.onBack();
          }
        },
        onAction: (): void => { this.load(); }
      })

      if (this.hookOpen) {
        this.hookPage()
      } else {
        this.hookList()
      }
    }
    .width('100%')
    .height('100%')
  }
}

function asError(err: Object): Error {
  return err instanceof Error ? err : new Error('');
}
