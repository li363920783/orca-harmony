import { promptAction } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { AgentSession, TerminalInfo, WorkspaceRow } from '../orca/app/ConnectionService';
import { ConnectionService } from '../orca/app/ConnectionService';
import { shortBranch } from '../orca/app/WorkspaceModels';
import { createTerminal, CreatedTerminal } from '../orca/app/terminalApi';
import { renameWorkspace } from '../orca/app/workspaceApi';
import { WindowInsets, windowInsets } from '../orca/platform/WindowInsets';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, PRESS_SCALE, SPRING_SOFT } from '../orca/ui/Chrome';
import { StateMark } from '../orca/ui/StatusDot';
import { relativeTimeOf } from './FileTypes';
import { hostErrorText } from '../orca/app/hostErrors';
import { BezierNodeGraph, GraphEdgeSpec, GraphNodeSpec } from './optics/BezierNodeGraph';

@ComponentV2
export struct WorkspaceDetail {
  @Param workspace: WorkspaceRow = new WorkspaceRow();
  /** 全部工作区行；用来查 fork 的父/子节点，拓扑图不猜数据。 */
  @Param rows: WorkspaceRow[] = [];
  @Param sessions: AgentSession[] = [];
  @Param terminals: TerminalInfo[] = [];
  @Param loading: boolean = false;
  @Param errorText: string = '';
  /** Index owns the socket; rename/new-terminal go through this same service. */
  @Param service: ConnectionService = new ConnectionService();
  @Event onOpenTerminal: (terminal: TerminalInfo) => void = (terminal: TerminalInfo): void => {};
  @Event onOpenChat: (session: AgentSession) => void = (session: AgentSession): void => {};
  @Event onRefresh: () => void = (): void => {};
  @Event onDelete: () => void = (): void => {};
  @Event onOpenFiles: () => void = (): void => {};
  @Event onOpenSourceControl: () => void = (): void => {};
  @Event onBack: () => void = (): void => {};

  @Local deleteArmed: boolean = false;
  @Local pressed: string = '';
  @Local actionPressed: string = '';
  @Local localName: string = '';
  @Local renameOpen: boolean = false;
  @Local renameText: string = '';
  @Local renaming: boolean = false;
  @Local creating: boolean = false;
  @Local actionError: string = '';
  @Local private insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    this.localName = this.workspaceName();
    this.renameText = this.localName;
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private workspaceName(): string {
    if (this.localName.length > 0) {
      return this.localName;
    }
    if (this.workspace.displayName.length > 0) {
      return this.workspace.displayName;
    }
    if (this.workspace.name.length > 0) {
      return this.workspace.name;
    }
    return this.workspace.id.length > 0 ? this.workspace.id : '工作区';
  }

  private hostText(): string {
    return this.workspace.hostLabel.length > 0 ? this.workspace.hostLabel : '这台电脑';
  }

  private stateText(): string {
    if (this.workspace.status.length > 0) {
      return this.workspace.status;
    }
    return this.workspace.isActive ? 'active' : 'idle';
  }

