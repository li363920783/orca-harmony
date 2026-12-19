/** Agent and model: switch the bot's agent (asking first) and pick its launch model and effort. */
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  AgentChoices, BotConfig, EffortChoiceInfo, ModelCatalogInfo, ModelChoiceInfo, agentLabel,
  readAgentChoices, readBot, readModelCatalog, readModelEfforts, saveAgent, saveLaunch
} from '../../orca/app/botApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

@ComponentV2
export struct BotAgentPage {
  @Param bot: BotRow = new BotRow();
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local notice: string = '';
  @Local config: BotConfig | undefined = undefined;
  @Local choices: AgentChoices | undefined = undefined;
  @Local catalog: ModelCatalogInfo | undefined = undefined;
  @Local efforts: EffortChoiceInfo[] = [];
  @Local defaultEffort: string = '';
  /** '' | 'model' | 'effort' */
  @Local picking: string = '';
  @Local pendingAgent: string = '';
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
    this.errorText = '';
    try {
      const config = await readBot(this.service, this.hostId, this.bot.id);
      this.config = config === null ? undefined : config;
      this.choices = await readAgentChoices(this.service, this.hostId);
      if (this.config !== undefined && this.config.folderWorkspaceId.length > 0) {
        this.catalog = await readModelCatalog(this.service, this.hostId,
          this.config.agent, this.config.folderWorkspaceId);
        await this.loadEfforts(this.selectedModelId());
      }
      this.errorText = '';
      this.loading = false;
      return true;
    } catch (err) {
      this.errorText = '读取配置失败：' + hostErrorText(err);
      this.loading = false;
      return false;
    }
  }

  /** After a write: a failed read-back must not be reported as a failed save. */
  private async applyWriteResult(savedText: string, refreshPrefix: string): Promise<void> {
    const ok = await this.load();
    if (ok) {
      this.errorText = '';
      this.notice = savedText;
    } else {
      this.errorText = refreshPrefix + '：' + this.errorText;
    }
  }

  private async loadEfforts(modelId: string): Promise<void> {
    this.efforts = [];
    this.defaultEffort = '';
    if (this.config === undefined || modelId.length === 0
      || this.config.folderWorkspaceId.length === 0) {
      return;
    }
    const info: ModelCatalogInfo = await readModelEfforts(this.service, this.hostId,
      this.config.agent, this.config.folderWorkspaceId, modelId);
    this.efforts = info.efforts;
    this.defaultEffort = info.defaultEffort;
  }

  /** Only its own computer's choices; the current agent stays listed even if it is gone. */
  private agents(): string[] {
    const out: string[] = [];
    if (this.config !== undefined && this.config.agent.length > 0) {
      out.push(this.config.agent);
    }
    if (this.choices !== undefined) {
      for (let i = 0; i < this.choices.agents.length; i++) {
        if (out.indexOf(this.choices.agents[i]) < 0) {
          out.push(this.choices.agents[i]);
        }
      }
    }
    return out;
  }

  private selectedModelId(): string {
    if (this.config !== undefined && this.config.launchModel.length > 0) {
      return this.config.launchModel;
    }
    return this.catalog !== undefined ? this.catalog.defaultModelId : '';
  }

  private selectedEffortValue(): string {
    if (this.config !== undefined && this.config.launchEffort.length > 0) {
      return this.config.launchEffort;
    }
    return this.defaultEffort;
  }

  private modelLabel(): string {
    const id = this.selectedModelId();
    if (id.length === 0) {
      return '聊天默认';
    }
    if (this.catalog !== undefined) {
      for (let i = 0; i < this.catalog.models.length; i++) {
        if (this.catalog.models[i].id === id) {
          return this.catalog.models[i].label;
        }
      }
    }
    return id;
  }

  private effortLabel(): string {
    const value = this.selectedEffortValue();
    if (value.length === 0) {
      return '模型默认';
    }
    for (let i = 0; i < this.efforts.length; i++) {
      if (this.efforts[i].value === value) {
        return this.efforts[i].label;
      }
    }
    return value;
  }

  private chooseAgent(agent: string): void {
    if (this.config === undefined || agent === this.config.agent) {
      return;
    }
    this.pendingAgent = agent;
  }

  private async switchAgent(): Promise<void> {
    const agent = this.pendingAgent;
    if (agent.length === 0 || this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      await saveAgent(this.service, this.hostId, this.bot.id, agent);
    } catch (err) {
      this.errorText = '切换失败：' + hostErrorText(err);
      this.saving = false;
      return;
    }
    // The agent switch is confirmed on the host. The launch reset is a second write: if it
    // fails, say so without pretending the switch failed, and reload the real host state.
    this.pendingAgent = '';
    let launchFailed = '';
    try {
      await saveLaunch(this.service, this.hostId, this.bot.id, '', '', true);
    } catch (err) {
      launchFailed = '已切换为 ' + agentLabel(agent) + '，但重置启动配置失败：' + hostErrorText(err);
    }
    await this.applyWriteResult('已切换到 ' + agentLabel(agent) + '。',
      '已切换为 ' + agentLabel(agent) + '，但刷新配置失败');
    if (launchFailed.length > 0) {
      this.errorText = launchFailed;
    }
    this.saving = false;
  }

  private async pickModel(modelId: string): Promise<void> {
    this.picking = '';
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      await saveLaunch(this.service, this.hostId, this.bot.id, modelId,
        this.config !== undefined ? this.config.launchEffort : '', false);
    } catch (err) {
      this.errorText = '保存模型失败：' + hostErrorText(err);
      this.saving = false;
      return;
    }
    await this.applyWriteResult('模型已保存', '已保存模型，但刷新配置失败');
    this.saving = false;
  }

  private async pickEffort(value: string): Promise<void> {
    this.picking = '';
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      await saveLaunch(this.service, this.hostId, this.bot.id, this.selectedModelId(), value, false);
    } catch (err) {
      this.errorText = '保存强度失败：' + hostErrorText(err);
      this.saving = false;
      return;
    }
    await this.applyWriteResult('强度已保存', '已保存强度，但刷新配置失败');
    this.saving = false;
  }

  private async useChatDefaults(): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    this.notice = '';
    try {
      await saveLaunch(this.service, this.hostId, this.bot.id, '', '', true);
    } catch (err) {
      this.errorText = '保存失败：' + hostErrorText(err);
      this.saving = false;
      return;
    }
    await this.applyWriteResult('已改为使用聊天默认。', '已保存，但刷新配置失败');
    this.saving = false;
  }

  @Builder
  choiceRow(label: string, detail: string, selected: boolean, kind: string, value: string) {
    Row({ space: 12 }) {
      Column({ space: 2 }) {
        Text(label)
          .fontSize(15)
          .fontColor($r('app.color.ink'))
        if (detail.length > 0) {
          Text(detail)
            .fontSize(11)
            .fontColor($r('app.color.muted'))
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      if (selected) {
        Text('✓')
          .fontSize(15)
          .fontColor($r('app.color.primary_action'))
      } else {
        Circle({ width: 18, height: 18 })
          .fill(Color.Transparent)
          .stroke($r('app.color.input_border'))
          .strokeWidth(1.5)
      }
    }
    .width('100%')
    .padding({ left: 15, right: 15, top: 12, bottom: 12 })
    .onClick((): void => {
      if (kind === 'agent') {
        this.chooseAgent(value);
      } else if (kind === 'model') {
        this.pickModel(value);
      } else {
        this.pickEffort(value);
      }
    })
  }

  @Builder
  drillRow(label: string, value: string, kind: string) {
    Row({ space: 10 }) {
      Text(label)
        .fontSize(15)
        .fontColor($r('app.color.ink'))
        .layoutWeight(1)
      Text(value)
        .fontSize(13)
        .fontColor($r('app.color.muted'))
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      SymbolGlyph($r('sys.symbol.chevron_right'))
        .fontSize(14)
        .fontColor([$r('app.color.faint')])
    }
    .width('100%')
    .padding({ left: 15, right: 15, top: 13, bottom: 13 })
    .onClick((): void => { this.picking = kind; })
  }

  @Builder
  card() {
    Column({ space: 0 }) {
      ForEach(this.agents(), (agent: string): void => {
        this.choiceRow(agentLabel(agent), '', this.config !== undefined && this.config.agent === agent,
          'agent', agent)
        Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 15 })
      }, (agent: string): string => 'agent|' + agent)
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  launchCard() {
    Column({ space: 0 }) {
      this.drillRow('模型', this.modelLabel(), 'model')
      if (this.efforts.length > 0) {
        Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 15 })
        this.drillRow('强度', this.effortLabel(), 'effort')
      }
    }
    .width('100%')
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
    .clip(true)
  }

  @Builder
  confirmSwitch() {
    Column({ space: 10 }) {
      Text('把 ' + (this.config !== undefined ? this.config.name : this.bot.name)
        + ' 切换到 ' + agentLabel(this.pendingAgent) + '？')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('app.color.ink'))
        .width('100%')
      Text('主页会话会在新 Agent 上重新开始，当前对话仍保留在历史里。\n'
        + '保留：Soul、记忆、自动化、连接器\n'
        + '不保留：当前对话')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      Row({ space: 10 }) {
        Button('取消')
          .layoutWeight(1)
          .height(40)
          .fontSize(14)
          .fontColor($r('app.color.ink'))
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .enabled(!this.saving)
          .onClick((): void => { this.pendingAgent = ''; })
        Button(this.saving ? '切换中…' : '切换')
          .layoutWeight(1)
          .height(40)
          .fontSize(14)
          .fontColor($r('app.color.on_primary_action'))
          .backgroundColor($r('app.color.primary_action'))
          .borderRadius(12)
          .enabled(!this.saving)
          .onClick((): void => { this.switchAgent(); })
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  pickerPage() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: this.picking === 'model' ? '模型' : '强度',
        topInset: this.topInset(),
        actionBusy: this.saving,
        onBack: (): void => { this.picking = ''; }
      })
      Scroll() {
        Column({ space: 12 }) {
          if (this.picking === 'model') {
            Column({ space: 0 }) {
              if (this.catalog === undefined || this.catalog.models.length === 0) {
                Text(this.catalog !== undefined && this.catalog.errorText.length > 0
                  ? '读取模型失败：' + this.catalog.errorText
                  : '这台电脑没有报告可选模型；需要更新服务端。')
                  .fontSize(13)
                  .fontColor($r('app.color.muted'))
                  .width('100%')
                  .padding(16)
              } else {
                ForEach(this.catalog.models, (model: ModelChoiceInfo): void => {
                  this.choiceRow(model.label, model.description,
                    model.id === this.selectedModelId(), 'model', model.id)
                  Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 15 })
                }, (model: ModelChoiceInfo): string => 'model|' + model.id)
              }
            }
            .width('100%')
            .borderRadius(BOT_CARD_RADIUS)
            .backgroundBlurStyle(GLASS_BLUR)
            .systemMaterial(glassSurface())
            .border({ width: 1, color: $r('app.color.card_border') })
            .clip(true)
          } else {
            Column({ space: 0 }) {
              if (this.efforts.length === 0) {
                Text('这个模型没有强度选项。')
                  .fontSize(13)
                  .fontColor($r('app.color.muted'))
                  .width('100%')
                  .padding(16)
              } else {
                ForEach(this.efforts, (effort: EffortChoiceInfo): void => {
                  this.choiceRow(effort.label, '', effort.value === this.selectedEffortValue(),
                    'effort', effort.value)
                  Divider().strokeWidth(1).color($r('app.color.divider')).margin({ left: 15 })
                }, (effort: EffortChoiceInfo): string => 'effort|' + effort.value)
              }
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
    .width('100%')
    .height('100%')
  }

  build() {
    if (this.picking.length > 0) {
      this.pickerPage()
    } else {
      Column({ space: 0 }) {
        BotPageHeader({
          title: 'Agent 与模型',
          topInset: this.topInset(),
          actionBusy: this.saving,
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
                Text('正在读取配置…').fontSize(13).fontColor($r('app.color.muted'))
              }
              .width('100%')
              .padding(16)
            } else {
              if (this.pendingAgent.length > 0) {
                this.confirmSwitch()
              }
              Text('Agent').fontSize(12).fontColor($r('app.color.muted'))
                .width('100%').padding({ left: 6 })
              if (this.agents().length === 0) {
                Text('这台电脑没有报告可用 Agent；需要更新服务端。')
                  .fontSize(13)
                  .fontColor($r('app.color.muted'))
                  .width('100%')
                  .padding(16)
              } else {
                this.card()
              }

              if (this.catalog !== undefined && this.catalog.errorText.length > 0) {
                Text('模型列表读取失败：' + this.catalog.errorText
                  + '\n仍可使用聊天默认；需要更新服务端后可选模型。')
                  .fontSize(11)
                  .fontColor($r('app.color.faint'))
                  .width('100%')
                  .padding({ left: 6, right: 6 })
              }
              if (this.catalog !== undefined && this.catalog.models.length > 0) {
                Text(this.config !== undefined ? agentLabel(this.config.agent) : '')
                  .fontSize(12)
                  .fontColor($r('app.color.muted'))
                  .width('100%')
                  .padding({ left: 6 })
                this.launchCard()
                if (this.config !== undefined && !this.config.hasLaunch) {
                  Text('当前使用聊天默认。')
                    .fontSize(11)
                    .fontColor($r('app.color.faint'))
                    .width('100%')
                    .padding({ left: 6, right: 6 })
                } else if (this.config !== undefined && this.config.hasLaunch) {
                  Row() {
                    Text('改用聊天默认')
                      .fontSize(14)
                      .fontColor($r('app.color.muted'))
                      .layoutWeight(1)
                    Text('↺').fontSize(16).fontColor($r('app.color.muted'))
                  }
                  .width('100%')
                  .padding({ left: 15, right: 15, top: 13, bottom: 13 })
                  .borderRadius(BOT_CARD_RADIUS)
                  .backgroundBlurStyle(GLASS_BLUR)
                  .systemMaterial(glassSurface())
                  .border({ width: 1, color: $r('app.color.card_border') })
                  .onClick((): void => { this.useChatDefaults(); })
                }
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
}
