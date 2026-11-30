/**
 * One tool's page: what the desktop shows when its row opens, what its check found, its sign-in
 * from this phone (`bots.tools.signIn.*` for a tool Orca signs in to, `bots.tools.connect` for one
 * its agent's CLI holds), its edit through `bots.tools.update`, and Remove (asked first — on a
 * phone it is one stray tap away).
 */
import { common } from '@kit.AbilityKit';
import { promptAction } from '@kit.ArkUI';
import {
  BotToolDetails, BotToolEdit, BotToolInfo, BotToolProblem, ToolConnectStart, ToolContext,
  ToolSecretDraft, ToolSignInStart, ToolSignInStatus, ToolSignInView, cancelToolSignIn,
  connectBotTool, finishToolSignIn, finishToolSignInFlow, pastedQueryOf, readToolContext,
  readToolDetails, readToolProblems, readToolSignInStatus, removeBotTool, startToolSignIn,
  toolSecretRows, toolUrlOrigin, updateBotTool, waitToolSignIn
} from '../../orca/app/botApi';
import { hostErrorCode, hostErrorText, isGone } from '../../orca/app/hostErrors';
import { ConnectionService } from '../../orca/app/ConnectionService';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

/** Android's RETRY_MS: how often a waiting sign-in asks again after a dropped wait. */
const RETRY_MS: number = 2000;
/** Android's HELD_WATCH_MS: how long a CLI-held sign-in is watched before it is given up. */
const HELD_WATCH_MS: number = 10 * 60 * 1000;

function sleep(ms: number): Promise<void> {
  return new Promise<void>((resolve: () => void): void => {
    setTimeout((): void => { resolve(); }, ms);
  });
}

/** A failure code in the reader's words, as Android's botToolSignInFailureWords. */
function failureText(code: string, host: string): string {
  if (code === 'unsupported') {
    return '这个应用还不支持。';
  }
  if (code === 'unavailable') {
    return '联系不上这个应用。检查地址后再试。';
  }
  if (code === 'no-tool') {
    return '这个机器人已经没有这个工具了。';
  }
  if (code === 'desktop-only') {
    return '需要在' + host + '上的 Orca 里登录。';
  }
  if (code === 'denied') {
    return '没有获得授权。';
  }
  if (code === 'expired') {
    return '登录超时了，重新试一次。';
  }
  return '没能登录，重新试一次。';
}

/** One argument of a command tool, while it is edited. */
class ToolArgDraft {
  value: string = '';
}

@ComponentV2
export struct BotToolPage {
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Param botId: string = '';
  @Param tool: BotToolInfo = new BotToolInfo();
  @Event onBack: () => void = (): void => {};
  @Event onChanged: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local busy: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local details: BotToolDetails | undefined = undefined;
  @Local context: ToolContext | undefined = undefined;
  @Local problem: BotToolProblem | undefined = undefined;
  @Local checking: boolean = false;
  @Local insets: WindowInsets = windowInsets();

  /** The tool's name now, which a save can change. */
  @Local currentName: string = '';
  /** A sign-in is open in the browser and waiting for the pasted address. */
  @Local signingIn: boolean = false;
  @Local signingUrl: string = '';
  @Local signingFinishing: boolean = false;
  @Local pastedAddress: string = '';

  @Local editing: boolean = false;
  @Local editName: string = '';
  @Local editAddress: string = '';
  @Local editCommand: string = '';
  @Local editArgs: ToolArgDraft[] = [];
  @Local editHeaders: ToolSecretDraft[] = [];
  @Local editEnv: ToolSecretDraft[] = [];

  /** Which sign-in run the answers belong to; a cancel or a new run bumps it. */
  private flowGen: number = 0;
  private flowId: string = '';
  private flowRevision: number = 0;
  private flowExpiresAt: number = 0;
  /** Where the browser returns; a pasted address must be on it. */
  private flowRedirect: string = '';
  private leaving: boolean = false;

  aboutToAppear(): void {
    this.currentName = this.tool.name;
    this.load();
  }

