/** Agent history: recent AI Vault transcripts, full-text search, and copy-only resume/hand-off data. */
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService, HostOption } from '../../orca/app/ConnectionService';
import {
  displaySummary, displayTitle, displayWhere, HistoryHandoffInfo, HistoryResumeInfo,
  HistorySearchResult, HistorySessionInfo, historyAgentLabel, historyStatusText,
  prepareHistoryHandoff, prepareHistoryResume, readHistorySessions, readHistoryStatus,
  SEARCH_KIND_RESULTS, searchHistorySessions, searchUnavailableText
} from '../../orca/app/historyApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { relativeTime } from '../../orca/app/WorkspaceModels';
import { copyText } from '../chat/ChatTheme';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';
const SEARCH_DEBOUNCE_MS: number = 300;

@ComponentV2
export struct AgentHistoryPage {
  @Param service: ConnectionService = new ConnectionService();
  /** Empty is the paired desktop; a `runtime:` id routes reads to that server. */
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  /** The computer the list is read from; starts at `hostId` and follows the chips. */
  @Local host: string = '';
  /** Every computer this phone can read: the paired desktop, paired hosts, relayed servers. */
  @Local hosts: HostOption[] = [];
  @Local loading: boolean = true;
  @Local errorText: string = '';
  /** The index's own state line; empty when the host does not answer `searchStatus`. */
  @Local noticeText: string = '';
  @Local sessions: HistorySessionInfo[] = [];
  @Local query: string = '';
  @Local searching: boolean = false;
  @Local searchResult: HistorySearchResult | undefined = undefined;
  @Local detail: HistorySessionInfo | undefined = undefined;
  @Local showDetail: boolean = false;
  @Local detailBusy: boolean = false;
  @Local detailError: string = '';
  @Local summaryExpanded: boolean = false;
  @Local resumeInfo: HistoryResumeInfo | undefined = undefined;
  @Local handoffInfo: HistoryHandoffInfo | undefined = undefined;
  @Local handoffFull: boolean = false;
  @Local insets: WindowInsets = windowInsets();

  private searchTimer: number = -1;
  private searchSeq: number = 0;
  private loadSeq: number = 0;

  aboutToAppear(): void {
    this.host = this.hostId;
    this.hosts = this.service.readableHosts();
    this.load();
  }

