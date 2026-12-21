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
  private committedText: string = '';
  private currentPartial: string = '';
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
    // Prefer 'long' mode for better sentence context, punctuation and pause tolerance;
    // gracefully fall back to 'short' if unsupported on the device.
    const modes: string[] = ['long', 'short'];
    for (let i = 0; i < modes.length; i++) {
      try {
        const extra: Record<string, Object> = {
          'locate': 'CN',
          'recognizerMode': modes[i]
        };
        const params: speechRecognizer.CreateEngineParams = {
          language: 'zh-CN',
          online: 1,
          extraParams: extra
        };
        this.engine = await speechRecognizer.createEngine(params);
        if (this.engine) return this.engine;
      } catch (_e) {
        this.engine = null;
      }
    }
    return null;
  }

  private mergeText(base: string, seg: string): string {
    const a = base.trim();
    const b = seg.trim();
    if (!a) return b;
    if (!b) return a;
    // Some engines return cumulative text in subsequent callbacks; avoid duplication.
    if (b.startsWith(a)) return b;
    if (a.endsWith(b)) return a;
    return `${a}${b}`;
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

    this.committedText = '';
    this.currentPartial = '';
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
        if (result && result.isLast) {
          const finalText = this.mergeText(this.committedText, txt.length > 0 ? txt : this.currentPartial);
          this.committedText = finalText;
          this.currentPartial = '';
          if (!this.finalSent) {
            this.finalSent = true;
            this.listening = false;
            if (finalText.length > 0 && this.cbs) {
              this.cbs.onFinal(finalText);
            }
            if (this.cbs) this.cbs.onEnd();
          }
          return;
        }
        if (result && result.isFinal) {
          if (txt.length > 0) {
            this.committedText = this.mergeText(this.committedText, txt);
            this.currentPartial = '';
            if (this.cbs) this.cbs.onPartial(this.committedText);
          }
          return;
        }
        if (txt.length > 0) {
          this.currentPartial = txt;
          const preview = this.mergeText(this.committedText, this.currentPartial);
          if (this.cbs) this.cbs.onPartial(preview);
        }
      },
      onComplete: (_sid: string, _msg: string) => {
        this.listening = false;
        const finalText = this.mergeText(this.committedText, this.currentPartial);
        if (!this.finalSent && finalText.length > 0 && this.cbs) {
          this.finalSent = true;
          this.cbs.onFinal(finalText);
        }
        if (this.cbs) this.cbs.onEnd();
      },
      onError: (_sid: string, code: number, msg: string) => {
        this.listening = false;
        const finalText = this.mergeText(this.committedText, this.currentPartial);
        if (!this.finalSent && finalText.length > 0 && this.cbs) {
          this.finalSent = true;
          this.cbs.onFinal(finalText);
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
        'vadBegin': 5000,
        'vadEnd': 2200,
        'maxAudioDuration': 60000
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
