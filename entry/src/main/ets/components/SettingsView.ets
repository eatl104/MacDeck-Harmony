@Component
export struct SettingsView {
  @Link useVirtualDisplay: boolean;
  @Link autoRotateVirtualDisplay: boolean;
  @Link codec: 'hevc' | 'avc';
  @Link renderScale: number;
  @Link enableAudio: boolean;
  @Link defaultMuted: boolean;
  @Link readOnly: boolean;
  @Link enablePinchZoom: boolean;
  @Link enableHaptics: boolean;
  @Link reverseScroll: boolean;
  @Link trackpadSpeedPct: number;
  @Link scrollSpeedPct: number;
  @Link showStatsHud: boolean;
  @Link enableUdpLog: boolean;
  @Link voiceAutoSend: boolean;
  @Link voicePostProcess: boolean;
  @Link voicePunctCmd: boolean;
  @Link voiceCustomHotwords: string;
  @Link voiceCorrectionDict: string;
  @Prop voiceHistory: string[] = [];
  @Link voiceCorrectTarget: string;
  @Link voiceCorrectRight: string;
  @Link gestureTwoFingerTap: boolean;
  @Link gestureThreeFinger: boolean;
  @Link autoQuality: boolean;
  @Link clipboardAutoPull: boolean;
  @Link quickSnippetsRaw: string;
  @Link customShortcutsRaw: string;
  @Link connectionLog: string[];

  onSavePreferences: () => void = () => {};
  onScheduleSavePreferences: () => void = () => {};
  onSelectVirtualDisplay: () => void = () => {};
  onClipboardAutoPullChanged: (isOn: boolean) => void = () => {};
  onOpenGestureGuide: () => void = () => {};
  onExportConfig: () => void = () => {};
  onImportConfig: () => void = () => {};
  onResetDefaults: () => void = () => {};
  onToast: (msg: string) => void = () => {};

