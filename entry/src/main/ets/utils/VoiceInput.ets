import { speechRecognizer } from '@kit.CoreSpeechKit';
import { abilityAccessCtrl, common, Permissions } from '@kit.AbilityKit';

export interface VoiceCallbacks {
  onStart: () => void;
  onPartial: (text: string) => void;
  onFinal: (text: string) => void;
  onError: (msg: string) => void;
  onEnd: () => void;
}

export interface VoiceStartOptions {
  sessionHotwords?: string[];
  enablePostProcess?: boolean;
  enableVoicePunct?: boolean;
  correctionDict?: Record<string, string>;
}

const DEFAULT_TECH_LEXICON: string[] = [
  'MacDeck', 'SSH', 'RDP', 'SFTP', 'HTTPS', 'Token', 'GitHub', 'Docker',
  'Python', 'PowerShell', 'Finder', 'Xcode', 'VSCode', 'HarmonyOS', 'Windows', 'macOS',
  '终端', '密钥', '剪贴板', '虚拟屏', '物理屏', '截图', '上传', '下载',
  '重启', '网关', '端口', '配置文件', '共享盘', '收件箱', '触控板', '分辨率',
  '防火墙', '局域网', '服务器', '文件夹', '浏览器', '回车', '粘贴', '复制',
  '撤销', '保存', '刷新', '断开', '重连', '证书', '指纹', '配对', '只读模式'
];

export class VoiceInputController {
  private engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private activeMode: 'long' | 'short' = 'long';
  private listening: boolean = false;
  private sessionId: string = '';
  private committedText: string = '';
  private currentPartial: string = '';
  private finalSent: boolean = false;
  private cbs: VoiceCallbacks | null = null;
  private activeOpts: VoiceStartOptions = {};

  isListening(): boolean {
    return this.listening;
  }

  getActiveMode(): 'long' | 'short' {
    return this.activeMode;
  }

  private sanitizeLexicon(words: string[], maxCount: number): string[] {
    const seen = new Set<string>();
    const out: string[] = [];
    for (let i = 0; i < words.length && out.length < maxCount; i++) {
      const w = words[i].trim();
      if (w.length < 2 || w.length > 20) continue;
      if (seen.has(w)) continue;
      seen.add(w);
      out.push(w);
    }
    return out;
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
    const appLexicon = this.sanitizeLexicon(DEFAULT_TECH_LEXICON, 120);
    // Prefer 'long' mode with app-level hotwords; fall back gracefully if device rejects lexicon or 'long' mode.
    const modes: Array<'long' | 'short'> = ['long', 'short'];
    const useLexiconFlags: boolean[] = [true, false];
    for (let m = 0; m < modes.length; m++) {
      for (let l = 0; l < useLexiconFlags.length; l++) {
        try {
          const extra: Record<string, Object> = {
            'locate': 'CN',
            'recognizerMode': modes[m]
          };
          if (useLexiconFlags[l] && appLexicon.length > 0) {
            extra['sysGeneralLexicon'] = appLexicon;
          }
          const params: speechRecognizer.CreateEngineParams = {
            language: 'zh-CN',
            online: 1,
            extraParams: extra
          };
          this.engine = await speechRecognizer.createEngine(params);
          if (this.engine) {
            this.activeMode = modes[m];
            return this.engine;
          }
        } catch (_e) {
          this.engine = null;
        }
      }
    }
    return null;
  }

  private mergeText(base: string, seg: string): string {
    const a = base.trim();
    const b = seg.trim();
    if (!a) return b;
    if (!b) return a;
    if (b.startsWith(a)) return b;
    if (a.endsWith(b)) return a;
    // Deduplicate overlapping boundary between previous committed text and new segment
    const maxOverlap = Math.min(a.length, b.length, 16);
    for (let len = maxOverlap; len >= 2; len--) {
      if (a.endsWith(b.substring(0, len))) {
        return `${a}${b.substring(len)}`;
      }
    }
    return `${a}${b}`;
  }

