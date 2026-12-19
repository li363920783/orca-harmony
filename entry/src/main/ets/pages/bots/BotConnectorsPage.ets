/**
 * Connectors: Slack, Linear, GitHub, Google and Composio — each row's accounts and its actions on this
 * page, so the phone can set them up without the desktop. Every call is on the phone allow-list:
 * `bots.slack.*`, `bots.linear.*`, `bots.github.*`, `bots.connect.*`, `google.*`, `bots.composio.*`.
 */
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { BotConfig, ConnectTrip, readBot, startConnectorConnect } from '../../orca/app/botApi';
import {
  ComposioAppInfo, ComposioConnection, ComposioKey, ComposioPendingConnect, ComposioReading,
  ConnectEnd, GitHubInstall, GitHubLinkedUser, GitHubReading, GoogleAccount, GoogleBotAnswer,
  GoogleReading, GoogleSignIn, LinearWorkspace, OkAnswer, SlackTeam, cancelConnect,
  cancelGoogleSignIn, connectComposioApp, disconnectComposioApp, disconnectGoogle, readComposio,
  readComposioApps, readComposioKey, readGitHub, readGoogle, readLinear, readSlack, removeSlack,
  saveComposioKey, saveSlackGrant, setGitHubDefaultBot, setGoogleDefault, setGoogleForBot,
  setLinearDefaultBot, setSlackPostAs, setUpSlackApp, startGoogleSignIn, unlinkGitHub, unlinkLinear,
  waitConnect, waitGoogleSignIn
} from '../../orca/app/connectorsApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS, BOT_ROW_ICON_BG } from './BotPageHeader';

/** Android's TRIP_MS: a connect trip or a Google sign-in older than this is given up. */
const TRIP_MS: number = 10 * 60 * 1000;
/** Android's RETRY_MS between two looks at a trip. */
const RETRY_MS: number = 2000;
const SOURCE_LINEAR: string = 'linear';
const SOURCE_GITHUB: string = 'github';
const SLACK_TOKEN_HINT: string = 'xoxe-…（Slack 应用的 refresh token）';

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout((): void => { resolve(); }, ms);
  });
}

