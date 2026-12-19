/** New/edit an automation: name, bot, prompt, and one of the three trigger kinds. */
import { promptAction } from '@kit.ArkUI';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  AutomationBotChoice, AutomationCreateInput, AutomationInfo, AutomationUpdateInput,
  GROUP_EVENT, GROUP_ONCE, GROUP_SCHEDULED, createAutomation, deleteAutomation, formatClock,
  readBotChoices, scheduleText, updateAutomation
} from '../../orca/app/automationApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from '../bots/BotPageHeader';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';

const MODE_SCHEDULED: string = 'scheduled';
const MODE_EVENT: string = 'event';
const MODE_ONCE: string = 'once';

const PRESET_DAILY: string = 'daily';
const PRESET_WEEKDAYS: string = 'weekdays';
const PRESET_WEEKLY: string = 'weekly';
const PRESET_HOURLY: string = 'hourly';
const PRESET_CUSTOM: string = 'custom';

const EVENT_SOURCES: string[] = ['slack', 'github', 'linear', 'gmail', 'calendar'];
const WEEKDAYS: string[] = ['日', '一', '二', '三', '四', '五', '六'];

function sourceLabel(source: string): string {
  if (source === 'slack') {
    return 'Slack';
  }
  if (source === 'github') {
    return 'GitHub';
  }
  if (source === 'linear') {
    return 'Linear';
  }
  if (source === 'gmail') {
    return 'Gmail';
  }
  if (source === 'calendar') {
    return '日历';
  }
  return source;
}

function eventsOf(source: string): string[] {
  if (source === 'slack') {
    return ['mentioned', 'message', 'reaction'];
  }
  if (source === 'github') {
    return ['issue_opened', 'pr_opened', 'pr_pushed', 'pr_merged', 'comment', 'review_comment',
      'review', 'mentioned', 'review_requested', 'assigned', 'ci_failed', 'ci_passed',
      'ci_finished', 'pr_conflicted', 'pr_closed', 'pr_ready', 'labeled', 'issue_closed',
      'deploy_finished', 'security_alert', 'workflow_finished'];
  }
  if (source === 'linear') {
    return ['assigned', 'mentioned', 'issue_created', 'issue_moved'];
  }
  if (source === 'gmail') {
    return ['new_email'];
  }
  if (source === 'calendar') {
    return ['starting_soon'];
  }
  return [];
}

function eventLabel(source: string, event: string): string {
  if (source === 'slack') {
    return event === 'mentioned' ? '被提到' : (event === 'message' ? '新消息' : '表情回应');
  }
  if (source === 'github') {
    return event === 'pr_opened' ? '新建 PR'
      : (event === 'pr_merged' ? 'PR 合并'
        : (event === 'issue_opened' ? '新建 issue'
          : (event === 'comment' ? '评论'
            : (event === 'ci_failed' ? 'CI 失败'
              : (event === 'ci_passed' ? 'CI 通过' : event)))));
  }
  if (source === 'linear') {
    return event === 'assigned' ? '被指派'
      : (event === 'mentioned' ? '被提到'
        : (event === 'issue_created' ? '新建 issue' : 'issue 移动'));
  }
  return event === 'new_email' ? '新邮件' : (event === 'starting_soon' ? '即将开始' : event);
}

/** `YYYY-MM-DD HH:mm` -> epoch ms; 0 for anything else, including out-of-range dates. */
function parseDateTime(text: string): number {
  const match = new RegExp('^(\\d{4})-(\\d{1,2})-(\\d{1,2})[ T](\\d{1,2}):(\\d{2})$')
    .exec(text.trim());
  if (match === null) {
    return 0;
  }
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  const hour = Number(match[4]);
  const minute = Number(match[5]);
  if (year < 1000 || year > 9999 || month < 1 || month > 12 || day < 1 || day > 31
    || hour < 0 || hour > 23 || minute < 0 || minute > 59) {
    return 0;
  }
  const date = new Date(year, month - 1, day, hour, minute, 0, 0);
  // Reject dates the Date constructor silently rolls over (2026-02-31 -> 2026-03-03).
  if (date.getFullYear() !== year || date.getMonth() !== month - 1 || date.getDate() !== day
    || date.getHours() !== hour || date.getMinutes() !== minute) {
    return 0;
  }
  return date.getTime();
}

