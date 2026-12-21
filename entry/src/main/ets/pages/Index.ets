import macshare, { AliveSessions, ClipboardImageInfo, SessionStats, SftpEntry, SftpStatus, SshStatus } from 'libmacshare.so';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { mdns } from '@kit.NetworkKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { SecureVault } from '../utils/SecureVault';
import { VoiceInputController } from '../utils/VoiceInput';
import { MacFileClient, MacInboxItem } from '../utils/MacFileClient';
import { IncomingShareItem } from '../entryability/EntryAbility';

interface QuickKey {
  label: string;
  keysym: number;
  mod: number; // bit0=Cmd, bit1=Opt, bit2=Ctrl, bit3=Shift
}

interface HostProfile {
  alias?: string;
  host: string;
  username: string;
  useVirtualDisplay?: boolean;
  codec?: 'hevc' | 'avc';
  renderScale?: number;
}

interface SshHostProfile {
  alias?: string;
  host: string;
  port: number;
  username: string;
  fingerprint?: string;
}

interface RdpHostProfile {
  alias?: string;
  host: string;
  port: number;
  username: string;
  domain?: string;
  fingerprint?: string;
}

interface SshQuickKey {
  label: string;
  seq: string;
}

const SSH_QUICK_KEYS: SshQuickKey[] = [
  { label: 'Esc', seq: '\x1b' },
  { label: 'Tab', seq: '\t' },
  { label: '^C', seq: '\x03' },
  { label: '^D', seq: '\x04' },
  { label: '^Z', seq: '\x1a' },
  { label: '^L', seq: '\x0c' },
  { label: '↑', seq: '\x1b[A' },
  { label: '↓', seq: '\x1b[B' },
  { label: '←', seq: '\x1b[D' },
  { label: '→', seq: '\x1b[C' },
  { label: '|', seq: '|' },
  { label: '/', seq: '/' },
  { label: '~', seq: '~' },
  { label: '-', seq: '-' },
];

interface DiscoveredMac {
  name: string;
  ip: string;
}

interface MacKeyDef {
  label: string;
  shiftLabel?: string;
  keysym: number;
  shiftKeysym?: number;
  weight?: number;
  repeatable?: boolean;
}

const ROW_NUMS: MacKeyDef[] = [
  { label: 'Esc', keysym: 0xFF1B, weight: 1.2 },
  { label: '1', shiftLabel: '!', keysym: 0x0031, shiftKeysym: 0x0021 },
  { label: '2', shiftLabel: '@', keysym: 0x0032, shiftKeysym: 0x0040 },
  { label: '3', shiftLabel: '#', keysym: 0x0033, shiftKeysym: 0x0023 },
  { label: '4', shiftLabel: '$', keysym: 0x0034, shiftKeysym: 0x0024 },
  { label: '5', shiftLabel: '%', keysym: 0x0035, shiftKeysym: 0x0025 },
  { label: '6', shiftLabel: '^', keysym: 0x0036, shiftKeysym: 0x005E },
  { label: '7', shiftLabel: '&', keysym: 0x0037, shiftKeysym: 0x0026 },
  { label: '8', shiftLabel: '*', keysym: 0x0038, shiftKeysym: 0x002A },
  { label: '9', shiftLabel: '(', keysym: 0x0039, shiftKeysym: 0x0028 },
  { label: '0', shiftLabel: ')', keysym: 0x0030, shiftKeysym: 0x0029 },
  { label: '-', shiftLabel: '_', keysym: 0x002D, shiftKeysym: 0x005F },
  { label: '=', shiftLabel: '+', keysym: 0x003D, shiftKeysym: 0x002B },
  { label: '⌫', keysym: 0xFF08, weight: 1.3, repeatable: true },
];

const ROW_QWERTY: MacKeyDef[] = [
  { label: 'Tab', keysym: 0xFF09, weight: 1.2 },
  { label: 'q', shiftLabel: 'Q', keysym: 0x0071, shiftKeysym: 0x0051 },
  { label: 'w', shiftLabel: 'W', keysym: 0x0077, shiftKeysym: 0x0057 },
  { label: 'e', shiftLabel: 'E', keysym: 0x0065, shiftKeysym: 0x0045 },
  { label: 'r', shiftLabel: 'R', keysym: 0x0072, shiftKeysym: 0x0052 },
  { label: 't', shiftLabel: 'T', keysym: 0x0074, shiftKeysym: 0x0054 },
  { label: 'y', shiftLabel: 'Y', keysym: 0x0079, shiftKeysym: 0x0059 },
  { label: 'u', shiftLabel: 'U', keysym: 0x0075, shiftKeysym: 0x0055 },
  { label: 'i', shiftLabel: 'I', keysym: 0x0069, shiftKeysym: 0x0049 },
  { label: 'o', shiftLabel: 'O', keysym: 0x006F, shiftKeysym: 0x004F },
  { label: 'p', shiftLabel: 'P', keysym: 0x0070, shiftKeysym: 0x0050 },
  { label: '[', shiftLabel: '{', keysym: 0x005B, shiftKeysym: 0x007B },
  { label: ']', shiftLabel: '}', keysym: 0x005D, shiftKeysym: 0x007D },
  { label: '\\', shiftLabel: '|', keysym: 0x005C, shiftKeysym: 0x007C },
];

const ROW_ASDF: MacKeyDef[] = [
  { label: '`', shiftLabel: '~', keysym: 0x0060, shiftKeysym: 0x007E },
  { label: 'a', shiftLabel: 'A', keysym: 0x0061, shiftKeysym: 0x0041 },
  { label: 's', shiftLabel: 'S', keysym: 0x0073, shiftKeysym: 0x0053 },
  { label: 'd', shiftLabel: 'D', keysym: 0x0064, shiftKeysym: 0x0044 },
  { label: 'f', shiftLabel: 'F', keysym: 0x0066, shiftKeysym: 0x0046 },
  { label: 'g', shiftLabel: 'G', keysym: 0x0067, shiftKeysym: 0x0047 },
  { label: 'h', shiftLabel: 'H', keysym: 0x0068, shiftKeysym: 0x0048 },
  { label: 'j', shiftLabel: 'J', keysym: 0x006A, shiftKeysym: 0x004A },
  { label: 'k', shiftLabel: 'K', keysym: 0x006B, shiftKeysym: 0x004B },
  { label: 'l', shiftLabel: 'L', keysym: 0x006C, shiftKeysym: 0x004C },
  { label: ';', shiftLabel: ':', keysym: 0x003B, shiftKeysym: 0x003A },
  { label: '\'', shiftLabel: '"', keysym: 0x0027, shiftKeysym: 0x0022 },
  { label: '↵', keysym: 0xFF0D, weight: 1.6 },
];

const ROW_ZXCV: MacKeyDef[] = [
  { label: 'z', shiftLabel: 'Z', keysym: 0x007A, shiftKeysym: 0x005A },
  { label: 'x', shiftLabel: 'X', keysym: 0x0078, shiftKeysym: 0x0058 },
  { label: 'c', shiftLabel: 'C', keysym: 0x0063, shiftKeysym: 0x0043 },
  { label: 'v', shiftLabel: 'V', keysym: 0x0076, shiftKeysym: 0x0056 },
  { label: 'b', shiftLabel: 'B', keysym: 0x0062, shiftKeysym: 0x0042 },
  { label: 'n', shiftLabel: 'N', keysym: 0x006E, shiftKeysym: 0x004E },
  { label: 'm', shiftLabel: 'M', keysym: 0x006D, shiftKeysym: 0x004D },
  { label: ',', shiftLabel: '<', keysym: 0x002C, shiftKeysym: 0x003C },
  { label: '.', shiftLabel: '>', keysym: 0x002E, shiftKeysym: 0x003E },
  { label: '/', shiftLabel: '?', keysym: 0x002F, shiftKeysym: 0x003F },
];

const FN_KEYS_1: QuickKey[] = [
  { label: 'F1', keysym: 0xFFBE, mod: 0 },
  { label: 'F2', keysym: 0xFFBF, mod: 0 },
  { label: 'F3', keysym: 0xFFC0, mod: 0 },
  { label: 'F4', keysym: 0xFFC1, mod: 0 },
  { label: 'F5', keysym: 0xFFC2, mod: 0 },
  { label: 'F6', keysym: 0xFFC3, mod: 0 },
];

const FN_KEYS_2: QuickKey[] = [
  { label: 'F7', keysym: 0xFFC4, mod: 0 },
  { label: 'F8', keysym: 0xFFC5, mod: 0 },
  { label: 'F9', keysym: 0xFFC6, mod: 0 },
  { label: 'F10', keysym: 0xFFC7, mod: 0 },
  { label: 'F11', keysym: 0xFFC8, mod: 0 },
  { label: 'F12', keysym: 0xFFC9, mod: 0 },
];

const SYSTEM_COMBOS: QuickKey[] = [
  { label: '⌃C 中断', keysym: 0x0063, mod: 4 },
  { label: '⌘Space 聚焦', keysym: 0x0020, mod: 1 },
  { label: '⌃↑ 调度', keysym: 0xFF52, mod: 4 },
  { label: '⌘` 切窗', keysym: 0x0060, mod: 1 },
  { label: '⌘⇧4 截图', keysym: 0x0034, mod: 9 },
  { label: '⌃⌘F 全屏', keysym: 0x0066, mod: 5 },
  { label: '⌃⌘Q 锁屏', keysym: 0x0071, mod: 5 },
  { label: '⌥⌘Esc 强退', keysym: 0xFF1B, mod: 3 },
];

const QUICK_KEYS: QuickKey[] = [
  { label: 'Space', keysym: 0x0020, mod: 0 },
  { label: 'Esc', keysym: 0xFF1B, mod: 0 },
  { label: 'Tab', keysym: 0xFF09, mod: 0 },
  { label: '⌫', keysym: 0xFF08, mod: 0 },
  { label: '↵', keysym: 0xFF0D, mod: 0 },
  { label: '⌘Tab', keysym: 0xFF09, mod: 1 },
  { label: '⌘W', keysym: 0x0077, mod: 1 },
  { label: '⌘T', keysym: 0x0074, mod: 1 },
  { label: '⌘R', keysym: 0x0072, mod: 1 },
  { label: '⌘L', keysym: 0x006C, mod: 1 },
  { label: '⌘C', keysym: 0x0063, mod: 1 },
  { label: '⌘V', keysym: 0x0076, mod: 1 },
  { label: '⌘X', keysym: 0x0078, mod: 1 },
  { label: '⌘Z', keysym: 0x007A, mod: 1 },
  { label: '⌘⇧Z', keysym: 0x007A, mod: 9 },
  { label: '⌘A', keysym: 0x0061, mod: 1 },
  { label: '⌘Space', keysym: 0x0020, mod: 1 },
  { label: '⌘Q', keysym: 0x0071, mod: 1 },
  { label: '⌃↑', keysym: 0xFF52, mod: 4 },
  { label: '←', keysym: 0xFF51, mod: 0 },
  { label: '↑', keysym: 0xFF52, mod: 0 },
  { label: '↓', keysym: 0xFF54, mod: 0 },
  { label: '→', keysym: 0xFF53, mod: 0 },
  { label: 'Del', keysym: 0xFFFF, mod: 0 },
];

const PREF_NAME = 'macshare_prefs';
const MOVE_THROTTLE_MS = 16; // ~60Hz pointer move cap

@Entry
@Component
struct Index {
  // Connection & host profiles
  @State host: string = '';
  @State username: string = '';
  @State password: string = '';
  @State rememberPassword: boolean = true;
  @State recentHosts: HostProfile[] = [];
  @State rdpHosts: RdpHostProfile[] = [];
  @State sshHosts: SshHostProfile[] = [];
  @State discoveredMacs: DiscoveredMac[] = [];
  @State scanningLan: boolean = false;
  @State codec: 'hevc' | 'avc' = 'hevc';
  @State renderScale: number = 1.0;
  @State useVirtualDisplay: boolean = true;

  // Audio (muted by default on connect)
  @State enableAudio: boolean = true;
  @State defaultMuted: boolean = true;
  @State audioMuted: boolean = true;

  // Display, input & interaction preferences
  @State connected: boolean = false;
  @State showPanel: boolean = false; // 会话中弹出设置弹窗
  @State homeTab: number = 0; // 0=远程主机首页, 1=设置页
  @State searchQuery: string = '';
  @State showHostModal: boolean = false;
  @State editingHostIndex: number = -1;
  @State formProtocol: 'screen' | 'rdp' | 'ssh' = 'screen';
  @State formAlias: string = '';
  @State formHost: string = '';
  @State formPort: string = '22';
  @State formDomain: string = '';
  @State formUsername: string = '';
  @State formPassword: string = '';
  @State formUseVirtual: boolean = true;
  @State activeSessionKind: 'mac' | 'rdp' = 'mac';
  @State showSwitcher: boolean = false;
  @State bgMacAlive: boolean = false;
  @State bgRdpAlive: boolean = false;
  @State bgSshAlive: boolean = false;
  @State activeMacHostKey: string = '';

  // In-session SFTP file transfer modal state
  @State showFileModal: boolean = false;
  @State sftpConnected: boolean = false;
  @State sftpBusy: boolean = false;
  @State sftpStateText: string = '';
  @State sftpErrorText: string = '';
  @State sftpHostLabel: string = '';
  @State sftpPath: string = '';
  @State sftpHomePath: string = '';
  @State sftpEntries: SftpEntry[] = [];
  @State sftpTransferOp: string = '';
  @State sftpTransferName: string = '';
  @State sftpTransferred: number = 0;
  @State sftpTotal: number = 0;
  @State showNewFolderInput: boolean = false;
  @State newFolderName: string = '';
  @State macClipImgSize: number = 0;
  @State macClipImgExt: string = '';
  @State rdpShareEntries: SftpEntry[] = [];
  @State rdpShareMode: boolean = false;
  @State macFsMode: boolean = false;
  @State macFsOnline: boolean = false;
  @State macFsToken: string = '';
  @State macFsNeedToken: boolean = false;
  @State macFsPath: string = '';
  @State macFsEntries: SftpEntry[] = [];
  @State macFsBusy: boolean = false;
  @State macFsError: string = '';
  @State pendingInboxItems: MacInboxItem[] = [];
  @State rdpInboxItems: SftpEntry[] = [];
  @State inboxDownloadingId: string = '';
  @State inboxBatchLabel: string = '';
  @State inboxDlReceived: number = 0;
  @State inboxDlTotal: number = 0;
  @State shareUploadStatus: string = '';
  @StorageProp('pendingShareSeq') @Watch('onIncomingShareChanged') incomingShareSeq: number = 0;
  private lastHandledShareSeq: number = 0;
  private inboxPollTimer: number = -1;
  private sftpPollTimer: number = -1;
  private sftpLastRevision: number = 0;
  private sftpConnectedKey: string = '';
  private lastSshProfile: SshHostProfile | null = null;
  private lastSshPassword: string = '';

  // SSH terminal session state
  @State sshActive: boolean = false;
  @State sshConnected: boolean = false;
  @State sshTitle: string = '';
  @State sshStateText: string = '';
  @State sshOutput: string = '';
  @State sshInput: string = '';
  @State sshFontSize: number = 13;
  @State showTopBar: boolean = true;
  @State showKeyboardBar: boolean = false;
  @State trackpadMode: boolean = true;
  @State readOnly: boolean = false;
  @State keepAspect: boolean = true;
  @State enablePinchZoom: boolean = true;
  @State enableHaptics: boolean = true;
  @State showStatsHud: boolean = true;
  @State enableUdpLog: boolean = false;
  @State videoAspect: number = 16 / 9;

  // Trackpad & scroll tuning
  @State trackpadSpeedPct: number = 140;
  @State scrollSpeedPct: number = 1000;
  @State reverseScroll: boolean = false;
  @State zoomScale: number = 1.0;
  @State panX: number = 0;
  @State panY: number = 0;

  // Virtual keyboard & system IME avoidance
  @State stickyMods: number = 0;
  @State kbTab: number = 0; // 0=快捷输入, 1=Mac全键盘, 2=功能键
  @State kbDockMode: number = 0; // 0=右边缘贴边把手, 1=底部磨砂悬浮胶囊条, 2=完整3模式键盘
  @State showVoiceBar: boolean = false; // 悬浮胶囊上方的实时语音字幕条
  @State showQuickTypeBar: boolean = false; // 悬浮胶囊上方的快捷打字输入条
  @State showVirtualMouse: boolean = false; // 向日葵风屏幕虚拟鼠标（左键/滚轮/右键/拖拽锁）
  @State vMouseX: number = 220;
  @State vMouseY: number = 320;
  @State vMouseDragLock: boolean = false; // 单手按住左键锁定（用于框选文字/拖窗口）
  @State voiceListening: boolean = false;
  @State voiceLiveText: string = '';
  @State kbDockY: number = 0.72; // 贴边把手纵向位置比例 (0.2~0.86)
  @State kbHeight: number = 0;
  @State imeHeightVp: number = 0;
  @State textDraft: string = '';

  @State statsText: string = '未连接 · 点击下方连接 Mac';
  @State toastText: string = '';
  @State fps: number = 0;

  private activeRdpHostKey: string = '';
  private activeSshHostKey: string = '';
  private pref: preferences.Preferences | null = null;
  private voiceInput: VoiceInputController = new VoiceInputController();
  private voiceTempMuted: boolean = false;
  private sshScroller: Scroller = new Scroller();
  private sshPollTimer: number = -1;
  private mdnsSvc: mdns.DiscoveryService | null = null;
  private scanStopTimer: number = -1;
  private pollTimer: number = -1;
  private toastTimer: number = -1;
  private repeatDelayTimer: number = -1;
  private repeatIntervalTimer: number = -1;
  private shouldAutoReconnect: boolean = false;
  private pageVisible: boolean = true;
  private reconnectTimer: number = -1;
  private reconnectAttempts: number = 0;
  private readonly maxReconnectAttempts: number = 3;
  private isAutoReconnecting: boolean = false;
  private lastRdpProfile: RdpHostProfile | null = null;
  private lastRdpPassword: string = '';
  private lastBackPressMs: number = 0;
  private lastDecodedFrames: number = 0;
  private lastPollTime: number = 0;

  // Full screen container size & video area size/position (vp) & gesture state
  private screenW: number = 600;
  private screenH: number = 400;
  private rootGlobalX: number = 0;
  private rootGlobalY: number = 0;
  @State videoX: number = 0;
  @State videoY: number = 0;
  @State areaW: number = 600;
  @State areaH: number = 400;
  @State cursorX: number = 0.5;
  @State cursorY: number = 0.5;
  private touchActive: boolean = false;
  private touchMoved: boolean = false;
  private touchDragging: boolean = false;
  private maxTouchPoints: number = 0;
  private downX: number = 0;
  private downY: number = 0;
  private lastX: number = 0;
  private lastY: number = 0;
  private scrollAccumX: number = 0;
  private scrollAccumY: number = 0;
  private downTimeMs: number = 0;
  private lastTapTimeMs: number = 0;
  private lastMoveSendMs: number = 0;
  private vMouseBodyMoved: boolean = false;
  private vMouseMoveLastX: number = 0;
  private vMouseMoveLastY: number = 0;
  private vMouseWheelLastY: number = 0;
  private vMouseWheelAccum: number = 0;

  // Direct touch long-press right-click & 2-finger pinch/scroll state
  private longPressTimer: number = -1;
  private longPressFired: boolean = false;
  private directButtonDown: boolean = false;
  private pinchStartDist: number = 0;
  private pinchStartZoom: number = 1.0;
  private pinchActive: boolean = false;

