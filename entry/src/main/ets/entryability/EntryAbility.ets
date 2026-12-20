import { AbilityConstant, UIAbility, Want } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';

export default class EntryAbility extends UIAbility {
  onCreate(_want: Want, _launchParam: AbilityConstant.LaunchParam): void {}

  onWindowStageCreate(windowStage: window.WindowStage): void {
    windowStage.getMainWindow((err, win) => {
      if (!err && win) {
        try {
          win.setWindowKeepScreenOn(true);
          win.setWindowLayoutFullScreen(true);
          win.setWindowSystemBarEnable([]);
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
}
