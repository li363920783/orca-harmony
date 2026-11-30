/** New bot: name, agent, computer, and picture — the desktop dialog's form, on the phone. */
import { promptAction } from '@kit.ArkUI';
import { BotRow } from '../../orca/app/WorkspaceModels';
import { ConnectionService } from '../../orca/app/ConnectionService';
import {
  AgentChoices, BotConfig, BOT_NAME_MAX_LENGTH, agentLabel, createBot, mascotAvatar, readAgentChoices
} from '../../orca/app/botApi';
import { hostErrorText } from '../../orca/app/hostErrors';
import { BotAvatar, mascotResource } from '../../orca/ui/BotAvatar';
import { GLASS_BLUR, glassSurface } from '../../orca/ui/Chrome';
import { WindowInsets, windowInsets } from '../../orca/platform/WindowInsets';
import { BotPageHeader, BOT_CARD_RADIUS } from './BotPageHeader';

/** The pickable mascots; S2 is retired on the host, so it is not offered. */
const MASCOTS: string[] = [
  'A1', 'B1', 'D1', 'E1', 'F1', 'G1', 'H1', 'H2', 'I1', 'J1',
  'K2', 'L2', 'M1', 'N1', 'O1', 'P3', 'Q1', 'R3', 'T1'
];

function randomMascot(current: string): string {
  const pool: string[] = [];
  for (let i = 0; i < MASCOTS.length; i++) {
    if (MASCOTS[i] !== current) {
      pool.push(MASCOTS[i]);
    }
  }
  return pool[Math.min(pool.length - 1, Math.floor(Math.random() * pool.length))];
}

@ComponentV2
export struct BotNewPage {
  @Param service: ConnectionService = new ConnectionService();
  /** Where the form starts; '' is the paired desktop. */
  @Param hostId: string = '';
  @Event onBack: () => void = (): void => {};
  @Event onCreated: (bot: BotRow) => void = (bot: BotRow): void => {};

  @Local loading: boolean = true;
  @Local saving: boolean = false;
  @Local errorText: string = '';
  @Local name: string = '';
  @Local agent: string = '';
  @Local mascot: string = randomMascot('');
  @Local host: string = '';
  @Local agents: string[] = [];
  @Local hosts: string[] = [];
  @Local insets: WindowInsets = windowInsets();

  aboutToAppear(): void {
    this.host = this.hostId;
    this.hosts = this.service.hostKeys();
    this.load();
  }

  private topInset(): number {
    return this.getUIContext().px2vp(this.insets.top);
  }

  private hostLabel(key: string): string {
    const label = this.service.hostLabel(key);
    return label.length > 0 ? label : '这台电脑';
  }

  /** The choices belong to the chosen computer: a different one may run different agents. */
  private async load(): Promise<void> {
    if (!this.service.isConnected()) {
      this.loading = false;
      this.errorText = '连接已断开';
      return;
    }
    this.loading = true;
    this.errorText = '';
    try {
      const choices: AgentChoices = await readAgentChoices(this.service, this.host);
      this.agents = choices.agents;
      this.agent = choices.defaultAgent.length > 0 ? choices.defaultAgent
        : (choices.agents.length > 0 ? choices.agents[0] : '');
      if (this.agents.length === 0) {
        this.errorText = '这台电脑还没有可用的 Agent，先在桌面端装好一个再创建机器人。';
      }
    } catch (err) {
      this.errorText = '读取 Agent 失败：' + hostErrorText(err);
    }
    this.loading = false;
  }

  private async pickHost(key: string): Promise<void> {
    if (this.host === key || this.saving) {
      return;
    }
    this.host = key;
    await this.load();
  }

  private canCreate(): boolean {
    return !this.saving && !this.loading && this.name.trim().length > 0 && this.agent.length > 0;
  }

  private draftBot(): BotRow {
    const row = new BotRow();
    row.name = this.name.trim();
    row.agent = this.agent;
    row.avatar = mascotAvatar(this.mascot);
    row.avatarColor = '#b3dbf4';
    row.hostId = this.host;
    row.hostLabel = this.hostLabel(this.host);
    return row;
  }

  private async submit(): Promise<void> {
    if (!this.canCreate()) {
      return;
    }
    this.saving = true;
    this.errorText = '';
    try {
      const config: BotConfig = await createBot(this.service, this.host, this.name.trim(),
        this.agent, mascotAvatar(this.mascot));
      const row = this.draftBot();
      row.id = config.id;
      row.name = config.name;
      row.avatar = config.avatar;
      row.avatarColor = config.avatarColor;
      promptAction.showToast({ message: '已创建「' + config.name + '」' });
      this.onCreated(row);
    } catch (err) {
      this.errorText = '创建失败：' + hostErrorText(err);
    }
    this.saving = false;
  }