  private postProcessText(raw: string): string {
    let txt = raw.trim();
    if (!txt) return '';

    // 1. User custom correction dictionary (wrong -> right)
    const dict = this.activeOpts.correctionDict;
    if (dict) {
      const keys = Object.keys(dict);
      for (let i = 0; i < keys.length; i++) {
        const wrong = keys[i].trim();
        const right = dict[keys[i]];
        if (wrong.length > 0 && typeof right === 'string') {
          txt = txt.split(wrong).join(right);
        }
      }
    }

    // 2. Spoken punctuation commands (optional, default on)
    if (this.activeOpts.enableVoicePunct !== false) {
      txt = txt
        .replace(/换行/g, '\n')
        .replace(/逗号/g, '，')
        .replace(/句号/g, '。')
        .replace(/问号/g, '？')
        .replace(/感叹号/g, '！')
        .replace(/冒号/g, '：')
        .replace(/分号/g, '；')
        .replace(/空格/g, ' ');
    }

    // 3. Light filler cleanup & duplicate punctuation normalization (optional, default on)
    if (this.activeOpts.enablePostProcess !== false) {
      txt = txt
        .replace(/^(嗯|啊|呃|额|那个|就是说|然后那个)[，,、\s]*/g, '')
        .replace(/([，,。？！：；])\1+/g, '$1')
        .replace(/[ \t]{2,}/g, ' ')
        .trim();
    }

    return txt;
  }

  async start(ctx: common.UIAbilityContext, cbs: VoiceCallbacks, opts?: VoiceStartOptions): Promise<void> {
    if (this.listening) {
      this.stop();
      return;
    }
    this.cbs = cbs;
    this.activeOpts = opts ? opts : {};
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
          const merged = this.mergeText(this.committedText, txt.length > 0 ? txt : this.currentPartial);
          this.committedText = merged;
          this.currentPartial = '';
          if (!this.finalSent) {
            this.finalSent = true;
            this.listening = false;
            const processed = this.postProcessText(merged);
            if (processed.length > 0 && this.cbs) {
              this.cbs.onFinal(processed);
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
        const merged = this.mergeText(this.committedText, this.currentPartial);
        if (!this.finalSent && merged.length > 0 && this.cbs) {
          this.finalSent = true;
          const processed = this.postProcessText(merged);
          if (processed.length > 0) {
            this.cbs.onFinal(processed);
          }
        }
        if (this.cbs) this.cbs.onEnd();
      },
      onError: (_sid: string, code: number, msg: string) => {
        this.listening = false;
        const merged = this.mergeText(this.committedText, this.currentPartial);
        if (!this.finalSent && merged.length > 0 && this.cbs) {
          this.finalSent = true;
          const processed = this.postProcessText(merged);
          if (processed.length > 0) {
            this.cbs.onFinal(processed);
          }
        } else if (this.cbs) {
          this.cbs.onError(msg ? `语音识别失败(${code}): ${msg}` : `语音识别失败(${code})`);
        }
        if (this.cbs) this.cbs.onEnd();
      }
    };

    const audioInfo: speechRecognizer.AudioInfo = {
      audioType: 'pcm',
      sampleRate: 16000,
      soundChannel: 1,
      sampleBit: 16
    };

    const sessionLexicon = this.sanitizeLexicon(
      (this.activeOpts.sessionHotwords || []).concat(DEFAULT_TECH_LEXICON),
      180
    );

    const isLong = this.activeMode === 'long';
    const buildStartParams = (withLexicon: boolean): speechRecognizer.StartParams => {
      const startExtra: Record<string, Object> = {
        'recognitionMode': 0,
        'vadBegin': isLong ? 4000 : 3500,
        'vadEnd': 3500,
        'maxAudioDuration': isLong ? 300000 : 60000
      };
      if (withLexicon && sessionLexicon.length > 0) {
        startExtra['sessionGeneralLexicon'] = sessionLexicon;
      }
      return {
        sessionId: this.sessionId,
        audioInfo: audioInfo,
        extraParams: startExtra
      };
    };

    try {
      eng.setListener(listener);
      try {
        eng.startListening(buildStartParams(true));
      } catch (_lexErr) {
        // Fallback if device CoreSpeechKit rejects sessionGeneralLexicon
        eng.startListening(buildStartParams(false));
      }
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
