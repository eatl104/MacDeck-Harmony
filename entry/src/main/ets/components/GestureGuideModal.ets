interface GestureGuideItem {
  badge: string;
  title: string;
  desc: string;
  accent?: string;
}

@Component
export struct GestureGuideModal {
  @Prop currentTrackpadMode: boolean = true;
  @Prop isMacSession: boolean = true;
  @State viewTab: number = 0; // 0=触控板, 1=直接点按

  onClose: () => void = () => {};
  onSwitchMode: (useTrackpad: boolean) => void = () => {};

  aboutToAppear(): void {
    this.viewTab = this.currentTrackpadMode ? 0 : 1;
  }

  @Builder
  private buildGroup(header: string, items: GestureGuideItem[]) {
    Column({ space: 8 }) {
      Text(header)
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor('#6B7280')
        .width('100%')
        .padding({ left: 6 })

      Column() {
        ForEach(items, (it: GestureGuideItem, idx: number) => {
          Column() {
            Row({ space: 14 }) {
              Stack() {
                Text(it.badge)
                  .fontSize(16)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(it.accent || '#6366F1')
              }
              .width(50)
              .height(36)
              .borderRadius(10)
              .backgroundColor('#F3F4F8')
              .border({ width: 0.8, color: '#E5E7EB' })

              Column({ space: 2 }) {
                Text(it.title)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#111827')
                Text(it.desc)
                  .fontSize(12)
                  .fontColor('#6B7280')
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 11, bottom: 11 })

            if (idx < items.length - 1) {
              Divider()
                .color('#F0F1F5')
                .margin({ left: 78, right: 14 })
            }
          }
        }, (it: GestureGuideItem) => `${header}_${it.title}`)
      }
      .width('100%')
      .borderRadius(16)
      .backgroundColor('#FFFFFF')
    }
    .width('100%')
  }

  private clickItems(): GestureGuideItem[] {
    if (this.viewTab === 0) {
      return [
        { badge: '•', title: '轻点', desc: '左键点击', accent: '#6366F1' },
        { badge: '◉', title: '长按', desc: '右键（按住不动松手）', accent: '#7C3AED' },
        { badge: '••', title: '双指轻点', desc: '右键', accent: '#7C3AED' },
        { badge: '•••', title: '三指轻点', desc: '中键（开/关标签页）', accent: '#6366F1' },
      ];
    }
    return [
      { badge: '•', title: '轻点', desc: '在手指处点击', accent: '#6366F1' },
      { badge: '◉', title: '长按', desc: '在手指处右键（按住不动松手）', accent: '#7C3AED' },
      { badge: '••', title: '双指轻点', desc: '右键', accent: '#7C3AED' },
      { badge: '•••', title: '三指轻点', desc: '中键（开/关标签页）', accent: '#6366F1' },
    ];
  }

  private moveItems(): GestureGuideItem[] {
    if (this.viewTab === 0) {
      return [
        { badge: '↗', title: '单指拖动', desc: '移动指针', accent: '#2563EB' },
        { badge: '◉→', title: '长按后拖', desc: '按住左键拖动，用来拖文件、选文字', accent: '#7C3AED' },
      ];
    }
    return [
      { badge: '◉→', title: '长按后拖', desc: '按住左键拖动，用来拖文件、选文字', accent: '#7C3AED' },
      { badge: '✥', title: '单指拖动', desc: '放大时移动画面', accent: '#2563EB' },
    ];
  }

  private scrollItems(): GestureGuideItem[] {
    return [
      { badge: '⇅', title: '双指拖动', desc: '滚动页面', accent: '#059669' },
      { badge: '⤢', title: '捏合', desc: '放大或缩小画面', accent: '#0284C7' },
    ];
  }

  private toolbarItems(): GestureGuideItem[] {
    return [
      { badge: '••×2', title: '双指轻点两下', desc: '显示或隐藏顶部工具条', accent: '#374151' },
    ];
  }

