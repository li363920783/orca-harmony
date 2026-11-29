import { common } from '@kit.AbilityKit';
import { curves, uiMaterial } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { HdsNavigation, HdsNavigationTitleMode, HdsTabs, ScrollEffectType, hdsMaterial } from '@kit.UIDesignKit';
import { AgentSession, ConnectResult, ConnectionService, RepoInfo, TerminalInfo, WorkspaceRow } from '../orca/app/ConnectionService';
import { OfferStore } from '../orca/platform/OfferStore';
import { Haptics } from '../orca/platform/Haptics';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, OrcaBackdrop, SPRING, SPRING_SOFT } from '../orca/ui/Chrome';
import { WorkspaceDetail } from './WorkspaceDetail';
import { TerminalPage } from './TerminalPage';
import { ChatPage } from './ChatPage';
import { FilesPage } from './FilesPage';
import { FilePreviewPage } from './FilePreviewPage';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

const STATUS_IDLE: number = 0;
const STATUS_CONNECTING: number = 1;
const STATUS_CONNECTED: number = 2;
const STATUS_ERROR: number = 3;

const RETRY_DELAYS: number[] = [0, 1200, 2500, 4000, 7000, 10000];

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout((): void => { resolve(); }, ms);
  });
}

@Entry
@ComponentV2
struct Index {
  @Local input: string = '';
  @Local status: number = STATUS_IDLE;
  @Local restoring: boolean = true;
  @Local errorText: string = '';
  @Local retryNote: string = '';
  @Local runtimeId: string = '';
  @Local endpoint: string = '';
  @Local rows: WorkspaceRow[] = [];
  @Local repos: RepoInfo[] = [];
  @Local revealed: boolean = false;
  @Local pressedIndex: number = -1;
  @Local connectPressed: boolean = false;
  @Local activeTab: number = 0;
  @Local refreshing: boolean = false;
  @Local showCreate: boolean = false;
  @Local newName: string = '';
  @Local repoIndex: number = 0;
  @Local creating: boolean = false;

  @Local selected: WorkspaceRow = new WorkspaceRow();
  @Local detailSessions: AgentSession[] = [];
  @Local detailTerminals: TerminalInfo[] = [];
  @Local detailLoading: boolean = false;
  @Local detailError: string = '';
  @Local selectedTerminal: TerminalInfo = new TerminalInfo();
  @Local selectedChat: AgentSession = new AgentSession();
  @Local previewPath: string = '';
  @Local previewName: string = '';

  private paths: NavPathStack = new NavPathStack();
  private service: ConnectionService = new ConnectionService();
  private store: OfferStore | undefined = undefined;
  private scroller: Scroller = new Scroller();
  private savedLink: string = '';
  private wantConnection: boolean = false;
  private dropCount: number = 0;

  aboutToAppear(): void {
    // Recorded so the report can say whether this device actually renders immersive material.
    hilog.info(DOMAIN, TAG, 'uiMaterial supported=%{public}s level=%{public}d',
      uiMaterial.isImmersiveMaterialSupported() ? 'true' : 'false', uiMaterial.getGlobalMaterialLevel());
    const ctx: common.UIAbilityContext = this.getUIContext().getHostContext() as common.UIAbilityContext;
    this.store = new OfferStore(ctx);
    this.service.onDrop = (): void => { this.handleDrop(); };
    this.restore();
  }

  aboutToDisappear(): void {
    this.wantConnection = false;
    this.service.close();
  }

  private async restore(): Promise<void> {
    let saved: string = '';
    if (this.store !== undefined) {
      saved = await this.store.load();
    }
    this.restoring = false;
    if (saved.length > 0) {
      this.input = saved;
      this.savedLink = saved;
      this.wantConnection = true;
      await this.connectWithRetry(saved);
    }
  }

