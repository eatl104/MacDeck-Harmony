import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { systemShare } from '@kit.ShareKit';
import macshare from 'libmacshare.so';

export interface IncomingShareItem {
  uri: string;
  title: string;
}

export default class EntryAbility extends UIAbility {
  private shareSeq: number = 0;
  private shareTextSeq: number = 0;
  private pairSeq: number = 0;

  private handlePairDeepLink(want: Want): boolean {
    const uri = want && want.uri ? want.uri : '';
    if (uri && uri.indexOf('macdeck://pair?') === 0) {
      this.pairSeq++;
      AppStorage.setOrCreate('pendingPairUri', uri);
      AppStorage.setOrCreate('pendingPairSeq', this.pairSeq);
      return true;
    }
    return false;
  }

  private handleIncomingShareWant(want: Want): void {
    if (!want) return;
    if (this.handlePairDeepLink(want)) return;
    const action = want.action || '';
    if (action !== 'ohos.want.action.sendData' && !want.uri) {
      return;
    }
    systemShare.getSharedData(want).then((data: systemShare.SharedData) => {
      const records = data.getRecords();
      const items: IncomingShareItem[] = [];
      const texts: string[] = [];
      for (let i = 0; i < records.length; i++) {
        const rec = records[i];
        if (rec.uri) {
          if (rec.uri.startsWith('http://') || rec.uri.startsWith('https://')) {
            texts.push(rec.uri);
          } else {
            items.push({ uri: rec.uri, title: rec.title || '' });
          }
        } else if (rec.content && rec.content.length > 0) {
          texts.push(rec.content);
        } else if (rec.description && rec.description.length > 0) {
          texts.push(rec.description);
        }
      }
      if (items.length === 0 && texts.length === 0 && want.uri) {
        if (want.uri.startsWith('http://') || want.uri.startsWith('https://')) {
          texts.push(want.uri);
        } else {
          items.push({ uri: want.uri, title: '' });
        }
      }
      if (items.length > 0) {
        this.shareSeq++;
        AppStorage.setOrCreate('pendingShareItems', JSON.stringify(items));
        AppStorage.setOrCreate('pendingShareSeq', this.shareSeq);
      } else if (texts.length > 0) {
        this.shareTextSeq++;
        AppStorage.setOrCreate('pendingShareText', texts.join('\n'));
        AppStorage.setOrCreate('pendingShareTextSeq', this.shareTextSeq);
      }
    }).catch(() => {
      if (want.uri) {
        const items: IncomingShareItem[] = [{ uri: want.uri, title: '' }];
        this.shareSeq++;
        AppStorage.setOrCreate('pendingShareItems', JSON.stringify(items));
        AppStorage.setOrCreate('pendingShareSeq', this.shareSeq);
      } else if (want.parameters) {
        const rawText = want.parameters['ohos.extra.param.key.contentText'];
        if (typeof rawText === 'string' && rawText.length > 0) {
          this.shareTextSeq++;
          AppStorage.setOrCreate('pendingShareText', rawText);
          AppStorage.setOrCreate('pendingShareTextSeq', this.shareTextSeq);
        }
      }
    });
  }

  onCreate(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.handleIncomingShareWant(want);
  }

  onNewWant(want: Want, _launchParam: AbilityConstant.LaunchParam): void {
    this.handleIncomingShareWant(want);
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.getMainWindow((err, win) => {
      if (!err && win) {
        try {
          win.setWindowKeepScreenOn(true);
          win.setWindowLayoutFullScreen(true);
          win.setWindowSystemBarEnable(['status', 'navigation']);
        } catch (_e) {
          // Ignore if unsupported
        }
      }
    });
    windowStage.loadContent('pages/Index', (err) => {
      if (err.code) {
        return;
      }
    });
  }

  onWindowStageDestroy(): void {
    try {
      macshare.sftpDisconnect();
      macshare.sshDisconnect();
      macshare.disconnect();
    } catch (_e) {}
  }

  onDestroy(): void {
    try {
      macshare.sftpDisconnect();
      macshare.sshDisconnect();
      macshare.disconnect();
    } catch (_e) {}
  }
}
