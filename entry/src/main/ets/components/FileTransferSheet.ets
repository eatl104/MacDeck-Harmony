import { SftpEntry } from 'libmacshare.so';
import { formatBytes } from '../model/RemoteTypes';
import { MacTransferRecord } from '../utils/MacFileClient';

@Component
export struct FileTransferSheet {
  @Prop rdpShareMode: boolean = false;
  @Prop macFsMode: boolean = false;
  @Prop connected: boolean = false;
  @Prop sshActive: boolean = false;
  @Prop activeSessionKind: 'mac' | 'rdp' = 'mac';
  @Prop sftpHostLabel: string = '';

  // RDP shared drive
  @Prop rdpShareEntries: SftpEntry[] = [];

  // Mac clipboard image + Mac HTTPS file service
  @Prop macClipImgSize: number = 0;
  @Prop macFsOnline: boolean = false;
  @Prop macFsNeedToken: boolean = false;
  @Link macFsToken: string;
  @Prop macFsPath: string = '';
  @Prop macFsEntries: SftpEntry[] = [];
  @Prop macFsBusy: boolean = false;
  @Prop macFsError: string = '';
  @Prop macFsCertFp: string = '';
  @Prop pendingRetrustFp: string = '';
  @Prop macFsProgressText: string = '';
  @Prop failedUploadCount: number = 0;
  @Prop transferHistory: MacTransferRecord[] = [];
  @State showHistory: boolean = false;

  // SFTP
  @Prop sftpConnected: boolean = false;
  @Prop sftpBusy: boolean = false;
  @Prop sftpStateText: string = '';
  @Prop sftpErrorText: string = '';
  @Prop sftpPath: string = '';
  @Prop sftpHomePath: string = '';
  @Prop sftpEntries: SftpEntry[] = [];
  @Prop sftpTransferOp: string = '';
  @Prop sftpTransferName: string = '';
  @Prop sftpTransferred: number = 0;
  @Prop sftpTotal: number = 0;

  @Link showNewFolderInput: boolean;
  @Link newFolderName: string;

  onClose: () => void = () => {};
  onPickAndAddToRdpShare: () => void = () => {};
  onRefreshRdpShareList: () => void = () => {};
  onSaveFromRdpShare: (entry: SftpEntry) => void = () => {};
  onDeleteFromRdpShare: (entry: SftpEntry) => void = () => {};
  onPickAndUploadMacFs: () => void = () => {};
  onRefreshMacFs: () => void = () => {};
  onRedetectMacFs: () => void = () => {};
  onOpenMacSftpFallback: () => void = () => {};
  onLoadMacFsDir: (relPath: string) => void = () => {};
  onCreateMacFsFolder: () => void = () => {};
  onPickAndDownloadMacFs: (entry: SftpEntry) => void = () => {};
  onDeleteMacFsEntry: (entry: SftpEntry) => void = () => {};
  onPickAndSendMacClipImage: () => void = () => {};
  onSaveMacClipImage: () => void = () => {};
  onPickAndUploadSftp: () => void = () => {};
  onSftpListDir: (path: string) => void = () => {};
  onSftpGoParent: () => void = () => {};
  onSftpGoSubdir: (sub: string) => void = () => {};
  onCreateSftpFolder: () => void = () => {};
  onSftpCancel: () => void = () => {};
  onPickAndDownloadSftp: (entry: SftpEntry) => void = () => {};
  onSftpRemove: (entry: SftpEntry) => void = () => {};
  onSftpEnterDir: (entry: SftpEntry) => void = () => {};
  onRetrustCert: () => void = () => {};
  onConfirmRetrustCert: () => void = () => {};
  onCancelRetrustCert: () => void = () => {};
  onScanPairQr: () => void = () => {};
  onPullLanClipboard: () => void = () => {};
  onPushLanClipboard: () => void = () => {};
  onClearHistory: () => void = () => {};
  onRetryUploads: () => void = () => {};
  onToast: (msg: string) => void = () => {};

  build() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#73000000')
        .onClick(() => this.onClose())