@ComponentV2
export struct AutomationEditorPage {
  @Param editing: AutomationInfo | undefined = undefined;
  @Param service: ConnectionService = new ConnectionService();
  @Param hostId: string = '';
  /** True when the page sits inside the bottom tab and must clear the floating bar. */
  @Param embedded: boolean = false;
  @Event onBack: () => void = (): void => {};
  @Event onSaved: () => void = (): void => {};
  @Event onDeleted: () => void = (): void => {};

  @Local name: string = '';
  @Local prompt: string = '';
  @Local choices: AutomationBotChoice[] = [];
  @Local choicesLoading: boolean = true;
  @Local choicesError: string = '';
  @Local botIndex: number = -1;
  @Local mode: string = MODE_SCHEDULED;
  @Local preset: string = PRESET_DAILY;
  @Local hour: string = '9';
  @Local minute: string = '0';
  @Local interval: string = '2';
  @Local weekday: number = 1;
  @Local customRrule: string = '';
  @Local eventSource: string = 'slack';
  @Local eventName: string = 'mentioned';
  @Local onceText: string = '';
  @Local saving: boolean = false;
  @Local deleting: boolean = false;
  @Local errorText: string = '';
  @Local botSheet: boolean = false;
  @Local insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    this.prefill();
    this.loadChoices();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private isEditing(): boolean {
    return this.editing !== undefined;
  }

  /** Switching trigger kind invalidates the previous kind's validation banner. */
  private setMode(next: string): void {
    if (this.mode === next) {
      return;
    }
    this.mode = next;
    this.errorText = '';
  }

  private prefill(): void {
    const info = this.editing;
    if (info === undefined) {
      return;
    }
    this.name = info.name;
    this.prompt = info.prompt;
    this.mode = info.group === GROUP_EVENT ? MODE_EVENT
      : (info.group === GROUP_ONCE ? MODE_ONCE : MODE_SCHEDULED);
    if (this.mode === MODE_SCHEDULED) {
      this.customRrule = info.rrule;
      this.preset = this.presetOf(info.rrule);
      this.readClock(info.rrule);
    } else if (this.mode === MODE_EVENT && info.events.length > 0) {
      const parts = info.events[0].split(':');
      if (parts.length > 1) {
        this.eventSource = parts[0];
        this.eventName = parts[1];
      }
    } else if (this.mode === MODE_ONCE) {
      this.onceText = formatClock(info.onceBy);
    }
  }

  private presetOf(rrule: string): string {
    const rule = rrule.toUpperCase();
    if (rule.indexOf('FREQ=DAILY') >= 0) {
      return PRESET_DAILY;
    }
    if (rule.indexOf('FREQ=WEEKLY') >= 0) {
      return PRESET_WEEKLY;
    }
    if (rule.indexOf('FREQ=HOURLY') >= 0) {
      return PRESET_HOURLY;
    }
    const fields = rrule.trim().split(' ');
    if (fields.length === 5) {
      if (fields[1].indexOf('*/') >= 0) {
        return PRESET_HOURLY;
      }
      if (fields[4] === '1-5') {
        return PRESET_WEEKDAYS;
      }
      if (fields[4] === '*') {
        return PRESET_DAILY;
      }
      return PRESET_WEEKLY;
    }
    return PRESET_CUSTOM;
  }

