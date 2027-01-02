import {
  FN_KEYS_1,
  FN_KEYS_2,
  MacKeyDef,
  QUICK_KEYS,
  QuickKey,
  QuickSnippet,
  ROW_ASDF,
  ROW_NUMS,
  ROW_QWERTY,
  ROW_ZXCV,
  SYSTEM_COMBOS
} from '../model/RemoteTypes';

@Component
export struct VirtualKeyboardOverlay {
  @Link kbDockMode: number;
  @Link showKeyboardBar: boolean;
  @Link kbDockY: number;
  @Link kbTab: number;
  @Link kbHeight: number;
  @Link showQuickTypeBar: boolean;
  @Link textDraft: string;
  @Prop screenH: number = 600;
  @Prop imeHeightVp: number = 0;
  @Prop showVoiceBar: boolean = false;
  @Prop voiceListening: boolean = false;
  @Prop voiceLiveText: string = '';
  @Prop voiceAutoSend: boolean = false;
  @Prop activeSessionKind: 'mac' | 'rdp' = 'mac';
  @Prop readOnly: boolean = false;
  @Prop connected: boolean = false;
  @Prop stickyMods: number = 0;
  @Prop capsuleShortcuts: QuickKey[] = [];
  @Prop snippets: QuickSnippet[] = [];

  onTriggerHaptic: () => void = () => {};
  onRepeatableKeyTouch: (e: TouchEvent, keysym: number) => void = () => {};
  onRepeatableScrollTouch: (e: TouchEvent, dir: number) => void = () => {};
  onTapQuickKey: (k: QuickKey) => void = () => {};
  onTapMacKey: (k: MacKeyDef) => void = () => {};
  onToggleStickyMod: (bit: number, keysym: number) => void = () => {};
  onSendDraftText: () => void = () => {};
  onPushDraftClipboard: () => void = () => {};
  onPushPhoneClipboard: () => void = () => {};
  onPullMacClipboard: () => void = () => {};
  onToggleVoiceInput: () => void = () => {};
  onStopVoiceInput: () => void = () => {};
  onCancelVoiceInput: () => void = () => {};
  onClickAtCursor: (button: number) => void = () => {};
  onSendRemotePaste: () => void = () => {};
  onSendSnippet: (sn: QuickSnippet) => void = () => {};
  onToast: (msg: string) => void = () => {};

