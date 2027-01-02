@Component
export struct HostEditorModal {
  @Prop editingHostIndex: number = -1;
  @Link formProtocol: 'screen' | 'rdp' | 'ssh';
  @Link formAlias: string;
  @Link formHost: string;
  @Link formPort: string;
  @Link formDomain: string;
  @Link formMacAddress: string;
  @Link formUsername: string;
  @Link formPassword: string;
  @Link formUseVirtual: boolean;
  @Link rememberPassword: boolean;

  onClose: () => void = () => {};
  onSavePreferences: () => void = () => {};
  onSave: (connectNow: boolean) => void = () => {};
  onResetFingerprint: () => void = () => {};
  onDelete: () => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => { this.onClose(); })

      Scroll() {
        Column({ space: 14 }) {
          Row() {
            Text(this.editingHostIndex >= 0
              ? (this.formProtocol === 'rdp' ? '编辑 Windows RDP'
                : (this.formProtocol === 'ssh' ? '编辑 SSH 主机' : '编辑 Mac 主机'))
              : (this.formProtocol === 'rdp' ? '添加 Windows RDP'
                : (this.formProtocol === 'ssh' ? '添加 SSH 主机' : '添加远程主机')))
              .fontSize(18)
              .fontWeight(FontWeight.Bold)
              .fontColor('#111827')
              .layoutWeight(1)

            Stack() {
              Text('✕')
                .fontSize(16)
                .fontColor('#6B7280')
            }
            .width(34)
            .height(34)
            .borderRadius(17)
            .backgroundColor('#F3F4F6')
            .onClick(() => { this.onClose(); })
          }.width('100%')

          // 新增模式下可自由切换协议类型
          if (this.editingHostIndex < 0) {
            Row({ space: 6 }) {
              Button('Mac 屏幕')
                .fontSize(12).height(36).layoutWeight(1).borderRadius(18)
                .fontColor(this.formProtocol === 'screen' ? '#FFFFFF' : '#374151')
                .backgroundColor(this.formProtocol === 'screen' ? '#0A59F7' : '#F3F4F6')
                .onClick(() => { this.formProtocol = 'screen'; })
              Button('Windows RDP')
                .fontSize(12).height(36).layoutWeight(1).borderRadius(18)
                .fontColor(this.formProtocol === 'rdp' ? '#FFFFFF' : '#374151')
                .backgroundColor(this.formProtocol === 'rdp' ? '#0A59F7' : '#F3F4F6')
                .onClick(() => {
                  this.formProtocol = 'rdp';
                  if (!this.formPort || this.formPort === '22') this.formPort = '3389';
                })
              Button('SSH 终端')
                .fontSize(12).height(36).layoutWeight(1).borderRadius(18)
                .fontColor(this.formProtocol === 'ssh' ? '#FFFFFF' : '#374151')
                .backgroundColor(this.formProtocol === 'ssh' ? '#0A59F7' : '#F3F4F6')
                .onClick(() => {
                  this.formProtocol = 'ssh';
                  if (!this.formPort || this.formPort === '3389') this.formPort = '22';
                })
            }.width('100%')
          }

          Column({ space: 10 }) {
            TextInput({
              placeholder: this.formProtocol === 'rdp'
                ? '主机名称（选填，例如 办公室 Windows）'
                : '主机名称（选填，例如 MacBook Pro）',
              text: this.formAlias
            })
              .height(44)
              .borderRadius(12)
              .backgroundColor('#F3F4F6')
              .fontColor('#111827')
              .placeholderColor('#9CA3AF')
              .onChange((v: string) => { this.formAlias = v; })

            Row({ space: 8 }) {
              TextInput({
                placeholder: this.formProtocol === 'screen'
                  ? 'Mac 局域网 IP（例如 192.168.1.100）'
                  : '主机 IP 或域名',
                text: this.formHost
              })
                .height(44)
                .borderRadius(12)
                .backgroundColor('#F3F4F6')
                .fontColor('#111827')
                .placeholderColor('#9CA3AF')
                .layoutWeight(1)
                .onChange((v: string) => { this.formHost = v; })

              if (this.formProtocol === 'ssh' || this.formProtocol === 'rdp') {
                TextInput({ placeholder: '端口', text: this.formPort })
                  .type(InputType.Number)
                  .width(78)
                  .height(44)
                  .borderRadius(12)
                  .backgroundColor('#F3F4F6')
                  .fontColor('#111827')
                  .placeholderColor('#9CA3AF')
                  .onChange((v: string) => { this.formPort = v; })
              }
            }.width('100%')

            TextInput({
              placeholder: this.formProtocol === 'rdp'
                ? 'Windows 用户名 (例如 Administrator)'
                : (this.formProtocol === 'ssh' ? 'SSH 用户名 (例如 root / mac)' : 'Mac 账号短名称 (whoami)'),
              text: this.formUsername
            })
              .height(44)
              .borderRadius(12)
              .backgroundColor('#F3F4F6')
              .fontColor('#111827')
              .placeholderColor('#9CA3AF')
              .onChange((v: string) => { this.formUsername = v; })

            if (this.formProtocol === 'rdp') {
              TextInput({ placeholder: '域 Domain（选填，个人电脑留空）', text: this.formDomain })
                .height(44)
                .borderRadius(12)
                .backgroundColor('#F3F4F6')
                .fontColor('#111827')
                .placeholderColor('#9CA3AF')
                .onChange((v: string) => { this.formDomain = v; })
            }

            if (this.formProtocol === 'screen' || this.formProtocol === 'rdp') {
              TextInput({ placeholder: 'MAC 地址（选填，用于 Wake-on-LAN 远程唤醒，如 AA:BB:CC:DD:EE:FF）', text: this.formMacAddress })
                .height(44)
                .borderRadius(12)
                .backgroundColor('#F3F4F6')
                .fontColor('#111827')
                .placeholderColor('#9CA3AF')
                .onChange((v: string) => { this.formMacAddress = v; })
            }

            TextInput({ placeholder: '登录密码（加密保存）', text: this.formPassword })
              .type(InputType.Password)
              .height(44)
              .borderRadius(12)
              .backgroundColor('#F3F4F6')
              .fontColor('#111827')
              .placeholderColor('#9CA3AF')
              .onChange((v: string) => { this.formPassword = v; })
          }.width('100%')

          Row() {
            Text('加密记住密码')
              .fontSize(13)
              .fontColor('#374151')
              .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.rememberPassword })
              .selectedColor('#0A59F7')
              .onChange((isOn: boolean) => {
                this.rememberPassword = isOn;
                this.onSavePreferences();
              })
          }.width('100%')

          if (this.formProtocol === 'screen') {
            Row({ space: 8 }) {
              Button('虚拟屏 (自适应+声音)')
                .fontSize(12).height(34).layoutWeight(1).borderRadius(17)
                .fontColor(this.formUseVirtual ? '#FFFFFF' : '#374151')
                .backgroundColor(this.formUseVirtual ? '#0A59F7' : '#F3F4F6')
                .onClick(() => { this.formUseVirtual = true; })
              Button('Mac 物理屏')
                .fontSize(12).height(34).layoutWeight(1).borderRadius(17)
                .fontColor(!this.formUseVirtual ? '#FFFFFF' : '#374151')
                .backgroundColor(!this.formUseVirtual ? '#0A59F7' : '#F3F4F6')
                .onClick(() => { this.formUseVirtual = false; })
            }.width('100%')
          }

          Button('保存并连接')
            .width('100%')
            .height(44)
            .borderRadius(22)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor('#0A59F7')
            .onClick(() => this.onSave(true))

          Row({ space: 10 }) {
            Button('仅保存')
              .fontSize(13)
              .height(38)
              .layoutWeight(1)
              .borderRadius(19)
              .fontColor('#374151')
              .backgroundColor('#F3F4F6')
              .onClick(() => this.onSave(false))

            if (this.editingHostIndex >= 0 && (this.formProtocol === 'rdp' || this.formProtocol === 'ssh')) {
              Button('重置指纹')
                .fontSize(13)
                .height(38)
                .layoutWeight(1)
                .borderRadius(19)
                .fontColor('#D97706')
                .backgroundColor('#FEF3C7')
                .onClick(() => this.onResetFingerprint())
            }

            if (this.editingHostIndex >= 0) {
              Button('删除主机')
                .fontSize(13)
                .height(38)
                .layoutWeight(1)
                .borderRadius(19)
                .fontColor('#DC2626')
                .backgroundColor('#FEE2E2')
                .onClick(() => this.onDelete())
            }
          }.width('100%')
        }
        .width('100%')
        .padding(20)
        .borderRadius(24)
        .backgroundColor('#FFFFFF')
        .shadow({ radius: 24, color: '#33000000', offsetX: 0, offsetY: 8 })
      }
      .width('90%')
      .constraintSize({ maxWidth: 420, maxHeight: '88%' })
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
  }
}