  /** Best effort: only a plain 5-field cron carries a clock the presets can show. */
  private readClock(rrule: string): void {
    const fields = rrule.trim().split(' ');
    if (fields.length === 5) {
      if (Number(fields[0]) >= 0) {
        this.minute = fields[0];
      }
      const hourMatch = new RegExp('^\\*/(\\d+)$').exec(fields[1]);
      if (hourMatch !== null) {
        this.interval = hourMatch[1];
      } else if (Number(fields[1]) >= 0) {
        this.hour = fields[1];
      }
      if (fields[4] !== '*' && fields[4] !== '1-5') {
        const day = Number(fields[4]);
        if (day >= 0 && day <= 6) {
          this.weekday = day;
        }
      }
    }
  }

  private async loadChoices(): Promise<void> {
    this.choicesLoading = true;
    this.choicesError = '';
    try {
      this.choices = await readBotChoices(this.service, this.hostId);
      this.choicesError = '';
      if (this.editing !== undefined && this.editing.botId.length > 0) {
        for (let i = 0; i < this.choices.length; i++) {
          if (this.choices[i].id === this.editing.botId) {
            this.botIndex = i;
          }
        }
      } else if (this.choices.length > 0) {
        this.botIndex = 0;
      }
    } catch (err) {
      this.choices = [];
      this.choicesError = '读取机器人列表失败：' + hostErrorText(err);
    }
    this.choicesLoading = false;
  }

  private chosen(): AutomationBotChoice | undefined {
    return this.botIndex >= 0 && this.botIndex < this.choices.length
      ? this.choices[this.botIndex] : undefined;
  }

  private botText(): string {
    const choice = this.chosen();
    if (choice !== undefined) {
      return choice.name.length > 0 ? choice.name : choice.id;
    }
    if (this.editing !== undefined && this.editing.botId.length > 0) {
      return this.editing.botId;
    }
    if (this.choicesLoading) {
      return '正在读取机器人…';
    }
    return '选择机器人';
  }

  /** Strict non-negative integer in [min, max]; -1 when invalid. */
  private intInRange(text: string, min: number, max: number): number {
    const trimmed = text.trim();
    if (!new RegExp('^\\d{1,4}$').test(trimmed)) {
      return -1;
    }
    const value = Number(trimmed);
    return value >= min && value <= max ? value : -1;
  }

  private clampInt(text: string, min: number, max: number, fallback: number): number {
    const value = this.intInRange(text, min, max);
    return value >= 0 ? value : fallback;
  }

  private buildRrule(): string {
    const minute = this.clampInt(this.minute, 0, 59, 0);
    const hour = this.clampInt(this.hour, 0, 23, 9);
    if (this.preset === PRESET_CUSTOM) {
      return this.customRrule.trim();
    }
    if (this.preset === PRESET_DAILY) {
      return minute + ' ' + hour + ' * * *';
    }
    if (this.preset === PRESET_WEEKDAYS) {
      return minute + ' ' + hour + ' * * 1-5';
    }
    if (this.preset === PRESET_WEEKLY) {
      return minute + ' ' + hour + ' * * ' + this.weekday;
    }
    return minute + ' */' + this.clampInt(this.interval, 1, 24, 2) + ' * * *';
  }

  private onceAt(): number {
    return parseDateTime(this.onceText);
  }

  /** A one-shot still needs an rrule; a daily rule at its deadline satisfies the host. */
  private onceRrule(): string {
    const at = this.onceAt();
    if (at <= 0) {
      return '0 9 * * *';
    }
    const date = new Date(at);
    return date.getMinutes() + ' ' + date.getHours() + ' * * *';
  }

