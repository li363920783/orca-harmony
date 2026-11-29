/** Settings page, reached from the 44pt gear in a tab header. */
import { IconButton } from '../orca/ui/HomeHeader';
import { GLASS_BLUR, GLASS_BLUR_THIN, glassSurface, glassThin } from '../orca/ui/Chrome';

@ComponentV2
export struct SettingsPage {
  @Param statusText: string = '';
  @Param endpoint: string = '';
  @Param runtimeId: string = '';
  @Param workspaceCount: number = 0;
  @Param botCount: number = 0;
  /** Display names of every computer in the current fleet. */
  @Param computers: string[] = [];
  @Event onAddLink: (link: string) => void = (link: string): void => {};
  @Event onBack: () => void = (): void => {};
  @Event onReconnect: () => void = (): void => {};
  @Event onDisconnectKeep: () => void = (): void => {};
  @Event onChangeLink: () => void = (): void => {};

  @Local newLink: string = '';

  @Builder
  metaRow(label: string, value: string) {
    Row() {
      Text(label)
        .fontSize(12)
        .fontColor($r('app.color.faint'))
        .width(70)
      Text(value.length > 0 ? value : '—')
        .fontSize(12)
        .fontColor($r('app.color.ink_soft'))
        .layoutWeight(1)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .width('100%')
  }

  build() {
    Column({ space: 0 }) {
      Row({ space: 8 }) {
        IconButton({ icon: $r('sys.symbol.chevron_left'), label: '返回', onTap: this.onBack })
        Text('设置')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('app.color.ink'))
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 12, right: 18, top: 6, bottom: 6 })

      Scroll() {
        Column({ space: 12 }) {
          Column({ space: 10 }) {
            Text('连接')
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .width('100%')
            this.metaRow('状态', this.statusText)
            this.metaRow('主机', this.endpoint)
            this.metaRow('运行时', this.runtimeId)
            this.metaRow('工作区', this.workspaceCount + ' 个 · ' + this.botCount + ' 个机器人')
            this.metaRow('电脑', this.computers.length + ' 台')
            ForEach(this.computers, (name: string): void => {
              Row({ space: 8 }) {
                Circle({ width: 7, height: 7 })
                  .fill($r('app.color.running'))
                Text(name)
                  .fontSize(12)
                  .fontColor($r('app.color.ink_soft'))
                  .layoutWeight(1)
                  .maxLines(1)
              }
              .width('100%')
              .padding({ left: 70 })
            }, (name: string): string => 'host|' + name)
          }
          .width('100%')
          .padding(18)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          Column({ space: 10 }) {
            Text('再连一台电脑')
              .fontSize(12)
              .fontColor($r('app.color.muted'))
              .width('100%')
            TextInput({ text: this.newLink, placeholder: '粘贴另一台机器的 orca://pair 链接' })
              .type(InputType.Password)
              .height(44)
              .fontSize(13)
              .onChange((value: string): void => { this.newLink = value; })
            Button('添加并连接')
              .width('100%')
              .height(44)
              .fontSize(14)
              .fontColor($r('app.color.ink'))
              .backgroundColor(Color.Transparent)
              .backgroundBlurStyle(GLASS_BLUR_THIN)
              .systemMaterial(glassThin())
              .border({ width: 1, color: $r('app.color.card_border') })
              .borderRadius(16)
              .onClick((): void => {
                const link = this.newLink;
                this.newLink = '';
                this.onAddLink(link);
              })
            Text('每台电脑一条独立连接，列表按电脑分段；配对链接含 device token，不要外发。')
              .fontSize(11)
              .fontColor($r('app.color.faint'))
          }
          .width('100%')
          .padding(18)
          .borderRadius(22)
          .backgroundBlurStyle(GLASS_BLUR)
          .systemMaterial(glassSurface())
          .border({ width: 1, color: $r('app.color.card_border') })

          Button('重新连接')
            .width('100%')
            .height(48)
            .fontSize(14)
            .fontColor($r('app.color.ink'))
            .backgroundColor(Color.Transparent)
            .backgroundBlurStyle(GLASS_BLUR_THIN)
            .systemMaterial(glassThin())
            .border({ width: 1, color: $r('app.color.card_border') })
            .borderRadius(18)
            .onClick((): void => { this.onReconnect(); })
          Button('断开连接（保留配对）')
            .width('100%')
            .height(48)
            .fontSize(14)
            .fontColor($r('app.color.ink'))
            .backgroundColor(Color.Transparent)
            .backgroundBlurStyle(GLASS_BLUR_THIN)
            .systemMaterial(glassThin())
            .border({ width: 1, color: $r('app.color.card_border') })
            .borderRadius(18)
            .onClick((): void => { this.onDisconnectKeep(); })
          Button('更换配对链接')
            .width('100%')
            .height(48)
            .fontSize(14)
            .fontColor($r('app.color.danger'))
            .backgroundColor(Color.Transparent)
            .backgroundBlurStyle(GLASS_BLUR_THIN)
            .systemMaterial(glassThin())
            .border({ width: 1, color: $r('app.color.danger') })
            .borderRadius(18)
            .onClick((): void => { this.onChangeLink(); })
          Text('Orca Native · 原生鸿蒙客户端')
            .fontSize(11)
            .fontColor($r('app.color.faint'))
            .width('100%')
            .textAlign(TextAlign.Center)
            .margin({ top: 8 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 40 })
      }
      .width('100%')
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .height('100%')
  }
}