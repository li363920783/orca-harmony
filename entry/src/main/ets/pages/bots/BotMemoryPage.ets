/** Memory: what the bot remembers, adding and editing facts, and the history with Undo. */
import { promptAction } from '@kit.ArkUI';
import { BotRow, relativeTime } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { readBot } from '../../orca/app/botApi';
import {
  MemoryFactInfo, MemoryRowInfo, editMemory, forgetMemory, parseMemoryFacts, readMemoryHistory,
  readMemoryText, undoMemory
} from '../../orca/app/botSettingsApi';
import { hostErrorCode, hostErrorText, isGone } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

/** One history row in one line: what changed, in the owner's words. */
function changeText(row: MemoryRowInfo): string {
  const added = row.added.length > 0 ? row.added[0].line : '';
  const removed = row.removed.length > 0 ? row.removed[0].line : '';
  if (row.added.length > 1) {
    return '记下 ' + row.added.length + ' 条';
  }
  if (row.removed.length > 1) {
    return '忘掉 ' + row.removed.length + ' 条';
  }
  if (removed.length > 0 && added.length > 0) {
    return '改写：' + removed + ' → ' + added;
  }
  if (added.length > 0) {
    return '记下：' + added;
  }
  if (removed.length > 0) {
    return '忘掉：' + removed;
  }
  return '没有内容变化';
}

function authorText(row: MemoryRowInfo): string {
  if (row.byKind === 'owner') {
    return '你，在设置里';
  }
  if (row.byKind === 'bot') {
    return '机器人自己忘掉';
  }
  if (row.byKind === 'tidy-up') {
    return '整理记忆';
  }
  if (row.byKind === 'undo') {
    return '撤销';
  }
  if (row.byKind === 'kept') {
    return 'Orca 保留';
  }
  const chat = row.chat.length > 0 ? '「' + row.chat + '」' : '一段对话';
  return chat + (row.bySource.length > 0 ? ' · ' + row.bySource : '');
}

