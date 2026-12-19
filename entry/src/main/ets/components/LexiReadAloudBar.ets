import { LexiTheme, LexiThemePalette } from '../core/LexiTheme';
import { LexiTokens } from '../core/LexiTokens';

/** Compact transport for note read-aloud, shared by the phone editor and desktop workspace. */
@Component
export struct LexiReadAloudBar {
  @StorageProp('lexiThemePalette') private palette: LexiThemePalette = LexiTheme.current();
  @Prop state: string = 'speaking';
  @Prop message: string = '';
  @Prop progress: number = 0;
  @Prop total: number = 0;
  onStop: () => void = (): void => {};

  build() {
    Row({ space: 8 }) {
      Text(this.state === 'starting' ? '准备朗读' : '正在朗读')
        .fontSize(12).fontWeight(FontWeight.Medium).fontColor(this.palette.brand_ink)
      if (this.total > 0) {
        Text(`${Math.min(this.progress + 1, this.total)}/${this.total}`)
          .fontSize(11).fontFeature('"tnum" 1').fontColor(this.palette.text_secondary)
      }
      Text(this.message).fontSize(11).fontColor(this.palette.text_secondary)
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis }).layoutWeight(1)
      Button('停止', { type: ButtonType.Normal, buttonStyle: ButtonStyleMode.TEXTUAL })
        .height(32).fontSize(12).padding({ left: 12, right: 12 }).borderRadius(8)
        .fontColor(this.palette.text_secondary).backgroundColor(this.palette.soft_surface)
        .onClick((): void => { this.onStop(); })
    }
    .width('100%')
    .height(44)
    .padding({ left: LexiTokens.SPACE_5, right: LexiTokens.SPACE_5 })
    .backgroundColor(this.palette.brand_soft)
    .border({ width: { top: 0.5, bottom: 0.5 }, color: this.palette.divider })
  }
}
