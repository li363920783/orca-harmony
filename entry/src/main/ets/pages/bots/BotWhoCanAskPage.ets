/** Who can ask: the people list, removal, Keep only me, and source member search to add. */
import { promptAction } from '@kit.ArkUI';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  BotAccessRequest, BotConfig, BotMemberInfo, MemberSearchResult, addMembers, decideAccessRequest,
  readAccessRequests, readBot, removeMember, searchLinearMembers, searchSlackMembers
} from '../../orca/app/botApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

function sourceLabel(source: string): string {
  if (source === 'slack') {
    return 'Slack';
  }
  if (source === 'linear') {
    return 'Linear';
  }
  if (source === 'github') {
    return 'GitHub';
  }
  return source.length > 0 ? source : 'Slack';
}

function memberName(member: BotMemberInfo): string {
  return member.name.length > 0 ? member.name : member.id;
}

function memberKeyString(member: BotMemberInfo): string {
  return member.source + ':' + member.workspaceId + ':' + member.id;
}

function accessRefusal(code: string): string {
  if (code === 'expired') {
    return '这个申请已经过期了';
  }
  if (code === 'not_this_host') {
    return '这个申请不属于这台电脑';
  }
  if (code === 'full') {
    return '名单满了，先移除一个人再加';
  }
  if (code === 'granted_not_added') {
    return '同意成功，但没能加进名单，请手动添加';
  }
  return code.length > 0 ? code : '处理失败';
}

function requesterName(request: BotAccessRequest): string {
  if (request.requesterName.length > 0) {
    return request.requesterName;
  }
  if (request.requesterHandle.length > 0) {
    return request.requesterHandle;
  }
  return request.requesterId;
}

function requesterLine(request: BotAccessRequest): string {
  const parts: string[] = [];
  if (request.workspaceName.length > 0) {
    parts.push(sourceLabel(request.source) + ' · ' + request.workspaceName);
  } else {
    parts.push(sourceLabel(request.source));
  }
  if (request.requesterHandle.length > 0 && request.requesterName.length > 0) {
    parts.push('@' + request.requesterHandle);
  }
  if (request.requesterDetail.length > 0) {
    parts.push(request.requesterDetail);
  }
  return parts.join(' · ');
}

