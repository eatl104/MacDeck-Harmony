@Component
export struct VirtualMouseOverlay {
  @Prop vMouseX: number = 60;
  @Prop vMouseY: number = 220;
  @Prop vMouseDragLock: boolean = false;
  @Prop readOnly: boolean = false;

  onToggleDragLock: () => void = () => {};
  onClose: () => void = () => {};
  onLeftTouch: (e: TouchEvent) => void = () => {};
  onBodyTouch: (e: TouchEvent) => void = () => {};
  onRightTouch: (e: TouchEvent) => void = () => {};
  onWheelTouch: (e: TouchEvent) => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      // 正上方小圆：拖选锁
      Stack() {
        Text(this.vMouseDragLock ? '锁' : '选')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.vMouseDragLock ? '#FFFFFF' : '#374151')
      }
      .width(34)
      .height(34)
      .borderRadius(17)
      .backgroundColor(this.vMouseDragLock ? '#D90A59F7' : '#B8C4CDD5')
      .border({ width: 1.5, color: this.vMouseDragLock ? '#FFFFFF' : '#994B5563' })
      .position({ x: 67, y: 4 })
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
      .onClick(() => this.onToggleDragLock())

      // 右上角小圆：关闭虚拟鼠标
      Stack() {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(12)
          .fontColor(['#1F2937'])
      }
      .width(26)
      .height(26)
      .borderRadius(13)
      .backgroundColor('#C8C4CDD5')
      .border({ width: 1.2, color: '#884B5563' })
      .position({ x: 136, y: 4 })
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
      .onClick(() => this.onClose())

      // 左侧大弧形条：鼠标左键
      Stack() {
        Text('左')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.vMouseDragLock ? '#FFFFFF' : '#374151')
      }
      .width(34)
      .height(92)
      .borderRadius({ topLeft: 28, bottomLeft: 28, topRight: 16, bottomRight: 16 })
      .backgroundColor(this.vMouseDragLock ? '#D90A59F7' : '#B8C4CDD5')
      .border({ width: 1.5, color: this.vMouseDragLock ? '#FFFFFF' : '#994B5563' })
      .position({ x: 10, y: 38 })
      .onTouch((e: TouchEvent) => this.onLeftTouch(e))

      // 正中间大圆圈：拖动移动鼠标，轻点左键单击
      Stack() {
        Column()
          .width(10)
          .height(10)
          .borderRadius(5)
          .backgroundColor('#66374151')
      }
      .width(64)
      .height(64)
      .borderRadius(32)
      .backgroundColor('#C4C4CDD5')
      .border({ width: 1.8, color: '#AA4B5563' })
      .shadow({ radius: 10, color: '#26000000', offsetX: 0, offsetY: 3 })
      .onTouch((e: TouchEvent) => this.onBodyTouch(e))

      // 右侧大弧形条：鼠标右键
      Stack() {
        Text('右')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor('#374151')
      }
      .width(34)
      .height(92)
      .borderRadius({ topLeft: 16, bottomLeft: 16, topRight: 28, bottomRight: 28 })
      .backgroundColor('#B8C4CDD5')
      .border({ width: 1.5, color: '#994B5563' })
      .position({ x: 124, y: 38 })
      .onTouch((e: TouchEvent) => this.onRightTouch(e))

      // 正下方滚轮圆钮
      Column({ space: 2.5 }) {
        Column().width(10).height(2).borderRadius(1).backgroundColor('#374151')
        Column().width(12).height(2).borderRadius(1).backgroundColor('#374151')
        Column().width(10).height(2).borderRadius(1).backgroundColor('#374151')
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .borderRadius(18)
      .backgroundColor('#B8C4CDD5')
      .border({ width: 1.5, color: '#994B5563' })
      .position({ x: 66, y: 128 })
      .onTouch((e: TouchEvent) => this.onWheelTouch(e))
    }
    .width(168)
    .height(168)
    .position({ x: this.vMouseX, y: this.vMouseY })
    .hitTestBehavior(HitTestMode.Transparent)
  }
}