  build() {
    if (this.kbDockMode === 0) {
      // 状态 0: 右边缘小巧高对比贴边把手（白底/黑底画面均一眼可见，触摸不穿透）
      Row() {
        Blank()
        Stack() {
          SymbolGlyph($r('sys.symbol.keyboard'))
            .fontSize(16)
            .fontColor(['#FFFFFF'])
        }
        .width(32)
        .height(38)
        .borderRadius({ topLeft: 19, bottomLeft: 19, topRight: 0, bottomRight: 0 })
        .backgroundColor('#CC1D4ED8')
        .border({ width: { left: 1.2, top: 1.2, bottom: 1.2, right: 0 }, color: '#AA93C5FD' })
        .shadow({ radius: 10, color: '#55000000', offsetX: -2, offsetY: 2 })
        .onTouch((e: TouchEvent) => { e.stopPropagation(); })
        .onClick(() => {
          this.onTriggerHaptic();
          this.kbDockMode = 1;
          this.showKeyboardBar = true;
        })
        .gesture(
          PanGesture({ direction: PanDirection.Vertical })
            .onActionUpdate((event: GestureEvent) => {
              if (this.screenH > 200) {
                const nextY = this.kbDockY + event.offsetY / this.screenH;
                this.kbDockY = Math.max(0.18, Math.min(0.86, nextY));
              }
            })
        )
      }
      .width('100%')
      .position({ x: 0, y: `${Math.round(this.kbDockY * 100)}%` })
      .hitTestBehavior(HitTestMode.Transparent)
    } else if (this.kbDockMode === 1) {
      // 状态 1: 底部精简实用悬浮胶囊（原生矢量图标 + 快捷打字 + 一键原生离线实时语音直输）
      Column({ space: 8 }) {
        if (this.showQuickTypeBar) {
          Column({ space: 6 }) {
            // 发送上方快捷操作行：删除（长按连发）+ 回车
            Row({ space: 6 }) {
              Blank()
              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.delete_left_fill'))
                  .fontSize(14)
                  .fontColor(['#1F2937'])
                Text('删除')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#1F2937')
              }
              .height(30)
              .padding({ left: 10, right: 10 })
              .borderRadius(15)
              .backgroundColor('#F3F4F6')
              .onTouch((e: TouchEvent) => {
                e.stopPropagation();
                this.onRepeatableKeyTouch(e, 0xFF08);
              })

              Row({ space: 4 }) {
                SymbolGlyph($r('sys.symbol.arrow_down_left'))
                  .fontSize(14)
                  .fontColor(['#1F2937'])
                Text('回车')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#1F2937')
              }
              .height(30)
              .padding({ left: 10, right: 10 })
              .borderRadius(15)
              .backgroundColor('#F3F4F6')
              .onClick(() => this.onTapQuickKey({ label: '↵', keysym: 0xFF0D, mod: 0 }))
            }
            .width('100%')

            Row({ space: 6 }) {
              TextInput({ placeholder: '输入中英文后点发送...', text: this.textDraft })
                .id('quick_type_input')
                .defaultFocus(true)
                .enableKeyboardOnFocus(true)
                .enterKeyType(EnterKeyType.Send)
                .height(38)
                .fontSize(14)
                .borderRadius(19)
                .backgroundColor('#F3F4F6')
                .fontColor('#111827')
                .placeholderColor('#9CA3AF')
                .layoutWeight(1)
                .onChange((v: string) => { this.textDraft = v; })
                .onSubmit(() => this.onSendDraftText())
                .onAppear(() => {
                  try {
                    this.getUIContext().getFocusController().requestFocus('quick_type_input');
                  } catch (_e) {}
                })

              Button('发送')
                .fontSize(12)
                .height(36)
                .padding({ left: 14, right: 14 })
                .borderRadius(18)
                .fontColor('#FFFFFF')
                .backgroundColor('#0A59F7')
                .onClick(() => this.onSendDraftText())
            }
            .width('100%')
          }
          .width('92%')
          .constraintSize({ maxWidth: 460 })
          .padding({ left: 8, right: 8, top: 6, bottom: 6 })
          .borderRadius(20)
          .backgroundColor('#F2FFFFFF')
          .border({ width: 0.8, color: '#20000000' })
          .shadow({ radius: 14, color: '#24000000', offsetX: 0, offsetY: 4 })
          .onTouch((e: TouchEvent) => { e.stopPropagation(); })
        }

        if (this.showVoiceBar) {
          Row({ space: 8 }) {
            Column()
              .width(10)
              .height(10)
              .borderRadius(5)
              .backgroundColor(this.voiceListening ? '#EF4444' : '#10B981')

            Text(this.voiceLiveText.length > 0
              ? this.voiceLiveText
              : (this.voiceListening ? '正在聆听，请直接说话...' : '识别完成'))
              .fontSize(13)
              .fontColor('#111827')
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .layoutWeight(1)

            if (this.voiceListening) {
              Button(this.voiceAutoSend ? '说完发送' : '完成识别')
                .fontSize(11)
                .height(28)
                .padding({ left: 10, right: 10 })
                .borderRadius(14)
                .fontColor('#FFFFFF')
                .backgroundColor('#EF4444')
                .onClick(() => this.onStopVoiceInput())

              Stack() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(13)
                  .fontColor(['#6B7280'])
              }
              .width(28)
              .height(28)
              .borderRadius(14)
              .backgroundColor('#14000000')
              .onClick(() => this.onCancelVoiceInput())
            }
          }
          .width('88%')
          .constraintSize({ maxWidth: 420 })
          .padding({ left: 14, right: 10, top: 8, bottom: 8 })
          .borderRadius(22)
          .backgroundColor('#F2FFFFFF')
          .border({ width: 0.8, color: '#20000000' })
          .shadow({ radius: 14, color: '#24000000', offsetX: 0, offsetY: 4 })
          .onTouch((e: TouchEvent) => { e.stopPropagation(); })
        }

        Scroll() {
          Row({ space: 7 }) {
            // 全键盘
            Stack() {
              SymbolGlyph($r('sys.symbol.keyboard'))
                .fontSize(19)
                .fontColor(['#F8FAFC'])
            }
            .width(40).height(40).borderRadius(20)
            .backgroundColor('#263348')
            .onClick(() => {
              this.onTriggerHaptic();
              this.onCancelVoiceInput();
              this.showQuickTypeBar = false;
              this.kbTab = 1;
              this.kbDockMode = 2;
            })

            // 快捷打字输入条（一键弹系统输入法打字发送）
            Stack() {
              SymbolGlyph($r('sys.symbol.pencil_line'))
                .fontSize(19)
                .fontColor(['#FFFFFF'])
            }
            .width(40).height(40).borderRadius(20)
            .backgroundColor(this.showQuickTypeBar ? '#0284C7' : '#263348')
            .onClick(() => {
              this.onTriggerHaptic();
              this.onCancelVoiceInput();
              this.showQuickTypeBar = !this.showQuickTypeBar;
              if (this.showQuickTypeBar) {
                setTimeout(() => {
                  try {
                    this.getUIContext().getFocusController().requestFocus('quick_type_input');
                  } catch (_e) {}
                }, 60);
              }
            })

            // 一键直接语音输入
            Stack() {
              SymbolGlyph($r('sys.symbol.mic_fill'))
                .fontSize(19)
                .fontColor(['#FFFFFF'])
            }
            .width(40).height(40).borderRadius(20)
            .backgroundColor(this.voiceListening ? '#EF4444' : '#2563EB')
            .onClick(() => this.onToggleVoiceInput())

            // 向上滚动（支持长按高速连续滚轮）
            Stack() {
              SymbolGlyph($r('sys.symbol.chevron_up'))
                .fontSize(19)
                .fontColor(['#F8FAFC'])
            }
            .width(40).height(40).borderRadius(20)
            .backgroundColor('#263348')
            .onTouch((e: TouchEvent) => this.onRepeatableScrollTouch(e, 1))

            // 向下滚动（支持长按高速连续滚轮）
            Stack() {
              SymbolGlyph($r('sys.symbol.chevron_down'))
                .fontSize(19)
                .fontColor(['#F8FAFC'])
            }
            .width(40).height(40).borderRadius(20)
            .backgroundColor('#263348')
            .onTouch((e: TouchEvent) => this.onRepeatableScrollTouch(e, -1))

            // 删除键（支持长按连发）
            Stack() {
              SymbolGlyph($r('sys.symbol.delete_left_fill'))
                .fontSize(19)
                .fontColor(['#F8FAFC'])
            }
            .width(40).height(40).borderRadius(20)
            .backgroundColor('#263348')
            .onTouch((e: TouchEvent) => {
              e.stopPropagation();
              this.onRepeatableKeyTouch(e, 0xFF08);
            })

            // 回车键
            Stack() {
              SymbolGlyph($r('sys.symbol.arrow_down_left'))
                .fontSize(19)
                .fontColor(['#F8FAFC'])
            }
            .width(40).height(40).borderRadius(20)
            .backgroundColor('#263348')
            .onClick(() => this.onTapQuickKey({ label: '↵', keysym: 0xFF0D, mod: 0 }))

            // 鼠标右键
            Row({ space: 3 }) {
              SymbolGlyph($r('sys.symbol.mouse'))
                .fontSize(16)
                .fontColor(['#F8FAFC'])
              Text('右')
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor('#F8FAFC')
            }
            .height(40).padding({ left: 11, right: 11 }).borderRadius(20)
            .backgroundColor('#263348')
            .onClick(() => {
              if (!this.readOnly) {
                this.onTriggerHaptic();
                this.onClickAtCursor(2);
              }
            })

            // 远端剪贴板粘贴快捷键（Mac ⌘V / Windows Ctrl+V）
            Row({ space: 3 }) {
              Text(this.activeSessionKind === 'rdp' ? 'Ctrl+V' : '⌘V')
                .fontSize(13)
                .fontWeight(FontWeight.Bold)
                .fontColor('#FFFFFF')
            }
            .height(40).padding({ left: 12, right: 12 }).borderRadius(20)
            .backgroundColor('#059669')
            .onClick(() => {
              if (!this.readOnly) {
                this.onTriggerHaptic();
                this.onSendRemotePaste();
              }
            })

            // 粘贴手机剪贴板
            PasteButton({ text: PasteDescription.PASTE })
              .height(38)
              .fontSize(12)
              .backgroundColor('#2563EB')
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  this.onPushPhoneClipboard();
                } else {
                  this.onToast('未获剪贴板权限');
                }
              })