  aboutToDisappear(): void {
    this.leaving = true;
    this.flowGen = this.flowGen + 1;
    this.cancelFlow();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private isHttp(): boolean {
    return this.details !== undefined && this.details.address.length > 0;
  }

  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    try {
      this.details = await readToolDetails(this.service, this.hostId, this.botId, this.currentName);
      this.fillEdit(this.details);
      this.errorText = '';
    } catch (err) {
      // The tool was deleted or renamed on the computer while this page was open. Do not keep
      // editing a value it no longer holds: say it in a toast (a banner would vanish with the
      // page) and go back, where the list re-reads the real state.
      if (isGone(hostErrorCode(err))) {
        promptAction.showToast({ message: '这个工具已经不在这个机器人上了。' });
        this.onChanged();
        this.onBack();
      } else {
        this.errorText = '读取工具值失败：' + hostErrorText(err);
      }
    }
    this.loading = false;
  }

  /** Starts the edit from what the host holds: saved values arrive as names only. */
  private fillEdit(details: BotToolDetails): void {
    this.editName = details.name;
    this.editAddress = details.address;
    this.editCommand = details.command;
    const args: ToolArgDraft[] = [];
    for (let i = 0; i < details.argList.length; i++) {
      const arg = new ToolArgDraft();
      arg.value = details.argList[i];
      args.push(arg);
    }
    this.editArgs = args;
    const rows: ToolSecretDraft[] = [];
    for (let i = 0; i < details.secretNames.length; i++) {
      const row = new ToolSecretDraft();
      row.key = details.secretNames[i];
      row.configured = true;
      rows.push(row);
    }
    this.editHeaders = details.address.length > 0 ? rows : [];
    this.editEnv = details.address.length > 0 ? [] : rows;
  }

  private openUrl(url: string): void {
    if (url.length === 0) {
      return;
    }
    try {
      const ctx = this.getUIContext().getHostContext() as common.UIAbilityContext;
      ctx.openLink(url).then((): void => {}, (): void => {
        this.errorText = '打开浏览器失败，请复制链接后手动打开：' + url;
      });
    } catch (err) {
      this.errorText = '打开浏览器失败，请复制链接后手动打开：' + url;
    }
  }

  /** Checks the bot's tools and keeps this one's problem, if the check named it. */
  private async check(): Promise<void> {
    if (this.checking || this.busy) {
      return;
    }
    this.checking = true;
    this.errorText = '';
    this.notice = '';
    try {
      const problems: BotToolProblem[] =
        await readToolProblems(this.service, this.hostId, this.botId, false);
      this.problem = undefined;
      for (let i = 0; i < problems.length; i++) {
        if (problems[i].name === this.currentName) {
          this.problem = problems[i];
          break;
        }
      }
      if (this.problem === undefined) {
        this.notice = '检查通过：这个工具没有发现问题。';
      }
      this.context = await readToolContext(this.service, this.hostId, this.botId);
    } catch (err) {
      this.errorText = '检查失败：' + hostErrorText(err);
    }
    this.checking = false;
  }

  private problemLine(problem: BotToolProblem): string {
    if (problem.detail.length > 0) {
      return problem.detail;
    }
    if (problem.kind === 'sign-in') {
      return '需要重新登录。';
    }
    if (problem.kind === 'unconfirmed') {
      return '没能确认它能否使用。';
    }
    return '这个工具启动不了。';
  }

  // ---- sign-in ----

  private cancelFlow(): void {
    const flow = this.flowId;
    this.flowId = '';
    this.flowRevision = 0;
    this.flowExpiresAt = 0;
    this.flowRedirect = '';
    this.signingIn = false;
    this.signingFinishing = false;
    if (flow.length > 0) {
      cancelToolSignIn(this.service, this.hostId, flow).then((): void => {}, (): void => {});
    }
  }

  /** Ends the sign-in shown and starts over, as Android's cancel does. */
  private cancel(): void {
    this.flowGen = this.flowGen + 1;
    this.cancelFlow();
    this.pastedAddress = '';
    this.errorText = '';
    this.notice = '';
  }

