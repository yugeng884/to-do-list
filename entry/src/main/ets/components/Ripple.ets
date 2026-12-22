import { vibrator } from '@kit.SensorServiceKit';

/** 轻微触感反馈：8ms 短振，失败（如预览器）静默忽略 */
export function tapHaptic(): void {
  try {
    vibrator.startVibration({ type: 'time', duration: 8 }, { usage: 'touch' }).catch(() => {
      // 部分环境不支持振动，忽略
    });
  } catch (e) {
    // 忽略
  }
}

/**
 * 优先级色块（无 / 低 / 中 / 高），带水波纹 + 按压回弹。
 */
@Component
export struct RippleTag {
  @Prop label: string = '';
  /** 0=无 1=低 2=中 3=高 */
  @Prop level: number = 0;
  @Prop active: boolean = false;
  @Prop widthValue: number = 64;
  onTap: () => void = () => {};

  @State private rippleScale: number = 0;
  @State private rippleAlpha: number = 0;
  @State private pressScale: number = 1;

  private tone(): ResourceColor {
    if (this.level === 3) {
      return $r('app.color.color_priority_high');
    }
    if (this.level === 2) {
      return $r('app.color.color_priority_medium');
    }
    if (this.level === 1) {
      return $r('app.color.color_priority_low');
    }
    return $r('app.color.color_chip_active_bg');
  }

  private chipBg(): ResourceColor {
    if (this.active && this.level >= 0) {
      return this.tone();
    }
    return $r('app.color.color_chip_bg');
  }

  private chipFg(): ResourceColor {
    if (this.level === -1) {
      return $r('app.color.color_primary');
    }
    if (this.level === -2) {
      return $r('app.color.color_danger');
    }
    return this.active ? Color.White : this.tone();
  }

  private startRipple(): void {
    this.rippleScale = 0;
    this.rippleAlpha = 0.45;
    // 下一帧再启动扩散，保证能看到"从点击点荡开"的起点
    setTimeout(() => {
      this.getUIContext().animateTo({ duration: 420, curve: Curve.EaseOut }, () => {
        this.rippleScale = 2.2;
        this.rippleAlpha = 0;
      });
    }, 16);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
          .width(160)
          .height(160)
          .borderRadius(80)
          .backgroundColor(Color.White)
        .opacity(this.rippleAlpha)
        .scale({ x: this.rippleScale, y: this.rippleScale })
        .hitTestBehavior(HitTestMode.None)

      Text(this.label)
        .fontSize(13)
        .fontColor(this.chipFg())
        .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
    }
    .width(64)
    .height(34)
    .borderRadius(17)
    .backgroundColor(this.chipBg())
    .clip(true)
    .scale({ x: this.pressScale, y: this.pressScale })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.getUIContext().animateTo({ duration: 90, curve: Curve.EaseOut }, () => {
          this.pressScale = 0.92;
        });
        this.startRipple();
        tapHaptic();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.getUIContext().animateTo({ duration: 140, curve: Curve.EaseOut }, () => {
          this.pressScale = 1;
        });
      }
    })
    .onClick(() => {
      this.onTap();
    })
  }
}

/**
 * 底部按钮（取消 / 保存），带水波纹 + 按压回弹。
 */
@Component
export struct RippleButton {
  @Prop label: string = '';
  @Prop primary: boolean = false;
  @Prop disabled: boolean = false;
  onTap: () => void = () => {};

  @State private rippleScale: number = 0;
  @State private rippleAlpha: number = 0;
  @State private pressScale: number = 1;

  private startRipple(): void {
    this.rippleScale = 0;
    this.rippleAlpha = this.primary ? 0.4 : 0.3;
    setTimeout(() => {
      this.getUIContext().animateTo({ duration: 460, curve: Curve.EaseOut }, () => {
        this.rippleScale = 2.6;
        this.rippleAlpha = 0;
      });
    }, 16);
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
          .width(220)
          .height(220)
          .borderRadius(110)
          .backgroundColor(Color.White)
        .opacity(this.rippleAlpha)
        .scale({ x: this.rippleScale, y: this.rippleScale })
        .hitTestBehavior(HitTestMode.None)

      Text(this.label)
        .fontSize(15)
        .fontWeight(this.primary ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.primary ? Color.White : $r('app.color.color_text_primary'))
    }
    .width('100%')
    .height(46)
    .borderRadius(23)
    .backgroundColor(this.primary ? $r('app.color.color_primary') : $r('app.color.color_chip_bg'))
    .opacity(this.disabled ? 0.4 : 1)
    .clip(true)
    .scale({ x: this.pressScale, y: this.pressScale })
    .onTouch((event: TouchEvent) => {
      if (this.disabled) {
        return;
      }
      if (event.type === TouchType.Down) {
        this.getUIContext().animateTo({ duration: 90, curve: Curve.EaseOut }, () => {
          this.pressScale = 0.96;
        });
        this.startRipple();
        tapHaptic();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.getUIContext().animateTo({ duration: 140, curve: Curve.EaseOut }, () => {
          this.pressScale = 1;
        });
      }
    })
    .onClick(() => {
      if (this.disabled) {
        return;
      }
      this.onTap();
    })
  }
}

/**
 * 工作台的三栏按钮（分类 / 账号 / 日历），带水波纹 + 按压回弹。
 */
@Component
export struct RippleTab {
  @Prop label: string = '';
  @Prop active: boolean = false;
  onTap: () => void = () => {};

  @State private rippleScale: number = 0;
  @State private rippleAlpha: number = 0;
  @State private pressScale: number = 1;

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width(240)
        .height(240)
        .borderRadius(120)
        .backgroundColor(Color.White)
        .opacity(this.rippleAlpha)
        .scale({ x: this.rippleScale, y: this.rippleScale })
        .hitTestBehavior(HitTestMode.None)

      Text(this.label)
        .fontSize(14)
        .fontWeight(this.active ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.active ? Color.White : $r('app.color.color_text_secondary'))
    }
    .width('100%')
    .height(60)
    .borderRadius(14)
    .backgroundColor(this.active ? $r('app.color.color_primary') : $r('app.color.color_chip_bg'))
    .clip(true)
    .scale({ x: this.pressScale, y: this.pressScale })
    .onTouch((event: TouchEvent) => {
      if (event.type === TouchType.Down) {
        this.getUIContext().animateTo({ duration: 90, curve: Curve.EaseOut }, () => {
          this.pressScale = 0.94;
        });
        this.rippleScale = 0;
        this.rippleAlpha = this.active ? 0.35 : 0.3;
        setTimeout(() => {
          this.getUIContext().animateTo({ duration: 420, curve: Curve.EaseOut }, () => {
            this.rippleScale = 2.0;
            this.rippleAlpha = 0;
          });
        }, 16);
        tapHaptic();
      } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
        this.getUIContext().animateTo({ duration: 140, curve: Curve.EaseOut }, () => {
          this.pressScale = 1;
        });
      }
    })
    .onClick(() => {
      this.onTap();
    })
  }
}