@ComponentV2
export struct BotConnectorsPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local busy: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local insets: WindowInsets = windowInsets();
  @Local config: BotConfig | undefined = undefined;

  @Local slack: SlackTeam[] = [];
  @Local slackError: string = '';
  @Local slackToken: string = '';

  @Local linear: LinearWorkspace[] = [];
  @Local linearInstallUrl: string = '';
  @Local linearError: string = '';

  @Local github: GitHubReading = new GitHubReading();
  @Local google: GoogleReading = new GoogleReading();
  @Local composio: ComposioReading = new ComposioReading();
  @Local composioKey: ComposioKey = new ComposioKey();
  @Local composioKeyDraft: string = '';
  @Local apps: ComposioAppInfo[] = [];
  @Local appSearch: string = '';
  @Local appsBusy: boolean = false;

  /** What is running here, so leaving the page stops waiting for it. */
  @Local tripId: string = '';
  @Local tripSource: string = '';
  @Local googleFlowId: string = '';
  @Local leaving: boolean = false;

  aboutToAppear(): void {
    this.load();
  }

  aboutToDisappear(): void {
    this.leaving = true;
    this.stopFlows();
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
    // Each connector is independent: one failed read must not skip the rest or mix old/new silently.
    const failures: string[] = [];
    try {
      const slack = await readSlack(this.service, this.hostId, this.bot.id);
      this.slack = slack.teams;
      this.slackError = slack.ok ? '' : slack.error;
    } catch (err) {
      this.slackError = '读取失败：' + hostErrorText(err);
      failures.push('Slack');
    }
    try {
      const linear = await readLinear(this.service, this.hostId);
      this.linear = linear.workspaces;
      this.linearInstallUrl = linear.installUrl;
      this.linearError = linear.ok ? '' : linear.error;
    } catch (err) {
      this.linearError = '读取失败：' + hostErrorText(err);
      failures.push('Linear');
    }
    try {
      this.github = await readGitHub(this.service, this.hostId);
    } catch (err) {
      failures.push('GitHub');
    }
    try {
      this.google = await readGoogle(this.service, this.hostId, false);
    } catch (err) {
      failures.push('Google');
    }
    try {
      this.composio = await readComposio(this.service, this.hostId, this.bot.id);
    } catch (err) {
      failures.push('Composio');
    }
    try {
      this.composioKey = await readComposioKey(this.service, this.hostId);
    } catch (err) {
      failures.push('Composio 密钥');
    }
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      this.config = config !== null ? config : undefined;
    } catch (err) {
      failures.push('机器人配置');
    }
    if (failures.length > 0) {
      this.errorText = '部分读取失败：' + failures.join('、') + '（失败区块可能仍是上次的内容）';
    }
    this.loading = false;
  }

  private toast(message: string): void {
    promptAction.showToast({ message: message });
  }

  private openUrl(url: string): void {
    if (url.length === 0) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.openLink(url).then((): void => {}, (err: Error): void => {
        this.toast('打开浏览器失败，请复制链接手动打开：' + url);
      });
    } catch (err) {
      this.toast('打开浏览器失败，请复制链接手动打开：' + url);
    }
  }

  private stopFlows(): void {
    const trip = this.tripId;
    const source = this.tripSource;
    const flow = this.googleFlowId;
    this.tripId = '';
    this.tripSource = '';
    this.googleFlowId = '';
    if (trip.length > 0 && source.length > 0) {
      cancelConnect(this.service, this.hostId, source).then((): void => {}, (): void => {});
    }
    if (flow.length > 0) {
      cancelGoogleSignIn(this.service, this.hostId, flow).then((): void => {}, (): void => {});
    }
  }

  /** Linear's and GitHub's trip: the host runs it, its page opens here, and we wait until it ends. */
  private async runTrip(source: string): Promise<void> {
    if (this.busy || this.tripId.length > 0) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    try {
      const trip: ConnectTrip = await startConnectorConnect(this.service, this.hostId, source);
      if (trip.errorText.length > 0) {
        this.errorText = '连接失败：' + trip.errorText;
      } else {
        this.tripId = trip.tripId;
        this.tripSource = source;
        this.openUrl(trip.authorizeUrl);
        this.notice = '已打开授权页；在浏览器里完成后这里会自动更新。';
        const until = Date.now() + TRIP_MS;
        while (this.tripId.length > 0 && !this.leaving && Date.now() < until) {
          const end: ConnectEnd = await waitConnect(this.service, this.hostId, this.tripId);
          if (end.state !== 'done') {
            continue;
          }
          this.tripId = '';
          this.tripSource = '';
          if (end.ok) {
            this.notice = end.signedInAs.length > 0 ? '已连接：' + end.signedInAs : '已连接。';
          } else {
            this.errorText = '连接失败：' + (end.error.length > 0 ? end.error : '未知原因');
          }
        }
      }
    } catch (err) {
      this.errorText = '连接失败：' + hostErrorText(err);
    }
    this.tripId = '';
    this.tripSource = '';
    this.busy = false;
    await this.load();
  }

  /** Google's own sign-in: the host keeps the flow, its page opens here, and we wait on it. */
  private async runGoogle(account: string): Promise<void> {
    if (this.busy || this.googleFlowId.length > 0) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    let status: GoogleSignIn = await startGoogleSignIn(this.service, this.hostId, account);
    if (!status.ok) {
      this.errorText = '登录失败：' + status.error;
      this.busy = false;
      return;
    }
    this.googleFlowId = status.flowId;
    let opened = false;
    const until = Date.now() + TRIP_MS;
    while (this.googleFlowId.length > 0 && !this.leaving && Date.now() < until) {
      if (!opened && status.authorizeUrl.length > 0) {
        this.openUrl(status.authorizeUrl);
        opened = true;
        this.notice = '已打开 Google 授权页；允许后这里会自动更新。';
      }
      if (status.phase === 'signedIn') {
        this.notice = status.email.length > 0 ? '已登录：' + status.email : '已登录。';
        break;
      }
      if (status.phase === 'failed') {
        this.errorText = '登录失败：' + (status.error.length > 0 ? status.error : '未知原因');
        break;
      }
      if (status.phase === 'cancelled') {
        this.notice = '已取消登录。';
        break;
      }
      status = await waitGoogleSignIn(this.service, this.hostId, this.googleFlowId,
        status.revision);
      if (!status.ok) {
        this.errorText = '登录失败：' + status.error;
        break;
      }
    }
    this.googleFlowId = '';
    this.busy = false;
    await this.load();
  }

  /** One owner action: a toast for its outcome, then everything read again. */
  private async act(send: () => Promise<OkAnswer>, done: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    let failure = '';
    try {
      const answer = await send();
      if (!answer.ok) {
        failure = answer.error;
      }
    } catch (err) {
      failure = hostErrorText(err);
    }
    if (failure.length > 0) {
      this.errorText = failure;
      this.toast(failure);
      this.busy = false;
      return;
    }
    this.toast(done);
    await this.load();
    if (this.errorText.length > 0) {
      this.errorText = done + '，但刷新连接器失败：' + this.errorText;
    }
    this.busy = false;
  }

  // ---- labels ----

  private slackTitle(team: SlackTeam): string {
    if (team.teamName.length > 0) {
      return team.teamName;
    }
    return team.teamId.length > 0 ? team.teamId : 'Slack 工作区';
  }

  private slackState(team: SlackTeam): string {
    if (team.state === 'installed') {
      if (team.updateNeeded) {
        return '已安装，但缺少新权限，需要重新安装';
      }
      return '已安装' + (team.installerName.length > 0 ? ' · ' + team.installerName + ' 安装' : '');
    }
    if (team.state === 'created') {
      return '应用已创建，等待安装';
    }
    if (team.state === 'uncertain') {
      return '上次安装没有确认完成';
    }
    if (team.state === 'grant_expired') {
      return '授权已过期，需要新的 token';
    }
    return '未创建应用';
  }

  private linearTitle(row: LinearWorkspace): string {
    if (row.name.length > 0) {
      return row.name;
    }
    return row.urlKey.length > 0 ? row.urlKey : row.workspaceId;
  }

  private googleLine(account: GoogleAccount): string {
    if (account.status === 'reconnect') {
      return '需要重新登录' + (account.reason.length > 0 ? '：' + account.reason : '');
    }
    if (account.problems.length > 0) {
      return '部分服务异常：' + account.problems.join('、');
    }
    return '已连接' + (account.services.length > 0 ? ' · ' + account.services.join('、') : '');
  }

  private keyLabel(): string {
    if (this.composioKey.key === 'ok') {
      return '已保存';
    }
    if (this.composioKey.key === 'rejected') {
      return 'Composio 拒绝了这把密钥';
    }
    if (this.composioKey.key === 'unreadable') {
      return '已保存，但这台电脑读不出来';
    }
    return '未设置';
  }

  private githubLine(install: GitHubInstall): string {
    return install.accountLogin +
      (install.repoCount < 0 ? ' · 全部仓库' : ' · ' + install.repoCount + ' 个仓库');
  }

  private ghLine(): string {
    if (this.github.gh === 'signed-in') {
      return '电脑上的 gh 已登录';
    }
    if (this.github.gh === 'signed-out') {
      return '电脑上的 gh 没登录';
    }
    if (this.github.gh === 'missing') {
      return '电脑上没装 gh';
    }
    return '';
  }

  private googleOn(): boolean {
    return this.config !== undefined && this.config.google;
  }

  // ---- actions ----

  private async saveToken(): Promise<void> {
    if (this.busy || this.slackToken.length === 0) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    let failure = '';
    let nextNotice = '';
    try {
      const saved = await saveSlackGrant(this.service, this.hostId, this.slackToken);
      if (!saved.ok) {
        failure = '保存 token 失败：' + saved.error;
      } else {
        this.slackToken = '';
        this.toast('token 已保存');
        const link = await setUpSlackApp(this.service, this.hostId, this.bot.id, saved.teamId);
        if (link.ok) {
          this.openUrl(link.authorizeUrl);
          nextNotice = '已打开 Slack 安装页；装好后回到本页点刷新。';
        } else {
          failure = 'token 已保存，但创建 Slack 应用失败：' + link.error;
        }
      }
    } catch (err) {
      failure = '保存失败：' + hostErrorText(err);
    }
    this.busy = false;
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '操作已完成，但刷新连接器失败：' + this.errorText;
    } else if (nextNotice.length > 0) {
      this.notice = nextNotice;
    }
  }

  private async setUpSlack(teamId: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const link = await setUpSlackApp(this.service, this.hostId, this.bot.id, teamId);
      if (link.ok) {
        this.openUrl(link.authorizeUrl);
        this.notice = '已打开 Slack 安装页；装好后回到本页点刷新。';
      } else {
        this.errorText = '创建 Slack 应用失败：' + link.error;
      }
    } catch (err) {
      this.errorText = '创建 Slack 应用失败：' + hostErrorText(err);
    }
    this.busy = false;
  }

  private async postAs(teamId: string, as: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    let failure = '';
    let nextNotice = '';
    try {
      const answer = await setSlackPostAs(this.service, this.hostId, this.bot.id, teamId, as);
      if (answer.ok) {
        if (answer.authorizeUrl.length > 0) {
          this.openUrl(answer.authorizeUrl);
          nextNotice = 'Slack 需要批准这次身份切换，已在浏览器里打开。';
        } else {
          this.toast('已切换发帖身份');
        }
      } else {
        failure = answer.error.length > 0 ? answer.error : '切换发帖身份失败';
      }
    } catch (err) {
      failure = '切换发帖身份失败：' + hostErrorText(err);
    }
    this.busy = false;
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '操作已完成，但刷新连接器失败：' + this.errorText;
    } else if (nextNotice.length > 0) {
      this.notice = nextNotice;
    }
  }

  private confirmSlackRemove(teamId: string): void {
    AlertDialog.show({
      title: '移除这个 Slack 工作区？',
      message: '这个机器人不再在这个工作区收发消息；Slack 里的应用本身不删。',
      autoCancel: true,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '移除',
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.act((): Promise<OkAnswer> =>
            removeSlack(this.service, this.hostId, this.bot.id, teamId), '已移除');
        }
      }
    });
  }

  private confirmGoogleDisconnect(account: string): void {
    AlertDialog.show({
      title: '断开 ' + account + '？',
      message: '这台电脑会忘掉它的授权，用到这个账号的机器人跟着失效。',
      autoCancel: true,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '断开',
        fontColor: $r('app.color.danger'),
        action: (): void => {
          this.act((): Promise<OkAnswer> =>
            disconnectGoogle(this.service, this.hostId, account), '已断开');
        }
      }
    });
  }

  private async setBotGoogle(on: boolean): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    let failure = '';
    let nextNotice = '';
    try {
      const answer: GoogleBotAnswer =
        await setGoogleForBot(this.service, this.hostId, this.bot.id, on);
      if (answer.ok) {
        this.toast(on ? '已开启' : '已关闭');
        nextNotice = answer.warning;
      } else {
        failure = answer.error.length > 0 ? answer.error : '保存失败';
      }
    } catch (err) {
      failure = '保存失败：' + hostErrorText(err);
    }
    this.busy = false;
    await this.load();
    if (failure.length > 0) {
      this.errorText = failure;
    } else if (this.errorText.length > 0) {
      this.errorText = '操作已完成，但刷新连接器失败：' + this.errorText;
    } else {
      this.notice = nextNotice;
    }
  }

  private async saveKey(): Promise<void> {
    if (this.busy || this.composioKeyDraft.length === 0) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const key = await saveComposioKey(this.service, this.hostId, this.bot.id,
        this.composioKeyDraft);
      if (key.key === 'ok') {
        this.composioKeyDraft = '';
        this.toast('密钥已保存');
        await this.load();
      } else if (key.key === 'rejected') {
        this.errorText = 'Composio 拒绝了这个密钥，请检查后重试。';
      } else {
        this.errorText = '保存失败：' + this.keyLabel();
      }
    } catch (err) {
      this.errorText = '保存失败：' + hostErrorText(err);
    }
    this.busy = false;
  }

  private async searchApps(): Promise<void> {
    if (this.appsBusy) {
      return;
    }
    this.appsBusy = true;
    this.errorText = '';
    try {
      const page = await readComposioApps(this.service, this.hostId, this.bot.id, this.appSearch, '');
      if (page.ok) {
        this.apps = page.apps;
        this.notice = page.apps.length === 0 ? '没有搜到应用。' : '';
      } else {
        this.errorText = '搜索失败：' + page.error;
      }
    } catch (err) {
      this.errorText = '搜索失败：' + hostErrorText(err);
    }
    this.appsBusy = false;
  }

  private async connectApp(slug: string): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      const link = await connectComposioApp(this.service, this.hostId, this.bot.id, slug);
      if (link.ok) {
        this.openUrl(link.url);
        this.notice = '已打开授权页；完成后回到本页点刷新。';
      } else {
        this.errorText = '连接失败：' + link.error;
      }
    } catch (err) {
      this.errorText = '连接失败：' + hostErrorText(err);
    }
    this.busy = false;
  }

  // ---- builders ----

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
  sectionTitle(text: string) {
    Text(text)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('app.color.muted'))
      .width('100%')
      .padding({ left: 6, top: 4 })
  }

  @Builder
  note(text: string) {
    Text(text)
      .fontSize(11)
      .fontColor($r('app.color.faint'))
      .width('100%')
      .padding({ left: 6, right: 6 })
  }

  @Builder
  line(text: string) {
    Text(text)
      .fontSize(12)
      .fontColor($r('app.color.muted'))
      .width('100%')
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 14, right: 14 })
  }

  @Builder
  field(placeholder: string, value: string, onChange: (text: string) => void) {
    TextInput({ placeholder: placeholder, text: value })
      .height(40)
      .fontSize(13)
      .borderRadius(12)
      .backgroundColor($r('app.color.subtle'))
      .onChange(onChange)
  }

  @Builder
  slackRow(team: SlackTeam) {
    Column({ space: 8 }) {
      Text(this.slackTitle(team))
        .fontSize(15)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      this.line(this.slackState(team))
      if (team.oauthFailure.length > 0) {
        this.line('上次授权被拒绝（' + team.oauthFailure + '），重新安装一次即可。')
      }
      Row({ space: 8 }) {
        this.actionButton(team.state === 'installed' ? '重新安装应用' : '创建并安装应用',
          !this.busy, true, (): void => { this.setUpSlack(team.teamId); })
      }
      if (team.state === 'installed') {
        this.line('发帖身份：' + (team.postAs === 'person' ? '操作的人' : '机器人本人') +
          (team.posterName.length > 0 ? ' · ' + team.posterName : ''))
        Row({ space: 8 }) {
          this.actionButton('机器人本人', !this.busy && team.postAs !== 'computer', false,
            (): void => { this.postAs(team.teamId, 'computer'); })
          this.actionButton('操作的人', !this.busy && team.postAs !== 'person', false,
            (): void => { this.postAs(team.teamId, 'person'); })
          this.actionButton('移除', !this.busy, false,
            (): void => { this.confirmSlackRemove(team.teamId); })
        }
        if (team.postAsPending.length > 0) {
          this.line('正在等 Slack 批准以「' + team.postAsPending + '」身份发帖。')
        }
      } else {
        Row({ space: 8 }) {
          this.actionButton('移除', !this.busy, false,
            (): void => { this.confirmSlackRemove(team.teamId); })
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  slackCard() {
    Column({ space: 10 }) {
      if (this.slack.length === 0) {
        this.line(this.slackError.length > 0 ? this.slackError : '还没有 Slack 工作区。')
      }
      ForEach(this.slack, (team: SlackTeam): void => {
        this.slackRow(team)
        this.divider()
      }, (team: SlackTeam): string => 'slack:' + team.teamId)
      this.line('添加工作区：在 api.slack.com/apps 打开这个机器人用的应用，复制 refresh token 贴到下面。')
      this.field(SLACK_TOKEN_HINT, this.slackToken, (text: string): void => {
        this.slackToken = text.trim();
      })
      Row({ space: 8 }) {
        this.actionButton('保存并创建应用', this.slackToken.length > 0 && !this.busy, true,
          (): void => { this.saveToken(); })
        this.actionButton('打开 Slack 应用页', !this.busy, false, (): void => {
          this.openUrl('https://api.slack.com/apps');
        })
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  linearRow(row: LinearWorkspace) {
    Column({ space: 8 }) {
      Text(this.linearTitle(row))
        .fontSize(15)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      this.line((row.installed ? '已安装' : '未安装') +
        (row.userName.length > 0 ? ' · ' + row.userName : '') +
        (row.defaultBotId === this.bot.id ? ' · 本机器人是默认' : ''))
      Row({ space: 8 }) {
        this.actionButton(row.defaultBotId === this.bot.id ? '取消默认' : '设为默认',
          !this.busy, false, (): void => {
            const next = row.defaultBotId === this.bot.id ? '' : this.bot.id;
            this.act((): Promise<OkAnswer> =>
              setLinearDefaultBot(this.service, this.hostId, row.workspaceId, next),
              next.length > 0 ? '已设为默认' : '已取消默认');
          })
        this.actionButton('解除关联', !this.busy, false, (): void => {
          this.act((): Promise<OkAnswer> =>
            unlinkLinear(this.service, this.hostId, row.workspaceId), '已解除关联');
        })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  linearCard() {
    Column({ space: 10 }) {
      if (this.linear.length === 0) {
        this.line(this.linearError.length > 0 ? this.linearError : '还没有 Linear 工作区。')
      }
      ForEach(this.linear, (row: LinearWorkspace): void => {
        this.linearRow(row)
        this.divider()
      }, (row: LinearWorkspace): string => 'linear:' + row.workspaceId)
      this.line('连接用这台电脑上登录的 Orca 账号授权，授权页会在手机的浏览器里打开。')
      Row({ space: 8 }) {
        this.actionButton(this.busy ? '连接中…' : '连接 Linear', !this.busy, true,
          (): void => { this.runTrip(SOURCE_LINEAR); })
        if (this.linearInstallUrl.length > 0) {
          this.actionButton('打开安装页', !this.busy, false,
            (): void => { this.openUrl(this.linearInstallUrl); })
        }
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  githubUserRow(user: GitHubLinkedUser) {
    Row({ space: 8 }) {
      Text(user.login)
        .fontSize(13)
        .fontColor($r('app.color.ink'))
        .layoutWeight(1)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      this.actionButton(user.defaultBotId === this.bot.id ? '取消默认' : '设为默认',
        !this.busy, false, (): void => {
          const next = user.defaultBotId === this.bot.id ? '' : this.bot.id;
          this.act((): Promise<OkAnswer> =>
            setGitHubDefaultBot(this.service, this.hostId, next, user.userId),
            next.length > 0 ? '已设为默认' : '已取消默认');
        })
      this.actionButton('解除关联', !this.busy, false, (): void => {
        this.act((): Promise<OkAnswer> =>
          unlinkGitHub(this.service, this.hostId, user.userId), '已解除关联');
      })
    }
    .width('100%')
  }

  @Builder
  githubCard() {
    Column({ space: 10 }) {
      if (!this.github.ok) {
        this.line(this.github.error)
      } else if (this.github.accountLogin.length === 0 && this.github.installs.length === 0) {
        this.line('这台电脑还没有安装 Orca 的 GitHub 应用。')
      }
      if (this.github.accountLogin.length > 0) {
        this.line('已登录 GitHub：' + this.github.accountLogin)
      }
      if (this.ghLine().length > 0) {
        this.line(this.ghLine())
      }
      ForEach(this.github.installs, (install: GitHubInstall): void => {
        this.line('组织 · ' + this.githubLine(install))
      }, (install: GitHubInstall): string => 'ghi:' + install.installationId)
      Row({ space: 8 }) {
        this.actionButton(this.busy ? '连接中…' : '添加访问权限', !this.busy, true,
          (): void => { this.runTrip(SOURCE_GITHUB); })
        if (this.github.installUrl.length > 0) {
          this.actionButton('打开安装页', !this.busy, false,
            (): void => { this.openUrl(this.github.installUrl); })
        }
      }
      if (this.github.accounts.length > 0) {
        this.divider()
        this.line('已关联的 GitHub 用户')
        ForEach(this.github.accounts, (user: GitHubLinkedUser): void => {
          this.githubUserRow(user)
        }, (user: GitHubLinkedUser): string => 'ghu:' + user.userId)
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  googleAccountRow(account: GoogleAccount) {
    Column({ space: 8 }) {
      Text(account.email)
        .fontSize(14)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      this.line(this.googleLine(account) +
        (account.email === this.google.defaultAccount ? ' · 默认账号' : ''))
      Row({ space: 8 }) {
        this.actionButton(account.status === 'reconnect' ? '重新登录' : '再次授权',
          !this.busy, false, (): void => { this.runGoogle(account.email); })
        if (account.email !== this.google.defaultAccount) {
          this.actionButton('设为默认', !this.busy, false, (): void => {
            this.act((): Promise<OkAnswer> =>
              setGoogleDefault(this.service, this.hostId, account.email), '已设为默认');
          })
        }
        this.actionButton('断开', !this.busy, false,
          (): void => { this.confirmGoogleDisconnect(account.email); })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  googleCard() {
    Column({ space: 10 }) {
      if (!this.google.ok) {
        this.line(this.google.error)
      } else if (!this.google.hasClient) {
        this.line('这台电脑还没有 Google OAuth 客户端，需要先在电脑上的 Orca 里配置。')
      } else if (this.google.accounts.length === 0) {
        this.line('这台电脑还没有登录 Google 账号。')
      }
      ForEach(this.google.accounts, (account: GoogleAccount): void => {
        this.googleAccountRow(account)
        this.divider()
      }, (account: GoogleAccount): string => 'g:' + account.email)
      Row({ space: 8 }) {
        this.actionButton(this.busy ? '登录中…' : '登录 Google 账号', !this.busy, true,
          (): void => { this.runGoogle(''); })
      }
      this.divider()
      this.line('机器人使用 Google：' + (this.googleOn() ? '已开启' : '未开启') +
        '（Gmail、日历、Drive）')
      Row({ space: 8 }) {
        this.actionButton('开启', !this.busy && !this.googleOn(), false,
          (): void => { this.setBotGoogle(true); })
        this.actionButton('关闭', !this.busy && this.googleOn(), false,
          (): void => { this.setBotGoogle(false); })
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  composioConnectionRow(row: ComposioConnection) {
    Column({ space: 8 }) {
      Text(row.name.length > 0 ? row.name : row.app)
        .fontSize(14)
        .fontColor($r('app.color.ink'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')
      this.line(row.status === 'active'
        ? '已连接' + (row.label.length > 0 ? ' · ' + row.label : '')
        : '状态：' + row.status)
      Row({ space: 8 }) {
        this.actionButton('断开', !this.busy, false, (): void => {
          this.act((): Promise<OkAnswer> =>
            disconnectComposioApp(this.service, this.hostId, this.bot.id, row.id), '已断开');
        })
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  composioAppRow(app: ComposioAppInfo) {
    Row({ space: 8 }) {
      Column({ space: 2 }) {
        Text(app.name.length > 0 ? app.name : app.slug)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
        Text(app.description)
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .maxLines(2)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      this.actionButton(app.signIn === 'none' ? '添加' : '连接', !this.busy, true,
        (): void => { this.connectApp(app.slug); })
    }
    .width('100%')
  }

  @Builder
  composioCard() {
    Column({ space: 10 }) {
      this.line('密钥：' + this.keyLabel() + '（这台电脑上一次设置，所有机器人共用）')
      this.field('粘贴 Composio API key', this.composioKeyDraft, (text: string): void => {
        this.composioKeyDraft = text.trim();
      })
      Row({ space: 8 }) {
        this.actionButton('保存密钥', this.composioKeyDraft.length > 0 && !this.busy, true,
          (): void => { this.saveKey(); })
        this.actionButton('打开 Composio', !this.busy, false, (): void => {
          this.openUrl('https://app.composio.dev');
        })
      }
      this.divider()
      if (this.composio.connections.length === 0) {
        this.line('还没有连接的 Composio 应用。')
      }
      ForEach(this.composio.connections, (row: ComposioConnection): void => {
        this.composioConnectionRow(row)
        this.divider()
      }, (row: ComposioConnection): string => 'composio:' + row.id)
      ForEach(this.composio.pending, (row: ComposioPendingConnect): void => {
        this.line('等待授权：' + row.app)
      }, (row: ComposioPendingConnect): string => 'cp:' + row.app)
      if (this.composioKey.key !== 'ok') {
        this.line('先保存 Composio 密钥，才能搜索和连接应用。')
      } else {
        Row({ space: 8 }) {
          this.field('搜索应用，例如 gmail', this.appSearch, (text: string): void => {
            this.appSearch = text.trim();
          })
          this.actionButton(this.appsBusy ? '搜索中…' : '搜索', !this.appsBusy, true,
            (): void => { this.searchApps(); })
        }
        ForEach(this.apps, (app: ComposioAppInfo): void => {
          this.composioAppRow(app)
        }, (app: ComposioAppInfo): string => 'app:' + app.slug)
      }
    }
    .width('100%')
    .padding(14)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '连接器',
        topInset: this.topInset(),
        actionLabel: this.busy ? '' : '刷新',
        actionBusy: this.busy,
        actionEnabled: !this.busy,
        onBack: (): void => {
          this.stopFlows();
          this.onBack();
        },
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
              Text('正在读取连接器…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            this.sectionTitle('Slack')
            this.slackCard()
            this.sectionTitle('Linear')
            this.linearCard()
            this.sectionTitle('GitHub')
            this.githubCard()
            this.sectionTitle('Google')
            this.googleCard()
            this.sectionTitle('Composio')
            this.composioCard()
            this.note('Webhooks 在机器人的「Webhooks」页里。')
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