  /** A tool Orca signs in to: the host runs the attempt, this phone opens its page and pastes back. */
  private async startOwned(): Promise<void> {
    this.cancel();
    const gen = this.flowGen;
    this.busy = true;
    try {
      const start: ToolSignInStart = await startToolSignIn(this.service, this.hostId, this.botId,
        this.currentName, 'paste');
      if (gen !== this.flowGen) {
        if (start.flowId.length > 0) {
          cancelToolSignIn(this.service, this.hostId, start.flowId).then((): void => {},
            (): void => {});
        }
        return;
      }
      if (start.errorText.length > 0) {
        this.errorText = '登录失败：' + start.errorText;
      } else if (start.state === 'failed') {
        this.errorText = failureText(start.code, this.hostName());
      } else if (start.state === 'done') {
        this.notice = '已登录。';
        this.onChanged();
        await this.load();
      } else if (start.flowId.length > 0) {
        this.flowId = start.flowId;
        this.flowRevision = 0;
        this.flowExpiresAt = start.expiresAt;
        this.flowRedirect = start.redirectUri;
        this.signingUrl = start.authorizationUrl;
        this.signingIn = true;
        this.openUrl(start.authorizationUrl);
        this.notice = '已打开登录页面。完成后把浏览器停下的那条地址贴到下面。';
        this.follow(gen, start.flowId, start.expiresAt);
      } else {
        this.errorText = '登录失败：电脑没有返回登录地址。';
      }
    } catch (err) {
      this.errorText = '登录失败：' + hostErrorText(err);
    }
    this.busy = false;
  }

  /** Watches a host-run attempt until it ends, so the page updates without a tap. */
  private async follow(gen: number, flowId: string, expiresAt: number): Promise<void> {
    let revision = 0;
    while (gen === this.flowGen && !this.leaving && this.flowId === flowId) {
      let view: ToolSignInView | undefined = undefined;
      try {
        view = await waitToolSignIn(this.service, this.hostId, flowId, revision);
      } catch (err) {
        view = undefined;
      }
      if (gen !== this.flowGen || this.flowId !== flowId) {
        return;
      }
      if (view === undefined) {
        if (expiresAt > 0 && Date.now() > expiresAt) {
          this.settleFailed('expired');
          return;
        }
        await sleep(RETRY_MS);
        continue;
      }
      revision = view.revision;
      this.flowRevision = view.revision;
      if (view.authorizationUrl.length > 0) {
        this.signingUrl = view.authorizationUrl;
      }
      if (view.redirectUri.length > 0) {
        this.flowRedirect = view.redirectUri;
      }
      if (view.state === 'done') {
        this.flowId = '';
        this.signingIn = false;
        this.signingFinishing = false;
        this.pastedAddress = '';
        this.notice = '已登录。';
        this.problem = undefined;
        this.onChanged();
        await this.load();
        return;
      }
      if (view.state === 'failed') {
        this.settleFailed(view.code);
        return;
      }
      if (view.state === 'finishing') {
        this.signingFinishing = true;
      }
    }
  }

  private settleFailed(code: string): void {
    this.flowId = '';
    this.signingIn = false;
    this.signingFinishing = false;
    this.errorText = '登录失败：' + failureText(code, this.hostName());
  }

  private hostName(): string {
    return this.context !== undefined && this.context.platform.length > 0 ? '运行这台机器人的电脑' : '电脑';
  }

  /** A tool its agent's CLI holds: it names a page, and the address is sent back whole. */
  private async connect(): Promise<void> {
    this.cancel();
    const gen = this.flowGen;
    this.busy = true;
    try {
      const started: ToolConnectStart =
        await connectBotTool(this.service, this.hostId, this.botId, this.currentName);
      if (gen !== this.flowGen) {
        return;
      }
      if (started.authorizationUrl.length === 0) {
        this.errorText = failureText('desktop-only', this.hostName());
      } else {
        this.signingUrl = started.authorizationUrl;
        this.signingIn = true;
        this.openUrl(started.authorizationUrl);
        this.notice = '已打开登录页面。完成后把浏览器停下的那条地址贴到下面。';
      }
    } catch (err) {
      if (gen === this.flowGen) {
        const message = hostErrorText(err);
        this.errorText = message.indexOf('BOT_TOOL_SIGN_IN_NEEDS_UPDATE') >= 0
          ? '需要更新电脑上的 Orca 才能登录这个应用。'
          : '登录失败：' + message;
      }
    }
    this.busy = false;
  }