  private macItems(): GestureGuideItem[] {
    return [
      { badge: '↑↑↑', title: '三指上滑', desc: '打开调度中心 (Mission Control)', accent: '#6366F1' },
      { badge: '⇄', title: '三指左右滑', desc: '切换桌面 (Spaces)', accent: '#7C3AED' },
    ];
  }

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#73000000')
        .onClick(() => this.onClose())

      Column({ space: 12 }) {
        // 顶部标题栏
        Row() {
          Blank().width(56)
          Text('手势说明')
            .fontSize(17)
            .fontWeight(FontWeight.Bold)
            .fontColor('#111827')
            .textAlign(TextAlign.Center)
            .layoutWeight(1)
          Button('完成')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .height(32)
            .padding({ left: 14, right: 14 })
            .borderRadius(16)
            .backgroundColor('#FFFFFF')
            .fontColor('#6366F1')
            .shadow({ radius: 6, color: '#14000000', offsetX: 0, offsetY: 2 })
            .onClick(() => this.onClose())
        }
        .width('100%')

        // 顶部双段切换（触控板 / 直接点按）
        Row({ space: 4 }) {
          Text('触控板')
            .fontSize(14)
            .fontWeight(this.viewTab === 0 ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.viewTab === 0 ? '#111827' : '#6B7280')
            .textAlign(TextAlign.Center)
            .height(34)
            .borderRadius(17)
            .backgroundColor(this.viewTab === 0 ? '#FFFFFF' : '#00000000')
            .shadow(this.viewTab === 0 ? { radius: 6, color: '#14000000', offsetX: 0, offsetY: 1 } : undefined)
            .layoutWeight(1)
            .onClick(() => { this.viewTab = 0; })

          Text('直接点按')
            .fontSize(14)
            .fontWeight(this.viewTab === 1 ? FontWeight.Bold : FontWeight.Medium)
            .fontColor(this.viewTab === 1 ? '#111827' : '#6B7280')
            .textAlign(TextAlign.Center)
            .height(34)
            .borderRadius(17)
            .backgroundColor(this.viewTab === 1 ? '#FFFFFF' : '#00000000')
            .shadow(this.viewTab === 1 ? { radius: 6, color: '#14000000', offsetX: 0, offsetY: 1 } : undefined)
            .layoutWeight(1)
            .onClick(() => { this.viewTab = 1; })
        }
        .width('100%')
        .padding(3)
        .borderRadius(20)
        .backgroundColor('#E5E7EB')

        // 主体滚动区
        Scroll() {
          Column({ space: 14 }) {
            if ((this.viewTab === 0 && this.currentTrackpadMode) || (this.viewTab === 1 && !this.currentTrackpadMode)) {
              Text('正在使用')
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor('#6366F1')
                .width('100%')
                .padding({ left: 6 })
            }

            this.buildGroup('点击', this.clickItems())
            this.buildGroup('移动和拖动', this.moveItems())
            this.buildGroup('滚动和缩放', this.scrollItems())
            this.buildGroup('工具条', this.toolbarItems())
            if (this.isMacSession) {
              this.buildGroup('连 Mac 时', this.macItems())
            }

            // 底部一键切换模式卡片按钮
            if ((this.viewTab === 0 && !this.currentTrackpadMode) || (this.viewTab === 1 && this.currentTrackpadMode)) {
              Button(this.viewTab === 0 ? '改用触控板' : '改用直接点按')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .width('100%')
                .height(46)
                .borderRadius(16)
                .backgroundColor('#FFFFFF')
                .fontColor('#6366F1')
                .onClick(() => {
                  this.onSwitchMode(this.viewTab === 0);
                  this.onClose();
                })
            }
          }
          .width('100%')
          .padding({ bottom: 8 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('92%')
      .height('84%')
      .constraintSize({ maxWidth: 460 })
      .padding({ left: 16, right: 16, top: 14, bottom: 14 })
      .borderRadius(26)
      .backgroundColor('#F3F4F8')
      .shadow({ radius: 28, color: '#66000000', offsetX: 0, offsetY: 10 })
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
    }
    .width('100%')
    .height('100%')
  }
}