  build() {
    Column({ space: 14 }) {
      // 卡片 1: 显示与音频
      Column({ space: 12 }) {
        Text('显示与音频')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .width('100%')

        Column({ space: 6 }) {
          Text('默认显示模式').fontSize(12).fontColor('#6B7280').width('100%')
          Row({ space: 8 }) {
            Button('虚拟屏 (自适应+声音)')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.useVirtualDisplay ? '#FFFFFF' : '#374151')
              .backgroundColor(this.useVirtualDisplay ? '#0A59F7' : '#F3F4F6')
              .onClick(() => {
                this.useVirtualDisplay = true;
                this.onSelectVirtualDisplay();
                this.onSavePreferences();
              })
            Button('Mac 物理屏')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(!this.useVirtualDisplay ? '#FFFFFF' : '#374151')
              .backgroundColor(!this.useVirtualDisplay ? '#0A59F7' : '#F3F4F6')
              .onClick(() => {
                this.useVirtualDisplay = false;
                this.onSavePreferences();
              })
          }.width('100%')
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('横竖屏旋转自动适配虚拟屏').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('旋转手机或展开折叠屏时自动重协商 Mac 虚拟屏比例').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.autoRotateVirtualDisplay })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.autoRotateVirtualDisplay = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Column({ space: 6 }) {
          Text('视频编码').fontSize(12).fontColor('#6B7280').width('100%')
          Row({ space: 8 }) {
            Button('HEVC 4:2:0')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.codec === 'hevc' ? '#FFFFFF' : '#374151')
              .backgroundColor(this.codec === 'hevc' ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.codec = 'hevc'; this.onSavePreferences(); })
            Button('H.264 4:2:0')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.codec === 'avc' ? '#FFFFFF' : '#374151')
              .backgroundColor(this.codec === 'avc' ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.codec = 'avc'; this.onSavePreferences(); })
          }.width('100%')
        }.width('100%')

        Column({ space: 6 }) {
          Text('渲染清晰度').fontSize(12).fontColor('#6B7280').width('100%')
          Row({ space: 8 }) {
            Button('0.5x 省流')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.renderScale === 0.5 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.renderScale === 0.5 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.renderScale = 0.5; this.onSavePreferences(); })
            Button('0.75x 清晰')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.renderScale === 0.75 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.renderScale === 0.75 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.renderScale = 0.75; this.onSavePreferences(); })
            Button('1.0x 原生')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.renderScale === 1.0 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.renderScale === 1.0 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.renderScale = 1.0; this.onSavePreferences(); })
          }.width('100%')
        }.width('100%')

        Divider().color('#F3F4F6')

        Row() {
          Column({ space: 2 }) {
            Text('音频传输').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('AAC-ELD 48kHz 立体声低延迟音频').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.enableAudio })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.enableAudio = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('连接时默认静音').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('进入画面后可随时点顶部 🔇 开启声音').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.defaultMuted })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.defaultMuted = isOn;
              this.onSavePreferences();
            })
        }.width('100%')
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })

      // 卡片 2: 输入与滚轮
      Column({ space: 12 }) {
        Text('输入与滚轮')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('只读连接').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('禁止键盘、鼠标与触控输入，防止误操作').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.readOnly })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.readOnly = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('双指捏合缩放画面').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('局部放大 Mac 屏幕细节（1.0x~3.0x）').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.enablePinchZoom })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.enablePinchZoom = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('触觉震动反馈').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('虚拟键盘按键与长按右键时轻震动提示').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.enableHaptics })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.enableHaptics = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('反转滚轮方向').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('切换自然滚动与传统滚动方向').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.reverseScroll })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.reverseScroll = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Divider().color('#F3F4F6')

        Column({ space: 4 }) {
          Row() {
            Text('触控板速度').fontSize(13).fontColor('#111827').fontWeight(FontWeight.Medium).layoutWeight(1)
            Text(`${Math.round(this.trackpadSpeedPct)}%`)
              .fontSize(13).fontColor('#0A59F7').fontWeight(FontWeight.Medium)
          }.width('100%')
          Slider({ value: this.trackpadSpeedPct, min: 50, max: 300, step: 10 })
            .selectedColor('#0A59F7')
            .width('100%')
            .onChange((v: number) => {
              this.trackpadSpeedPct = Math.round(v);
              this.onSavePreferences();
            })
        }.width('100%')

        Column({ space: 6 }) {
          Row() {
            Text('滚轮速度').fontSize(13).fontColor('#111827').fontWeight(FontWeight.Medium).layoutWeight(1)
            Text(`${Math.round(this.scrollSpeedPct)}%`)
              .fontSize(13).fontColor('#0A59F7').fontWeight(FontWeight.Medium)
          }.width('100%')
          Slider({ value: this.scrollSpeedPct, min: 50, max: 2000, step: 50 })
            .selectedColor('#0A59F7')
            .width('100%')
            .onChange((v: number) => {
              this.scrollSpeedPct = Math.round(v);
              this.onSavePreferences();
            })
          Row({ space: 6 }) {
            Button('500%').fontSize(11).height(30).layoutWeight(1).borderRadius(15)
              .fontColor(this.scrollSpeedPct === 500 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.scrollSpeedPct === 500 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.scrollSpeedPct = 500; this.onSavePreferences(); })
            Button('1000%').fontSize(11).height(30).layoutWeight(1).borderRadius(15)
              .fontColor(this.scrollSpeedPct === 1000 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.scrollSpeedPct === 1000 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.scrollSpeedPct = 1000; this.onSavePreferences(); })
            Button('1500%').fontSize(11).height(30).layoutWeight(1).borderRadius(15)
              .fontColor(this.scrollSpeedPct === 1500 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.scrollSpeedPct === 1500 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.scrollSpeedPct = 1500; this.onSavePreferences(); })
            Button('2000%').fontSize(11).height(30).layoutWeight(1).borderRadius(15)
              .fontColor(this.scrollSpeedPct === 2000 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.scrollSpeedPct === 2000 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.scrollSpeedPct = 2000; this.onSavePreferences(); })
          }.width('100%')
        }.width('100%')
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })

      // 卡片 3: 性能与诊断
      Column({ space: 12 }) {
        Text('性能与诊断')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('显示性能监视看板').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('顶部栏及左下角波形 HUD 显示帧率与状态').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.showStatsHud })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.showStatsHud = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('UDP 调试日志').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('发送内部调试日志到 Mac:15909（日常建议关闭）').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.enableUdpLog })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.enableUdpLog = isOn;
              this.onSavePreferences();
            })
        }.width('100%')
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })

      // 语音识别优化卡片
      Column({ space: 12 }) {
        Text('语音识别优化')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('说完直接发送').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('关闭时先填入输入框核对/编辑，再点发送（推荐）').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.voiceAutoSend })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.voiceAutoSend = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('口头禅过滤与纠错后处理').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('自动清理句首“嗯/啊/那个”及重复标点').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.voicePostProcess })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.voicePostProcess = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('语音标点指令').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('说出“逗号/句号/问号/换行/空格”自动转符号').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.voicePunctCmd })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.voicePunctCmd = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Column({ space: 4 }) {
          Text('自定义语音热词（中英文/数字，逗号或空格分隔，2~20字）')
            .fontSize(12).fontColor('#374151').width('100%')
          TextInput({ placeholder: '例如: MacDeck, 客厅电脑, Kubernetes, 项目名', text: this.voiceCustomHotwords })
            .height(38).fontSize(13).fontColor('#111827').placeholderColor('#9CA3AF')
            .backgroundColor('#F3F4F6').borderRadius(10)
            .onChange((v: string) => {
              this.voiceCustomHotwords = v;
              this.onScheduleSavePreferences();
            })
        }.width('100%')

        Column({ space: 4 }) {
          Text('自定义纠错词典（格式: 错词=正词，逗号分隔）')
            .fontSize(12).fontColor('#374151').width('100%')
          TextInput({ placeholder: '例如: 麦迪克=MacDeck, 阿迪屁=RDP', text: this.voiceCorrectionDict })
            .height(38).fontSize(13).fontColor('#111827').placeholderColor('#9CA3AF')
            .backgroundColor('#F3F4F6').borderRadius(10)
            .onChange((v: string) => {
              this.voiceCorrectionDict = v;
              this.onScheduleSavePreferences();
            })
        }.width('100%')

        if (this.voiceHistory.length > 0) {
          Column({ space: 4 }) {
            Text('最近语音结果（点选作为错词，一键加入纠错词典）')
              .fontSize(12).fontColor('#374151').width('100%')
            ForEach(this.voiceHistory.slice(0, 5), (vh: string, idx: number) => {
              Text(vh)
                .fontSize(12)
                .fontColor(this.voiceCorrectTarget === vh ? '#0A59F7' : '#374151')
                .width('100%')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .padding({ top: 4, bottom: 4 })
                .borderRadius(6)
                .backgroundColor(this.voiceCorrectTarget === vh ? '#EFF6FF' : '#F9FAFB')
                .onClick(() => { this.voiceCorrectTarget = vh; })
            }, (vh: string, idx: number) => `vh_${idx}_${vh}`)
            Row({ space: 6 }) {
              TextInput({ placeholder: '错词', text: this.voiceCorrectTarget })
                .height(34).fontSize(12).fontColor('#111827').placeholderColor('#9CA3AF')
                .backgroundColor('#F3F4F6').borderRadius(8).layoutWeight(1)
                .onChange((v: string) => { this.voiceCorrectTarget = v; })
              TextInput({ placeholder: '正确写法', text: this.voiceCorrectRight })
                .height(34).fontSize(12).fontColor('#111827').placeholderColor('#9CA3AF')
                .backgroundColor('#F3F4F6').borderRadius(8).layoutWeight(1)
                .onChange((v: string) => { this.voiceCorrectRight = v; })
              Button('加入')
                .fontSize(11).height(34).padding({ left: 10, right: 10 }).borderRadius(8)
                .backgroundColor('#0A59F7').fontColor('#FFFFFF')
                .onClick(() => {
                  const w = this.voiceCorrectTarget.trim();
                  const r = this.voiceCorrectRight.trim();
                  if (!w || !r) { this.onToast('请填写错词和正确写法'); return; }
                  const entry = `${w}=${r}`;
                  const cur = this.voiceCorrectionDict.trim();
                  this.voiceCorrectionDict = cur ? `${cur}, ${entry}` : entry;
                  this.voiceCorrectTarget = '';
                  this.voiceCorrectRight = '';
                  this.onSavePreferences();
                  this.onToast('已加入纠错词典');
                })
            }.width('100%')
          }.width('100%')
        }
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })

      // 手势与快捷增强卡片
      Column({ space: 12 }) {
        Text('手势与快捷增强')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('双指轻点右键 / 双击顶栏').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('关闭后双指轻点不再触发右键或切换顶栏').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.gestureTwoFingerTap })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.gestureTwoFingerTap = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('三指手势（中键/调度中心/切换桌面）').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('关闭后三指轻点与三指滑动均不触发').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.gestureThreeFinger })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.gestureThreeFinger = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('帧率过低自动降低清晰度').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('仅 Mac 会话：丢包且持续低于 8fps 时自动降一档渲染比例并重连').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.autoQuality })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.autoQuality = isOn;
              this.onSavePreferences();
            })
        }.width('100%')

        Row() {
          Column({ space: 2 }) {
            Text('自动同步电脑剪贴板到手机').fontSize(14).fontColor('#111827').fontWeight(FontWeight.Medium)
            Text('默认开启，会话中每 2 秒增量检测远端剪贴板变化并静默同步到手机').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.clipboardAutoPull })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.clipboardAutoPull = isOn;
              this.onClipboardAutoPullChanged(isOn);
            })
        }.width('100%')

        Column({ space: 4 }) {
          Text('快捷片段（每行一条：名称|内容，显示在底部胶囊快捷条）')
            .fontSize(12).fontColor('#374151').width('100%')
          TextArea({ placeholder: '常用命令|ls -la\n邮箱|name@example.com', text: this.quickSnippetsRaw })
            .height(64).fontSize(12).fontColor('#111827').placeholderColor('#9CA3AF')
            .backgroundColor('#F3F4F6').borderRadius(10)
            .onChange((v: string) => {
              this.quickSnippetsRaw = v;
              this.onScheduleSavePreferences();
            })
        }.width('100%')

        Column({ space: 4 }) {
          Text('自定义快捷键（每行一条：标签|keysym|mod，支持 0x 十六进制）')
            .fontSize(12).fontColor('#374151').width('100%')
          TextArea({ placeholder: 'F5|0xFFC2|0\n⌘K|0x006B|1', text: this.customShortcutsRaw })
            .height(64).fontSize(12).fontColor('#111827').placeholderColor('#9CA3AF')
            .backgroundColor('#F3F4F6').borderRadius(10)
            .onChange((v: string) => {
              this.customShortcutsRaw = v;
              this.onScheduleSavePreferences();
            })
        }.width('100%')
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })

      // 手势说明入口
      Row() {
        Column({ space: 2 }) {
          Text('手势说明')
            .fontSize(14)
            .fontColor('#111827')
            .fontWeight(FontWeight.Medium)
          Text('查看触控板与直接点按的全部手势（含三指手势）')
            .fontSize(11)
            .fontColor('#6B7280')
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text('›')
          .fontSize(20)
          .fontColor('#9CA3AF')
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })
      .onClick(() => this.onOpenGestureGuide())

      // 配置备份与重置 / 连接日志
      Column({ space: 12 }) {
        Text('配置备份与诊断')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .width('100%')

        Row({ space: 8 }) {
          Button('导出配置JSON')
            .fontSize(12).height(34).layoutWeight(1).borderRadius(17)
            .backgroundColor('#374151').fontColor('#FFFFFF')
            .onClick(() => this.onExportConfig())

          PasteButton({ text: PasteDescription.PASTE })
            .height(34).fontSize(12)
            .backgroundColor('#2563EB')
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.onImportConfig();
              } else {
                this.onToast('未获剪贴板权限，无法导入配置');
              }
            })

          Button('恢复默认')
            .fontSize(12).height(34).layoutWeight(1).borderRadius(17)
            .backgroundColor('#B91C1C').fontColor('#FFFFFF')
            .onClick(() => this.onResetDefaults())
        }.width('100%')

        Row() {
          Text('最近连接日志')
            .fontSize(12).fontWeight(FontWeight.Medium).fontColor('#374151').layoutWeight(1)
          if (this.connectionLog.length > 0) {
            Text('清空')
              .fontSize(11).fontColor('#DC2626')
              .onClick(() => {
                this.connectionLog = [];
                this.onSavePreferences();
              })
          }
        }.width('100%')

        if (this.connectionLog.length === 0) {
          Text('暂无连接日志').fontSize(11).fontColor('#9CA3AF').width('100%')
        } else {
          Column({ space: 2 }) {
            ForEach(this.connectionLog.slice(0, 8), (line: string, idx: number) => {
              Text(line)
                .fontSize(11).fontColor('#4B5563').width('100%')
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }, (line: string, idx: number) => `cl_${idx}_${line}`)
          }.width('100%')
        }
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })
    }
    .width('100%')
  }
}