@ComponentV2
export struct BotMemoryPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local busy: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local facts: MemoryFactInfo[] = [];
  @Local history: MemoryRowInfo[] = [];
  @Local memoryReadable: boolean = true;
  @Local draft: string = '';
  @Local editorOpen: boolean = false;
  @Local editingFact: MemoryFactInfo = new MemoryFactInfo();
  @Local editingText: string = '';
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
      } else if (config.folderWorkspaceId.length === 0) {
        this.memoryReadable = false;
        this.facts = [];
      } else {
        const text = await readMemoryText(this.service, this.hostId, config.folderWorkspaceId);
        this.facts = parseMemoryFacts(text);
        this.memoryReadable = true;
      }
    } catch (err) {
      this.memoryReadable = false;
      // The folder the host named is gone: say so, and drop what we were showing rather than
      // leave facts on screen that the host no longer holds.
      const code = hostErrorCode(err);
      this.errorText = isGone(code) ? '这个机器人的记忆文件夹已经不在了。' : '读取记忆失败：' + hostErrorText(err);
      if (isGone(code)) {
        this.facts = [];
        this.history = [];
      }
    }
    try {
      this.history = await readMemoryHistory(this.service, this.hostId, this.bot.id);
    } catch (err) {
      this.errorText = '读取历史失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private async add(): Promise<void> {
    const text = this.draft.trim();
    if (this.busy || text.length === 0) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    let failure = '';
    let success = '';
    try {
      const result = await editMemory(this.service, this.hostId, this.bot.id, '', text);
      success = result.alreadyInMemory ? '这条已经在记忆里了。' : '已记下。';
      this.draft = '';
      promptAction.showToast({ message: success });
    } catch (err) {
      failure = '添加失败：' + hostErrorText(err);
    }
    this.busy = false;
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '操作已完成，但刷新记忆失败：' + this.errorText;
    } else {
      this.notice = success;
    }
  }

  private async saveEdit(): Promise<void> {
    const text = this.editingText.trim();
    if (this.busy || text.length === 0) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    let failure = '';
    let success = '';
    try {
      const result = await editMemory(this.service, this.hostId, this.bot.id,
        this.editingFact.text, text);
      success = result.alreadyInMemory ? '这条已经在记忆里了。' : '已保存。';
      this.editorOpen = false;
      promptAction.showToast({ message: success });
    } catch (err) {
      failure = '保存失败：' + hostErrorText(err);
    }
    this.busy = false;
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '操作已完成，但刷新记忆失败：' + this.errorText;
    } else {
      this.notice = success;
    }
  }

  private async forget(fact: MemoryFactInfo): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    let failure = '';
    let success = '';
    try {
      await forgetMemory(this.service, this.hostId, this.bot.id, fact.text);
      success = '已忘记这一条。';
      this.editorOpen = false;
      promptAction.showToast({ message: success });
    } catch (err) {
      failure = '忘记失败：' + hostErrorText(err);
    }
    this.busy = false;
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '操作已完成，但刷新记忆失败：' + this.errorText;
    } else {
      this.notice = success;
    }
  }

  private async undo(row: MemoryRowInfo): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    let failure = '';
    let success = '';
    try {
      await undoMemory(this.service, this.hostId, this.bot.id, row.id);
      success = '已撤销这次改动。';
      promptAction.showToast({ message: success });
    } catch (err) {
      failure = '撤销失败：' + hostErrorText(err);
    }
    this.busy = false;
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '操作已完成，但刷新记忆失败：' + this.errorText;
    } else {
      this.notice = success;
    }
  }

  private openEditor(fact: MemoryFactInfo): void {
    this.editingFact = fact;
    this.editingText = fact.text;
    this.editorOpen = true;
  }

  @Builder
  sectionHeader(title: string) {
    Text(title)
      .fontSize(12)
      .fontColor($r('app.color.muted'))
      .width('100%')
      .padding({ left: 4 })
  }

  @Builder
  factRow(fact: MemoryFactInfo) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(fact.text)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .width('100%')
        if (fact.date.length > 0 || fact.source.length > 0) {
          Text((fact.date.length > 0 ? fact.date : '') + (fact.source.length > 0
            ? (fact.date.length > 0 ? ' · ' : '') + '来自 ' + fact.source : ''))
            .fontSize(10)
            .fontColor($r('app.color.faint'))
            .width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(13)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 11, bottom: 11 })
    .onClick((): void => { this.openEditor(fact); })
  }

  @Builder
  historyRowView(row: MemoryRowInfo) {
    Column({ space: 3 }) {
      Row({ space: 8 }) {
        Text(changeText(row))
          .fontSize(13)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(3)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (row.undoable) {
          Text('撤销')
            .fontSize(12)
            .fontColor($r('app.color.primary_action'))
            .padding({ left: 8, top: 2, bottom: 2 })
            .onClick((): void => { this.undo(row); })
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)
      Text(authorText(row) + ' · ' + relativeTime(row.at))
        .fontSize(10)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 10, bottom: 10 })
  }

  @Builder
  editorSheet() {
    Column({ space: 10 }) {
      Text('修改这条记忆')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
      TextArea({ text: this.editingText })
        .width('100%')
        .constraintSize({ minHeight: 120 })
        .fontSize(14)
        .backgroundColor($r('app.color.subtle'))
        .borderRadius(12)
        .onChange((value: string): void => { this.editingText = value; })
      Row({ space: 10 }) {
        Button('忘记这条')
          .height(42)
          .layoutWeight(1)
          .fontSize(14)
          .fontColor($r('app.color.danger'))
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(13)
          .enabled(!this.busy)
          .onClick((): void => { this.forget(this.editingFact); })
        Button('保存')
          .height(42)
          .layoutWeight(1)
          .fontSize(14)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(13)
          .enabled(!this.busy && this.editingText.trim().length > 0)
          .onClick((): void => { this.saveEdit(); })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 16, bottom: 28 })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '记忆',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.loading,
        actionEnabled: !this.loading,
        onBack: this.onBack,
        onAction: (): void => { this.load(); }
      })

      Scroll() {
        Column({ space: 10 }) {
          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.error_surface'))
          }
          if (this.notice.length > 0) {
            Text(this.notice)
              .fontSize(12)
              .fontColor($r('app.color.notice_success'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.subtle'))
          }

          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取记忆…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            this.sectionHeader('告诉它一件事')
            Row({ space: 8 }) {
              TextInput({ text: this.draft, placeholder: '一句话，比如：我喜欢周三下午开会' })
                .layoutWeight(1)
                .height(42)
                .fontSize(14)
                .backgroundColor($r('app.color.subtle'))
                .borderRadius(12)
                .onChange((value: string): void => { this.draft = value; })
              Button('记下')
                .height(42)
                .fontSize(14)
                .fontColor($r('app.color.on_primary_action'))
                .backgroundColor($r('app.color.primary_action'))
                .borderRadius(12)
                .enabled(!this.busy && this.draft.trim().length > 0)
                .opacity(this.draft.trim().length > 0 ? 1 : 0.5)
                .onClick((): void => { this.add(); })
            }
            .width('100%')

            this.sectionHeader('它记得的事 · ' + this.facts.length)
            if (!this.memoryReadable) {
              Text('读不到它的 MEMORY.md；历史照样可以看和撤销。')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
                .padding(14)
                .borderRadius(14)
                .backgroundColor($r('app.color.subtle'))
            } else if (this.facts.length === 0) {
              Text('它还什么都没记。')
                .fontSize(13)
                .fontColor($r('app.color.muted'))
                .width('100%')
                .padding(14)
                .borderRadius(14)
                .backgroundColor($r('app.color.subtle'))
            } else {
              Column({ space: 0 }) {
                ForEach(this.facts, (fact: MemoryFactInfo): void => {
                  this.factRow(fact)
                  Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 16 })
                }, (fact: MemoryFactInfo): string => 'fact|' + fact.text)
              }
              .width('100%')
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .clip(true)
            }

            this.sectionHeader('历史 · ' + this.history.length)
            if (this.history.length === 0) {
              Text('还没有改动记录。')
                .fontSize(13)
                .fontColor($r('app.color.muted'))
                .width('100%')
                .padding(14)
                .borderRadius(14)
                .backgroundColor($r('app.color.subtle'))
            } else {
              Column({ space: 0 }) {
                ForEach(this.history, (row: MemoryRowInfo): void => {
                  this.historyRowView(row)
                  Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 16 })
                }, (row: MemoryRowInfo): string => 'history|' + row.id)
              }
              .width('100%')
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .clip(true)
            }

            Text('历史保留 90 天。含密钥的行不能撤销。')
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
    .bindSheet($$this.editorOpen, this.editorSheet(), {
      height: 420,
      dragBar: true,
      backgroundColor: $r('app.color.dialog')
    })
  }
}
