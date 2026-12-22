import { HostProfile, RdpHostProfile, SshHostProfile } from '../model/RemoteTypes';

@Component
export struct SessionSwitcherSheet {
  @Prop connected: boolean = false;
  @Prop sshActive: boolean = false;
  @Prop activeSessionKind: 'mac' | 'rdp' = 'mac';
  @Prop bgMacAlive: boolean = false;
  @Prop bgRdpAlive: boolean = false;
  @Prop bgSshAlive: boolean = false;
  @Prop activeMacHostKey: string = '';
  @Prop activeRdpHostKey: string = '';
  @Prop activeSshHostKey: string = '';
  @Prop recentHosts: HostProfile[] = [];
  @Prop rdpHosts: RdpHostProfile[] = [];
  @Prop sshHosts: SshHostProfile[] = [];

  onClose: () => void = () => {};
  onDisconnectAll: () => void = () => {};
  onSelectMac: (item: HostProfile) => void = () => {};
  onSelectRdp: (item: RdpHostProfile) => void = () => {};
  onSelectSsh: (item: SshHostProfile) => void = () => {};
  onDisconnectBg: (kind: 'mac' | 'rdp' | 'ssh') => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => this.onClose())

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text('切换远程会话')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F9FAFB')
            .layoutWeight(1)

          if (this.bgMacAlive || this.bgRdpAlive || this.bgSshAlive) {
            Button('全部断开')
              .fontSize(11)
              .height(26)
              .padding({ left: 10, right: 10 })
              .borderRadius(13)
              .backgroundColor('#33EF4444')
              .fontColor('#FCA5A5')
              .onClick(() => this.onDisconnectAll())
          }

          Stack() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(14)
              .fontColor(['#9CA3AF'])
          }
          .width(28)
          .height(28)
          .borderRadius(14)
          .backgroundColor('#1FFFFFFF')
          .onClick(() => this.onClose())
        }
        .width('100%')

        Text('Mac 屏幕共享、Windows RDP 与 SSH 可同时在线，点击绿色「在线」主机可 0 秒瞬切')
          .fontSize(11)
          .fontColor('#9CA3AF')
          .width('100%')

        Scroll() {
          Column({ space: 10 }) {
            if (this.recentHosts.length > 0) {
              Text('Mac 屏幕共享')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#93C5FD')
                .width('100%')

              ForEach(this.recentHosts, (item: HostProfile) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(item.alias ? item.alias : item.host)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#F9FAFB')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${item.username}@${item.host}`)
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.connected && !this.sshActive && this.activeSessionKind === 'mac'
                    && `${item.username.trim()}@${item.host.trim()}` === this.activeMacHostKey) {
                    Text('当前')
                      .fontSize(11)
                      .fontColor('#FFFFFF')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#2563EB')
                  } else if (this.bgMacAlive
                    && `${item.username.trim()}@${item.host.trim()}` === this.activeMacHostKey) {
                    Text('在线 · 秒切')
                      .fontSize(11)
                      .fontColor('#D1FAE5')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#059669')
                    Stack() {
                      SymbolGlyph($r('sys.symbol.xmark'))
                        .fontSize(11)
                        .fontColor(['#FCA5A5'])
                    }
                    .width(24)
                    .height(24)
                    .borderRadius(12)
                    .backgroundColor('#26EF4444')
                    .onClick(() => this.onDisconnectBg('mac'))
                  } else {
                    Text('切换')
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                  }
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor('#16FFFFFF')
                .onClick(() => this.onSelectMac(item))
              }, (item: HostProfile) => `sw_mac_${item.username}@${item.host}`)
            }

            if (this.rdpHosts.length > 0) {
              Text('Windows RDP')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#6EE7B7')
                .width('100%')

              ForEach(this.rdpHosts, (item: RdpHostProfile) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(item.alias ? item.alias : item.host)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#F9FAFB')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${item.username}@${item.host}:${item.port}`)
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.connected && !this.sshActive && this.activeSessionKind === 'rdp'
                    && `${item.username.trim()}@${item.host.trim()}:${item.port}` === this.activeRdpHostKey) {
                    Text('当前')
                      .fontSize(11)
                      .fontColor('#FFFFFF')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#2563EB')
                  } else if (this.bgRdpAlive
                    && `${item.username.trim()}@${item.host.trim()}:${item.port}` === this.activeRdpHostKey) {
                    Text('在线 · 秒切')
                      .fontSize(11)
                      .fontColor('#D1FAE5')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#059669')
                    Stack() {
                      SymbolGlyph($r('sys.symbol.xmark'))
                        .fontSize(11)
                        .fontColor(['#FCA5A5'])
                    }
                    .width(24)
                    .height(24)
                    .borderRadius(12)
                    .backgroundColor('#26EF4444')
                    .onClick(() => this.onDisconnectBg('rdp'))
                  } else {
                    Text('切换')
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                  }
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor('#16FFFFFF')
                .onClick(() => this.onSelectRdp(item))
              }, (item: RdpHostProfile) => `sw_rdp_${item.username}@${item.host}:${item.port}`)
            }

            if (this.sshHosts.length > 0) {
              Text('SSH 终端')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FCD34D')
                .width('100%')

              ForEach(this.sshHosts, (item: SshHostProfile) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(item.alias ? item.alias : item.host)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#F9FAFB')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${item.username}@${item.host}:${item.port}`)
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.sshActive
                    && `${item.username.trim()}@${item.host.trim()}:${item.port}` === this.activeSshHostKey) {
                    Text('当前')
                      .fontSize(11)
                      .fontColor('#FFFFFF')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#2563EB')
                  } else if (this.bgSshAlive
                    && `${item.username.trim()}@${item.host.trim()}:${item.port}` === this.activeSshHostKey) {
                    Text('在线 · 秒切')
                      .fontSize(11)
                      .fontColor('#D1FAE5')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#059669')
                    Stack() {
                      SymbolGlyph($r('sys.symbol.xmark'))
                        .fontSize(11)
                        .fontColor(['#FCA5A5'])
                    }
                    .width(24)
                    .height(24)
                    .borderRadius(12)
                    .backgroundColor('#26EF4444')
                    .onClick(() => this.onDisconnectBg('ssh'))
                  } else {
                    Text('切换')
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                  }
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor('#16FFFFFF')
                .onClick(() => this.onSelectSsh(item))
              }, (item: SshHostProfile) => `sw_ssh_${item.username}@${item.host}:${item.port}`)
            }
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: '62%' })
        .scrollBar(BarState.Auto)
      }
      .width('90%')
      .constraintSize({ maxWidth: 400 })
      .margin({ top: 54 })
      .padding(14)
      .borderRadius(18)
      .backgroundColor('#F0111827')
      .border({ width: 0.8, color: '#26FFFFFF' })
      .shadow({ radius: 22, color: '#66000000', offsetX: 0, offsetY: 8 })
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
    }
    .width('100%')
    .height('100%')
  }
}