  aboutToDisappear(): void {
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  /** Chips pick the computer; a slow answer for the previous one must not land on this list. */
  private pickHost(hostId: string): void {
    if (hostId === this.host) {
      return;
    }
    this.host = hostId;
    this.query = '';
    this.searchResult = undefined;
    this.showDetail = false;
    this.load();
  }

  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开，无法读取历史会话';
      return;
    }
    const seq = this.loadSeq + 1;
    this.loadSeq = seq;
    this.loading = true;
    this.errorText = '';
    this.sessions = [];
    try {
      const status = await readHistoryStatus(this.service, this.host);
      if (seq === this.loadSeq) {
        this.noticeText = historyStatusText(status);
      }
    } catch (err) {
      // A host without the search surface still lists sessions.
      if (seq === this.loadSeq) {
        this.noticeText = '';
      }
      hilog.info(DOMAIN, TAG, 'aiVault.searchStatus unavailable');
    }
    try {
      const sessions = await readHistorySessions(this.service, this.host);
      if (seq === this.loadSeq) {
        this.sessions = sessions;
      }
    } catch (err) {
      if (seq === this.loadSeq) {
        this.errorText = '读取历史会话失败：'
          + hostErrorText(err);
      }
      hilog.error(DOMAIN, TAG, 'aiVault.listSessions failed');
    }
    if (seq === this.loadSeq) {
      this.loading = false;
    }
  }

  // ---- search ----

  private onQueryChanged(value: string): void {
    this.query = value;
    if (this.searchTimer >= 0) {
      clearTimeout(this.searchTimer);
      this.searchTimer = -1;
    }
    const trimmed = value.trim();
    if (trimmed.length === 0) {
      this.searchResult = undefined;
      this.searching = false;
      return;
    }
    this.searchTimer = setTimeout((): void => {
      this.searchTimer = -1;
      this.runSearch(trimmed);
    }, SEARCH_DEBOUNCE_MS);
  }

  private async runSearch(query: string): Promise<void> {
    if (!this.service.isConnected()) {
      this.searching = false;
      return;
    }
    const seq = this.searchSeq + 1;
    this.searchSeq = seq;
    this.searching = true;
    try {
      const result = await searchHistorySessions(this.service, this.host, query);
      if (seq === this.searchSeq) {
        this.searchResult = result;
      }
    } catch (err) {
      if (seq === this.searchSeq) {
        const failed = new HistorySearchResult();
        failed.kind = 'error';
        this.searchResult = failed;
        hilog.error(DOMAIN, TAG, 'aiVault.searchSessions failed');
      }
    }
    if (seq === this.searchSeq) {
      this.searching = false;
    }
  }

  /** A hit that the loaded list also holds borrows the full row, so resume/hand-off work. */
  private fullRow(hit: HistorySessionInfo): HistorySessionInfo {
    for (let i = 0; i < this.sessions.length; i++) {
      const row = this.sessions[i];
      if (row.sessionId.length > 0 && row.sessionId === hit.sessionId
        && row.agent === hit.agent) {
        return row;
      }
    }
    return hit;
  }

  private visibleRows(): HistorySessionInfo[] {
    if (this.query.trim().length === 0) {
      return this.sessions;
    }
    const result = this.searchResult;
    if (result === undefined || result.kind !== SEARCH_KIND_RESULTS) {
      return [];
    }
    const out: HistorySessionInfo[] = [];
    for (let i = 0; i < result.hits.length; i++) {
      out.push(this.fullRow(result.hits[i]));
    }
    return out;
  }

  // ---- detail ----

  private openDetail(row: HistorySessionInfo): void {
    this.detail = row;
    this.detailError = '';
    this.detailBusy = false;
    this.resumeInfo = undefined;
    this.handoffInfo = undefined;
    this.summaryExpanded = false;
    this.handoffFull = false;
    this.showDetail = true;
  }

  private async prepareResume(): Promise<void> {
    const row = this.detail;
    if (row === undefined || this.detailBusy) {
      return;
    }
    if (row.filePath.length === 0) {
      this.detailError = '该结果来自全文搜索，没有可接续的文件路径；请清空搜索后从最近会话中选择。';
      return;
    }
    this.detailBusy = true;
    this.detailError = '';
    try {
      this.resumeInfo = await prepareHistoryResume(this.service, this.host, row);
    } catch (err) {
      this.detailError = '准备接续失败：' + hostErrorText(err);
    }
    this.detailBusy = false;
  }

  private async prepareHandoff(): Promise<void> {
    const row = this.detail;
    if (row === undefined || this.detailBusy) {
      return;
    }
    if (row.filePath.length === 0) {
      this.detailError = '该结果来自全文搜索，没有可交接的文件路径；请清空搜索后从最近会话中选择。';
      return;
    }
    this.detailBusy = true;
    this.detailError = '';
    try {
      const info = await prepareHistoryHandoff(this.service, this.host, row);
      this.handoffInfo = info;
      this.handoffFull = info.focused.length === 0 && info.full.length > 0;
    } catch (err) {
      this.detailError = '生成交接提示词失败：'
        + hostErrorText(err);
    }
    this.detailBusy = false;
  }

  private resumeNote(): string {
    const info = this.resumeInfo;
    if (info === undefined) {
      return '';
    }
    const parts: string[] = ['已确认这条会话可以在电脑上接续。'];
    if (info.useRealCodexHome) {
      parts.push('使用系统默认 Codex home。');
    } else if (info.substituteCodexHome.length > 0) {
      parts.push('Codex home 已切换到 ' + info.substituteCodexHome + '。');
    }
    if (info.forkedAgent.length > 0) {
      parts.push('会作为 ' + historyAgentLabel(info.forkedAgent) + ' 的新副本打开。');
    }
    return parts.join(' ');
  }

  private handoffText(): string {
    const info = this.handoffInfo;
    if (info === undefined) {
      return '';
    }
    return this.handoffFull ? info.full : info.focused;
  }

  private searchUnavailable(): boolean {
    const result = this.searchResult;
    return result !== undefined && result.kind === 'unavailable';
  }

  private searchReason(): string {
    const result = this.searchResult;
    return result !== undefined ? result.reason : '';
  }

  @Builder
  codeBox(text: string) {
    Column({ space: 8 }) {
      Text(text)
        .fontSize(11.5)
        .lineHeight(17)
        .fontColor($r('app.color.ink_soft'))
        .width('100%')
      Row() {
        Blank()
        Text('复制')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.session_accent_text'))
          .onClick((): void => { copyText(text, this.getUIContext()); })
      }
      .width('100%')
    }
    .width('100%')
    .padding(12)
    .borderRadius(14)
    .backgroundColor($r('app.color.code_surface'))
    .border({ width: 1, color: $r('app.color.code_border') })
  }

  @Builder
  detailSheet() {
    Column() {
      if (this.detail === undefined) {
        Row().height(20)
      } else {
        Column({ space: 4 }) {
          Row({ space: 7 }) {
            Stack() {
              Text(historyAgentLabel(this.detail.agent).substring(0, 1))
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor($r('app.color.session_accent_text'))
            }
            .width(28)
            .height(28)
            .borderRadius(9)
            .backgroundColor($r('app.color.subtle'))
            Text(historyAgentLabel(this.detail.agent))
              .fontSize(11)
              .fontColor($r('app.color.muted'))
            Text(displayWhere(this.detail))
              .fontSize(11)
              .fontColor($r('app.color.faint'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(relativeTime(this.detail.updatedAt))
              .fontSize(10.5)
              .fontColor($r('app.color.faint'))
          }
          .width('100%')
          Text(displayTitle(this.detail))
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .width('100%')
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding({ left: 18, right: 18, top: 4, bottom: 10 })

        Scroll() {
          Column({ space: 12 }) {
            Column({ space: 4 }) {
              Text('会话摘要')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.muted'))
                .width('100%')
              Text(displaySummary(this.detail).length > 0 ? displaySummary(this.detail)
                : '这条会话没有可预览的消息。')
                .fontSize(13)
                .lineHeight(19)
                .fontColor($r('app.color.ink_soft'))
                .width('100%')
                .maxLines(this.summaryExpanded ? 16 : 4)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              if (displaySummary(this.detail).length > 160) {
                Text(this.summaryExpanded ? '收起' : '展开全文')
                  .fontSize(11.5)
                  .fontColor($r('app.color.session_accent_text'))
                  .onClick((): void => { this.summaryExpanded = !this.summaryExpanded; })
              }
              Text(this.detail.messageCount + ' 条消息')
                .fontSize(10.5)
                .fontColor($r('app.color.faint'))
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            Divider().strokeWidth(1).color($r('app.color.divider'))

            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text('接续此会话')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink'))
                  .layoutWeight(1)
                if (this.detailBusy) {
                  LoadingProgress().width(18).height(18).color($r('app.color.muted'))
                } else {
                  Text('准备')
                    .fontSize(12.5)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.session_accent_text'))
                    .onClick((): void => { this.prepareResume(); })
                }
              }
              .width('100%')
              Text(this.detail.resumeCommand.length > 0
                ? '电脑端为这条会话准备的接续命令：'
                : '电脑端没有给出这条会话的接续命令。')
                .fontSize(11)
                .fontColor($r('app.color.faint'))
                .width('100%')
              if (this.detail.resumeCommand.length > 0) {
                this.codeBox(this.detail.resumeCommand)
              }
              if (this.resumeNote().length > 0) {
                Text(this.resumeNote())
                  .fontSize(11.5)
                  .lineHeight(17)
                  .fontColor($r('app.color.muted'))
                  .width('100%')
              }
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            Divider().strokeWidth(1).color($r('app.color.divider'))

            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text('交接提示词')
                  .fontSize(14)
                  .fontWeight(FontWeight.Medium)
                  .fontColor($r('app.color.ink'))
                  .layoutWeight(1)
                if (this.detailBusy) {
                  LoadingProgress().width(18).height(18).color($r('app.color.muted'))
                } else {
                  Text(this.handoffInfo === undefined ? '生成' : '重新生成')
                    .fontSize(12.5)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('app.color.session_accent_text'))
                    .onClick((): void => { this.prepareHandoff(); })
                }
              }
              .width('100%')
              Text('交给新的 Agent 时，把这段提示词粘贴到它的会话里。')
                .fontSize(11)
                .fontColor($r('app.color.faint'))
                .width('100%')
              if (this.handoffInfo !== undefined) {
                if (this.handoffInfo.full.length > 0 && this.handoffInfo.focused.length > 0) {
                  Row({ space: 8 }) {
                    Button('最新状态')
                      .height(30)
                      .padding({ left: 12, right: 12 })
                      .fontSize(11.5)
                      .fontColor(this.handoffFull ? $r('app.color.ink') : $r('app.color.muted'))
                      .backgroundColor(this.handoffFull ? $r('app.color.subtle') : Color.Transparent)
                      .borderRadius(15)
                      .onClick((): void => { this.handoffFull = false; })
                    Button('完整记录')
                      .height(30)
                      .padding({ left: 12, right: 12 })
                      .fontSize(11.5)
                      .fontColor(this.handoffFull ? $r('app.color.ink') : $r('app.color.muted'))
                      .backgroundColor(this.handoffFull ? $r('app.color.subtle') : Color.Transparent)
                      .borderRadius(15)
                      .onClick((): void => { this.handoffFull = true; })
                  }
                  .width('100%')
                }
                if (this.handoffText().length > 0) {
                  this.codeBox(this.handoffText())
                } else {
                  Text('这台电脑没有为这条会话生成可用的提示词。')
                    .fontSize(11.5)
                    .fontColor($r('app.color.muted'))
                }
              }
            }
            .alignItems(HorizontalAlign.Start)
            .width('100%')

            if (this.detailError.length > 0) {
              Text(this.detailError)
                .fontSize(11.5)
                .lineHeight(17)
                .fontColor($r('app.color.error_text'))
                .width('100%')
                .padding(10)
                .borderRadius(12)
                .backgroundColor($r('app.color.error_surface'))
            }

            Text('本端只展示接续命令与提示词，不会自己启动会话；请在电脑上的 Orca 里接续或交接。')
              .fontSize(10.5)
              .lineHeight(16)
              .fontColor($r('app.color.faint'))
              .width('100%')
          }
          .width('100%')
          .padding({ left: 18, right: 18, bottom: 28 })
        }
        .align(Alignment.Top)
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
      }
    }
    .width('100%')
    .height('100%')
  }

  // ---- list ----

  @Builder
  sessionRow(row: HistorySessionInfo) {
    Row({ space: 12 }) {
      Stack() {
        Text(historyAgentLabel(row.agent).substring(0, 1))
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.session_accent_text'))
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundColor($r('app.color.subtle'))

      Column({ space: 3 }) {
        Text(displayTitle(row))
          .fontSize(14.5)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .width('100%')
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Row({ space: 5 }) {
          Text(historyAgentLabel(row.agent))
            .fontSize(10.5)
            .fontColor($r('app.color.muted'))
          if (displayWhere(row).length > 0) {
            Text('·')
              .fontSize(10.5)
              .fontColor($r('app.color.faint'))
            Text(displayWhere(row))
              .fontSize(10.5)
              .fontColor($r('app.color.faint'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
        }
        .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(relativeTime(row.updatedAt))
        .fontSize(10)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 11, bottom: 11 })
    .onClick((): void => { this.openDetail(row); })
  }

  @Builder
  emptyState() {
    Column({ space: 8 }) {
      if (this.query.trim().length > 0) {
        if (this.searchUnavailable()) {
          Text('无法搜索')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text(searchUnavailableText(this.searchReason()))
            .fontSize(12)
            .lineHeight(18)
            .fontColor($r('app.color.muted'))
            .width('100%')
          Text('最近会话仍可清空搜索后浏览。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
        } else if (this.searching) {
          Row({ space: 10 }) {
            LoadingProgress().width(22).height(22).color($r('app.color.muted'))
            Text('正在搜索…').fontSize(13).fontColor($r('app.color.muted'))
          }
        } else {
          Text('没有找到匹配的历史会话')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
          Text('换个关键词，或清空搜索查看最近会话。')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
        }
      } else {
        Text('还没有历史会话')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
        Text('在电脑上的 Orca 里跑过 Agent 后，这里会列出最近会话；索引建好后还能全文搜索。')
          .fontSize(12)
          .lineHeight(18)
          .fontColor($r('app.color.muted'))
          .width('100%')
        if (this.noticeText.length > 0) {
          Text(this.noticeText)
            .fontSize(11)
            .lineHeight(17)
            .fontColor($r('app.color.faint'))
            .width('100%')
        }
      }
    }
    .alignItems(this.query.trim().length > 0 && this.searching ? HorizontalAlign.Center
      : HorizontalAlign.Start)
    .width('100%')
    .padding(18)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  listView() {
    Column() {
      BotPageHeader({
        title: '历史会话',
        topInset: this.topInset(),
        actionLabel: '刷新',
        actionBusy: this.loading || this.searching,
        actionEnabled: !this.loading,
        onBack: this.onBack,
        onAction: (): void => {
          if (this.query.trim().length > 0) {
            this.runSearch(this.query.trim());
          } else {
            this.load();
          }
        }
      })

      Column() {
        if (this.hosts.length > 1) {
          Scroll() {
            Row({ space: 8 }) {
              ForEach(this.hosts, (item: HostOption): void => {
                Text(item.label)
                  .fontSize(12)
                  .fontWeight(item.hostId === this.host ? FontWeight.Medium : FontWeight.Normal)
                  .fontColor(item.hostId === this.host ? $r('app.color.ink') : $r('app.color.muted'))
                  .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                  .borderRadius(16)
                  .backgroundColor(item.hostId === this.host ? $r('app.color.subtle') : Color.Transparent)
                  .border({ width: 1, color: $r('app.color.card_border') })
                  .onClick((): void => { this.pickHost(item.hostId); })
              }, (item: HostOption): string => 'host|' + item.hostId)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
          .align(Alignment.Start)
          .margin({ bottom: 8 })
        }
        Search({ value: this.query, placeholder: '搜索历史会话' })
          .width('100%')
          .height(40)
          .fontColor($r('app.color.ink'))
          .placeholderColor($r('app.color.faint'))
          .textFont({ size: 14 })
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(20)
          .onChange((value: string): void => { this.onQueryChanged(value); })
          .onSubmit((value: string): void => {
            if (this.searchTimer >= 0) {
              clearTimeout(this.searchTimer);
              this.searchTimer = -1;
            }
            if (value.trim().length > 0) {
              this.runSearch(value.trim());
            }
          })
        if (this.noticeText.length > 0) {
          Text(this.noticeText)
            .fontSize(11)
            .lineHeight(16)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .margin({ top: 6 })
        }
      }
      .width('100%')
      .padding({ left: 14, right: 14, top: 4, bottom: 8 })

      Scroll() {
        Column({ space: 12 }) {
          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .lineHeight(18)
              .fontColor($r('app.color.error_text'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.error_surface'))
          }
          if (this.loading && this.sessions.length === 0) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取历史会话…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.visibleRows().length === 0) {
            this.emptyState()
          } else {
            Column({ space: 0 }) {
              ForEach(this.visibleRows(), (row: HistorySessionInfo): void => {
                this.sessionRow(row)
                Divider()
                  .strokeWidth(1)
                  .color($r('app.color.divider'))
                  .margin({ left: 60 })
              }, (row: HistorySessionInfo): string => 'h|' + row.agent + '|' + row.sessionId
                + '|' + row.filePath + '|' + row.updatedAt)
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)
            if (this.query.trim().length > 0) {
              Text('搜索结果来自全文索引；点开后可查看摘要，能接续的会话会显示命令。')
                .fontSize(11)
                .fontColor($r('app.color.faint'))
                .width('100%')
                .padding({ left: 4 })
            }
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

  build() {
    Column() {
      this.listView()
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.showDetail, this.detailSheet(), {
      height: 560,
      dragBar: true,
      showClose: true,
      backgroundColor: $r('app.color.dialog'),
      onDisappear: (): void => {
        this.showDetail = false;
        this.detail = undefined;
      }
    })
  }
}