  /** Sends the pasted address back: a query for a host-run attempt, the address for a CLI's. */
  private async finish(): Promise<void> {
    const address = this.pastedAddress.trim();
    if (address.length === 0 || this.signingFinishing || this.busy) {
      return;
    }
    this.errorText = '';
    this.notice = '';
    if (!this.tool.hasSignIn) {
      await this.finishHeld(address);
      return;
    }
    if (this.flowId.length === 0) {
      this.errorText = '这次登录已经结束了，重新开始一次。';
      return;
    }
    const expected = this.signingRedirect();
    if (expected.length > 0 && toolUrlOrigin(address) !== expected) {
      this.errorText = '这条地址不是这次登录的返回地址。把浏览器最后停下的那条贴过来。';
      return;
    }
    const gen = this.flowGen;
    this.signingFinishing = true;
    try {
      const view: ToolSignInView = await finishToolSignInFlow(this.service, this.hostId,
        this.flowId, pastedQueryOf(address));
      if (gen !== this.flowGen) {
        return;
      }
      this.flowRevision = view.revision;
      if (view.state === 'failed') {
        this.signingFinishing = false;
        this.errorText = '登录失败：' + failureText(view.code, this.hostName());
      } else if (view.state === 'done') {
        this.flowId = '';
        this.signingIn = false;
        this.signingFinishing = false;
        this.pastedAddress = '';
        this.notice = '已登录。';
        this.problem = undefined;
        this.onChanged();
        await this.load();
      }
    } catch (err) {
      if (gen === this.flowGen) {
        this.signingFinishing = false;
        this.errorText = '登录失败：' + hostErrorText(err);
      }
    }
  }

  private signingRedirect(): string {
    return this.flowRedirect;
  }

  private async finishHeld(address: string): Promise<void> {
    const gen = this.flowGen;
    this.signingFinishing = true;
    try {
      await finishToolSignIn(this.service, this.hostId, this.botId, this.currentName, address);
    } catch (err) {
      if (gen === this.flowGen) {
        this.signingFinishing = false;
        this.errorText = '登录失败：' + hostErrorText(err);
      }
      return;
    }
    this.pastedAddress = '';
    this.notice = '已提交，正在等电脑那边完成登录…';
    await this.watchHeld(gen);
  }

  /** Asks `bots.tools.signInStatus` until the CLI's sign-in ends. */
  private async watchHeld(gen: number): Promise<void> {
    const deadline = Date.now() + HELD_WATCH_MS;
    while (gen === this.flowGen && !this.leaving && Date.now() < deadline) {
      let status: ToolSignInStatus | undefined = undefined;
      try {
        status = await readToolSignInStatus(this.service, this.hostId, this.botId,
          this.currentName);
      } catch (err) {
        status = undefined;
      }
      if (gen !== this.flowGen) {
        return;
      }
      const state = status !== undefined ? status.status : 'pending';
      if (state === 'done') {
        this.signingIn = false;
        this.signingFinishing = false;
        this.notice = '已登录。';
        this.problem = undefined;
        this.onChanged();
        await this.load();
        return;
      }
      if (state !== 'pending' && status !== undefined) {
        this.signingIn = false;
        this.signingFinishing = false;
        this.errorText = '登录失败：' + failureText(status.code, this.hostName());
        return;
      }
      await sleep(RETRY_MS);
    }
    this.signingFinishing = false;
    if (gen === this.flowGen && !this.leaving) {
      this.errorText = '登录超时了。在电脑上完成后回来点「检查」。';
    }
  }

  // ---- edit ----

  private drafts(): ToolSecretDraft[] {
    return this.isHttp() ? this.editHeaders : this.editEnv;
  }

  private setDrafts(next: ToolSecretDraft[]): void {
    if (this.isHttp()) {
      this.editHeaders = next;
    } else {
      this.editEnv = next;
    }
  }

  private copyDrafts(): ToolSecretDraft[] {
    const source = this.drafts();
    const next: ToolSecretDraft[] = [];
    for (let i = 0; i < source.length; i++) {
      const row = new ToolSecretDraft();
      row.key = source[i].key;
      row.value = source[i].value;
      row.configured = source[i].configured;
      next.push(row);
    }
    return next;
  }

  private setSecret(index: number, key: string, value: string): void {
    const next = this.copyDrafts();
    if (index < 0 || index >= next.length) {
      return;
    }
    next[index].key = key;
    next[index].value = value;
    this.setDrafts(next);
  }

  /** A renamed row leaves its saved value behind, so it needs a new one. */
  private keeps(row: ToolSecretDraft): boolean {
    return row.configured;
  }

