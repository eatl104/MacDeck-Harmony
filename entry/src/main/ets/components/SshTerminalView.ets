import { SSH_QUICK_KEYS, SshQuickKey } from '../model/RemoteTypes';

@Component
export struct SshTerminalView {
  @Prop sshTitle: string = '';
  @Prop sshConnected: boolean = false;
  @Prop sshStateText: string = '';
  @Prop sshOutput: string = '';
  @Prop sshFontSize: number = 13;
  @Link sshInput: string;
  @Prop imeHeightVp: number = 0;
  @Prop aliveCount: number = 0;
  sshScroller: Scroller = new Scroller();

  onFontSizeDelta: (delta: number) => void = () => {};
  onClearOutput: () => void = () => {};
  onCopyOutput: () => void = () => {};
  onOpenFiles: () => void = () => {};
  onOpenSwitcher: () => void = () => {};
  onDisconnect: () => void = () => {};
  onSendSeq: (seq: string) => void = () => {};
  onSendCommandLine: () => void = () => {};
  onPaste: () => void = () => {};
  onToast: (msg: string) => void = () => {};

  build() {
    Column() {
      // 顶部状态与工具栏
      Row({ space: 6 }) {
        Column()
          .width(8)
          .height(8)
          .borderRadius(4)
          .backgroundColor(this.sshConnected ? '#10B981' : '#F59E0B')

        Column({ space: 1 }) {
          Text(this.sshTitle)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F3F4F6')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.sshStateText)
            .fontSize(10)
            .fontColor(this.sshConnected ? '#34D399' : '#FBBF24')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('A-')
          .fontSize(11).height(28).padding({ left: 7, right: 7 })
          .backgroundColor('#30363D').fontColor('#E5E7EB')
          .onClick(() => this.onFontSizeDelta(-1))

        Button('A+')
          .fontSize(11).height(28).padding({ left: 7, right: 7 })
          .backgroundColor('#30363D').fontColor('#E5E7EB')
          .onClick(() => this.onFontSizeDelta(1))

        Button('清屏')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor('#30363D').fontColor('#E5E7EB')
          .onClick(() => this.onClearOutput())

        Button('复制')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor('#30363D').fontColor('#E5E7EB')
          .onClick(() => this.onCopyOutput())

        Button('文件')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor('#0F766E').fontColor('#FFFFFF')
          .onClick(() => this.onOpenFiles())

        Button(this.aliveCount > 1 ? `切换(${this.aliveCount})` : '切换')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor(this.aliveCount > 1 ? '#0284C7' : '#30363D').fontColor('#FFFFFF')
          .onClick(() => this.onOpenSwitcher())

        Button('断开')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor('#DC2626').fontColor('#FFFFFF')
          .onClick(() => this.onDisconnect())
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 40, bottom: 10 })
      .backgroundColor('#161B22')

      // 终端输出滚动区
      Scroll(this.sshScroller) {
        Text(this.sshOutput)
          .width('100%')
          .fontSize(this.sshFontSize)
          .lineHeight(this.sshFontSize * 1.45)
          .fontFamily('monospace')
          .fontColor('#E6EDF3')
          .copyOption(CopyOptions.LocalDevice)
          .padding({ left: 12, right: 12, top: 10, bottom: 16 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .backgroundColor('#0D1117')
      .scrollBar(BarState.Auto)

      // 底部快捷控制键 + 命令行输入栏
      Column({ space: 6 }) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(SSH_QUICK_KEYS, (k: SshQuickKey) => {
              Button(k.label)
                .fontSize(12)
                .height(30)
                .padding({ left: 10, right: 10 })
                .borderRadius(8)
                .fontColor('#E6EDF3')
                .backgroundColor('#21262D')
                .onClick(() => this.onSendSeq(k.seq))
            }, (k: SshQuickKey) => k.label)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')

        Row({ space: 6 }) {
          TextInput({ placeholder: '输入命令后回车发送...', text: this.sshInput })
            .height(38)
            .fontSize(14)
            .fontFamily('monospace')
            .borderRadius(10)
            .backgroundColor('#0D1117')
            .fontColor('#FFFFFF')
            .placeholderColor('#6E7681')
            .layoutWeight(1)
            .onChange((v: string) => { this.sshInput = v; })
            .onSubmit(() => this.onSendCommandLine())

          Button('回车')
            .fontSize(12)
            .height(38)
            .padding({ left: 12, right: 12 })
            .borderRadius(10)
            .fontColor('#FFFFFF')
            .backgroundColor('#0A59F7')
            .onClick(() => this.onSendCommandLine())

          PasteButton({ text: PasteDescription.PASTE })
            .height(38)
            .fontSize(11)
            .backgroundColor('#238636')
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.onPaste();
              } else {
                this.onToast('未获剪贴板权限');
              }
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8, bottom: 12 + this.imeHeightVp })
      .backgroundColor('#161B22')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0D1117')
  }
}
