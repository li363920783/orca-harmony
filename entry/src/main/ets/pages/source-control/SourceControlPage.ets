/**
 * Native 源码管理 page for one worktree: changes / history / branches.
 *
 * Imported by Index.ets (destination 'source-control'). Reads go through gitApi,
 * which routes each call to the workspace's host. Diffs arrive as full file texts
 * (git.diff has no unified-diff field) and are line-diffed locally in gitApi.
 */
import { curves, promptAction } from '@kit.ArkUI';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { readTextFile } from '../../orca/app/filesApi';
import {
  buildDiffLines, bulkStage, bulkUnstage, checkoutBranch, commitStaged, discardPath, fetchRemote,
  generateCommitMessage, GitBranches, GitChange, GitCommitInfo, GitCommitOutcome, GitDiffInfo, GitDiffLine,
  GitGeneratedMessage, GitStatus, LINE_ADD, LINE_DELETE, loadBranches, loadCommitFiles, loadDiff,
  loadHistory, loadStatus, pull, push, stagePath, unstagePath
} from '../../orca/app/gitApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin, SPRING_SOFT } from '../../orca/ui/Chrome';
import { relativeTimeOf } from '../FileTypes';

const DOMAIN: number = 0x0000;
const TAG: string = 'OrcaNative';

const TAB_CHANGES: number = 0;
const TAB_HISTORY: number = 1;
const TAB_BRANCHES: number = 2;
const HISTORY_LIMIT: number = 50;

function errorTextOf(err: Error): string {
  return hostErrorText(err);
}

/** Git's one-letter status, the way the desktop SCM list writes it. */
function statusGlyph(status: string): string {
  if (status === 'added' || status === 'copied') {
    return 'A';
  }
  if (status === 'deleted') {
    return 'D';
  }
  if (status === 'renamed') {
    return 'R';
  }
  if (status === 'untracked') {
    return '?';
  }
  return 'M';
}

function fileNameOf(path: string): string {
  const slash = path.lastIndexOf('/');
  return slash >= 0 ? path.substring(slash + 1) : path;
}

function folderOf(path: string): string {
  const slash = path.lastIndexOf('/');
  return slash >= 0 ? path.substring(0, slash) : '';
}

@ComponentV2
export struct SourceControlPage {
  @Param worktreeId: string = '';
  @Param workspaceName: string = '';
  /** Empty for the paired desktop; `runtime:…` reads that server. */
  @Param executionHost: string = '';
  @Param service: ConnectionService = new ConnectionService();
  @Event onBack: () => void = (): void => {};

  @Local entries: GitChange[] = [];
  @Local branch: string = '';
  @Local hasUpstream: boolean = false;
  @Local upstreamName: string = '';
  @Local ahead: number = 0;
  @Local behind: number = 0;
  @Local readError: string = '';
  @Local loading: boolean = true;
  @Local errorText: string = '';
  @Local tab: number = TAB_CHANGES;
  @Local busyAction: string = '';
  @Local pressed: string = '';
  /** A long press already opened the discard dialog; the trailing tap must not open a diff. */
  @Local suppressTap: boolean = false;

  @Local branches: string[] = [];
  @Local currentBranch: string = '';
  @Local history: GitCommitInfo[] = [];
  @Local historyLoading: boolean = false;
  @Local expandedSha: string = '';
  @Local commitFiles: GitChange[] = [];
  @Local commitFilesLoading: boolean = false;

  @Local diffOpen: boolean = false;
  @Local diffTitle: string = '';
  @Local diffSubtitle: string = '';
  @Local diffLines: GitDiffLine[] = [];
  @Local diffMessage: string = '';
  @Local diffLoading: boolean = false;