  @Builder
  chip(label: string, selected: boolean, onTap: () => void) {
    Text(label)
      .fontSize(14)
      .fontColor(selected ? $r('app.color.on_primary_action') : $r('app.color.ink'))
      .padding({ left: 14, right: 14, top: 9, bottom: 9 })
      .borderRadius(16)
      .backgroundColor(selected ? $r('app.color.primary_action') : $r('app.color.subtle'))
      .maxLines(1)
      .onClick((): void => { onTap(); })
  }

  @Builder
  tile(id: string) {
    Stack() {
      Image(mascotResource(id))
        .width(48)
        .height(48)
        .objectFit(ImageFit.Cover)
        .borderRadius(12)
    }
    .width(56)
    .height(56)
    .borderRadius(14)
    .border({
      width: this.mascot === id ? 2 : 1,
      color: this.mascot === id ? $r('app.color.ink') : Color.Transparent
    })
    .onClick((): void => { this.mascot = id; })
  }

  @Builder
  card() {
    Column({ space: 10 }) {
      Column({ space: 10 }) {
        BotAvatar({ bot: this.draftBot(), diameter: 72, surface: $r('app.color.canvas'), showStatus: false })
        TextInput({ text: this.name, placeholder: '机器人名字' })
          .height(46)
          .fontSize(16)
          .maxLength(BOT_NAME_MAX_LENGTH)
          .backgroundColor($r('app.color.subtle'))
          .borderRadius(14)
          .padding({ left: 14, right: 14 })
          .onChange((value: string): void => { this.name = value; })
      }
      .width('100%')

      if (this.hosts.length > 1) {
        Text('运行在')
          .fontSize(12)
          .fontColor($r('app.color.muted'))
          .width('100%')
        Scroll() {
          Row({ space: 8 }) {
            ForEach(this.hosts, (key: string): void => {
              this.chip(this.hostLabel(key), this.host === key, (): void => { this.pickHost(key); })
            }, (key: string): string => 'host|' + key)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
      }

      Text('用哪个 Agent')
        .fontSize(12)
        .fontColor($r('app.color.muted'))
        .width('100%')
      if (this.loading) {
        Row({ space: 10 }) {
          LoadingProgress().width(20).height(20).color($r('app.color.muted'))
          Text('正在读取 Agent…').fontSize(13).fontColor($r('app.color.muted'))
        }
        .width('100%')
      } else {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.agents, (agent: string): void => {
            Row() {
              this.chip(agentLabel(agent), this.agent === agent, (): void => { this.agent = agent; })
            }
            .margin({ right: 8, bottom: 8 })
          }, (agent: string): string => 'agent|' + agent)
        }
        .width('100%')
      }
    }
    .alignItems(HorizontalAlign.Start)
    .width('100%')
    .padding(18)
    .borderRadius(BOT_CARD_RADIUS)
    .backgroundBlurStyle(GLASS_BLUR)
    .systemMaterial(glassSurface())
    .border({ width: 1, color: $r('app.color.card_border') })
  }

  build() {
    Column({ space: 0 }) {
      BotPageHeader({
        title: '新建机器人',
        topInset: this.topInset(),
        actionLabel: '创建',
        actionBusy: this.saving,
        actionEnabled: this.canCreate(),
        onBack: this.onBack,
        onAction: (): void => { this.submit(); }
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

          this.card()

          Column({ space: 10 }) {
            Row() {
              Text('头像')
                .fontSize(12)
                .fontColor($r('app.color.muted'))
                .layoutWeight(1)
              Text('换一个')
                .fontSize(12)
                .fontColor($r('app.color.primary_action'))
                .onClick((): void => { this.mascot = randomMascot(this.mascot); })
            }
            .width('100%')
            Grid() {
              ForEach(MASCOTS, (id: string): void => {
                GridItem() {
                  this.tile(id)
                }
              }, (id: string): string => id)
            }
            .columnsTemplate('repeat(5, 1fr)')
            .columnsGap(8)
            .rowsGap(8)
            .height(4 * 64)
          }
          .width('100%')
          .padding(18)
          .borderRadius(BOT_CARD_RADIUS)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          Text('创建后它会先在自己的聊天里跟你打招呼；底色和 SOUL 描述可以在「名称与头像」里再改。')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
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
