/** Bot face: shipped mascot, uploaded PNG, emoji, or the name's initial — never a blank square. */
import { BotRow } from '../app/WorkspaceModels';
import { C_BLOCKED, C_IDLE } from './StatusDot';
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

  private needsMark(): boolean {
    return this.showStatus && (this.bot.paused || this.bot.needsYou > 0);
  }

  build() {
    Stack() {
      // Glass tray under the face: the immersive material has something to blur.
      Stack()
        .width(this.diameter + 4)
        .height(this.diameter + 4)
        .borderRadius((this.diameter + 4) / 4)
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
            .fontWeight(FontWeight.Medium)
            .fontColor('#1D2B36')
            .textAlign(TextAlign.Center)
        }
      }
      .width(this.diameter)
      .height(this.diameter)
      .borderRadius(this.diameter / 4)
      .backgroundColor(this.bot.avatarColor.length > 0 ? this.bot.avatarColor : '#b3dbf4')
      .clip(true)
      if (this.needsMark()) {
        Stack() {
          Circle({ width: this.diameter * 0.36, height: this.diameter * 0.36 })
            .fill(this.bot.paused ? C_IDLE : C_BLOCKED)
        }
        .width(this.diameter * 0.36 + 4)
        .height(this.diameter * 0.36 + 4)
        .borderRadius(this.diameter)
        .backgroundColor(this.surface)
        .offset({ x: this.diameter * 0.32, y: this.diameter * 0.32 })
      }
    }
    .width(this.diameter + 4)
    .height(this.diameter + 4)
    .alignContent(Alignment.Center)
  }
}