      Column({ space: 10 }) {
        // Header
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(this.rdpShareMode ? 'Windows 共享盘' : (this.macFsMode ? '局域网安全文件传输' : '文件传输 (SFTP)'))
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor('#F9FAFB')
            Text(this.sftpHostLabel)
              .fontSize(11)
              .fontColor('#9CA3AF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.rdpShareMode) {
            Button('放入共享盘')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .borderRadius(15)
              .backgroundColor('#2563EB')
              .fontColor('#FFFFFF')
              .onClick(() => this.onPickAndAddToRdpShare())

            Button('刷新')
              .fontSize(11)
              .height(30)
              .padding({ left: 9, right: 9 })
              .borderRadius(15)
              .backgroundColor('#374151')
              .fontColor('#E5E7EB')
              .onClick(() => this.onRefreshRdpShareList())
          } else if (this.macFsMode) {
            Button('上传')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .borderRadius(15)
              .backgroundColor('#2563EB')
              .fontColor('#FFFFFF')
              .enabled(this.macFsOnline && !this.macFsNeedToken && !this.macFsBusy)
              .onClick(() => this.onPickAndUploadMacFs())

            Button('刷新')
              .fontSize(11)
              .height(30)
              .padding({ left: 9, right: 9 })
              .borderRadius(15)
              .backgroundColor('#374151')
              .fontColor('#E5E7EB')
              .enabled(!this.macFsBusy)
              .onClick(() => this.onRefreshMacFs())
          } else {
            Button('上传')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .borderRadius(15)
              .backgroundColor('#2563EB')
              .fontColor('#FFFFFF')
              .enabled(this.sftpConnected && !this.sftpBusy)
              .onClick(() => this.onPickAndUploadSftp())

            Button('刷新')
              .fontSize(11)
              .height(30)
              .padding({ left: 9, right: 9 })
              .borderRadius(15)
              .backgroundColor('#374151')
              .fontColor('#E5E7EB')
              .enabled(this.sftpConnected && !this.sftpBusy)
              .onClick(() => {
                if (this.sftpPath) this.onSftpListDir(this.sftpPath);
              })
          }

          Stack() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(14)
              .fontColor(['#9CA3AF'])
          }
          .width(30)
          .height(30)
          .borderRadius(15)
          .backgroundColor('#1FFFFFFF')
          .onClick(() => this.onClose())
        }
        .width('100%')

        if (this.rdpShareMode) {
          Text('免开 SSH：在 Windows「此电脑」中打开 MacDeck 共享盘（\\\\tsclient\\MacDeck），拖入文件后点「刷新」即可保存到手机；手机「放入共享盘」的文件也会实时出现在 Windows 中。')
            .fontSize(11)
            .fontColor('#93C5FD')
            .width('100%')
            .padding(10)
            .borderRadius(10)
            .backgroundColor('#1E2563EB')

          if (this.rdpShareEntries.length === 0) {
            Column({ space: 6 }) {
              Text('共享盘暂无文件')
                .fontSize(13)
                .fontColor('#9CA3AF')
              Text('点右上角「放入共享盘」传给 Windows，或在 Windows 中拖入文件后点「刷新」')
                .fontSize(11)
                .fontColor('#6B7280')
                .textAlign(TextAlign.Center)
            }
            .width('100%')
            .layoutWeight(1)
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 6 }) {
              ForEach(this.rdpShareEntries, (entry: SftpEntry) => {
                ListItem() {
                  Row({ space: 10 }) {
                    Stack() {
                      SymbolGlyph(entry.isDir ? $r('sys.symbol.folder_fill') : $r('sys.symbol.doc_text'))
                        .fontSize(18)
                        .fontColor([entry.isDir ? '#60A5FA' : '#9CA3AF'])
                    }
                    .width(34)
                    .height(34)
                    .borderRadius(10)
                    .backgroundColor(entry.isDir ? '#243B82F6' : '#18FFFFFF')

                    Column({ space: 2 }) {
                      Text(entry.name)
                        .fontSize(13)
                        .fontColor('#F9FAFB')
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(entry.isDir ? '文件夹' : formatBytes(entry.size))
                        .fontSize(11)
                        .fontColor('#9CA3AF')
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    if (!entry.isDir) {
                      Button('保存')
                        .fontSize(11)
                        .height(26)
                        .padding({ left: 10, right: 10 })
                        .borderRadius(13)
                        .backgroundColor('#059669')
                        .fontColor('#FFFFFF')
                        .onClick(() => this.onSaveFromRdpShare(entry))
                    }

                    Stack() {
                      SymbolGlyph($r('sys.symbol.trash'))
                        .fontSize(14)
                        .fontColor(['#9CA3AF'])
                    }
                    .width(28)
                    .height(28)
                    .borderRadius(14)
                    .backgroundColor('#14FFFFFF')
                    .onClick(() => this.onDeleteFromRdpShare(entry))
                  }
                  .width('100%')
                  .padding({ left: 10, right: 8, top: 8, bottom: 8 })
                  .borderRadius(12)
                  .backgroundColor('#14FFFFFF')
                }
              }, (entry: SftpEntry) => `rdp_sh_${entry.name}_${entry.size}_${entry.mtime}`)
            }
            .width('100%')
            .layoutWeight(1)
            .scrollBar(BarState.Auto)
          }
        } else if (this.macFsMode) {
          // Mac 0x1F clipboard image card (only when connected to Mac Screen Sharing)
          if (this.connected && !this.sshActive && this.activeSessionKind === 'mac') {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                Text('Mac 剪贴板传图')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#93C5FD')
                Text('免开任何服务 · 走屏幕共享通道')
                  .fontSize(10)
                  .fontColor('#9CA3AF')
              }
              .width('100%')

              Row({ space: 8 }) {
                Button('发图片到 Mac')
                  .fontSize(12).height(32).borderRadius(16)
                  .backgroundColor('#2563EB').fontColor('#FFFFFF').layoutWeight(1)
                  .onClick(() => this.onPickAndSendMacClipImage())

                Button(this.macClipImgSize > 0
                  ? `存 Mac 图 (${formatBytes(this.macClipImgSize)})`
                  : '存 Mac 剪贴板图')
                  .fontSize(12).height(32).borderRadius(16)
                  .backgroundColor(this.macClipImgSize > 0 ? '#059669' : '#374151')
                  .fontColor('#FFFFFF').layoutWeight(1)
                  .onClick(() => this.onSaveMacClipImage())
              }
              .width('100%')
            }
            .width('100%')
            .padding(10)
            .borderRadius(12)
            .backgroundColor('#1E2563EB')
            .border({ width: 0.6, color: '#3360A5FA' })
          }

          if (!this.macFsOnline) {
            Column({ space: 8 }) {
              Text('未检测到局域网安全文件服务 (HTTPS:15910)')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FCD34D')
                .width('100%')
              Text('Windows：运行 tools\\win_send_to_macdeck\\install_send_to_phone.bat\nMac：运行 python3 tools/macdeck_fileserver.py --install-launchagent')
                .fontSize(11)
                .fontColor('#9CA3AF')
                .width('100%')
              Row({ space: 8 }) {
                Button('重新检测')
                  .fontSize(12).height(32).borderRadius(16)
                  .backgroundColor('#2563EB').fontColor('#FFFFFF').layoutWeight(1)
                  .onClick(() => this.onRedetectMacFs())
                if (this.connected) {
                  Button('改用 SFTP')
                    .fontSize(12).height(32).borderRadius(16)
                    .backgroundColor('#374151').fontColor('#E5E7EB').layoutWeight(1)
                    .onClick(() => this.onOpenMacSftpFallback())
                }
              }
              .width('100%')
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor('#18FFFFFF')
          } else if (this.macFsNeedToken) {
            Column({ space: 8 }) {
              Text('首次配对：请输入电脑端生成的访问口令 (Token)')
                .fontSize(12)
                .fontColor('#E5E7EB')
                .width('100%')
              if (this.macFsError) {
                Text(this.macFsError).fontSize(11).fontColor('#FCA5A5').width('100%')
              }
              if (this.macFsCertFp) {
                Text(`证书指纹: ${this.macFsCertFp.substring(0, 29)}...`)
                  .fontSize(10).fontColor('#93C5FD').width('100%')
              }
              Row({ space: 6 }) {
                TextInput({ placeholder: '粘贴 Token 或 macdeck://pair?...', text: this.macFsToken })
                  .height(36).fontSize(13).fontColor('#FFFFFF').placeholderColor('#9CA3AF')
                  .backgroundColor('#26FFFFFF').borderRadius(10).layoutWeight(1)
                  .onChange((v: string) => { this.macFsToken = v; })
                  .onSubmit(() => this.onLoadMacFsDir(''))
                Button('扫码')
                  .fontSize(12).height(36).padding({ left: 10, right: 10 }).borderRadius(10)
                  .backgroundColor('#2563EB').fontColor('#FFFFFF')
                  .onClick(() => this.onScanPairQr())
                Button('连接')
                  .fontSize(12).height(36).padding({ left: 12, right: 12 }).borderRadius(10)
                  .backgroundColor('#10B981').fontColor('#FFFFFF')
                  .onClick(() => this.onLoadMacFsDir(''))
              }
              .width('100%')
              if (this.pendingRetrustFp) {
                Column({ space: 6 }) {
                  Text('请核对新的服务器证书 SHA-256 指纹：')
                    .fontSize(11).fontWeight(FontWeight.Medium).fontColor('#FCD34D').width('100%')
                  if (this.macFsCertFp) {
                    Text(`原指纹: ${this.macFsCertFp}`)
                      .fontSize(10).fontColor('#9CA3AF').width('100%')
                  }
                  Text(`新指纹: ${this.pendingRetrustFp}`)
                    .fontSize(10).fontColor('#6EE7B7').width('100%')
                  Row({ space: 8 }) {
                    Button('确认信任新证书')
                      .fontSize(11).height(30).borderRadius(10).layoutWeight(1)
                      .backgroundColor('#D97706').fontColor('#FFFFFF')
                      .onClick(() => this.onConfirmRetrustCert())
                    Button('取消')
                      .fontSize(11).height(30).borderRadius(10).padding({ left: 12, right: 12 })
                      .backgroundColor('#374151').fontColor('#E5E7EB')
                      .onClick(() => this.onCancelRetrustCert())
                  }
                  .width('100%')
                }
                .width('100%').padding(10).borderRadius(10).backgroundColor('#29D97706')
              } else if (this.macFsError && this.macFsError.indexOf('证书') >= 0) {
                Button('获取并核对新证书')
                  .fontSize(11).height(30).width('100%').borderRadius(10)
                  .backgroundColor('#D97706').fontColor('#FFFFFF')
                  .onClick(() => this.onRetrustCert())
              }
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor('#18FFFFFF')
          } else {
            Scroll() {
              Row({ space: 6 }) {
                Button('上级')
                  .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                  .backgroundColor('#374151').fontColor('#E5E7EB')
                  .enabled(!this.macFsBusy && this.macFsPath.length > 0)
                  .onClick(() => {
                    const idx = this.macFsPath.lastIndexOf('/');
                    this.onLoadMacFsDir(idx > 0 ? this.macFsPath.substring(0, idx) : '');
                  })
                Button('根目录')
                  .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                  .backgroundColor('#374151').fontColor('#E5E7EB')
                  .enabled(!this.macFsBusy)
                  .onClick(() => this.onLoadMacFsDir(''))
                Button('收件箱')
                  .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                  .backgroundColor('#0F766E').fontColor('#FFFFFF')
                  .enabled(!this.macFsBusy)
                  .onClick(() => this.onLoadMacFsDir('_inbox'))
                Button('+ 文件夹')
                  .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                  .backgroundColor(this.showNewFolderInput ? '#2563EB' : '#374151').fontColor('#FFFFFF')
                  .enabled(!this.macFsBusy)
                  .onClick(() => { this.showNewFolderInput = !this.showNewFolderInput; })
                Button('读剪贴板')
                  .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                  .backgroundColor('#1D4ED8').fontColor('#FFFFFF')
                  .onClick(() => this.onPullLanClipboard())
                PasteButton({ text: PasteDescription.PASTE })
                  .fontSize(12).height(30)
                  .backgroundColor('#047857')
                  .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                    if (result === PasteButtonOnClickResult.SUCCESS) {
                      this.onPushLanClipboard();
                    } else {
                      this.onToast('未获剪贴板权限');
                    }
                  })
                Button(this.showHistory ? '返回目录' : `历史(${this.transferHistory.length})`)
                  .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                  .backgroundColor(this.showHistory ? '#7C3AED' : '#374151').fontColor('#FFFFFF')
                  .onClick(() => { this.showHistory = !this.showHistory; })
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')

            if (this.pendingRetrustFp) {
              Column({ space: 6 }) {
                Text('请核对新的服务器证书 SHA-256 指纹：')
                  .fontSize(11).fontWeight(FontWeight.Medium).fontColor('#FCD34D').width('100%')
                if (this.macFsCertFp) {
                  Text(`原指纹: ${this.macFsCertFp}`)
                    .fontSize(10).fontColor('#9CA3AF').width('100%')
                }
                Text(`新指纹: ${this.pendingRetrustFp}`)
                  .fontSize(10).fontColor('#6EE7B7').width('100%')
                Row({ space: 8 }) {
                  Button('确认信任新证书')
                    .fontSize(11).height(28).borderRadius(10).layoutWeight(1)
                    .backgroundColor('#D97706').fontColor('#FFFFFF')
                    .onClick(() => this.onConfirmRetrustCert())
                  Button('取消')
                    .fontSize(11).height(28).borderRadius(10).padding({ left: 12, right: 12 })
                    .backgroundColor('#374151').fontColor('#E5E7EB')
                    .onClick(() => this.onCancelRetrustCert())
                }
                .width('100%')
              }
              .width('100%').padding(10).borderRadius(10).backgroundColor('#29D97706')
            } else if (this.macFsCertFp) {
              Row({ space: 6 }) {
                Text(`TLS 已固定: ${this.macFsCertFp.substring(0, 23)}...`)
                  .fontSize(10).fontColor('#6EE7B7').layoutWeight(1)
                  .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('重信证书')
                  .fontSize(10).fontColor('#FCD34D')
                  .onClick(() => this.onRetrustCert())
              }
              .width('100%')
            }

            if (this.showHistory) {
              Row() {
                Text('最近传输记录')
                  .fontSize(12).fontWeight(FontWeight.Medium).fontColor('#E5E7EB').layoutWeight(1)
                if (this.transferHistory.length > 0) {
                  Text('清空')
                    .fontSize(11).fontColor('#FCA5A5')
                    .onClick(() => this.onClearHistory())
                }
              }
              .width('100%')

              if (this.transferHistory.length === 0) {
                Column() {
                  Text('暂无传输记录').fontSize(12).fontColor('#9CA3AF')
                }
                .width('100%').layoutWeight(1).justifyContent(FlexAlign.Center)
              } else {
                List({ space: 6 }) {
                  ForEach(this.transferHistory, (rec: MacTransferRecord) => {
                    ListItem() {
                      Row({ space: 8 }) {
                        Text(rec.direction === 'up' ? '↑ 上传' : '↓ 下载')
                          .fontSize(11).fontWeight(FontWeight.Bold)
                          .fontColor(rec.direction === 'up' ? '#93C5FD' : '#6EE7B7')
                        Column({ space: 2 }) {
                          Text(rec.name)
                            .fontSize(12).fontColor('#F9FAFB').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text(`${rec.host} · ${formatBytes(rec.size)} · ${rec.ok ? '成功' : '失败'}`)
                            .fontSize(10).fontColor(rec.ok ? '#9CA3AF' : '#FCA5A5')
                        }
                        .alignItems(HorizontalAlign.Start).layoutWeight(1)
                      }
                      .width('100%').padding(8).borderRadius(10).backgroundColor('#14FFFFFF')
                    }
                  }, (rec: MacTransferRecord) => rec.id)
                }
                .width('100%').layoutWeight(1).scrollBar(BarState.Auto)
              }
            } else {

            Text(`~/MacDeckShare${this.macFsPath ? '/' + this.macFsPath : ''}`)
              .fontSize(11).fontColor('#93C5FD').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%').padding({ left: 10, right: 10, top: 5, bottom: 5 }).borderRadius(8)
              .backgroundColor('#14FFFFFF')

            if (this.macFsProgressText) {
              Text(this.macFsProgressText)
                .fontSize(11).fontColor('#93C5FD').width('100%')
                .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
            }

            if (this.failedUploadCount > 0) {
              Button(`重试失败的 ${this.failedUploadCount} 个上传`)
                .fontSize(11).height(28).borderRadius(10).width('100%')
                .backgroundColor('#B45309').fontColor('#FFFFFF')
                .enabled(!this.macFsBusy)
                .onClick(() => this.onRetryUploads())
            }

            if (this.showNewFolderInput) {
              Row({ space: 6 }) {
                TextInput({ placeholder: '输入新文件夹名称', text: this.newFolderName })
                  .height(34).fontSize(13).fontColor('#FFFFFF').placeholderColor('#9CA3AF')
                  .backgroundColor('#26FFFFFF').borderRadius(10).layoutWeight(1)
                  .onChange((v: string) => { this.newFolderName = v; })
                  .onSubmit(() => this.onCreateMacFsFolder())
                Button('创建')
                  .fontSize(12).height(34).padding({ left: 12, right: 12 }).borderRadius(10)
                  .backgroundColor('#10B981').fontColor('#FFFFFF')
                  .onClick(() => this.onCreateMacFsFolder())
              }
              .width('100%')
            }

            if (this.macFsError) {
              Column({ space: 6 }) {
                Text(this.macFsError).fontSize(12).fontColor('#FCA5A5').width('100%')
                if (this.macFsError.indexOf('证书') >= 0) {
                  Button('重新信任服务器证书')
                    .fontSize(11).height(28).borderRadius(10)
                    .backgroundColor('#D97706').fontColor('#FFFFFF')
                    .onClick(() => this.onRetrustCert())
                }
              }
              .width('100%')
            }

            List({ space: 6 }) {
              ForEach(this.macFsEntries, (entry: SftpEntry) => {
                ListItem() {
                  Row({ space: 10 }) {
                    Stack() {
                      SymbolGlyph(entry.isDir ? $r('sys.symbol.folder_fill') : $r('sys.symbol.doc_text'))
                        .fontSize(18)
                        .fontColor([entry.isDir ? '#60A5FA' : '#9CA3AF'])
                    }
                    .width(34).height(34).borderRadius(10)
                    .backgroundColor(entry.isDir ? '#243B82F6' : '#18FFFFFF')

                    Column({ space: 2 }) {
                      Text(entry.name)
                        .fontSize(13).fontColor('#F9FAFB').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(entry.isDir ? '文件夹' : formatBytes(entry.size))
                        .fontSize(11).fontColor('#9CA3AF')
                    }
                    .alignItems(HorizontalAlign.Start).layoutWeight(1)

                    if (!entry.isDir) {
                      Button('下载')
                        .fontSize(11).height(26).padding({ left: 10, right: 10 }).borderRadius(13)
                        .backgroundColor('#059669').fontColor('#FFFFFF')
                        .enabled(!this.macFsBusy)
                        .onClick(() => this.onPickAndDownloadMacFs(entry))
                    }

                    Stack() {
                      SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#9CA3AF'])
                    }
                    .width(28).height(28).borderRadius(14).backgroundColor('#14FFFFFF')
                    .onClick(() => this.onDeleteMacFsEntry(entry))
                  }
                  .width('100%').padding({ left: 10, right: 8, top: 8, bottom: 8 }).borderRadius(12)
                  .backgroundColor('#14FFFFFF')
                  .onClick(() => {
                    if (entry.isDir && !this.macFsBusy) {
                      const next = this.macFsPath ? `${this.macFsPath}/${entry.name}` : entry.name;
                      this.onLoadMacFsDir(next);
                    }
                  })
                }
              }, (entry: SftpEntry) => `mfs_${this.macFsPath}/${entry.name}_${entry.size}_${entry.mtime}`)
            }
            .width('100%')
            .layoutWeight(1)
            .scrollBar(BarState.Auto)
            }
          }
        } else {
          // Mac 0x1F clipboard image card (zero-config, no Remote Login needed)
          if (this.connected && !this.sshActive && this.activeSessionKind === 'mac') {
            Column({ space: 8 }) {
              Row({ space: 6 }) {
                Text('Mac 剪贴板传图')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#93C5FD')
                Text('免开远程登录 · 走屏幕共享通道')
                  .fontSize(10)
                  .fontColor('#9CA3AF')
              }
              .width('100%')

              Row({ space: 8 }) {
                Button('发图片到 Mac')
                  .fontSize(12)
                  .height(32)
                  .borderRadius(16)
                  .backgroundColor('#2563EB')
                  .fontColor('#FFFFFF')
                  .layoutWeight(1)
                  .onClick(() => this.onPickAndSendMacClipImage())

                Button(this.macClipImgSize > 0
                  ? `存 Mac 图 (${formatBytes(this.macClipImgSize)})`
                  : '存 Mac 剪贴板图')
                  .fontSize(12)
                  .height(32)
                  .borderRadius(16)
                  .backgroundColor(this.macClipImgSize > 0 ? '#059669' : '#374151')
                  .fontColor('#FFFFFF')
                  .layoutWeight(1)
                  .onClick(() => this.onSaveMacClipImage())
              }
              .width('100%')
            }
            .width('100%')
            .padding(10)
            .borderRadius(12)
            .backgroundColor('#1E2563EB')
            .border({ width: 0.6, color: '#3360A5FA' })
          }

          // Quick navigation bar
          Scroll() {
            Row({ space: 6 }) {
              Button('上级')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor('#374151').fontColor('#E5E7EB')
                .enabled(this.sftpConnected && !this.sftpBusy && this.sftpPath !== '/')
                .onClick(() => this.onSftpGoParent())

              Button('主目录')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor('#374151').fontColor('#E5E7EB')
                .enabled(this.sftpConnected && !this.sftpBusy && this.sftpHomePath.length > 0)
                .onClick(() => this.onSftpListDir(this.sftpHomePath))

              Button('桌面')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor('#374151').fontColor('#E5E7EB')
                .enabled(this.sftpConnected && !this.sftpBusy && this.sftpHomePath.length > 0)
                .onClick(() => this.onSftpGoSubdir('Desktop'))

              Button('下载')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor('#374151').fontColor('#E5E7EB')
                .enabled(this.sftpConnected && !this.sftpBusy && this.sftpHomePath.length > 0)
                .onClick(() => this.onSftpGoSubdir('Downloads'))

              Button('文稿')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor('#374151').fontColor('#E5E7EB')
                .enabled(this.sftpConnected && !this.sftpBusy && this.sftpHomePath.length > 0)
                .onClick(() => this.onSftpGoSubdir('Documents'))

              Button('+ 文件夹')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor(this.showNewFolderInput ? '#2563EB' : '#374151').fontColor('#FFFFFF')
                .enabled(this.sftpConnected && !this.sftpBusy)
                .onClick(() => { this.showNewFolderInput = !this.showNewFolderInput; })
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .width('100%')

          // Current path pill
          if (this.sftpPath) {
            Text(this.sftpPath)
              .fontSize(11)
              .fontColor('#93C5FD')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .borderRadius(8)
              .backgroundColor('#14FFFFFF')
          }

          // Inline new folder row
          if (this.showNewFolderInput) {
            Row({ space: 6 }) {
              TextInput({ placeholder: '输入新文件夹名称', text: this.newFolderName })
                .height(34)
                .fontSize(13)
                .fontColor('#FFFFFF')
                .placeholderColor('#9CA3AF')
                .backgroundColor('#26FFFFFF')
                .borderRadius(10)
                .layoutWeight(1)
                .onChange((v: string) => { this.newFolderName = v; })
                .onSubmit(() => this.onCreateSftpFolder())

              Button('创建')
                .fontSize(12)
                .height(34)
                .padding({ left: 12, right: 12 })
                .borderRadius(10)
                .backgroundColor('#10B981')
                .fontColor('#FFFFFF')
                .onClick(() => this.onCreateSftpFolder())
            }
            .width('100%')
          }

          // Live transfer progress card
          if (this.sftpTransferOp) {
            Column({ space: 6 }) {
              Row({ space: 8 }) {
                Text(`${this.sftpTransferOp === 'upload' ? '正在上传' : '正在下载'}: ${this.sftpTransferName}`)
                  .fontSize(12)
                  .fontColor('#F9FAFB')
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                  .layoutWeight(1)

                Text(this.sftpTotal > 0
                  ? `${formatBytes(this.sftpTransferred)} / ${formatBytes(this.sftpTotal)}`
                  : formatBytes(this.sftpTransferred))
                  .fontSize(11)
                  .fontColor('#93C5FD')

                Button('取消')
                  .fontSize(11)
                  .height(24)
                  .padding({ left: 8, right: 8 })
                  .borderRadius(12)
                  .backgroundColor('#DC2626')
                  .fontColor('#FFFFFF')
                  .onClick(() => this.onSftpCancel())
              }
              .width('100%')

              Progress({
                value: this.sftpTotal > 0 ? Math.min(100, Math.round(this.sftpTransferred * 100 / this.sftpTotal)) : 0,
                total: 100,
                type: ProgressType.Linear
              })
                .width('100%')
                .color('#3B82F6')
                .backgroundColor('#33FFFFFF')
            }
            .width('100%')
            .padding(10)
            .borderRadius(12)
            .backgroundColor('#242563EB')
          }

          // Error banner
          if (this.sftpErrorText) {
            Column({ space: 4 }) {
              Text(this.sftpErrorText)
                .fontSize(12)
                .fontColor('#FCA5A5')
                .width('100%')
              if (!this.sftpConnected) {
                Text('提示：Mac 请在「系统设置 → 通用 → 共享」开启「远程登录」；Windows 请启用 OpenSSH Server。')
                  .fontSize(11)
                  .fontColor('#9CA3AF')
                  .width('100%')
              }
            }
            .width('100%')
            .padding(10)
            .borderRadius(10)
            .backgroundColor('#26EF4444')
          }

          // Directory listing
          if (!this.sftpConnected && !this.sftpErrorText) {
            Column({ space: 8 }) {
              LoadingProgress().width(32).height(32).color('#60A5FA')
              Text(this.sftpStateText || '正在连接 SFTP...')
                .fontSize(12)
                .fontColor('#9CA3AF')
            }
            .width('100%')
            .height(200)
            .justifyContent(FlexAlign.Center)
          } else {
            List({ space: 6 }) {
              ForEach(this.sftpEntries, (entry: SftpEntry) => {
                ListItem() {
                  Row({ space: 10 }) {
                    Stack() {
                      SymbolGlyph(entry.isDir ? $r('sys.symbol.folder_fill') : $r('sys.symbol.doc_text'))
                        .fontSize(18)
                        .fontColor([entry.isDir ? '#60A5FA' : '#9CA3AF'])
                    }
                    .width(34)
                    .height(34)
                    .borderRadius(10)
                    .backgroundColor(entry.isDir ? '#243B82F6' : '#18FFFFFF')

                    Column({ space: 2 }) {
                      Text(entry.name)
                        .fontSize(13)
                        .fontColor('#F9FAFB')
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(entry.isDir ? '文件夹' : formatBytes(entry.size))
                        .fontSize(11)
                        .fontColor('#9CA3AF')
                    }
                    .alignItems(HorizontalAlign.Start)
                    .layoutWeight(1)

                    if (!entry.isDir) {
                      Button('下载')
                        .fontSize(11)
                        .height(26)
                        .padding({ left: 10, right: 10 })
                        .borderRadius(13)
                        .backgroundColor('#059669')
                        .fontColor('#FFFFFF')
                        .enabled(!this.sftpBusy)
                        .onClick(() => this.onPickAndDownloadSftp(entry))
                    }

                    Stack() {
                      SymbolGlyph($r('sys.symbol.trash'))
                        .fontSize(14)
                        .fontColor(['#9CA3AF'])
                    }
                    .width(28)
                    .height(28)
                    .borderRadius(14)
                    .backgroundColor('#14FFFFFF')
                    .onClick(() => this.onSftpRemove(entry))
                  }
                  .width('100%')
                  .padding({ left: 10, right: 8, top: 8, bottom: 8 })
                  .borderRadius(12)
                  .backgroundColor('#14FFFFFF')
                  .onClick(() => this.onSftpEnterDir(entry))
                }
              }, (entry: SftpEntry) => `${this.sftpPath}/${entry.name}_${entry.isDir ? 1 : 0}_${entry.size}`)
            }
            .width('100%')
            .layoutWeight(1)
            .scrollBar(BarState.Auto)
          }
        }
      }
      .width('92%')
      .height('78%')
      .constraintSize({ maxWidth: 460 })
      .padding(14)
      .borderRadius(20)
      .backgroundColor('#F2111827')
      .border({ width: 0.8, color: '#26FFFFFF' })
      .shadow({ radius: 24, color: '#80000000', offsetX: 0, offsetY: 8 })
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
    }
    .width('100%')
    .height('100%')
  }
}