  /** Bounded backoff; a drop or a cold start both land here. */
  private async connectWithRetry(link: string): Promise<void> {
    this.savedLink = link;
    let lastError: string = '';
    for (let attempt = 0; attempt < RETRY_DELAYS.length; attempt++) {
      if (!this.wantConnection) {
        return;
      }
      if (RETRY_DELAYS[attempt] > 0) {
        this.retryNote = '第 ' + attempt + ' 次连接失败，' + Math.round(RETRY_DELAYS[attempt] / 1000) + ' 秒后自动重试…';
        this.status = STATUS_CONNECTING;
        await sleep(RETRY_DELAYS[attempt]);
        if (!this.wantConnection) {
          return;
        }
      }
      this.status = STATUS_CONNECTING;
      try {
        const result: ConnectResult = await this.service.connect(link);
        this.applyResult(result);
        this.retryNote = '';
        this.status = STATUS_CONNECTED;
        this.revealed = false;
        setTimeout((): void => { this.revealed = true; }, 40);
        Haptics.success();
        hilog.info(DOMAIN, TAG, 'render: %{public}d workspaces', result.rows.length);
        return;
      } catch (err) {
        lastError = err instanceof Error ? err.message : '连接失败';
        hilog.error(DOMAIN, TAG, 'connect attempt %{public}d failed: %{public}s', attempt + 1, lastError);
        this.errorText = lastError;
      }
    }
    this.status = STATUS_ERROR;
    this.retryNote = '多次自动重连失败，请检查桌面端是否在运行';
  }

  private applyResult(result: ConnectResult): void {
    this.runtimeId = result.runtimeId;
    this.endpoint = result.endpoint;
    this.rows = result.rows;
    this.repos = result.repos;
    this.errorText = '';
  }

  private handleDrop(): void {
    if (!this.wantConnection) {
      return;
    }
    this.dropCount++;
    hilog.warn(DOMAIN, TAG, 'connection dropped, reconnecting (%{public}d)', this.dropCount);
    this.paths.clear();
    this.status = STATUS_CONNECTING;
    this.retryNote = '连接中断，正在自动重连…';
    this.detailLoading = false;
    Haptics.soft();
    this.connectWithRetry(this.savedLink);
  }

  private async manualConnect(): Promise<void> {
    const trimmed: string = this.input.trim();
    if (trimmed.length === 0) {
      this.errorText = '请粘贴 orca://pair?code=... 配对链接';
      this.status = STATUS_ERROR;
      return;
    }
    this.wantConnection = true;
    this.errorText = '';
    await this.connectWithRetry(trimmed);
    if (this.status === STATUS_CONNECTED && this.store !== undefined) {
      await this.store.save(trimmed);
    }
  }

  private async retryNow(): Promise<void> {
    if (this.savedLink.length === 0) {
      return;
    }
    this.wantConnection = true;
    this.errorText = '';
    await this.connectWithRetry(this.savedLink);
  }

  private async doRefresh(): Promise<void> {
    if (!this.service.isConnected()) {
      this.refreshing = false;
      return;
    }
    try {
      this.rows = await this.service.refresh();
      Haptics.soft();
    } catch (err) {
      this.errorText = '刷新失败';
    }
    this.refreshing = false;
  }

  private async openWorkspace(row: WorkspaceRow): Promise<void> {
    this.selected = row;
    this.detailSessions = [];
    this.detailTerminals = [];
    this.detailError = '';
    this.detailLoading = true;
    this.paths.pushPath({ name: 'workspace' });
    try {
      this.detailSessions = await this.service.listSessions(row.id);
      this.detailTerminals = await this.service.listTerminals(row.id);
    } catch (err) {
      this.detailError = '读取会话失败：' + (err instanceof Error ? err.message : '未知错误');
    }
    this.detailLoading = false;
  }

  private openTerminal(terminal: TerminalInfo): void {
    this.selectedTerminal = terminal;
    this.paths.pushPath({ name: 'terminal' });
  }

  private openChat(session: AgentSession): void {
    this.selectedChat = session;
    this.paths.pushPath({ name: 'chat' });
  }

  private openFiles(): void {
    this.paths.pushPath({ name: 'files' });
  }

  private openFile(relativePath: string, name: string): void {
    this.previewPath = relativePath;
    this.previewName = name;
    this.paths.pushPath({ name: 'preview' });
  }

