import { speechRecognizer } from '@kit.CoreSpeechKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';

export interface VoiceCallbacks {
  onStart: () => void;
  onPartial: (text: string) => void;
  onFinal: (text: string) => void;
  onError: (msg: string) => void;
  onEnd: () => void;
}

export class VoiceInputController {
  private engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private listening: boolean = false;
  private sessionId: string = '';
  private lastPartial: string = '';
  private finalSent: boolean = false;
  private cbs: VoiceCallbacks | null = null;

  isListening(): boolean {
    return this.listening;
  }

  private async ensureMicPermission(ctx: common.UIAbilityContext): Promise<boolean> {
    try {
      const atMgr = abilityAccessCtrl.createAtManager();
      const perms: Array<Permissions> = ['ohos.permission.MICROPHONE'];
      const res = await atMgr.requestPermissionsFromUser(ctx, perms);
      if (res && res.authResults && res.authResults.length > 0 && res.authResults[0] === 0) {
        return true;
      }
      return false;
    } catch (_e) {
      return false;
    }
  }

  private async ensureEngine(): Promise<speechRecognizer.SpeechRecognitionEngine | null> {
    if (this.engine) return this.engine;
    try {
      const extra: Record<string, Object> = {
        'locate': 'CN',
        'recognizerMode': 'short'
      };
      const params: speechRecognizer.CreateEngineParams = {
        language: 'zh-CN',
        online: 1,
        extraParams: extra
      };
      this.engine = await speechRecognizer.createEngine(params);
      return this.engine;
    } catch (_e) {
      this.engine = null;
      return null;
    }
  }

  async start(ctx: common.UIAbilityContext, cbs: VoiceCallbacks): Promise<void> {
    if (this.listening) {
      this.stop();
      return;
    }
    this.cbs = cbs;
    const okPerm = await this.ensureMicPermission(ctx);
    if (!okPerm) {
      cbs.onError('请先授予麦克风权限以使用直接语音输入');
      cbs.onEnd();
      return;
    }

    const eng = await this.ensureEngine();
    if (!eng) {
      cbs.onError('当前设备语音识别引擎初始化失败');
      cbs.onEnd();
      return;
    }

    this.lastPartial = '';
    this.finalSent = false;
    this.sessionId = `vs_${Date.now()}`;

    const listener: speechRecognizer.RecognitionListener = {
      onStart: (_sid: string, _msg: string) => {
        this.listening = true;
        if (this.cbs) this.cbs.onStart();
      },
      onEvent: (_sid: string, _code: number, _msg: string) => {},
      onResult: (_sid: string, result: speechRecognizer.SpeechRecognitionResult) => {
        const txt = result && result.result ? result.result.trim() : '';
        if (txt.length > 0) {
          this.lastPartial = txt;
          if (this.cbs) this.cbs.onPartial(txt);
        }
        if (result && (result.isFinal || result.isLast) && !this.finalSent) {
          this.finalSent = true;
          this.listening = false;
          if (this.lastPartial.length > 0 && this.cbs) {
            this.cbs.onFinal(this.lastPartial);
          }
          if (this.cbs) this.cbs.onEnd();
        }
      },
      onComplete: (_sid: string, _msg: string) => {
        this.listening = false;
        if (!this.finalSent && this.lastPartial.length > 0 && this.cbs) {
          this.finalSent = true;
          this.cbs.onFinal(this.lastPartial);
        }
        if (this.cbs) this.cbs.onEnd();
      },
      onError: (_sid: string, code: number, msg: string) => {
        this.listening = false;
        if (!this.finalSent && this.lastPartial.length > 0 && this.cbs) {
          this.finalSent = true;
          this.cbs.onFinal(this.lastPartial);
        } else if (this.cbs) {
          this.cbs.onError(msg ? `语音识别失败(${code}): ${msg}` : `语音识别失败(${code})`);
        }
        if (this.cbs) this.cbs.onEnd();
      }
    };

    try {
      eng.setListener(listener);
      const audioInfo: speechRecognizer.AudioInfo = {
        audioType: 'pcm',
        sampleRate: 16000,
        soundChannel: 1,
        sampleBit: 16
      };
      const startExtra: Record<string, Object> = {
        'recognitionMode': 0,
        'vadBegin': 3000,
        'vadEnd': 1200,
        'maxAudioDuration': 20000
      };
      const startParams: speechRecognizer.StartParams = {
        sessionId: this.sessionId,
        audioInfo: audioInfo,
        extraParams: startExtra
      };
      eng.startListening(startParams);
      this.listening = true;
      cbs.onStart();
    } catch (_e) {
      this.listening = false;
      cbs.onError('启动语音识别失败');
      cbs.onEnd();
    }
  }

  stop(): void {
    if (!this.listening) return;
    this.listening = false;
    try {
      if (this.engine && this.sessionId) {
        this.engine.finish(this.sessionId);
      }
    } catch (_e) {
      // Ignore
    }
  }

  cancel(): void {
    this.listening = false;
    try {
      if (this.engine && this.sessionId) {
        this.engine.cancel(this.sessionId);
      }
    } catch (_e) {
      // Ignore
    }
  }

  release(): void {
    this.cancel();
    try {
      if (this.engine) {
        this.engine.shutdown();
      }
    } catch (_e) {
      // Ignore
    }
    this.engine = null;
  }
}