  @Local commitOpen: boolean = false;
  @Local commitText: string = '';
  @Local commitError: string = '';
  @Local generating: boolean = false;
  @Local committing: boolean = false;
  @Local private insets: WindowInsets = windowInsets();
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.reload();
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
  }

  private onRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading || this.ioBusy()) {
      this.restorePending = true;
      return;
    }
    this.reload();
  }

  private topPad(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private bottomPad(): number {
    return this.getUIContext().px2vp(this.insets.bottom);
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message });
  }

  private ioBusy(): boolean {
    return this.busyAction.length > 0;
  }

  private stagedChanges(): GitChange[] {
    const out: GitChange[] = [];
    for (let i = 0; i < this.entries.length; i++) {
      if (this.entries[i].area === 'staged') {
        out.push(this.entries[i]);
      }
    }
    return out;
  }

  private unstagedChanges(): GitChange[] {
    const out: GitChange[] = [];
    for (let i = 0; i < this.entries.length; i++) {
      if (this.entries[i].area !== 'staged') {
        out.push(this.entries[i]);
      }
    }
    return out;
  }

  private applyStatus(status: GitStatus): void {
    this.entries = status.entries;
    this.branch = status.branch;
    this.readError = status.readError;
    const upstream = status.upstream;
    if (upstream !== undefined) {
      this.hasUpstream = upstream.hasUpstream;
      this.upstreamName = upstream.name;
      this.ahead = upstream.ahead;
      this.behind = upstream.behind;
    } else {
      this.hasUpstream = false;
      this.upstreamName = '';
      this.ahead = 0;
      this.behind = 0;
    }
  }

  private async reload(): Promise<boolean> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return false;
    }
    this.loading = true;
    this.errorText = '';
    try {
      const status: GitStatus = await loadStatus(this.service, this.executionHost, this.worktreeId);
      this.applyStatus(status);
      const branches: GitBranches = await loadBranches(this.service, this.executionHost,
        this.worktreeId);
      this.branches = branches.branches;
      this.currentBranch = branches.current.length > 0 ? branches.current : status.branch;
      this.errorText = '';
      this.loading = false;
      this.runPendingRestore();
      return true;
    } catch (err) {
      this.errorText = '读取源码状态失败：' + errorTextOf(err);
      hilog.error(DOMAIN, TAG, 'git.status failed');
      this.loading = false;
      this.runPendingRestore();
      return false;
    }
  }

  private runPendingRestore(): void {
    if (!this.restorePending || this.loading || this.ioBusy() || !this.service.isConnected()) {
      return;
    }
    this.restorePending = false;
    this.reload();
  }

  /** Mutations refresh status silently; the list is already on screen. */
  private async refreshStatus(): Promise<boolean> {
    try {
      const status: GitStatus = await loadStatus(this.service, this.executionHost, this.worktreeId);
      this.applyStatus(status);
      return true;
    } catch (err) {
      this.errorText = '刷新状态失败：' + errorTextOf(err);
      return false;
    }
  }

  /** Write succeeded: reload the screen, but never label a refresh failure as a failed write. */
  private async reloadAfterWrite(doneText: string): Promise<void> {
    const ok = await this.reload();
    if (!ok) {
      this.errorText = doneText + '，但界面刷新失败：' + this.errorText;
    }
  }

  private async loadHistory(): Promise<void> {
    if (this.historyLoading) {
      return;
    }
    this.historyLoading = true;
    try {
      this.history = await loadHistory(this.service, this.executionHost, this.worktreeId,
        HISTORY_LIMIT);
    } catch (err) {
      this.errorText = '读取历史失败：' + errorTextOf(err);
    }
    this.historyLoading = false;
  }

  private selectTab(next: number): void {
    if (this.tab === next) {
      return;
    }
    animateTo({ curve: curves.springMotion(0.4, 0.9) }, (): void => {
      this.tab = next;
    });
    if (next === TAB_HISTORY && this.history.length === 0) {
      this.loadHistory();
    }
  }

  private async runAction(id: string, action: () => Promise<void>): Promise<void> {
    if (this.ioBusy()) {
      return;
    }
    this.busyAction = id;
    this.errorText = '';
    try {
      await action();
    } catch (err) {
      this.errorText = '操作失败：' + errorTextOf(err);
      this.busyAction = '';
      return;
    }
    const ok = await this.refreshStatus();
    if (!ok) {
      this.errorText = '操作已完成，但刷新状态失败：' + this.errorText;
    }
    this.busyAction = '';
  }

  private async doStage(change: GitChange, stage: boolean): Promise<void> {
    if (change.conflict) {
      this.toast('冲突文件需先解决冲突');
      return;
    }
    await this.runAction((stage ? 's|' : 'u|') + change.path, async (): Promise<void> => {
      if (stage) {
        await stagePath(this.service, this.executionHost, this.worktreeId, change.path);
      } else {
        await unstagePath(this.service, this.executionHost, this.worktreeId, change.path);
      }
    });
  }

  private async stageAll(): Promise<void> {
    const paths: string[] = [];
    const rows = this.unstagedChanges();
    for (let i = 0; i < rows.length; i++) {
      if (!rows[i].conflict) {
        paths.push(rows[i].path);
      }
    }
    if (paths.length === 0) {
      return;
    }
    await this.runAction('stage-all', async (): Promise<void> => {
      await bulkStage(this.service, this.executionHost, this.worktreeId, paths);
    });
  }

  private async unstageAll(): Promise<void> {
    const rows = this.stagedChanges();
    if (rows.length === 0) {
      return;
    }
    const paths: string[] = [];
    for (let i = 0; i < rows.length; i++) {
      paths.push(rows[i].path);
    }
    await this.runAction('unstage-all', async (): Promise<void> => {
      await bulkUnstage(this.service, this.executionHost, this.worktreeId, paths);
    });
  }

  private confirmDiscard(change: GitChange): void {
    if (change.area === 'staged') {
      this.toast('先取消暂存，再丢弃修改');
      return;
    }
    AlertDialog.show({
      title: '丢弃更改',
      message: '丢弃「' + change.path + '」的本地修改？此操作不可撤销。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '丢弃',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.doDiscard(change); }
      }
    });
  }

  private async doDiscard(change: GitChange): Promise<void> {
    await this.runAction('d|' + change.path, async (): Promise<void> => {
      await discardPath(this.service, this.executionHost, this.worktreeId, change.path);
    });
  }

  private async openDiff(change: GitChange): Promise<void> {
    if (change.conflict) {
      this.toast('冲突文件需先解决冲突');
      return;
    }
    this.diffOpen = true;
    this.diffTitle = fileNameOf(change.path);
    this.diffSubtitle = change.path;
    this.diffLines = [];
    this.diffMessage = '';
    this.diffLoading = true;
    try {
      const diff: GitDiffInfo = await loadDiff(this.service, this.executionHost, this.worktreeId,
        change.path, change.area === 'staged', change.oldPath);
      if (diff.tooLarge) {
        this.diffMessage = '文件过大，主机未返回差异';
      } else if (diff.binary) {
        this.diffMessage = '二进制文件，无法显示文本差异';
      } else {
        if (diff.original.length === 0 && diff.modified.length === 0 &&
          change.area === 'untracked') {
          // git.diff has no index baseline for an untracked file; show its whole text as added.
          const text = await readTextFile(this.service.rpcClient(this.executionHost),
            this.worktreeId, change.path, this.executionHost);
          if (text.isBinary) {
            this.diffMessage = '二进制文件，无法显示文本差异';
          } else {
            diff.modified = text.content;
          }
        }
        if (this.diffMessage.length === 0) {
          if (diff.original.length === 0 && diff.modified.length === 0) {
            this.diffMessage = '没有可显示的差异';
          } else {
            this.diffLines = buildDiffLines(diff.original, diff.modified);
          }
        }
      }
    } catch (err) {
      this.diffMessage = '读取差异失败：' + errorTextOf(err);
      hilog.error(DOMAIN, TAG, 'git.diff failed for %{public}s', change.path);
    }
    this.diffLoading = false;
  }

  private async toggleCommit(commit: GitCommitInfo): Promise<void> {
    if (this.expandedSha === commit.sha) {
      this.expandedSha = '';
      this.commitFiles = [];
      return;
    }
    this.expandedSha = commit.sha;
    this.commitFiles = [];
    this.commitFilesLoading = true;
    try {
      this.commitFiles = await loadCommitFiles(this.service, this.executionHost, this.worktreeId,
        commit.sha);
    } catch (err) {
      this.errorText = '读取提交文件失败：' + errorTextOf(err);
    }
    this.commitFilesLoading = false;
  }

  private requestCheckout(name: string): void {
    if (name === this.currentBranch) {
      return;
    }
    if (this.entries.length > 0) {
      AlertDialog.show({
        title: '切换分支',
        message: '当前还有 ' + this.entries.length + ' 个未提交变更，切换可能失败或把它们带到「' +
          name + '」。仍要切换？',
        autoCancel: true,
        primaryButton: {
          value: '取消',
          action: (): void => {}
        },
        secondaryButton: {
          value: '切换',
          fontColor: $r('app.color.danger'),
          action: (): void => { this.doCheckout(name); }
        }
      });
      return;
    }
    this.doCheckout(name);
  }

  private async doCheckout(name: string): Promise<void> {
    if (this.ioBusy()) {
      return;
    }
    this.busyAction = 'checkout|' + name;
    this.errorText = '';
    try {
      await checkoutBranch(this.service, this.executionHost, this.worktreeId, name);
    } catch (err) {
      this.errorText = '切换分支失败：' + errorTextOf(err);
      this.busyAction = '';
      return;
    }
    this.toast('已切换到 ' + name);
    this.history = [];
    this.expandedSha = '';
    this.commitFiles = [];
    await this.reloadAfterWrite('已切换到 ' + name);
    if (this.tab === TAB_HISTORY) {
      await this.loadHistory();
    }
    this.busyAction = '';
  }

  private async doSync(kind: string): Promise<void> {
    if (this.ioBusy()) {
      return;
    }
    this.busyAction = kind;
    this.errorText = '';
    const verb = kind === 'fetch' ? '获取' : (kind === 'pull' ? '拉取' : '推送');
    try {
      if (kind === 'fetch') {
        await fetchRemote(this.service, this.executionHost, this.worktreeId);
      } else if (kind === 'pull') {
        await pull(this.service, this.executionHost, this.worktreeId);
      } else {
        await push(this.service, this.executionHost, this.worktreeId);
      }
    } catch (err) {
      this.errorText = verb + '失败：' + errorTextOf(err);
      this.busyAction = '';
      return;
    }
    this.toast(kind === 'fetch' ? '已获取远端' : (kind === 'pull' ? '已拉取' : '已推送'));
    await this.reloadAfterWrite(verb + '已完成');
    this.busyAction = '';
  }

  private openCommitSheet(): void {
    if (this.ioBusy()) {
      return;
    }
    if (this.stagedChanges().length === 0) {
      this.toast('先暂存要提交的变更');
      return;
    }
    this.commitError = '';
    this.commitOpen = true;
  }

  private async doGenerate(): Promise<void> {
    if (this.generating || this.committing) {
      return;
    }
    this.generating = true;
    this.commitError = '';
    try {
      const result: GitGeneratedMessage = await generateCommitMessage(this.service,
        this.executionHost, this.worktreeId);
      if (result.success && result.message.length > 0) {
        this.commitText = result.message;
      } else if (result.canceled) {
        this.commitError = '已取消生成';
      } else {
        this.commitError = result.error.length > 0 ? result.error : '生成提交信息失败';
      }
    } catch (err) {
      this.commitError = '生成失败：' + errorTextOf(err);
    }
    this.generating = false;
  }

  private async doCommit(): Promise<void> {
    const message = this.commitText.trim();
    if (message.length === 0 || this.committing || this.generating) {
      return;
    }
    this.committing = true;
    this.commitError = '';
    let outcome: GitCommitOutcome = new GitCommitOutcome();
    try {
      outcome = await commitStaged(this.service, this.executionHost, this.worktreeId, message);
    } catch (err) {
      this.commitError = '提交失败：' + errorTextOf(err);
      this.committing = false;
      return;
    }
    if (!outcome.success) {
      this.commitError = outcome.error.length > 0 ? outcome.error : '提交失败';
      this.committing = false;
      return;
    }
    // Committed: close the sheet only after the write is confirmed, then refresh separately.
    this.commitOpen = false;
    this.commitText = '';
    this.toast('已提交');
    this.history = [];
    this.expandedSha = '';
    this.commitFiles = [];
    await this.reloadAfterWrite('已提交');
    this.committing = false;
  }

  @Builder
  header() {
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
        .onClick((): void => { this.onBack(); })
      Column({ space: 1 }) {
        Text('源码管理')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .width('100%')
        Text(this.workspaceName.length > 0 ? this.workspaceName : this.worktreeId)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(this.loading ? '…' : '↻')
        .fontSize(17)
        .fontColor($r('app.color.ink_soft'))
        .width(38)
        .height(38)
        .textAlign(TextAlign.Center)
        .borderRadius(19)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
        .onClick((): void => { this.reload(); })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: this.topPad() + 6, bottom: 4 })
  }

  @Builder
  branchBar() {
    Row({ space: 8 }) {
      Row({ space: 6 }) {
        Text('⑂')
          .fontSize(12)
          .fontColor($r('app.color.ink_soft'))
        Text(this.currentBranch.length > 0 ? this.currentBranch : (this.branch.length > 0 ?
          this.branch : '未命名分支'))
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        if (this.hasUpstream) {
          Text('↑' + this.ahead + ' ↓' + this.behind)
            .fontSize(11)
            .fontColor($r('app.color.muted'))
        }
      }
      .padding({ left: 10, right: 10, top: 5, bottom: 5 })
      .borderRadius(12)
      .backgroundBlurStyle(GLASS_BLUR_THIN)
      .border({ width: 1, color: $r('app.color.card_border') })
      .constraintSize({ maxWidth: 190 })

      Blank()

      Text(this.busyAction === 'fetch' ? '…' : '获取')
        .fontSize(11)
        .fontColor($r('app.color.ink_soft'))
        .height(28)
        .padding({ left: 10, right: 10 })
        .borderRadius(14)
        .textAlign(TextAlign.Center)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
        .onClick((): void => { this.doSync('fetch'); })
      Text(this.busyAction === 'pull' ? '…' : '拉取')
        .fontSize(11)
        .fontColor($r('app.color.ink_soft'))
        .height(28)
        .padding({ left: 10, right: 10 })
        .borderRadius(14)
        .textAlign(TextAlign.Center)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
        .onClick((): void => { this.doSync('pull'); })
      Text(this.busyAction === 'push' ? '…' : '推送')
        .fontSize(11)
        .fontColor($r('app.color.ink_soft'))
        .height(28)
        .padding({ left: 10, right: 10 })
        .borderRadius(14)
        .textAlign(TextAlign.Center)
        .backgroundBlurStyle(GLASS_BLUR_THIN)
        .border({ width: 1, color: $r('app.color.card_border') })
        .onClick((): void => { this.doSync('push'); })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 4 })
  }

  @Builder
  segment(label: string, index: number) {
    Text(label)
      .fontSize(12)
      .fontWeight(this.tab === index ? FontWeight.Medium : FontWeight.Normal)
      .fontColor(this.tab === index ? $r('app.color.on_primary_action') : $r('app.color.ink_soft'))
      .height(32)
      .padding({ left: 14, right: 14 })
      .borderRadius(16)
      .textAlign(TextAlign.Center)
      .backgroundColor(this.tab === index ? $r('app.color.primary_action') : Color.Transparent)
      .backgroundBlurStyle(this.tab === index ? BlurStyle.NONE : GLASS_BLUR_THIN)
      .systemMaterial(glassThin())
      .border({ width: this.tab === index ? 0 : 1, color: $r('app.color.card_border') })
      .scale({ x: this.tab === index ? 1 : 0.98, y: this.tab === index ? 1 : 0.98 })
      .animation({ curve: curves.springMotion(0.4, 0.9) })
      .onClick((): void => { this.selectTab(index); })
  }

  @Builder
  segments() {
    Row({ space: 6 }) {
      this.segment('变更' + (this.entries.length > 0 ? ' ' + this.entries.length : ''), TAB_CHANGES)
      this.segment('历史', TAB_HISTORY)
      this.segment('分支', TAB_BRANCHES)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 8, bottom: 6 })
  }

  private statusTint(status: string): ResourceColor {
    if (status === 'added' || status === 'copied') {
      return $r('app.color.notice_success');
    }
    if (status === 'deleted') {
      return $r('app.color.danger');
    }
    if (status === 'untracked') {
      return $r('app.color.faint');
    }
    return $r('app.color.notice_warning');
  }

  @Builder
  statusBadge(change: GitChange) {
    Text(statusGlyph(change.status))
      .fontSize(11)
      .fontWeight(FontWeight.Bold)
      .fontColor(this.statusTint(change.status))
      .width(22)
      .height(22)
      .textAlign(TextAlign.Center)
      .borderRadius(7)
      .backgroundColor($r('app.color.subtle'))
  }

  @Builder
  changeRow(change: GitChange, staged: boolean) {
    Row({ space: 10 }) {
      this.statusBadge(change)
      Column({ space: 2 }) {
        Text(fileNameOf(change.path))
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(change.status === 'deleted' ? $r('app.color.muted') : $r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(folderOf(change.path).length > 0 ? folderOf(change.path) :
          (change.conflict ? '未解决冲突' : (change.area === 'untracked' ? '未跟踪' : '')))
          .fontSize(11)
          .fontColor(change.conflict ? $r('app.color.danger') : $r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      if (change.added >= 0 || change.removed >= 0) {
        Text('+' + change.added + ' −' + change.removed)
          .fontSize(10)
          .fontColor($r('app.color.faint'))
      }
      if (this.busyAction === (staged ? 'u|' : 's|') + change.path) {
        LoadingProgress().width(16).height(16).color($r('app.color.muted'))
      } else if (!change.conflict) {
        Text(staged ? '−' : '＋')
          .fontSize(15)
          .fontColor($r('app.color.ink_soft'))
          .width(30)
          .height(30)
          .textAlign(TextAlign.Center)
          .borderRadius(15)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .onClick((): void => { this.doStage(change, !staged); })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 10, top: 9, bottom: 9 })
    .borderRadius(16)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .scale({ x: this.pressed === change.path ? 0.985 : 1, y: this.pressed === change.path ? 0.985 : 1 })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => {
      if (this.suppressTap) {
        return;
      }
      this.openDiff(change);
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressed = change.path;
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = '';
      }
    })
    .gesture(LongPressGesture().onAction((event: GestureEvent): void => {
      this.suppressTap = true;
      setTimeout((): void => { this.suppressTap = false; }, 800);
      this.confirmDiscard(change);
    }))
  }

  @Builder
  sectionHeader(title: string, count: number, bulkLabel: string, bulkId: string) {
    Row({ space: 8 }) {
      Text(title)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.muted'))
      Text(count + '')
        .fontSize(11)
        .fontColor($r('app.color.faint'))
      Blank()
      if (count > 0) {
        Text(this.busyAction === bulkId ? '…' : bulkLabel)
          .fontSize(11)
          .fontColor($r('app.color.ink_soft'))
          .height(24)
          .padding({ left: 8, right: 8 })
          .borderRadius(12)
          .textAlign(TextAlign.Center)
          .onClick((): void => {
            if (bulkId === 'stage-all') {
              this.stageAll();
            } else {
              this.unstageAll();
            }
          })
      }
    }
    .width('100%')
    .padding({ left: 4, right: 4, top: 8 })
  }

  @Builder
  changesView() {
    Scroll() {
      Column({ space: 7 }) {
        if (this.readError.length > 0) {
          Text('读取状态出错：' + this.readError)
            .fontSize(11)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(9)
            .borderRadius(10)
            .backgroundColor($r('app.color.error_surface'))
        }
        if (this.entries.length === 0 && !this.loading) {
          Column({ space: 6 }) {
            Text('工作区干净')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor($r('app.color.ink_soft'))
            Text('没有未提交的变更')
              .fontSize(11)
              .fontColor($r('app.color.faint'))
          }
          .width('100%')
          .padding({ top: 60 })
        }
        if (this.unstagedChanges().length > 0) {
          this.sectionHeader('未暂存', this.unstagedChanges().length, '全部暂存', 'stage-all')
          ForEach(this.unstagedChanges(), (change: GitChange): void => {
            this.changeRow(change, false);
          }, (change: GitChange): string => 'u|' + change.path + '|' + change.status)
        }
        if (this.stagedChanges().length > 0) {
          this.sectionHeader('已暂存', this.stagedChanges().length, '全部取消', 'unstage-all')
          ForEach(this.stagedChanges(), (change: GitChange): void => {
            this.changeRow(change, true);
          }, (change: GitChange): string => 's|' + change.path + '|' + change.status)
        }
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 2, bottom: 12 })
    }
    .align(Alignment.Top)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  commitRow(commit: GitCommitInfo) {
    Column({ space: 0 }) {
      Row({ space: 10 }) {
        Text(commit.shortSha)
          .fontSize(11)
          .fontFamily('monospace')
          .fontColor($r('app.color.transitioning'))
          .width(58)
        Column({ space: 2 }) {
          Text(commit.subject.length > 0 ? commit.subject : '(无提交说明)')
            .fontSize(14)
            .fontColor($r('app.color.ink'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          Text((commit.author.length > 0 ? commit.author : '未知作者') +
            (commit.timestamp > 0 ? ' · ' + relativeTimeOf(commit.timestamp) : ''))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text(this.expandedSha === commit.sha ? '⌃' : '⌄')
          .fontSize(14)
          .fontColor($r('app.color.faint'))
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 10, bottom: 10 })

      if (this.expandedSha === commit.sha) {
        Column({ space: 5 }) {
          if (this.commitFilesLoading) {
            Row({ space: 6 }) {
              LoadingProgress().width(14).height(14).color($r('app.color.muted'))
              Text('读取文件…').fontSize(11).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding({ left: 4 })
          } else if (this.commitFiles.length === 0) {
            Text('该提交没有文件变更').fontSize(11).fontColor($r('app.color.faint'))
              .width('100%').padding({ left: 4 })
          }
          ForEach(this.commitFiles, (file: GitChange): void => {
            Row({ space: 8 }) {
              this.statusBadge(file)
              Text(file.path)
                .fontSize(12)
                .fontFamily('monospace')
                .fontColor($r('app.color.ink_soft'))
                .layoutWeight(1)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .width('100%')
            .padding({ left: 4, right: 4, top: 2, bottom: 2 })
          }, (file: GitChange): string => commit.sha + '|' + file.path)
        }
        .width('100%')
        .padding({ left: 12, right: 12, bottom: 10 })
      }
    }
    .width('100%')
    .borderRadius(16)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .animation({ curve: SPRING_SOFT })
    .onClick((): void => { this.toggleCommit(commit); })
  }

  @Builder
  historyView() {
    Scroll() {
      Column({ space: 7 }) {
        if (this.historyLoading && this.history.length === 0) {
          Row({ space: 8 }) {
            LoadingProgress().width(18).height(18).color($r('app.color.muted'))
            Text('读取提交历史…').fontSize(12).fontColor($r('app.color.muted'))
          }
          .width('100%')
          .padding({ top: 30, left: 4 })
        } else if (this.history.length === 0) {
          Text('暂无提交记录').fontSize(12).fontColor($r('app.color.faint'))
            .width('100%').padding({ top: 30, left: 4 })
        }
        ForEach(this.history, (commit: GitCommitInfo): void => {
          this.commitRow(commit);
        }, (commit: GitCommitInfo): string => commit.sha)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 2, bottom: 12 })
    }
    .align(Alignment.Top)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  branchRow(name: string) {
    Row({ space: 10 }) {
      Text('⑂')
        .fontSize(13)
        .fontColor(this.currentBranch === name ? $r('app.color.running') : $r('app.color.faint'))
      Text(name)
        .fontSize(14)
        .fontWeight(this.currentBranch === name ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.currentBranch === name ? $r('app.color.ink') : $r('app.color.ink_soft'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.currentBranch === name) {
        Text('当前')
          .fontSize(10)
          .fontColor($r('app.color.running'))
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .borderRadius(9)
          .backgroundColor($r('app.color.subtle'))
      } else if (this.busyAction === 'checkout|' + name) {
        LoadingProgress().width(16).height(16).color($r('app.color.muted'))
      } else {
        Text('切换')
          .fontSize(11)
          .fontColor($r('app.color.ink_soft'))
          .height(26)
          .padding({ left: 10, right: 10 })
          .borderRadius(13)
          .textAlign(TextAlign.Center)
          .backgroundBlurStyle(GLASS_BLUR_THIN)
          .border({ width: 1, color: $r('app.color.card_border') })
          .onClick((): void => { this.requestCheckout(name); })
      }
    }
    .width('100%')
    .padding({ left: 12, right: 10, top: 9, bottom: 9 })
    .borderRadius(16)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  branchesView() {
    Scroll() {
      Column({ space: 7 }) {
        if (this.branches.length === 0) {
          Text('暂无本地分支').fontSize(12).fontColor($r('app.color.faint'))
            .width('100%').padding({ top: 30, left: 4 })
        }
        ForEach(this.branches, (name: string): void => {
          this.branchRow(name);
        }, (name: string): string => name)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 2, bottom: 12 })
    }
    .align(Alignment.Top)
    .layoutWeight(1)
    .width('100%')
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  bottomBar() {
    Row({ space: 10 }) {
      Button(this.committing ? '提交中…' : '提交变更 (' + this.stagedChanges().length + ')')
        .layoutWeight(1)
        .height(44)
        .fontSize(13)
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor(this.stagedChanges().length > 0 ? $r('app.color.primary_action') :
          $r('app.color.faint'))
        .borderRadius(16)
        .enabled(this.stagedChanges().length > 0 && !this.ioBusy() && !this.committing)
        .onClick((): void => { this.openCommitSheet(); })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 6, bottom: this.bottomPad() + 8 })
  }

  @Builder
  contentView() {
    if (this.tab === TAB_CHANGES) {
      this.changesView()
    } else if (this.tab === TAB_HISTORY) {
      this.historyView()
    } else {
      this.branchesView()
    }
  }

  @Builder
  diffRow(line: GitDiffLine) {
    Row({ space: 0 }) {
      Text(line.kind === LINE_ADD ? '+' : (line.kind === LINE_DELETE ? '−' : '·'))
        .fontSize(12)
        .fontFamily('monospace')
        .fontColor(line.kind === LINE_ADD ? $r('app.color.notice_success')
          : (line.kind === LINE_DELETE ? $r('app.color.danger') : $r('app.color.faint')))
        .width(16)
        .textAlign(TextAlign.Center)
      Text(line.text.length > 0 ? line.text : ' ')
        .fontSize(12)
        .lineHeight(18)
        .fontFamily('monospace')
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .padding({ left: 2 })
    }
    .padding({ top: 1, bottom: 1 })
    .backgroundColor(line.kind === LINE_ADD ? $r('app.color.diff_add')
      : (line.kind === LINE_DELETE ? $r('app.color.diff_del') : Color.Transparent))
  }

  @Builder
  diffOverlay() {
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
          .onClick((): void => { this.diffOpen = false; })
        Column({ space: 1 }) {
          Text(this.diffTitle)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.diffSubtitle)
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .width('100%')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: this.topPad() + 6, bottom: 6 })

      if (this.diffLoading) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color($r('app.color.muted'))
          Text('读取差异…').fontSize(12).fontColor($r('app.color.muted'))
        }
        .width('100%')
        .padding({ top: 24, left: 18 })
      } else if (this.diffMessage.length > 0) {
        Text(this.diffMessage)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ top: 24, left: 18 })
      } else {
        Scroll() {
          Scroll() {
            Column({ space: 0 }) {
              ForEach(this.diffLines, (line: GitDiffLine, index: number): void => {
                this.diffRow(line);
              }, (line: GitDiffLine, index: number): string => index + '|' + line.kind)
            }
            .alignItems(HorizontalAlign.Start)
            .padding({ bottom: this.bottomPad() + 16 })
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Auto)
          .width('100%')
        }
        .align(Alignment.Top)
        .layoutWeight(1)
        .width('100%')
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        .padding({ left: 8, right: 8 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.canvas'))
  }

  @Builder
  commitSheet() {
    Column({ space: 12 }) {
      Text('提交变更')
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text('已暂存 ' + this.stagedChanges().length + ' 个文件')
        .fontSize(11)
        .fontColor($r('app.color.muted'))
        .width('100%')
      TextArea({ text: $$this.commitText, placeholder: '提交信息' })
        .height(110)
        .fontSize(13)
        .borderRadius(12)
        .onChange((): void => { this.commitError = ''; })
      if (this.commitError.length > 0) {
        Text(this.commitError)
          .fontSize(11)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding(8)
          .borderRadius(9)
          .backgroundColor($r('app.color.error_surface'))
      }
      Row({ space: 10 }) {
        Button(this.generating ? '生成中…' : '生成')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.ink_soft'))
          .backgroundColor(Color.Transparent)
          .border({ width: 1, color: $r('app.color.card_border') })
          .borderRadius(16)
          .enabled(!this.generating && !this.committing)
          .onClick((): void => { this.doGenerate(); })
        Button(this.committing ? '提交中…' : '提交')
          .layoutWeight(1)
          .height(42)
          .fontSize(13)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(16)
          .enabled(!this.committing && !this.generating && this.commitText.trim().length > 0)
          .onClick((): void => { this.doCommit(); })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 8, bottom: this.bottomPad() + 12 })
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column() {
        this.header()
        this.branchBar()
        this.segments()
        if (this.errorText.length > 0) {
          Text(this.errorText)
            .fontSize(11)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(10)
            .margin({ left: 16, right: 16, bottom: 4 })
            .borderRadius(10)
            .backgroundColor($r('app.color.error_surface'))
        }
        this.contentView()
        if (this.tab === TAB_CHANGES) {
          this.bottomBar()
        }
      }
      .width('100%')
      .height('100%')
      .animation({ curve: curves.springMotion(0.4, 0.9) })

      if (this.diffOpen) {
        this.diffOverlay()
      }
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.commitOpen, this.commitSheet(), {
      height: 360,
      dragBar: true,
      showClose: true,
      backgroundColor: $r('app.color.dialog'),
      onDisappear: (): void => { this.commitOpen = false; }
    })
  }
}