/** Bot face: shipped mascot, uploaded PNG, emoji, or the name's initial — never a blank square. */
import { BotRow } from '../app/WorkspaceModels';
import { stateColor } from './StatusDot';
import { glassThin } from './Chrome';

const MASCOT_PREFIX: string = 'mascot:';
const UPLOAD_PREFIX: string = 'upload:';

/** The 20 shipped mascots are `rawfile` assets, so the id maps to a compile-time resource. */
export function mascotResource(id: string): Resource | null {
  if (id === 'A1') { return $rawfile('bot-mascots/A1.webp'); }
  if (id === 'B1') { return $rawfile('bot-mascots/B1.webp'); }
  if (id === 'D1') { return $rawfile('bot-mascots/D1.webp'); }
  if (id === 'E1') { return $rawfile('bot-mascots/E1.webp'); }
  if (id === 'F1') { return $rawfile('bot-mascots/F1.webp'); }
  if (id === 'G1') { return $rawfile('bot-mascots/G1.webp'); }
  if (id === 'H1') { return $rawfile('bot-mascots/H1.webp'); }
  if (id === 'H2') { return $rawfile('bot-mascots/H2.webp'); }
  if (id === 'I1') { return $rawfile('bot-mascots/I1.webp'); }
  if (id === 'J1') { return $rawfile('bot-mascots/J1.webp'); }
  if (id === 'K2') { return $rawfile('bot-mascots/K2.webp'); }
  if (id === 'L2') { return $rawfile('bot-mascots/L2.webp'); }
  if (id === 'M1') { return $rawfile('bot-mascots/M1.webp'); }
  if (id === 'N1') { return $rawfile('bot-mascots/N1.webp'); }
  if (id === 'O1') { return $rawfile('bot-mascots/O1.webp'); }
  if (id === 'P3') { return $rawfile('bot-mascots/P3.webp'); }
  if (id === 'Q1') { return $rawfile('bot-mascots/Q1.webp'); }
  if (id === 'R3') { return $rawfile('bot-mascots/R3.webp'); }
  if (id === 'S2') { return $rawfile('bot-mascots/S2.webp'); }
  if (id === 'T1') { return $rawfile('bot-mascots/T1.webp'); }
  return null;
}

/** A bot's own face string is short and not a picture prefix: draw it as typed. */
function isEmojiFace(avatar: string): boolean {
  if (avatar.length === 0 || avatar.length > 4) {
    return false;
  }
  return avatar.indexOf(MASCOT_PREFIX) !== 0 && avatar.indexOf(UPLOAD_PREFIX) !== 0;
}

/** One bot's face plus its status mark; the mark sits on the card's own surface colour. */
@ComponentV2
export struct BotAvatar {
  @Param bot: BotRow = new BotRow();
  @Param diameter: number = 32;
  /** The card colour behind the mark, so the badge ring blends in. */
  @Param surface: ResourceColor = Color.Transparent;
  @Param showStatus: boolean = true;

  private mascotId(): string {
    if (this.bot.avatar.indexOf(MASCOT_PREFIX) === 0) {
      return this.bot.avatar.substring(MASCOT_PREFIX.length);
    }
    return '';
  }

  /** `bots.list` sends no run state; the service folds it from the bot's ps rows. */
  private spins(): boolean {
    return this.bot.status === 'working'
      || this.bot.status === 'waiting'
      || this.bot.status === 'permission';
  }

  private needsMark(): boolean {
    return this.showStatus && (this.bot.paused || this.spins() || this.bot.needsYou > 0);
  }

  /** Dark avatar swatches need light text; light swatches keep the existing dark ink. */
  private initialInk(): ResourceColor {
    const raw = this.bot.avatarColor.length > 0 ? this.bot.avatarColor : '#B3DBF4';
    if (raw.length !== 7 || raw.charAt(0) !== '#') {
      return $r('app.color.ink');
    }
    const r = parseInt(raw.substring(1, 3), 16);
    const g = parseInt(raw.substring(3, 5), 16);
    const b = parseInt(raw.substring(5, 7), 16);
    return 0.2126 * r + 0.7152 * g + 0.0722 * b < 150 ? Color.White : $r('app.color.ink');
  }

  build() {
    Stack() {
      // Round tray, not a rounded square: bots read as circular faces, workspaces as square icons.
      Stack()
        .width(this.diameter + 4)
        .height(this.diameter + 4)
        .borderRadius((this.diameter + 4) / 2)
        .backgroundBlurStyle(BlurStyle.COMPONENT_THIN)
        .systemMaterial(glassThin())
      Stack() {
        if (this.mascotId().length > 0 && mascotResource(this.mascotId()) !== null) {
          Image(mascotResource(this.mascotId()))
            .width(this.diameter)
            .height(this.diameter)
            .objectFit(ImageFit.Cover)
        } else if (this.bot.avatar.indexOf(UPLOAD_PREFIX) === 0 && this.bot.png.length > 0) {
          Image('data:image/png;base64,' + this.bot.png)
            .width(this.diameter)
            .height(this.diameter)
            .objectFit(ImageFit.Cover)
        } else if (isEmojiFace(this.bot.avatar)) {
          Text(this.bot.avatar)
            .fontSize(this.diameter * 0.6)
            .textAlign(TextAlign.Center)
        } else {
          Text(this.bot.name.length > 0 ? this.bot.name.substring(0, 1).toUpperCase() : '?')
            .fontSize(this.diameter * 0.6)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.initialInk())
            .textAlign(TextAlign.Center)
        }
      }
      .width(this.diameter)
      .height(this.diameter)
      .borderRadius(this.diameter / 2)
      // Tinted sphere: the bot's own colour at the lower-left, a soft sheen into the glass tray.
      .linearGradient({
        angle: 140,
        colors: [[this.bot.avatarColor.length > 0 ? this.bot.avatarColor : '#B3DBF4', 0.0],
          [$r('app.color.code_surface'), 1.0]]
      })
      .shadow({ radius: 9, color: $r('app.color.shadow'), offsetY: 3 })
      .clip(true)
      if (this.needsMark()) {
        Stack() {
          if (this.bot.paused) {
            Circle({ width: this.diameter * 0.36, height: this.diameter * 0.36 })
              .fill($r('app.color.faint'))
          } else if (this.spins()) {
            LoadingProgress()
              .width(this.diameter * 0.42)
              .height(this.diameter * 0.42)
              .color(stateColor(this.bot.status))
          } else {
            Circle({ width: this.diameter * 0.36, height: this.diameter * 0.36 })
              .fill(stateColor('blocked'))
          }
        }
        .width(this.diameter * 0.42 + 8)
        .height(this.diameter * 0.42 + 8)
        .borderRadius(this.diameter)
        .backgroundColor(this.surface)
        .offset({ x: this.diameter * 0.3, y: this.diameter * 0.3 })
      }
    }
    .width(this.diameter + 4)
    .height(this.diameter + 4)
    .alignContent(Alignment.Center)
  }
}