  private validate(): string {
    if (this.name.trim().length === 0 || this.prompt.trim().length === 0) {
      return '请填写名称和指令';
    }
    if (!this.isEditing()) {
      const choice = this.chosen();
      if (choice === undefined) {
        return '请选择机器人';
      }
      if (choice.agent.length === 0) {
        return '这个机器人没有可用的 Agent';
      }
    }
    if (this.mode === MODE_SCHEDULED) {
      const rule = this.buildRrule();
      if (rule.length === 0) {
        return '请填写定时规则';
      }
      if (this.preset === PRESET_CUSTOM) {
        if (rule.split(' ').length !== 5 && rule.toUpperCase().indexOf('FREQ=') < 0) {
          return '请填写有效的 cron（5 段）或 RRULE';
        }
      } else {
        if (this.intInRange(this.minute, 0, 59) < 0) {
          return '分钟需为 0-59 的整数';
        }
        if (this.preset === PRESET_HOURLY) {
          if (this.intInRange(this.interval, 1, 24) < 0) {
            return '间隔小时需为 1-24 的整数';
          }
        } else if (this.intInRange(this.hour, 0, 23) < 0) {
          return '小时需为 0-23 的整数';
        }
      }
    } else if (this.mode === MODE_EVENT) {
      if (this.eventSource.length === 0 || this.eventName.length === 0) {
        return '请选择事件来源和事件';
      }
    } else if (this.mode === MODE_ONCE) {
      if (this.onceAt() <= 0) {
        return '请填写有效的日期时间（YYYY-MM-DD HH:mm）';
      }
    }
    return '';
  }

  private async save(): Promise<void> {
    if (this.saving || this.deleting) {
      return;
    }
    const problem = this.validate();
    if (problem.length > 0) {
      this.errorText = problem;
      return;
    }
    this.saving = true;
    this.errorText = '';
    try {
      if (this.isEditing() && this.editing !== undefined) {
        await this.saveEdit(this.editing);
      } else {
        await this.saveCreate();
      }
      promptAction.showToast({ message: '已保存' });
      this.onSaved();
    } catch (err) {
      this.errorText = '保存失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  private async saveCreate(): Promise<void> {
    const choice = this.chosen();
    if (choice === undefined) {
      return;
    }
    const input = new AutomationCreateInput();
    input.name = this.name.trim();
    input.prompt = this.prompt.trim();
    input.agentId = choice.agent;
    input.botId = choice.id;
    input.runsIn = 'new';
    input.resultsTo = 'chat';
    if (this.mode === MODE_EVENT) {
      input.eventSource = this.eventSource;
      input.eventName = this.eventName;
      const rule = this.buildRrule();
      input.rrule = rule.length > 0 ? rule : '0 9 * * *';
    } else if (this.mode === MODE_ONCE) {
      input.onceBy = this.onceAt();
      input.rrule = this.onceRrule();
    } else {
      input.rrule = this.buildRrule();
    }
    await createAutomation(this.service, this.hostId, input);
  }

  private async saveEdit(info: AutomationInfo): Promise<void> {
    const input = new AutomationUpdateInput();
    input.name = this.name.trim();
    input.prompt = this.prompt.trim();
    if (info.group === GROUP_SCHEDULED) {
      const rule = this.buildRrule();
      if (rule !== info.rrule) {
        input.rrule = rule;
        input.dtstart = Date.now();
      }
    }
    await updateAutomation(this.service, this.hostId, info.id, input);
  }

  private confirmDelete(): void {
    const info = this.editing;
    if (info === undefined || this.saving || this.deleting) {
      return;
    }
    AlertDialog.show({
      title: '删除自动化',
      message: '删除「' + info.name + '」？它的运行历史也会一并删除。',
      autoCancel: true,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '删除',
        fontColor: $r('app.color.danger'),
        action: (): void => { this.remove(info.id); }
      }
    });
  }

  private async remove(id: string): Promise<void> {
    if (this.deleting || this.saving) {
      return;
    }
    this.deleting = true;
    this.errorText = '';
    try {
      await deleteAutomation(this.service, this.hostId, id);
    } catch (err) {
      this.errorText = '删除失败：' + hostErrorText(err);
      this.deleting = false;
      return;
    }
    promptAction.showToast({ message: '已删除' });
    this.onDeleted();
  }

