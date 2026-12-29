// [API 23+] 设置页：撤销上限 / 落子确认 / 音效振动 / 棋盘主题 / 坐标 / 自动保存 / 复盘速度
// 位置：entry/src/main/ets/view/pages/SettingsPage.ets
// 修改即时生效并持久化（SettingsStore -> Preferences）。
// 视觉：分组卡片（圆角 18 + hairline 分隔）、圆形色点主题选择、圆形步进器、低饱和描边恢复默认。

import { AppSettings, SettingsPatch, DEFAULT_SETTINGS, SettingsStore } from '../../data/SettingsStore';
import { DUR_FAST, RADIUS_CARD, DUR_PRESS } from '../theme/DesignTokens';

@Component
export struct SettingsPage {
  @Consume('pathStack') pathStack: NavPathStack;
  @State settings: AppSettings = DEFAULT_SETTINGS;
  @State pressedKey: string = '';
  private store: SettingsStore = SettingsStore.getInstance();

  aboutToAppear(): void {
    this.settings = this.store.get();
  }

  private async save(patch: SettingsPatch): Promise<void> {
    await this.store.update(patch);
    this.settings = this.store.get();
  }

  private onPress(key: string, event: TouchEvent): void {
    if (event.type === TouchType.Down) {
      this.pressedKey = key;
    } else if (event.type === TouchType.Up || event.type === TouchType.Cancel) {
      this.pressedKey = '';
    }
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 12 }) {
          this.SectionTitle('对局')
          Column() {
            this.RowToggle('落子确认（点两次确认）', this.settings.moveConfirm,
              (v: boolean) => { this.save({ moveConfirm: v }); })
            this.RowDivider()
            this.RowStepper('撤销上限（-1 = 无限）', this.settings.undoLimit, -1, 50,
              (v: number) => { this.save({ undoLimit: v }); })
            this.RowDivider()
            this.RowToggle('自动保存', this.settings.autoSave,
              (v: boolean) => { this.save({ autoSave: v }); })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor($r('app.color.surface_1'))
          .border({ width: 1, color: $r('app.color.hairline') })
          .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 4 })

          this.SectionTitle('棋盘')
          Column() {
            this.RowThemePicker((v: string) => { this.save({ boardTheme: v }); })
            this.RowDivider()
            this.RowToggle('显示坐标', this.settings.showCoordinates,
              (v: boolean) => { this.save({ showCoordinates: v }); })
            this.RowDivider()
            this.RowToggle('小地图默认开启', this.settings.minimapDefault,
              (v: boolean) => { this.save({ minimapDefault: v }); })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor($r('app.color.surface_1'))
          .border({ width: 1, color: $r('app.color.hairline') })
          .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 4 })

          this.SectionTitle('反馈')
          Column() {
            this.RowToggle('音效', this.settings.soundEnabled,
              (v: boolean) => { this.save({ soundEnabled: v }); })
            this.RowDivider()
            this.RowToggle('振动', this.settings.vibrationEnabled,
              (v: boolean) => { this.save({ vibrationEnabled: v }); })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor($r('app.color.surface_1'))
          .border({ width: 1, color: $r('app.color.hairline') })
          .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 4 })

          this.SectionTitle('复盘')
          Column() {
            this.RowStepper('自动播放间隔（毫秒）', this.settings.replaySpeedMs, 200, 5000,
              (v: number) => { this.save({ replaySpeedMs: v }); })
          }
          .width('100%')
          .borderRadius(RADIUS_CARD)
          .backgroundColor($r('app.color.surface_1'))
          .border({ width: 1, color: $r('app.color.hairline') })
          .shadow({ radius: 12, color: $r('app.color.shadow'), offsetY: 4 })

          Row({ space: 10 }) {
            Button('恢复默认设置')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
              .height(44)
              .borderRadius(22)
              .backgroundColor('rgba(208,64,64,0.06)')
              .fontColor($r('app.color.danger'))
              .border({ width: 1, color: 'rgba(208,64,64,0.40)' })
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.save({
                  undoLimit: DEFAULT_SETTINGS.undoLimit,
                  moveConfirm: DEFAULT_SETTINGS.moveConfirm,
                  soundEnabled: DEFAULT_SETTINGS.soundEnabled,
                  vibrationEnabled: DEFAULT_SETTINGS.vibrationEnabled,
                  boardTheme: DEFAULT_SETTINGS.boardTheme,
                  showCoordinates: DEFAULT_SETTINGS.showCoordinates,
                  autoSave: DEFAULT_SETTINGS.autoSave,
                  replaySpeedMs: DEFAULT_SETTINGS.replaySpeedMs,
                  minimapDefault: DEFAULT_SETTINGS.minimapDefault
                });
              })
            Button('完成')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .layoutWeight(1)
              .height(44)
              .borderRadius(22)
              .backgroundColor($r('app.color.accent'))
              .linearGradient({
                angle: 135,
                colors: [[$r('app.color.accent'), 0], [$r('app.color.accent_strong'), 1]]
              })
              .fontColor('#FFFFFF')
              .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.96 })
              .onClick(() => {
                this.pathStack.pop();
              })
          }
          .width('100%')
          .margin({ top: 14, bottom: 40 })
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 4 })
      }
      .width('100%')
      .height('100%')
      .linearGradient({
        angle: 165,
        colors: [[$r('app.color.bg_grad_start'), 0], [$r('app.color.bg_grad_end'), 1]]
      })
      .backgroundColor($r('app.color.page_bg'))
    }
    .title('设置')
    .hideTitleBar(false)
  }

  @Builder
  SectionTitle(text: string) {
    Text(text)
      .fontSize(12)
      .fontWeight(FontWeight.Medium)
      .letterSpacing(1)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
      .padding({ left: 4, top: 6 })
  }

  @Builder
  RowDivider() {
    Divider()
      .strokeWidth(1)
      .color($r('app.color.hairline'))
      .margin({ left: 16, right: 16 })
  }

  @Builder
  RowToggle(label: string, value: boolean, onChange: (v: boolean) => void) {
    Row({ space: 12 }) {
      Text(label)
        .fontSize(15)
        .fontColor($r('app.color.text_primary'))
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: value })
        .selectedColor($r('app.color.accent'))
        .onChange(onChange)
    }
    .width('100%')
    .padding({ left: 16, right: 14, top: 11, bottom: 11 })
  }

  @Builder
  RowStepper(label: string, value: number, min: number, max: number, onChange: (v: number) => void) {
    Row({ space: 10 }) {
      Column({ space: 2 }) {
        Text(label)
          .fontSize(15)
          .fontColor($r('app.color.text_primary'))
        Text(value < 0 ? '∞ 无限' : `${value}`)
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontFamily('monospace')
          .fontColor($r('app.color.accent'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button('−')
        .fontSize(18)
        .width(38)
        .height(38)
        .padding(0)
        .borderRadius(19)
        .backgroundColor($r('app.color.surface_2'))
        .fontColor($r('app.color.text_primary'))
        .border({ width: 1, color: $r('app.color.hairline') })
        .opacity(value > min ? 1 : 0.4)
        .scale({
          x: this.pressedKey === `step_${label}_dec` ? 0.92 : 1,
          y: this.pressedKey === `step_${label}_dec` ? 0.92 : 1
        })
        .animation({ duration: DUR_PRESS, curve: Curve.EaseOut })
        .onTouch((event: TouchEvent) => { this.onPress(`step_${label}_dec`, event); })
        .enabled(value > min)
        .onClick(() => {
          if (value - 1 >= min) {
            onChange(value - 1);
          }
        })
      Button('+')
        .fontSize(18)
        .width(38)
        .height(38)
        .padding(0)
        .borderRadius(19)
        .backgroundColor($r('app.color.accent_bg'))
        .fontColor($r('app.color.accent'))
        .opacity(value < max ? 1 : 0.4)
        .scale({
          x: this.pressedKey === `step_${label}_inc` ? 0.92 : 1,
          y: this.pressedKey === `step_${label}_inc` ? 0.92 : 1
        })
        .animation({ duration: DUR_PRESS, curve: Curve.EaseOut })
        .onTouch((event: TouchEvent) => { this.onPress(`step_${label}_inc`, event); })
        .enabled(value < max)
        .onClick(() => {
          if (value + 1 <= max) {
            onChange(value + 1);
          }
        })
    }
    .width('100%')
    .padding({ left: 16, right: 14, top: 11, bottom: 11 })
  }

  @Builder
  RowThemePicker(onChange: (v: string) => void) {
    Column({ space: 10 }) {
      Text('棋盘主题')
        .fontSize(15)
        .fontColor($r('app.color.text_primary'))
        .width('100%')
      Row() {
        ForEach([
          { key: 'wood', label: '经典木纹', color: '#D8B88A' },
          { key: 'dark', label: '深色', color: '#3A3A42' },
          { key: 'light', label: '浅色', color: '#F2ECDC' }
        ], (t: ThemeOption) => {
          Column({ space: 8 }) {
            Stack({ alignContent: Alignment.Center }) {
              // 选中外环
              Circle({ width: 52, height: 52 })
                .fill(Color.Transparent)
                .stroke(this.settings.boardTheme === t.key
                  ? $r('app.color.brand_blue') : $r('app.color.hairline'))
                .strokeWidth(this.settings.boardTheme === t.key ? 2 : 1)
              // 色点
              Circle({ width: 38, height: 38 })
                .fill(t.color)
                .stroke('rgba(0,0,0,0.10)')
                .strokeWidth(1)
              // 选中勾
              if (this.settings.boardTheme === t.key) {
                Stack({ alignContent: Alignment.Center }) {
                  Circle({ width: 18, height: 18 })
                    .fill($r('app.color.brand_blue'))
                  Text('✓')
                    .fontSize(11)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#FFFFFF')
                }
                .width(18)
                .height(18)
                .offset({ x: 17, y: 17 })
              }
            }
            .width(52)
            .height(52)
            .scale({
              x: this.settings.boardTheme === t.key ? 1.06 : 1,
              y: this.settings.boardTheme === t.key ? 1.06 : 1
            })
            .animation({ duration: DUR_FAST, curve: Curve.EaseOut })

            Text(t.label)
              .fontSize(12)
              .fontWeight(this.settings.boardTheme === t.key ? FontWeight.Medium : FontWeight.Normal)
              .fontColor(this.settings.boardTheme === t.key
                ? $r('app.color.brand_blue') : $r('app.color.text_secondary'))
          }
          .clickEffect({ level: ClickEffectLevel.LIGHT, scale: 0.94 })
          .onClick(() => {
            onChange(t.key);
          })
        }, (t: ThemeOption): string => t.key)
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceEvenly)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
  }
}

interface ThemeOption {
  key: string;
  label: string;
  color: string;
}