            // 按会话平台自适应的常用快捷组合键
            ForEach(this.capsuleShortcuts, (sc: QuickKey) => {
              Text(sc.label)
                .fontSize(12)
                .fontWeight(FontWeight.Bold)
                .fontColor('#E2E8F0')
                .height(38)
                .padding({ left: 10, right: 10 })
                .borderRadius(19)
                .backgroundColor('#1E293B')
                .border({ width: 0.8, color: '#475569' })
                .onClick(() => this.onTapQuickKey(sc))
            }, (sc: QuickKey) => `sc_${this.activeSessionKind}_${sc.label}`)

            // 自定义快捷片段（设置页每行 名称|内容）
            ForEach(this.snippets, (sn: QuickSnippet) => {
              Text(sn.label)
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FDE68A')
                .height(38)
                .padding({ left: 10, right: 10 })
                .borderRadius(19)
                .backgroundColor('#3A2E12')
                .border({ width: 0.8, color: '#7C5E1E' })
                .maxLines(1)
                .onClick(() => {
                  if (!this.connected || this.readOnly) return;
                  this.onTriggerHaptic();
                  this.onSendSnippet(sn);
                })
            }, (sn: QuickSnippet) => `sn_${sn.label}_${sn.text}`)

            // 收回右侧贴边小把手
            Stack() {
              SymbolGlyph($r('sys.symbol.xmark'))
                .fontSize(15)
                .fontColor(['#CBD5E1'])
            }
            .width(36).height(40).borderRadius(20)
            .backgroundColor('#334155')
            .onClick(() => {
              this.onTriggerHaptic();
              this.onCancelVoiceInput();
              this.showQuickTypeBar = false;
              this.kbDockMode = 0;
              this.showKeyboardBar = false;
            })
          }
          .padding({ left: 9, right: 9, top: 6, bottom: 6 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .constraintSize({ maxWidth: '96%' })
        .borderRadius(26)
        .backgroundColor('#EA0F172A')
        .border({ width: 1.5, color: '#993B82F6' })
        .shadow({ radius: 22, color: '#7A000000', offsetX: 0, offsetY: 6 })
        .onTouch((e: TouchEvent) => { e.stopPropagation(); })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Center)
      .padding({ left: 8, right: 8, bottom: 14 + this.imeHeightVp })
      .position({ x: 0, y: '100%' })
      .translate({ y: '-100%' })
      .hitTestBehavior(HitTestMode.Transparent)
    } else {
      // 状态 2: 完整 3 模式全键盘（输入 / 全键盘 / 功能键）
      Column({ space: 6 }) {
        Row({ space: 5 }) {
          Button('输入')
            .fontSize(11).height(26).padding({ left: 8, right: 8 })
            .backgroundColor(this.kbTab === 0 ? '#2563EB' : '#374151')
            .onClick(() => { this.kbTab = 0; })

          Button('全键盘')
            .fontSize(11).height(26).padding({ left: 8, right: 8 })
            .backgroundColor(this.kbTab === 1 ? '#2563EB' : '#374151')
            .onClick(() => { this.kbTab = 1; })

          Button('功能键')
            .fontSize(11).height(26).padding({ left: 8, right: 8 })
            .backgroundColor(this.kbTab === 2 ? '#2563EB' : '#374151')
            .onClick(() => { this.kbTab = 2; })

          Blank()

          if (this.kbTab === 0) {
            Button('⌫ 删除')
              .fontSize(11).height(26).padding({ left: 9, right: 9 })
              .backgroundColor('#4B5563')
              .onTouch((e: TouchEvent) => {
                e.stopPropagation();
                this.onRepeatableKeyTouch(e, 0xFF08);
              })

            Button('↵ 回车')
              .fontSize(11).height(26).padding({ left: 9, right: 9 })
              .backgroundColor('#2563EB')
              .onClick(() => this.onTapQuickKey({ label: '↵', keysym: 0xFF0D, mod: 0 }))
          } else {
            Button('⌘')
              .fontSize(12).height(26).padding({ left: 8, right: 8 })
              .backgroundColor((this.stickyMods & 1) !== 0 ? '#2563EB' : '#374151')
              .onClick(() => this.onToggleStickyMod(1, 0xFFEB))

            Button('⌥')
              .fontSize(12).height(26).padding({ left: 8, right: 8 })
              .backgroundColor((this.stickyMods & 2) !== 0 ? '#2563EB' : '#374151')
              .onClick(() => this.onToggleStickyMod(2, 0xFFE7))

            Button('⌃')
              .fontSize(12).height(26).padding({ left: 8, right: 8 })
              .backgroundColor((this.stickyMods & 4) !== 0 ? '#2563EB' : '#374151')
              .onClick(() => this.onToggleStickyMod(4, 0xFFE3))

            Button('⇧')
              .fontSize(12).height(26).padding({ left: 8, right: 8 })
              .backgroundColor((this.stickyMods & 8) !== 0 ? '#2563EB' : '#374151')
              .onClick(() => this.onToggleStickyMod(8, 0xFFE1))
          }

          Button('⌄ 胶囊')
            .fontSize(11).height(26).padding({ left: 8, right: 8 })
            .backgroundColor('#4B5563')
            .onClick(() => { this.kbDockMode = 1; })

          Button('✕')
            .fontSize(11).height(26).padding({ left: 7, right: 7 })
            .backgroundColor('#374151')
            .onClick(() => {
              this.kbDockMode = 0;
              this.showKeyboardBar = false;
            })
        }
        .width('100%')

        if (this.kbTab === 0) {
          Row({ space: 5 }) {
            TextInput({ placeholder: '输入或语音转文字发送到远端', text: this.textDraft })
              .id('remote_text_input')
              .height(34)
              .fontSize(13)
              .backgroundColor('#1F2937')
              .fontColor('#FFFFFF')
              .placeholderColor('#9CA3AF')
              .layoutWeight(1)
              .onChange((v: string) => { this.textDraft = v; })
              .onSubmit(() => this.onSendDraftText())

            Button('发送')
              .fontSize(11).height(34).padding({ left: 8, right: 8 })
              .backgroundColor('#10B981')
              .onClick(() => this.onSendDraftText())

            PasteButton({ text: PasteDescription.PASTE })
              .height(34)
              .fontSize(11)
              .backgroundColor('#2563EB')
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  this.onPushPhoneClipboard();
                } else if (this.textDraft) {
                  this.onPushDraftClipboard();
                } else {
                  this.onToast('未获剪贴板权限');
                }
              })

            if (this.activeSessionKind === 'mac') {
              Button('读Mac')
                .fontSize(11).height(34).padding({ left: 7, right: 7 })
                .backgroundColor('#4B5563')
                .onClick(() => this.onPullMacClipboard())
            }
          }
          .width('100%')

          Scroll() {
            Row({ space: 5 }) {
              Button('左键')
                .fontSize(11).height(30).padding({ left: 8, right: 8 })
                .backgroundColor('#4B5563')
                .onClick(() => { if (!this.readOnly) { this.onTriggerHaptic(); this.onClickAtCursor(1); } })

              Button('右键')
                .fontSize(11).height(30).padding({ left: 8, right: 8 })
                .backgroundColor('#4B5563')
                .onClick(() => { if (!this.readOnly) { this.onTriggerHaptic(); this.onClickAtCursor(2); } })

              Button('双击')
                .fontSize(11).height(30).padding({ left: 8, right: 8 })
                .backgroundColor('#4B5563')
                .onClick(() => { if (!this.readOnly) { this.onTriggerHaptic(); this.onClickAtCursor(3); } })

              ForEach(QUICK_KEYS, (k: QuickKey) => {
                Button(k.label)
                  .fontSize(11).height(30).padding({ left: 9, right: 9 })
                  .backgroundColor('#374151')
                  .onClick(() => this.onTapQuickKey(k))
              }, (k: QuickKey) => k.label)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        } else if (this.kbTab === 1) {
          Row({ space: 3 }) {
            ForEach(ROW_NUMS, (k: MacKeyDef) => {
              if (k.repeatable) {
                Button(k.label)
                  .fontSize(14).fontWeight(FontWeight.Medium).height(36).padding(0)
                  .layoutWeight(k.weight ? k.weight : 1)
                  .backgroundColor('#4B5563')
                  .onTouch((e: TouchEvent) => this.onRepeatableKeyTouch(e, k.keysym))
              } else {
                Button(((this.stickyMods & 8) !== 0 && k.shiftLabel) ? k.shiftLabel : k.label)
                  .fontSize(14).fontWeight(FontWeight.Medium).height(36).padding(0)
                  .layoutWeight(k.weight ? k.weight : 1)
                  .backgroundColor('#374151')
                  .onClick(() => this.onTapMacKey(k))
              }
            }, (k: MacKeyDef) => k.label)
          }.width('100%')

          Row({ space: 3 }) {
            ForEach(ROW_QWERTY, (k: MacKeyDef) => {
              Button(((this.stickyMods & 8) !== 0 && k.shiftLabel) ? k.shiftLabel : k.label)
                .fontSize(17).fontWeight(FontWeight.Medium).height(40).padding(0)
                .layoutWeight(k.weight ? k.weight : 1)
                .backgroundColor('#374151')
                .onClick(() => this.onTapMacKey(k))
            }, (k: MacKeyDef) => k.label)
          }.width('100%')

          Row({ space: 3 }) {
            ForEach(ROW_ASDF, (k: MacKeyDef) => {
              Button(((this.stickyMods & 8) !== 0 && k.shiftLabel) ? k.shiftLabel : k.label)
                .fontSize(17).fontWeight(FontWeight.Medium).height(40).padding(0)
                .layoutWeight(k.weight ? k.weight : 1)
                .backgroundColor('#374151')
                .onClick(() => this.onTapMacKey(k))
            }, (k: MacKeyDef) => k.label)
          }.width('100%')

          Row({ space: 3 }) {
            Button('⇧')
              .fontSize(16).fontWeight(FontWeight.Medium).height(40).padding(0).layoutWeight(1.4)
              .backgroundColor((this.stickyMods & 8) !== 0 ? '#2563EB' : '#4B5563')
              .onClick(() => this.onToggleStickyMod(8, 0xFFE1))

            ForEach(ROW_ZXCV, (k: MacKeyDef) => {
              Button(((this.stickyMods & 8) !== 0 && k.shiftLabel) ? k.shiftLabel : k.label)
                .fontSize(17).fontWeight(FontWeight.Medium).height(40).padding(0)
                .layoutWeight(1)
                .backgroundColor('#374151')
                .onClick(() => this.onTapMacKey(k))
            }, (k: MacKeyDef) => k.label)

            Button('↑')
              .fontSize(16).fontWeight(FontWeight.Medium).height(40).padding(0).layoutWeight(1.2)
              .backgroundColor('#4B5563')
              .onTouch((e: TouchEvent) => this.onRepeatableKeyTouch(e, 0xFF52))
          }.width('100%')

          Row({ space: 4 }) {
            Button('⌃C')
              .fontSize(13).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.2)
              .backgroundColor('#4B5563')
              .onClick(() => this.onTapQuickKey({ label: '⌃C', keysym: 0x0063, mod: 4 }))

            Button('Del')
              .fontSize(13).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.2)
              .backgroundColor('#4B5563')
              .onTouch((e: TouchEvent) => this.onRepeatableKeyTouch(e, 0xFFFF))

            Button('Space')
              .fontSize(14).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(4.5)
              .backgroundColor('#374151')
              .onTouch((e: TouchEvent) => this.onRepeatableKeyTouch(e, 0x0020))

            Button('←')
              .fontSize(15).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.1)
              .backgroundColor('#4B5563')
              .onTouch((e: TouchEvent) => this.onRepeatableKeyTouch(e, 0xFF51))

            Button('↓')
              .fontSize(15).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.1)
              .backgroundColor('#4B5563')
              .onTouch((e: TouchEvent) => this.onRepeatableKeyTouch(e, 0xFF54))

            Button('→')
              .fontSize(15).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.1)
              .backgroundColor('#4B5563')
              .onTouch((e: TouchEvent) => this.onRepeatableKeyTouch(e, 0xFF53))
          }.width('100%')
        } else {
          Row({ space: 4 }) {
            ForEach(FN_KEYS_1, (k: QuickKey) => {
              Button(k.label)
                .fontSize(11).height(30).padding(0).layoutWeight(1)
                .backgroundColor('#374151')
                .onClick(() => this.onTapQuickKey(k))
            }, (k: QuickKey) => k.label)
          }.width('100%')

          Row({ space: 4 }) {
            ForEach(FN_KEYS_2, (k: QuickKey) => {
              Button(k.label)
                .fontSize(11).height(30).padding(0).layoutWeight(1)
                .backgroundColor('#374151')
                .onClick(() => this.onTapQuickKey(k))
            }, (k: QuickKey) => k.label)
          }.width('100%')

          Row({ space: 4 }) {
            Button('Home').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
              .onClick(() => this.onTapQuickKey({ label: 'Home', keysym: 0xFF50, mod: 0 }))
            Button('End').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
              .onClick(() => this.onTapQuickKey({ label: 'End', keysym: 0xFF57, mod: 0 }))
            Button('PgUp').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
              .onClick(() => this.onTapQuickKey({ label: 'PgUp', keysym: 0xFF55, mod: 0 }))
            Button('PgDn').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
              .onClick(() => this.onTapQuickKey({ label: 'PgDn', keysym: 0xFF56, mod: 0 }))
            Button('Del').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
              .onTouch((e: TouchEvent) => this.onRepeatableKeyTouch(e, 0xFFFF))
            Button('Esc').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
              .onClick(() => this.onTapQuickKey({ label: 'Esc', keysym: 0xFF1B, mod: 0 }))
          }.width('100%')

          Scroll() {
            Row({ space: 6 }) {
              ForEach(SYSTEM_COMBOS, (k: QuickKey) => {
                Button(k.label)
                  .fontSize(11).height(30).padding({ left: 10, right: 10 })
                  .backgroundColor('#1E3A8A')
                  .onClick(() => this.onTapQuickKey(k))
              }, (k: QuickKey) => k.label)
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')
        }
      }
      .width('100%')
      .padding({ left: 8, right: 8, top: 8, bottom: 10 })
      .backgroundColor('#EB111827')
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
      .position({ x: 0, y: '100%' })
      .translate({ y: '-100%' })
      .onAreaChange((_oldVal: Area, newVal: Area) => {
        const kh = Number(newVal.height);
        if (kh > 0 && Math.abs(kh - this.kbHeight) > 1) {
          this.kbHeight = kh;
        }
      })
    }
  }
}