  private async deleteSelected(): Promise<void> {
    try {
      await this.service.deleteWorkspace(this.selected.id);
      Haptics.success();
      this.paths.pop();
      this.rows = await this.service.refresh();
    } catch (err) {
      this.detailError = '删除失败：' + (err instanceof Error ? err.message : '未知错误');
      hilog.error(DOMAIN, TAG, 'worktree.rm failed');
    }
  }

  private async createWorkspace(): Promise<void> {
    if (this.creating || this.repos.length === 0) {
      return;
    }
    this.creating = true;
    try {
      const repo = this.repos[this.repoIndex];
      await this.service.createWorkspace(repo.id, this.newName.trim());
      this.showCreate = false;
      this.newName = '';
      this.rows = await this.service.refresh();
      Haptics.success();
    } catch (err) {
      this.errorText = '新建失败：' + (err instanceof Error ? err.message : '未知错误');
      hilog.error(DOMAIN, TAG, 'worktree.create failed');
    }
    this.creating = false;
  }

  private async disconnect(clearSaved: boolean): Promise<void> {
    Haptics.soft();
    this.wantConnection = false;
    this.service.close();
    if (clearSaved && this.store !== undefined) {
      await this.store.clear();
    }
    if (clearSaved) {
      this.input = '';
      this.savedLink = '';
    } else {
      this.input = this.savedLink;
    }
    this.revealed = false;
    this.rows = [];
    this.repos = [];
    this.runtimeId = '';
    this.endpoint = '';
    this.errorText = '';
    this.retryNote = '';
    this.status = STATUS_IDLE;
    this.paths.clear();
    this.detailLoading = false;
  }

  private statusText(): string {
    if (this.status === STATUS_CONNECTING) {
      return this.retryNote.length > 0 ? this.retryNote : '正在连接…';
    }
    if (this.status === STATUS_CONNECTED) {
      return '已连接 · ' + this.rows.length + ' 个工作区';
    }
    if (this.status === STATUS_ERROR) {
      return '连接失败';
    }
    return '未连接';
  }

  private statusColor(): ResourceColor {
    if (this.status === STATUS_CONNECTED) {
      return $r('app.color.running');
    }
    if (this.status === STATUS_CONNECTING) {
      return $r('app.color.transitioning');
    }
    if (this.status === STATUS_ERROR) {
      return $r('app.color.danger');
    }
    return $r('app.color.faint');
  }