@ComponentV2
export struct BotWhoCanAskPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local config: BotConfig | undefined = undefined;
  @Local pendingRemoveId: string = '';
  @Local confirmingOnlyMe: boolean = false;
  @Local query: string = '';
  @Local results: BotMemberInfo[] = [];
  /** The trimmed query the current results belong to; hidden when the input has changed. */
  @Local resultsQuery: string = '';
  @Local searching: boolean = false;
  @Local requests: BotAccessRequest[] = [];
  @Local requestBusyId: string = '';
  @Local insets: WindowInsets = windowInsets();
  private searchSeq: number = 0;
  private restorePending: boolean = false;
  private restoredListener: () => void = (): void => {};

  aboutToAppear(): void {
    this.restoredListener = (): void => { this.onRestored(); };
    this.service.onRestored(this.restoredListener);
    this.load();
  }

  aboutToDisappear(): void {
    this.service.offRestored(this.restoredListener);
  }

  private onRestored(): void {
    if (!this.service.isConnected()) {
      return;
    }
    if (this.loading) {
      this.restorePending = true;
      return;
    }
    this.load();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  /** `keepError` skips clearing the banner so a write failure survives the rollback reload. */
  private async load(keepError: boolean = false): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    if (!keepError) {
      this.errorText = '';
    }
    const previousError = this.errorText;
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      if (config === null) {
        this.errorText = '服务端没有这个机器人，可能需要更新服务端';
      } else {
        this.config = config;
        if (!keepError) {
          this.errorText = '';
        } else {
          this.errorText = previousError;
        }
      }
    } catch (err) {
      this.errorText = '读取失败：' + hostErrorText(err);
    }
    try {
      this.requests = await readAccessRequests(this.service, this.hostId, this.bot.id);
    } catch (err) {
      this.requests = [];
    }
    this.loading = false;
    if (this.restorePending && this.service.isConnected()) {
      this.restorePending = false;
      this.load();
    }
  }

  private async decide(request: BotAccessRequest, grant: boolean): Promise<void> {
    if (this.requestBusyId.length > 0) {
      return;
    }
    this.requestBusyId = request.requestId;
    this.errorText = '';
    let refused = '';
    try {
      refused = await decideAccessRequest(this.service, this.hostId, request.requestId, grant);
    } catch (err) {
      this.errorText = '处理失败：' + hostErrorText(err);
      this.requestBusyId = '';
      return;
    }
    // The decision landed on the host: remove the row now while re-reading the list.
    const remaining: BotAccessRequest[] = [];
    for (let i = 0; i < this.requests.length; i++) {
      if (this.requests[i].requestId !== request.requestId) {
        remaining.push(this.requests[i]);
      }
    }
    this.requests = remaining;
    const refusalText = refused.length > 0 ? accessRefusal(refused) : '';
    if (refusalText.length > 0) {
      this.errorText = refusalText;
    }
    try {
      this.requests = await readAccessRequests(this.service, this.hostId, this.bot.id);
      if (refusalText.length === 0) {
        promptAction.showToast({ message: grant ? '已同意' : '已拒绝' });
      }
    } catch (err) {
      const refreshText = '已处理，但列表刷新失败：' + hostErrorText(err);
      this.errorText = refusalText.length > 0 ? refusalText + '；' + refreshText : refreshText;
    }
    this.requestBusyId = '';
  }

  private addKind(): string {
    if (this.config === undefined) {
      return '';
    }
    if (this.config.slackApps.length > 0) {
      return 'slack';
    }
    if (this.config.linearWorkspaces.length > 0) {
      return 'linear';
    }
    return '';
  }

  private addWorkspaceId(): string {
    if (this.config === undefined) {
      return '';
    }
    if (this.config.slackApps.length > 0) {
      return this.config.slackApps[0].teamId;
    }
    if (this.config.linearWorkspaces.length > 0) {
      return this.config.linearWorkspaces[0].workspaceId;
    }
    return '';
  }

  private async search(): Promise<void> {
    const trimmed = this.query.trim();
    if (this.config === undefined || trimmed.length === 0) {
      this.searchSeq++;
      this.results = [];
      this.resultsQuery = '';
      this.searching = false;
      return;
    }
    const seq = ++this.searchSeq;
    this.searching = true;
    this.errorText = '';
    try {
      let found = new MemberSearchResult();
      if (this.addKind() === 'slack') {
        found = await searchSlackMembers(this.service, this.hostId, this.bot.id,
          this.addWorkspaceId(), trimmed);
      } else if (this.addKind() === 'linear') {
        found = await searchLinearMembers(this.service, this.hostId,
          this.addWorkspaceId(), trimmed);
      }
      // A newer query (or cleared input) owns the result list now.
      if (seq !== this.searchSeq || trimmed !== this.query.trim()) {
        return;
      }
      this.results = found.members;
      this.resultsQuery = trimmed;
    } catch (err) {
      if (seq !== this.searchSeq) {
        return;
      }
      this.results = [];
      this.resultsQuery = '';
      this.errorText = '搜索失败：' + hostErrorText(err);
    }
    if (seq === this.searchSeq) {
      this.searching = false;
    }
  }

  private async add(member: BotMemberInfo): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    try {
      const config = await addMembers(this.service, this.hostId, this.bot.id, [member]);
      this.config = config;
      this.results = [];
      this.query = '';
    } catch (err) {
      this.errorText = '添加失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  private async remove(member: BotMemberInfo): Promise<void> {
    this.pendingRemoveId = '';
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    try {
      const config = await removeMember(this.service, this.hostId, this.bot.id, member);
      this.config = config;
    } catch (err) {
      this.errorText = '移除失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  private async keepOnlyMe(): Promise<void> {
    this.confirmingOnlyMe = false;
    if (this.config === undefined || this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    const members = this.config.members;
    const failed: string[] = [];
    for (let i = 0; i < members.length; i++) {
      try {
        this.config = await removeMember(this.service, this.hostId, this.bot.id, members[i]);
      } catch (err) {
        failed.push(memberName(members[i]));
      }
    }
    if (failed.length > 0) {
      this.errorText = '没能移除：' + failed.join('、');
    }
    this.saving = false;
  }

  @Builder
  memberRow(member: BotMemberInfo) {
    Row({ space: 12 }) {
      Stack() {
        Text(memberName(member).substring(0, 1).toUpperCase())
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.ink'))
      }
      .width(36)
      .height(36)
      .borderRadius(11)
      .backgroundColor($r('app.color.subtle'))

      Column({ space: 2 }) {
        Text(memberName(member))
          .fontSize(15)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(sourceLabel(member.source)
          + (member.workspaceId.length > 0 ? ' · ' + member.workspaceId : ''))
          .fontSize(11)
          .fontColor($r('app.color.muted'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (this.pendingRemoveId === memberKeyString(member)) {
        Row({ space: 8 }) {
          Button('取消')
            .height(30)
            .fontSize(12)
            .fontColor($r('app.color.muted'))
            .backgroundColor(Color.Transparent)
            .onClick((): void => { this.pendingRemoveId = ''; })
          Button('确认移除')
            .height(30)
            .fontSize(12)
            .fontColor(Color.White)
            .backgroundColor($r('app.color.danger_fill'))
            .borderRadius(15)
            .onClick((): void => { this.remove(member); })
        }
      } else {
        Button('移除')
          .height(30)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(15)
          .enabled(!this.saving)
          .onClick((): void => { this.pendingRemoveId = memberKeyString(member); })
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 9, bottom: 9 })
  }

  @Builder
  resultRow(member: BotMemberInfo) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(memberName(member))
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .maxLines(1)
        Text(sourceLabel(member.source))
          .fontSize(11)
          .fontColor($r('app.color.faint'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      Button('添加')
        .height(30)
        .fontSize(12)
        .fontColor($r('app.color.on_primary_action'))
        .backgroundColor($r('app.color.primary_action'))
        .borderRadius(15)
        .enabled(!this.saving)
        .onClick((): void => { this.add(member); })
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 8, bottom: 8 })
  }

  @Builder
  requestRow(request: BotAccessRequest) {
    Column({ space: 8 }) {
      Row({ space: 12 }) {
        Stack() {
          Text(requesterName(request).substring(0, 1).toUpperCase())
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.ink'))
        }
        .width(36)
        .height(36)
        .borderRadius(11)
        .backgroundColor($r('app.color.subtle'))

        Column({ space: 2 }) {
          Text(requesterName(request))
            .fontSize(15)
            .fontColor($r('app.color.ink'))
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(requesterLine(request))
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      }
      .width('100%')

      Row({ space: 8 }) {
        Button('拒绝')
          .height(32)
          .layoutWeight(1)
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(16)
          .enabled(this.requestBusyId.length === 0)
          .onClick((): void => { this.decide(request, false); })
        Button(this.requestBusyId === request.requestId ? '处理中' : '同意')
          .height(32)
          .layoutWeight(1)
          .fontSize(12)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(16)
          .enabled(this.requestBusyId.length === 0)
          .onClick((): void => { this.decide(request, true); })
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 10, bottom: 10 })
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.divider'))
      .margin({ left: 62 })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({ title: '谁可以问', topInset: this.topInset(), onBack: this.onBack })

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

          if (this.requests.length > 0) {
            Column({ space: 0 }) {
              Text('等你处理的申请')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
                .padding({ left: 14, right: 14, top: 12, bottom: 6 })
              ForEach(this.requests, (request: BotAccessRequest): void => {
                this.requestRow(request)
                this.divider()
              }, (request: BotAccessRequest): string => 'q|' + request.requestId)
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)
          }

          if (this.loading) {
            Row({ space: 10 }) {
              LoadingProgress().width(22).height(22).color($r('app.color.muted'))
              Text('正在读取名单…').fontSize(13).fontColor($r('app.color.muted'))
            }
            .width('100%')
            .padding(16)
          } else if (this.config !== undefined) {
            Column({ space: 0 }) {
              if (this.config.members.length === 0) {
                Text('现在只有你可以问。添加人之后，他们也能让机器人干活。')
                  .fontSize(13)
                  .fontColor($r('app.color.muted'))
                  .width('100%')
                  .padding(16)
              } else {
                ForEach(this.config.members, (member: BotMemberInfo): void => {
                  this.memberRow(member)
                  this.divider()
                }, (member: BotMemberInfo): string => memberKeyString(member))
              }
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)

            Column({ space: 10 }) {
              Text('添加可以问的人')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .width('100%')
              if (this.addKind().length === 0) {
                Text('先在桌面端连接 Slack 或 Linear，才有可添加的人。')
                  .fontSize(13)
                  .fontColor($r('app.color.faint'))
                  .width('100%')
              } else {
                Row({ space: 8 }) {
                  TextInput({ text: this.query, placeholder: '按名字搜索 ' + sourceLabel(this.addKind()) + ' 成员' })
                    .height(42)
                    .fontSize(14)
                    .layoutWeight(1)
                    .backgroundColor($r('app.color.subtle'))
                    .borderRadius(12)
                    .onChange((value: string): void => {
                      this.query = value;
                      if (value.trim().length === 0) {
                        this.search();
                      }
                    })
                    .onSubmit(() => { this.search(); })
                  Button(this.searching ? '搜索中' : '搜索')
                    .height(42)
                    .fontSize(13)
                    .fontColor($r('app.color.on_primary_action'))
                    .backgroundColor($r('app.color.primary_action'))
                    .borderRadius(12)
                    .enabled(this.query.trim().length > 0)
                    .onClick((): void => { this.search(); })
                }
                .width('100%')
                if (this.results.length > 0 && this.resultsQuery === this.query.trim()) {
                  Column({ space: 0 }) {
                    ForEach(this.results, (member: BotMemberInfo): void => {
                      this.resultRow(member)
                      this.divider()
                    }, (member: BotMemberInfo): string => 'r|' + member.source + '|' + member.id)
                  }
                  .width('100%')
                  .borderRadius(12)
                  .backgroundColor($r('app.color.canvas'))
                }
              }
            }
            .width('100%')
            .padding(16)
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })

            if (this.config.members.length > 0) {
              Column({ space: 8 }) {
                if (this.confirmingOnlyMe) {
                  Text('移除其余 ' + this.config.members.length + ' 个人？他们之后不能再问。')
                    .fontSize(12)
                    .fontColor($r('app.color.error_text'))
                  Row({ space: 8 }) {
                    Button('取消')
                      .height(38)
                      .layoutWeight(1)
                      .fontSize(13)
                      .fontColor($r('app.color.ink'))
                      .backgroundColor($r('app.color.subtle'))
                      .borderRadius(12)
                      .onClick((): void => { this.confirmingOnlyMe = false; })
                    Button('只保留我')
                      .height(38)
                      .layoutWeight(1)
                      .fontSize(13)
                      .fontColor(Color.White)
                      .backgroundColor($r('app.color.danger_fill'))
                      .borderRadius(12)
                      .enabled(!this.saving)
                      .onClick((): void => { this.keepOnlyMe(); })
                  }
                  .width('100%')
                } else {
                  Button('只保留我')
                    .width('100%')
                    .height(42)
                    .fontSize(14)
                    .fontColor($r('app.color.danger'))
                    .backgroundColor($r('app.color.error_surface'))
                    .borderRadius(14)
                    .enabled(!this.saving)
                    .onClick((): void => { this.confirmingOnlyMe = true; })
                }
              }
              .width('100%')
              .padding(16)
              .borderRadius(BOT_CARD_RADIUS)
              .backgroundBlurStyle(GLASS_BLUR)
              .systemMaterial(glassSurface())
              .border({ width: 1, color: $r('app.color.card_border') })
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