  private getAbilityContext(): common.UIAbilityContext | null {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_e) {
      return null;
    }
  }

  aboutToAppear(): void {
    this.loadPreferences();
    this.registerImeHeightListener();
    this.processPendingIncomingShares();
  }

  onPageShow(): void {
    this.pageVisible = true;
    this.processPendingIncomingShares();
    if (this.shouldAutoReconnect && !this.connected) {
      const canMac = this.activeSessionKind !== 'rdp' && !!this.host.trim() && !!this.username.trim();
      const canRdp = this.activeSessionKind === 'rdp' && this.lastRdpProfile !== null;
      if (canMac || canRdp) {
        this.reconnectAttempts = 0;
        this.showToast('回到前台，正在自动重连...');
        this.scheduleAutoReconnect(350);
      }
    }
  }

  onPageHide(): void {
    this.pageVisible = false;
    this.clearReconnectTimer();
  }

  private clearReconnectTimer(): void {
    if (this.reconnectTimer !== -1) {
      clearTimeout(this.reconnectTimer);
      this.reconnectTimer = -1;
    }
  }

  private scheduleAutoReconnect(delayMs: number): void {
    this.clearReconnectTimer();
    if (!this.shouldAutoReconnect || this.connected || !this.pageVisible) {
      return;
    }
    if (this.reconnectAttempts >= this.maxReconnectAttempts) {
      this.isAutoReconnecting = false;
      return;
    }
    this.reconnectAttempts++;
    this.isAutoReconnecting = true;
    this.reconnectTimer = setTimeout(() => {
      this.reconnectTimer = -1;
      if (!this.shouldAutoReconnect || this.connected || !this.pageVisible) {
        return;
      }
      if (this.activeSessionKind === 'rdp' && this.lastRdpProfile) {
        this.doRdpConnect(this.lastRdpProfile, this.lastRdpPassword, true);
      } else if (this.host.trim() && this.username.trim()) {
        this.doConnect(true);
      }
    }, delayMs);
  }

  aboutToDisappear(): void {
    this.clearReconnectTimer();
    this.clearLongPressTimer();
    this.stopKeyRepeat();
    this.stopLanScan();
    this.clearToastTimer();
    this.stopPolling();
    this.stopSshPolling();
    this.stopSftpPolling();
    this.stopInboxPolling();
    this.voiceInput.release();
    macshare.sftpDisconnect();
    macshare.sshDisconnect();
    macshare.disconnect();
  }

  onBackPress(): boolean {
    if (this.showFileModal) {
      this.closeFileModal();
      return true;
    }
    if (this.showSwitcher) {
      this.showSwitcher = false;
      return true;
    }
    if (this.showHostModal) {
      this.showHostModal = false;
      return true;
    }
    if (this.sshActive) {
      const now = Date.now();
      if (now - this.lastBackPressMs < 2000) {
        this.doSshDisconnect();
        return true;
      }
      this.lastBackPressMs = now;
      this.showToast('2秒内再次返回将断开 SSH');
      return true;
    }
    if (this.connected && this.vMouseDragLock) {
      this.setVMouseDragLock(false);
      return true;
    }
    if (this.connected && (this.showVoiceBar || this.showQuickTypeBar)) {
      this.cancelVoiceInput();
      this.showQuickTypeBar = false;
      return true;
    }
    if (this.connected && this.kbDockMode > 0) {
      this.kbDockMode = this.kbDockMode === 2 ? 1 : 0;
      this.showKeyboardBar = this.kbDockMode > 0;
      return true;
    }
    if (this.connected && this.showPanel) {
      this.showPanel = false;
      return true;
    }
    if (!this.connected && this.homeTab !== 0) {
      this.homeTab = 0;
      return true;
    }
    if (this.connected) {
      const now = Date.now();
      if (now - this.lastBackPressMs < 2000) {
        this.doDisconnect();
        return true;
      }
      this.lastBackPressMs = now;
      if (!this.showTopBar) {
        this.showTopBar = true;
      }
      this.showToast('2秒内再次返回将断开连接');
      return true;
    }
    return false;
  }

  private registerImeHeightListener(): void {
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      window.getLastWindow(ctx, (err, win) => {
        if (!err && win) {
          try {
            win.on('keyboardHeightChange', (hPx: number) => {
              this.imeHeightVp = hPx > 0 ? this.getUIContext().px2vp(hPx) : 0;
            });
          } catch (_e2) {
            // Ignore if unsupported
          }
        }
      });
    } catch (_e) {
      // Ignore
    }
  }

  private triggerHaptic(): void {
    if (!this.enableHaptics) return;
    try {
      vibrator.startVibration(
        { type: 'preset', effectId: 'haptic.effect.soft', count: 1 },
        { usage: 'touch' },
        () => {}
      );
    } catch (_e) {
      // Ignore if vibrator unavailable
    }
  }

  private clearToastTimer(): void {
    if (this.toastTimer !== -1) {
      clearTimeout(this.toastTimer);
      this.toastTimer = -1;
    }
  }

  private showToast(msg: string, durationMs: number = 2400): void {
    this.toastText = msg;
    this.clearToastTimer();
    this.toastTimer = setTimeout(() => {
      this.toastText = '';
      this.toastTimer = -1;
    }, durationMs);
  }

  private loadPreferences(): void {
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      this.pref = preferences.getPreferencesSync(ctx, { name: PREF_NAME });
      this.host = this.pref.getSync('host', '') as string;
      this.username = this.pref.getSync('username', '') as string;
      this.rememberPassword = this.pref.getSync('rememberPassword', true) as boolean;

      // Migrate legacy plaintext password from Preferences into AssetStore encrypted vault
      const legacyPw = this.pref.getSync('password', '') as string;
      if (legacyPw && this.host.trim() && this.username.trim()) {
        SecureVault.savePassword(this.host, this.username, legacyPw);
        this.pref.deleteSync('password');
        this.pref.flush();
      }
      this.password = this.loadHostPassword(this.host, this.username);

      const savedCodec = this.pref.getSync('codec', 'hevc') as string;
      this.codec = savedCodec === 'avc' ? 'avc' : 'hevc';
      this.renderScale = this.pref.getSync('renderScaleV2', 1.0) as number;
      this.useVirtualDisplay = this.pref.getSync('useVirtualDisplay', true) as boolean;
      this.trackpadMode = this.pref.getSync('trackpadMode', true) as boolean;
      this.readOnly = this.pref.getSync('readOnly', false) as boolean;
      this.keepAspect = this.pref.getSync('keepAspect', true) as boolean;
      this.enablePinchZoom = this.pref.getSync('enablePinchZoom', true) as boolean;
      this.enableHaptics = this.pref.getSync('enableHaptics', true) as boolean;
      this.showStatsHud = this.pref.getSync('showStatsHud', true) as boolean;
      this.trackpadSpeedPct = this.pref.getSync('trackpadSpeedPct', 140) as number;
      this.scrollSpeedPct = this.pref.getSync('scrollSpeedPctV3', 1000) as number;
      this.reverseScroll = this.pref.getSync('reverseScroll', false) as boolean;
      this.enableAudio = this.pref.getSync('enableAudio', true) as boolean;
      this.defaultMuted = this.pref.getSync('defaultMuted', true) as boolean;
      this.audioMuted = this.defaultMuted;
      this.enableUdpLog = this.pref.getSync('enableUdpLog', false) as boolean;

      const rawRecent = this.pref.getSync('recentHosts', '[]') as string;
      try {
        const parsed = JSON.parse(rawRecent) as HostProfile[];
        if (Array.isArray(parsed)) {
          this.recentHosts = parsed.slice(0, 12);
        }
      } catch (_e2) {
        this.recentHosts = [];
      }
      const rawSsh = this.pref.getSync('sshHosts', '[]') as string;
      try {
        const parsedSsh = JSON.parse(rawSsh) as SshHostProfile[];
        if (Array.isArray(parsedSsh)) {
          this.sshHosts = parsedSsh.slice(0, 20);
        }
      } catch (_e3) {
        this.sshHosts = [];
      }
      const rawRdp = this.pref.getSync('rdpHosts', '[]') as string;
      try {
        const parsedRdp = JSON.parse(rawRdp) as RdpHostProfile[];
        if (Array.isArray(parsedRdp)) {
          this.rdpHosts = parsedRdp.slice(0, 20);
        }
      } catch (_e4) {
        this.rdpHosts = [];
      }
      this.sshFontSize = this.pref.getSync('sshFontSize', 13) as number;

      // 兼容旧版本：若已有 host/username 但列表为空，自动迁移为第一条主机卡片
      if (this.recentHosts.length === 0 && this.host.trim() && this.username.trim()) {
        this.recentHosts = [{
          alias: this.username.trim(),
          host: this.host.trim(),
          username: this.username.trim(),
          useVirtualDisplay: this.useVirtualDisplay,
          codec: this.codec,
          renderScale: this.renderScale
        }];
      }
    } catch (_e) {
      // Ignore if preferences unavailable
    }
  }

  private saveHostPassword(host: string, username: string, password: string): void {
    const legacyKey = `pw_fb_${username.trim()}@${host.trim()}`;
    // Always purge any legacy plaintext fallback key from Preferences
    if (this.pref) {
      try {
        this.pref.deleteSync(legacyKey);
        this.pref.flush();
      } catch (_e) {}
    }
    if (!this.rememberPassword || !password) {
      SecureVault.deletePassword(host, username);
      return;
    }
    const saved = SecureVault.savePassword(host, username, password);
    if (!saved) {
      this.showToast('系统加密保险箱写入失败，密码未保存');
    }
  }

  private loadHostPassword(host: string, username: string): string {
    if (!this.rememberPassword || !host.trim() || !username.trim()) return '';
    // Migrate & erase any legacy plaintext fallback if present
    const legacyKey = `pw_fb_${username.trim()}@${host.trim()}`;
    if (this.pref) {
      try {
        const legacyPw = this.pref.getSync(legacyKey, '') as string;
        if (legacyPw) {
          if (SecureVault.savePassword(host, username, legacyPw)) {
            this.pref.deleteSync(legacyKey);
            this.pref.flush();
          }
        }
      } catch (_e) {}
    }
    return SecureVault.loadPassword(host, username);
  }

  private deleteHostPassword(host: string, username: string): void {
    SecureVault.deletePassword(host, username);
    if (this.pref && host.trim() && username.trim()) {
      try {
        this.pref.deleteSync(`pw_fb_${username.trim()}@${host.trim()}`);
        this.pref.flush();
      } catch (_e) {}
    }
  }

  private savePreferences(): void {
    if (this.host.trim() && this.username.trim() && this.password.length > 0) {
      this.saveHostPassword(this.host, this.username, this.password);
    }
    if (!this.pref) return;
    try {
      this.pref.putSync('host', this.host.trim());
      this.pref.putSync('username', this.username.trim());
      this.pref.putSync('rememberPassword', this.rememberPassword);
      this.pref.putSync('codec', this.codec);
      this.pref.putSync('renderScaleV2', this.renderScale);
      this.pref.putSync('useVirtualDisplay', this.useVirtualDisplay);
      this.pref.putSync('trackpadMode', this.trackpadMode);
      this.pref.putSync('readOnly', this.readOnly);
      this.pref.putSync('keepAspect', this.keepAspect);
      this.pref.putSync('enablePinchZoom', this.enablePinchZoom);
      this.pref.putSync('enableHaptics', this.enableHaptics);
      this.pref.putSync('showStatsHud', this.showStatsHud);
      this.pref.putSync('trackpadSpeedPct', this.trackpadSpeedPct);
      this.pref.putSync('scrollSpeedPctV3', this.scrollSpeedPct);
      this.pref.putSync('reverseScroll', this.reverseScroll);
      this.pref.putSync('enableAudio', this.enableAudio);
      this.pref.putSync('defaultMuted', this.defaultMuted);
      this.pref.putSync('enableUdpLog', this.enableUdpLog);
      this.pref.putSync('recentHosts', JSON.stringify(this.recentHosts));
      this.pref.putSync('rdpHosts', JSON.stringify(this.rdpHosts));
      this.pref.putSync('sshHosts', JSON.stringify(this.sshHosts));
      this.pref.putSync('sshFontSize', this.sshFontSize);
      this.pref.flush();
    } catch (_e) {
      // Ignore flush errors
    }
  }

  private recordRecentHost(h: string, u: string, alias?: string): void {
    const cleanH = h.trim();
    const cleanU = u.trim();
    if (!cleanH || !cleanU) return;
    let existingAlias = alias ? alias.trim() : '';
    if (!existingAlias) {
      for (let i = 0; i < this.recentHosts.length; i++) {
        const it = this.recentHosts[i];
        if (it.host === cleanH && it.username === cleanU && it.alias) {
          existingAlias = it.alias;
          break;
        }
      }
    }
    const filtered: HostProfile[] = [];
    filtered.push({
      alias: existingAlias || cleanU,
      host: cleanH,
      username: cleanU,
      useVirtualDisplay: this.useVirtualDisplay,
      codec: this.codec,
      renderScale: this.renderScale
    });
    for (let i = 0; i < this.recentHosts.length; i++) {
      const item = this.recentHosts[i];
      if (item.host !== cleanH || item.username !== cleanU) {
        filtered.push(item);
      }
      if (filtered.length >= 12) break;
    }
    this.recentHosts = filtered;
  }

  private selectHostProfile(item: HostProfile): void {
    this.host = item.host;
    this.username = item.username;
    if (item.useVirtualDisplay !== undefined) this.useVirtualDisplay = item.useVirtualDisplay;
    if (item.codec !== undefined) this.codec = item.codec;
    if (item.renderScale !== undefined) this.renderScale = item.renderScale;
    this.password = this.loadHostPassword(item.host, item.username);
  }

  private quickConnectProfile(item: HostProfile): void {
    this.selectHostProfile(item);
    if (!this.password && this.rememberPassword) {
      // 如果未保存密码，打开编辑弹窗方便用户填入密码
      const idx = this.findHostIndex(item);
      this.openEditHostModal(idx, item);
      this.showToast('请先输入该主机的登录密码');
      return;
    }
    this.doConnect();
  }

  private findHostIndex(item: HostProfile): number {
    for (let i = 0; i < this.recentHosts.length; i++) {
      if (this.recentHosts[i].host === item.host && this.recentHosts[i].username === item.username) {
        return i;
      }
    }
    return -1;
  }

  private openAddHostModal(prefillName?: string, prefillIp?: string, proto?: 'screen' | 'rdp' | 'ssh'): void {
    this.editingHostIndex = -1;
    this.formProtocol = proto ? proto : 'screen';
    this.formAlias = prefillName ? prefillName : '';
    this.formHost = prefillIp ? prefillIp : '';
    this.formPort = this.formProtocol === 'rdp' ? '3389' : '22';
    this.formDomain = '';
    this.formUsername = this.username;
    this.formPassword = '';
    this.formUseVirtual = this.useVirtualDisplay;
    this.showHostModal = true;
  }

  private openEditHostModal(index: number, item: HostProfile): void {
    this.editingHostIndex = index;
    this.formProtocol = 'screen';
    this.formAlias = item.alias ? item.alias : item.username;
    this.formHost = item.host;
    this.formPort = '22';
    this.formDomain = '';
    this.formUsername = item.username;
    this.formPassword = this.loadHostPassword(item.host, item.username);
    this.formUseVirtual = item.useVirtualDisplay !== undefined ? item.useVirtualDisplay : this.useVirtualDisplay;
    this.showHostModal = true;
  }

  private rdpPwKey(host: string, port: number): string {
    return `rdp_${host.trim()}:${port}`;
  }

  private findRdpHostIndex(item: RdpHostProfile): number {
    for (let i = 0; i < this.rdpHosts.length; i++) {
      const r = this.rdpHosts[i];
      if (r.host === item.host && r.port === item.port && r.username === item.username) {
        return i;
      }
    }
    return -1;
  }

  private openEditRdpModal(index: number, item: RdpHostProfile): void {
    this.editingHostIndex = index;
    this.formProtocol = 'rdp';
    this.formAlias = item.alias ? item.alias : item.username;
    this.formHost = item.host;
    this.formPort = `${item.port}`;
    this.formDomain = item.domain ? item.domain : '';
    this.formUsername = item.username;
    this.formPassword = this.loadHostPassword(this.rdpPwKey(item.host, item.port), item.username);
    this.showHostModal = true;
  }

  private filteredRdpHosts(): RdpHostProfile[] {
    const q = this.searchQuery.trim().toLowerCase();
    if (!q) return this.rdpHosts;
    const out: RdpHostProfile[] = [];
    for (let i = 0; i < this.rdpHosts.length; i++) {
      const r = this.rdpHosts[i];
      const alias = (r.alias || '').toLowerCase();
      if (alias.indexOf(q) >= 0 || r.host.toLowerCase().indexOf(q) >= 0 || r.username.toLowerCase().indexOf(q) >= 0) {
        out.push(r);
      }
    }
    return out;
  }

  private quickConnectRdp(item: RdpHostProfile): void {
    const pw = this.loadHostPassword(this.rdpPwKey(item.host, item.port), item.username);
    if (!pw && this.rememberPassword) {
      this.openEditRdpModal(this.findRdpHostIndex(item), item);
      this.showToast('请先输入该 Windows 主机的登录密码');
      return;
    }
    this.doRdpConnect(item, pw);
  }

  private doRdpConnect(item: RdpHostProfile, password: string, isAutoRetry: boolean = false): void {
    this.clearReconnectTimer();
    if (!isAutoRetry) {
      this.reconnectAttempts = 0;
      this.isAutoReconnecting = false;
    }
    this.stopLanScan();
    if (this.screenW > 0 && this.screenH > 0) {
      this.videoAspect = this.screenW / this.screenH;
    }
    this.activeSessionKind = 'rdp';
    this.sshActive = false;
    this.showSwitcher = false;
    this.lastRdpProfile = item;
    this.lastRdpPassword = password;
    this.activeRdpHostKey = `${item.username.trim()}@${item.host.trim()}:${item.port}`;
    const shareDir = this.getRdpShareDir();
    const ok = macshare.connectRdp(
      item.host.trim(),
      item.port,
      item.username.trim(),
      password,
      item.domain ? item.domain.trim() : '',
      0,
      0,
      item.fingerprint ? item.fingerprint : '',
      shareDir
    );
    if (ok) {
      this.connected = true;
      this.shouldAutoReconnect = true;
      this.showPanel = false;
      this.zoomScale = 1.0;
      this.panX = 0;
      this.panY = 0;
      this.statsText = `正在连接 RDP ${item.host}:${item.port}...`;
      this.startPolling();
      this.startInboxPolling();
    } else {
      this.showToast('启动 Windows RDP 连接失败');
    }
  }

  private pinRdpFingerprint(fp: string): void {
    if (!fp || !this.activeRdpHostKey) return;
    let changed = false;
    const nextList: RdpHostProfile[] = [];
    for (let i = 0; i < this.rdpHosts.length; i++) {
      const r = this.rdpHosts[i];
      const key = `${r.username.trim()}@${r.host.trim()}:${r.port}`;
      if (key === this.activeRdpHostKey && !r.fingerprint) {
        nextList.push({
          alias: r.alias,
          host: r.host,
          port: r.port,
          username: r.username,
          domain: r.domain,
          fingerprint: fp
        });
        changed = true;
      } else {
        nextList.push(r);
      }
    }
    if (changed) {
      this.rdpHosts = nextList;
      this.savePreferences();
    }
  }

  private pinSshFingerprint(fp: string): void {
    if (!fp || !this.activeSshHostKey) return;
    let changed = false;
    const nextList: SshHostProfile[] = [];
    for (let i = 0; i < this.sshHosts.length; i++) {
      const s = this.sshHosts[i];
      const key = `${s.username.trim()}@${s.host.trim()}:${s.port}`;
      if (key === this.activeSshHostKey && !s.fingerprint) {
        nextList.push({
          alias: s.alias,
          host: s.host,
          port: s.port,
          username: s.username,
          fingerprint: fp
        });
        changed = true;
      } else {
        nextList.push(s);
      }
    }
    if (changed) {
      this.sshHosts = nextList;
      this.savePreferences();
    }
  }

  private resetEditingHostFingerprint(): void {
    if (this.editingHostIndex < 0) return;
    if (this.formProtocol === 'rdp' && this.editingHostIndex < this.rdpHosts.length) {
      const nextList = this.rdpHosts.slice();
      const old = nextList[this.editingHostIndex];
      nextList[this.editingHostIndex] = {
        alias: old.alias, host: old.host, port: old.port, username: old.username, domain: old.domain
      };
      this.rdpHosts = nextList;
      this.savePreferences();
      this.showToast('已重置该 Windows 主机证书指纹');
    } else if (this.formProtocol === 'ssh' && this.editingHostIndex < this.sshHosts.length) {
      const nextList = this.sshHosts.slice();
      const old = nextList[this.editingHostIndex];
      nextList[this.editingHostIndex] = {
        alias: old.alias, host: old.host, port: old.port, username: old.username
      };
      this.sshHosts = nextList;
      this.savePreferences();
      this.showToast('已重置该 SSH 主机密钥指纹');
    }
  }

  private sshPwKey(host: string, port: number): string {
    return `ssh_${host.trim()}:${port}`;
  }

  private findSshHostIndex(item: SshHostProfile): number {
    for (let i = 0; i < this.sshHosts.length; i++) {
      const s = this.sshHosts[i];
      if (s.host === item.host && s.port === item.port && s.username === item.username) {
        return i;
      }
    }
    return -1;
  }

  private openEditSshModal(index: number, item: SshHostProfile): void {
    this.editingHostIndex = index;
    this.formProtocol = 'ssh';
    this.formAlias = item.alias ? item.alias : item.username;
    this.formHost = item.host;
    this.formPort = `${item.port}`;
    this.formUsername = item.username;
    this.formPassword = this.loadHostPassword(this.sshPwKey(item.host, item.port), item.username);
    this.showHostModal = true;
  }

  private saveHostFromModal(connectNow: boolean): void {
    const cleanHost = this.formHost.trim();
    const cleanUser = this.formUsername.trim();
    if (!cleanHost || !cleanUser) {
      this.showToast('请填写主机地址和用户名');
      return;
    }
    const cleanAlias = this.formAlias.trim() || cleanUser;

    if (this.formProtocol === 'rdp') {
      const parsedPort = parseInt(this.formPort.trim(), 10);
      const port = (!isNaN(parsedPort) && parsedPort > 0 && parsedPort <= 65535) ? parsedPort : 3389;
      let preservedFp: string | undefined = undefined;
      if (this.editingHostIndex >= 0 && this.editingHostIndex < this.rdpHosts.length) {
        const old = this.rdpHosts[this.editingHostIndex];
        if (old.host === cleanHost && old.port === port) {
          preservedFp = old.fingerprint;
        }
      }
      const newRdp: RdpHostProfile = {
        alias: cleanAlias,
        host: cleanHost,
        port: port,
        username: cleanUser,
        domain: this.formDomain.trim(),
        fingerprint: preservedFp
      };
      const nextRdp: RdpHostProfile[] = [];
      if (this.editingHostIndex >= 0 && this.editingHostIndex < this.rdpHosts.length) {
        const old = this.rdpHosts[this.editingHostIndex];
        if (old.host !== cleanHost || old.port !== port || old.username !== cleanUser) {
          this.deleteHostPassword(this.rdpPwKey(old.host, old.port), old.username);
        }
        for (let i = 0; i < this.rdpHosts.length; i++) {
          if (i === this.editingHostIndex) {
            nextRdp.push(newRdp);
          } else if (this.rdpHosts[i].host !== cleanHost || this.rdpHosts[i].port !== port || this.rdpHosts[i].username !== cleanUser) {
            nextRdp.push(this.rdpHosts[i]);
          }
        }
      } else {
        nextRdp.push(newRdp);
        for (let i = 0; i < this.rdpHosts.length; i++) {
          if (this.rdpHosts[i].host !== cleanHost || this.rdpHosts[i].port !== port || this.rdpHosts[i].username !== cleanUser) {
            nextRdp.push(this.rdpHosts[i]);
          }
        }
      }
      this.rdpHosts = nextRdp.slice(0, 20);
      this.saveHostPassword(this.rdpPwKey(cleanHost, port), cleanUser, this.formPassword);
      this.savePreferences();
      this.showHostModal = false;
      if (connectNow) {
        this.doRdpConnect(newRdp, this.formPassword);
      } else {
        this.showToast('Windows RDP 主机已保存');
      }
      return;
    }

    if (this.formProtocol === 'ssh') {
      const parsedPort = parseInt(this.formPort.trim(), 10);
      const port = (!isNaN(parsedPort) && parsedPort > 0 && parsedPort <= 65535) ? parsedPort : 22;
      let preservedFp: string | undefined = undefined;
      if (this.editingHostIndex >= 0 && this.editingHostIndex < this.sshHosts.length) {
        const old = this.sshHosts[this.editingHostIndex];
        if (old.host === cleanHost && old.port === port) {
          preservedFp = old.fingerprint;
        }
      }
      const newSsh: SshHostProfile = {
        alias: cleanAlias,
        host: cleanHost,
        port: port,
        username: cleanUser,
        fingerprint: preservedFp
      };
      const nextSsh: SshHostProfile[] = [];
      if (this.editingHostIndex >= 0 && this.editingHostIndex < this.sshHosts.length) {
        const old = this.sshHosts[this.editingHostIndex];
        if (old.host !== cleanHost || old.port !== port || old.username !== cleanUser) {
          this.deleteHostPassword(this.sshPwKey(old.host, old.port), old.username);
        }
        for (let i = 0; i < this.sshHosts.length; i++) {
          if (i === this.editingHostIndex) {
            nextSsh.push(newSsh);
          } else if (this.sshHosts[i].host !== cleanHost || this.sshHosts[i].port !== port || this.sshHosts[i].username !== cleanUser) {
            nextSsh.push(this.sshHosts[i]);
          }
        }
      } else {
        nextSsh.push(newSsh);
        for (let i = 0; i < this.sshHosts.length; i++) {
          if (this.sshHosts[i].host !== cleanHost || this.sshHosts[i].port !== port || this.sshHosts[i].username !== cleanUser) {
            nextSsh.push(this.sshHosts[i]);
          }
        }
      }
      this.sshHosts = nextSsh.slice(0, 20);
      this.saveHostPassword(this.sshPwKey(cleanHost, port), cleanUser, this.formPassword);
      this.savePreferences();
      this.showHostModal = false;
      if (connectNow) {
        this.doSshConnect(newSsh, this.formPassword);
      } else {
        this.showToast('SSH 主机已保存');
      }
      return;
    }

    this.host = cleanHost;
    this.username = cleanUser;
    this.password = this.formPassword;
    this.useVirtualDisplay = this.formUseVirtual;

    const newProfile: HostProfile = {
      alias: cleanAlias,
      host: cleanHost,
      username: cleanUser,
      useVirtualDisplay: this.formUseVirtual,
      codec: this.codec,
      renderScale: this.renderScale
    };

    const nextList: HostProfile[] = [];
    if (this.editingHostIndex >= 0 && this.editingHostIndex < this.recentHosts.length) {
      const old = this.recentHosts[this.editingHostIndex];
      if (old.host !== cleanHost || old.username !== cleanUser) {
        this.deleteHostPassword(old.host, old.username);
      }
      for (let i = 0; i < this.recentHosts.length; i++) {
        if (i === this.editingHostIndex) {
          nextList.push(newProfile);
        } else if (this.recentHosts[i].host !== cleanHost || this.recentHosts[i].username !== cleanUser) {
          nextList.push(this.recentHosts[i]);
        }
      }
    } else {
      nextList.push(newProfile);
      for (let i = 0; i < this.recentHosts.length; i++) {
        if (this.recentHosts[i].host !== cleanHost || this.recentHosts[i].username !== cleanUser) {
          nextList.push(this.recentHosts[i]);
        }
      }
    }
    this.recentHosts = nextList.slice(0, 12);
    this.savePreferences();
    this.showHostModal = false;
    if (connectNow) {
      this.doConnect();
    } else {
      this.showToast('主机已保存');
    }
  }

  private deleteEditingHost(): void {
    if (this.formProtocol === 'rdp') {
      if (this.editingHostIndex < 0 || this.editingHostIndex >= this.rdpHosts.length) {
        this.showHostModal = false;
        return;
      }
      const target = this.rdpHosts[this.editingHostIndex];
      this.deleteHostPassword(this.rdpPwKey(target.host, target.port), target.username);
      const nextRdp: RdpHostProfile[] = [];
      for (let i = 0; i < this.rdpHosts.length; i++) {
        if (i !== this.editingHostIndex) nextRdp.push(this.rdpHosts[i]);
      }
      this.rdpHosts = nextRdp;
      this.savePreferences();
      this.showHostModal = false;
      this.showToast('已删除 Windows RDP 主机');
      return;
    }

    if (this.formProtocol === 'ssh') {
      if (this.editingHostIndex < 0 || this.editingHostIndex >= this.sshHosts.length) {
        this.showHostModal = false;
        return;
      }
      const target = this.sshHosts[this.editingHostIndex];
      this.deleteHostPassword(this.sshPwKey(target.host, target.port), target.username);
      const nextSsh: SshHostProfile[] = [];
      for (let i = 0; i < this.sshHosts.length; i++) {
        if (i !== this.editingHostIndex) nextSsh.push(this.sshHosts[i]);
      }
      this.sshHosts = nextSsh;
      this.savePreferences();
      this.showHostModal = false;
      this.showToast('已删除 SSH 主机');
      return;
    }

    if (this.editingHostIndex < 0 || this.editingHostIndex >= this.recentHosts.length) {
      this.showHostModal = false;
      return;
    }
    const target = this.recentHosts[this.editingHostIndex];
    this.deleteHostPassword(target.host, target.username);
    const nextList: HostProfile[] = [];
    for (let i = 0; i < this.recentHosts.length; i++) {
      if (i !== this.editingHostIndex) {
        nextList.push(this.recentHosts[i]);
      }
    }
    this.recentHosts = nextList;
    if (this.host.trim() === target.host && this.username.trim() === target.username) {
      this.host = '';
      this.username = '';
      this.password = '';
    }
    this.savePreferences();
    this.showHostModal = false;
    this.showToast('已删除主机');
  }

  private filteredSshHosts(): SshHostProfile[] {
    const q = this.searchQuery.trim().toLowerCase();
    if (!q) return this.sshHosts;
    const out: SshHostProfile[] = [];
    for (let i = 0; i < this.sshHosts.length; i++) {
      const s = this.sshHosts[i];
      const alias = (s.alias || '').toLowerCase();
      if (alias.indexOf(q) >= 0 || s.host.toLowerCase().indexOf(q) >= 0 || s.username.toLowerCase().indexOf(q) >= 0) {
        out.push(s);
      }
    }
    return out;
  }

  private quickConnectSsh(item: SshHostProfile): void {
    const pw = this.loadHostPassword(this.sshPwKey(item.host, item.port), item.username);
    if (!pw && this.rememberPassword) {
      this.openEditSshModal(this.findSshHostIndex(item), item);
      this.showToast('请先输入该 SSH 主机的登录密码');
      return;
    }
    this.doSshConnect(item, pw);
  }

  private calcSshCols(): number {
    const approxCharW = this.sshFontSize * 0.62;
    const cols = Math.floor((this.screenW - 24) / Math.max(6, approxCharW));
    return Math.max(40, Math.min(180, cols));
  }

  private calcSshRows(): number {
    const approxLineH = this.sshFontSize * 1.45;
    const rows = Math.floor((this.screenH - 220) / Math.max(12, approxLineH));
    return Math.max(16, Math.min(80, rows));
  }

  private doSshConnect(item: SshHostProfile, password: string): void {
    this.stopLanScan();
    this.stopSshPolling();
    this.activeSshHostKey = `${item.username.trim()}@${item.host.trim()}:${item.port}`;
    this.lastSshProfile = item;
    this.lastSshPassword = password;
    this.sshTitle = `${item.username}@${item.host}:${item.port}`;
    this.sshStateText = '正在连接...';
    this.sshOutput = `正在连接 ${item.username}@${item.host}:${item.port} ...\n`;
    this.sshInput = '';
    this.sshConnected = false;
    this.sshActive = true;
    const cols = this.calcSshCols();
    const rows = this.calcSshRows();
    macshare.sshConnect(
      item.host, item.port, item.username, password, cols, rows,
      item.fingerprint ? item.fingerprint : ''
    );
    this.startSshPolling();
  }

  private doSshDisconnect(): void {
    this.stopSshPolling();
    macshare.sshDisconnect();
    this.sshConnected = false;
    this.sshActive = false;
    this.sshStateText = '';
    this.sshInput = '';
  }

  private startSshPolling(): void {
    this.stopSshPolling();
    this.sshPollTimer = setInterval(() => {
      const chunk = macshare.sshPollOutput();
      if (chunk && chunk.length > 0) {
        this.applyTerminalOutput(chunk);
      }
      const st: SshStatus = macshare.sshGetStatus();
      if (this.sshConnected !== st.connected) {
        this.sshConnected = st.connected;
      }
      if (st.connected) {
        if (st.hostFingerprint) {
          this.pinSshFingerprint(st.hostFingerprint);
        }
        if (this.sshStateText !== '已连接') {
          this.sshStateText = '已连接';
        }
      } else if (st.running) {
        if (this.sshStateText !== st.state) {
          this.sshStateText = st.state;
        }
      } else {
        const nextText = st.lastError ? st.lastError : st.state;
        if (this.sshStateText !== nextText) {
          this.sshStateText = nextText;
        }
        if (st.lastError && this.sshOutput.indexOf(st.lastError) < 0) {
          this.sshOutput += `\n[${st.lastError}]\n`;
          this.scrollSshBottom();
        }
        this.stopSshPolling();
      }
    }, 80);
  }

  private stopSshPolling(): void {
    if (this.sshPollTimer !== -1) {
      clearInterval(this.sshPollTimer);
      this.sshPollTimer = -1;
    }
  }

  private scrollSshBottom(): void {
    try {
      this.sshScroller.scrollEdge(Edge.Bottom);
    } catch (_e) {
      // Ignore
    }
  }

  // 轻量 ANSI 终端控制序列清洗与退格/清屏处理
  private applyTerminalOutput(raw: string): void {
    // 检测清屏序列 \x1b[2J 或 \x1b[H\x1b[J
    const clearIdx = raw.lastIndexOf('\x1b[2J');
    let src = raw;
    let cur = this.sshOutput;
    if (clearIdx >= 0) {
      cur = '';
      src = raw.slice(clearIdx + 4);
    }

    // 剥离 OSC (\x1b]...\x07 或 \x1b]...\x1b\\) 和 CSI (\x1b[...字母) 及单字符 ESC 序列
    let cleaned = '';
    let i = 0;
    while (i < src.length) {
      const code = src.charCodeAt(i);
      if (code === 0x1B) {
        if (i + 1 < src.length && src[i + 1] === '[') {
          i += 2;
          while (i < src.length) {
            const c = src.charCodeAt(i);
            i++;
            if (c >= 0x40 && c <= 0x7E) break;
          }
          continue;
        } else if (i + 1 < src.length && src[i + 1] === ']') {
          i += 2;
          while (i < src.length) {
            const c = src.charCodeAt(i);
            if (c === 0x07) { i++; break; }
            if (c === 0x1B && i + 1 < src.length && src[i + 1] === '\\') { i += 2; break; }
            i++;
          }
          continue;
        } else if (i + 1 < src.length && (src[i + 1] === '(' || src[i + 1] === ')')) {
          i += 3;
          continue;
        } else {
          i += 2;
          continue;
        }
      }
      if (code === 0x07) { // BEL
        i++;
        continue;
      }
      if (code === 0x0D) { // CR
        if (i + 1 < src.length && src[i + 1] === '\n') {
          cleaned += '\n';
          i += 2;
        } else {
          i++;
        }
        continue;
      }
      if (code === 0x08) { // Backspace
        if (cleaned.length > 0) {
          cleaned = cleaned.slice(0, cleaned.length - 1);
        } else if (cur.length > 0 && cur[cur.length - 1] !== '\n') {
          cur = cur.slice(0, cur.length - 1);
        }
        i++;
        continue;
      }
      cleaned += src[i];
      i++;
    }

    let next = cur + cleaned;
    if (next.length > 32000) {
      next = next.slice(next.length - 32000);
    }
    this.sshOutput = next;
    this.scrollSshBottom();
  }

  private sendSshCommandLine(): void {
    if (!this.sshConnected) {
      this.showToast('SSH 未连接');
      return;
    }
    const line = this.sshInput;
    this.sshInput = '';
    macshare.sshSend(line + '\r');
  }

  private sendSshSeq(seq: string): void {
    if (!this.sshConnected) return;
    this.triggerHaptic();
    macshare.sshSend(seq);
  }

  private pasteToSsh(): void {
    if (!this.sshConnected) return;
    try {
      const pb = pasteboard.getSystemPasteboard();
      const data = pb.getDataSync();
      const txt = data ? data.getPrimaryText() : '';
      if (txt && txt.length > 0) {
        macshare.sshSend(txt);
        this.showToast(`已粘贴到终端 (${txt.length}字)`);
      } else {
        this.showToast('手机剪贴板为空');
      }
    } catch (_e) {
      this.showToast('读取剪贴板失败');
    }
  }

  private copySshOutput(): void {
    if (!this.sshOutput) {
      this.showToast('终端内容为空');
      return;
    }
    try {
      const pbData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.sshOutput);
      pasteboard.getSystemPasteboard().setDataSync(pbData);
      this.showToast('已复制终端输出到剪贴板');
    } catch (_e) {
      this.showToast('复制失败');
    }
  }

  private filteredHosts(): HostProfile[] {
    const q = this.searchQuery.trim().toLowerCase();
    if (!q) return this.recentHosts;
    const out: HostProfile[] = [];
    for (let i = 0; i < this.recentHosts.length; i++) {
      const h = this.recentHosts[i];
      const alias = (h.alias || '').toLowerCase();
      if (alias.indexOf(q) >= 0 || h.host.toLowerCase().indexOf(q) >= 0 || h.username.toLowerCase().indexOf(q) >= 0) {
        out.push(h);
      }
    }
    return out;
  }

  private filteredDiscovered(): DiscoveredMac[] {
    const q = this.searchQuery.trim().toLowerCase();
    if (!q) return this.discoveredMacs;
    const out: DiscoveredMac[] = [];
    for (let i = 0; i < this.discoveredMacs.length; i++) {
      const m = this.discoveredMacs[i];
      if (m.name.toLowerCase().indexOf(q) >= 0 || m.ip.toLowerCase().indexOf(q) >= 0) {
        out.push(m);
      }
    }
    return out;
  }

  private startLanScan(): void {
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    this.stopLanScan();
    this.discoveredMacs = [];
    this.scanningLan = true;
    try {
      this.mdnsSvc = mdns.createDiscoveryService(ctx, '_rfb._tcp');
      this.mdnsSvc.on('serviceFound', (info: mdns.LocalServiceInfo) => {
        mdns.resolveLocalService(ctx, info).then((resolved: mdns.LocalServiceInfo) => {
          const ip = resolved.host && resolved.host.address ? resolved.host.address : '';
          const name = resolved.serviceName ? resolved.serviceName : ip;
          if (!ip || ip.indexOf(':') >= 0) return; // Prefer IPv4
          let exists = false;
          for (let i = 0; i < this.discoveredMacs.length; i++) {
            if (this.discoveredMacs[i].ip === ip) { exists = true; break; }
          }
          if (!exists) {
            const nextList: DiscoveredMac[] = this.discoveredMacs.slice();
            nextList.push({ name: name, ip: ip });
            this.discoveredMacs = nextList;
          }
        }).catch(() => {});
      });
      this.mdnsSvc.startSearchingMDNS();
      this.scanStopTimer = setTimeout(() => {
        this.stopLanScan();
      }, 6000);
    } catch (_e) {
      this.scanningLan = false;
      this.showToast('当前设备不支持局域网扫描');
    }
  }

  private stopLanScan(): void {
    if (this.scanStopTimer !== -1) {
      clearTimeout(this.scanStopTimer);
      this.scanStopTimer = -1;
    }
    if (this.mdnsSvc) {
      try {
        this.mdnsSvc.stopSearchingMDNS();
        this.mdnsSvc.off('serviceFound');
      } catch (_e) {
        // Ignore
      }
      this.mdnsSvc = null;
    }
    this.scanningLan = false;
  }

  private clamp01(v: number): number {
    if (v < 0) return 0;
    if (v > 1) return 1;
    return v;
  }

  private clampZoom(z: number): number {
    if (z < 1.0) return 1.0;
    if (z > 3.0) return 3.0;
    return z;
  }

  private clampPan(): void {
    if (this.zoomScale <= 1.01) {
      this.panX = 0;
      this.panY = 0;
      return;
    }
    const maxPanX = (this.areaW * (this.zoomScale - 1.0)) * 0.5;
    const maxPanY = (this.areaH * (this.zoomScale - 1.0)) * 0.5;
    if (this.panX > maxPanX) this.panX = maxPanX;
    if (this.panX < -maxPanX) this.panX = -maxPanX;
    if (this.panY > maxPanY) this.panY = maxPanY;
    if (this.panY < -maxPanY) this.panY = -maxPanY;
  }

  private cycleZoom(): void {
    if (this.zoomScale < 1.2) {
      this.zoomScale = 1.25;
    } else if (this.zoomScale < 1.45) {
      this.zoomScale = 1.5;
    } else if (this.zoomScale < 1.95) {
      this.zoomScale = 2.0;
    } else {
      this.zoomScale = 1.0;
    }
    this.clampPan();
  }

  private mapScreenToNormalized(px: number, py: number): [number, number] {
    const cx = this.videoX + this.areaW * 0.5;
    const cy = this.videoY + this.areaH * 0.5;
    const unzoomedX = (px - cx - this.panX) / this.zoomScale + cx;
    const unzoomedY = (py - cy - this.panY) / this.zoomScale + cy;
    return [
      this.clamp01((unzoomedX - this.videoX) / this.areaW),
      this.clamp01((unzoomedY - this.videoY) / this.areaH)
    ];
  }

  private clearLongPressTimer(): void {
    if (this.longPressTimer !== -1) {
      clearTimeout(this.longPressTimer);
      this.longPressTimer = -1;
    }
  }

  private touchDistance(t0: TouchObject, t1: TouchObject): number {
    const dx = t1.x - t0.x;
    const dy = t1.y - t0.y;
    return Math.sqrt(dx * dx + dy * dy);
  }

  private emitScroll(sx: number, sy: number): void {
    if (this.readOnly) return;
    const dir = this.reverseScroll ? -1 : 1;
    const clampTick = (v: number): number => Math.max(-24, Math.min(24, v));
    macshare.sendScroll(this.cursorX, this.cursorY, clampTick(sx * dir), clampTick(sy * dir));
  }

  private scrollStepVp(): number {
    const pct = Math.max(50, Math.min(2000, this.scrollSpeedPct));
    return 1000.0 / pct;
  }

  private handleDirectTouch(e: TouchEvent, touches: Array<TouchObject>, nPts: number, primary: TouchObject): void {
    const now = Date.now();
    const px = primary.x;
    const py = primary.y;

    if (e.type === TouchType.Down) {
      if (!this.touchActive) {
        this.touchActive = true;
        this.touchMoved = false;
        this.longPressFired = false;
        this.directButtonDown = false;
        this.pinchActive = false;
        this.maxTouchPoints = Math.max(1, nPts);
        this.downX = this.lastX = px;
        this.downY = this.lastY = py;
        this.scrollAccumX = 0;
        this.scrollAccumY = 0;
        this.downTimeMs = now;

        if (!this.readOnly) {
          const norm = this.mapScreenToNormalized(px, py);
          this.cursorX = norm[0];
          this.cursorY = norm[1];

          if (nPts === 1) {
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
            this.clearLongPressTimer();
            this.longPressTimer = setTimeout(() => {
              this.longPressTimer = -1;
              if (this.touchActive && !this.touchMoved && this.maxTouchPoints === 1 && !this.readOnly) {
                this.longPressFired = true;
                this.triggerHaptic();
                macshare.clickAtCursor(2);
              }
            }, 450);
          }
        }
      } else if (nPts >= 2) {
        this.clearLongPressTimer();
        this.maxTouchPoints = Math.max(this.maxTouchPoints, nPts);
        if (this.directButtonDown) {
          this.directButtonDown = false;
          macshare.sendPointer(this.cursorX, this.cursorY, 0);
        }
        this.lastX = px;
        this.lastY = py;
        if (touches.length >= 2) {
          this.pinchStartDist = this.touchDistance(touches[0], touches[1]);
          this.pinchStartZoom = this.zoomScale;
        }
      }
    } else if (e.type === TouchType.Move) {
      if (!this.touchActive) return;
      if (nPts > this.maxTouchPoints) this.maxTouchPoints = nPts;
      const dx = px - this.lastX;
      const dy = py - this.lastY;
      this.lastX = px;
      this.lastY = py;

      if (Math.abs(px - this.downX) > 8 || Math.abs(py - this.downY) > 8) {
        this.touchMoved = true;
        this.clearLongPressTimer();
      }

      if (nPts >= 2 && touches.length >= 2) {
        const dist = this.touchDistance(touches[0], touches[1]);
        if (this.enablePinchZoom && this.pinchStartDist > 20 && Math.abs(dist - this.pinchStartDist) > 24) {
          this.pinchActive = true;
        }
        if (this.pinchActive && this.pinchStartDist > 20) {
          this.zoomScale = this.clampZoom(this.pinchStartZoom * (dist / this.pinchStartDist));
          this.panX += dx;
          this.panY += dy;
          this.clampPan();
        } else if (this.zoomScale > 1.05) {
          this.panX += dx;
          this.panY += dy;
          this.clampPan();
        } else if (!this.readOnly) {
          this.scrollAccumX += dx;
          this.scrollAccumY += dy;
          const step = this.scrollStepVp();
          let sx = 0;
          let sy = 0;
          while (this.scrollAccumY >= step) { sy += 1; this.scrollAccumY -= step; }
          while (this.scrollAccumY <= -step) { sy -= 1; this.scrollAccumY += step; }
          while (this.scrollAccumX >= step) { sx += 1; this.scrollAccumX -= step; }
          while (this.scrollAccumX <= -step) { sx -= 1; this.scrollAccumX += step; }
          if (sx !== 0 || sy !== 0) {
            this.emitScroll(sx, sy);
          }
        }
      } else if (this.readOnly && this.zoomScale > 1.05) {
        this.panX += dx;
        this.panY += dy;
        this.clampPan();
      } else if (!this.readOnly && this.maxTouchPoints === 1 && !this.longPressFired) {
        const norm = this.mapScreenToNormalized(px, py);
        this.cursorX = norm[0];
        this.cursorY = norm[1];
        if (!this.directButtonDown && this.touchMoved) {
          this.directButtonDown = true;
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
          this.lastMoveSendMs = now;
        } else if (this.directButtonDown && (now - this.lastMoveSendMs) >= MOVE_THROTTLE_MS) {
          this.lastMoveSendMs = now;
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
        }
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (!this.touchActive) return;
      if (e.type === TouchType.Cancel || nPts <= 1) {
        this.clearLongPressTimer();
        if (!this.readOnly) {
          if (this.directButtonDown) {
            const norm = this.mapScreenToNormalized(px, py);
            this.cursorX = norm[0];
            this.cursorY = norm[1];
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
            this.directButtonDown = false;
          } else if (!this.longPressFired && !this.pinchActive && !this.touchMoved && (now - this.downTimeMs) < 350) {
            const norm = this.mapScreenToNormalized(px, py);
            this.cursorX = norm[0];
            this.cursorY = norm[1];
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
            macshare.clickAtCursor(this.maxTouchPoints >= 2 ? 2 : 1);
          }
        }
        this.touchActive = false;
        this.touchMoved = false;
        this.longPressFired = false;
        this.pinchActive = false;
        this.maxTouchPoints = 0;
      }
    }
  }

  private handleVideoTouch(e: TouchEvent): void {
    if (!this.connected || this.areaW <= 0 || this.areaH <= 0) return;
    const touches = e.touches;
    const nPts = touches ? touches.length : 0;
    const primary = (nPts > 0 ? touches[0] : (e.changedTouches && e.changedTouches.length > 0 ? e.changedTouches[0] : null));
    if (!primary) return;

    if (!this.trackpadMode) {
      this.handleDirectTouch(e, touches, nPts, primary);
      return;
    }

    const px = primary.x;
    const py = primary.y;
    const now = Date.now();

    if (e.type === TouchType.Down) {
      if (!this.touchActive) {
        this.touchActive = true;
        this.touchMoved = false;
        this.pinchActive = false;
        this.maxTouchPoints = Math.max(1, nPts);
        this.downX = this.lastX = px;
        this.downY = this.lastY = py;
        this.scrollAccumX = 0;
        this.scrollAccumY = 0;
        this.downTimeMs = now;

        if (!this.readOnly && nPts === 1 && (now - this.lastTapTimeMs) < 380) {
          this.touchDragging = true;
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
        } else {
          this.touchDragging = false;
        }
      } else if (nPts > this.maxTouchPoints) {
        this.maxTouchPoints = nPts;
        this.lastX = px;
        this.lastY = py;
        if (touches.length >= 2) {
          this.pinchStartDist = this.touchDistance(touches[0], touches[1]);
          this.pinchStartZoom = this.zoomScale;
        }
        if (this.touchDragging) {
          this.touchDragging = false;
          macshare.sendPointer(this.cursorX, this.cursorY, 0);
        }
      }
    } else if (e.type === TouchType.Move) {
      if (!this.touchActive) return;
      if (nPts > this.maxTouchPoints) this.maxTouchPoints = nPts;
      const dx = px - this.lastX;
      const dy = py - this.lastY;
      this.lastX = px;
      this.lastY = py;

      if (Math.abs(px - this.downX) > 6 || Math.abs(py - this.downY) > 6) {
        this.touchMoved = true;
      }

      if (nPts >= 2 || this.maxTouchPoints >= 2) {
        if (this.enablePinchZoom && touches.length >= 2) {
          const dist = this.touchDistance(touches[0], touches[1]);
          if (this.pinchStartDist > 20 && Math.abs(dist - this.pinchStartDist) > 36) {
            this.pinchActive = true;
          }
          if (this.pinchActive && this.pinchStartDist > 20) {
            this.zoomScale = this.clampZoom(this.pinchStartZoom * (dist / this.pinchStartDist));
            this.panX += dx;
            this.panY += dy;
            this.clampPan();
            return;
          }
        }
        if (!this.readOnly) {
          this.scrollAccumX += dx;
          this.scrollAccumY += dy;
          const step = this.scrollStepVp();
          let sx = 0;
          let sy = 0;
          while (this.scrollAccumY >= step) { sy += 1; this.scrollAccumY -= step; }
          while (this.scrollAccumY <= -step) { sy -= 1; this.scrollAccumY += step; }
          while (this.scrollAccumX >= step) { sx += 1; this.scrollAccumX -= step; }
          while (this.scrollAccumX <= -step) { sx -= 1; this.scrollAccumX += step; }
          if (sx !== 0 || sy !== 0) {
            this.emitScroll(sx, sy);
          }
        }
      } else if (this.readOnly && this.zoomScale > 1.05) {
        this.panX += dx;
        this.panY += dy;
        this.clampPan();
      } else if (!this.readOnly) {
        const sens = this.trackpadSpeedPct / 100.0;
        this.cursorX = this.clamp01(this.cursorX + (dx * sens) / this.areaW);
        this.cursorY = this.clamp01(this.cursorY + (dy * sens) / this.areaH);
        if ((now - this.lastMoveSendMs) >= MOVE_THROTTLE_MS) {
          this.lastMoveSendMs = now;
          const btnMask = (this.touchDragging || this.vMouseDragLock) ? 1 : 0;
          macshare.sendPointer(this.cursorX, this.cursorY, btnMask);
        }
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (!this.touchActive) return;
      if (e.type === TouchType.Cancel || nPts <= 1) {
        if (!this.readOnly) {
          if (this.touchDragging) {
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
            this.touchDragging = false;
            this.lastTapTimeMs = 0;
          } else if (!this.pinchActive && !this.touchMoved && (now - this.downTimeMs) < 320) {
            if (this.vMouseDragLock) {
              this.setVMouseDragLock(false);
            } else if (this.maxTouchPoints >= 2) {
              macshare.clickAtCursor(2);
              this.lastTapTimeMs = 0;
            } else {
              macshare.clickAtCursor(1);
              this.lastTapTimeMs = now;
            }
          } else if (!this.pinchActive && this.maxTouchPoints === 1) {
            macshare.sendPointer(this.cursorX, this.cursorY, this.vMouseDragLock ? 1 : 0);
          }
        }
        this.touchActive = false;
        this.touchMoved = false;
        this.pinchActive = false;
        this.maxTouchPoints = 0;
      }
    }
  }

  private startPolling(): void {
    this.stopPolling();
    this.lastDecodedFrames = 0;
    this.lastPollTime = Date.now();
    this.pollTimer = setInterval(() => {
      const st: SessionStats = macshare.getStats();
      this.refreshAliveSessions();
      if (this.activeSessionKind === 'mac') {
        const imgInfo: ClipboardImageInfo = macshare.getServerClipboardImageInfo();
        if (this.macClipImgSize !== imgInfo.size) this.macClipImgSize = imgInfo.size;
        if (this.macClipImgExt !== imgInfo.ext) this.macClipImgExt = imgInfo.ext;
      }
      const now = Date.now();
      const dt = (now - this.lastPollTime) / 1000.0;
      if (dt >= 0.8) {
        this.fps = Math.round((st.decodedFrames - this.lastDecodedFrames) / dt);
        this.lastDecodedFrames = st.decodedFrames;
        this.lastPollTime = now;
      }
      if (st.state === 'Streaming RDP' && st.certFingerprint) {
        this.pinRdpFingerprint(st.certFingerprint);
      }
      if ((st.state === 'Streaming 4:2:0' || st.state === 'Streaming RDP') && st.canvasW > 0 && st.canvasH > 0) {
        this.videoAspect = st.canvasW / st.canvasH;
      }
      const ptName = st.payloadType === 200 ? 'RDP'
        : st.payloadType === 100 ? 'HEVC'
        : (st.payloadType === 123 || st.payloadType === 126) ? 'H.264'
        : '';
      if (st.state === 'Streaming 4:2:0' || st.state === 'Streaming RDP') {
        if (this.isAutoReconnecting || this.reconnectAttempts > 0) {
          this.reconnectAttempts = 0;
          this.isAutoReconnecting = false;
        }
        const gapPart = st.packetGaps > 0 ? ` · 丢${st.packetGaps}` : '';
        this.statsText = `${ptName} ${st.canvasW}×${st.canvasH} · ${this.fps}fps${gapPart}`;
      } else {
        const errPart = st.lastError ? ` · ${st.lastError}` : '';
        this.statsText = `${st.state}${errPart}`;
      }

      if (!st.running && this.connected) {
        const isAuthOrCertErr = st.state === 'AuthFailed'
          || (!!st.lastError && (st.lastError.indexOf('密码') >= 0
            || st.lastError.indexOf('认证') >= 0
            || st.lastError.indexOf('证书') >= 0));
        if (isAuthOrCertErr) {
          this.shouldAutoReconnect = false;
        }
        this.stopPolling();
        this.releaseAllStickyMods();
        this.connected = false;
        this.showPanel = false;
        this.showTopBar = true;
        this.showKeyboardBar = false;
        this.fps = 0;
        if (this.shouldAutoReconnect && this.pageVisible && this.reconnectAttempts < this.maxReconnectAttempts) {
          const nextTry = this.reconnectAttempts + 1;
          this.showToast(`网络未就绪，1.5 秒后自动重试 (${nextTry}/${this.maxReconnectAttempts})...`, 2000);
          this.scheduleAutoReconnect(1500);
        } else {
          this.isAutoReconnecting = false;
          if (st.lastError) {
            this.showToast(st.lastError, 4500);
          }
        }
      }
    }, 500);
  }

  private stopPolling(): void {
    if (this.pollTimer !== -1) {
      clearInterval(this.pollTimer);
      this.pollTimer = -1;
    }
  }

  private doConnect(isAutoRetry: boolean = false): void {
    this.clearReconnectTimer();
    if (!isAutoRetry) {
      this.reconnectAttempts = 0;
      this.isAutoReconnecting = false;
    }
    if (!this.host.trim() || !this.username.trim()) {
      this.statsText = '请先填写 Mac 局域网 IP 和用户名';
      return;
    }
    this.stopLanScan();
    this.recordRecentHost(this.host, this.username);
    this.savePreferences();
    if (this.useVirtualDisplay && this.screenW > 0 && this.screenH > 0) {
      this.videoAspect = this.screenW / this.screenH;
    }
    this.audioMuted = this.defaultMuted;
    this.activeSessionKind = 'mac';
    this.sshActive = false;
    this.showSwitcher = false;
    this.activeMacHostKey = `${this.username.trim()}@${this.host.trim()}`;
    macshare.setAudioMuted(this.audioMuted);
    const ok = macshare.connect(
      this.host.trim(),
      this.username.trim(),
      this.password,
      this.codec,
      this.renderScale,
      this.useVirtualDisplay,
      this.enableAudio,
      this.enableUdpLog
    );
    if (ok) {
      this.connected = true;
      this.shouldAutoReconnect = true;
      this.showPanel = false;
      this.zoomScale = 1.0;
      this.panX = 0;
      this.panY = 0;
      this.startPolling();
      this.startInboxPolling();
      if (this.enableAudio && this.audioMuted) {
        this.showToast('已默认静音，点顶部 🔇 可开启声音');
      }
    } else {
      this.statsText = '启动连接失败，请确认画面已就绪';
    }
  }

  private refreshAliveSessions(): void {
    try {
      const alive: AliveSessions = macshare.getAliveSessions();
      if (this.bgMacAlive !== alive.mac) this.bgMacAlive = alive.mac;
      if (this.bgRdpAlive !== alive.rdp) this.bgRdpAlive = alive.rdp;
      if (this.bgSshAlive !== alive.ssh) this.bgSshAlive = alive.ssh;
    } catch (_e) {
      // Ignore
    }
  }

  private aliveSessionCount(): number {
    return (this.bgMacAlive ? 1 : 0) + (this.bgRdpAlive ? 1 : 0) + (this.bgSshAlive ? 1 : 0);
  }

  private openSwitcher(): void {
    this.triggerHaptic();
    this.refreshAliveSessions();
    this.showPanel = false;
    this.showFileModal = false;
    this.showSwitcher = !this.showSwitcher;
  }

  private formatBytes(bytes: number): string {
    if (bytes < 1024) return `${bytes} B`;
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
    if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
  }

  private joinRemotePath(dir: string, name: string): string {
    if (!dir || dir === '/') return `/${name}`;
    return dir.endsWith('/') ? `${dir}${name}` : `${dir}/${name}`;
  }

  private parentRemotePath(dir: string): string {
    if (!dir || dir === '/') return '/';
    const trimmed = dir.endsWith('/') ? dir.substring(0, dir.length - 1) : dir;
    const idx = trimmed.lastIndexOf('/');
    if (idx <= 0) return '/';
    return trimmed.substring(0, idx);
  }

  private stopSftpPolling(): void {
    if (this.sftpPollTimer !== -1) {
      clearInterval(this.sftpPollTimer);
      this.sftpPollTimer = -1;
    }
  }

  private startSftpPolling(): void {
    this.stopSftpPolling();
    let prevOp = '';
    let prevName = '';
    this.sftpPollTimer = setInterval(() => {
      const st: SftpStatus = macshare.sftpGetStatus();
      this.sftpConnected = st.connected;
      this.sftpBusy = st.busy;
      this.sftpStateText = st.state;
      this.sftpErrorText = st.lastError;
      if (st.currentPath) this.sftpPath = st.currentPath;
      if (st.homePath) this.sftpHomePath = st.homePath;
      if (st.revision !== this.sftpLastRevision) {
        this.sftpLastRevision = st.revision;
        this.sftpEntries = st.entries;
      }
      if (prevOp && !st.transferOp && !st.lastError) {
        this.showToast(prevOp === 'upload' ? `上传完成: ${prevName}` : `下载完成: ${prevName}`);
      }
      prevOp = st.transferOp;
      prevName = st.transferName;
      this.sftpTransferOp = st.transferOp;
      this.sftpTransferName = st.transferName;
      this.sftpTransferred = st.transferredBytes;
      this.sftpTotal = st.totalBytes;
      if (!st.running && !st.connected) {
        this.stopSftpPolling();
      }
    }, 300);
  }

  private getRdpShareDir(): string {
    const ctx = this.getAbilityContext();
    const base = ctx ? ctx.filesDir : '/data/storage/el2/base/files';
    const dir = `${base}/rdp_share`;
    try {
      if (!fileIo.accessSync(dir)) {
        fileIo.mkdirSync(dir);
      }
    } catch (_e) {
      try {
        fileIo.mkdirSync(dir);
      } catch (_e2) {}
    }
    return dir;
  }

  private refreshRdpShareList(): void {
    const dir = this.getRdpShareDir();
    const out: SftpEntry[] = [];
    try {
      const names: Array<string> = fileIo.listFileSync(dir);
      for (let i = 0; i < names.length; i++) {
        const name = names[i];
        if (!name || name === '.' || name === '..' || name === '_win_inbox') continue;
        try {
          const st = fileIo.statSync(`${dir}/${name}`);
          out.push({
            name: name,
            isDir: st.isDirectory(),
            size: st.size,
            mtime: st.mtime
          });
        } catch (_e) {
          out.push({ name: name, isDir: false, size: 0, mtime: 0 });
        }
      }
    } catch (_e) {}
    out.sort((a: SftpEntry, b: SftpEntry) => {
      if (a.isDir !== b.isDir) return a.isDir ? -1 : 1;
      return a.name.toLowerCase().localeCompare(b.name.toLowerCase());
    });
    this.rdpShareEntries = out;
  }

  private async pickAndAddToRdpShare(): Promise<void> {
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const uris: Array<string> = await docPicker.select(opts);
      if (!uris || uris.length === 0) return;
      const uri = uris[0];
      let decoded = uri;
      try {
        decoded = decodeURIComponent(uri);
      } catch (_e) {}
      const slashIdx = decoded.lastIndexOf('/');
      const fname = (slashIdx >= 0 && slashIdx + 1 < decoded.length)
        ? decoded.substring(slashIdx + 1)
        : `file_${Date.now()}`;
      const dstPath = `${this.getRdpShareDir()}/${fname}`;
      const src = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const dst = fileIo.openSync(dstPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      const buf = new ArrayBuffer(65536);
      let offset = 0;
      while (true) {
        const n = fileIo.readSync(src.fd, buf, { offset: offset });
        if (n <= 0) break;
        fileIo.writeSync(dst.fd, buf, { length: n });
        offset += n;
      }
      fileIo.closeSync(src);
      fileIo.closeSync(dst);
      this.refreshRdpShareList();
      this.showToast(`已放入共享盘: ${fname}（Windows 打开 \\\\tsclient\\MacDeck 可见）`, 3500);
    } catch (_e) {
      this.showToast('放入共享盘取消或失败');
    }
  }

  private async saveFromRdpShare(entry: SftpEntry): Promise<void> {
    if (entry.isDir) return;
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const saveOpts = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = [entry.name];
      const uris: Array<string> = await docPicker.save(saveOpts);
      if (!uris || uris.length === 0) return;
      const srcPath = `${this.getRdpShareDir()}/${entry.name}`;
      const src = fileIo.openSync(srcPath, fileIo.OpenMode.READ_ONLY);
      const dst = fileIo.openSync(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      const buf = new ArrayBuffer(65536);
      let offset = 0;
      while (true) {
        const n = fileIo.readSync(src.fd, buf, { offset: offset });
        if (n <= 0) break;
        fileIo.writeSync(dst.fd, buf, { length: n });
        offset += n;
      }
      fileIo.closeSync(src);
      fileIo.closeSync(dst);
      this.showToast(`已保存到手机: ${entry.name}`);
    } catch (_e) {
      this.showToast('保存文件取消或失败');
    }
  }

  private deleteFromRdpShare(entry: SftpEntry): void {
    const p = `${this.getRdpShareDir()}/${entry.name}`;
    try {
      if (entry.isDir) {
        fileIo.rmdirSync(p);
      } else {
        fileIo.unlinkSync(p);
      }
      this.refreshRdpShareList();
    } catch (_e) {
      this.showToast('删除失败（文件夹需为空）');
    }
  }

  private stopInboxPolling(): void {
    if (this.inboxPollTimer !== -1) {
      clearInterval(this.inboxPollTimer);
      this.inboxPollTimer = -1;
    }
  }

  private startInboxPolling(): void {
    this.stopInboxPolling();
    this.inboxPollTimer = setInterval(() => {
      if (!this.connected) return;
      if (this.activeSessionKind === 'rdp') {
        this.pollRdpWinInbox();
        return;
      }
      if (this.activeSessionKind !== 'mac' || !this.host.trim()) return;
      const tok = SecureVault.loadPassword(this.host.trim(), '__macfs_token__');
      if (!tok) return;
      MacFileClient.pollInbox(this.host.trim(), tok).then((items: MacInboxItem[]) => {
        if (items.length !== this.pendingInboxItems.length ||
            (items.length > 0 && this.pendingInboxItems.length > 0 && items[0].id !== this.pendingInboxItems[0].id)) {
          this.pendingInboxItems = items;
        }
      });
    }, 2500);
  }

  private pollRdpWinInbox(): void {
    const inboxDir = `${this.getRdpShareDir()}/_win_inbox`;
    const found: SftpEntry[] = [];
    try {
      if (!fileIo.accessSync(inboxDir)) {
        if (this.rdpInboxItems.length > 0) this.rdpInboxItems = [];
        return;
      }
      const names: Array<string> = fileIo.listFileSync(inboxDir);
      for (let i = 0; i < names.length; i++) {
        const n = names[i];
        if (!n || n === '.' || n === '..' || n.endsWith('.part')) continue;
        try {
          const st = fileIo.statSync(`${inboxDir}/${n}`);
          if (!st.isDirectory()) {
            found.push({ name: n, isDir: false, size: st.size, mtime: st.mtime });
          }
        } catch (_e) {}
      }
    } catch (_e) {
      return;
    }
    found.sort((a: SftpEntry, b: SftpEntry) => a.mtime - b.mtime);
    if (found.length !== this.rdpInboxItems.length ||
        (found.length > 0 && this.rdpInboxItems.length > 0 && found[0].name !== this.rdpInboxItems[0].name)) {
      this.rdpInboxItems = found;
    }
  }

  private totalRdpInboxBytes(): number {
    let sum = 0;
    for (let i = 0; i < this.rdpInboxItems.length; i++) sum += this.rdpInboxItems[i].size;
    return sum;
  }

  private async saveRdpInboxItems(all: boolean): Promise<void> {
    if (this.rdpInboxItems.length === 0) return;
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    const batch = all ? this.rdpInboxItems.slice() : [this.rdpInboxItems[0]];
    const names: string[] = [];
    for (let i = 0; i < batch.length; i++) names.push(batch[i].name);
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const saveOpts = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = names;
      const uris: Array<string> = await docPicker.save(saveOpts);
      if (!uris || uris.length === 0) return;
      const inboxDir = `${this.getRdpShareDir()}/_win_inbox`;
      const count = Math.min(batch.length, uris.length);
      let okCount = 0;
      const buf = new ArrayBuffer(65536);
      for (let i = 0; i < count; i++) {
        const entry = batch[i];
        const srcPath = `${inboxDir}/${entry.name}`;
        try {
          const src = fileIo.openSync(srcPath, fileIo.OpenMode.READ_ONLY);
          const dst = fileIo.openSync(uris[i], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
          let off = 0;
          while (true) {
            const n = fileIo.readSync(src.fd, buf, { offset: off });
            if (n <= 0) break;
            fileIo.writeSync(dst.fd, buf, { length: n });
            off += n;
          }
          fileIo.closeSync(src);
          fileIo.closeSync(dst);
          try { fileIo.unlinkSync(srcPath); } catch (_e2) {}
          okCount++;
        } catch (_e) {}
      }
      this.pollRdpWinInbox();
      this.showToast(count > 1 ? `已批量保存 ${okCount}/${count} 个 Windows 文件` : `已保存到手机: ${batch[0].name}`);
    } catch (_e) {
      this.showToast('保存取消或失败');
    }
  }

  private dismissRdpInboxItems(all: boolean): void {
    const inboxDir = `${this.getRdpShareDir()}/_win_inbox`;
    const batch = all ? this.rdpInboxItems.slice() : (this.rdpInboxItems.length > 0 ? [this.rdpInboxItems[0]] : []);
    for (let i = 0; i < batch.length; i++) {
      try { fileIo.unlinkSync(`${inboxDir}/${batch[i].name}`); } catch (_e) {}
    }
    this.pollRdpWinInbox();
  }

  private async saveInboxItem(item: MacInboxItem): Promise<void> {
    if (this.inboxDownloadingId) return;
    const h = this.host.trim();
    const tok = SecureVault.loadPassword(h, '__macfs_token__') || this.macFsToken.trim();
    if (!h || !tok) return;
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const saveOpts = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = [item.name];
      const uris: Array<string> = await docPicker.save(saveOpts);
      if (!uris || uris.length === 0) return;

      const dst = fileIo.openSync(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      this.inboxDownloadingId = item.id;
      this.inboxDlReceived = 0;
      this.inboxDlTotal = item.size;
      let lastUiMs = 0;
      const dl = await MacFileClient.downloadToFd(h, tok, item.relPath, dst.fd, (recv: number, tot: number) => {
        const now = Date.now();
        if (now - lastUiMs >= 150 || recv >= tot) {
          lastUiMs = now;
          this.inboxDlReceived = recv;
          if (tot > 0) this.inboxDlTotal = tot;
        }
      });
      fileIo.closeSync(dst);
      this.inboxDownloadingId = '';
      if (!dl.ok) {
        this.showToast(dl.error || '下载失败', 3500);
        return;
      }
      await MacFileClient.ackInbox(h, tok, item.id);
      this.pendingInboxItems = this.pendingInboxItems.filter((x: MacInboxItem) => x.id !== item.id);
      this.showToast(`已保存到手机: ${item.name}`);
    } catch (_e) {
      this.inboxDownloadingId = '';
      this.showToast('保存取消或写入失败');
    }
  }

  private onIncomingShareChanged(): void {
    this.processPendingIncomingShares();
  }

  private async processPendingIncomingShares(): Promise<void> {
    if (this.incomingShareSeq <= this.lastHandledShareSeq) return;
    const raw = AppStorage.get<string>('pendingShareItems') || '';
    if (!raw) return;
    this.lastHandledShareSeq = this.incomingShareSeq;
    AppStorage.setOrCreate('pendingShareItems', '');

    let items: IncomingShareItem[] = [];
    try {
      const parsed = JSON.parse(raw) as IncomingShareItem[];
      if (Array.isArray(parsed)) items = parsed;
    } catch (_e) {
      return;
    }
    if (items.length === 0) return;

    // Decide target: Mac HTTPS file server first (using active or most recent Mac host), else RDP shared drive
    let targetHost = this.host.trim();
    if (!targetHost && this.recentHosts.length > 0) {
      targetHost = this.recentHosts[0].host.trim();
    }
    const macTok = targetHost ? SecureVault.loadPassword(targetHost, '__macfs_token__') : '';

    if (targetHost && macTok) {
      let okCount = 0;
      for (let i = 0; i < items.length; i++) {
        const it = items[i];
        let fname = it.title.trim();
        if (!fname) {
          let decoded = it.uri;
          try { decoded = decodeURIComponent(it.uri); } catch (_e) {}
          const idx = decoded.lastIndexOf('/');
          fname = (idx >= 0 && idx + 1 < decoded.length) ? decoded.substring(idx + 1) : `share_${Date.now()}_${i}`;
        }
        this.shareUploadStatus = `正在回传到 Mac (${i + 1}/${items.length}): ${fname}`;
        try {
          const src = fileIo.openSync(it.uri, fileIo.OpenMode.READ_ONLY);
          const st = fileIo.statSync(src.fd);
          const buf = new ArrayBuffer(st.size);
          if (st.size > 0) fileIo.readSync(src.fd, buf);
          fileIo.closeSync(src);
          const res = await MacFileClient.uploadBytes(targetHost, macTok, fname, buf);
          if (res.ok) okCount++;
        } catch (_e) {}
      }
      this.shareUploadStatus = '';
      if (okCount > 0) {
        this.showToast(`已回传 ${okCount}/${items.length} 个文件到 Mac (~/MacDeckShare)`, 4000);
        if (this.showFileModal && this.macFsMode) {
          this.loadMacFsDir(this.macFsPath);
        }
      } else {
        this.showToast('回传 Mac 失败，请确认 Mac 安全文件服务在线', 4000);
      }
      return;
    }

    // Fallback: if connected to Windows RDP, drop directly into RDP shared drive
    if (this.connected && this.activeSessionKind === 'rdp') {
      let okCount = 0;
      for (let i = 0; i < items.length; i++) {
        const it = items[i];
        let fname = it.title.trim();
        if (!fname) {
          let decoded = it.uri;
          try { decoded = decodeURIComponent(it.uri); } catch (_e) {}
          const idx = decoded.lastIndexOf('/');
          fname = (idx >= 0 && idx + 1 < decoded.length) ? decoded.substring(idx + 1) : `share_${Date.now()}_${i}`;
        }
        try {
          const dstPath = `${this.getRdpShareDir()}/${fname}`;
          const src = fileIo.openSync(it.uri, fileIo.OpenMode.READ_ONLY);
          const dst = fileIo.openSync(dstPath, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
          const buf = new ArrayBuffer(65536);
          let off = 0;
          while (true) {
            const n = fileIo.readSync(src.fd, buf, { offset: off });
            if (n <= 0) break;
            fileIo.writeSync(dst.fd, buf, { length: n });
            off += n;
          }
          fileIo.closeSync(src);
          fileIo.closeSync(dst);
          okCount++;
        } catch (_e) {}
      }
      this.refreshRdpShareList();
      this.showToast(`已放入 Windows 共享盘 ${okCount}/${items.length} 个文件`, 3500);
      return;
    }

    this.showToast('请先连上 Mac 并在「文件」面板配对一次 Token，即可从系统分享一键回传', 4500);
  }

  private totalInboxBytes(): number {
    let sum = 0;
    for (let i = 0; i < this.pendingInboxItems.length; i++) {
      sum += this.pendingInboxItems[i].size;
    }
    return sum;
  }

  private async saveAllInboxItems(): Promise<void> {
    if (this.inboxDownloadingId || this.pendingInboxItems.length === 0) return;
    const h = this.host.trim();
    const tok = SecureVault.loadPassword(h, '__macfs_token__') || this.macFsToken.trim();
    if (!h || !tok) return;
    const ctx = this.getAbilityContext();
    if (!ctx) return;

    const batch = this.pendingInboxItems.slice();
    const names: string[] = [];
    for (let i = 0; i < batch.length; i++) {
      names.push(batch[i].name);
    }

    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const saveOpts = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = names;
      const uris: Array<string> = await docPicker.save(saveOpts);
      if (!uris || uris.length === 0) return;

      let okCount = 0;
      const count = Math.min(batch.length, uris.length);
      for (let i = 0; i < count; i++) {
        const item = batch[i];
        this.inboxDownloadingId = item.id;
        this.inboxBatchLabel = `${i + 1}/${count}`;
        this.inboxDlReceived = 0;
        this.inboxDlTotal = item.size;
        let lastUiMs = 0;
        try {
          const dst = fileIo.openSync(uris[i], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
          const dl = await MacFileClient.downloadToFd(h, tok, item.relPath, dst.fd, (recv: number, tot: number) => {
            const now = Date.now();
            if (now - lastUiMs >= 150 || recv >= tot) {
              lastUiMs = now;
              this.inboxDlReceived = recv;
              if (tot > 0) this.inboxDlTotal = tot;
            }
          });
          fileIo.closeSync(dst);
          if (dl.ok) {
            okCount++;
            await MacFileClient.ackInbox(h, tok, item.id);
            this.pendingInboxItems = this.pendingInboxItems.filter((x: MacInboxItem) => x.id !== item.id);
          }
        } catch (_e) {}
      }
      this.inboxDownloadingId = '';
      this.inboxBatchLabel = '';
      this.showToast(`批量保存完成: ${okCount}/${count} 个文件`, 3500);
    } catch (_e) {
      this.inboxDownloadingId = '';
      this.inboxBatchLabel = '';
      this.showToast('批量保存取消或失败');
    }
  }

  private async dismissAllInboxItems(): Promise<void> {
    if (this.inboxDownloadingId) return;
    const h = this.host.trim();
    const tok = SecureVault.loadPassword(h, '__macfs_token__') || this.macFsToken.trim();
    const batch = this.pendingInboxItems.slice();
    this.pendingInboxItems = [];
    if (h && tok) {
      for (let i = 0; i < batch.length; i++) {
        await MacFileClient.ackInbox(h, tok, batch[i].id);
      }
    }
  }

  private async dismissInboxItem(item: MacInboxItem): Promise<void> {
    const h = this.host.trim();
    const tok = SecureVault.loadPassword(h, '__macfs_token__') || this.macFsToken.trim();
    this.pendingInboxItems = this.pendingInboxItems.filter((x: MacInboxItem) => x.id !== item.id);
    if (h && tok) {
      await MacFileClient.ackInbox(h, tok, item.id);
    }
  }

  private async loadMacFsDir(relPath: string): Promise<void> {
    const h = this.host.trim();
    const tok = this.macFsToken.trim();
    if (!h || !tok) {
      this.macFsNeedToken = true;
      return;
    }
    this.macFsBusy = true;
    this.macFsError = '';
    const res = await MacFileClient.listDir(h, tok, relPath);
    this.macFsBusy = false;
    if (res.ok) {
      this.macFsOnline = true;
      this.macFsNeedToken = false;
      this.macFsPath = res.path;
      this.macFsEntries = res.entries;
      SecureVault.savePassword(h, '__macfs_token__', tok);
      this.startInboxPolling();
    } else if (res.statusCode === 401) {
      this.macFsOnline = true;
      this.macFsNeedToken = true;
      this.macFsError = '访问口令错误，请核对 Mac 端生成的 Token';
    } else {
      this.macFsError = res.error;
    }
  }

  private async pickAndUploadMacFs(): Promise<void> {
    if (this.macFsBusy) return;
    const h = this.host.trim();
    const tok = this.macFsToken.trim();
    const ctx = this.getAbilityContext();
    if (!ctx || !h || !tok) return;
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const uris: Array<string> = await docPicker.select(opts);
      if (!uris || uris.length === 0) return;
      const uri = uris[0];
      let decoded = uri;
      try { decoded = decodeURIComponent(uri); } catch (_e) {}
      const slashIdx = decoded.lastIndexOf('/');
      const fname = (slashIdx >= 0 && slashIdx + 1 < decoded.length)
        ? decoded.substring(slashIdx + 1)
        : `upload_${Date.now()}`;
      const src = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      const st = fileIo.statSync(src.fd);
      const buf = new ArrayBuffer(st.size);
      if (st.size > 0) {
        fileIo.readSync(src.fd, buf);
      }
      fileIo.closeSync(src);

      this.macFsBusy = true;
      this.showToast(`正在加密上传: ${fname}...`, 2000);
      const rel = this.macFsPath ? `${this.macFsPath}/${fname}` : fname;
      const res = await MacFileClient.uploadBytes(h, tok, rel, buf);
      this.macFsBusy = false;
      if (res.ok) {
        this.showToast(`上传完成: ${fname}`);
        await this.loadMacFsDir(this.macFsPath);
      } else {
        this.showToast(res.error || '上传失败');
      }
    } catch (_e) {
      this.macFsBusy = false;
      this.showToast('选择文件取消或读取失败');
    }
  }

  private async pickAndDownloadMacFs(entry: SftpEntry): Promise<void> {
    if (this.macFsBusy || entry.isDir) return;
    const h = this.host.trim();
    const tok = this.macFsToken.trim();
    const ctx = this.getAbilityContext();
    if (!ctx || !h || !tok) return;
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const saveOpts = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = [entry.name];
      const uris: Array<string> = await docPicker.save(saveOpts);
      if (!uris || uris.length === 0) return;
      const dst = fileIo.openSync(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      this.macFsBusy = true;
      this.showToast(`正在流式下载: ${entry.name}...`, 2500);
      const rel = this.macFsPath ? `${this.macFsPath}/${entry.name}` : entry.name;
      const dl = await MacFileClient.downloadToFd(h, tok, rel, dst.fd);
      fileIo.closeSync(dst);
      this.macFsBusy = false;
      if (!dl.ok) {
        this.showToast(dl.error || '下载失败', 3500);
        return;
      }
      this.showToast(`下载完成: ${entry.name}`);
    } catch (_e) {
      this.macFsBusy = false;
      this.showToast('保存取消或写入失败');
    }
  }

  private async deleteMacFsEntry(entry: SftpEntry): Promise<void> {
    if (this.macFsBusy) return;
    const rel = this.macFsPath ? `${this.macFsPath}/${entry.name}` : entry.name;
    this.macFsBusy = true;
    const res = await MacFileClient.remove(this.host.trim(), this.macFsToken.trim(), rel);
    this.macFsBusy = false;
    if (res.ok) {
      await this.loadMacFsDir(this.macFsPath);
    } else {
      this.showToast(res.error || '删除失败');
    }
  }

  private async createMacFsFolder(): Promise<void> {
    const name = this.newFolderName.trim();
    if (!name || this.macFsBusy) return;
    const rel = this.macFsPath ? `${this.macFsPath}/${name}` : name;
    this.macFsBusy = true;
    const res = await MacFileClient.mkdir(this.host.trim(), this.macFsToken.trim(), rel);
    this.macFsBusy = false;
    this.newFolderName = '';
    this.showNewFolderInput = false;
    if (res.ok) {
      await this.loadMacFsDir(this.macFsPath);
    } else {
      this.showToast(res.error || '创建失败');
    }
  }

  private openMacSftpFallback(): void {
    this.macFsMode = false;
    const targetHost = this.host.trim();
    const targetUser = this.username.trim();
    const targetPass = this.password;
    this.sftpHostLabel = `${targetUser}@${targetHost}:22`;
    this.sftpConnectedKey = `${targetUser}@${targetHost}:22`;
    this.sftpLastRevision = 0;
    this.sftpEntries = [];
    this.sftpPath = '';
    this.sftpHomePath = '';
    this.sftpErrorText = '';
    this.sftpStateText = '正在连接 SFTP...';
    this.sftpConnected = false;
    this.sftpBusy = true;
    macshare.sftpConnect(targetHost, 22, targetUser, targetPass);
    this.startSftpPolling();
  }

  private openFileModal(): void {
    this.triggerHaptic();
    this.showSwitcher = false;
    this.showPanel = false;
    this.showNewFolderInput = false;

    if (!this.sshActive && this.activeSessionKind === 'rdp' && this.connected) {
      this.rdpShareMode = true;
      this.macFsMode = false;
      this.sftpHostLabel = 'Windows 共享盘 (\\\\tsclient\\MacDeck)';
      this.refreshRdpShareList();
      this.showFileModal = true;
      return;
    }
    this.rdpShareMode = false;

    if (!this.sshActive && this.activeSessionKind === 'mac' && this.connected) {
      this.macFsMode = true;
      const h = this.host.trim();
      this.sftpHostLabel = `Mac 安全文件服务 (https://${h}:15910)`;
      this.macFsToken = SecureVault.loadPassword(h, '__macfs_token__');
      this.macFsError = '';
      this.macFsOnline = false;
      this.macFsNeedToken = !this.macFsToken;
      this.showFileModal = true;
      MacFileClient.ping(h).then((ok: boolean) => {
        this.macFsOnline = ok;
        if (ok && this.macFsToken) {
          this.loadMacFsDir(this.macFsPath);
        }
      });
      return;
    }
    this.macFsMode = false;

    let targetHost = '';
    let targetPort = 22;
    let targetUser = '';
    let targetPass = '';

    if (this.sshActive && this.lastSshProfile) {
      targetHost = this.lastSshProfile.host.trim();
      targetPort = this.lastSshProfile.port;
      targetUser = this.lastSshProfile.username.trim();
      targetPass = this.lastSshPassword;
    } else if (this.activeSessionKind === 'rdp' && this.lastRdpProfile) {
      targetHost = this.lastRdpProfile.host.trim();
      targetPort = 22;
      targetUser = this.lastRdpProfile.username.trim();
      targetPass = this.lastRdpPassword;
    } else {
      targetHost = this.host.trim();
      targetPort = 22;
      targetUser = this.username.trim();
      targetPass = this.password;
    }

    if (!targetHost || !targetUser) {
      this.showToast('当前会话缺少主机信息，无法打开文件传输');
      return;
    }

    this.sftpHostLabel = `${targetUser}@${targetHost}:${targetPort}`;
    this.showFileModal = true;
    const key = `${targetUser}@${targetHost}:${targetPort}`;
    const curSt: SftpStatus = macshare.sftpGetStatus();
    if (curSt.connected && this.sftpConnectedKey === key) {
      this.startSftpPolling();
      if (this.sftpPath) {
        macshare.sftpListDir(this.sftpPath);
      }
      return;
    }

    this.sftpConnectedKey = key;
    this.sftpLastRevision = 0;
    this.sftpEntries = [];
    this.sftpPath = '';
    this.sftpHomePath = '';
    this.sftpErrorText = '';
    this.sftpStateText = '正在连接 SFTP...';
    this.sftpConnected = false;
    this.sftpBusy = true;
    macshare.sftpConnect(targetHost, targetPort, targetUser, targetPass);
    this.startSftpPolling();
  }

  private closeFileModal(): void {
    this.showFileModal = false;
    this.showNewFolderInput = false;
    if (!this.sftpTransferOp) {
      this.stopSftpPolling();
    }
  }

  private async pickAndUploadFile(): Promise<void> {
    if (!this.sftpConnected || this.sftpBusy) return;
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      const uris: Array<string> = await docPicker.select(opts);
      if (!uris || uris.length === 0) return;
      const uri = uris[0];
      const file = fileIo.openSync(uri, fileIo.OpenMode.READ_ONLY);
      let fileSize = 0;
      try {
        fileSize = fileIo.statSync(file.fd).size;
      } catch (_e) {
        fileSize = 0;
      }
      let decoded = uri;
      try {
        decoded = decodeURIComponent(uri);
      } catch (_e2) {}
      const slashIdx = decoded.lastIndexOf('/');
      const fname = (slashIdx >= 0 && slashIdx + 1 < decoded.length)
        ? decoded.substring(slashIdx + 1)
        : `upload_${Date.now()}`;
      const remotePath = this.joinRemotePath(this.sftpPath || this.sftpHomePath || '.', fname);
      const ok = macshare.sftpUploadFd(file.fd, remotePath, fname, fileSize);
      fileIo.closeSync(file);
      if (ok) {
        this.startSftpPolling();
      } else {
        this.showToast('启动上传失败');
      }
    } catch (_e) {
      this.showToast('选择文件取消或读取失败');
    }
  }

  private async pickAndDownloadFile(entry: SftpEntry): Promise<void> {
    if (!this.sftpConnected || this.sftpBusy || entry.isDir) return;
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const saveOpts = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = [entry.name];
      const uris: Array<string> = await docPicker.save(saveOpts);
      if (!uris || uris.length === 0) return;
      const uri = uris[0];
      const file = fileIo.openSync(uri, fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      const remotePath = this.joinRemotePath(this.sftpPath || this.sftpHomePath || '.', entry.name);
      const ok = macshare.sftpDownloadFd(remotePath, file.fd, entry.name);
      fileIo.closeSync(file);
      if (ok) {
        this.startSftpPolling();
      } else {
        this.showToast('启动下载失败');
      }
    } catch (_e) {
      this.showToast('保存文件取消或写入失败');
    }
  }

  private createRemoteFolder(): void {
    const name = this.newFolderName.trim();
    if (!name || !this.sftpConnected || this.sftpBusy) return;
    const target = this.joinRemotePath(this.sftpPath || this.sftpHomePath || '.', name);
    macshare.sftpMkdir(target);
    this.newFolderName = '';
    this.showNewFolderInput = false;
  }

  private async pickAndSendMacClipImage(): Promise<void> {
    if (this.activeSessionKind !== 'mac' || !this.connected) return;
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 1;
      opts.fileSuffixFilters = ['.png', '.jpg', '.jpeg', '.tiff', '.tif'];
      const uris: Array<string> = await docPicker.select(opts);
      if (!uris || uris.length === 0) return;
      const file = fileIo.openSync(uris[0], fileIo.OpenMode.READ_ONLY);
      const ok = macshare.sendClipboardImageFd(file.fd);
      fileIo.closeSync(file);
      if (ok) {
        this.showToast('图片已送到 Mac 剪贴板，在 Mac 按 ⌘V 即可粘贴', 3500);
      } else {
        this.showToast('推送图片失败（仅支持 12MB 以内 PNG/JPG/TIFF）');
      }
    } catch (_e) {
      this.showToast('选择图片取消或读取失败');
    }
  }

  private async saveMacClipImage(): Promise<void> {
    const info: ClipboardImageInfo = macshare.getServerClipboardImageInfo();
    this.macClipImgSize = info.size;
    this.macClipImgExt = info.ext;

    let fallbackBuf: ArrayBuffer | null = null;
    if (info.size <= 0) {
      const h = this.host.trim();
      const tok = SecureVault.loadPassword(h, '__macfs_token__') || this.macFsToken.trim();
      if (h && tok) {
        fallbackBuf = await MacFileClient.getClipboardImage(h, tok);
      }
    }

    if (info.size <= 0 && !fallbackBuf) {
      this.showToast('Mac 剪贴板里还没有图片（请在 Mac 先截图或 ⌘C 复制图片）', 3000);
      return;
    }
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      const ext = info.size > 0 ? (info.ext || 'png') : 'png';
      const docPicker = new picker.DocumentViewPicker(ctx);
      const saveOpts = new picker.DocumentSaveOptions();
      saveOpts.newFileNames = [`mac_clip_${Date.now()}.${ext}`];
      const uris: Array<string> = await docPicker.save(saveOpts);
      if (!uris || uris.length === 0) return;
      const file = fileIo.openSync(uris[0], fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      let ok = false;
      let sz = info.size;
      if (info.size > 0) {
        ok = macshare.saveServerClipboardImageFd(file.fd);
      } else if (fallbackBuf) {
        fileIo.writeSync(file.fd, fallbackBuf);
        ok = true;
        sz = fallbackBuf.byteLength;
      }
      fileIo.closeSync(file);
      this.showToast(ok ? `已保存 Mac 图片 (${this.formatBytes(sz)})` : '保存图片失败');
    } catch (_e) {
      this.showToast('保存图片取消或写入失败');
    }
  }

  private switchToAliveMac(): boolean {
    if (!macshare.switchSession('mac')) {
      return false;
    }
    this.sshActive = false;
    this.activeSessionKind = 'mac';
    this.connected = true;
    this.shouldAutoReconnect = true;
    this.showSwitcher = false;
    this.showPanel = false;
    this.zoomScale = 1.0;
    this.panX = 0;
    this.panY = 0;
    this.lastDecodedFrames = 0;
    this.lastPollTime = Date.now();
    this.startPolling();
    this.refreshAliveSessions();
    this.showToast('已秒切到 Mac 屏幕共享', 1600);
    return true;
  }

  private switchToAliveRdp(): boolean {
    if (!macshare.switchSession('rdp')) {
      return false;
    }
    this.sshActive = false;
    this.activeSessionKind = 'rdp';
    this.connected = true;
    this.shouldAutoReconnect = true;
    this.showSwitcher = false;
    this.showPanel = false;
    this.zoomScale = 1.0;
    this.panX = 0;
    this.panY = 0;
    this.lastDecodedFrames = 0;
    this.lastPollTime = Date.now();
    this.startPolling();
    this.refreshAliveSessions();
    this.showToast('已秒切到 Windows RDP', 1600);
    return true;
  }

  private switchFromSwitcherToMac(item: HostProfile): void {
    const key = `${item.username.trim()}@${item.host.trim()}`;
    if (this.bgMacAlive && key === this.activeMacHostKey) {
      if (this.connected && !this.sshActive && this.activeSessionKind === 'mac') {
        this.showSwitcher = false;
        return;
      }
      if (this.switchToAliveMac()) return;
    }
    this.showSwitcher = false;
    this.quickConnectProfile(item);
  }

  private switchFromSwitcherToRdp(item: RdpHostProfile): void {
    const key = `${item.username.trim()}@${item.host.trim()}:${item.port}`;
    if (this.bgRdpAlive && key === this.activeRdpHostKey) {
      if (this.connected && !this.sshActive && this.activeSessionKind === 'rdp') {
        this.showSwitcher = false;
        return;
      }
      if (this.switchToAliveRdp()) return;
    }
    this.showSwitcher = false;
    this.quickConnectRdp(item);
  }

  private switchFromSwitcherToSsh(item: SshHostProfile): void {
    const key = `${item.username.trim()}@${item.host.trim()}:${item.port}`;
    if (this.bgSshAlive && key === this.activeSshHostKey) {
      this.sshActive = true;
      this.showSwitcher = false;
      this.showToast('已秒切到 SSH 终端', 1600);
      return;
    }
    this.showSwitcher = false;
    this.quickConnectSsh(item);
  }

  private disconnectBgSession(kind: 'mac' | 'rdp' | 'ssh'): void {
    this.triggerHaptic();
    if (kind === 'ssh') {
      this.doSshDisconnect();
      this.refreshAliveSessions();
      return;
    }
    macshare.disconnectMode(kind);
    this.refreshAliveSessions();
    if (this.connected && !this.sshActive && this.activeSessionKind === kind) {
      if (kind === 'mac' && this.bgRdpAlive) {
        this.switchToAliveRdp();
      } else if (kind === 'rdp' && this.bgMacAlive) {
        this.switchToAliveMac();
      } else {
        this.doDisconnectAll();
      }
    } else {
      this.showToast(kind === 'mac' ? '已断开后台 Mac 会话' : '已断开后台 RDP 会话');
    }
  }

  private doDisconnect(): void {
    this.triggerHaptic();
    const curKind = this.activeSessionKind;
    macshare.disconnectMode(curKind);
    this.refreshAliveSessions();
    if (curKind === 'mac' && this.bgRdpAlive) {
      this.switchToAliveRdp();
      this.showToast('已断开 Mac，自动切回后台 Windows RDP');
      return;
    }
    if (curKind === 'rdp' && this.bgMacAlive) {
      this.switchToAliveMac();
      this.showToast('已断开 RDP，自动切回后台 Mac');
      return;
    }
    this.doDisconnectAll();
  }

  private doDisconnectAll(): void {
    this.shouldAutoReconnect = false;
    this.clearReconnectTimer();
    this.reconnectAttempts = 0;
    this.isAutoReconnecting = false;
    this.lastRdpPassword = '';
    this.clearLongPressTimer();
    this.stopKeyRepeat();
    this.stopPolling();
    this.stopInboxPolling();
    this.pendingInboxItems = [];
    this.rdpInboxItems = [];
    this.releaseAllStickyMods();
    macshare.disconnect();
    this.connected = false;
    this.showSwitcher = false;
    this.showPanel = false;
    this.showKeyboardBar = false;
    this.showVoiceBar = false;
    this.showQuickTypeBar = false;
    this.showVirtualMouse = false;
    this.vMouseDragLock = false;
    this.voiceListening = false;
    this.voiceLiveText = '';
    this.voiceInput.cancel();
    this.restoreVoiceAudioMute();
    this.kbDockMode = 0;
    this.showTopBar = true;
    this.zoomScale = 1.0;
    this.panX = 0;
    this.panY = 0;
    this.fps = 0;
    this.bgMacAlive = false;
    this.bgRdpAlive = false;
    this.statsText = '已断开连接';
  }

  private toggleMute(): void {
    this.audioMuted = !this.audioMuted;
    macshare.setAudioMuted(this.audioMuted);
    this.showToast(this.audioMuted ? '已静音' : '已开启声音');
  }

  private manualRefreshFrame(): void {
    macshare.requestKeyframe();
    this.showToast('正在刷新画面...');
  }

  private toggleStickyMod(bit: number, keysym: number): void {
    if (this.readOnly) return;
    this.triggerHaptic();
    const active = (this.stickyMods & bit) !== 0;
    if (active) {
      this.stickyMods &= ~bit;
      macshare.sendKey(keysym, false);
    } else {
      this.stickyMods |= bit;
      macshare.sendKey(keysym, true);
    }
  }

  private releaseAllStickyMods(): void {
    if ((this.stickyMods & 1) !== 0) macshare.sendKey(0xFFEB, false);
    if ((this.stickyMods & 2) !== 0) macshare.sendKey(0xFFE7, false);
    if ((this.stickyMods & 4) !== 0) macshare.sendKey(0xFFE3, false);
    if ((this.stickyMods & 8) !== 0) macshare.sendKey(0xFFE1, false);
    this.stickyMods = 0;
  }

  private tapQuickKey(k: QuickKey): void {
    if (this.readOnly) return;
    this.triggerHaptic();
    const extraMods = k.mod & ~this.stickyMods;
    macshare.sendKeyTap(k.keysym, extraMods);
    if (this.stickyMods !== 0) {
      this.releaseAllStickyMods();
    }
  }

  private tapMacKey(k: MacKeyDef): void {
    if (this.readOnly) return;
    this.triggerHaptic();
    const shiftHeld = (this.stickyMods & 8) !== 0;
    const ks = (shiftHeld && k.shiftKeysym !== undefined) ? k.shiftKeysym : k.keysym;
    macshare.sendKeyTap(ks, 0);
    if (this.stickyMods !== 0) {
      this.releaseAllStickyMods();
    }
  }

  private stopKeyRepeat(): void {
    if (this.repeatDelayTimer !== -1) {
      clearTimeout(this.repeatDelayTimer);
      this.repeatDelayTimer = -1;
    }
    if (this.repeatIntervalTimer !== -1) {
      clearInterval(this.repeatIntervalTimer);
      this.repeatIntervalTimer = -1;
    }
  }

  private handleRepeatableKeyTouch(e: TouchEvent, keysym: number): void {
    if (this.readOnly) return;
    if (e.type === TouchType.Down) {
      this.stopKeyRepeat();
      this.triggerHaptic();
      macshare.sendKeyTap(keysym, 0);
      this.repeatDelayTimer = setTimeout(() => {
        this.repeatDelayTimer = -1;
        this.repeatIntervalTimer = setInterval(() => {
          macshare.sendKeyTap(keysym, 0);
        }, 65);
      }, 350);
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      this.stopKeyRepeat();
      if (this.stickyMods !== 0) {
        this.releaseAllStickyMods();
      }
    }
  }

  private handleRepeatableScrollTouch(e: TouchEvent, dirSign: number): void {
    e.stopPropagation();
    if (this.readOnly) return;
    // Scale button scroll magnitude with user's scrollSpeedPct (at 1000% default -> 16 ticks per step)
    const stepTicks = Math.max(8, Math.min(24, Math.round((this.scrollSpeedPct / 1000.0) * 16)));
    const dy = dirSign > 0 ? stepTicks : -stepTicks;
    if (e.type === TouchType.Down) {
      this.stopKeyRepeat();
      this.triggerHaptic();
      this.emitScroll(0, dy);
      this.repeatDelayTimer = setTimeout(() => {
        this.repeatDelayTimer = -1;
        this.repeatIntervalTimer = setInterval(() => {
          this.emitScroll(0, dy);
        }, 50);
      }, 150);
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      this.stopKeyRepeat();
    }
  }

  private restoreVoiceAudioMute(): void {
    if (this.voiceTempMuted) {
      this.voiceTempMuted = false;
      macshare.setAudioMuted(this.audioMuted);
    }
  }

  private cancelVoiceInput(): void {
    this.voiceInput.cancel();
    this.voiceListening = false;
    this.showVoiceBar = false;
    this.voiceLiveText = '';
    this.restoreVoiceAudioMute();
  }

  private toggleDirectVoiceInput(): void {
    if (this.readOnly) {
      this.showToast('当前为只读模式');
      return;
    }
    this.triggerHaptic();
    if (this.voiceListening) {
      this.voiceInput.stop();
      return;
    }
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    // Temporarily mute remote Mac audio while recording to prevent echo interference
    if (this.enableAudio && !this.audioMuted && this.activeSessionKind !== 'rdp') {
      this.voiceTempMuted = true;
      macshare.setAudioMuted(true);
    }
    this.voiceLiveText = '';
    this.showQuickTypeBar = false;
    this.showVoiceBar = true;
    this.voiceInput.start(ctx, {
      onStart: () => {
        this.voiceListening = true;
        this.showVoiceBar = true;
      },
      onPartial: (txt: string) => {
        this.voiceLiveText = txt;
      },
      onFinal: (txt: string) => {
        this.voiceLiveText = txt;
        if (txt.length > 0 && this.connected && !this.readOnly) {
          macshare.sendText(txt);
          this.showToast(`语音已发送: ${txt}`);
        }
      },
      onError: (msg: string) => {
        this.showToast(msg, 3000);
      },
      onEnd: () => {
        this.voiceListening = false;
        this.restoreVoiceAudioMute();
        setTimeout(() => {
          if (!this.voiceListening) {
            this.showVoiceBar = false;
            this.voiceLiveText = '';
          }
        }, 600);
      }
    });
  }

  private sendDraftText(): void {
    if (!this.textDraft || this.readOnly) return;
    macshare.sendText(this.textDraft);
    this.textDraft = '';
  }

  private pushDraftClipboard(): void {
    if (!this.textDraft) return;
    macshare.sendClipboard(this.textDraft);
    this.showToast(`已推送到 Mac 剪贴板 (${this.textDraft.length}字)`);
  }

  private pushPhoneClipboardToMac(): void {
    try {
      const pb = pasteboard.getSystemPasteboard();
      const data = pb.getDataSync();
      const txt = data ? data.getPrimaryText() : '';
      if (txt && txt.length > 0) {
        if (txt.length <= 300) {
          macshare.sendText(txt);
          this.showToast(`已直接输入剪贴板内容 (${txt.length}字)`);
        } else {
          macshare.sendClipboard(txt);
          this.showToast(`手机剪贴板已发给远端 (${txt.length}字)`);
        }
      } else {
        this.showToast('手机剪贴板为空');
      }
    } catch (_e) {
      this.showToast('读取手机剪贴板失败');
    }
  }

  private async pullMacClipboard(): Promise<void> {
    let txt = '';
    const h = this.host.trim();
    const tok = SecureVault.loadPassword(h, '__macfs_token__') || this.macFsToken.trim();
    // Prefer live Mac companion service (always returns latest Mac pasteboard via pbpaste)
    if (h && tok) {
      txt = await MacFileClient.getClipboardText(h, tok);
    }
    if (!txt) {
      txt = macshare.getServerClipboard();
    }
    if (txt) {
      this.textDraft = txt;
      try {
        const pbData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, txt);
        pasteboard.getSystemPasteboard().setDataSync(pbData);
        this.showToast(`Mac 剪贴板已同步到手机 (${txt.length}字)`);
      } catch (_e) {
        this.showToast(`已读取 Mac 剪贴板 (${txt.length}字)`);
      }
    } else {
      this.showToast('Mac 剪贴板为空（请先在 Mac 复制文字，或确认文件服务已配对）');
    }
  }

  private setVMouseDragLock(locked: boolean): void {
    if (this.readOnly && locked) return;
    this.vMouseDragLock = locked;
    this.triggerHaptic();
    macshare.sendPointer(this.cursorX, this.cursorY, locked ? 1 : 0);
    if (locked) {
      this.showToast('已按住左键，滑动即可选字/拖拽');
    }
  }

  private handleVMouseWheelTouch(e: TouchEvent): void {
    e.stopPropagation();
    if (this.readOnly) return;
    const touches = e.touches;
    const pt = (touches && touches.length > 0) ? touches[0] : (e.changedTouches && e.changedTouches.length > 0 ? e.changedTouches[0] : null);
    if (!pt) return;
    if (e.type === TouchType.Down) {
      this.vMouseWheelLastY = pt.windowY;
      this.vMouseWheelAccum = 0;
      this.triggerHaptic();
    } else if (e.type === TouchType.Move) {
      const dy = pt.windowY - this.vMouseWheelLastY;
      this.vMouseWheelLastY = pt.windowY;
      this.vMouseWheelAccum += dy;
      const step = Math.max(0.8, this.scrollStepVp());
      let sy = 0;
      while (this.vMouseWheelAccum >= step) { sy += 1; this.vMouseWheelAccum -= step; }
      while (this.vMouseWheelAccum <= -step) { sy -= 1; this.vMouseWheelAccum += step; }
      if (sy !== 0) {
        this.emitScroll(0, sy);
      }
    }
  }

  private handleVMouseBodyTouch(e: TouchEvent): void {
    e.stopPropagation();
    const touches = e.touches;
    const pt = (touches && touches.length > 0) ? touches[0] : (e.changedTouches && e.changedTouches.length > 0 ? e.changedTouches[0] : null);
    if (!pt) return;
    if (e.type === TouchType.Down) {
      this.vMouseMoveLastX = pt.windowX;
      this.vMouseMoveLastY = pt.windowY;
      this.vMouseBodyMoved = false;
    } else if (e.type === TouchType.Move) {
      const dx = pt.windowX - this.vMouseMoveLastX;
      const dy = pt.windowY - this.vMouseMoveLastY;
      this.vMouseMoveLastX = pt.windowX;
      this.vMouseMoveLastY = pt.windowY;
      if (Math.abs(dx) > 1.5 || Math.abs(dy) > 1.5) {
        this.vMouseBodyMoved = true;
      }
      // 同步移动环形虚拟鼠标盘位置
      this.vMouseX = Math.max(0, Math.min(Math.max(0, this.screenW - 168), this.vMouseX + dx));
      this.vMouseY = Math.max(44, Math.min(Math.max(44, this.screenH - 168), this.vMouseY + dy));
      // 同时 1:1 带动远端鼠标光标移动（拖选锁开启时按住左键选字/拖窗口）
      if (!this.readOnly && this.areaW > 0 && this.areaH > 0) {
        this.cursorX = this.clamp01(this.cursorX + dx / (this.areaW * this.zoomScale));
        this.cursorY = this.clamp01(this.cursorY + dy / (this.areaH * this.zoomScale));
        const now = Date.now();
        if ((now - this.lastMoveSendMs) >= MOVE_THROTTLE_MS) {
          this.lastMoveSendMs = now;
          macshare.sendPointer(this.cursorX, this.cursorY, this.vMouseDragLock ? 1 : 0);
        }
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (!this.readOnly) {
        if (!this.vMouseBodyMoved) {
          // 轻点中间圆圈 = 左键单击
          this.triggerHaptic();
          if (this.vMouseDragLock) {
            this.setVMouseDragLock(false);
          } else {
            macshare.clickAtCursor(1);
          }
        } else {
          macshare.sendPointer(this.cursorX, this.cursorY, this.vMouseDragLock ? 1 : 0);
        }
      }
    }
  }

  // 经典环形跟随式虚拟鼠标盘（中间圆圈拖动移动鼠标 / 左侧左键 / 右侧右键 / 上方拖选锁 / 下方滚轮）
  @Builder
  VirtualMouseOverlay() {
    Stack({ alignContent: Alignment.Center }) {
      // 正上方小圆：拖选锁（点一下按住左键，拖动中间圆圈直接框选文字/拖窗口）
      Stack() {
        Text(this.vMouseDragLock ? '锁' : '选')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.vMouseDragLock ? '#FFFFFF' : '#374151')
      }
      .width(34)
      .height(34)
      .borderRadius(17)
      .backgroundColor(this.vMouseDragLock ? '#D90A59F7' : '#B8C4CDD5')
      .border({ width: 1.5, color: this.vMouseDragLock ? '#FFFFFF' : '#994B5563' })
      .position({ x: 67, y: 4 })
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
      .onClick(() => this.setVMouseDragLock(!this.vMouseDragLock))

      // 右上角小圆：关闭虚拟鼠标
      Stack() {
        SymbolGlyph($r('sys.symbol.xmark'))
          .fontSize(12)
          .fontColor(['#1F2937'])
      }
      .width(26)
      .height(26)
      .borderRadius(13)
      .backgroundColor('#C8C4CDD5')
      .border({ width: 1.2, color: '#884B5563' })
      .position({ x: 136, y: 4 })
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
      .onClick(() => {
        if (this.vMouseDragLock) this.setVMouseDragLock(false);
        this.showVirtualMouse = false;
      })

      // 左侧大弧形条：鼠标左键（轻点单击，按住不放持续左键）
      Stack() {
        Text('左')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.vMouseDragLock ? '#FFFFFF' : '#374151')
      }
      .width(34)
      .height(92)
      .borderRadius({ topLeft: 28, bottomLeft: 28, topRight: 16, bottomRight: 16 })
      .backgroundColor(this.vMouseDragLock ? '#D90A59F7' : '#B8C4CDD5')
      .border({ width: 1.5, color: this.vMouseDragLock ? '#FFFFFF' : '#994B5563' })
      .position({ x: 10, y: 38 })
      .onTouch((e: TouchEvent) => {
        e.stopPropagation();
        if (this.readOnly) return;
        if (e.type === TouchType.Down) {
          this.triggerHaptic();
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
        } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
          if (!this.vMouseDragLock) {
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
          }
        }
      })

      // 正中间大圆圈：按住拖动实时移动鼠标（+ 同步移动盘身），轻点=左键单击
      Stack() {
        Column()
          .width(10)
          .height(10)
          .borderRadius(5)
          .backgroundColor('#66374151')
      }
      .width(64)
      .height(64)
      .borderRadius(32)
      .backgroundColor('#C4C4CDD5')
      .border({ width: 1.8, color: '#AA4B5563' })
      .shadow({ radius: 10, color: '#26000000', offsetX: 0, offsetY: 3 })
      .onTouch((e: TouchEvent) => this.handleVMouseBodyTouch(e))

      // 右侧大弧形条：鼠标右键（若处于拖选锁定，先自动结束锁定抬起左键再弹出右键菜单）
      Stack() {
        Text('右')
          .fontSize(12)
          .fontWeight(FontWeight.Medium)
          .fontColor('#374151')
      }
      .width(34)
      .height(92)
      .borderRadius({ topLeft: 16, bottomLeft: 16, topRight: 28, bottomRight: 28 })
      .backgroundColor('#B8C4CDD5')
      .border({ width: 1.5, color: '#994B5563' })
      .position({ x: 124, y: 38 })
      .onTouch((e: TouchEvent) => {
        e.stopPropagation();
        if (this.readOnly) return;
        if (e.type === TouchType.Down) {
          this.triggerHaptic();
          if (this.vMouseDragLock) {
            this.vMouseDragLock = false;
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
            setTimeout(() => {
              macshare.clickAtCursor(2);
            }, 25);
          } else {
            macshare.clickAtCursor(2);
          }
        }
      })

      // 正下方滚轮圆钮（三条横纹图标，上下滑动即平滑滚轮）
      Column({ space: 2.5 }) {
        Column().width(10).height(2).borderRadius(1).backgroundColor('#374151')
        Column().width(12).height(2).borderRadius(1).backgroundColor('#374151')
        Column().width(10).height(2).borderRadius(1).backgroundColor('#374151')
      }
      .width(36)
      .height(36)
      .justifyContent(FlexAlign.Center)
      .borderRadius(18)
      .backgroundColor('#B8C4CDD5')
      .border({ width: 1.5, color: '#994B5563' })
      .position({ x: 66, y: 128 })
      .onTouch((e: TouchEvent) => this.handleVMouseWheelTouch(e))
    }
    .width(168)
    .height(168)
    .position({ x: this.vMouseX, y: this.vMouseY })
    .hitTestBehavior(HitTestMode.Transparent)
  }

  private activeBottomInset(): number {
    const customKb = (this.connected && this.kbDockMode === 2) ? this.kbHeight : 0;
    return customKb + this.imeHeightVp;
  }

  private cursorScreenX(): number {
    const unzoomedX = this.videoX + this.cursorX * this.areaW;
    const cx = this.videoX + this.areaW * 0.5;
    return (unzoomedX - cx) * this.zoomScale + cx + this.panX;
  }

  private cursorScreenY(): number {
    const unzoomedY = this.videoY + this.cursorY * this.areaH;
    const cy = this.videoY + this.areaH * 0.5;
    return (unzoomedY - cy) * this.zoomScale + cy + this.panY;
  }

  // 共用浅色分组设置卡片（用于「设置」Tab 与会话中「设置」弹窗）
  @Builder
  SettingsCards() {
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
                if (!this.connected && this.screenW > 0 && this.screenH > 0) {
                  this.videoAspect = this.screenW / this.screenH;
                }
                this.savePreferences();
              })
            Button('Mac 物理屏')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(!this.useVirtualDisplay ? '#FFFFFF' : '#374151')
              .backgroundColor(!this.useVirtualDisplay ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.useVirtualDisplay = false; this.savePreferences(); })
          }.width('100%')
        }.width('100%')

        Column({ space: 6 }) {
          Text('视频编码').fontSize(12).fontColor('#6B7280').width('100%')
          Row({ space: 8 }) {
            Button('HEVC 4:2:0')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.codec === 'hevc' ? '#FFFFFF' : '#374151')
              .backgroundColor(this.codec === 'hevc' ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.codec = 'hevc'; this.savePreferences(); })
            Button('H.264 4:2:0')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.codec === 'avc' ? '#FFFFFF' : '#374151')
              .backgroundColor(this.codec === 'avc' ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.codec = 'avc'; this.savePreferences(); })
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
              .onClick(() => { this.renderScale = 0.5; this.savePreferences(); })
            Button('0.75x 清晰')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.renderScale === 0.75 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.renderScale === 0.75 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.renderScale = 0.75; this.savePreferences(); })
            Button('1.0x 原生')
              .fontSize(12).height(34).layoutWeight(1)
              .borderRadius(17)
              .fontColor(this.renderScale === 1.0 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.renderScale === 1.0 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.renderScale = 1.0; this.savePreferences(); })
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
              this.savePreferences();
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
              this.savePreferences();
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
              this.savePreferences();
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
              this.savePreferences();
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
              this.savePreferences();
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
              this.savePreferences();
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
              this.savePreferences();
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
              this.savePreferences();
            })
          Row({ space: 6 }) {
            Button('500%').fontSize(11).height(30).layoutWeight(1).borderRadius(15)
              .fontColor(this.scrollSpeedPct === 500 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.scrollSpeedPct === 500 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.scrollSpeedPct = 500; this.savePreferences(); })
            Button('1000%').fontSize(11).height(30).layoutWeight(1).borderRadius(15)
              .fontColor(this.scrollSpeedPct === 1000 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.scrollSpeedPct === 1000 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.scrollSpeedPct = 1000; this.savePreferences(); })
            Button('1500%').fontSize(11).height(30).layoutWeight(1).borderRadius(15)
              .fontColor(this.scrollSpeedPct === 1500 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.scrollSpeedPct === 1500 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.scrollSpeedPct = 1500; this.savePreferences(); })
            Button('2000%').fontSize(11).height(30).layoutWeight(1).borderRadius(15)
              .fontColor(this.scrollSpeedPct === 2000 ? '#FFFFFF' : '#374151')
              .backgroundColor(this.scrollSpeedPct === 2000 ? '#0A59F7' : '#F3F4F6')
              .onClick(() => { this.scrollSpeedPct = 2000; this.savePreferences(); })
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
            Text('顶部栏显示编码、分辨率、帧率与丢包').fontSize(11).fontColor('#6B7280')
          }.alignItems(HorizontalAlign.Start).layoutWeight(1)
          Toggle({ type: ToggleType.Switch, isOn: this.showStatsHud })
            .selectedColor('#0A59F7')
            .onChange((isOn: boolean) => {
              this.showStatsHud = isOn;
              this.savePreferences();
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
              this.savePreferences();
            })
        }.width('100%')
      }
      .width('100%')
      .padding(16)
      .borderRadius(20)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })
    }
    .width('100%')
  }

  // 首页 Tab 0: 远程主机（简洁卡片列表 + 搜索 + 局域网发现 + FAB 添加）
  @Builder
  HomeHostTab() {
    Column({ space: 14 }) {
      // 顶部标题行
      Row() {
        Text('远程主机')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .layoutWeight(1)

        Row({ space: 6 }) {
          Column()
            .width(8)
            .height(8)
            .borderRadius(4)
            .backgroundColor(this.scanningLan ? '#0A59F7' : '#9CA3AF')
          Text(this.scanningLan ? '扫描局域网...' : '发现局域网')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor('#1F2937')
        }
        .height(36)
        .padding({ left: 14, right: 14 })
        .borderRadius(18)
        .backgroundColor('#FFFFFF')
        .shadow({ radius: 10, color: '#12000000', offsetX: 0, offsetY: 2 })
        .onClick(() => {
          if (this.scanningLan) {
            this.stopLanScan();
          } else {
            this.startLanScan();
          }
        })
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      // 白色胶囊搜索栏
      Row({ space: 8 }) {
        Text('🔍')
          .fontSize(15)
          .fontColor('#9CA3AF')
        TextInput({ placeholder: '搜索主机名称、IP 或账号...', text: this.searchQuery })
          .backgroundColor('#00000000')
          .fontColor('#111827')
          .placeholderColor('#9CA3AF')
          .fontSize(15)
          .height(42)
          .padding(0)
          .layoutWeight(1)
          .onChange((v: string) => { this.searchQuery = v; })
        if (this.searchQuery.length > 0) {
          Text('✕')
            .fontSize(13)
            .fontColor('#9CA3AF')
            .padding({ left: 6, right: 4 })
            .onClick(() => { this.searchQuery = ''; })
        }
      }
      .width('100%')
      .height(46)
      .padding({ left: 16, right: 14 })
      .borderRadius(23)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })

      // Mac 屏幕共享主机分组卡片
      Column({ space: 12 }) {
        Row() {
          Column({ space: 2 }) {
            Text('Mac 屏幕共享')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor('#111827')
            Text(`${this.filteredHosts().length} 台主机 · 4:2:0 高性能直连`)
              .fontSize(12)
              .fontColor('#6B7280')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.filteredHosts().length > 0) {
            Stack() {
              SymbolGlyph($r('sys.symbol.bolt_fill'))
                .fontSize(20)
                .fontColor(['#0A59F7'])
            }
            .width(42)
            .height(42)
            .borderRadius(21)
            .backgroundColor('#FFFFFF')
            .shadow({ radius: 6, color: '#0F000000', offsetX: 0, offsetY: 2 })
            .onClick(() => this.quickConnectProfile(this.filteredHosts()[0]))
          }
        }
        .width('100%')

        if (this.filteredHosts().length === 0) {
          Column({ space: 8 }) {
            Text('🖥')
              .fontSize(32)
            Text(this.searchQuery.trim() ? '未找到匹配的主机' : '暂无已保存的 Mac 主机')
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor('#374151')
            Text(this.searchQuery.trim()
              ? '请尝试更换搜索关键词'
              : '点击右下角 + 添加 Mac，或点击右上角「发现局域网」')
              .fontSize(12)
              .fontColor('#9CA3AF')
              .textAlign(TextAlign.Center)
          }
          .width('100%')
          .padding({ top: 26, bottom: 26, left: 16, right: 16 })
          .borderRadius(18)
          .backgroundColor('#FFFFFF')
        } else {
          Column({ space: 10 }) {
            ForEach(this.filteredHosts(), (item: HostProfile) => {
              Row({ space: 12 }) {
                // 蓝色圆角图标方块
                Stack() {
                  Text('🖥')
                    .fontSize(20)
                }
                .width(44)
                .height(44)
                .borderRadius(13)
                .backgroundColor('#0A59F7')

                // 主机信息
                Column({ space: 3 }) {
                  Text(item.alias ? item.alias : item.username)
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#111827')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`${item.useVirtualDisplay !== false ? '虚拟屏' : '物理屏'} · ${(item.codec || this.codec).toUpperCase()}`)
                    .fontSize(12)
                    .fontColor('#6B7280')
                  Text(`${item.username}@${item.host}`)
                    .fontSize(12)
                    .fontColor('#9CA3AF')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                // 快速连接闪电按钮
                Stack() {
                  SymbolGlyph($r('sys.symbol.bolt_fill'))
                    .fontSize(22)
                    .fontColor(['#0A59F7'])
                }
                .width(44)
                .height(44)
                .borderRadius(22)
                .backgroundColor('#EFF6FF')
                .onClick(() => this.quickConnectProfile(item))

                // 更多 / 编辑按钮
                Stack() {
                  SymbolGlyph($r('sys.symbol.dot_grid_2x2'))
                    .fontSize(20)
                    .fontColor(['#374151'])
                }
                .width(44)
                .height(44)
                .borderRadius(22)
                .backgroundColor('#F3F4F6')
                .onClick(() => this.openEditHostModal(this.findHostIndex(item), item))
              }
              .width('100%')
              .padding({ left: 14, right: 12, top: 14, bottom: 14 })
              .borderRadius(18)
              .backgroundColor('#FFFFFF')
              .onClick(() => this.quickConnectProfile(item))
            }, (item: HostProfile) => `${item.username}@${item.host}_${item.alias || ''}`)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding(14)
      .borderRadius(22)
      .backgroundColor('#ECEFF4')

      // RDP Windows 远程桌面分组卡片
      Column({ space: 12 }) {
        Row() {
          Column({ space: 2 }) {
            Text('RDP')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor('#111827')
            Text(`${this.filteredRdpHosts().length} 台主机 · Windows 远程桌面`)
              .fontSize(12)
              .fontColor('#6B7280')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.filteredRdpHosts().length > 0) {
            Stack() {
              SymbolGlyph($r('sys.symbol.bolt_fill'))
                .fontSize(20)
                .fontColor(['#0A59F7'])
            }
            .width(42)
            .height(42)
            .borderRadius(21)
            .backgroundColor('#FFFFFF')
            .shadow({ radius: 6, color: '#0F000000', offsetX: 0, offsetY: 2 })
            .onClick(() => this.quickConnectRdp(this.filteredRdpHosts()[0]))
          } else {
            Stack() {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(20)
                .fontColor(['#0A59F7'])
            }
            .width(42)
            .height(42)
            .borderRadius(21)
            .backgroundColor('#FFFFFF')
            .shadow({ radius: 6, color: '#0F000000', offsetX: 0, offsetY: 2 })
            .onClick(() => this.openAddHostModal('', '', 'rdp'))
          }
        }
        .width('100%')

        if (this.filteredRdpHosts().length === 0) {
          Row({ space: 12 }) {
            Stack() {
              Text('⊞')
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor('#0A59F7')
            }
            .width(42)
            .height(42)
            .borderRadius(12)
            .backgroundColor('#EFF6FF')

            Column({ space: 2 }) {
              Text(this.searchQuery.trim() ? '未找到匹配的 Windows 主机' : '添加 Windows 远程桌面')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor('#374151')
              Text(this.searchQuery.trim() ? '请更换搜索词' : '支持 Windows 10/11/Server (TLS + NLA)')
                .fontSize(12)
                .fontColor('#9CA3AF')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding(14)
          .borderRadius(18)
          .backgroundColor('#FFFFFF')
          .onClick(() => this.openAddHostModal('', '', 'rdp'))
        } else {
          Column({ space: 10 }) {
            ForEach(this.filteredRdpHosts(), (item: RdpHostProfile) => {
              Row({ space: 12 }) {
                Stack() {
                  Text('⊞')
                    .fontSize(20)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#FFFFFF')
                }
                .width(44)
                .height(44)
                .borderRadius(13)
                .backgroundColor('#0A59F7')

                Column({ space: 3 }) {
                  Text(item.alias ? item.alias : item.username)
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#111827')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`RDP ${item.username}@${item.host}:${item.port}`)
                    .fontSize(12)
                    .fontColor('#6B7280')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Stack() {
                  SymbolGlyph($r('sys.symbol.bolt_fill'))
                    .fontSize(22)
                    .fontColor(['#0A59F7'])
                }
                .width(44)
                .height(44)
                .borderRadius(22)
                .backgroundColor('#EFF6FF')
                .onClick(() => this.quickConnectRdp(item))

                Stack() {
                  SymbolGlyph($r('sys.symbol.dot_grid_2x2'))
                    .fontSize(20)
                    .fontColor(['#374151'])
                }
                .width(44)
                .height(44)
                .borderRadius(22)
                .backgroundColor('#F3F4F6')
                .onClick(() => this.openEditRdpModal(this.findRdpHostIndex(item), item))
              }
              .width('100%')
              .padding({ left: 14, right: 12, top: 14, bottom: 14 })
              .borderRadius(18)
              .backgroundColor('#FFFFFF')
              .onClick(() => this.quickConnectRdp(item))
            }, (item: RdpHostProfile) => `rdp_${item.username}@${item.host}:${item.port}_${item.alias || ''}`)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding(14)
      .borderRadius(22)
      .backgroundColor('#ECEFF4')

      // SSH 终端与服务器分组卡片
      Column({ space: 12 }) {
        Row() {
          Column({ space: 2 }) {
            Text('SSH 终端与服务器')
              .fontSize(17)
              .fontWeight(FontWeight.Bold)
              .fontColor('#111827')
            Text(`${this.filteredSshHosts().length} 台主机 · 原生 SSH-2 终端`)
              .fontSize(12)
              .fontColor('#6B7280')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.filteredSshHosts().length > 0) {
            Stack() {
              SymbolGlyph($r('sys.symbol.bolt_fill'))
                .fontSize(20)
                .fontColor(['#0A59F7'])
            }
            .width(42)
            .height(42)
            .borderRadius(21)
            .backgroundColor('#FFFFFF')
            .shadow({ radius: 6, color: '#0F000000', offsetX: 0, offsetY: 2 })
            .onClick(() => this.quickConnectSsh(this.filteredSshHosts()[0]))
          } else {
            Stack() {
              SymbolGlyph($r('sys.symbol.plus'))
                .fontSize(20)
                .fontColor(['#0A59F7'])
            }
            .width(42)
            .height(42)
            .borderRadius(21)
            .backgroundColor('#FFFFFF')
            .shadow({ radius: 6, color: '#0F000000', offsetX: 0, offsetY: 2 })
            .onClick(() => this.openAddHostModal('', '', 'ssh'))
          }
        }
        .width('100%')

        if (this.filteredSshHosts().length === 0) {
          Row({ space: 12 }) {
            Stack() {
              Text('>_')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor('#0A59F7')
            }
            .width(42)
            .height(42)
            .borderRadius(12)
            .backgroundColor('#EFF6FF')

            Column({ space: 2 }) {
              Text(this.searchQuery.trim() ? '未找到匹配的 SSH 主机' : '添加 SSH 终端主机')
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor('#374151')
              Text(this.searchQuery.trim() ? '请更换搜索词' : '支持 macOS / Linux OpenSSH 交互式终端')
                .fontSize(12)
                .fontColor('#9CA3AF')
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding(14)
          .borderRadius(18)
          .backgroundColor('#FFFFFF')
          .onClick(() => this.openAddHostModal('', '', 'ssh'))
        } else {
          Column({ space: 10 }) {
            ForEach(this.filteredSshHosts(), (item: SshHostProfile) => {
              Row({ space: 12 }) {
                Stack() {
                  Text('>_')
                    .fontSize(17)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#FFFFFF')
                }
                .width(44)
                .height(44)
                .borderRadius(13)
                .backgroundColor('#0A59F7')

                Column({ space: 3 }) {
                  Text(item.alias ? item.alias : item.username)
                    .fontSize(16)
                    .fontWeight(FontWeight.Bold)
                    .fontColor('#111827')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(`SSH ${item.username}@${item.host}:${item.port}`)
                    .fontSize(12)
                    .fontColor('#6B7280')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Stack() {
                  SymbolGlyph($r('sys.symbol.bolt_fill'))
                    .fontSize(22)
                    .fontColor(['#0A59F7'])
                }
                .width(44)
                .height(44)
                .borderRadius(22)
                .backgroundColor('#EFF6FF')
                .onClick(() => this.quickConnectSsh(item))

                Stack() {
                  SymbolGlyph($r('sys.symbol.dot_grid_2x2'))
                    .fontSize(20)
                    .fontColor(['#374151'])
                }
                .width(44)
                .height(44)
                .borderRadius(22)
                .backgroundColor('#F3F4F6')
                .onClick(() => this.openEditSshModal(this.findSshHostIndex(item), item))
              }
              .width('100%')
              .padding({ left: 14, right: 12, top: 14, bottom: 14 })
              .borderRadius(18)
              .backgroundColor('#FFFFFF')
              .onClick(() => this.quickConnectSsh(item))
            }, (item: SshHostProfile) => `ssh_${item.username}@${item.host}:${item.port}_${item.alias || ''}`)
          }
          .width('100%')
        }
      }
      .width('100%')
      .padding(14)
      .borderRadius(22)
      .backgroundColor('#ECEFF4')

      // 局域网发现卡片（仅在扫描中或发现设备时显示）
      if (this.scanningLan || this.filteredDiscovered().length > 0) {
        Column({ space: 10 }) {
          Row() {
            Text('局域网发现的 Mac')
              .fontSize(15)
              .fontWeight(FontWeight.Bold)
              .fontColor('#111827')
              .layoutWeight(1)
            Text(this.scanningLan ? 'mDNS 搜索中...' : `${this.filteredDiscovered().length} 台`)
              .fontSize(12)
              .fontColor('#0A59F7')
          }.width('100%')

          if (this.filteredDiscovered().length === 0) {
            Text('正在局域网中查找开启了「屏幕共享」的 Mac...')
              .fontSize(12)
              .fontColor('#6B7280')
              .width('100%')
              .padding({ top: 6, bottom: 6 })
          } else {
            ForEach(this.filteredDiscovered(), (m: DiscoveredMac) => {
              Row({ space: 12 }) {
                Stack() {
                  Text('')
                    .fontSize(18)
                    .fontColor('#059669')
                }
                .width(38)
                .height(38)
                .borderRadius(11)
                .backgroundColor('#ECFDF5')

                Column({ space: 2 }) {
                  Text(m.name)
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#111827')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(m.ip)
                    .fontSize(12)
                    .fontColor('#6B7280')
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Button('添加')
                  .fontSize(12)
                  .fontColor('#0A59F7')
                  .height(32)
                  .padding({ left: 12, right: 12 })
                  .borderRadius(16)
                  .backgroundColor('#EFF6FF')
                  .onClick(() => this.openAddHostModal(m.name, m.ip))
              }
              .width('100%')
              .padding(12)
              .borderRadius(16)
              .backgroundColor('#F9FAFB')
              .onClick(() => this.openAddHostModal(m.name, m.ip))
            }, (m: DiscoveredMac) => m.ip)
          }
        }
        .width('100%')
        .padding(16)
        .borderRadius(20)
        .backgroundColor('#FFFFFF')
        .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })
      }
    }
    .width('100%')
  }

  // 首页 Tab 1: 独立设置页
  @Builder
  HomeSettingsTab() {
    Column({ space: 14 }) {
      Row() {
        Text('设置')
          .fontSize(28)
          .fontWeight(FontWeight.Bold)
          .fontColor('#111827')
          .layoutWeight(1)
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      this.SettingsCards()
    }
    .width('100%')
  }

  // 未连接时的全屏浅色主页（盖在常驻 XComponent 之上，确保 Surface 不被销毁）
  @Builder
  HomeOverlay() {
    Stack({ alignContent: Alignment.Bottom }) {
      Scroll() {
        Column() {
          if (this.homeTab === 0) {
            this.HomeHostTab()
          } else {
            this.HomeSettingsTab()
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 44, bottom: 112 })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .align(Alignment.Top)

      // 右下角蓝色圆形 + FAB（仅在远程主机页显示）
      if (this.homeTab === 0) {
        Row() {
          Blank()
          Stack() {
            SymbolGlyph($r('sys.symbol.plus'))
              .fontSize(28)
              .fontColor(['#FFFFFF'])
          }
          .width(58)
          .height(58)
          .borderRadius(29)
          .backgroundColor('#0A59F7')
          .shadow({ radius: 18, color: '#4D0A59F7', offsetX: 0, offsetY: 6 })
          .onClick(() => this.openAddHostModal())
        }
        .width('100%')
        .padding({ right: 20, bottom: 96 })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      // 底部居中悬浮胶囊导航栏（主机 / 设置）
      Row({ space: 12 }) {
        Column({ space: 2 }) {
          Text('🏠')
            .fontSize(20)
            .opacity(this.homeTab === 0 ? 1.0 : 0.45)
          Text('主机')
            .fontSize(10)
            .fontWeight(this.homeTab === 0 ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.homeTab === 0 ? '#0A59F7' : '#6B7280')
        }
        .width(84)
        .height(48)
        .justifyContent(FlexAlign.Center)
        .borderRadius(24)
        .backgroundColor(this.homeTab === 0 ? '#EFF6FF' : '#00000000')
        .onClick(() => { this.homeTab = 0; })

        Column({ space: 2 }) {
          Text('⚙️')
            .fontSize(20)
            .opacity(this.homeTab === 1 ? 1.0 : 0.45)
          Text('设置')
            .fontSize(10)
            .fontWeight(this.homeTab === 1 ? FontWeight.Bold : FontWeight.Normal)
            .fontColor(this.homeTab === 1 ? '#0A59F7' : '#6B7280')
        }
        .width(84)
        .height(48)
        .justifyContent(FlexAlign.Center)
        .borderRadius(24)
        .backgroundColor(this.homeTab === 1 ? '#EFF6FF' : '#00000000')
        .onClick(() => { this.homeTab = 1; })
      }
      .padding({ left: 10, right: 10, top: 6, bottom: 6 })
      .borderRadius(32)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 20, color: '#1F000000', offsetX: 0, offsetY: 6 })
      .margin({ bottom: 22 })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#F3F5F8')
  }

  // 添加 / 编辑远程主机弹窗（支持 Mac 屏幕共享 & SSH 终端）
  @Builder
  HostEditorModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => { this.showHostModal = false; })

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
          .onClick(() => { this.showHostModal = false; })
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
                ? 'Mac 局域网 IP（例如 192.168.10.120）'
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
              this.savePreferences();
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
          .onClick(() => this.saveHostFromModal(true))

        Row({ space: 10 }) {
          Button('仅保存')
            .fontSize(13)
            .height(38)
            .layoutWeight(1)
            .borderRadius(19)
            .fontColor('#374151')
            .backgroundColor('#F3F4F6')
            .onClick(() => this.saveHostFromModal(false))

          if (this.editingHostIndex >= 0 && (this.formProtocol === 'rdp' || this.formProtocol === 'ssh')) {
            Button('重置指纹')
              .fontSize(13)
              .height(38)
              .layoutWeight(1)
              .borderRadius(19)
              .fontColor('#D97706')
              .backgroundColor('#FEF3C7')
              .onClick(() => this.resetEditingHostFingerprint())
          }

          if (this.editingHostIndex >= 0) {
            Button('删除主机')
              .fontSize(13)
              .height(38)
              .layoutWeight(1)
              .borderRadius(19)
              .fontColor('#DC2626')
              .backgroundColor('#FEE2E2')
              .onClick(() => this.deleteEditingHost())
          }
        }.width('100%')
      }
      .width('90%')
      .constraintSize({ maxWidth: 420 })
      .padding(20)
      .borderRadius(24)
      .backgroundColor('#FFFFFF')
      .shadow({ radius: 24, color: '#33000000', offsetX: 0, offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }

  // 全屏交互式 SSH 终端页面
  @Builder
  SshTerminalOverlay() {
    Column() {
      // 顶部状态与工具栏
      Row({ space: 6 }) {
        Column()
          .width(8)
          .height(8)
          .borderRadius(4)
          .backgroundColor(this.sshConnected ? '#10B981' : '#F59E0B')

        Column({ space: 1 }) {
          Text(this.sshTitle)
            .fontSize(13)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F3F4F6')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.sshStateText)
            .fontSize(10)
            .fontColor(this.sshConnected ? '#34D399' : '#FBBF24')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Button('A-')
          .fontSize(11).height(28).padding({ left: 7, right: 7 })
          .backgroundColor('#30363D').fontColor('#E5E7EB')
          .onClick(() => {
            if (this.sshFontSize > 10) {
              this.sshFontSize -= 1;
              this.savePreferences();
              macshare.sshResize(this.calcSshCols(), this.calcSshRows());
            }
          })

        Button('A+')
          .fontSize(11).height(28).padding({ left: 7, right: 7 })
          .backgroundColor('#30363D').fontColor('#E5E7EB')
          .onClick(() => {
            if (this.sshFontSize < 22) {
              this.sshFontSize += 1;
              this.savePreferences();
              macshare.sshResize(this.calcSshCols(), this.calcSshRows());
            }
          })

        Button('清屏')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor('#30363D').fontColor('#E5E7EB')
          .onClick(() => { this.sshOutput = ''; })

        Button('复制')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor('#30363D').fontColor('#E5E7EB')
          .onClick(() => this.copySshOutput())

        Button('文件')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor('#0F766E').fontColor('#FFFFFF')
          .onClick(() => this.openFileModal())

        Button(this.aliveSessionCount() > 1 ? `切换(${this.aliveSessionCount()})` : '切换')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor(this.aliveSessionCount() > 1 ? '#0284C7' : '#30363D').fontColor('#FFFFFF')
          .onClick(() => this.openSwitcher())

        Button('断开')
          .fontSize(11).height(28).padding({ left: 8, right: 8 })
          .backgroundColor('#DC2626').fontColor('#FFFFFF')
          .onClick(() => this.doSshDisconnect())
      }
      .width('100%')
      .padding({ left: 12, right: 12, top: 40, bottom: 10 })
      .backgroundColor('#161B22')

      // 终端输出滚动区
      Scroll(this.sshScroller) {
        Text(this.sshOutput)
          .width('100%')
          .fontSize(this.sshFontSize)
          .lineHeight(this.sshFontSize * 1.45)
          .fontFamily('monospace')
          .fontColor('#E6EDF3')
          .copyOption(CopyOptions.LocalDevice)
          .padding({ left: 12, right: 12, top: 10, bottom: 16 })
      }
      .width('100%')
      .layoutWeight(1)
      .align(Alignment.TopStart)
      .backgroundColor('#0D1117')
      .scrollBar(BarState.Auto)

      // 底部快捷控制键 + 命令行输入栏（自动避让系统输入法）
      Column({ space: 6 }) {
        Scroll() {
          Row({ space: 6 }) {
            ForEach(SSH_QUICK_KEYS, (k: SshQuickKey) => {
              Button(k.label)
                .fontSize(12)
                .height(30)
                .padding({ left: 10, right: 10 })
                .borderRadius(8)
                .fontColor('#E6EDF3')
                .backgroundColor('#21262D')
                .onClick(() => this.sendSshSeq(k.seq))
            }, (k: SshQuickKey) => k.label)
          }
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')

        Row({ space: 6 }) {
          TextInput({ placeholder: '输入命令后回车发送...', text: this.sshInput })
            .height(38)
            .fontSize(14)
            .fontFamily('monospace')
            .borderRadius(10)
            .backgroundColor('#0D1117')
            .fontColor('#FFFFFF')
            .placeholderColor('#6E7681')
            .layoutWeight(1)
            .onChange((v: string) => { this.sshInput = v; })
            .onSubmit(() => this.sendSshCommandLine())

          Button('回车')
            .fontSize(12)
            .height(38)
            .padding({ left: 12, right: 12 })
            .borderRadius(10)
            .fontColor('#FFFFFF')
            .backgroundColor('#0A59F7')
            .onClick(() => this.sendSshCommandLine())

          PasteButton({ text: PasteDescription.PASTE })
            .height(38)
            .fontSize(11)
            .backgroundColor('#238636')
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.pasteToSsh();
              } else {
                this.showToast('未获剪贴板权限');
              }
            })
        }
        .width('100%')
      }
      .width('100%')
      .padding({ left: 10, right: 10, top: 8, bottom: 12 + this.imeHeightVp })
      .backgroundColor('#161B22')
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#0D1117')
  }

  // 会话中弹出的设置弹窗
  @Builder
  SessionSettingsModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => { this.showPanel = false; })

      Column({ space: 12 }) {
        Row() {
          Text('会话设置')
            .fontSize(18)
            .fontWeight(FontWeight.Bold)
            .fontColor('#111827')
            .layoutWeight(1)
          Button('完成')
            .fontSize(13)
            .height(32)
            .padding({ left: 14, right: 14 })
            .borderRadius(16)
            .fontColor('#FFFFFF')
            .backgroundColor('#0A59F7')
            .onClick(() => { this.showPanel = false; })
        }.width('100%')

        Scroll() {
          this.SettingsCards()
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
      }
      .width('92%')
      .height('80%')
      .constraintSize({ maxWidth: 460 })
      .padding(16)
      .borderRadius(24)
      .backgroundColor('#F3F5F8')
      .shadow({ radius: 24, color: '#33000000', offsetX: 0, offsetY: 8 })
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  buildFileTransferModal() {
    Stack({ alignContent: Alignment.Center }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#73000000')
        .onClick(() => this.closeFileModal())

      Column({ space: 10 }) {
        // Header
        Row({ space: 8 }) {
          Column({ space: 2 }) {
            Text(this.rdpShareMode ? 'Windows 共享盘' : (this.macFsMode ? 'Mac 安全文件传输' : '文件传输 (SFTP)'))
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
              .onClick(() => { this.pickAndAddToRdpShare(); })

            Button('刷新')
              .fontSize(11)
              .height(30)
              .padding({ left: 9, right: 9 })
              .borderRadius(15)
              .backgroundColor('#374151')
              .fontColor('#E5E7EB')
              .onClick(() => this.refreshRdpShareList())
          } else if (this.macFsMode) {
            Button('上传')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .borderRadius(15)
              .backgroundColor('#2563EB')
              .fontColor('#FFFFFF')
              .enabled(this.macFsOnline && !this.macFsNeedToken && !this.macFsBusy)
              .onClick(() => { this.pickAndUploadMacFs(); })

            Button('刷新')
              .fontSize(11)
              .height(30)
              .padding({ left: 9, right: 9 })
              .borderRadius(15)
              .backgroundColor('#374151')
              .fontColor('#E5E7EB')
              .enabled(!this.macFsBusy)
              .onClick(() => {
                if (this.macFsToken) {
                  this.loadMacFsDir(this.macFsPath);
                } else {
                  MacFileClient.ping(this.host.trim()).then((ok: boolean) => { this.macFsOnline = ok; });
                }
              })
          } else {
            Button('上传')
              .fontSize(12)
              .height(30)
              .padding({ left: 12, right: 12 })
              .borderRadius(15)
              .backgroundColor('#2563EB')
              .fontColor('#FFFFFF')
              .enabled(this.sftpConnected && !this.sftpBusy)
              .onClick(() => { this.pickAndUploadFile(); })

            Button('刷新')
              .fontSize(11)
              .height(30)
              .padding({ left: 9, right: 9 })
              .borderRadius(15)
              .backgroundColor('#374151')
              .fontColor('#E5E7EB')
              .enabled(this.sftpConnected && !this.sftpBusy)
              .onClick(() => {
                if (this.sftpPath) macshare.sftpListDir(this.sftpPath);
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
          .onClick(() => this.closeFileModal())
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
                      Text(entry.isDir ? '文件夹' : this.formatBytes(entry.size))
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
                        .onClick(() => { this.saveFromRdpShare(entry); })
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
                    .onClick(() => this.deleteFromRdpShare(entry))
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
          // Mac 0x1F clipboard image card (always available even without background file service)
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
                .onClick(() => { this.pickAndSendMacClipImage(); })

              Button(this.macClipImgSize > 0
                ? `存 Mac 图 (${this.formatBytes(this.macClipImgSize)})`
                : '存 Mac 剪贴板图')
                .fontSize(12).height(32).borderRadius(16)
                .backgroundColor(this.macClipImgSize > 0 ? '#059669' : '#374151')
                .fontColor('#FFFFFF').layoutWeight(1)
                .onClick(() => { this.saveMacClipImage(); })
            }
            .width('100%')
          }
          .width('100%')
          .padding(10)
          .borderRadius(12)
          .backgroundColor('#1E2563EB')
          .border({ width: 0.6, color: '#3360A5FA' })

          if (!this.macFsOnline) {
            Column({ space: 8 }) {
              Text('未检测到 Mac 安全文件服务 (HTTPS:15910)')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FCD34D')
                .width('100%')
              Text('在 Mac 终端执行一次即可后台自启（免开 SSH）：\npython3 tools/macdeck_fileserver.py --install-launchagent --install-finder-action')
                .fontSize(11)
                .fontColor('#9CA3AF')
                .width('100%')
              Row({ space: 8 }) {
                Button('重新检测')
                  .fontSize(12).height(32).borderRadius(16)
                  .backgroundColor('#2563EB').fontColor('#FFFFFF').layoutWeight(1)
                  .onClick(() => {
                    MacFileClient.ping(this.host.trim()).then((ok: boolean) => {
                      this.macFsOnline = ok;
                      if (ok && this.macFsToken) this.loadMacFsDir(this.macFsPath);
                    });
                  })
                Button('改用 SFTP')
                  .fontSize(12).height(32).borderRadius(16)
                  .backgroundColor('#374151').fontColor('#E5E7EB').layoutWeight(1)
                  .onClick(() => this.openMacSftpFallback())
              }
              .width('100%')
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor('#18FFFFFF')
          } else if (this.macFsNeedToken) {
            Column({ space: 8 }) {
              Text('首次配对：请输入 Mac 端生成的访问口令 (Token)')
                .fontSize(12)
                .fontColor('#E5E7EB')
                .width('100%')
              if (this.macFsError) {
                Text(this.macFsError).fontSize(11).fontColor('#FCA5A5').width('100%')
              }
              Row({ space: 6 }) {
                TextInput({ placeholder: '粘贴 32 位 Token', text: this.macFsToken })
                  .height(36).fontSize(13).fontColor('#FFFFFF').placeholderColor('#9CA3AF')
                  .backgroundColor('#26FFFFFF').borderRadius(10).layoutWeight(1)
                  .onChange((v: string) => { this.macFsToken = v; })
                  .onSubmit(() => { this.loadMacFsDir(''); })
                Button('连接')
                  .fontSize(12).height(36).padding({ left: 14, right: 14 }).borderRadius(10)
                  .backgroundColor('#10B981').fontColor('#FFFFFF')
                  .onClick(() => { this.loadMacFsDir(''); })
              }
              .width('100%')
            }
            .width('100%')
            .padding(12)
            .borderRadius(12)
            .backgroundColor('#18FFFFFF')
          } else {
            Row({ space: 6 }) {
              Button('上级')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor('#374151').fontColor('#E5E7EB')
                .enabled(!this.macFsBusy && this.macFsPath.length > 0)
                .onClick(() => {
                  const idx = this.macFsPath.lastIndexOf('/');
                  this.loadMacFsDir(idx > 0 ? this.macFsPath.substring(0, idx) : '');
                })
              Button('根目录')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor('#374151').fontColor('#E5E7EB')
                .enabled(!this.macFsBusy)
                .onClick(() => { this.loadMacFsDir(''); })
              Button('收件箱')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor('#0F766E').fontColor('#FFFFFF')
                .enabled(!this.macFsBusy)
                .onClick(() => { this.loadMacFsDir('_inbox'); })
              Button('+ 文件夹')
                .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
                .backgroundColor(this.showNewFolderInput ? '#2563EB' : '#374151').fontColor('#FFFFFF')
                .enabled(!this.macFsBusy)
                .onClick(() => { this.showNewFolderInput = !this.showNewFolderInput; })
            }
            .width('100%')

            Text(`~/MacDeckShare${this.macFsPath ? '/' + this.macFsPath : ''}`)
              .fontSize(11).fontColor('#93C5FD').maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%').padding({ left: 10, right: 10, top: 5, bottom: 5 }).borderRadius(8)
              .backgroundColor('#14FFFFFF')

            if (this.showNewFolderInput) {
              Row({ space: 6 }) {
                TextInput({ placeholder: '输入新文件夹名称', text: this.newFolderName })
                  .height(34).fontSize(13).fontColor('#FFFFFF').placeholderColor('#9CA3AF')
                  .backgroundColor('#26FFFFFF').borderRadius(10).layoutWeight(1)
                  .onChange((v: string) => { this.newFolderName = v; })
                  .onSubmit(() => { this.createMacFsFolder(); })
                Button('创建')
                  .fontSize(12).height(34).padding({ left: 12, right: 12 }).borderRadius(10)
                  .backgroundColor('#10B981').fontColor('#FFFFFF')
                  .onClick(() => { this.createMacFsFolder(); })
              }
              .width('100%')
            }

            if (this.macFsError) {
              Text(this.macFsError).fontSize(12).fontColor('#FCA5A5').width('100%')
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
                      Text(entry.isDir ? '文件夹' : this.formatBytes(entry.size))
                        .fontSize(11).fontColor('#9CA3AF')
                    }
                    .alignItems(HorizontalAlign.Start).layoutWeight(1)

                    if (!entry.isDir) {
                      Button('下载')
                        .fontSize(11).height(26).padding({ left: 10, right: 10 }).borderRadius(13)
                        .backgroundColor('#059669').fontColor('#FFFFFF')
                        .enabled(!this.macFsBusy)
                        .onClick(() => { this.pickAndDownloadMacFs(entry); })
                    }

                    Stack() {
                      SymbolGlyph($r('sys.symbol.trash')).fontSize(14).fontColor(['#9CA3AF'])
                    }
                    .width(28).height(28).borderRadius(14).backgroundColor('#14FFFFFF')
                    .onClick(() => { this.deleteMacFsEntry(entry); })
                  }
                  .width('100%').padding({ left: 10, right: 8, top: 8, bottom: 8 }).borderRadius(12)
                  .backgroundColor('#14FFFFFF')
                  .onClick(() => {
                    if (entry.isDir && !this.macFsBusy) {
                      const next = this.macFsPath ? `${this.macFsPath}/${entry.name}` : entry.name;
                      this.loadMacFsDir(next);
                    }
                  })
                }
              }, (entry: SftpEntry) => `mfs_${this.macFsPath}/${entry.name}_${entry.size}_${entry.mtime}`)
            }
            .width('100%')
            .layoutWeight(1)
            .scrollBar(BarState.Auto)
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
                .onClick(() => { this.pickAndSendMacClipImage(); })

              Button(this.macClipImgSize > 0
                ? `存 Mac 图 (${this.formatBytes(this.macClipImgSize)})`
                : '存 Mac 剪贴板图')
                .fontSize(12)
                .height(32)
                .borderRadius(16)
                .backgroundColor(this.macClipImgSize > 0 ? '#059669' : '#374151')
                .fontColor('#FFFFFF')
                .layoutWeight(1)
                .onClick(() => { this.saveMacClipImage(); })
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
              .onClick(() => macshare.sftpListDir(this.parentRemotePath(this.sftpPath)))

            Button('主目录')
              .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
              .backgroundColor('#374151').fontColor('#E5E7EB')
              .enabled(this.sftpConnected && !this.sftpBusy && this.sftpHomePath.length > 0)
              .onClick(() => macshare.sftpListDir(this.sftpHomePath))

            Button('桌面')
              .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
              .backgroundColor('#374151').fontColor('#E5E7EB')
              .enabled(this.sftpConnected && !this.sftpBusy && this.sftpHomePath.length > 0)
              .onClick(() => macshare.sftpListDir(this.joinRemotePath(this.sftpHomePath, 'Desktop')))

            Button('下载')
              .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
              .backgroundColor('#374151').fontColor('#E5E7EB')
              .enabled(this.sftpConnected && !this.sftpBusy && this.sftpHomePath.length > 0)
              .onClick(() => macshare.sftpListDir(this.joinRemotePath(this.sftpHomePath, 'Downloads')))

            Button('文稿')
              .fontSize(11).height(26).padding({ left: 9, right: 9 }).borderRadius(13)
              .backgroundColor('#374151').fontColor('#E5E7EB')
              .enabled(this.sftpConnected && !this.sftpBusy && this.sftpHomePath.length > 0)
              .onClick(() => macshare.sftpListDir(this.joinRemotePath(this.sftpHomePath, 'Documents')))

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
              .onSubmit(() => this.createRemoteFolder())

            Button('创建')
              .fontSize(12)
              .height(34)
              .padding({ left: 12, right: 12 })
              .borderRadius(10)
              .backgroundColor('#10B981')
              .fontColor('#FFFFFF')
              .onClick(() => this.createRemoteFolder())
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
                ? `${this.formatBytes(this.sftpTransferred)} / ${this.formatBytes(this.sftpTotal)}`
                : this.formatBytes(this.sftpTransferred))
                .fontSize(11)
                .fontColor('#93C5FD')

              Button('取消')
                .fontSize(11)
                .height(24)
                .padding({ left: 8, right: 8 })
                .borderRadius(12)
                .backgroundColor('#DC2626')
                .fontColor('#FFFFFF')
                .onClick(() => macshare.sftpCancel())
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
                    Text(entry.isDir ? '文件夹' : this.formatBytes(entry.size))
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
                      .onClick(() => { this.pickAndDownloadFile(entry); })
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
                  .onClick(() => {
                    if (!this.sftpBusy) {
                      const target = this.joinRemotePath(this.sftpPath || this.sftpHomePath || '.', entry.name);
                      macshare.sftpRemove(target, entry.isDir);
                    }
                  })
                }
                .width('100%')
                .padding({ left: 10, right: 8, top: 8, bottom: 8 })
                .borderRadius(12)
                .backgroundColor('#14FFFFFF')
                .onClick(() => {
                  if (entry.isDir && !this.sftpBusy) {
                    const nextDir = this.joinRemotePath(this.sftpPath || this.sftpHomePath || '.', entry.name);
                    macshare.sftpListDir(nextDir);
                  }
                })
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

  @Builder
  buildSessionSwitcher() {
    Stack({ alignContent: Alignment.Top }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick(() => { this.showSwitcher = false; })

      Column({ space: 10 }) {
        Row({ space: 8 }) {
          Text('切换远程会话')
            .fontSize(15)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F9FAFB')
            .layoutWeight(1)

          if (this.bgMacAlive || this.bgRdpAlive || this.bgSshAlive) {
            Button('全部断开')
              .fontSize(11)
              .height(26)
              .padding({ left: 10, right: 10 })
              .borderRadius(13)
              .backgroundColor('#33EF4444')
              .fontColor('#FCA5A5')
              .onClick(() => {
                if (this.bgSshAlive) this.doSshDisconnect();
                this.doDisconnectAll();
              })
          }

          Stack() {
            SymbolGlyph($r('sys.symbol.xmark'))
              .fontSize(14)
              .fontColor(['#9CA3AF'])
          }
          .width(28)
          .height(28)
          .borderRadius(14)
          .backgroundColor('#1FFFFFFF')
          .onClick(() => { this.showSwitcher = false; })
        }
        .width('100%')

        Text('Mac 屏幕共享、Windows RDP 与 SSH 可同时在线，点击绿色「在线」主机可 0 秒瞬切')
          .fontSize(11)
          .fontColor('#9CA3AF')
          .width('100%')

        Scroll() {
          Column({ space: 10 }) {
            if (this.recentHosts.length > 0) {
              Text('Mac 屏幕共享')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#93C5FD')
                .width('100%')

              ForEach(this.recentHosts, (item: HostProfile) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(item.alias ? item.alias : item.host)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#F9FAFB')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${item.username}@${item.host}`)
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.connected && !this.sshActive && this.activeSessionKind === 'mac'
                    && `${item.username.trim()}@${item.host.trim()}` === this.activeMacHostKey) {
                    Text('当前')
                      .fontSize(11)
                      .fontColor('#FFFFFF')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#2563EB')
                  } else if (this.bgMacAlive
                    && `${item.username.trim()}@${item.host.trim()}` === this.activeMacHostKey) {
                    Text('在线 · 秒切')
                      .fontSize(11)
                      .fontColor('#D1FAE5')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#059669')
                    Stack() {
                      SymbolGlyph($r('sys.symbol.xmark'))
                        .fontSize(11)
                        .fontColor(['#FCA5A5'])
                    }
                    .width(24)
                    .height(24)
                    .borderRadius(12)
                    .backgroundColor('#26EF4444')
                    .onClick(() => this.disconnectBgSession('mac'))
                  } else {
                    Text('切换')
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                  }
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor('#16FFFFFF')
                .onClick(() => this.switchFromSwitcherToMac(item))
              }, (item: HostProfile) => `sw_mac_${item.username}@${item.host}`)
            }

            if (this.rdpHosts.length > 0) {
              Text('Windows RDP')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#6EE7B7')
                .width('100%')

              ForEach(this.rdpHosts, (item: RdpHostProfile) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(item.alias ? item.alias : item.host)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#F9FAFB')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${item.username}@${item.host}:${item.port}`)
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.connected && !this.sshActive && this.activeSessionKind === 'rdp'
                    && `${item.username.trim()}@${item.host.trim()}:${item.port}` === this.activeRdpHostKey) {
                    Text('当前')
                      .fontSize(11)
                      .fontColor('#FFFFFF')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#2563EB')
                  } else if (this.bgRdpAlive
                    && `${item.username.trim()}@${item.host.trim()}:${item.port}` === this.activeRdpHostKey) {
                    Text('在线 · 秒切')
                      .fontSize(11)
                      .fontColor('#D1FAE5')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#059669')
                    Stack() {
                      SymbolGlyph($r('sys.symbol.xmark'))
                        .fontSize(11)
                        .fontColor(['#FCA5A5'])
                    }
                    .width(24)
                    .height(24)
                    .borderRadius(12)
                    .backgroundColor('#26EF4444')
                    .onClick(() => this.disconnectBgSession('rdp'))
                  } else {
                    Text('切换')
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                  }
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor('#16FFFFFF')
                .onClick(() => this.switchFromSwitcherToRdp(item))
              }, (item: RdpHostProfile) => `sw_rdp_${item.username}@${item.host}:${item.port}`)
            }

            if (this.sshHosts.length > 0) {
              Text('SSH 终端')
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#FCD34D')
                .width('100%')

              ForEach(this.sshHosts, (item: SshHostProfile) => {
                Row({ space: 8 }) {
                  Column({ space: 2 }) {
                    Text(item.alias ? item.alias : item.host)
                      .fontSize(13)
                      .fontWeight(FontWeight.Medium)
                      .fontColor('#F9FAFB')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(`${item.username}@${item.host}:${item.port}`)
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  if (this.sshActive
                    && `${item.username.trim()}@${item.host.trim()}:${item.port}` === this.activeSshHostKey) {
                    Text('当前')
                      .fontSize(11)
                      .fontColor('#FFFFFF')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#2563EB')
                  } else if (this.bgSshAlive
                    && `${item.username.trim()}@${item.host.trim()}:${item.port}` === this.activeSshHostKey) {
                    Text('在线 · 秒切')
                      .fontSize(11)
                      .fontColor('#D1FAE5')
                      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                      .borderRadius(10)
                      .backgroundColor('#059669')
                    Stack() {
                      SymbolGlyph($r('sys.symbol.xmark'))
                        .fontSize(11)
                        .fontColor(['#FCA5A5'])
                    }
                    .width(24)
                    .height(24)
                    .borderRadius(12)
                    .backgroundColor('#26EF4444')
                    .onClick(() => this.disconnectBgSession('ssh'))
                  } else {
                    Text('切换')
                      .fontSize(11)
                      .fontColor('#9CA3AF')
                  }
                }
                .width('100%')
                .padding({ left: 12, right: 10, top: 10, bottom: 10 })
                .borderRadius(12)
                .backgroundColor('#16FFFFFF')
                .onClick(() => this.switchFromSwitcherToSsh(item))
              }, (item: SshHostProfile) => `sw_ssh_${item.username}@${item.host}:${item.port}`)
            }
          }
          .width('100%')
        }
        .constraintSize({ maxHeight: '62%' })
        .scrollBar(BarState.Auto)
      }
      .width('90%')
      .constraintSize({ maxWidth: 400 })
      .margin({ top: 54 })
      .padding(14)
      .borderRadius(18)
      .backgroundColor('#F0111827')
      .border({ width: 0.8, color: '#26FFFFFF' })
      .shadow({ radius: 22, color: '#66000000', offsetX: 0, offsetY: 8 })
      .onTouch((e: TouchEvent) => { e.stopPropagation(); })
    }
    .width('100%')
    .height('100%')
  }

  build() {
    Stack({ alignContent: Alignment.TopStart }) {
      // 硬件解码直出 Surface（始终常驻挂载，确保 OHNativeWindow 就绪；键盘/输入法展开时自动上浮避让）
      Column() {
        XComponent({
          id: 'mac_screen_surface',
          type: XComponentType.SURFACE,
          libraryname: 'macshare'
        })
          .width('100%')
          .height(this.keepAspect ? undefined : '100%')
          .aspectRatio(this.keepAspect ? this.videoAspect : undefined)
          .constraintSize({ maxWidth: '100%', maxHeight: '100%' })
          .backgroundColor('#000000')
          .scale({ x: this.zoomScale, y: this.zoomScale })
          .translate({ x: this.panX, y: this.panY })
          .hitTestBehavior(HitTestMode.None)
          .onAreaChange((_oldVal: Area, newVal: Area) => {
            const w = Number(newVal.width);
            const h = Number(newVal.height);
            if (w > 0 && h > 0) {
              this.areaW = w;
              this.areaH = h;
            }
            const vx = Number(newVal.globalPosition.x) - this.rootGlobalX;
            const vy = Number(newVal.globalPosition.y) - this.rootGlobalY;
            if (!isNaN(vx)) this.videoX = vx;
            if (!isNaN(vy)) this.videoY = vy;
          })
      }
      .width('100%')
      .height('100%')
      .padding({
        top: (this.connected && this.showTopBar) ? 44 : 0,
        bottom: this.activeBottomInset()
      })
      .justifyContent(FlexAlign.Center)
      .alignItems(HorizontalAlign.Center)
      .backgroundColor('#000000')
      .clip(true)
      .onAreaChange((_oldVal: Area, newVal: Area) => {
        const sw = Number(newVal.width);
        const sh = Number(newVal.height);
        const rx = Number(newVal.globalPosition.x);
        const ry = Number(newVal.globalPosition.y);
        if (!isNaN(rx)) this.rootGlobalX = rx;
        if (!isNaN(ry)) this.rootGlobalY = ry;
        if (sw > 0 && sh > 0) {
          this.screenW = sw;
          this.screenH = sh;
          if (!this.connected && this.useVirtualDisplay) {
            this.videoAspect = sw / sh;
          }
        }
      })

      // Windows RDP 本地叠加鼠标指针（小巧锐利，尖端精准对齐 (0,0) 点击热点）
      if (this.connected && this.activeSessionKind === 'rdp' && this.areaW > 0 && this.areaH > 0) {
        Polygon({ width: 14, height: 18 })
          .points([[0, 0], [0, 14], [3.5, 10.8], [6, 16], [8, 15], [5.5, 10], [10.5, 10]])
          .fill('#FFFFFF')
          .stroke('#111827')
          .strokeWidth(1.4)
          .strokeLineJoin(LineJoinStyle.Round)
          .position({ x: this.cursorScreenX(), y: this.cursorScreenY() })
          .hitTestBehavior(HitTestMode.None)
      }

      // 独立全屏透明触控层（仅在已连接时接管触控）
      if (this.connected) {
        Column()
          .width('100%')
          .height('100%')
          .backgroundColor('#00000000')
          .onTouch((e: TouchEvent) => this.handleVideoTouch(e))
      }

      // 已连接：顶部状态与快捷控制栏
      if (this.connected && this.showTopBar) {
        Row({ space: 6 }) {
          if (this.showStatsHud) {
            Text(this.statsText)
              .fontSize(11)
              .fontColor('#E5E7EB')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .constraintSize({ maxWidth: '34%' })
          }

          Scroll() {
            Row({ space: 5 }) {
              if (this.activeSessionKind === 'mac' && this.enableAudio) {
                Button(this.audioMuted ? '🔇' : '🔊')
                  .fontSize(12)
                  .height(28)
                  .padding({ left: 7, right: 7 })
                  .backgroundColor(this.audioMuted ? '#4B5563' : '#059669')
                  .onClick(() => this.toggleMute())
              }

              Button('文件')
                .fontSize(11)
                .height(28)
                .padding({ left: 7, right: 7 })
                .backgroundColor('#0F766E')
                .onClick(() => this.openFileModal())

              Button(this.aliveSessionCount() > 1 ? `切换(${this.aliveSessionCount()})` : '切换')
                .fontSize(11)
                .height(28)
                .padding({ left: 7, right: 7 })
                .backgroundColor(this.aliveSessionCount() > 1 ? '#0284C7' : '#374151')
                .onClick(() => this.openSwitcher())

              Button('↻')
                .fontSize(13)
                .height(28)
                .padding({ left: 7, right: 7 })
                .backgroundColor('#374151')
                .onClick(() => this.manualRefreshFrame())

              Button(this.readOnly ? '只读' : (this.trackpadMode ? '触控板' : '直触'))
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor(this.readOnly ? '#D97706' : (this.trackpadMode ? '#2563EB' : '#059669'))
                .onClick(() => {
                  if (this.readOnly) {
                    this.readOnly = false;
                    this.showToast('已关闭只读模式');
                  } else {
                    this.trackpadMode = !this.trackpadMode;
                  }
                  this.savePreferences();
                })

              Button(`${this.zoomScale.toFixed(1)}x`)
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor(this.zoomScale > 1.05 ? '#7C3AED' : '#374151')
                .onClick(() => this.cycleZoom())

              Button(this.keepAspect ? '适应' : '填满')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor(this.keepAspect ? '#0D9488' : '#374151')
                .onClick(() => {
                  this.keepAspect = !this.keepAspect;
                  this.savePreferences();
                })

              Button(this.showVirtualMouse ? '收鼠标' : '虚拟鼠')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor(this.showVirtualMouse ? '#2563EB' : '#374151')
                .onClick(() => {
                  this.showVirtualMouse = !this.showVirtualMouse;
                  if (this.showVirtualMouse && this.screenW > 180 && this.screenH > 220) {
                    // 初始把环形鼠标盘定位在当前鼠标指针的右下方，方便立刻拖动
                    this.vMouseX = Math.max(8, Math.min(this.screenW - 176, Math.round(this.cursorScreenX()) + 12));
                    this.vMouseY = Math.max(52, Math.min(this.screenH - 180, Math.round(this.cursorScreenY()) + 12));
                  } else if (!this.showVirtualMouse && this.vMouseDragLock) {
                    this.setVMouseDragLock(false);
                  }
                })

              Button(this.kbDockMode > 0 ? '收键盘' : '键盘')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor(this.kbDockMode > 0 ? '#2563EB' : '#374151')
                .onClick(() => {
                  this.kbDockMode = this.kbDockMode > 0 ? 0 : 1;
                  this.showKeyboardBar = this.kbDockMode > 0;
                })

              Button('隐藏')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor('#374151')
                .onClick(() => {
                  this.showTopBar = false;
                  this.showPanel = false;
                })

              Button('设置')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor('#374151')
                .onClick(() => {
                  this.showPanel = !this.showPanel;
                })

              Button('断开')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor('#DC2626')
                .onClick(() => this.doDisconnect())
            }
          }
          .scrollable(ScrollDirection.Horizontal)
          .scrollBar(BarState.Off)
          .layoutWeight(1)
        }
        .width('100%')
        .padding({ left: 10, right: 10, top: 8, bottom: 8 })
        .backgroundColor('#CC111827')
      } else if (this.connected) {
        Row({ space: 6 }) {
          if (this.showStatsHud) {
            Text(`${this.fps}fps`)
              .fontSize(10)
              .fontColor('#D1D5DB')
              .padding({ left: 8, right: 8, top: 4, bottom: 4 })
              .borderRadius(12)
              .backgroundColor('#66111827')
          }
          Blank()
          if (this.enableAudio) {
            Button(this.audioMuted ? '🔇' : '🔊')
              .fontSize(11)
              .height(26)
              .padding({ left: 8, right: 8 })
              .backgroundColor('#88111827')
              .fontColor('#E5E7EB')
              .onClick(() => this.toggleMute())
          }
          Button('菜单')
            .fontSize(11)
            .height(26)
            .padding({ left: 10, right: 10 })
            .backgroundColor('#88111827')
            .fontColor('#E5E7EB')
            .onClick(() => {
              this.showTopBar = true;
            })
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 6 })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      // 未连接屏幕共享且未开启 SSH：浅色现代「远程主机 / 设置」首页
      if (!this.connected && !this.sshActive) {
        this.HomeOverlay()
      }

      // 全屏交互式 SSH 终端
      if (this.sshActive) {
        this.SshTerminalOverlay()
      }

      // 添加 / 编辑主机弹窗
      if (!this.connected && !this.sshActive && this.showHostModal) {
        this.HostEditorModal()
      }

      // 会话中设置弹窗
      if (this.connected && this.showPanel) {
        this.SessionSettingsModal()
      }

      // 全局轻提示浮条
      if (this.toastText.length > 0) {
        Row() {
          Text(this.toastText)
            .fontSize(12)
            .fontColor('#F9FAFB')
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(18)
            .backgroundColor('#E61F2937')
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .margin({ top: 52 })
        .hitTestBehavior(HitTestMode.None)
      }

      // 向日葵风屏幕虚拟鼠标（可拖动、左键/滚轮/右键/拖选锁）
      if (this.connected && this.showVirtualMouse) {
        this.VirtualMouseOverlay()
      }

      // 浮动悬浮虚拟键盘（3 态：0=右边缘小巧半透明把手 / 1=底部精简实用悬浮胶囊 / 2=完整3模式全键盘）
      if (this.connected) {
        if (this.kbDockMode === 0) {
          // 状态 0: 右边缘小巧低透明度贴边把手（不挡画面，触摸不穿透）
          Row() {
            Blank()
            Stack() {
              SymbolGlyph($r('sys.symbol.keyboard'))
                .fontSize(15)
                .fontColor(['#374151'])
            }
            .width(28)
            .height(34)
            .borderRadius({ topLeft: 17, bottomLeft: 17, topRight: 0, bottomRight: 0 })
            .backgroundColor('#78FFFFFF')
            .border({ width: { left: 0.8, top: 0.8, bottom: 0.8, right: 0 }, color: '#24000000' })
            .shadow({ radius: 6, color: '#1A000000', offsetX: -1, offsetY: 2 })
            .onTouch((e: TouchEvent) => { e.stopPropagation(); })
            .onClick(() => {
              this.triggerHaptic();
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
                    this.handleRepeatableKeyTouch(e, 0xFF08);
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
                  .onClick(() => this.tapQuickKey({ label: '↵', keysym: 0xFF0D, mod: 0 }))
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
                    .onSubmit(() => this.sendDraftText())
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
                    .onClick(() => this.sendDraftText())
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
                  Button('说完发送')
                    .fontSize(11)
                    .height(28)
                    .padding({ left: 10, right: 10 })
                    .borderRadius(14)
                    .fontColor('#FFFFFF')
                    .backgroundColor('#EF4444')
                    .onClick(() => this.voiceInput.stop())

                  Stack() {
                    SymbolGlyph($r('sys.symbol.xmark'))
                      .fontSize(13)
                      .fontColor(['#6B7280'])
                  }
                  .width(28)
                  .height(28)
                  .borderRadius(14)
                  .backgroundColor('#14000000')
                  .onClick(() => this.cancelVoiceInput())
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
              Row({ space: 6 }) {
              // 全键盘
              Stack() {
                SymbolGlyph($r('sys.symbol.keyboard'))
                  .fontSize(17)
                  .fontColor(['#1F2937'])
              }
              .width(36).height(36).borderRadius(18)
              .backgroundColor('#F3F4F6')
              .onClick(() => {
                this.triggerHaptic();
                this.cancelVoiceInput();
                this.showQuickTypeBar = false;
                this.kbTab = 1;
                this.kbDockMode = 2;
              })

              // 快捷打字输入条（一键弹系统输入法打字发送）
              Stack() {
                SymbolGlyph($r('sys.symbol.pencil_line'))
                  .fontSize(17)
                  .fontColor([this.showQuickTypeBar ? '#FFFFFF' : '#1F2937'])
              }
              .width(36).height(36).borderRadius(18)
              .backgroundColor(this.showQuickTypeBar ? '#0A59F7' : '#F3F4F6')
              .onClick(() => {
                this.triggerHaptic();
                this.cancelVoiceInput();
                this.showQuickTypeBar = !this.showQuickTypeBar;
                if (this.showQuickTypeBar) {
                  setTimeout(() => {
                    try {
                      this.getUIContext().getFocusController().requestFocus('quick_type_input');
                    } catch (_e) {}
                  }, 60);
                }
              })

              // 一键直接语音输入（无需弹键盘，说完自动发送）
              Stack() {
                SymbolGlyph($r('sys.symbol.mic_fill'))
                  .fontSize(17)
                  .fontColor([this.voiceListening ? '#FFFFFF' : '#0A59F7'])
              }
              .width(36).height(36).borderRadius(18)
              .backgroundColor(this.voiceListening ? '#EF4444' : '#EFF6FF')
              .onClick(() => this.toggleDirectVoiceInput())

              // 向上滚动（支持长按高速连续滚轮）
              Stack() {
                SymbolGlyph($r('sys.symbol.chevron_up'))
                  .fontSize(17)
                  .fontColor(['#1F2937'])
              }
              .width(36).height(36).borderRadius(18)
              .backgroundColor('#F3F4F6')
              .onTouch((e: TouchEvent) => this.handleRepeatableScrollTouch(e, 1))

              // 向下滚动（支持长按高速连续滚轮）
              Stack() {
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(17)
                  .fontColor(['#1F2937'])
              }
              .width(36).height(36).borderRadius(18)
              .backgroundColor('#F3F4F6')
              .onTouch((e: TouchEvent) => this.handleRepeatableScrollTouch(e, -1))

              // 删除键（支持长按连发）
              Stack() {
                SymbolGlyph($r('sys.symbol.delete_left_fill'))
                  .fontSize(17)
                  .fontColor(['#1F2937'])
              }
              .width(36).height(36).borderRadius(18)
              .backgroundColor('#F3F4F6')
              .onTouch((e: TouchEvent) => {
                e.stopPropagation();
                this.handleRepeatableKeyTouch(e, 0xFF08);
              })

              // 回车键
              Stack() {
                SymbolGlyph($r('sys.symbol.arrow_down_left'))
                  .fontSize(17)
                  .fontColor(['#1F2937'])
              }
              .width(36).height(36).borderRadius(18)
              .backgroundColor('#F3F4F6')
              .onClick(() => this.tapQuickKey({ label: '↵', keysym: 0xFF0D, mod: 0 }))

              // 鼠标右键
              Row({ space: 2 }) {
                SymbolGlyph($r('sys.symbol.mouse'))
                  .fontSize(15)
                  .fontColor(['#1F2937'])
                Text('右')
                  .fontSize(11)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#1F2937')
              }
              .height(36).padding({ left: 9, right: 9 }).borderRadius(18)
              .backgroundColor('#F3F4F6')
              .onClick(() => {
                if (!this.readOnly) {
                  this.triggerHaptic();
                  macshare.clickAtCursor(2);
                }
              })

              // 远端剪贴板粘贴快捷键（Mac ⌘V / Windows Ctrl+V）
              Row({ space: 3 }) {
                Text(this.activeSessionKind === 'rdp' ? 'Ctrl+V' : '⌘V')
                  .fontSize(12)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#047857')
              }
              .height(36).padding({ left: 10, right: 10 }).borderRadius(18)
              .backgroundColor('#ECFDF5')
              .onClick(() => {
                if (!this.readOnly) {
                  this.triggerHaptic();
                  macshare.sendKeyTap(0x0076, this.activeSessionKind === 'rdp' ? 4 : 1);
                }
              })

              // 粘贴手机剪贴板
              PasteButton({ text: PasteDescription.PASTE })
                .height(34)
                .fontSize(11)
                .backgroundColor('#0A59F7')
                .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                  if (result === PasteButtonOnClickResult.SUCCESS) {
                    this.pushPhoneClipboardToMac();
                  } else {
                    this.showToast('未获剪贴板权限');
                  }
                })

              // 收回右侧贴边小把手
              Stack() {
                SymbolGlyph($r('sys.symbol.xmark'))
                  .fontSize(14)
                  .fontColor(['#6B7280'])
              }
              .width(32).height(36).borderRadius(18)
              .onClick(() => {
                this.triggerHaptic();
                this.cancelVoiceInput();
                this.showQuickTypeBar = false;
                this.kbDockMode = 0;
                this.showKeyboardBar = false;
              })
              }
              .padding({ left: 8, right: 8, top: 5, bottom: 5 })
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .constraintSize({ maxWidth: '96%' })
            .borderRadius(24)
            .backgroundColor('#E8FFFFFF')
            .border({ width: 0.8, color: '#20000000' })
            .shadow({ radius: 16, color: '#26000000', offsetX: 0, offsetY: 4 })
            .onTouch((e: TouchEvent) => { e.stopPropagation(); })
          }
          .width('100%')
          .alignItems(HorizontalAlign.Center)
          .padding({ left: 8, right: 8, bottom: 14 + this.imeHeightVp })
          .position({ x: 0, y: '100%' })
          .translate({ y: '-100%' })
          .hitTestBehavior(HitTestMode.Transparent)
        } else {
        Column({ space: 6 }) {
          // 顶部 Tab 栏 + 修饰键常驻 + 收起为胶囊 / 贴边关闭按钮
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
                  this.handleRepeatableKeyTouch(e, 0xFF08);
                })

              Button('↵ 回车')
                .fontSize(11).height(26).padding({ left: 9, right: 9 })
                .backgroundColor('#2563EB')
                .onClick(() => this.tapQuickKey({ label: '↵', keysym: 0xFF0D, mod: 0 }))
            } else {
              Button('⌘')
                .fontSize(12).height(26).padding({ left: 8, right: 8 })
                .backgroundColor((this.stickyMods & 1) !== 0 ? '#2563EB' : '#374151')
                .onClick(() => this.toggleStickyMod(1, 0xFFEB))

              Button('⌥')
                .fontSize(12).height(26).padding({ left: 8, right: 8 })
                .backgroundColor((this.stickyMods & 2) !== 0 ? '#2563EB' : '#374151')
                .onClick(() => this.toggleStickyMod(2, 0xFFE7))

              Button('⌃')
                .fontSize(12).height(26).padding({ left: 8, right: 8 })
                .backgroundColor((this.stickyMods & 4) !== 0 ? '#2563EB' : '#374151')
                .onClick(() => this.toggleStickyMod(4, 0xFFE3))

              Button('⇧')
                .fontSize(12).height(26).padding({ left: 8, right: 8 })
                .backgroundColor((this.stickyMods & 8) !== 0 ? '#2563EB' : '#374151')
                .onClick(() => this.toggleStickyMod(8, 0xFFE1))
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
            // Tab 0: 中英文输入法 + 系统剪贴板一键直通 + 高频快捷键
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
                .onSubmit(() => this.sendDraftText())

              Button('发送')
                .fontSize(11).height(34).padding({ left: 8, right: 8 })
                .backgroundColor('#10B981')
                .onClick(() => this.sendDraftText())

              PasteButton({ text: PasteDescription.PASTE })
                .height(34)
                .fontSize(11)
                .backgroundColor('#2563EB')
                .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                  if (result === PasteButtonOnClickResult.SUCCESS) {
                    this.pushPhoneClipboardToMac();
                  } else if (this.textDraft) {
                    this.pushDraftClipboard();
                  } else {
                    this.showToast('未获剪贴板权限');
                  }
                })

              if (this.activeSessionKind === 'mac') {
                Button('读Mac')
                  .fontSize(11).height(34).padding({ left: 7, right: 7 })
                  .backgroundColor('#4B5563')
                  .onClick(() => this.pullMacClipboard())
              }
            }
            .width('100%')

            Scroll() {
              Row({ space: 5 }) {
                Button('左键')
                  .fontSize(11).height(30).padding({ left: 8, right: 8 })
                  .backgroundColor('#4B5563')
                  .onClick(() => { if (!this.readOnly) { this.triggerHaptic(); macshare.clickAtCursor(1); } })

                Button('右键')
                  .fontSize(11).height(30).padding({ left: 8, right: 8 })
                  .backgroundColor('#4B5563')
                  .onClick(() => { if (!this.readOnly) { this.triggerHaptic(); macshare.clickAtCursor(2); } })

                Button('双击')
                  .fontSize(11).height(30).padding({ left: 8, right: 8 })
                  .backgroundColor('#4B5563')
                  .onClick(() => { if (!this.readOnly) { this.triggerHaptic(); macshare.clickAtCursor(3); } })

                ForEach(QUICK_KEYS, (k: QuickKey) => {
                  Button(k.label)
                    .fontSize(11).height(30).padding({ left: 9, right: 9 })
                    .backgroundColor('#374151')
                    .onClick(() => this.tapQuickKey(k))
                }, (k: QuickKey) => k.label)
              }
            }
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          } else if (this.kbTab === 1) {
            // Tab 1: 内置 Mac 全键盘（退格/方向/Del/Space 支持长按连发）
            Row({ space: 3 }) {
              ForEach(ROW_NUMS, (k: MacKeyDef) => {
                if (k.repeatable) {
                  Button(k.label)
                    .fontSize(14).fontWeight(FontWeight.Medium).height(36).padding(0)
                    .layoutWeight(k.weight ? k.weight : 1)
                    .backgroundColor('#4B5563')
                    .onTouch((e: TouchEvent) => this.handleRepeatableKeyTouch(e, k.keysym))
                } else {
                  Button(((this.stickyMods & 8) !== 0 && k.shiftLabel) ? k.shiftLabel : k.label)
                    .fontSize(14).fontWeight(FontWeight.Medium).height(36).padding(0)
                    .layoutWeight(k.weight ? k.weight : 1)
                    .backgroundColor('#374151')
                    .onClick(() => this.tapMacKey(k))
                }
              }, (k: MacKeyDef) => k.label)
            }.width('100%')

            Row({ space: 3 }) {
              ForEach(ROW_QWERTY, (k: MacKeyDef) => {
                Button(((this.stickyMods & 8) !== 0 && k.shiftLabel) ? k.shiftLabel : k.label)
                  .fontSize(17).fontWeight(FontWeight.Medium).height(40).padding(0)
                  .layoutWeight(k.weight ? k.weight : 1)
                  .backgroundColor('#374151')
                  .onClick(() => this.tapMacKey(k))
              }, (k: MacKeyDef) => k.label)
            }.width('100%')

            Row({ space: 3 }) {
              ForEach(ROW_ASDF, (k: MacKeyDef) => {
                Button(((this.stickyMods & 8) !== 0 && k.shiftLabel) ? k.shiftLabel : k.label)
                  .fontSize(17).fontWeight(FontWeight.Medium).height(40).padding(0)
                  .layoutWeight(k.weight ? k.weight : 1)
                  .backgroundColor('#374151')
                  .onClick(() => this.tapMacKey(k))
              }, (k: MacKeyDef) => k.label)
            }.width('100%')

            Row({ space: 3 }) {
              Button('⇧')
                .fontSize(16).fontWeight(FontWeight.Medium).height(40).padding(0).layoutWeight(1.4)
                .backgroundColor((this.stickyMods & 8) !== 0 ? '#2563EB' : '#4B5563')
                .onClick(() => this.toggleStickyMod(8, 0xFFE1))

              ForEach(ROW_ZXCV, (k: MacKeyDef) => {
                Button(((this.stickyMods & 8) !== 0 && k.shiftLabel) ? k.shiftLabel : k.label)
                  .fontSize(17).fontWeight(FontWeight.Medium).height(40).padding(0)
                  .layoutWeight(1)
                  .backgroundColor('#374151')
                  .onClick(() => this.tapMacKey(k))
              }, (k: MacKeyDef) => k.label)

              Button('↑')
                .fontSize(16).fontWeight(FontWeight.Medium).height(40).padding(0).layoutWeight(1.2)
                .backgroundColor('#4B5563')
                .onTouch((e: TouchEvent) => this.handleRepeatableKeyTouch(e, 0xFF52))
            }.width('100%')

            Row({ space: 4 }) {
              Button('⌃C')
                .fontSize(13).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.2)
                .backgroundColor('#4B5563')
                .onClick(() => this.tapQuickKey({ label: '⌃C', keysym: 0x0063, mod: 4 }))

              Button('Del')
                .fontSize(13).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.2)
                .backgroundColor('#4B5563')
                .onTouch((e: TouchEvent) => this.handleRepeatableKeyTouch(e, 0xFFFF))

              Button('Space')
                .fontSize(14).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(4.5)
                .backgroundColor('#374151')
                .onTouch((e: TouchEvent) => this.handleRepeatableKeyTouch(e, 0x0020))

              Button('←')
                .fontSize(15).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.1)
                .backgroundColor('#4B5563')
                .onTouch((e: TouchEvent) => this.handleRepeatableKeyTouch(e, 0xFF51))

              Button('↓')
                .fontSize(15).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.1)
                .backgroundColor('#4B5563')
                .onTouch((e: TouchEvent) => this.handleRepeatableKeyTouch(e, 0xFF54))

              Button('→')
                .fontSize(15).fontWeight(FontWeight.Medium).height(36).padding(0).layoutWeight(1.1)
                .backgroundColor('#4B5563')
                .onTouch((e: TouchEvent) => this.handleRepeatableKeyTouch(e, 0xFF53))
            }.width('100%')
          } else {
            // Tab 2: F1-F12 + 导航键 + Mac 系统组合键
            Row({ space: 4 }) {
              ForEach(FN_KEYS_1, (k: QuickKey) => {
                Button(k.label)
                  .fontSize(11).height(30).padding(0).layoutWeight(1)
                  .backgroundColor('#374151')
                  .onClick(() => this.tapQuickKey(k))
              }, (k: QuickKey) => k.label)
            }.width('100%')

            Row({ space: 4 }) {
              ForEach(FN_KEYS_2, (k: QuickKey) => {
                Button(k.label)
                  .fontSize(11).height(30).padding(0).layoutWeight(1)
                  .backgroundColor('#374151')
                  .onClick(() => this.tapQuickKey(k))
              }, (k: QuickKey) => k.label)
            }.width('100%')

            Row({ space: 4 }) {
              Button('Home').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
                .onClick(() => this.tapQuickKey({ label: 'Home', keysym: 0xFF50, mod: 0 }))
              Button('End').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
                .onClick(() => this.tapQuickKey({ label: 'End', keysym: 0xFF57, mod: 0 }))
              Button('PgUp').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
                .onClick(() => this.tapQuickKey({ label: 'PgUp', keysym: 0xFF55, mod: 0 }))
              Button('PgDn').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
                .onClick(() => this.tapQuickKey({ label: 'PgDn', keysym: 0xFF56, mod: 0 }))
              Button('Del').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
                .onTouch((e: TouchEvent) => this.handleRepeatableKeyTouch(e, 0xFFFF))
              Button('Esc').fontSize(11).height(30).padding(0).layoutWeight(1).backgroundColor('#4B5563')
                .onClick(() => this.tapQuickKey({ label: 'Esc', keysym: 0xFF1B, mod: 0 }))
            }.width('100%')

            Scroll() {
              Row({ space: 6 }) {
                ForEach(SYSTEM_COMBOS, (k: QuickKey) => {
                  Button(k.label)
                    .fontSize(11).height(30).padding({ left: 10, right: 10 })
                    .backgroundColor('#1E3A8A')
                    .onClick(() => this.tapQuickKey(k))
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

      if (this.showSwitcher && (this.connected || this.sshActive)) {
        this.buildSessionSwitcher()
      }

      if (this.showFileModal && (this.connected || this.sshActive)) {
        this.buildFileTransferModal()
      }

      // Mac Finder 一键推送到手机：实时浮窗接收条（支持单文件与多文件批量保存 + 实时进度）
      if (this.connected && !this.sshActive && this.activeSessionKind === 'mac' && this.pendingInboxItems.length > 0) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Column({ space: 2 }) {
              Text(this.inboxDownloadingId
                ? `正在下载${this.inboxBatchLabel ? ' ' + this.inboxBatchLabel : ''} (${this.inboxDlTotal > 0 ? Math.min(100, Math.round(this.inboxDlReceived * 100 / this.inboxDlTotal)) : 0}%)`
                : (this.pendingInboxItems.length > 1
                  ? `Mac 发来 ${this.pendingInboxItems.length} 个文件 · 共 ${this.formatBytes(this.totalInboxBytes())}`
                  : 'Mac 发来文件'))
                .fontSize(11)
                .fontWeight(FontWeight.Medium)
                .fontColor('#93C5FD')
              Text(this.inboxDownloadingId
                ? `${this.pendingInboxItems[0].name} · ${this.formatBytes(this.inboxDlReceived)} / ${this.formatBytes(this.inboxDlTotal)}`
                : (this.pendingInboxItems.length > 1
                  ? `${this.pendingInboxItems[0].name} 等 ${this.pendingInboxItems.length} 项`
                  : `${this.pendingInboxItems[0].name} · ${this.formatBytes(this.pendingInboxItems[0].size)}`))
                .fontSize(12)
                .fontColor('#FFFFFF')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)

            if (!this.inboxDownloadingId) {
              if (this.pendingInboxItems.length > 1) {
                Button(`全存(${this.pendingInboxItems.length})`)
                  .fontSize(11)
                  .height(30)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(15)
                  .backgroundColor('#10B981')
                  .fontColor('#FFFFFF')
                  .onClick(() => { this.saveAllInboxItems(); })

                Button('全忽略')
                  .fontSize(11)
                  .height(30)
                  .padding({ left: 8, right: 8 })
                  .borderRadius(15)
                  .backgroundColor('#374151')
                  .fontColor('#E5E7EB')
                  .onClick(() => { this.dismissAllInboxItems(); })
              } else {
                Button('保存')
                  .fontSize(12)
                  .height(30)
                  .padding({ left: 12, right: 12 })
                  .borderRadius(15)
                  .backgroundColor('#10B981')
                  .fontColor('#FFFFFF')
                  .onClick(() => { this.saveInboxItem(this.pendingInboxItems[0]); })

                Stack() {
                  SymbolGlyph($r('sys.symbol.xmark'))
                    .fontSize(13)
                    .fontColor(['#9CA3AF'])
                }
                .width(28)
                .height(28)
                .borderRadius(14)
                .backgroundColor('#1FFFFFFF')
                .onClick(() => { this.dismissInboxItem(this.pendingInboxItems[0]); })
              }
            }
          }
          .width('100%')

          if (this.inboxDownloadingId) {
            Progress({
              value: this.inboxDlTotal > 0 ? Math.min(100, Math.round(this.inboxDlReceived * 100 / this.inboxDlTotal)) : 0,
              total: 100,
              type: ProgressType.Linear
            })
              .width('100%')
              .color('#10B981')
              .backgroundColor('#33FFFFFF')
          }
        }
        .width('92%')
        .constraintSize({ maxWidth: 440 })
        .padding({ left: 14, right: 10, top: 8, bottom: 8 })
        .borderRadius(16)
        .backgroundColor('#E8111827')
        .border({ width: 0.8, color: '#4460A5FA' })
        .shadow({ radius: 16, color: '#66000000', offsetX: 0, offsetY: 4 })
        .position({ x: '4%', y: 52 })
        .onTouch((e: TouchEvent) => { e.stopPropagation(); })
      }

      // Windows 右键插件一键推送到手机：实时浮窗接收条（支持单文件与多文件批量保存）
      if (this.connected && !this.sshActive && this.activeSessionKind === 'rdp' && this.rdpInboxItems.length > 0) {
        Row({ space: 6 }) {
          Column({ space: 2 }) {
            Text(this.rdpInboxItems.length > 1
              ? `Windows 发来 ${this.rdpInboxItems.length} 个文件 · 共 ${this.formatBytes(this.totalRdpInboxBytes())}`
              : 'Windows 发来文件')
              .fontSize(11)
              .fontWeight(FontWeight.Medium)
              .fontColor('#6EE7B7')
            Text(this.rdpInboxItems.length > 1
              ? `${this.rdpInboxItems[0].name} 等 ${this.rdpInboxItems.length} 项`
              : `${this.rdpInboxItems[0].name} · ${this.formatBytes(this.rdpInboxItems[0].size)}`)
              .fontSize(12)
              .fontColor('#FFFFFF')
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)

          if (this.rdpInboxItems.length > 1) {
            Button(`全存(${this.rdpInboxItems.length})`)
              .fontSize(11).height(30).padding({ left: 10, right: 10 }).borderRadius(15)
              .backgroundColor('#10B981').fontColor('#FFFFFF')
              .onClick(() => { this.saveRdpInboxItems(true); })

            Button('全忽略')
              .fontSize(11).height(30).padding({ left: 8, right: 8 }).borderRadius(15)
              .backgroundColor('#374151').fontColor('#E5E7EB')
              .onClick(() => this.dismissRdpInboxItems(true))
          } else {
            Button('保存')
              .fontSize(12).height(30).padding({ left: 12, right: 12 }).borderRadius(15)
              .backgroundColor('#10B981').fontColor('#FFFFFF')
              .onClick(() => { this.saveRdpInboxItems(false); })

            Stack() {
              SymbolGlyph($r('sys.symbol.xmark')).fontSize(13).fontColor(['#9CA3AF'])
            }
            .width(28).height(28).borderRadius(14).backgroundColor('#1FFFFFFF')
            .onClick(() => this.dismissRdpInboxItems(false))
          }
        }
        .width('92%')
        .constraintSize({ maxWidth: 440 })
        .padding({ left: 14, right: 10, top: 8, bottom: 8 })
        .borderRadius(16)
        .backgroundColor('#E8111827')
        .border({ width: 0.8, color: '#4410B981' })
        .shadow({ radius: 16, color: '#66000000', offsetX: 0, offsetY: 4 })
        .position({ x: '4%', y: 52 })
        .onTouch((e: TouchEvent) => { e.stopPropagation(); })
      }

      // 系统分享回传进度浮条
      if (this.shareUploadStatus) {
        Row({ space: 8 }) {
          LoadingProgress().width(18).height(18).color('#60A5FA')
          Text(this.shareUploadStatus)
            .fontSize(12)
            .fontColor('#FFFFFF')
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
        }
        .width('90%')
        .constraintSize({ maxWidth: 420 })
        .padding({ left: 14, right: 14, top: 10, bottom: 10 })
        .borderRadius(16)
        .backgroundColor('#E8111827')
        .border({ width: 0.8, color: '#4460A5FA' })
        .position({ x: '5%', y: 52 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }
}
