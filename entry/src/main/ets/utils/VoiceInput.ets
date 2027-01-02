import { speechRecognizer } from '@kit.CoreSpeechKit';
import { audio } from '@kit.AudioKit';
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

const VALID_HOTWORD_RE: RegExp = /^[\u4e00-\u9fa5a-zA-Z0-9_-]{2,20}$/;

export class VoiceInputController {
  private engine: speechRecognizer.SpeechRecognitionEngine | null = null;
  private activeMode: 'long' | 'short' = 'long';
  private listening: boolean = false;
  private sessionId: string = '';
  private committedText: string = '';
  private currentPartial: string = '';
  private finalSent: boolean = false;
  private endedSent: boolean = false;
  private cbs: VoiceCallbacks | null = null;
  private activeOpts: VoiceStartOptions = {};
  private startTiers: speechRecognizer.StartParams[] = [];
  private pendingTier: number = -1;
  private capturer: audio.AudioCapturer | null = null;
  private usePcmMode: boolean = false;
  private pcmStreaming: boolean = false;
  private pcmPreBuffer: Uint8Array[] = [];
  private pcmPreBufferBytes: number = 0;
  private readonly maxPreBufferBytes: number = 20480; // ~640ms @ 16kHz 16-bit mono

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
      const cleaned = words[i].trim().replace(/[^\u4e00-\u9fa5a-zA-Z0-9_-]/g, '');
      if (!VALID_HOTWORD_RE.test(cleaned)) continue;
      if (seen.has(cleaned)) continue;
      seen.add(cleaned);
      out.push(cleaned);
    }
    return out;
  }

  private async stopCapturer(): Promise<void> {
    this.pcmStreaming = false;
    this.usePcmMode = false;
    this.pcmPreBuffer = [];
    this.pcmPreBufferBytes = 0;
    const cap = this.capturer;
    this.capturer = null;
    if (!cap) return;
    try {
      cap.off('readData');
    } catch (_e1) {}
    try {
      await cap.stop();
    } catch (_e2) {}
    try {
      await cap.release();
    } catch (_e3) {}
  }

  private writePcmChunkToEngine(chunk: Uint8Array): void {
    if (!this.engine || !this.sessionId || !this.listening || !this.pcmStreaming) return;
    const frameSize = 1280; // 40ms @ 16kHz 16-bit mono
    let offset = 0;
    while (offset < chunk.byteLength) {
      const end = Math.min(offset + frameSize, chunk.byteLength);
      const slice = chunk.subarray(offset, end);
      const copy = new Uint8Array(slice.byteLength);
      copy.set(slice);
      try {
        this.engine.writeAudio(this.sessionId, copy);
      } catch (_e) {
        break;
      }
      offset = end;
    }
  }

  private async startPcmCapturer(): Promise<boolean> {
    await this.stopCapturer();
    try {
      const streamInfo: audio.AudioStreamInfo = {
        samplingRate: audio.AudioSamplingRate.SAMPLE_RATE_16000,
        channels: audio.AudioChannel.CHANNEL_1,
        sampleFormat: audio.AudioSampleFormat.SAMPLE_FORMAT_S16LE,
        encodingType: audio.AudioEncodingType.ENCODING_TYPE_RAW
      };
      const capturerInfo: audio.AudioCapturerInfo = {
        source: audio.SourceType.SOURCE_TYPE_VOICE_RECOGNITION,
        capturerFlags: 0
      };
      const cap = await audio.createAudioCapturer({
        streamInfo: streamInfo,
        capturerInfo: capturerInfo
      });
      this.capturer = cap;
      this.pcmPreBuffer = [];
      this.pcmPreBufferBytes = 0;
      this.pcmStreaming = false;
      cap.on('readData', (buf: ArrayBuffer) => {
        if (!buf || buf.byteLength === 0) return;
        const bytes = new Uint8Array(buf.byteLength);
        bytes.set(new Uint8Array(buf));
        if (this.pcmStreaming && this.listening) {
          this.writePcmChunkToEngine(bytes);
        } else {
          this.pcmPreBuffer.push(bytes);
          this.pcmPreBufferBytes += bytes.byteLength;
          while (this.pcmPreBufferBytes > this.maxPreBufferBytes && this.pcmPreBuffer.length > 1) {
            const dropped = this.pcmPreBuffer.shift();
            if (dropped) this.pcmPreBufferBytes -= dropped.byteLength;
          }
        }
      });
      await cap.start();
      return true;
    } catch (_e) {
      await this.stopCapturer();
      return false;
    }
  }

  private notifyEnd(): void {
    if (this.endedSent) return;
    this.endedSent = true;
    this.stopCapturer();
    if (this.cbs) this.cbs.onEnd();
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
    // Handle cumulative/revised callbacks without eating legitimate repeated words
    if (b.startsWith(a)) return b;
    if (a.endsWith(b)) return a;
    return `${a}${b}`;
  }

  private appendClause(base: string, seg: string): string {
    const a = base.trim();
    const b = seg.trim();
    if (!a) return b;
    if (!b) return a;
    if (b.startsWith(a)) return b;
    return `${a}${b}`;
  }

  private postProcessText(raw: string): string {
    let txt = raw.trim();
    if (!txt) return '';

    // 1. User custom correction dictionary (longest key first to avoid short-substring shadowing)
    const dict = this.activeOpts.correctionDict;
    if (dict) {
      const keys = Object.keys(dict).sort((a: string, b: string) => b.length - a.length);
      for (let i = 0; i < keys.length; i++) {
        const wrong = keys[i].trim();
        const right = dict[keys[i]];
        if (wrong.length > 0 && typeof right === 'string') {
          txt = txt.split(wrong).join(right);
        }
      }
    }

    // 2. Spoken punctuation commands only at standalone/punctuation boundaries (avoids corrupting e.g. "把逗号删掉")
    if (this.activeOpts.enableVoicePunct !== false) {
      const punctMap: Record<string, string> = {
        '换行': '\n',
        '逗号': '，',
        '句号': '。',
        '问号': '？',
        '感叹号': '！',
        '冒号': '：',
        '分号': '；',
        '空格': ' '
      };
      const pKeys = Object.keys(punctMap).sort((a: string, b: string) => b.length - a.length);
      txt = txt.replace(
        /(^|[\s，,。？！：；])((?:(?:换行|逗号|句号|问号|感叹号|冒号|分号|空格))+(?=$|[\s，,。？！：；]))/g,
        (_m: string, pre: string, run: string): string => {
          let converted = run;
          for (let i = 0; i < pKeys.length; i++) {
            converted = converted.split(pKeys[i]).join(punctMap[pKeys[i]]);
          }
          return `${pre.trim()}${converted}`;
        }
      );
    }

    // 3. Repeated leading filler cleanup & duplicate punctuation normalization
    if (this.activeOpts.enablePostProcess !== false) {
      txt = txt
        .replace(/^((嗯|啊|呃|额|那个|就是说|然后那个)[，,、\s]*)+/g, '')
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
    this.endedSent = false;
    this.sessionId = `vs_${Date.now()}`;

    const listener: speechRecognizer.RecognitionListener = {
      onStart: (_sid: string, _msg: string) => {
        this.pendingTier = -1;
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
          }
          this.notifyEnd();
          return;
        }
        if (result && result.isFinal) {
          if (txt.length > 0) {
            this.committedText = this.appendClause(this.committedText, txt);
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
        this.notifyEnd();
      },
      onError: (_sid: string, code: number, msg: string) => {
        if (this.listening && this.pendingTier >= 0 && this.pendingTier < this.startTiers.length - 1) {
          let retried = false;
          while (this.pendingTier + 1 < this.startTiers.length) {
            this.pendingTier += 1;
            const nextParams = this.startTiers[this.pendingTier];
            const nextMode = nextParams.extraParams ? nextParams.extraParams['recognitionMode'] : 0;
            if (nextMode === 0 && this.usePcmMode) {
              this.stopCapturer();
            }
            try {
              eng.startListening(nextParams);
              if (nextMode === 1 && this.capturer) {
                this.usePcmMode = true;
                this.pcmStreaming = true;
              }
              retried = true;
              break;
            } catch (_retryErr) {}
          }
          if (retried) return;
        }
        this.pendingTier = -1;
        this.listening = false;
        this.stopCapturer();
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
        this.notifyEnd();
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
    const buildStartParams = (tier: number, recMode: number): speechRecognizer.StartParams => {
      // tier 0: mode-appropriate params + sessionGeneralLexicon
      // tier 1: mode-appropriate params without lexicon
      // tier 2: minimal safe params
      const startExtra: Record<string, Object> = {
        'recognitionMode': recMode
      };
      if (tier <= 1) {
        if (isLong) {
          startExtra['maxAudioDuration'] = 300000;
        } else {
          startExtra['vadBegin'] = 3500;
          startExtra['vadEnd'] = 3500;
          startExtra['maxAudioDuration'] = 60000;
        }
      }
      if (tier === 0 && sessionLexicon.length > 0) {
        startExtra['sessionGeneralLexicon'] = sessionLexicon;
      }
      return {
        sessionId: this.sessionId,
        audioInfo: audioInfo,
        extraParams: startExtra
      };
    };

    try {
      // Start PCM AudioCapturer immediately so the first ~300-640ms of speech are pre-buffered
      const pcmReady = await this.startPcmCapturer();
      eng.setListener(listener);
      if (pcmReady) {
        this.startTiers = [
          buildStartParams(0, 1),
          buildStartParams(1, 1),
          buildStartParams(0, 0),
          buildStartParams(1, 0),
          buildStartParams(2, 0)
        ];
      } else {
        this.startTiers = [
          buildStartParams(0, 0),
          buildStartParams(1, 0),
          buildStartParams(2, 0)
        ];
      }
      this.pendingTier = -1;
      let started = false;
      while (this.pendingTier + 1 < this.startTiers.length) {
        this.pendingTier += 1;
        const p = this.startTiers[this.pendingTier];
        const recMode = p.extraParams ? p.extraParams['recognitionMode'] : 0;
        if (recMode === 0 && this.capturer) {
          await this.stopCapturer();
        }
        try {
          eng.startListening(p);
          this.usePcmMode = (recMode === 1 && this.capturer !== null);
          started = true;
          break;
        } catch (_tierErr) {}
      }
      if (!started) {
        this.pendingTier = -1;
        await this.stopCapturer();
        throw new Error('startListening failed');
      }
      this.listening = true;
      if (this.usePcmMode) {
        this.pcmStreaming = true;
        // Flush pre-buffered PCM so the very first spoken syllable is never clipped
        const queued = this.pcmPreBuffer.slice();
        this.pcmPreBuffer = [];
        this.pcmPreBufferBytes = 0;
        for (let i = 0; i < queued.length; i++) {
          this.writePcmChunkToEngine(queued[i]);
        }
      }
      cbs.onStart();
    } catch (_e) {
      this.listening = false;
      await this.stopCapturer();
      cbs.onError('启动语音识别失败');
      this.notifyEnd();
    }
  }

  stop(): void {
    if (!this.listening) return;
    this.pendingTier = -1;
    this.listening = false;
    this.stopCapturer();
    try {
      if (this.engine && this.sessionId) {
        this.engine.finish(this.sessionId);
      }
    } catch (_e) {
      // Ignore
    }
  }

  cancel(): void {
    this.pendingTier = -1;
    this.listening = false;
    this.stopCapturer();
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