  @Builder
  destination(name: string) {
    if (name === 'workspace') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          WorkspaceDetail({
            workspace: this.selected,
            sessions: this.detailSessions,
            terminals: this.detailTerminals,
            loading: this.detailLoading,
            errorText: this.detailError,
            onOpenTerminal: (terminal: TerminalInfo): void => { this.openTerminal(terminal); },
            onOpenChat: (session: AgentSession): void => { this.openChat(session); },
            onRefresh: (): void => { this.openWorkspace(this.selected); },
            onOpenFiles: (): void => { this.openFiles(); },
            onDelete: (): void => { this.deleteSelected(); },
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'terminal') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          TerminalPage({
            handle: this.selectedTerminal.handle,
            title: this.selectedTerminal.title,
            service: this.service,
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'chat') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          ChatPage({
            session: this.selectedChat,
            service: this.service,
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'files') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          FilesPage({
            worktreeId: this.selected.id,
            workspaceName: this.selected.name,
            service: this.service,
            onOpenFile: (relativePath: string, fileName: string): void => {
              this.openFile(relativePath, fileName);
            },
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    } else if (name === 'preview') {
      NavDestination() {
        Stack() {
          OrcaBackdrop()
          FilePreviewPage({
            worktreeId: this.selected.id,
            relativePath: this.previewPath,
            fileName: this.previewName,
            service: this.service,
            onBack: (): void => { this.paths.pop(); }
          })
        }
        .width('100%')
        .height('100%')
      }
      .hideTitleBar(true)
      .backgroundColor(Color.Transparent)
    }
  }

  @Builder
  statusPill() {
    Row({ space: 8 }) {
      Circle({ width: 9, height: 9 })
        .fill(this.statusColor())
        .scale({ x: this.status === STATUS_CONNECTING ? 1.5 : 1, y: this.status === STATUS_CONNECTING ? 1.5 : 1 })
        .animation({ curve: curves.springMotion(0.5, 0.6) })
      Text(this.statusText())
        .fontSize(12)
        .fontColor($r('app.color.ink_soft'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.status === STATUS_ERROR) {
        Text('重试')
          .fontSize(12)
          .fontColor($r('app.color.primary_action'))
          .fontWeight(FontWeight.Medium)
          .onClick((): void => { this.retryNow(); })
      }
    }
    .padding({ left: 12, right: 14, top: 7, bottom: 7 })
    .borderRadius(20)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
    .animation({ curve: curves.springMotion(0.5, 0.8) })
  }

  @Builder
  pairView() {
    Column({ space: 14 }) {
      this.statusPill()
      Column({ space: 14 }) {
        Text('Orca 原生客户端')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text('粘贴桌面端生成的配对链接')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .width('100%')
        TextInput({ text: this.input, placeholder: 'orca://pair?code=...' })
          .width('100%')
          .height(50)
          .fontSize(13)
          .borderRadius(25)
          .backgroundColor($r('app.color.subtle'))
          .padding({ left: 18, right: 18 })
          .onChange((value: string): void => {
            this.input = value;
          })
        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
        }
        if (this.retryNote.length > 0) {
          Text(this.retryNote)
            .fontSize(12)
            .fontColor($r('app.color.notice_warning'))
            .width('100%')
        }
        Button(this.status === STATUS_CONNECTING ? '连接中…' : '连接')
          .width('100%')
          .height(48)
          .enabled(this.status !== STATUS_CONNECTING)
          .backgroundColor($r('app.color.primary_action'))
          .fontColor($r('app.color.on_primary_action'))
          .scale({ x: this.connectPressed ? 0.96 : 1, y: this.connectPressed ? 0.96 : 1 })
          .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
          .onTouch((event: TouchEvent): void => {
            if (event.type === TouchType.Down) {
              this.connectPressed = true;
            } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
              this.connectPressed = false;
            }
          })
          .onClick((): void => {
            Haptics.soft();
            this.manualConnect();
          })
        Text('桌面端运行 orca pair 获取链接；手机需能访问该主机地址。链接保存在本机，下次启动自动重连。')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .lineHeight(16)
      }
      .width('100%')
      .padding(20)
      .borderRadius(26)
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .shadow({ radius: 30, color: $r('app.color.shadow'), offsetY: 14 })
    }
    .width('100%')
    .height('100%')
    .padding({ left: 22, right: 22 })
    .justifyContent(FlexAlign.Center)
    .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.96, y: 0.96 }))
      .animation({ curve: curves.springMotion(0.5, 0.85) }))
  }

  @Builder
  workspaceRow(row: WorkspaceRow, index: number) {
    Column({ space: 5 }) {
      Row() {
        Text(row.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(row.sessions + ' 个会话')
          .fontSize(11)
          .fontColor(row.sessions > 0 ? $r('app.color.running') : $r('app.color.faint'))
      }
      .width('100%')
      Text(row.path)
        .fontSize(11)
        .fontColor($r('app.color.muted'))
        .width('100%')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Row({ space: 6 }) {
        if (row.branch.length > 0) {
          Text(row.branch)
            .fontSize(10)
            .fontColor($r('app.color.ink_soft'))
            .padding({ left: 8, right: 8, top: 3, bottom: 3 })
            .borderRadius(8)
            .backgroundColor($r('app.color.subtle'))
        }
        if (row.repo.length > 0) {
          Text(row.repo)
            .fontSize(10)
            .fontColor($r('app.color.faint'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
      }
      .width('100%')
    }
    .padding(15)
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .borderRadius(20)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressedIndex === index ? 0.97 : 1, y: this.pressedIndex === index ? 0.97 : 1 })
    .animation({ curve: curves.responsiveSpringMotion(0.25, 0.7) })
    .opacity(this.revealed ? 1 : 0)
    .offset({ y: this.revealed ? 0 : 30 })
    .animation({ curve: curves.springMotion(0.55, 0.85), delay: index * 40 })
    .onClick((): void => { this.openWorkspace(row); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressedIndex = index;
        Haptics.soft();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressedIndex = -1;
      }
    })
  }

  @Builder
  workspacesTab() {
    Stack({ alignContent: Alignment.BottomEnd }) {
      Column() {
        Row() {
          this.statusPill()
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 4, bottom: 8 })
        Refresh({ refreshing: this.refreshing!! }) {
          List({ space: 10, scroller: this.scroller }) {
            ForEach(this.rows, (row: WorkspaceRow, index: number): void => {
              ListItem() {
                this.workspaceRow(row, index);
              }
            }, (row: WorkspaceRow, index: number): string => index + '|' + row.id + '|' + row.name)
          }
          .width('100%')
          .height('100%')
          .padding({ left: 16, right: 16, bottom: 130 })
          .scrollBar(BarState.Off)
          .edgeEffect(EdgeEffect.Spring)
        }
        .layoutWeight(1)
        .width('100%')
        .onRefreshing((): void => {
          this.refreshing = true;
          this.doRefresh();
        })
      }
      .width('100%')
      .height('100%')
      Button('＋ 新建工作区')
        .height(46)
        .padding({ left: 20, right: 20 })
        .fontSize(13)
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor($r('app.color.primary_action'))
        .borderRadius(23)
        .margin({ right: 18, bottom: 112 })
        .shadow({ radius: 16, color: $r('app.color.shadow'), offsetY: 6 })
        .onClick((): void => {
          Haptics.soft();
          this.showCreate = true;
        })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  settingsTab() {
    Scroll() {
      Column({ space: 12 }) {
        Column({ space: 8 }) {
          Text('连接')
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .width('100%')
          Row() {
            Text('状态')
              .fontSize(12)
              .fontColor($r('app.color.faint'))
              .width(70)
            Text(this.statusText())
              .fontSize(13)
              .fontColor($r('app.color.ink'))
              .layoutWeight(1)
          }
          .width('100%')
          Row() {
            Text('主机')
              .fontSize(12)
              .fontColor($r('app.color.faint'))
              .width(70)
            Text(this.endpoint.length > 0 ? this.endpoint : '—')
              .fontSize(12)
              .fontColor($r('app.color.ink_soft'))
              .layoutWeight(1)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
          Row() {
            Text('运行时')
              .fontSize(12)
              .fontColor($r('app.color.faint'))
              .width(70)
            Text(this.runtimeId.length > 0 ? this.runtimeId : '—')
              .fontSize(12)
              .fontColor($r('app.color.ink_soft'))
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .width('100%')
        }
        .width('100%')
        .padding(18)
        .borderRadius(22)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })

        Button('重新连接')
          .width('100%')
          .height(46)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .backgroundColor(Color.Transparent)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(18)
          .onClick((): void => { this.retryNow(); })
        Button('断开连接（保留配对）')
          .width('100%')
          .height(46)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .backgroundColor(Color.Transparent)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(18)
          .onClick((): void => { this.disconnect(false); })
        Button('更换配对链接')
          .width('100%')
          .height(46)
          .fontSize(14)
          .fontColor($r('app.color.danger'))
          .backgroundColor(Color.Transparent)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.danger') })
          .borderRadius(18)
          .onClick((): void => { this.disconnect(true); })
        Text('Orca Native · 原生鸿蒙客户端')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
          .textAlign(TextAlign.Center)
          .margin({ top: 8 })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 140 })
    }
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  tabsView() {
    HdsTabs({ barPosition: BarPosition.End }) {
      TabContent() {
        this.workspacesTab()
      }
      .tabBar('工作区')
      TabContent() {
        this.settingsTab()
      }
      .tabBar('设置')
    }
    .vertical(false)
    .barOverlap(true)
    .barBackgroundColor(Color.Transparent)
    .barBackgroundBlurStyle(GLASS_BLUR)
    .barFloatingStyle({
      barBottomMargin: 18,
      lightColor: '#44FFFFFF',
      systemMaterialEffect: {
        materialType: hdsMaterial.MaterialType.IMMERSIVE,
        materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
      }
    })
    .onChange((index: number): void => {
      this.activeTab = index;
    })
    .width('100%')
    .height('100%')
  }

  @Builder
  createSheet() {
    Stack() {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#55000000')
        .onClick((): void => { this.showCreate = false; })
      Column({ space: 12 }) {
        Text('新建工作区')
          .fontSize(19)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text('选择仓库')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
        if (this.repos.length === 0) {
          Text('桌面端没有可用仓库').fontSize(12).fontColor($r('app.color.faint')).width('100%')
        }
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.repos, (repo: RepoInfo, index: number): void => {
            Button(repo.name)
              .height(34)
              .padding({ left: 12, right: 12 })
              .fontSize(12)
              .fontColor(index === this.repoIndex ? $r('app.color.on_primary_action') : $r('app.color.ink'))
              .backgroundColor(index === this.repoIndex ? $r('app.color.primary_action') : $r('app.color.subtle'))
              .borderRadius(17)
              .margin({ right: 8, bottom: 8 })
              .onClick((): void => { this.repoIndex = index; })
          }, (repo: RepoInfo): string => repo.id)
        }
        .width('100%')
        .margin({ bottom: 4 })
        TextInput({ text: this.newName, placeholder: '工作区名称（留空则自动生成）' })
          .width('100%')
          .height(46)
          .fontSize(13)
          .borderRadius(23)
          .backgroundColor($r('app.color.subtle'))
          .padding({ left: 16, right: 16 })
          .onChange((value: string): void => {
            this.newName = value;
          })
        Row({ space: 10 }) {
          Button('取消')
            .layoutWeight(1)
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.ink'))
            .backgroundColor(Color.Transparent)
            .border({ width: 1, color: $r('app.color.card_border') })
            .borderRadius(22)
            .onClick((): void => { this.showCreate = false; })
          Button(this.creating ? '创建中…' : '创建')
            .layoutWeight(1)
            .height(44)
            .fontSize(14)
            .enabled(!this.creating && this.repos.length > 0)
            .backgroundColor($r('app.color.primary_action'))
            .fontColor($r('app.color.on_primary_action'))
            .borderRadius(22)
            .onClick((): void => { this.createWorkspace(); })
        }
        .width('100%')
      }
      .width('88%')
      .padding(20)
      .borderRadius(28)
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
      .shadow({ radius: 40, color: $r('app.color.shadow'), offsetY: 18 })
      .transition(TransitionEffect.OPACITY.combine(TransitionEffect.scale({ x: 0.94, y: 0.94 }))
        .animation({ curve: curves.springMotion(0.5, 0.85) }))
    }
    .width('100%')
    .height('100%')
  }

  build() {
    HdsNavigation(this.paths) {
      Stack() {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor($r('app.color.canvas'))
        OrcaBackdrop()
        if (this.restoring) {
          LoadingProgress()
            .width(40)
            .height(40)
            .color($r('app.color.ink'))
        } else if (this.status === STATUS_CONNECTED || this.rows.length > 0) {
          Column() {
            this.tabsView()
          }
          .width('100%')
          .height('100%')
          // The HdsNavigation title bar floats over the body here; inset the tabs under it.
          .padding({ top: 104 })
        } else {
          this.pairView()
        }
        if (this.showCreate) {
          this.createSheet()
        }
      }
      .width('100%')
      .height('100%')
    }
    .navDestination(this.destination)
    .mode(NavigationMode.Stack)
    .titleBar({
      content: {
        title: {
          mainTitle: this.activeTab === 1 && (this.status === STATUS_CONNECTED || this.rows.length > 0)
            ? '设置'
            : (this.status === STATUS_CONNECTED || this.rows.length > 0 ? '工作区' : 'Orca'),
          subTitle: ''
        }
      },
      style: {
        scrollEffectOpts: {
          enableScrollEffect: true,
          scrollEffectType: ScrollEffectType.GRADIENT_BLUR
        },
        systemMaterialEffect: {
          materialType: hdsMaterial.MaterialType.ADAPTIVE,
          materialLevel: hdsMaterial.MaterialLevel.ADAPTIVE
        }
      },
      avoidLayoutSafeArea: false,
      enableComponentSafeArea: false
    })
    .bindToScrollable([this.scroller])
    .hideBackButton(true)
    .titleMode(HdsNavigationTitleMode.FREE)
    // Only the bottom floats over content: the top title bar keeps its own space so cards never slide under it.
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.BOTTOM])
  }
}