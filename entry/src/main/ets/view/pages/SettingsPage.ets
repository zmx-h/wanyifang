// [API 23+] 设置页：撤销上限 / 落子确认 / 音效振动 / 棋盘主题 / 坐标 / 自动保存 / 复盘速度
// 位置：entry/src/main/ets/view/pages/SettingsPage.ets
// 修改即时生效并持久化（SettingsStore -> Preferences）。

import { AppSettings, SettingsPatch, DEFAULT_SETTINGS, SettingsStore } from '../../data/SettingsStore';

@Component
export struct SettingsPage {
  @Consume('pathStack') pathStack: NavPathStack;
  @State settings: AppSettings = DEFAULT_SETTINGS;
  private store: SettingsStore = SettingsStore.getInstance();

  aboutToAppear(): void {
    this.settings = this.store.get();
  }

  private async save(patch: SettingsPatch): Promise<void> {
    await this.store.update(patch);
    this.settings = this.store.get();
  }

  build() {
    NavDestination() {
      Scroll() {
        Column({ space: 14 }) {
          this.SectionTitle('对局')
          this.RowToggle('落子确认（点两次确认）', this.settings.moveConfirm,
            (v: boolean) => { this.save({ moveConfirm: v }); })
          this.RowStepper('撤销上限（-1 = 无限）', this.settings.undoLimit, -1, 50,
            (v: number) => { this.save({ undoLimit: v }); })
          this.RowToggle('自动保存', this.settings.autoSave,
            (v: boolean) => { this.save({ autoSave: v }); })

          this.SectionTitle('棋盘')
          this.RowThemePicker((v: string) => { this.save({ boardTheme: v }); })
          this.RowToggle('显示坐标', this.settings.showCoordinates,
            (v: boolean) => { this.save({ showCoordinates: v }); })
          this.RowToggle('小地图默认开启', this.settings.minimapDefault,
            (v: boolean) => { this.save({ minimapDefault: v }); })

          this.SectionTitle('反馈')
          this.RowToggle('音效', this.settings.soundEnabled,
            (v: boolean) => { this.save({ soundEnabled: v }); })
          this.RowToggle('振动', this.settings.vibrationEnabled,
            (v: boolean) => { this.save({ vibrationEnabled: v }); })

          this.SectionTitle('复盘')
          this.RowStepper('自动播放间隔（毫秒）', this.settings.replaySpeedMs, 200, 5000,
            (v: number) => { this.save({ replaySpeedMs: v }); })

          Row() {
            Button('恢复默认设置')
              .fontSize(14)
              .backgroundColor($r('app.color.danger'))
              .fontColor($r('app.color.danger'))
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
          }
          .width('100%')
          .justifyContent(FlexAlign.Center)
          .margin({ top: 20, bottom: 40 })
        }
        .width('100%')
        .padding(16)
      }
      .width('100%')
      .height('100%')
      .backgroundColor($r('app.color.page_bg'))
    }
    .title('设置')
    .hideTitleBar(false)
  }

  @Builder
  SectionTitle(text: string) {
    Text(text)
      .fontSize(14)
      .fontColor($r('app.color.text_secondary'))
      .width('100%')
      .margin({ top: 6 })
  }

  @Builder
  RowToggle(label: string, value: boolean, onChange: (v: boolean) => void) {
    Row() {
      Text(label)
        .fontSize(15)
        .layoutWeight(1)
      Toggle({ type: ToggleType.Switch, isOn: value })
        .onChange(onChange)
    }
    .width('100%')
    .padding(14)
    .borderRadius(10)
    .backgroundColor($r('app.color.card_bg'))
  }

  @Builder
  RowStepper(label: string, value: number, min: number, max: number, onChange: (v: number) => void) {
    Row() {
      Text(`${label}：${value}`)
        .fontSize(15)
        .layoutWeight(1)
      Button('−')
        .fontSize(18)
        .width(36)
        .height(36)
        .borderRadius(18)
        .backgroundColor($r('app.color.btn_plain_bg'))
        .fontColor($r('app.color.text_primary'))
        .enabled(value > min)
        .onClick(() => {
          if (value - 1 >= min) {
            onChange(value - 1);
          }
        })
      Button('+')
        .fontSize(18)
        .width(36)
        .height(36)
        .borderRadius(18)
        .backgroundColor($r('app.color.accent_bg'))
        .fontColor($r('app.color.accent'))
        .margin({ left: 10 })
        .enabled(value < max)
        .onClick(() => {
          if (value + 1 <= max) {
            onChange(value + 1);
          }
        })
    }
    .width('100%')
    .padding(14)
    .borderRadius(10)
    .backgroundColor($r('app.color.card_bg'))
  }

  @Builder
  RowThemePicker(onChange: (v: string) => void) {
    Column({ space: 8 }) {
      Text('棋盘主题')
        .fontSize(15)
        .width('100%')
      Row({ space: 10 }) {
        ForEach([
          { key: 'wood', label: '经典木纹', color: '#D8B88A' },
          { key: 'dark', label: '深色', color: '#3A3A42' },
          { key: 'light', label: '浅色', color: '#F2ECDC' }
        ], (t: ThemeOption) => {
          Column({ space: 6 }) {
            Circle({ width: 44, height: 44 })
              .fill(t.color)
              .border({
                width: this.settings.boardTheme === t.key ? 3 : 1,
                color: this.settings.boardTheme === t.key ? '#2F6FDE' : '#CCCCCC'
              })
            Text(t.label)
              .fontSize(12)
              .fontColor(this.settings.boardTheme === t.key
                ? $r('app.color.brand_blue') : $r('app.color.text_secondary'))
          }
          .onClick(() => {
            onChange(t.key);
          })
        }, (t: ThemeOption): string => t.key)
      }
      .width('100%')
      .justifyContent(FlexAlign.SpaceEvenly)
    }
    .width('100%')
    .padding(14)
    .borderRadius(10)
    .backgroundColor($r('app.color.card_bg'))
  }
}

interface ThemeOption {
  key: string;
  label: string;
  color: string;
}