  private branchText(): string {
    return shortBranch(this.workspace.branch);
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message });
  }

  /** The path is also selectable; this gives the one-tap copy the phone expects. */
  private async copyPath(): Promise<void> {
    if (this.workspace.path.length === 0) {
      return;
    }
    try {
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.workspace.path);
      await pasteboard.getSystemPasteboard().setData(data);
      this.toast('已复制路径');
    } catch (err) {
      this.toast('复制失败');
    }
  }

  private openRename(): void {
    this.renameText = this.workspaceName();
    this.actionError = '';
    this.renameOpen = true;
  }

  private async doRename(): Promise<void> {
    const name = this.renameText.trim();
    if (name.length === 0 || this.renaming) {
      return;
    }
    if (!this.service.isConnected()) {
      this.actionError = '连接已断开，无法重命名';
      return;
    }
    this.renaming = true;
    this.actionError = '';
    try {
      await renameWorkspace(this.service.rpcClient(this.workspace.hostId), this.workspace.id,
        name, this.workspace.hostId);
      this.localName = name;
      this.renameOpen = false;
      this.toast('已重命名为 ' + name);
      this.onRefresh();
    } catch (err) {
      this.actionError = '重命名失败：' + hostErrorText(err);
    }
    this.renaming = false;
  }

  private async newSession(): Promise<void> {
    if (this.creating) {
      return;
    }
    if (!this.service.isConnected()) {
      this.actionError = '连接已断开，无法创建终端';
      return;
    }
    this.creating = true;
    this.actionError = '';
    try {
      const created: CreatedTerminal = await createTerminal(
        this.service.rpcClient(this.workspace.hostId), this.workspace.id, this.workspace.hostId);
      const terminal = new TerminalInfo();
      terminal.handle = created.handle;
      terminal.title = created.title;
      terminal.agent = created.agent;
      terminal.hostId = this.workspace.hostId;
      this.onOpenTerminal(terminal);
      this.onRefresh();
    } catch (err) {
      this.actionError = '开新会话失败：' + hostErrorText(err);
    }
    this.creating = false;
  }

  private openByKey(key: string, terminal: boolean): void {
    if (terminal) {
      for (let i = 0; i < this.terminals.length; i++) {
        if ('t' + this.terminals[i].handle === key) {
          this.onOpenTerminal(this.terminals[i]);
          return;
        }
      }
      return;
    }
    for (let i = 0; i < this.sessions.length; i++) {
      if ('c' + this.sessions[i].sessionId === key) {
        this.onOpenChat(this.sessions[i]);
        return;
      }
    }
  }

  @Builder
  statusPill() {
    Row({ space: 6 }) {
      StateMark({ state: this.stateText(), diameter: 7 })
      Text(this.stateText())
        .fontSize(11)
        .fontColor($r('app.color.ink_soft'))
    }
    .padding({ left: 9, right: 11, top: 4, bottom: 4 })
    .borderRadius(12)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  branchChip() {
    Row({ space: 5 }) {
      Text('⑂')
        .fontSize(12)
        .fontColor($r('app.color.session_accent_text'))
      Text(this.branchText())
        .fontSize(11)
        .fontFamily('monospace')
        .fontColor($r('app.color.session_accent_text'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .constraintSize({ maxWidth: 190 })
    .padding({ left: 8, right: 9, top: 4, bottom: 4 })
    .borderRadius(9)
    .backgroundColor($r('app.color.subtle'))
  }

  /** One of files | terminal | source; no closures passed through @Builder params. */
  @Builder
  actionButton(key: string, glyph: string, label: string) {
    Column({ space: 3 }) {
      Text(glyph)
        .fontSize(15)
        .fontColor(key === 'terminal' ? $r('app.color.transitioning') : $r('app.color.ink_soft'))
        .height(20)
      Text(label)
        .fontSize(10)
        .fontColor($r('app.color.muted'))
    }
    .width(50)
    .padding({ top: 4, bottom: 4 })
    .borderRadius(14)
    .backgroundBlurStyle(GLASS_BLUR_THIN)
    .systemMaterial(glassThin())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.actionPressed === key ? PRESS_SCALE : 1, y: this.actionPressed === key ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.actionPressed = key;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.actionPressed = '';
      }
    })
    .onClick((): void => {
      if (key === 'files') {
        this.onOpenFiles();
      } else if (key === 'terminal') {
        this.newSession();
      } else {
        this.onOpenSourceControl();
      }
    })
  }

  @Builder
  overviewCard() {
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Column({ space: 7 }) {
          Text(this.workspaceName())
            .fontSize(22)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('app.color.ink'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          // Two chips can be wider than the name column; branch gets its own line.
          this.statusPill()
          if (this.branchText().length > 0) {
            this.branchChip()
          }
          Text(this.hostText() + (this.workspace.repo.length > 0 ? ' · ' + this.workspace.repo : ''))
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        // Right rail: three stacked actions keep the name column wide enough to read.
        Column({ space: 7 }) {
          this.actionButton('files', '▤', '文件')
          this.actionButton('terminal', '>_', '终端')
          this.actionButton('source', '⇄', '源码')
        }
      }
      .width('100%')
      .alignItems(VerticalAlign.Top)

      Row({ space: 10 }) {
        Column({ space: 3 }) {
          Text('工作目录')
            .fontSize(10)
            .fontColor($r('app.color.faint'))
          Text(this.workspace.path.length > 0 ? this.workspace.path : '未提供路径')
            .fontSize(12)
            .fontFamily('monospace')
            .fontColor($r('app.color.ink_soft'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .copyOption(CopyOptions.LocalDevice)
            .width('100%')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text('复制')
          .fontSize(11)
          .fontColor($r('app.color.session_accent_text'))
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor($r('app.color.subtle'))
          .onClick((): void => { this.copyPath(); })
      }
      .width('100%')
      .padding(11)
      .borderRadius(14)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .border({ width: 1, color: $r('app.color.card_border') })

      if (this.actionError.length > 0) {
        Text(this.actionError)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding(9)
          .borderRadius(10)
          .backgroundColor($r('app.color.error_surface'))
      }

      Row({ space: 16 }) {
        Text(this.workspace.lastActivityAt > 0
          ? '活跃于 ' + relativeTimeOf(this.workspace.lastActivityAt) : '暂无活动记录')
          .fontSize(10)
          .fontColor($r('app.color.faint'))
          .layoutWeight(1)
        Text('重命名')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .onClick((): void => { this.openRename(); })
        Text('删除工作区')
          .fontSize(11)
          .fontColor($r('app.color.danger'))
          .onClick((): void => {
            this.actionError = '';
            this.deleteArmed = true;
          })
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
    }
    .width('100%')
    .padding(18)
    .borderRadius(24)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 26, color: $r('app.color.shadow'), offsetY: 11 })
  }

  /** 子行：主机只给 lineage 的父级 key，子表要自己扫 rows 反查。 */
  private childRows(): WorkspaceRow[] {
    const out: WorkspaceRow[] = [];
    for (let i = 0; i < this.rows.length; i++) {
      const row = this.rows[i];
      if (row.id === this.workspace.id) {
        continue;
      }
      if (row.parentWorktreeId === this.workspace.id
        || row.parentKey === this.workspace.id
        || this.workspace.childWorktreeIds.indexOf(row.id) >= 0) {
        out.push(row);
      }
    }
    return out;
  }

  /** 同父的兄弟工作区：只有「父→我」时图退化成一根直线，兄弟并排才看得出这里真是分叉点。 */
  private siblingRows(): WorkspaceRow[] {
    const out: WorkspaceRow[] = [];
    const parentId = this.parentKeyOf();
    if (parentId.length === 0) {
      return out;
    }
    for (let i = 0; i < this.rows.length; i++) {
      const row = this.rows[i];
      if (row.id === this.workspace.id) {
        continue;
      }
      if (row.parentWorktreeId === parentId || row.parentKey === parentId) {
        out.push(row);
      }
    }
    return out;
  }

  /** 父级 key 可能是 folder/identity 这种不在列表里的工作区，那就只画节点、连一条虚线不含糊。 */
  private parentKeyOf(): string {
    return this.workspace.parentWorktreeId.length > 0
      ? this.workspace.parentWorktreeId : this.workspace.parentKey;
  }

  private parentRow(): WorkspaceRow | undefined {
    const parentId = this.parentKeyOf();
    if (parentId.length === 0) {
      return undefined;
    }
    for (let i = 0; i < this.rows.length; i++) {
      if (this.rows[i].id === parentId) {
        return this.rows[i];
      }
    }
    return undefined;
  }

  /** 有父或有子才画拓扑，孤立工作区不出卡片。 */
  private hasFork(): boolean {
    return this.parentKeyOf().length > 0 || this.childRows().length > 0;
  }

  private rowLabel(row: WorkspaceRow): string {
    if (row.displayName.length > 0) {
      return row.displayName;
    }
    if (row.branch.length > 0) {
      return row.branch;
    }
    return row.name.length > 0 ? row.name : row.id;
  }

  /** 只放真存在于 rows 里的父行；只有 lineage key 时按 key 的类型起名，不编造标题。 */
  private topoNodes(): GraphNodeSpec[] {
    const out: GraphNodeSpec[] = [];
    const parentId = this.parentKeyOf();
    if (parentId.length > 0) {
      const parent = this.parentRow();
      const spec = new GraphNodeSpec();
      spec.id = parentId;
      spec.label = parent !== undefined ? this.rowLabel(parent) : this.parentKeyLabel(parentId);
      spec.color = '#7C9CFF';
      spec.radius = 20;
      out.push(spec);
    }
    const self = new GraphNodeSpec();
    self.id = this.workspace.id;
    self.label = this.workspaceName();
    self.color = '#39A887';
    self.radius = 26;
    self.focus = true;
    out.push(self);
    const children = this.childRows();
    for (let i = 0; i < children.length; i++) {
      const spec = new GraphNodeSpec();
      spec.id = children[i].id;
      spec.label = this.rowLabel(children[i]);
      spec.color = '#7C9CFF';
      spec.radius = 18;
      out.push(spec);
    }
    return out;
  }

  /** 同父兄弟只报数不画点：十几个兄弟塞进图里会把「我」淹掉，看一眼数字就够。 */
  private siblingNote(): string {
    const n = this.siblingRows().length;
    return n > 0 ? '同一父工作区下另有 ' + n + ' 个兄弟工作区' : '';
  }

  /** 父行不在列表里时的兜底名字，只说它是什么，不假装知道它是谁。 */
  private parentKeyLabel(key: string): string {
    if (key.indexOf('folder:') === 0) {
      return '文件夹工作区';
    }
    if (key.indexOf('identity:') === 0) {
      return '同一台电脑';
    }
    return key;
  }

  private topoEdges(): GraphEdgeSpec[] {
    const out: GraphEdgeSpec[] = [];
    const parentId = this.parentKeyOf();
    if (parentId.length > 0) {
      const edge = new GraphEdgeSpec();
      edge.from = parentId;
      edge.to = this.workspace.id;
      out.push(edge);
    }
    const children = this.childRows();
    for (let i = 0; i < children.length; i++) {
      const edge = new GraphEdgeSpec();
      edge.from = this.workspace.id;
      edge.to = children[i].id;
      out.push(edge);
    }
    return out;
  }

  /** fork 拓扑：父 ← 当前 → 子，节点可拖，连线上的光点表示父子关系连通。 */
  @Builder
  forkCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('工作区拓扑')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Text('FORK')
          .fontSize(9)
          .fontColor($r('app.color.muted'))
          .padding({ left: 7, right: 7, top: 3, bottom: 3 })
          .borderRadius(7)
          .backgroundColor($r('app.color.subtle'))
      }
      .width('100%')
      BezierNodeGraph({ nodes: this.topoNodes(), edges: this.topoEdges(), graphHeight: 200 })
      Text('拖动节点可整理布局；光点沿父子关系流动')
        .fontSize(10)
        .fontColor($r('app.color.faint'))
        .width('100%')
      if (this.siblingNote().length > 0) {
        Text(this.siblingNote())
          .fontSize(10)
          .fontColor($r('app.color.faint'))
          .width('100%')
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(20)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  /** Full-width entry into the native git page: changes, commit, history, branches. */
  @Builder
  sourceControlRow() {
    Row({ space: 11 }) {
      Text('⑂')
        .fontSize(16)
        .fontColor($r('app.color.session_accent'))
        .width(34)
        .height(34)
        .textAlign(TextAlign.Center)
        .borderRadius(11)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
      Column({ space: 2 }) {
        Text('源码管理')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text('变更、提交、历史与分支')
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(20)
        .fontColor($r('app.color.faint'))
    }
    .width('100%')
    .padding(14)
    .borderRadius(18)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .onClick((): void => { this.onOpenSourceControl(); })
  }

  /** Count read inside the builder: ArkUI does not re-run a @Builder for a changed primitive param. */
  @Builder
  sectionHeader(title: string, agents: boolean) {
    Row({ space: 7 }) {
      Column()
        .width(3)
        .height(12)
        .borderRadius(1.5)
        .backgroundColor(agents ? $r('app.color.session_accent') : $r('app.color.transitioning'))
      Text(title)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
      Text((agents ? this.sessions.length : this.terminals.length) + '')
        .fontSize(11)
        .fontColor($r('app.color.muted'))
        .padding({ left: 8, right: 8, top: 2, bottom: 2 })
        .borderRadius(9)
        .backgroundColor($r('app.color.subtle'))
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 8, bottom: 2 })
  }

  /** One row shape for both feeds: square glyph tray, two-line text, past the arrow a clock. */
  @Builder
  surfaceRow(key: string, glyph: string, title: string, subtitle: string, trailing: string,
    state: string, terminal: boolean) {
    Row({ space: 12 }) {
      Stack() {
        if (terminal) {
          Text(glyph.length > 0 ? glyph : '>_')
            .fontSize(11)
            .fontFamily('monospace')
            .fontColor($r('app.color.ink_soft'))
        } else {
          StateMark({ state: state, diameter: 9 })
        }
      }
      .width(34)
      .height(34)
      .borderRadius(11)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .border({ width: 1, color: $r('app.color.card_border') })

      Column({ space: 3 }) {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(subtitle)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Column({ space: 2 }) {
        if (trailing.length > 0) {
          Text(trailing)
            .fontSize(10)
            .fontColor($r('app.color.faint'))
        }
        Text('›')
          .fontSize(19)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding(13)
    .borderRadius(18)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressed === key ? PRESS_SCALE : 1, y: this.pressed === key ? PRESS_SCALE : 1 })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => { this.openByKey(key, terminal); })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressed = key;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = '';
      }
    })
  }

  @Builder
  renameSheet() {
    Column({ space: 12 }) {
      Text('重命名工作区')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
      TextInput({ text: $$this.renameText, placeholder: '新的显示名称' })
        .height(44)
        .fontSize(14)
        .onSubmit((): void => { this.doRename(); })
      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.ink_soft'))
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(16)
          .onClick((): void => { this.renameOpen = false; })
        Button(this.renaming ? '保存中…' : '保存')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .enabled(!this.renaming)
          .backgroundColor($r('app.color.primary_action'))
          .fontColor($r('app.color.on_primary_action'))
          .borderRadius(16)
          .onClick((): void => { this.doRename(); })
      }
      .width('100%')
    }
    .width('86%')
    .padding(18)
    .borderRadius(24)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 30, color: $r('app.color.shadow'), offsetY: 14 })
  }

  @Builder
  deleteSheet() {
    Column({ space: 12 }) {
      Text('删除这个工作区？')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text('会删除 ' + this.workspaceName() + '（' + this.workspace.path + '），此操作不可撤销。')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.ink_soft'))
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(16)
          .onClick((): void => { this.deleteArmed = false; })
        Button('确认删除')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .fontColor(Color.White)
          .backgroundColor($r('app.color.danger_fill'))
          .borderRadius(16)
          .onClick((): void => {
            this.deleteArmed = false;
            this.onDelete();
          })
      }
      .width('100%')
    }
    .width('86%')
    .padding(18)
    .borderRadius(24)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .shadow({ radius: 30, color: $r('app.color.shadow'), offsetY: 14 })
  }

  @Builder
  content() {
    Column() {
      Row({ space: 10 }) {
        Button('‹')
          .width(38)
          .height(38)
          .fontSize(22)
          .fontColor($r('app.color.ink'))
          .backgroundColor(Color.Transparent)
          .borderRadius(19)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .onClick((): void => {
            this.onBack();
          })
        Text('工作区详情')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Text('↻')
          .fontSize(17)
          .fontColor($r('app.color.ink_soft'))
          .width(38)
          .height(38)
          .textAlign(TextAlign.Center)
          .borderRadius(19)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .onClick((): void => { this.onRefresh(); })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topPad() + 6, bottom: 8 })
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassThin())
      .border({ width: { bottom: 1 }, color: $r('app.color.header_border') })

      Scroll() {
        Column({ space: 12 }) {
          this.overviewCard()
          if (this.hasFork()) {
            this.forkCard()
          }
          this.sourceControlRow()
          if (this.loading) {
            Row({ space: 8 }) {
              LoadingProgress().width(18).height(18).color($r('app.color.muted'))
              Text('正在同步会话…').fontSize(12).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding({ left: 6 })
          }
          if (this.errorText.length > 0) {
            Text(this.errorText)
              .fontSize(12)
              .fontColor($r('app.color.error_text'))
              .width('100%')
              .padding(12)
              .borderRadius(14)
              .backgroundColor($r('app.color.error_surface'))
          }
          this.sectionHeader('Agent 会话', true)
          if (this.sessions.length === 0) {
            Text('暂无 Agent 会话；开新会话可在该工作区起一个终端。')
              .fontSize(12)
              .fontColor($r('app.color.faint'))
              .padding({ left: 6 })
          }
          ForEach(this.sessions, (session: AgentSession): void => {
            this.surfaceRow('c' + session.sessionId, '',
              session.title.length > 0 ? session.title : (session.agent.length > 0 ? session.agent : 'Agent 会话'),
              (session.agent.length > 0 ? session.agent : 'agent') + ' · ' +
                (session.state.length > 0 ? session.state : '已记录'),
              session.updatedAt > 0 ? relativeTimeOf(session.updatedAt) : '',
              session.state, false);
          }, (session: AgentSession): string => session.agent + '|' + session.sessionId + '|' + session.state)
          this.sectionHeader('终端', false)
          if (this.terminals.length === 0) {
            Text('暂无终端会话')
              .fontSize(12)
              .fontColor($r('app.color.faint'))
              .padding({ left: 6 })
          }
          ForEach(this.terminals, (terminal: TerminalInfo): void => {
            this.surfaceRow('t' + terminal.handle, '>_',
              terminal.title.length > 0 ? terminal.title : terminal.handle,
              terminal.agent.length > 0 ? 'agent · ' + terminal.agent : '终端 PTY',
              'PTY', '', true);
          }, (terminal: TerminalInfo): string => terminal.handle)
          Text('下拉主列表可刷新工作区状态')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 8, bottom: 28 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 12 })
      }
      .align(Alignment.Top)
      .layoutWeight(1)
      .width('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING_SOFT })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      this.content()
      if (this.renameOpen) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#66000000')
          .onClick((): void => { this.renameOpen = false; })
        this.renameSheet()
      }
      if (this.deleteArmed) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#66000000')
          .onClick((): void => { this.deleteArmed = false; })
        this.deleteSheet()
      }
    }
    .width('100%')
    .height('100%')
    .animation({ curve: SPRING_SOFT })
  }
}