  private addSecret(): void {
    const next = this.copyDrafts();
    next.push(new ToolSecretDraft());
    this.setDrafts(next);
  }

  private removeSecret(index: number): void {
    const next = this.copyDrafts();
    next.splice(index, 1);
    this.setDrafts(next);
  }

  private setArg(index: number, value: string): void {
    const next: ToolArgDraft[] = [];
    for (let i = 0; i < this.editArgs.length; i++) {
      const arg = new ToolArgDraft();
      arg.value = index === i ? value : this.editArgs[i].value;
      next.push(arg);
    }
    this.editArgs = next;
  }

  private addArg(): void {
    const next: ToolArgDraft[] = [];
    for (let i = 0; i < this.editArgs.length; i++) {
      const arg = new ToolArgDraft();
      arg.value = this.editArgs[i].value;
      next.push(arg);
    }
    next.push(new ToolArgDraft());
    this.editArgs = next;
  }

  private removeArg(index: number): void {
    const next: ToolArgDraft[] = [];
    for (let i = 0; i < this.editArgs.length; i++) {
      if (i !== index) {
        const arg = new ToolArgDraft();
        arg.value = this.editArgs[i].value;
        next.push(arg);
      }
    }
    this.editArgs = next;
  }

  /** A saved value can only be kept while the destination it was entered for stays the same. */
  private destinationChanged(): boolean {
    if (this.details === undefined) {
      return false;
    }
    const rows = this.drafts();
    let keeping = false;
    for (let i = 0; i < rows.length; i++) {
      if (rows[i].configured && rows[i].value.length === 0) {
        keeping = true;
        break;
      }
    }
    if (!keeping) {
      return false;
    }
    if (this.isHttp()) {
      return toolUrlOrigin(this.details.address) !== toolUrlOrigin(this.editAddress);
    }
    return this.details.command !== this.editCommand.trim();
  }