  @Builder
  chip(label: string, selected: boolean, onTap: () => void) {
    Text(label)
      .fontSize(13)
      .fontColor(selected ? $r('app.color.on_primary_action') : $r('app.color.ink'))
      .padding({ left: 14, right: 14, top: 8, bottom: 8 })
      .borderRadius(16)
      .backgroundColor(selected ? $r('app.color.primary_action') : $r('app.color.subtle'))
      .margin({ right: 8, bottom: 8 })
      .onClick((): void => { onTap(); })
  }

  @Builder
  fieldLabel(text: string) {
    Text(text)
      .fontSize(12)
      .fontColor($r('app.color.muted'))
      .width('100%')
      .margin({ bottom: 4 })
  }

  @Builder
  botSheetView() {
    Column({ space: 6 }) {
      Text('选择机器人')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('app.color.ink'))
        .width('100%')
        .margin({ bottom: 8 })
      if (this.choicesLoading) {
        Text('正在读取机器人列表…')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ top: 8, bottom: 8 })
      } else if (this.choicesError.length > 0) {
        Text(this.choicesError)
          .fontSize(12)
          .fontColor($r('app.color.error_text'))
          .width('100%')
          .padding({ top: 8, bottom: 8 })
        Button('重新读取')
          .height(40)
          .width('100%')
          .fontSize(13)
          .fontColor($r('app.color.ink'))
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onClick((): void => { this.loadChoices(); })
      } else if (this.choices.length === 0) {
        Text('这台电脑没有可用机器人。')
          .fontSize(13)
          .fontColor($r('app.color.muted'))
          .width('100%')
          .padding({ top: 8, bottom: 8 })
      }
      ForEach(this.choices, (choice: AutomationBotChoice, index: number): void => {
        Row({ space: 8 }) {
          Text(choice.name.length > 0 ? choice.name : choice.id)
            .fontSize(15)
            .fontColor(index === this.botIndex ? $r('app.color.primary_action')
              : $r('app.color.ink'))
            .layoutWeight(1)
          if (index === this.botIndex) {
            Text('✓').fontSize(15).fontColor($r('app.color.primary_action'))
          }
        }
        .width('100%')
        .height(46)
        .onClick((): void => {
          this.botIndex = index;
          this.botSheet = false;
        })
      }, (choice: AutomationBotChoice): string => 'bot|' + choice.id)
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 16, bottom: 24 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  scheduleSection() {
    Column({ space: 8 }) {
      this.fieldLabel('重复')
      Flex({ wrap: FlexWrap.Wrap }) {
        this.chip('每天', this.preset === PRESET_DAILY, (): void => { this.preset = PRESET_DAILY; })
        this.chip('工作日', this.preset === PRESET_WEEKDAYS,
          (): void => { this.preset = PRESET_WEEKDAYS; })
        this.chip('每周', this.preset === PRESET_WEEKLY, (): void => { this.preset = PRESET_WEEKLY; })
        this.chip('每 N 小时', this.preset === PRESET_HOURLY,
          (): void => { this.preset = PRESET_HOURLY; })
        this.chip('自定义', this.preset === PRESET_CUSTOM,
          (): void => { this.preset = PRESET_CUSTOM; })
      }
      .width('100%')
      if (this.preset === PRESET_HOURLY) {
        this.fieldLabel('每隔几小时')
        TextInput({ text: this.interval, placeholder: '2' })
          .type(InputType.Number)
          .height(44)
          .width('100%')
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onChange((value: string): void => { this.interval = value; })
        this.fieldLabel('在第几分钟（0-59）')
        TextInput({ text: this.minute, placeholder: '0' })
          .type(InputType.Number)
          .height(44)
          .width('100%')
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onChange((value: string): void => { this.minute = value; })
      } else if (this.preset === PRESET_CUSTOM) {
        this.fieldLabel('cron 或 RRULE')
        TextInput({ text: this.customRrule, placeholder: '0 9 * * 1-5' })
          .height(44)
          .width('100%')
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onChange((value: string): void => { this.customRrule = value; })
      } else {
        Row({ space: 10 }) {
          Column({ space: 4 }) {
            this.fieldLabel('小时')
            TextInput({ text: this.hour, placeholder: '9' })
              .type(InputType.Number)
              .height(44)
              .width('100%')
              .backgroundColor($r('app.color.subtle'))
              .borderRadius(12)
              .onChange((value: string): void => { this.hour = value; })
          }
          .layoutWeight(1)
          Column({ space: 4 }) {
            this.fieldLabel('分钟')
            TextInput({ text: this.minute, placeholder: '0' })
              .type(InputType.Number)
              .height(44)
              .width('100%')
              .backgroundColor($r('app.color.subtle'))
              .borderRadius(12)
              .onChange((value: string): void => { this.minute = value; })
          }
          .layoutWeight(1)
        }
        .width('100%')
        if (this.preset === PRESET_WEEKLY) {
          this.fieldLabel('星期几')
          Flex({ wrap: FlexWrap.Wrap }) {
            ForEach(WEEKDAYS, (label: string, index: number): void => {
              this.chip('周' + label, this.weekday === index,
                (): void => { this.weekday = index; })
            }, (label: string): string => 'weekday|' + label)
          }
          .width('100%')
        }
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  eventSection() {
    Column({ space: 8 }) {
      this.fieldLabel('事件来源')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(EVENT_SOURCES, (source: string): void => {
          this.chip(sourceLabel(source), this.eventSource === source, (): void => {
            this.eventSource = source;
            const events = eventsOf(source);
            this.eventName = events.length > 0 ? events[0] : '';
          })
        }, (source: string): string => 'source|' + source)
      }
      .width('100%')
      this.fieldLabel('事件')
      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(eventsOf(this.eventSource), (event: string): void => {
          this.chip(eventLabel(this.eventSource, event), this.eventName === event,
            (): void => { this.eventName = event; })
        }, (event: string): string => 'event|' + event)
      }
      .width('100%')
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
  }

  @Builder
  triggerCard(kind: string) {
    Column({ space: 8 }) {
      if (kind === 'once') {
        this.fieldLabel('日期时间（YYYY-MM-DD HH:mm）')
        TextInput({ text: this.onceText, placeholder: '2026-01-31 09:00' })
          .height(44)
          .width('100%')
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(12)
          .onChange((value: string): void => { this.onceText = value; })
      } else if (kind === 'event') {
        this.eventSection()
      } else {
        this.scheduleSection()
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(16)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  @Builder
  bodyView() {
    Scroll() {
      Column({ space: 12 }) {
        Column({ space: 8 }) {
          this.fieldLabel('名称')
          TextInput({ text: this.name, placeholder: '自动化名称' })
            .height(44)
            .width('100%')
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(12)
            .onChange((value: string): void => { this.name = value; })
          this.fieldLabel('机器人')
          if (this.isEditing()) {
            Text(this.botText())
              .fontSize(14)
              .fontColor($r('app.color.ink'))
              .width('100%')
              .padding({ top: 8, bottom: 8 })
          } else {
            Row({ space: 8 }) {
              Text(this.botText())
                .fontSize(14)
                .fontColor(this.chosen() !== undefined ? $r('app.color.ink')
                  : $r('app.color.faint'))
                .layoutWeight(1)
              Text('选择').fontSize(13).fontColor($r('app.color.primary_action'))
            }
            .width('100%')
            .height(44)
            .padding({ left: 12, right: 12 })
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(12)
            .onClick((): void => {
              if (!this.choicesLoading && this.choicesError.length === 0) {
                this.botSheet = true;
              }
            })
            if (this.choicesError.length > 0) {
              Text(this.choicesError + '，点此重试')
                .fontSize(11)
                .fontColor($r('app.color.error_text'))
                .width('100%')
                .padding({ left: 2, top: 4 })
                .onClick((): void => { this.loadChoices(); })
            } else if (!this.choicesLoading && this.choices.length === 0) {
              Text('这台电脑没有可用机器人。')
                .fontSize(11)
                .fontColor($r('app.color.muted'))
                .width('100%')
                .padding({ left: 2, top: 4 })
            }
          }
          this.fieldLabel('指令')
          TextArea({ text: this.prompt, placeholder: '每次运行时机器人要做的事' })
            .height(110)
            .width('100%')
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(12)
            .onChange((value: string): void => { this.prompt = value; })
        }
        .alignItems(HorizontalAlign.Start)
        .width('100%')
        .padding(16)
        .borderRadius(BOT_CARD_RADIUS)
        .backgroundBlurStyle(GLASS_BLUR)
        .systemMaterial(glassSurface())
        .border({ width: 1, color: $r('app.color.card_border') })

        if (!this.isEditing()) {
          Column({ space: 8 }) {
            this.fieldLabel('触发方式')
            Flex({ wrap: FlexWrap.Wrap }) {
              this.chip('定时', this.mode === MODE_SCHEDULED,
                (): void => { this.setMode(MODE_SCHEDULED); })
              this.chip('事件触发', this.mode === MODE_EVENT,
                (): void => { this.setMode(MODE_EVENT); })
              this.chip('一次性', this.mode === MODE_ONCE,
                (): void => { this.setMode(MODE_ONCE); })
            }
            .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(16)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          if (this.mode === MODE_SCHEDULED) {
            this.triggerCard('scheduled')
          } else if (this.mode === MODE_EVENT) {
            this.triggerCard('event')
          } else {
            this.triggerCard('once')
          }
        } else {
          Column({ space: 6 }) {
            this.fieldLabel('触发方式')
            Text(this.editing !== undefined ? scheduleText(this.editing.rrule) : '')
              .fontSize(14)
              .fontColor(this.editing !== undefined && this.editing.group !== GROUP_SCHEDULED
                ? $r('app.color.muted') : $r('app.color.ink'))
              .width('100%')
          }
          .alignItems(HorizontalAlign.Start)
          .width('100%')
          .padding(16)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          if (this.editing !== undefined && this.editing.group === GROUP_SCHEDULED) {
            this.triggerCard('scheduled')
          } else {
            Text('事件触发与一次性任务的规则请在电脑上的 Orca 修改。')
              .fontSize(12)
              .fontColor($r('app.color.faint'))
              .width('100%')
              .padding({ left: 4 })
          }
        }

        if (this.isEditing()) {
          Button(this.deleting ? '正在删除…' : '删除此自动化')
            .width('100%')
            .height(44)
            .fontSize(14)
            .fontColor($r('app.color.danger'))
            .backgroundColor($r('app.color.subtle'))
            .borderRadius(12)
            .enabled(!this.saving && !this.deleting)
            .opacity(this.saving || this.deleting ? 0.5 : 1)
            .onClick((): void => { this.confirmDelete(); })
        }
      }
      .width('100%')
      .padding({ left: 12, right: 12, bottom: this.embedded ? 150 : 40 })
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
        title: this.isEditing() ? '编辑自动化' : '新建自动化',
        topInset: this.topInset(),
        actionLabel: '保存',
        actionBusy: this.saving,
        actionEnabled: !this.saving && !this.deleting,
        onBack: this.onBack,
        onAction: (): void => { this.save(); }
      })
      if (this.errorText.length > 0) {
        Column() {
          Text(this.errorText)
            .fontSize(12)
            .fontColor($r('app.color.error_text'))
            .width('100%')
            .padding(12)
            .borderRadius(14)
            .backgroundColor($r('app.color.error_surface'))
        }
        .width('100%')
        .padding({ left: 12, right: 12, top: 8 })
      }
      this.bodyView()
    }
    .width('100%')
    .height('100%')
    .bindSheet($$this.botSheet, this.botSheetView(), {
      height: 460,
      dragBar: true,
      backgroundColor: $r('app.color.dialog')
    })
  }
}
