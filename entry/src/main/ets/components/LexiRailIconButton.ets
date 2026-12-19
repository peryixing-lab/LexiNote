import { LexiTheme, LexiThemePalette } from '../core/LexiTheme';
import { LexiTokens } from '../core/LexiTokens';
import { LexiIcon } from './LexiIcon';

/**
 * Isolated desktop rail / toolbar icon button.
 *
 * Keeps hover, press, and tooltip state strictly local to each button instance so interacting
 * with one button never re-renders or flashes sibling buttons, uses `stateEffect(false)` to avoid
 * competing system press ripples, and displays a lightweight non-blocking tooltip on mouse hover.
 */
@Component
export struct LexiRailIconButton {
  @StorageProp('lexiThemePalette') private palette: LexiThemePalette = LexiTheme.current();
  @Prop buttonId: string = '';
  @Prop iconKind: string = 'lexi'; // 'lexi' | 'symbol' | 'text' | 'media'
  @Prop iconName: string = 'note';
  @Prop symbolRes: Resource | undefined = undefined;
  @Prop mediaRes: Resource | undefined = undefined;
  @Prop glyphText: string = '';
  @Prop iconSize: number = 19;
  @Prop buttonSize: number = LexiTokens.LAYOUT_ICON_RAIL;
  @Prop selected: boolean = false;
  @Prop mutedWhenUnselected: boolean = true;
  @Prop tooltip: string = '';
  @Prop tooltipPlacement: Placement = Placement.Right;
  action: () => void = (): void => {};

  @State private hovered: boolean = false;
  @State private pressed: boolean = false;
  @State private showTooltip: boolean = false;
  private tooltipTimer: number = -1;

  aboutToDisappear(): void {
    this.clearTooltipTimer();
  }

  private clearTooltipTimer(): void {
    if (this.tooltipTimer >= 0) {
      clearTimeout(this.tooltipTimer);
      this.tooltipTimer = -1;
    }
  }

  private hideTooltipNow(): void {
    this.clearTooltipTimer();
    if (this.showTooltip) {
      this.showTooltip = false;
    }
  }

  private handleHover(isHover: boolean): void {
    this.hovered = isHover;
    if (isHover && this.tooltip.length > 0 && !this.pressed) {
      this.clearTooltipTimer();
      this.tooltipTimer = setTimeout((): void => {
        this.tooltipTimer = -1;
        if (this.hovered && !this.pressed) {
          this.showTooltip = true;
        }
      }, 120);
    } else {
      this.hideTooltipNow();
    }
  }

  private resolvedBackground(): ResourceColor {
    if (this.pressed) {
      return LexiTokens.pressedBg(this.palette);
    }
    if (this.selected) {
      return this.palette.workspace_selection;
    }
    if (this.hovered) {
      return LexiTokens.hoverBg(this.palette);
    }
    return Color.Transparent;
  }

  @Builder
  private tooltipContent() {
    Row() {
      Text(this.tooltip)
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.palette.text_primary)
        .maxLines(1)
    }
    .padding({ left: 10, right: 10, top: 6, bottom: 6 })
    .hitTestBehavior(HitTestMode.None)
  }

  build() {
    Button({ type: ButtonType.Normal, stateEffect: false }) {
      if (this.iconKind === 'symbol' && this.symbolRes !== undefined) {
        SymbolGlyph(this.symbolRes)
          .fontSize(this.iconSize)
          .fontColor([this.selected ? this.palette.brand : this.palette.text_secondary])
      } else if (this.iconKind === 'text') {
        Text(this.glyphText)
          .fontSize(this.iconSize)
          .fontColor(this.selected ? this.palette.brand : this.palette.text_secondary)
      } else if (this.iconKind === 'media' && this.mediaRes !== undefined) {
        Image(this.mediaRes)
          .supportSvg2(true)
          .syncLoad(true)
          .colorFilter(this.selected ? this.palette.brand : this.palette.text_secondary)
          .width(this.iconSize)
          .height(this.iconSize)
          .draggable(false)
          .accessibilityLevel('no')
      } else {
        LexiIcon({
          name: this.iconName,
          iconSize: this.iconSize,
          muted: this.mutedWhenUnselected ? !this.selected : false
        })
      }
    }
    .id(this.buttonId)
    .width(this.buttonSize)
    .height(this.buttonSize)
    .padding(0)
    .borderRadius(LexiTokens.RADIUS_SM)
    .backgroundColor(this.resolvedBackground())
    .onHover((isHover: boolean): void => {
      this.handleHover(isHover);
    })
    .onTouch((event: TouchEvent): void => {
      if (event.type === TouchType.Down) {
        this.pressed = true;
        this.hideTooltipNow();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.pressed = false;
      }
    })
    .bindPopup(this.showTooltip && this.tooltip.length > 0, {
      builder: this.tooltipContent,
      placement: this.tooltipPlacement,
      enableArrow: true,
      arrowWidth: 10,
      arrowHeight: 5,
      radius: 8,
      targetSpace: 6,
      mask: false,
      focusable: false,
      autoCancel: false,
      popupColor: this.palette.surface,
      backgroundBlurStyle: BlurStyle.NONE,
      shadow: ShadowStyle.OUTER_DEFAULT_SM
    })
    .accessibilityText(this.tooltip)
    .onClick((): void => {
      this.hideTooltipNow();
      this.pressed = false;
      this.action();
    })
  }
}