  private async save(): Promise<void> {
    if (this.details === undefined || this.busy) {
      return;
    }
    const name = this.editName.trim();
    if (name.length === 0) {
      this.errorText = '给这个工具起个名字。';
      return;
    }
    if (this.destinationChanged()) {
      this.errorText = '地址或命令改了，已保存的值要重新填一遍，或者把这些行删掉。';
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    const edit = new BotToolEdit();
    edit.name = this.currentName;
    edit.newName = name;
    edit.version = this.details.version;
    if (this.isHttp()) {
      edit.url = this.editAddress.trim();
    } else {
      edit.command = this.editCommand.trim();
      const args: string[] = [];
      for (let i = 0; i < this.editArgs.length; i++) {
        if (this.editArgs[i].value.length > 0) {
          args.push(this.editArgs[i].value);
        }
      }
      edit.args = args;
    }
    edit.secrets = toolSecretRows(this.drafts());
    try {
      await updateBotTool(this.service, this.hostId, this.botId, edit);
      this.currentName = name;
      this.editing = false;
      this.notice = '已保存。';
      this.onChanged();
      await this.load();
    } catch (err) {
      this.errorText = '保存失败：' + hostErrorText(err);
    }
    this.busy = false;
  }

  /** Asks first: on a phone it is one stray tap away. */
  private confirmRemove(): void {
    if (this.busy) {
      return;
    }
    AlertDialog.show({
      title: '删除「' + this.currentName + '」？',
      message: '它的登录和保存的值会一起删掉，机器人之后就用不了这个工具。',
      autoCancel: true,
      primaryButton: {
        value: '取消',
        action: (): void => {}
      },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.confirmRemoveNow(); }
      }
    });
  }

  private async confirmRemoveNow(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.errorText = '';
    try {
      await removeBotTool(this.service, this.hostId, this.botId, this.currentName);
      this.onChanged();
      this.onBack();
    } catch (err) {
      this.errorText = '删除失败：' + hostErrorText(err);
    }
    this.busy = false;
  }

  // ---- builders ----

  @Builder
  line(label: string, value: string, copyable: boolean) {
    Column({ space: 2 }) {
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.faint'))
        .width('100%')
      Text(value)
        .fontSize(13)
        .fontColor($r('app.color.ink_soft'))
        .width('100%')
        .copyOption(copyable ? CopyOptions.LocalDevice : CopyOptions.None)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  detailsCard() {
    if (this.details !== undefined) {
      Column({ space: 8 }) {
        if (this.details.mode.length > 0) {
          this.line('类型', this.details.mode, false)
        }
        if (this.details.address.length > 0) {
          this.line('地址', this.details.address, true)
        }
        if (this.details.command.length > 0) {
          this.line('命令', this.details.command + ' ' + this.details.args, true)
        }
        this.line('已配置的密钥',
          this.details.secretNames.length > 0 ? this.details.secretNames.join(', ') : '没有', false)
        if (this.context !== undefined && this.context.platform.length > 0) {
          this.line('运行在', this.context.platform + ' · ' + this.context.folder, true)
        }
      }
      .width('100%')
      .padding(16)
      .alignItems(HorizontalAlign.Start)
      .borderRadius(BOT_CARD_RADIUS)
      .backgroundBlurStyle(GLASS_BLUR)
      .systemMaterial(glassSurface())
      .border({ width: 1, color: $r('app.color.card_border') })
    }
  }

  @Builder
  field(label: string, placeholder: string, value: string, secret: boolean,
    onChange: (text: string) => void) {
    Column({ space: 4 }) {
      Text(label)
        .fontSize(11)
        .fontColor($r('app.color.faint'))
        .width('100%')
      TextInput({ placeholder: placeholder, text: value })
        .height(40)
        .fontSize(12)
        .type(secret ? InputType.Password : InputType.Normal)
        .backgroundColor($r('app.color.subtle'))
        .borderRadius(10)
        .onChange(onChange)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  problemCard() {
    if (this.problem !== undefined) {
      Column({ space: 6 }) {
        Text(this.problem.kind === 'sign-in' ? '需要重新登录' : '这个工具现在用不了')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.error_text'))
          .width('100%')
        Text(this.problemLine(this.problem))
          .fontSize(12)
          .fontColor($r('app.color.ink_soft'))
          .width('100%')
      }
      .width('100%')
      .padding(16)
      .alignItems(HorizontalAlign.Start)
      .borderRadius(BOT_CARD_RADIUS)
      .backgroundColor($r('app.color.error_surface'))
    }
  }

  @Builder
  signInCard() {
    Column({ space: 8 }) {
      Text(this.tool.hasSignIn ? '登录（由 Orca 完成）' : '登录（由电脑上的 Agent 完成）')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text('浏览器最后会停在电脑上的地址。把它整条贴到这里，电脑就能接上这次登录。')
        .fontSize(11)
        .fontColor($r('app.color.faint'))
        .width('100%')
      if (!this.signingIn) {
        Button(this.busy ? '…' : '开始登录')
          .height(36)
          .fontSize(13)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(12)
          .width('100%')
          .enabled(!this.busy)
          .onClick((): void => {
            if (this.tool.hasSignIn) {
              this.startOwned();
            } else {
              this.connect();
            }
          })
      } else {
        Text(this.signingFinishing ? '正在完成登录…' : '等待浏览器里的授权')
          .fontSize(12)
          .fontColor($r('app.color.ink_soft'))
          .width('100%')
        this.field('浏览器最后的地址', 'https://…（整条粘贴）', this.pastedAddress, false,
          (text: string): void => { this.pastedAddress = text; })
        Row({ space: 8 }) {
          Button('重新打开登录页')
            .height(36)
            .fontSize(12)
            .fontColor($r('app.color.ink'))
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(12)
            .layoutWeight(1)
            .onClick((): void => { this.openUrl(this.signingUrl); })
          Button(this.signingFinishing ? '…' : '提交地址')
            .height(36)
            .fontSize(12)
            .fontColor($r('app.color.on_primary_action'))
            .backgroundColor($r('app.color.primary_action'))
            .borderRadius(12)
            .layoutWeight(1)
            .enabled(!this.signingFinishing && this.pastedAddress.trim().length > 0)
            .onClick((): void => { this.finish(); })
        }
        .width('100%')
        Button('取消登录')
          .height(32)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .backgroundColor(Color.Transparent)
          .width('100%')
          .onClick((): void => { this.cancel(); })
      }
    }
    .width('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  editCard() {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        Text('设置')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
        Text(this.editing ? '收起' : '编辑')
          .fontSize(12)
          .fontColor($r('app.color.primary_action'))
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(10)
          .onClick((): void => {
            if (this.editing) {
              this.editing = false;
              if (this.details !== undefined) {
                this.fillEdit(this.details);
              }
            } else {
              if (this.details !== undefined) {
                this.fillEdit(this.details);
              }
              this.editing = true;
            }
          })
      }
      .width('100%')

      if (this.editing && this.details !== undefined) {
        this.field('名字', '工具名', this.editName, false,
          (text: string): void => { this.editName = text; })

        if (this.isHttp()) {
          this.field('地址', 'https://example.com/mcp', this.editAddress, false,
            (text: string): void => { this.editAddress = text; })
        } else {
          this.field('命令', 'npx', this.editCommand, false,
            (text: string): void => { this.editCommand = text; })
          ForEach(this.editArgs, (arg: ToolArgDraft, index: number): void => {
            Row({ space: 6 }) {
              TextInput({ placeholder: '参数', text: arg.value })
                .height(38)
                .fontSize(12)
                .backgroundColor($r('app.color.subtle'))
                .borderRadius(10)
                .layoutWeight(1)
                .onChange((text: string): void => { this.setArg(index, text); })
              Text('✕')
                .fontSize(13)
                .fontColor($r('app.color.faint'))
                .padding(8)
                .onClick((): void => { this.removeArg(index); })
            }
            .width('100%')
          }, (arg: ToolArgDraft, index: number): string => 'arg|' + index + '|' + arg.value)
          Button('添加参数')
            .height(32)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(10)
            .onClick((): void => { this.addArg(); })
        }

        Text(this.isHttp() ? '请求头' : '环境变量')
          .fontSize(11)
          .fontColor($r('app.color.faint'))
          .width('100%')
        ForEach(this.drafts(), (row: ToolSecretDraft, index: number): void => {
          Row({ space: 6 }) {
            TextInput({ placeholder: '名字', text: row.key })
              .height(38)
              .fontSize(12)
              .backgroundColor($r('app.color.subtle'))
              .borderRadius(10)
              .layoutWeight(1)
              .onChange((text: string): void => { this.setSecret(index, text, row.value); })
            TextInput({
              placeholder: this.keeps(row) ? '已保存，留空保持不变' : '值',
              text: row.value
            })
              .height(38)
              .fontSize(12)
              .type(InputType.Password)
              .backgroundColor($r('app.color.subtle'))
              .borderRadius(10)
              .layoutWeight(1)
              .onChange((text: string): void => { this.setSecret(index, row.key, text); })
            Text('✕')
              .fontSize(13)
              .fontColor($r('app.color.faint'))
              .padding(8)
              .onClick((): void => { this.removeSecret(index); })
          }
          .width('100%')
        }, (row: ToolSecretDraft, index: number): string =>
          'secret|' + index + '|' + row.key + '|' + row.configured)
        Button(this.isHttp() ? '添加请求头' : '添加环境变量')
          .height(32)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(10)
          .onClick((): void => { this.addSecret(); })

        Button(this.busy ? '保存中…' : '保存')
          .width('100%')
          .height(42)
          .fontSize(14)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(12)
          .enabled(!this.busy)
          .onClick((): void => { this.save(); })
      }
    }
    .width('100%')
    .padding(16)
    .alignItems(HorizontalAlign.Start)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: this.currentName,
        topInset: this.topInset(),
        actionLabel: this.checking ? '检查中…' : '检查',
        actionEnabled: !this.checking && !this.busy,
        onBack: this.onBack,
        onAction: (): void => { this.check(); }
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
              Text('正在读取工具…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else {
            if (this.tool.detail.length > 0) {
              Text(this.tool.detail)
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
                .padding({ left: 4, right: 4 })
                .copyOption(CopyOptions.LocalDevice)
            }

            this.problemCard()
            this.detailsCard()

            if (!this.tool.inherited) {
              this.signInCard()
              this.editCard()

              Row({ space: 12 }) {
                Text('删除工具')
                  .fontSize(15)
                  .fontColor($r('app.color.error_text'))
                  .layoutWeight(1)
              }
              .width('100%')
              .padding(16)
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
              .onClick((): void => { this.confirmRemove(); })
            } else {
              Text('这个工具来自电脑自己的配置，这里只能看，不能改。')
                .fontSize(12)
                .fontColor($r('app.color.faint'))
                .width('100%')
                .padding({ left: 4, right: 4 })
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
}
