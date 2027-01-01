import macshare, { AliveSessions, ClipboardImageInfo, SessionStats, SftpEntry, SftpStatus, SshStatus } from 'libmacshare.so';
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { pasteboard } from '@kit.BasicServicesKit';
import { vibrator } from '@kit.SensorServiceKit';
import { mdns } from '@kit.NetworkKit';
import { fileIo, picker } from '@kit.CoreFileKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { SecureVault } from '../utils/SecureVault';
import { VoiceInputController, VoiceStartOptions } from '../utils/VoiceInput';
import { ClipboardPollResult, MacCertPinResult, MacFileClient, MacInboxItem, MacTransferRecord } from '../utils/MacFileClient';
import { IncomingShareItem } from '../entryability/EntryAbility';
import {
  DiscoveredMac,
  FN_KEYS_1,
  FN_KEYS_2,
  HostProfile,
  MacKeyDef,
  QUICK_KEYS,
  QuickKey,
  ROW_ASDF,
  ROW_NUMS,
  ROW_QWERTY,
  ROW_ZXCV,
  RdpHostProfile,
  SSH_QUICK_KEYS,
  SYSTEM_COMBOS,
  SshHostProfile,
  SshQuickKey,
  formatBytes
} from '../model/RemoteTypes';
import { SshTerminalView } from '../components/SshTerminalView';
import { SessionSwitcherSheet } from '../components/SessionSwitcherSheet';
import { FileTransferSheet } from '../components/FileTransferSheet';
import { VirtualMouseOverlay } from '../components/VirtualMouseOverlay';
import { GestureGuideModal } from '../components/GestureGuideModal';
import { SettingsView } from '../components/SettingsView';

const PREF_NAME = 'macshare_prefs';
const MOVE_THROTTLE_MS = 16; // ~60Hz pointer move cap

interface QuickSnippet {
  label: string;
  text: string;
}

interface HomeClipTarget {
  host: string;
  label: string;
  paired: boolean;
}

interface MacUploadTask {
  uri: string;
  name: string;
  rel: string;
}

interface AppConfigExport {
  version: number;
  voiceAutoSend: boolean;
  voicePostProcess: boolean;
  voicePunctCmd: boolean;
  voiceCustomHotwords: string;
  voiceCorrectionDict: string;
  quickSnippetsRaw: string;
  customShortcutsRaw: string;
  gestureTwoFingerTap: boolean;
  gestureThreeFinger: boolean;
  autoQuality?: boolean;
  clipboardAutoPull?: boolean;
  autoRotateVirtualDisplay?: boolean;
}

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
  @State @Watch('onSessionModeChanged') connected: boolean = false;
  @State autoHideTopBar: boolean = false;
  @State onlineHosts: Record<string, boolean> = {};
  private lastProbeMs: number = 0;
  private probingHosts: Set<string> = new Set<string>();
  private topBarAutoHideTimer: number = -1;
  private refreshReconnectTimer: number = -1;
  @State isRefreshingReconnect: boolean = false;
  private prefSaveTimer: number = -1;
  @State showPanel: boolean = false; // 会话中弹出设置弹窗
  @State homeTab: number = 0; // 0=远程主机首页, 1=设置页
  @State homeClipTargetHost: string = '';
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
  @State macFsTargetHost: string = '';
  @State inboxSourceLabel: string = 'Mac';
  @State macFsOnline: boolean = false;
  @State macFsToken: string = '';
  @State macFsNeedToken: boolean = false;
  @State macFsPath: string = '';
  @State macFsEntries: SftpEntry[] = [];
  @State macFsBusy: boolean = false;
  @State macFsError: string = '';
  @State macFsCertFp: string = '';
  @State pendingRetrustFp: string = '';
  private pendingRetrustPem: string = '';
  @State transferHistory: MacTransferRecord[] = [];
  @State pendingInboxItems: MacInboxItem[] = [];
  @State rdpInboxItems: SftpEntry[] = [];
  @State inboxDownloadingId: string = '';
  @State inboxBatchLabel: string = '';
  @State inboxDlReceived: number = 0;
  @State inboxDlTotal: number = 0;
  @State shareUploadStatus: string = '';
  @StorageProp('pendingShareSeq') @Watch('onIncomingShareChanged') incomingShareSeq: number = 0;
  private lastHandledShareSeq: number = 0;
  @StorageProp('pendingShareTextSeq') @Watch('onIncomingShareTextChanged') incomingShareTextSeq: number = 0;
  private lastHandledShareTextSeq: number = 0;
  @StorageProp('pendingPairSeq') @Watch('onPairDeepLinkChanged') pendingPairSeq: number = 0;
  private lastHandledPairSeq: number = 0;
  @State connectionLog: string[] = [];
  private inboxPollTimer: number = -1;
  private sftpPollTimer: number = -1;
  private sftpLastRevision: number = 0;
  private sftpConnectedKey: string = '';
  private lastSshProfile: SshHostProfile | null = null;
  private lastSshPassword: string = '';

  // SSH terminal session state
  @State @Watch('onSessionModeChanged') sshActive: boolean = false;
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
  @State voiceAutoSend: boolean = false;
  @State voicePostProcess: boolean = true;
  @State voicePunctCmd: boolean = true;
  @State voiceCustomHotwords: string = '';
  @State voiceCorrectionDict: string = '';
  @State voiceHistory: string[] = [];
  @State voiceCorrectTarget: string = '';
  @State voiceCorrectRight: string = '';
  @State quickSnippetsRaw: string = '';
  @State customShortcutsRaw: string = '';
  @State gestureTwoFingerTap: boolean = true;
  @State gestureThreeFinger: boolean = true;
  @State autoQuality: boolean = true;
  @State autoRotateVirtualDisplay: boolean = true;
  private lastOrientationLandscape: boolean | null = null;
  private rotateRenegTimer: number = -1;
  private pendingRotateAdapt: boolean = false;
  private lowFpsSamples: number = 0;
  private refreshingQuality: boolean = false;
  private sessionRenderScaleOverride: number = 0;
  private lastQualityPacketGaps: number = -1;
  private lastQualitySrtpBad: number = -1;
  @State clipboardAutoPull: boolean = true;
  private clipboardSyncTimer: number = -1;
  private clipboardBusyCount: number = 0;
  private clipboardAutoSyncNotified: boolean = false;
  private clipboardSyncBaselineNeeded: boolean = true;
  private lastSyncedRemoteClip: string = '';
  private lastRemoteClipRev: string = '';
  @State showResumePastePill: boolean = false;
  private resumePastePillTimer: number = -1;
  private hadBackgrounded: boolean = false;
  @State macFsProgressText: string = '';
  @State failedUploadCount: number = 0;
  @State showQuickTypeBar: boolean = false; // 悬浮胶囊上方的快捷打字输入条
  @State showGestureGuide: boolean = false; // 手势说明弹窗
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
  @State fpsHistory: number[] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];

  private activeRdpHostKey: string = '';
  private activeSshHostKey: string = '';
  private pref: preferences.Preferences | null = null;
  private voiceInput: VoiceInputController = new VoiceInputController();
  private failedUploads: MacUploadTask[] = [];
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
  private pageVisible: boolean = false;
  private uiReady: boolean = false;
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
  private lastTwoFingerTapMs: number = 0;
  private twoFingerRightTimer: number = -1;
  private longPressReadyDrag: boolean = false;
  private threeFingerStartX: number = 0;
  private threeFingerStartY: number = 0;
  private threeFingerSwipeFired: boolean = false;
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
  private edgeScrollTimer: number = -1;
  private edgeScrollTick: number = 0;
  private edgePointerX: number = 0;
  private edgePointerY: number = 0;
  private vMouseActive: boolean = false;

  private getAbilityContext(): common.UIAbilityContext | null {
    try {
      return this.getUIContext().getHostContext() as common.UIAbilityContext;
    } catch (_e) {
      return null;
    }
  }

  aboutToAppear(): void {
    const ctx = this.getAbilityContext();
    if (ctx && ctx.filesDir) {
      MacFileClient.setCaDir(ctx.filesDir);
    }
      this.loadPreferences();
      this.registerImeHeightListener();
      this.processPendingIncomingShares();
      this.processPendingIncomingShareText();
      this.startInboxPolling();
      this.startClipboardSync();
      this.probeHomeHostsOnline();
  }

  onPageShow(): void {
    this.pageVisible = true;
    this.uiReady = true;
    try { macshare.setBackgroundPaused(false); } catch (_eBg) {}
    this.processPendingIncomingShares();
    this.processPendingIncomingShareText();
    if (this.hadBackgrounded) {
      this.hadBackgrounded = false;
      // 切回前台时重新建基线，绝不用电脑旧剪贴板覆盖用户在其他 App 刚复制的手机剪贴板
      this.clipboardSyncBaselineNeeded = true;
      if (this.connected && !this.sshActive && !this.readOnly) {
        this.triggerResumePastePill();
      }
    }
    setTimeout(() => {
      if (this.pageVisible && this.uiReady) {
        this.handlePendingPairLink();
      }
    }, 80);
    if (this.connected && !this.sshActive && this.activeSessionKind === 'mac' &&
      this.useVirtualDisplay && this.autoRotateVirtualDisplay && this.screenW > 0 && this.screenH > 0) {
      if (Math.abs(this.screenW / this.screenH - this.videoAspect) > 0.12) {
        this.scheduleRotateRenegotiate();
      }
    }
    if (!this.connected && !this.sshActive) {
      this.probeHomeHostsOnline();
    }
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
    this.hadBackgrounded = true;
    this.hideResumePastePill();
    if (this.voiceListening || this.showVoiceBar) {
      this.cancelVoiceInput();
    }
    try { macshare.setBackgroundPaused(true); } catch (_eBg) {}
    this.clearReconnectTimer();
    this.clearRefreshReconnectTimer();
    this.clearRotateRenegTimer();
    this.stopEdgeAutoScroll();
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

  private evaluateAutoQuality(packetGaps: number, srtpBad: number): void {
    const gapDelta = this.lastQualityPacketGaps >= 0 ? packetGaps - this.lastQualityPacketGaps : 0;
    const badDelta = this.lastQualitySrtpBad >= 0 ? srtpBad - this.lastQualitySrtpBad : 0;
    this.lastQualityPacketGaps = packetGaps;
    this.lastQualitySrtpBad = srtpBad;
    if (!this.autoQuality) {
      this.lowFpsSamples = 0;
      return;
    }
    // Screen sharing is frame-on-demand: a static screen legitimately yields ~0 fps without loss.
    // Only downgrade when low fps coincides with growing packet gaps / SRTP errors.
    if (this.fps >= 8 || (gapDelta <= 0 && badDelta <= 0)) {
      this.lowFpsSamples = 0;
      return;
    }
    this.lowFpsSamples++;
    if (this.lowFpsSamples < 6) return;
    this.lowFpsSamples = 0;
    const curScale = this.sessionRenderScaleOverride > 0 ? this.sessionRenderScaleOverride : this.renderScale;
    if (curScale <= 0.5) return;
    const next = curScale > 0.9 ? 0.75 : 0.5;
    this.sessionRenderScaleOverride = next;
    this.logConnection(`帧率过低且丢包增长，本会话临时降档: 渲染清晰度 ${Math.round(next * 100)}%`);
    this.showToast(`画质流畅度偏低，本会话临时降至 ${Math.round(next * 100)}% 清晰度并重连...`, 2500);
    this.scheduleQualityReconnect();
  }

  private scheduleQualityReconnect(): void {
    if (!this.connected || this.refreshingQuality) return;
    this.clearRefreshReconnectTimer();
    this.refreshingQuality = true;
    this.isRefreshingReconnect = true;
    this.stopPolling();
    macshare.disconnect();
    this.connected = false;
    this.refreshReconnectTimer = setTimeout(() => {
      this.refreshReconnectTimer = -1;
      this.isRefreshingReconnect = false;
      this.refreshingQuality = false;
      if (!this.pageVisible || !this.shouldAutoReconnect) return;
      if (this.host.trim() && this.username.trim()) {
        this.doConnect(true);
      }
    }, 200);
  }

  private onSessionModeChanged(): void {
    if (this.isRefreshingReconnect) return;
    const inSession = this.connected || this.sshActive;
    this.applyImmersiveBar(inSession);
    if (this.connected && this.showTopBar) {
      this.scheduleTopBarAutoHide();
    } else {
      this.clearTopBarAutoHide();
    }
    if (!inSession) {
      this.probeHomeHostsOnline();
    }
  }

  private clearRefreshReconnectTimer(): void {
    if (this.refreshReconnectTimer !== -1) {
      clearTimeout(this.refreshReconnectTimer);
      this.refreshReconnectTimer = -1;
    }
    this.isRefreshingReconnect = false;
    this.refreshingQuality = false;
  }

  private clearRotateRenegTimer(): void {
    if (this.rotateRenegTimer !== -1) {
      clearTimeout(this.rotateRenegTimer);
      this.rotateRenegTimer = -1;
    }
  }

  private scheduleRotateRenegotiate(): void {
    this.clearRotateRenegTimer();
    this.rotateRenegTimer = setTimeout(() => {
      this.rotateRenegTimer = -1;
      if (!this.connected || this.sshActive || this.activeSessionKind !== 'mac') return;
      if (!this.useVirtualDisplay || !this.autoRotateVirtualDisplay) {
        this.pendingRotateAdapt = false;
        return;
      }
      if (!this.pageVisible || this.refreshingQuality) {
        this.pendingRotateAdapt = true;
        return;
      }
      if (this.screenW <= 0 || this.screenH <= 0) return;
      const newAspect = this.screenW / this.screenH;
      this.pendingRotateAdapt = false;
      if (Math.abs(newAspect - this.videoAspect) < 0.12) return;
      // Seamless in-place resize: updating videoAspect triggers XComponent on_surface_changed -> 0x1d resize (no disconnect flash)
      this.videoAspect = newAspect;
      this.logConnection(`横竖屏切换，无缝适配 Mac 虚拟屏 (${Math.round(this.screenW)}x${Math.round(this.screenH)})`);
    }, 450);
  }

  private applyImmersiveBar(immersive: boolean): void {
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    window.getLastWindow(ctx).then((win: window.Window) => {
      try {
        win.setWindowSystemBarEnable(immersive ? [] : ['status', 'navigation']);
      } catch (_e) {}
    }).catch(() => {});
  }

  private clearTopBarAutoHide(): void {
    if (this.topBarAutoHideTimer !== -1) {
      clearTimeout(this.topBarAutoHideTimer);
      this.topBarAutoHideTimer = -1;
    }
  }

  private scheduleTopBarAutoHide(): void {
    this.clearTopBarAutoHide();
    if (!this.autoHideTopBar || !this.connected || !this.showTopBar) return;
    this.topBarAutoHideTimer = setTimeout(() => {
      this.topBarAutoHideTimer = -1;
      if (this.autoHideTopBar && this.connected && !this.showPanel && !this.showSwitcher && !this.showFileModal) {
        this.showTopBar = false;
      }
    }, 5000);
  }

  private parseCustomShortcuts(): QuickKey[] {
    const out: QuickKey[] = [];
    const lines = this.customShortcutsRaw.split(/\r?\n/);
    for (let i = 0; i < lines.length && out.length < 12; i++) {
      const line = lines[i].trim();
      if (!line) continue;
      const parts = line.split('|');
      if (parts.length < 3) continue;
      const label = parts[0].trim();
      const rawKey = parts[1].trim();
      const rawMod = parts[2].trim();
      const keyBase = (rawKey.startsWith('0x') || rawKey.startsWith('0X')) ? 16 : 10;
      const modBase = (rawMod.startsWith('0x') || rawMod.startsWith('0X')) ? 16 : 10;
      const keysym = parseInt(rawKey, keyBase);
      const mod = parseInt(rawMod, modBase);
      if (!label || isNaN(keysym) || keysym <= 0 || keysym > 0xFFFF || isNaN(mod) || mod < 0 || mod > 15) continue;
      out.push({ label: label, keysym: keysym, mod: mod });
    }
    return out;
  }

  private parseSnippets(): QuickSnippet[] {
    const out: QuickSnippet[] = [];
    const lines = this.quickSnippetsRaw.split(/\r?\n/);
    for (let i = 0; i < lines.length && out.length < 12; i++) {
      const line = lines[i].trim();
      if (!line) continue;
      const idx = line.indexOf('|');
      if (idx <= 0 || idx >= line.length - 1) continue;
      const label = line.substring(0, idx).trim();
      const text = line.substring(idx + 1).trim();
      if (label && text) out.push({ label: label, text: text });
    }
    return out;
  }

  private activeCapsuleShortcuts(): QuickKey[] {
    const base: QuickKey[] = [];
    if (this.activeSessionKind === 'rdp') {
      base.push({ label: 'Ctrl+S', keysym: 0x0073, mod: 1 });
      base.push({ label: 'Ctrl+Z', keysym: 0x007A, mod: 1 });
      base.push({ label: 'Ctrl+W', keysym: 0x0077, mod: 1 });
      base.push({ label: 'Alt+Tab', keysym: 0xFF09, mod: 2 });
      base.push({ label: 'Ctrl+C', keysym: 0x0063, mod: 1 });
    } else {
      base.push({ label: '⌘S', keysym: 0x0073, mod: 1 });
      base.push({ label: '⌘Z', keysym: 0x007A, mod: 1 });
      base.push({ label: '⌘W', keysym: 0x0077, mod: 1 });
      base.push({ label: '⌘Tab', keysym: 0xFF09, mod: 1 });
      base.push({ label: '⌘C', keysym: 0x0063, mod: 1 });
    }
    const custom = this.parseCustomShortcuts();
    for (let i = 0; i < custom.length; i++) {
      let dup = false;
      for (let j = 0; j < base.length; j++) {
        if (base[j].label === custom[i].label) { dup = true; break; }
      }
      if (!dup) base.push(custom[i]);
    }
    return base;
  }

  private probeHomeHostsOnline(force: boolean = false): void {
    const now = Date.now();
    if (!force && (now - this.lastProbeMs) < 10000) return;
    this.lastProbeMs = now;
    const ips: string[] = [];
    for (let i = 0; i < this.recentHosts.length; i++) {
      const ip = this.recentHosts[i].host.trim();
      if (ip && ips.indexOf(ip) < 0) ips.push(ip);
    }
    for (let i = 0; i < this.rdpHosts.length; i++) {
      const ip = this.rdpHosts[i].host.trim();
      if (ip && ips.indexOf(ip) < 0) ips.push(ip);
    }
    for (let i = 0; i < ips.length; i++) {
      const targetIp = ips[i];
      if (this.probingHosts.has(targetIp)) continue;
      this.probingHosts.add(targetIp);
      MacFileClient.pingInfo(targetIp).then((info: MacCertPinResult) => {
        this.probingHosts.delete(targetIp);
        if (this.onlineHosts[targetIp] !== info.ok) {
          const next: Record<string, boolean> = {};
          const keys = Object.keys(this.onlineHosts);
          for (let k = 0; k < keys.length; k++) {
            next[keys[k]] = this.onlineHosts[keys[k]];
          }
          next[targetIp] = info.ok;
          this.onlineHosts = next;
        }
      });
    }
  }

  private recordTransfer(direction: 'up' | 'down', name: string, size: number, host: string, ok: boolean): void {
    const rec: MacTransferRecord = {
      id: `${Date.now()}_${Math.floor(Math.random() * 10000)}`,
      direction: direction,
      name: name,
      size: size,
      host: host,
      ok: ok,
      ts: Date.now()
    };
    const next = [rec].concat(this.transferHistory).slice(0, 30);
    this.transferHistory = next;
    this.savePreferences();
  }

  private triggerFrameRefresh(): void {
    this.triggerHaptic();
    if (!this.connected) return;
    if (this.fps === 0) {
      const wasRdp = this.activeSessionKind === 'rdp';
      const rdpProf = this.lastRdpProfile;
      const rdpPass = this.lastRdpPassword;
      const canMac = !wasRdp && !!this.host.trim() && !!this.username.trim();
      if ((wasRdp && rdpProf) || canMac) {
        this.showToast(wasRdp ? '画面无帧率，正在重置并重连 RDP...' : '画面无帧率，正在重置并重连 Mac...');
        this.clearRefreshReconnectTimer();
        this.isRefreshingReconnect = true;
        this.stopPolling();
        macshare.disconnect();
        this.connected = false;
        this.refreshReconnectTimer = setTimeout(() => {
          this.refreshReconnectTimer = -1;
          if (!this.isRefreshingReconnect || !this.pageVisible) {
            this.isRefreshingReconnect = false;
            return;
          }
          this.isRefreshingReconnect = false;
          if (wasRdp && rdpProf) {
            this.doRdpConnect(rdpProf, rdpPass, true);
          } else if (canMac) {
            this.doConnect(true);
          }
        }, 150);
        return;
      }
    }
    macshare.sendPointer(this.cursorX, this.cursorY, 0);
    this.showToast('已请求刷新画面');
  }

  private async applyPairUriIfPresent(raw: string): Promise<'none' | 'ok' | 'pin_failed'> {
    const parsed = MacFileClient.parsePairUri(raw);
    if (!parsed) return 'none';
    this.macFsTargetHost = parsed.host;
    this.macFsToken = parsed.token;
    this.macFsCertFp = '';
    this.pendingRetrustFp = '';
    this.pendingRetrustPem = '';
    this.macFsPath = '';
    this.macFsEntries = [];
    this.macFsOnline = false;
    this.macFsError = '';
    MacFileClient.setHostPort(parsed.host, parsed.port);
    this.savePreferences();
    this.sftpHostLabel = `${parsed.os === 'win' ? 'Windows' : 'Mac'} 安全文件服务 (https://${parsed.host}:${parsed.port})`;
    if (parsed.fp) {
      this.macFsBusy = true;
      const pin = await MacFileClient.fetchAndPinCert(parsed.host, parsed.port, parsed.fp);
      this.macFsBusy = false;
      if (!pin.ok) {
        this.macFsError = pin.error || '证书指纹校验失败';
        this.showToast(this.macFsError, 3500);
        return 'pin_failed';
      }
      this.macFsCertFp = pin.fingerprint;
    }
    return 'ok';
  }

  private async retrustActiveLanCert(): Promise<void> {
    const pairStatus = await this.applyPairUriIfPresent(this.macFsToken);
    if (pairStatus === 'pin_failed') return;
    const h = this.getActiveFsHost();
    if (!h) return;
    this.macFsBusy = true;
    const peek = await MacFileClient.peekServerCert(h);
    this.macFsBusy = false;
    if (peek.ok && peek.pem) {
      this.pendingRetrustFp = peek.fingerprint || '(未知指纹)';
      this.pendingRetrustPem = peek.pem;
    } else {
      this.showToast(peek.error || '获取服务器证书失败');
    }
  }

  private async confirmRetrustLanCert(): Promise<void> {
    const h = this.getActiveFsHost();
    if (!h || !this.pendingRetrustPem) return;
    const ok = MacFileClient.commitPinnedCert(h, this.pendingRetrustPem);
    const newFp = this.pendingRetrustFp;
    this.pendingRetrustFp = '';
    this.pendingRetrustPem = '';
    if (!ok) {
      this.showToast('保存新证书失败');
      return;
    }
      this.macFsCertFp = newFp;
      this.macFsError = '';
      this.logConnection(`信任新证书 ${h}`);
      this.showToast('已确认并信任新证书');
    if (this.macFsToken.trim()) {
      await this.loadMacFsDir(this.macFsPath);
    }
  }

  private cancelRetrustLanCert(): void {
    this.pendingRetrustFp = '';
    this.pendingRetrustPem = '';
  }

  private async scanPairQrCode(): Promise<void> {
    const ctx = this.getAbilityContext();
    if (!ctx) return;
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.QR_CODE],
        enableMultiMode: false,
        enableAlbum: true
      };
      const result: scanBarcode.ScanResult = await scanBarcode.startScanForResult(ctx, options);
      const raw = result && result.originalValue ? result.originalValue.trim() : '';
      if (!raw) return;
      const pairStatus = await this.applyPairUriIfPresent(raw);
      if (pairStatus === 'ok') {
        this.showToast(`扫码成功: ${this.macFsTargetHost}`);
        await this.loadMacFsDir('');
      } else if (pairStatus === 'none') {
        this.macFsToken = raw;
        await this.loadMacFsDir('');
      }
    } catch (_e) {
      this.showToast('扫码取消或当前设备不支持扫码');
    }
  }

  private async pullLanClipboard(): Promise<void> {
    const pairStatus = await this.applyPairUriIfPresent(this.macFsToken);
    if (pairStatus === 'pin_failed') return;
    const h = this.getActiveFsHost();
    const tok = this.macFsToken.trim() || SecureVault.loadPassword(h, '__macfs_token__');
    if (!h || !tok) return;
    this.clipboardBusyCount++;
    let txt = '';
    try {
      txt = await MacFileClient.getClipboardText(h, tok);
    } finally {
      this.clipboardBusyCount = Math.max(0, this.clipboardBusyCount - 1);
    }
    if (!txt) {
      this.showToast('电脑剪贴板暂无文字');
      return;
    }
    this.lastSyncedRemoteClip = txt;
    try {
      const pb = pasteboard.getSystemPasteboard();
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, txt);
      await pb.setData(data);
      this.showToast(`已读取电脑剪贴板 (${txt.length} 字)`);
    } catch (_e) {
      this.showToast('写入手机剪贴板失败');
    }
  }

  private async readPhoneClipboardText(): Promise<string> {
    const pb = pasteboard.getSystemPasteboard();
    const data = await pb.getData();
    if (!data) return '';
    try {
      const primary = data.getPrimaryText();
      if (primary && primary.length > 0) return primary;
    } catch (_e) {}
    try {
      const uri = data.getPrimaryUri();
      if (uri && uri.length > 0) return uri;
    } catch (_eUri) {}
    try {
      const html = data.getPrimaryHtml();
      if (html && html.length > 0) {
        return html
          .replace(/<br\s*\/?>/gi, '\n')
          .replace(/<\/(p|div|li|tr|h[1-6])>/gi, '\n')
          .replace(/<[^>]+>/g, '')
          .replace(/&nbsp;/g, ' ')
          .replace(/&lt;/g, '<')
          .replace(/&gt;/g, '>')
          .replace(/&amp;/g, '&')
          .replace(/&quot;/g, '"')
          .replace(/&#39;|&apos;/g, '\'')
          .trim();
      }
    } catch (_e2) {}
    try {
      const count = data.getRecordCount();
      for (let i = 0; i < count; i++) {
        const rec = data.getRecord(i);
        if (rec && rec.plainText && rec.plainText.length > 0) {
          return rec.plainText;
        }
        if (rec && rec.uri && rec.uri.length > 0) {
          return rec.uri;
        }
        if (rec && rec.htmlText && rec.htmlText.length > 0) {
          const stripped = rec.htmlText
            .replace(/<br\s*\/?>/gi, '\n')
            .replace(/<\/(p|div|li|tr|h[1-6])>/gi, '\n')
            .replace(/<[^>]+>/g, '')
            .replace(/&nbsp;/g, ' ')
            .replace(/&lt;/g, '<')
            .replace(/&gt;/g, '>')
            .replace(/&amp;/g, '&')
            .replace(/&quot;/g, '"')
            .replace(/&#39;|&apos;/g, '\'')
            .trim();
          if (stripped.length > 0) return stripped;
        }
      }
    } catch (_e3) {}
    return '';
  }

  private async pushLanClipboard(): Promise<void> {
    let txt = '';
    try {
      txt = await this.readPhoneClipboardText();
    } catch (_e) {
      this.showToast('未获剪贴板权限或读取失败');
      return;
    }
    if (!txt) {
      this.showToast('手机剪贴板暂无文字');
      return;
    }
    const pairStatus = await this.applyPairUriIfPresent(this.macFsToken);
    if (pairStatus === 'pin_failed') return;
    const h = this.getActiveFsHost();
    const tok = this.macFsToken.trim() || SecureVault.loadPassword(h, '__macfs_token__');
    if (!h || !tok) return;
    this.clipboardBusyCount++;
    let ok = false;
    try {
      ok = await MacFileClient.setClipboardText(h, tok, txt);
    } finally {
      this.clipboardBusyCount = Math.max(0, this.clipboardBusyCount - 1);
    }
    if (ok) {
      this.lastSyncedRemoteClip = txt;
    }
    this.showToast(ok ? `已发送到电脑剪贴板 (${txt.length} 字)` : '发送剪贴板失败');
  }

  private scheduleSavePreferences(): void {
    if (this.prefSaveTimer !== -1) {
      clearTimeout(this.prefSaveTimer);
    }
    this.prefSaveTimer = setTimeout(() => {
      this.prefSaveTimer = -1;
      this.savePreferences();
    }, 500);
  }

  aboutToDisappear(): void {
    this.stopClipboardSync();
    this.hideResumePastePill();
    if (this.prefSaveTimer !== -1) {
      clearTimeout(this.prefSaveTimer);
      this.prefSaveTimer = -1;
      this.savePreferences();
    }
    this.clearReconnectTimer();
    this.clearRefreshReconnectTimer();
    this.clearRotateRenegTimer();
    this.clearTopBarAutoHide();
    this.clearLongPressTimer();
    this.clearTwoFingerRightTimer();
    this.stopEdgeAutoScroll();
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
    if (this.showGestureGuide) {
      this.showGestureGuide = false;
      return true;
    }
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
      this.autoHideTopBar = this.pref.getSync('autoHideTopBar', false) as boolean;
      this.voiceAutoSend = this.pref.getSync('voiceAutoSend', false) as boolean;
      this.voicePostProcess = this.pref.getSync('voicePostProcess', true) as boolean;
      this.voicePunctCmd = this.pref.getSync('voicePunctCmd', true) as boolean;
      this.voiceCustomHotwords = this.pref.getSync('voiceCustomHotwords', '') as string;
      this.voiceCorrectionDict = this.pref.getSync('voiceCorrectionDict', '') as string;
      this.quickSnippetsRaw = this.pref.getSync('quickSnippetsRaw', '') as string;
      this.customShortcutsRaw = this.pref.getSync('customShortcutsRaw', '') as string;
      this.gestureTwoFingerTap = this.pref.getSync('gestureTwoFingerTap', true) as boolean;
      this.gestureThreeFinger = this.pref.getSync('gestureThreeFinger', true) as boolean;
      this.autoQuality = this.pref.getSync('autoQuality', true) as boolean;
      this.autoRotateVirtualDisplay = this.pref.getSync('autoRotateVirtualDisplay', true) as boolean;
      this.clipboardAutoPull = this.pref.getSync('clipboardAutoPullV2', true) as boolean;
      const rawVoiceHist = this.pref.getSync('voiceHistory', '[]') as string;
      try {
        const parsedVoiceHist = JSON.parse(rawVoiceHist) as string[];
        if (Array.isArray(parsedVoiceHist)) {
          this.voiceHistory = parsedVoiceHist.slice(0, 10);
        }
      } catch (_e4) {
        this.voiceHistory = [];
      }
      const rawHist = this.pref.getSync('transferHistory', '[]') as string;
      try {
        const parsedHist = JSON.parse(rawHist) as MacTransferRecord[];
        if (Array.isArray(parsedHist)) {
          this.transferHistory = parsedHist.slice(0, 30);
        }
      } catch (_e5) {
        this.transferHistory = [];
      }
      const rawLog = this.pref.getSync('connectionLog', '[]') as string;
      try {
        const parsedLog = JSON.parse(rawLog) as string[];
        if (Array.isArray(parsedLog)) {
          this.connectionLog = parsedLog.slice(0, 30);
        }
      } catch (_eLog) {
        this.connectionLog = [];
      }
      const rawPorts = this.pref.getSync('macFsPorts', '{}') as string;
      try {
        const parsedPorts = JSON.parse(rawPorts) as Record<string, number>;
        if (parsedPorts && typeof parsedPorts === 'object') {
          MacFileClient.loadHostPorts(parsedPorts);
        }
      } catch (_e6) {}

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
      this.pref.putSync('autoHideTopBar', this.autoHideTopBar);
      this.pref.putSync('voiceAutoSend', this.voiceAutoSend);
      this.pref.putSync('voicePostProcess', this.voicePostProcess);
      this.pref.putSync('voicePunctCmd', this.voicePunctCmd);
      this.pref.putSync('voiceCustomHotwords', this.voiceCustomHotwords);
      this.pref.putSync('voiceCorrectionDict', this.voiceCorrectionDict);
      this.pref.putSync('voiceHistory', JSON.stringify(this.voiceHistory.slice(0, 10)));
      this.pref.putSync('quickSnippetsRaw', this.quickSnippetsRaw);
      this.pref.putSync('customShortcutsRaw', this.customShortcutsRaw);
      this.pref.putSync('gestureTwoFingerTap', this.gestureTwoFingerTap);
      this.pref.putSync('gestureThreeFinger', this.gestureThreeFinger);
      this.pref.putSync('autoQuality', this.autoQuality);
      this.pref.putSync('autoRotateVirtualDisplay', this.autoRotateVirtualDisplay);
      this.pref.putSync('clipboardAutoPullV2', this.clipboardAutoPull);
      this.pref.putSync('connectionLog', JSON.stringify(this.connectionLog.slice(0, 30)));
      this.pref.putSync('transferHistory', JSON.stringify(this.transferHistory.slice(0, 30)));
      this.pref.putSync('macFsPorts', JSON.stringify(MacFileClient.exportHostPorts()));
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
      this.logConnection(`连接 RDP ${item.host}:${item.port}`);
    } else {
      this.showToast('启动 Windows RDP 连接失败');
      this.logConnection(`连接 RDP 失败 ${item.host}:${item.port}`);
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

  private async pasteToSsh(): Promise<void> {
    if (!this.sshConnected) return;
    try {
      const txt = await this.readPhoneClipboardText();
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

  private panMarginX(): number {
    return Math.min(56, this.screenW * 0.14);
  }

  private panBottomSafe(): number {
    return this.activeBottomInset() + (this.kbDockMode === 1 ? 66 : 24) + 28;
  }

  private panMinY(): number {
    const topSafe = (this.showTopBar ? 52 : 16) + 28;
    return Math.min(topSafe, this.screenH * 0.35);
  }

  private panMaxY(minY: number): number {
    return Math.max(minY + 40, this.screenH - this.panBottomSafe());
  }

  private followCursorWithPan(): void {
    if (this.zoomScale <= 1.02 || this.screenW <= 0 || this.screenH <= 0) return;
    const marginX = this.panMarginX();
    const minY = this.panMinY();
    const maxY = this.panMaxY(minY);
    const sx = this.cursorScreenX();
    const sy = this.cursorScreenY();
    let changed = false;
    if (sx < marginX) {
      this.panX += (marginX - sx);
      changed = true;
    } else if (sx > this.screenW - marginX) {
      this.panX -= (sx - (this.screenW - marginX));
      changed = true;
    }
    if (sy < minY) {
      this.panY += (minY - sy);
      changed = true;
    } else if (sy > maxY) {
      this.panY -= (sy - maxY);
      changed = true;
    }
    if (changed) {
      this.clampPan();
    }
  }

  private stopEdgeAutoScroll(): void {
    if (this.edgeScrollTimer !== -1) {
      clearInterval(this.edgeScrollTimer);
      this.edgeScrollTimer = -1;
    }
  }

  private startEdgeAutoScroll(): void {
    if (this.edgeScrollTimer !== -1) return;
    this.edgeScrollTick = 0;
    this.edgeScrollTimer = setInterval(() => {
      if (!this.connected || this.readOnly || (!this.touchActive && !this.vMouseActive)) {
        this.stopEdgeAutoScroll();
        return;
      }
      if (this.pinchActive || this.maxTouchPoints >= 2) return;
      this.edgeScrollTick++;
      const sx = this.cursorScreenX();
      const sy = this.cursorScreenY();
      // Align edge triggers with followCursorWithPan's safe margins (+ hysteresis) so holding near an edge actually pans
      const marginX = this.panMarginX();
      const minY = this.panMinY();
      const maxY = this.panMaxY(minY);
      const edgeX = marginX + 6;
      const edgeTop = minY + 4;
      const edgeBottom = maxY - 4;

      // A. Continuous zoomed viewport pan while holding at edge
      if (this.zoomScale > 1.02) {
        const step = 14;
        let panDx = 0;
        let panDy = 0;
        if (sx < edgeX) {
          panDx = step;
        } else if (sx > this.screenW - edgeX) {
          panDx = -step;
        }
        if (sy < edgeTop) {
          panDy = step;
        } else if (sy > edgeBottom) {
          panDy = -step;
        }
        if (panDx !== 0 || panDy !== 0) {
          const oldPanX = this.panX;
          const oldPanY = this.panY;
          this.panX += panDx;
          this.panY += panDy;
          this.clampPan();
          const movedX = this.panX - oldPanX;
          const movedY = this.panY - oldPanY;
          if (movedX !== 0 || movedY !== 0) {
            if (!this.trackpadMode && this.directButtonDown) {
              const norm = this.mapScreenToNormalized(this.edgePointerX, this.edgePointerY);
              this.cursorX = norm[0];
              this.cursorY = norm[1];
            } else if (this.areaW > 0 && this.areaH > 0) {
              this.cursorX = this.clamp01(this.cursorX - movedX / (this.areaW * this.zoomScale));
              this.cursorY = this.clamp01(this.cursorY - movedY / (this.areaH * this.zoomScale));
            }
            const btnMask = (this.touchDragging || this.directButtonDown || this.vMouseDragLock) ? 1 : 0;
            macshare.sendPointer(this.cursorX, this.cursorY, btnMask);
            return;
          }
        }
      }

      // B. Remote page vertical auto-scroll while dragging near top/bottom screen edge
      const isDragging = this.touchDragging || this.directButtonDown || this.vMouseDragLock;
      if (isDragging && (this.edgeScrollTick % 2 === 0)) {
        if (sy < edgeTop) {
          this.emitScroll(0, 1);
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
        } else if (sy > edgeBottom) {
          this.emitScroll(0, -1);
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
        }
      }
    }, 60);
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

  private clearTwoFingerRightTimer(): void {
    if (this.twoFingerRightTimer !== -1) {
      clearTimeout(this.twoFingerRightTimer);
      this.twoFingerRightTimer = -1;
    }
  }

  private handleTwoFingerTapComplete(now: number): void {
    if (this.lastTwoFingerTapMs > 0 && (now - this.lastTwoFingerTapMs) < 350) {
      this.clearTwoFingerRightTimer();
      this.lastTwoFingerTapMs = 0;
      this.triggerHaptic();
      this.showTopBar = !this.showTopBar;
      if (this.showTopBar) {
        this.scheduleTopBarAutoHide();
      }
    } else {
      this.lastTwoFingerTapMs = now;
      this.clearTwoFingerRightTimer();
      this.twoFingerRightTimer = setTimeout(() => {
        this.twoFingerRightTimer = -1;
        this.lastTwoFingerTapMs = 0;
        if (!this.readOnly && this.connected) {
          macshare.clickAtCursor(2);
        }
      }, 380);
    }
  }

  private handleThreeFingerMove(px: number, py: number): void {
    if (this.threeFingerSwipeFired || this.activeSessionKind !== 'mac') return;
    const dxTotal = px - this.threeFingerStartX;
    const dyTotal = py - this.threeFingerStartY;
    if (dyTotal < -55 && Math.abs(dyTotal) > Math.abs(dxTotal) * 1.3) {
      this.threeFingerSwipeFired = true;
      this.triggerHaptic();
      macshare.sendKeyTap(0xFF52, 4);
      this.showToast('调度中心');
    } else if (Math.abs(dxTotal) > 65 && Math.abs(dxTotal) > Math.abs(dyTotal) * 1.3) {
      this.threeFingerSwipeFired = true;
      this.triggerHaptic();
      macshare.sendKeyTap(dxTotal > 0 ? 0xFF51 : 0xFF53, 4);
      this.showToast('切换桌面');
    }
  }

  private fpsWavePoints(): Array<[number, number]> {
    const pts: Array<[number, number]> = [];
    const n = this.fpsHistory.length;
    if (n <= 1) return [[0, 12], [44, 12]];
    for (let i = 0; i < n; i++) {
      const x = (i * 44) / (n - 1);
      const clamped = Math.max(0, Math.min(120, this.fpsHistory[i]));
      const y = 12 - (clamped / 120) * 11;
      pts.push([x, y]);
    }
    return pts;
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
        this.longPressReadyDrag = false;
        this.threeFingerSwipeFired = false;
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
                this.longPressReadyDrag = true;
                this.triggerHaptic();
              }
            }, 360);
          }
        }
      } else if (nPts >= 2) {
        this.clearLongPressTimer();
        this.stopEdgeAutoScroll();
        this.longPressReadyDrag = false;
        this.maxTouchPoints = Math.max(this.maxTouchPoints, nPts);
        if (this.directButtonDown) {
          this.directButtonDown = false;
          macshare.sendPointer(this.cursorX, this.cursorY, 0);
        }
        this.lastX = px;
        this.lastY = py;
        if (nPts >= 3) {
          this.threeFingerStartX = px;
          this.threeFingerStartY = py;
          this.threeFingerSwipeFired = false;
        }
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

      if (nPts >= 3 || this.maxTouchPoints >= 3) {
        if (this.gestureThreeFinger) this.handleThreeFingerMove(px, py);
        return;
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
        this.edgePointerX = px;
        this.edgePointerY = py;
        const norm = this.mapScreenToNormalized(px, py);
        this.cursorX = norm[0];
        this.cursorY = norm[1];
        if (this.longPressReadyDrag) {
          this.longPressReadyDrag = false;
          this.directButtonDown = true;
          this.followCursorWithPan();
          this.startEdgeAutoScroll();
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
          this.lastMoveSendMs = now;
        } else if (!this.directButtonDown && this.zoomScale > 1.05) {
          this.panX += dx;
          this.panY += dy;
          this.clampPan();
          return;
        } else if (!this.directButtonDown && this.touchMoved) {
          this.directButtonDown = true;
          this.followCursorWithPan();
          this.startEdgeAutoScroll();
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
          this.lastMoveSendMs = now;
        } else if (this.directButtonDown) {
          this.followCursorWithPan();
          this.startEdgeAutoScroll();
          if ((now - this.lastMoveSendMs) >= MOVE_THROTTLE_MS) {
            this.lastMoveSendMs = now;
            macshare.sendPointer(this.cursorX, this.cursorY, 1);
          }
        }
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (!this.touchActive) return;
      if (e.type === TouchType.Cancel || nPts <= 1) {
        this.clearLongPressTimer();
        this.stopEdgeAutoScroll();
        if (!this.readOnly) {
          if (this.directButtonDown) {
            const norm = this.mapScreenToNormalized(px, py);
            this.cursorX = norm[0];
            this.cursorY = norm[1];
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
            this.directButtonDown = false;
          } else if (this.longPressReadyDrag) {
            this.longPressReadyDrag = false;
            macshare.clickAtCursor(2);
          } else if (this.maxTouchPoints >= 3) {
            if (this.gestureThreeFinger && !this.threeFingerSwipeFired && !this.touchMoved && (now - this.downTimeMs) < 350) {
              this.triggerHaptic();
              macshare.clickAtCursor(4);
            }
          } else if (this.maxTouchPoints === 2) {
            if (this.gestureTwoFingerTap && !this.pinchActive && !this.touchMoved && (now - this.downTimeMs) < 320) {
              this.handleTwoFingerTapComplete(now);
            }
          } else if (!this.longPressFired && !this.pinchActive && !this.touchMoved && (now - this.downTimeMs) < 350) {
            const norm = this.mapScreenToNormalized(px, py);
            this.cursorX = norm[0];
            this.cursorY = norm[1];
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
            macshare.clickAtCursor(1);
          }
        }
        this.touchActive = false;
        this.touchMoved = false;
        this.longPressFired = false;
        this.longPressReadyDrag = false;
        this.threeFingerSwipeFired = false;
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
        this.longPressReadyDrag = false;
        this.threeFingerSwipeFired = false;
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
          if (!this.readOnly && nPts === 1) {
            this.clearLongPressTimer();
            this.longPressTimer = setTimeout(() => {
              this.longPressTimer = -1;
              if (this.touchActive && !this.touchMoved && this.maxTouchPoints === 1 && !this.touchDragging && !this.readOnly) {
                this.longPressReadyDrag = true;
                this.triggerHaptic();
              }
            }, 360);
          }
        }
      } else if (nPts > this.maxTouchPoints) {
        this.clearLongPressTimer();
        this.stopEdgeAutoScroll();
        this.longPressReadyDrag = false;
        this.maxTouchPoints = nPts;
        this.lastX = px;
        this.lastY = py;
        if (nPts >= 3) {
          this.threeFingerStartX = px;
          this.threeFingerStartY = py;
          this.threeFingerSwipeFired = false;
        }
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
        this.clearLongPressTimer();
      }

      if (nPts >= 3 || this.maxTouchPoints >= 3) {
        if (this.gestureThreeFinger) this.handleThreeFingerMove(px, py);
        return;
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
        if (this.longPressReadyDrag && this.maxTouchPoints === 1) {
          this.longPressReadyDrag = false;
          this.touchDragging = true;
          macshare.sendPointer(this.cursorX, this.cursorY, 1);
        }
        const sens = this.trackpadSpeedPct / 100.0;
        const divW = this.areaW * (1 + (this.zoomScale - 1) * 0.5);
        const divH = this.areaH * (1 + (this.zoomScale - 1) * 0.5);
        this.cursorX = this.clamp01(this.cursorX + (dx * sens) / divW);
        this.cursorY = this.clamp01(this.cursorY + (dy * sens) / divH);
        this.followCursorWithPan();
        this.startEdgeAutoScroll();
        if ((now - this.lastMoveSendMs) >= MOVE_THROTTLE_MS) {
          this.lastMoveSendMs = now;
          const btnMask = (this.touchDragging || this.vMouseDragLock) ? 1 : 0;
          macshare.sendPointer(this.cursorX, this.cursorY, btnMask);
        }
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      if (!this.touchActive) return;
      if (e.type === TouchType.Cancel || nPts <= 1) {
        this.clearLongPressTimer();
        this.stopEdgeAutoScroll();
        if (!this.readOnly) {
          if (this.touchDragging) {
            macshare.sendPointer(this.cursorX, this.cursorY, 0);
            this.touchDragging = false;
            this.lastTapTimeMs = 0;
          } else if (this.longPressReadyDrag) {
            this.longPressReadyDrag = false;
            macshare.clickAtCursor(2);
          } else if (this.maxTouchPoints >= 3) {
            if (this.gestureThreeFinger && !this.threeFingerSwipeFired && !this.touchMoved && (now - this.downTimeMs) < 350) {
              this.triggerHaptic();
              macshare.clickAtCursor(4);
            }
          } else if (this.maxTouchPoints === 2) {
            if (this.gestureTwoFingerTap && !this.pinchActive && !this.touchMoved && (now - this.downTimeMs) < 320) {
              this.handleTwoFingerTapComplete(now);
            }
          } else if (!this.pinchActive && !this.touchMoved && (now - this.downTimeMs) < 320) {
            if (this.vMouseDragLock) {
              this.setVMouseDragLock(false);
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
        this.longPressReadyDrag = false;
        this.threeFingerSwipeFired = false;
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
        const nextHist = this.fpsHistory.slice(1);
        nextHist.push(this.fps);
        this.fpsHistory = nextHist;
        this.lastDecodedFrames = st.decodedFrames;
        this.lastPollTime = now;
        if (this.connected && this.pageVisible && this.activeSessionKind === 'mac') {
          this.evaluateAutoQuality(st.packetGaps, st.srtpBad);
        }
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
        this.fpsHistory = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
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
    if (!isAutoRetry) {
      this.sessionRenderScaleOverride = 0;
    }
    const effectiveScale = (isAutoRetry && this.sessionRenderScaleOverride > 0)
      ? this.sessionRenderScaleOverride : this.renderScale;
    const ok = macshare.connect(
      this.host.trim(),
      this.username.trim(),
      this.password,
      this.codec,
      effectiveScale,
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
      if (this.pendingRotateAdapt) {
        this.pendingRotateAdapt = false;
        this.scheduleRotateRenegotiate();
      }
      this.logConnection(`连接 Mac ${this.host.trim()}`);
      if (this.enableAudio && this.audioMuted) {
        this.showToast('已默认静音，点顶部 🔇 可开启声音');
      }
    } else {
      this.statsText = '启动连接失败，请确认画面已就绪';
      this.logConnection(`连接 Mac 失败 ${this.host.trim()}`);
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

  private getActiveFsHost(): string {
    return (this.macFsTargetHost || this.host).trim();
  }

  private pollHttpsInboxForHost(targetHost: string, label: string): void {
    const h = targetHost.trim();
    if (!h) return;
    const tok = SecureVault.loadPassword(h, '__macfs_token__');
    if (!tok) return;
    MacFileClient.pollInbox(h, tok).then((items: MacInboxItem[]) => {
      if (items.length > 0) {
        if (this.macFsTargetHost !== h ||
            items.length !== this.pendingInboxItems.length ||
            (this.pendingInboxItems.length > 0 && items[0].id !== this.pendingInboxItems[0].id)) {
          this.macFsTargetHost = h;
          this.inboxSourceLabel = label;
          this.pendingInboxItems = items;
        }
      } else if (this.macFsTargetHost === h && this.pendingInboxItems.length > 0) {
        this.pendingInboxItems = [];
      }
    });
  }

  private startInboxPolling(): void {
    this.stopInboxPolling();
    this.inboxPollTimer = setInterval(() => {
      if (!this.pageVisible || this.inboxDownloadingId) return;
      if (this.connected) {
        if (this.activeSessionKind === 'rdp') {
          this.pollRdpWinInbox();
          if (this.lastRdpProfile && this.rdpInboxItems.length === 0) {
            this.pollHttpsInboxForHost(this.lastRdpProfile.host, this.lastRdpProfile.alias || 'Windows');
          }
          return;
        }
        if (this.activeSessionKind === 'mac' && this.host.trim()) {
          this.pollHttpsInboxForHost(this.host.trim(), 'Mac');
        }
        return;
      }
      if (this.sshActive) return;

      // Home screen (no RDP/Mac connected): poll paired Windows & Mac hosts for queued LAN inbox files
      const seen = new Set<string>();
      for (let i = 0; i < this.rdpHosts.length; i++) {
        const rh = this.rdpHosts[i];
        const ip = rh.host.trim();
        if (!ip || seen.has(ip)) continue;
        seen.add(ip);
        if (SecureVault.loadPassword(ip, '__macfs_token__')) {
          this.pollHttpsInboxForHost(ip, rh.alias ? rh.alias : 'Windows');
        }
      }
      for (let i = 0; i < this.recentHosts.length; i++) {
        const mh = this.recentHosts[i];
        const ip = mh.host.trim();
        if (!ip || seen.has(ip)) continue;
        seen.add(ip);
        if (SecureVault.loadPassword(ip, '__macfs_token__')) {
          this.pollHttpsInboxForHost(ip, mh.alias ? mh.alias : 'Mac');
        }
      }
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
    const h = this.getActiveFsHost();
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
      this.recordTransfer('down', item.name, item.size, h, true);
      this.pendingInboxItems = this.pendingInboxItems.filter((x: MacInboxItem) => x.id !== item.id);
      this.showToast(`已保存到手机: ${item.name}`);
    } catch (_e) {
      this.inboxDownloadingId = '';
      this.showToast('保存取消或写入失败');
    }
  }

  private stopClipboardSync(): void {
    if (this.clipboardSyncTimer !== -1) {
      clearInterval(this.clipboardSyncTimer);
      this.clipboardSyncTimer = -1;
    }
  }

  private triggerResumePastePill(): void {
    this.hideResumePastePill();
    this.showResumePastePill = true;
    this.resumePastePillTimer = setTimeout(() => {
      this.resumePastePillTimer = -1;
      this.showResumePastePill = false;
    }, 4500);
  }

  private hideResumePastePill(): void {
    if (this.resumePastePillTimer !== -1) {
      clearTimeout(this.resumePastePillTimer);
      this.resumePastePillTimer = -1;
    }
    this.showResumePastePill = false;
  }

  private startClipboardSync(): void {
    this.stopClipboardSync();
    if (!this.clipboardAutoPull) return;
    this.clipboardSyncTimer = setInterval(() => {
      if (!this.pageVisible || !this.clipboardAutoPull || !this.connected) return;
      this.pollRemoteClipboardForSync();
    }, 2000);
  }

  private async pollRemoteClipboardForSync(forceApply: boolean = false): Promise<void> {
    if (this.clipboardBusyCount > 0) return;
    const h = this.getActiveFsHost();
    if (!h) return;
    const tok = this.macFsToken.trim() || SecureVault.loadPassword(h, '__macfs_token__');
    if (!tok || !MacFileClient.hasPinnedCert(h)) return;
    this.clipboardBusyCount++;
    let res: ClipboardPollResult = { changed: false, rev: this.lastRemoteClipRev, text: '' };
    try {
      res = await MacFileClient.getClipboardTextIfChanged(h, tok, this.lastRemoteClipRev);
    } finally {
      this.clipboardBusyCount = Math.max(0, this.clipboardBusyCount - 1);
    }
    if (res.rev) {
      this.lastRemoteClipRev = res.rev;
    }
    // 首次启动或刚从其他 App 切回前台时仅记录远端基线，不覆盖用户手机上刚复制的内容
    if (this.clipboardSyncBaselineNeeded && !forceApply) {
      this.clipboardSyncBaselineNeeded = false;
      if (res.text) {
        this.lastSyncedRemoteClip = res.text;
      }
      return;
    }
    if (!res.changed || !res.text || res.text === this.lastSyncedRemoteClip) return;
    this.lastSyncedRemoteClip = res.text;
    try {
      const pb = pasteboard.getSystemPasteboard();
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, res.text);
      await pb.setData(data);
      if (!this.clipboardAutoSyncNotified) {
        this.clipboardAutoSyncNotified = true;
        this.showToast(`已同步电脑剪贴板 (${res.text.length}字)`, 1500);
      }
    } catch (_e) {}
  }

  private logConnection(event: string): void {
    const d = new Date();
    const hh = d.getHours() < 10 ? `0${d.getHours()}` : `${d.getHours()}`;
    const mm = d.getMinutes() < 10 ? `0${d.getMinutes()}` : `${d.getMinutes()}`;
    const ss = d.getSeconds() < 10 ? `0${d.getSeconds()}` : `${d.getSeconds()}`;
    this.connectionLog = [`${hh}:${mm}:${ss} ${event}`].concat(this.connectionLog).slice(0, 30);
    this.scheduleSavePreferences();
  }

  private onPairDeepLinkChanged(): void {
    this.handlePendingPairLink();
  }

  private async doApplyPairLink(raw: string): Promise<void> {
    const st = await this.applyPairUriIfPresent(raw);
    if (st === 'none') {
      this.showToast('配对链接格式无效', 3000);
      return;
    }
    if (st === 'pin_failed') return;
    this.macFsMode = true;
    this.showFileModal = true;
    this.showToast(`配对成功: ${this.macFsTargetHost}`);
    await this.loadMacFsDir('');
  }

  private async handlePendingPairLink(): Promise<void> {
    if (!this.uiReady || !this.pageVisible) return;
    if (this.pendingPairSeq <= this.lastHandledPairSeq) return;
    const raw = AppStorage.get<string>('pendingPairUri') || '';
    if (!raw) return;
    this.lastHandledPairSeq = this.pendingPairSeq;
    AppStorage.setOrCreate('pendingPairUri', '');
    const parsed = MacFileClient.parsePairUri(raw);
    if (!parsed) {
      this.showToast('配对链接格式无效', 3000);
      return;
    }
    const fpText = parsed.fp ? parsed.fp : '未提供（将首次信任服务器证书）';
    this.getUIContext().showAlertDialog({
      title: '确认配对连接',
      message: `外部链接请求配对：\n主机: ${parsed.host}:${parsed.port}\n系统: ${parsed.os || '未知'}\n证书指纹: ${fpText}\n\n确认后才会写入并连接，是否继续？`,
      primaryButton: {
        value: '确认配对',
        action: () => { this.doApplyPairLink(raw); }
      },
      secondaryButton: {
        value: '取消',
        action: () => { this.showToast('已取消配对'); }
      }
    });
  }

  private async exportConfig(): Promise<void> {
    const cfg: AppConfigExport = {
      version: 2,
      voiceAutoSend: this.voiceAutoSend,
      voicePostProcess: this.voicePostProcess,
      voicePunctCmd: this.voicePunctCmd,
      voiceCustomHotwords: this.voiceCustomHotwords,
      voiceCorrectionDict: this.voiceCorrectionDict,
      quickSnippetsRaw: this.quickSnippetsRaw,
      customShortcutsRaw: this.customShortcutsRaw,
      gestureTwoFingerTap: this.gestureTwoFingerTap,
      gestureThreeFinger: this.gestureThreeFinger,
      autoQuality: this.autoQuality,
      clipboardAutoPull: this.clipboardAutoPull,
      autoRotateVirtualDisplay: this.autoRotateVirtualDisplay
    };
    try {
      const pb = pasteboard.getSystemPasteboard();
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, JSON.stringify(cfg));
      await pb.setData(data);
      this.showToast('已复制配置 JSON 到剪贴板（不含主机与密码）');
    } catch (_e) {
      this.showToast('复制配置失败');
    }
  }

  private async importConfig(): Promise<void> {
    let raw = '';
    try {
      raw = await this.readPhoneClipboardText();
    } catch (_e) {
      this.showToast('读取剪贴板失败');
      return;
    }
    if (!raw) {
      this.showToast('剪贴板为空');
      return;
    }
    try {
      const cfg = JSON.parse(raw) as AppConfigExport;
      if (!cfg || (cfg.version !== 1 && cfg.version !== 2)) {
        this.showToast('配置格式不支持');
        return;
      }
      if (typeof cfg.voiceAutoSend === 'boolean') this.voiceAutoSend = cfg.voiceAutoSend;
      if (typeof cfg.voicePostProcess === 'boolean') this.voicePostProcess = cfg.voicePostProcess;
      if (typeof cfg.voicePunctCmd === 'boolean') this.voicePunctCmd = cfg.voicePunctCmd;
      if (typeof cfg.voiceCustomHotwords === 'string') this.voiceCustomHotwords = cfg.voiceCustomHotwords;
      if (typeof cfg.voiceCorrectionDict === 'string') this.voiceCorrectionDict = cfg.voiceCorrectionDict;
      if (typeof cfg.quickSnippetsRaw === 'string') this.quickSnippetsRaw = cfg.quickSnippetsRaw;
      if (typeof cfg.customShortcutsRaw === 'string') this.customShortcutsRaw = cfg.customShortcutsRaw;
      if (typeof cfg.gestureTwoFingerTap === 'boolean') this.gestureTwoFingerTap = cfg.gestureTwoFingerTap;
      if (typeof cfg.gestureThreeFinger === 'boolean') this.gestureThreeFinger = cfg.gestureThreeFinger;
      if (typeof cfg.autoQuality === 'boolean') this.autoQuality = cfg.autoQuality;
      if (typeof cfg.autoRotateVirtualDisplay === 'boolean') this.autoRotateVirtualDisplay = cfg.autoRotateVirtualDisplay;
      if (typeof cfg.clipboardAutoPull === 'boolean') {
        this.clipboardAutoPull = cfg.clipboardAutoPull;
        this.clipboardAutoSyncNotified = false;
        this.lastSyncedRemoteClip = '';
        this.startClipboardSync();
      }
      this.savePreferences();
      this.showToast('配置已导入');
    } catch (_e) {
      this.showToast('配置解析失败');
    }
  }

  private resetDefaultSettings(): void {
    this.voiceAutoSend = false;
    this.voicePostProcess = true;
    this.voicePunctCmd = true;
    this.voiceCustomHotwords = '';
    this.voiceCorrectionDict = '';
    this.voiceHistory = [];
    this.voiceCorrectTarget = '';
    this.voiceCorrectRight = '';
    this.quickSnippetsRaw = '';
    this.customShortcutsRaw = '';
    this.gestureTwoFingerTap = true;
    this.gestureThreeFinger = true;
    this.autoQuality = true;
    this.autoRotateVirtualDisplay = true;
    this.clipboardAutoPull = true;
    this.clipboardAutoSyncNotified = false;
    this.lastRemoteClipRev = '';
    this.startClipboardSync();
    this.savePreferences();
    this.showToast('已恢复语音/手势/快捷默认设置');
  }

  private onIncomingShareTextChanged(): void {
    this.processPendingIncomingShareText();
  }

  private async processPendingIncomingShareText(): Promise<void> {
    if (this.incomingShareTextSeq <= this.lastHandledShareTextSeq) return;
    const raw = AppStorage.get<string>('pendingShareText') || '';
    if (!raw) return;
    this.lastHandledShareTextSeq = this.incomingShareTextSeq;
    AppStorage.setOrCreate('pendingShareText', '');
    const normalized = raw.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    if (!normalized) return;

    // 优先发送到当前活动或已配对的电脑剪贴板（无需先建立远程桌面）
    let targetHost = this.getActiveFsHost();
    let targetLabel = targetHost;
    let tok = targetHost ? (this.macFsToken.trim() || SecureVault.loadPassword(targetHost, '__macfs_token__')) : '';
    if (!targetHost || !tok || !MacFileClient.hasPinnedCert(targetHost)) {
      targetHost = '';
      tok = '';
      for (let i = 0; i < this.recentHosts.length; i++) {
        const h = this.recentHosts[i].host.trim();
        const t = SecureVault.loadPassword(h, '__macfs_token__');
        if (h && t && MacFileClient.hasPinnedCert(h)) {
          targetHost = h;
          targetLabel = this.recentHosts[i].alias || h;
          tok = t;
          break;
        }
      }
      if (!targetHost) {
        for (let i = 0; i < this.rdpHosts.length; i++) {
          const h = this.rdpHosts[i].host.trim();
          const t = SecureVault.loadPassword(h, '__macfs_token__');
          if (h && t && MacFileClient.hasPinnedCert(h)) {
            targetHost = h;
            targetLabel = this.rdpHosts[i].alias || h;
            tok = t;
            break;
          }
        }
      }
    }

    let ok = false;
    if (targetHost && tok) {
      this.clipboardBusyCount++;
      try {
        ok = await MacFileClient.setClipboardText(targetHost, tok, normalized);
      } finally {
        this.clipboardBusyCount = Math.max(0, this.clipboardBusyCount - 1);
      }
      if (ok) {
        this.lastSyncedRemoteClip = normalized;
      }
    }
    if (!ok && this.connected && this.activeSessionKind === 'mac') {
      ok = macshare.sendClipboard(normalized);
      targetLabel = 'Mac';
    }
    if (ok) {
      this.showToast(`已发送到 ${targetLabel} 剪贴板 (${normalized.length}字)，电脑按 ⌘V / Ctrl+V 粘贴`, 3500);
    } else {
      this.showToast('未找到已配对的电脑，请先配对安全文件服务或连接远程桌面', 3500);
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
        this.shareUploadStatus = `正在流式回传 (${i + 1}/${items.length}): ${fname}`;
        try {
          const res = await MacFileClient.uploadFromUri(targetHost, macTok, fname, it.uri, (sent: number, tot: number) => {
            if (tot > 0) {
              const pct = Math.min(100, Math.round(sent * 100 / tot));
              this.shareUploadStatus = `正在流式回传 (${i + 1}/${items.length}): ${fname} (${pct}%)`;
            }
          });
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
    const h = this.getActiveFsHost();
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
    const h = this.getActiveFsHost();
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
    const h = this.getActiveFsHost();
    const tok = SecureVault.loadPassword(h, '__macfs_token__') || this.macFsToken.trim();
    this.pendingInboxItems = this.pendingInboxItems.filter((x: MacInboxItem) => x.id !== item.id);
    if (h && tok) {
      await MacFileClient.ackInbox(h, tok, item.id);
    }
  }

  private async loadMacFsDir(relPath: string): Promise<void> {
    const pairStatus = await this.applyPairUriIfPresent(this.macFsToken);
    if (pairStatus === 'pin_failed') return;
    this.macFsError = '';
    const h = this.getActiveFsHost();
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
    const h = this.getActiveFsHost();
    const tok = this.macFsToken.trim();
    const ctx = this.getAbilityContext();
    if (!ctx || !h || !tok) return;
    let uris: Array<string> = [];
    try {
      const docPicker = new picker.DocumentViewPicker(ctx);
      const opts = new picker.DocumentSelectOptions();
      opts.maxSelectNumber = 20;
      uris = await docPicker.select(opts);
    } catch (_e) {
      this.showToast('选择文件取消或读取失败');
      return;
    }
    if (!uris || uris.length === 0) return;
    const tasks: MacUploadTask[] = [];
    for (let i = 0; i < uris.length; i++) {
      const uri = uris[i];
      let decoded = uri;
      try { decoded = decodeURIComponent(uri); } catch (_e2) {}
      const slashIdx = decoded.lastIndexOf('/');
      const fname = (slashIdx >= 0 && slashIdx + 1 < decoded.length)
        ? decoded.substring(slashIdx + 1)
        : `upload_${Date.now()}_${i}`;
      const rel = this.macFsPath ? `${this.macFsPath}/${fname}` : fname;
      tasks.push({ uri: uri, name: fname, rel: rel });
    }
    this.failedUploads = [];
    this.failedUploadCount = 0;
    await this.runUploadQueue(h, tok, tasks);
  }

  private async runUploadQueue(h: string, tok: string, tasks: MacUploadTask[]): Promise<void> {
    this.macFsBusy = true;
    this.macFsError = '';
    let okCount = 0;
    let failCount = 0;
    for (let i = 0; i < tasks.length; i++) {
      const t = tasks[i];
      this.macFsProgressText = `上传 ${i + 1}/${tasks.length}: ${t.name} 0%`;
      this.showToast(`正在流式加密上传 ${i + 1}/${tasks.length}: ${t.name}...`, 1500);
      const res = await MacFileClient.uploadFromUri(h, tok, t.rel, t.uri, (sent: number, total: number) => {
        const pct = total > 0 ? Math.min(100, Math.floor(sent * 100 / total)) : 100;
        this.macFsProgressText = `上传 ${i + 1}/${tasks.length}: ${t.name} ${pct}%`;
      });
      if (res.ok) {
        okCount++;
        this.recordTransfer('up', t.name, res.bytes || 0, h, true);
      } else {
        failCount++;
        this.failedUploads.push(t);
        this.recordTransfer('up', t.name, res.bytes || 0, h, false);
      }
    }
    this.macFsProgressText = '';
    this.macFsBusy = false;
    this.failedUploadCount = this.failedUploads.length;
    this.showToast(failCount === 0 ? `已上传 ${okCount} 个文件` : `上传完成 ${okCount} 成功 / ${failCount} 失败，可点重试`, 3000);
    if (okCount > 0) await this.loadMacFsDir(this.macFsPath);
  }

  private async retryFailedUploads(): Promise<void> {
    if (this.macFsBusy || this.failedUploads.length === 0) return;
    const h = this.getActiveFsHost();
    const tok = this.macFsToken.trim();
    if (!h || !tok) return;
    const tasks = this.failedUploads.slice();
    this.failedUploads = [];
    this.failedUploadCount = 0;
    await this.runUploadQueue(h, tok, tasks);
  }

  private async pickAndDownloadMacFs(entry: SftpEntry): Promise<void> {
    if (this.macFsBusy || entry.isDir) return;
    const h = this.getActiveFsHost();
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
      this.macFsProgressText = `下载: ${entry.name} 0%`;
      this.showToast(`正在流式下载: ${entry.name}...`, 2500);
      const rel = this.macFsPath ? `${this.macFsPath}/${entry.name}` : entry.name;
      const dl = await MacFileClient.downloadToFd(h, tok, rel, dst.fd, (received: number, total: number) => {
        const pct = total > 0 ? Math.min(100, Math.floor(received * 100 / total)) : 100;
        this.macFsProgressText = `下载: ${entry.name} ${pct}%`;
      });
      this.macFsProgressText = '';
      fileIo.closeSync(dst);
      this.macFsBusy = false;
      if (!dl.ok) {
        this.recordTransfer('down', entry.name, entry.size, h, false);
        this.showToast(dl.error || '下载失败', 3500);
        return;
      }
      this.recordTransfer('down', entry.name, entry.size, h, true);
      this.showToast(`下载完成: ${entry.name}`);
    } catch (_e) {
      this.macFsProgressText = '';
      this.macFsBusy = false;
      this.showToast('保存取消或写入失败');
    }
  }

  private async deleteMacFsEntry(entry: SftpEntry): Promise<void> {
    if (this.macFsBusy) return;
    const rel = this.macFsPath ? `${this.macFsPath}/${entry.name}` : entry.name;
    this.macFsBusy = true;
    const res = await MacFileClient.remove(this.getActiveFsHost(), this.macFsToken.trim(), rel);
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
    const res = await MacFileClient.mkdir(this.getActiveFsHost(), this.macFsToken.trim(), rel);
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

  private openLanFileModal(hostIp: string, label: string): void {
    this.failedUploads = [];
    this.failedUploadCount = 0;
    this.macFsProgressText = '';
    const h = hostIp.trim();
    if (!h) return;
    this.triggerHaptic();
    this.showSwitcher = false;
    this.showPanel = false;
    this.showNewFolderInput = false;
    this.rdpShareMode = false;
    this.macFsMode = true;
    this.macFsTargetHost = h;
    this.inboxSourceLabel = label;
    this.sftpHostLabel = `${label} 安全文件服务 (https://${h}:${MacFileClient.getHostPort(h)})`;
    this.macFsToken = SecureVault.loadPassword(h, '__macfs_token__');
    this.macFsError = '';
    this.macFsCertFp = '';
    this.pendingRetrustFp = '';
    this.pendingRetrustPem = '';
    this.macFsPath = '';
    this.macFsEntries = [];
    this.macFsOnline = false;
    this.macFsNeedToken = !this.macFsToken;
    this.showFileModal = true;
    MacFileClient.pingInfo(h).then((info: MacCertPinResult) => {
      this.macFsOnline = info.ok;
      if (info.ok && info.error === 'CERT_MISMATCH') {
        this.macFsError = '服务器证书已变更，请点击下方「重新信任服务器证书」核对新指纹';
        this.logConnection(`证书变更 ${h}`);
        return;
      }
      if (info.fingerprint) this.macFsCertFp = info.fingerprint;
      if (info.ok && this.macFsToken) {
        this.loadMacFsDir(this.macFsPath);
      }
    });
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
      this.openLanFileModal(this.host.trim(), 'Mac');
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
    this.sessionRenderScaleOverride = 0;
    this.pendingRotateAdapt = false;
    this.hideResumePastePill();
    this.clearReconnectTimer();
    this.clearRefreshReconnectTimer();
    this.clearRotateRenegTimer();
    this.reconnectAttempts = 0;
    this.isAutoReconnecting = false;
    this.lastRdpPassword = '';
    this.clearLongPressTimer();
    this.clearTwoFingerRightTimer();
    this.stopEdgeAutoScroll();
    this.stopKeyRepeat();
    this.stopPolling();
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
    this.fpsHistory = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0];
    this.bgMacAlive = false;
    this.bgRdpAlive = false;
    this.statsText = '已断开连接';
    this.logConnection('断开当前会话');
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
    // 仅按当前平台匹配复制快捷键（Mac ⌘C / Windows Ctrl+C），避免 Mac 终端 Ctrl+C 误触发
    const isCopyShortcut = k.keysym === 0x0063 &&
      ((this.activeSessionKind === 'mac' && k.mod === 1) || (this.activeSessionKind === 'rdp' && k.mod === 4));
    if (this.clipboardAutoPull && isCopyShortcut) {
      setTimeout(() => {
        if (this.pageVisible && this.connected && this.clipboardAutoPull) {
          this.clipboardSyncBaselineNeeded = false;
          this.pollRemoteClipboardForSync(true);
        }
      }, 350);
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

  private buildSessionHotwords(): string[] {
    const words: string[] = [];
    // 1. User custom hotwords (highest priority)
    if (this.voiceCustomHotwords.trim().length > 0) {
      const parts = this.voiceCustomHotwords.split(/[,，、;\n\s]+/);
      for (let i = 0; i < parts.length; i++) {
        if (parts[i].trim().length >= 2) words.push(parts[i].trim());
      }
    }
    // 2. Active session host & saved host aliases/usernames
    if (this.username.trim().length >= 2) words.push(this.username.trim());
    if (this.lastRdpProfile) {
      const rAlias = this.lastRdpProfile.alias;
      if (rAlias) words.push(rAlias);
      if (this.lastRdpProfile.username) words.push(this.lastRdpProfile.username);
    }
    if (this.lastSshProfile) {
      const sAlias = this.lastSshProfile.alias;
      if (sAlias) words.push(sAlias);
      if (this.lastSshProfile.username) words.push(this.lastSshProfile.username);
    }
    for (let i = 0; i < this.recentHosts.length; i++) {
      const al = this.recentHosts[i].alias;
      if (al) words.push(al);
      if (this.recentHosts[i].username) words.push(this.recentHosts[i].username);
    }
    for (let i = 0; i < this.rdpHosts.length; i++) {
      const al = this.rdpHosts[i].alias;
      if (al) words.push(al);
      if (this.rdpHosts[i].username) words.push(this.rdpHosts[i].username);
    }
    for (let i = 0; i < this.sshHosts.length; i++) {
      const al = this.sshHosts[i].alias;
      if (al) words.push(al);
      if (this.sshHosts[i].username) words.push(this.sshHosts[i].username);
    }
    // 3. Recent transferred filenames (stem)
    for (let i = 0; i < Math.min(12, this.transferHistory.length); i++) {
      const name = this.transferHistory[i].name;
      const dot = name.lastIndexOf('.');
      const stem = dot > 1 ? name.substring(0, dot) : name;
      if (stem.length >= 2 && stem.length <= 20) words.push(stem);
    }
    return words;
  }

  private parseVoiceCorrectionDict(): Record<string, string> {
    const dict: Record<string, string> = {};
    const raw = this.voiceCorrectionDict.trim();
    if (!raw) return dict;
    const entries = raw.split(/[,，;\n]+/);
    for (let i = 0; i < entries.length; i++) {
      const seg = entries[i].trim();
      const sep = seg.indexOf('=') >= 0 ? '=' : (seg.indexOf('->') >= 0 ? '->' : '');
      if (!sep) continue;
      const idx = seg.indexOf(sep);
      const wrong = seg.substring(0, idx).trim();
      const right = seg.substring(idx + sep.length).trim();
      if (wrong.length > 0 && right.length > 0) {
        dict[wrong] = right;
      }
    }
    return dict;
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
    const voiceOpts: VoiceStartOptions = {
      sessionHotwords: this.buildSessionHotwords(),
      enablePostProcess: this.voicePostProcess,
      enableVoicePunct: this.voicePunctCmd,
      correctionDict: this.parseVoiceCorrectionDict()
    };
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
        if (txt.length > 0) {
          this.voiceHistory = [txt].concat(this.voiceHistory).slice(0, 10);
          this.savePreferences();
        }
        if (txt.length > 0 && this.connected && !this.readOnly) {
          if (this.voiceAutoSend) {
            macshare.sendText(txt);
            this.showToast(`语音已发送: ${txt}`);
          } else {
            this.textDraft = this.textDraft.length > 0 ? `${this.textDraft}${txt}` : txt;
            this.showVoiceBar = false;
            this.showQuickTypeBar = true;
            this.showToast('已填入输入框，核对后点「发送」');
          }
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
        }, 450);
      }
    }, voiceOpts);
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

  private async pushPhoneClipboardToMac(): Promise<void> {
    if (this.readOnly) {
      this.showToast('当前为只读模式，无法粘贴输入');
      return;
    }
    let txt = '';
    try {
      txt = await this.readPhoneClipboardText();
    } catch (_e) {
      this.showToast('读取手机剪贴板失败');
      return;
    }
    if (!txt || txt.length === 0) {
      this.showToast('手机剪贴板为空');
      return;
    }
    const normalized = txt.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    const hasNewline = normalized.indexOf('\n') >= 0;
    const isMultiOrLong = hasNewline || normalized.length > 80;

    if (!isMultiOrLong) {
      macshare.sendText(normalized);
      this.showToast(`已输入剪贴板 (${normalized.length}字)`);
      return;
    }

    // 多行（含回车）或长文本：走剪贴板写入 + ⌘V / Ctrl+V 整段粘贴，避免逐字模拟回车误提交/截断
    const h = this.getActiveFsHost();
    const tok = h ? (this.macFsToken.trim() || SecureVault.loadPassword(h, '__macfs_token__')) : '';
    let companionOk = false;
    if (h && tok && MacFileClient.hasPinnedCert(h)) {
      this.clipboardBusyCount++;
      try {
        companionOk = await MacFileClient.setClipboardText(h, tok, normalized);
      } finally {
        this.clipboardBusyCount = Math.max(0, this.clipboardBusyCount - 1);
      }
      if (companionOk) {
        this.lastSyncedRemoteClip = normalized;
      }
    }

    if (this.activeSessionKind === 'mac') {
      const clipOk = companionOk ? true : macshare.sendClipboard(normalized);
      if (!clipOk) {
        this.showToast('文本过大，请配对 Mac 安全文件服务后再粘贴', 3000);
        return;
      }
      setTimeout(() => {
        if (this.pageVisible && this.connected && !this.readOnly && this.activeSessionKind === 'mac') {
          macshare.sendKeyTap(0x0076, 1); // ⌘V
        }
      }, 120);
      this.showToast(`已整段粘贴 (${normalized.length}字)`);
    } else if (companionOk) {
      setTimeout(() => {
        if (this.pageVisible && this.connected && !this.readOnly && this.activeSessionKind === 'rdp') {
          macshare.sendKeyTap(0x0076, 4); // Ctrl+V
        }
      }, 120);
      this.showToast(`已通过剪贴板粘贴 (${normalized.length}字)`);
    } else {
      macshare.sendText(normalized);
      this.showToast(`已逐字输入 (${normalized.length}字，配对文件服务可整段粘贴)`);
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
      this.vMouseActive = true;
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
        this.followCursorWithPan();
        this.startEdgeAutoScroll();
        const now = Date.now();
        if ((now - this.lastMoveSendMs) >= MOVE_THROTTLE_MS) {
          this.lastMoveSendMs = now;
          macshare.sendPointer(this.cursorX, this.cursorY, this.vMouseDragLock ? 1 : 0);
        }
      }
    } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
      this.vMouseActive = false;
      this.stopEdgeAutoScroll();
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

  // 共用浅色分组设置卡片（已拆分至 SettingsView 独立组件）
  @Builder
  SettingsCards() {
    SettingsView({
      useVirtualDisplay: $useVirtualDisplay,
      autoRotateVirtualDisplay: $autoRotateVirtualDisplay,
      codec: $codec,
      renderScale: $renderScale,
      enableAudio: $enableAudio,
      defaultMuted: $defaultMuted,
      readOnly: $readOnly,
      enablePinchZoom: $enablePinchZoom,
      enableHaptics: $enableHaptics,
      reverseScroll: $reverseScroll,
      trackpadSpeedPct: $trackpadSpeedPct,
      scrollSpeedPct: $scrollSpeedPct,
      showStatsHud: $showStatsHud,
      enableUdpLog: $enableUdpLog,
      voiceAutoSend: $voiceAutoSend,
      voicePostProcess: $voicePostProcess,
      voicePunctCmd: $voicePunctCmd,
      voiceCustomHotwords: $voiceCustomHotwords,
      voiceCorrectionDict: $voiceCorrectionDict,
      voiceHistory: this.voiceHistory,
      voiceCorrectTarget: $voiceCorrectTarget,
      voiceCorrectRight: $voiceCorrectRight,
      gestureTwoFingerTap: $gestureTwoFingerTap,
      gestureThreeFinger: $gestureThreeFinger,
      autoQuality: $autoQuality,
      clipboardAutoPull: $clipboardAutoPull,
      quickSnippetsRaw: $quickSnippetsRaw,
      customShortcutsRaw: $customShortcutsRaw,
      connectionLog: $connectionLog,
      onSavePreferences: () => { this.savePreferences(); },
      onScheduleSavePreferences: () => { this.scheduleSavePreferences(); },
      onSelectVirtualDisplay: () => {
        if (!this.connected && this.screenW > 0 && this.screenH > 0) {
          this.videoAspect = this.screenW / this.screenH;
        }
      },
      onClipboardAutoPullChanged: (_isOn: boolean) => {
        this.lastSyncedRemoteClip = '';
        this.clipboardAutoSyncNotified = false;
        this.savePreferences();
        this.startClipboardSync();
      },
      onOpenGestureGuide: () => {
        this.showGestureGuide = true;
        this.showPanel = false;
      },
      onExportConfig: () => { this.exportConfig(); },
      onImportConfig: () => { this.importConfig(); },
      onResetDefaults: () => { this.resetDefaultSettings(); },
      onToast: (msg: string) => { this.showToast(msg); }
    })
  }

  private getHomeClipTargets(): HomeClipTarget[] {
    const pairedList: HomeClipTarget[] = [];
    const otherList: HomeClipTarget[] = [];
    const seen = new Set<string>();
    for (let i = 0; i < this.recentHosts.length; i++) {
      const h = this.recentHosts[i].host.trim();
      if (!h || seen.has(h)) continue;
      seen.add(h);
      const isPaired = !!SecureVault.loadPassword(h, '__macfs_token__') && MacFileClient.hasPinnedCert(h);
      const t: HomeClipTarget = { host: h, label: this.recentHosts[i].alias || h, paired: isPaired };
      if (isPaired) pairedList.push(t); else otherList.push(t);
    }
    for (let i = 0; i < this.rdpHosts.length; i++) {
      const h = this.rdpHosts[i].host.trim();
      if (!h || seen.has(h)) continue;
      seen.add(h);
      const isPaired = !!SecureVault.loadPassword(h, '__macfs_token__') && MacFileClient.hasPinnedCert(h);
      const t: HomeClipTarget = { host: h, label: this.rdpHosts[i].alias || h, paired: isPaired };
      if (isPaired) pairedList.push(t); else otherList.push(t);
    }
    return pairedList.concat(otherList);
  }

  private getSelectedHomeClipTarget(): HomeClipTarget | null {
    const list = this.getHomeClipTargets();
    if (list.length === 0) return null;
    if (this.homeClipTargetHost) {
      for (let i = 0; i < list.length; i++) {
        if (list[i].host === this.homeClipTargetHost) return list[i];
      }
    }
    return list[0];
  }

  private getSelectedHomeClipHost(): string {
    const t = this.getSelectedHomeClipTarget();
    return t ? t.host : '';
  }

  private getSelectedHomeClipLabel(): string {
    const t = this.getSelectedHomeClipTarget();
    return t ? t.label : '';
  }

  private cycleHomeClipTarget(): void {
    const list = this.getHomeClipTargets();
    if (list.length <= 1) return;
    const cur = this.getSelectedHomeClipTarget();
    let idx = 0;
    if (cur) {
      for (let i = 0; i < list.length; i++) {
        if (list[i].host === cur.host) {
          idx = (i + 1) % list.length;
          break;
        }
      }
    }
    this.homeClipTargetHost = list[idx].host;
  }

  private async pullClipboardFromHomeHost(target: HomeClipTarget): Promise<void> {
    const tok = SecureVault.loadPassword(target.host, '__macfs_token__');
    if (!tok || !MacFileClient.hasPinnedCert(target.host)) {
      this.showToast(`请先配对 ${target.label} 的安全文件服务`);
      this.openLanFileModal(target.host, target.label);
      return;
    }
    this.clipboardBusyCount++;
    let txt = '';
    try {
      txt = await MacFileClient.getClipboardText(target.host, tok);
    } finally {
      this.clipboardBusyCount = Math.max(0, this.clipboardBusyCount - 1);
    }
    if (!txt) {
      this.showToast(`${target.label} 剪贴板为空或服务未在线`);
      return;
    }
    this.lastSyncedRemoteClip = txt;
    try {
      const pb = pasteboard.getSystemPasteboard();
      const data = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, txt);
      await pb.setData(data);
      const preview = txt.replace(/\s+/g, ' ').slice(0, 24);
      this.showToast(`已读取 ${target.label} (${txt.length}字): ${preview}${txt.length > 24 ? '…' : ''}`, 2500);
    } catch (_e) {
      this.showToast('写入手机剪贴板失败');
    }
  }

  private async pushClipboardToHomeHost(target: HomeClipTarget): Promise<void> {
    const tok = SecureVault.loadPassword(target.host, '__macfs_token__');
    if (!tok || !MacFileClient.hasPinnedCert(target.host)) {
      this.showToast(`请先配对 ${target.label} 的安全文件服务`);
      this.openLanFileModal(target.host, target.label);
      return;
    }
    let txt = '';
    try {
      txt = await this.readPhoneClipboardText();
    } catch (_e) {
      this.showToast('读取手机剪贴板失败');
      return;
    }
    if (!txt) {
      this.showToast('手机剪贴板为空');
      return;
    }
    const normalized = txt.replace(/\r\n/g, '\n').replace(/\r/g, '\n');
    this.clipboardBusyCount++;
    let ok = false;
    try {
      ok = await MacFileClient.setClipboardText(target.host, tok, normalized);
    } finally {
      this.clipboardBusyCount = Math.max(0, this.clipboardBusyCount - 1);
    }
    if (ok) {
      this.lastSyncedRemoteClip = normalized;
      this.showToast(`已推送到 ${target.label} 剪贴板 (${normalized.length}字)`, 2500);
    } else {
      this.showToast(`推送失败，请确认 ${target.label} 文件服务在线`);
    }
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

      // 首页快捷剪贴板卡片（无需连接远程桌面，一键读取/推送剪贴板）
      if (this.getSelectedHomeClipTarget() !== null) {
        Column({ space: 10 }) {
          Row({ space: 8 }) {
            Text('📋 快捷剪贴板')
              .fontSize(14)
              .fontWeight(FontWeight.Bold)
              .fontColor('#111827')
              .layoutWeight(1)

            Row({ space: 5 }) {
              Column()
                .width(7)
                .height(7)
                .borderRadius(4)
                .backgroundColor(this.onlineHosts[this.getSelectedHomeClipHost()] ? '#10B981' : '#9CA3AF')
              Text(this.getSelectedHomeClipLabel())
                .fontSize(12)
                .fontWeight(FontWeight.Medium)
                .fontColor('#374151')
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
                .constraintSize({ maxWidth: 140 })
              if (this.getHomeClipTargets().length > 1) {
                Text('⇄')
                  .fontSize(12)
                  .fontColor('#0A59F7')
              }
            }
            .height(28)
            .padding({ left: 10, right: 10 })
            .borderRadius(14)
            .backgroundColor('#F3F4F6')
            .onClick(() => this.cycleHomeClipTarget())
          }
          .width('100%')

          Row({ space: 10 }) {
            Button('↓ 读取电脑剪贴板')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .height(38)
              .layoutWeight(1)
              .borderRadius(19)
              .fontColor('#FFFFFF')
              .backgroundColor('#059669')
              .onClick(() => {
                const t = this.getSelectedHomeClipTarget();
                if (t) this.pullClipboardFromHomeHost(t);
              })

            PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Capsule })
              .height(38)
              .fontSize(13)
              .padding({ left: 18, right: 18 })
              .backgroundColor('#0A59F7')
              .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                if (result === PasteButtonOnClickResult.SUCCESS) {
                  const t = this.getSelectedHomeClipTarget();
                  if (t) this.pushClipboardToHomeHost(t);
                } else {
                  this.showToast('未获剪贴板权限');
                }
              })
          }
          .width('100%')
        }
        .width('100%')
        .padding({ left: 14, right: 14, top: 12, bottom: 12 })
        .borderRadius(18)
        .backgroundColor('#FFFFFF')
        .shadow({ radius: 10, color: '#0A000000', offsetX: 0, offsetY: 2 })
      }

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
                  Row({ space: 6 }) {
                    Text(item.alias ? item.alias : item.username)
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#111827')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (this.onlineHosts[item.host.trim()]) {
                      Column()
                        .width(8)
                        .height(8)
                        .borderRadius(4)
                        .backgroundColor('#10B981')
                    }
                  }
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

                // 局域网安全文件 / 配对按钮（无需连接屏幕共享）
                Stack() {
                  SymbolGlyph($r('sys.symbol.folder_fill'))
                    .fontSize(19)
                    .fontColor(['#059669'])
                }
                .width(40)
                .height(40)
                .borderRadius(20)
                .backgroundColor('#ECFDF5')
                .onClick(() => this.openLanFileModal(item.host, item.alias || 'Mac'))

                // 快速连接闪电按钮
                Stack() {
                  SymbolGlyph($r('sys.symbol.bolt_fill'))
                    .fontSize(22)
                    .fontColor(['#0A59F7'])
                }
                .width(40)
                .height(40)
                .borderRadius(20)
                .backgroundColor('#EFF6FF')
                .onClick(() => this.quickConnectProfile(item))

                // 更多 / 编辑按钮
                Stack() {
                  SymbolGlyph($r('sys.symbol.dot_grid_2x2'))
                    .fontSize(19)
                    .fontColor(['#374151'])
                }
                .width(40)
                .height(40)
                .borderRadius(20)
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
                  Row({ space: 6 }) {
                    Text(item.alias ? item.alias : item.username)
                      .fontSize(16)
                      .fontWeight(FontWeight.Bold)
                      .fontColor('#111827')
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    if (this.onlineHosts[item.host.trim()]) {
                      Column()
                        .width(8)
                        .height(8)
                        .borderRadius(4)
                        .backgroundColor('#10B981')
                    }
                  }
                  Text(`RDP ${item.username}@${item.host}:${item.port}`)
                    .fontSize(12)
                    .fontColor('#6B7280')
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                .alignItems(HorizontalAlign.Start)
                .layoutWeight(1)

                Stack() {
                  SymbolGlyph($r('sys.symbol.folder_fill'))
                    .fontSize(19)
                    .fontColor(['#059669'])
                }
                .width(40)
                .height(40)
                .borderRadius(20)
                .backgroundColor('#ECFDF5')
                .onClick(() => this.openLanFileModal(item.host, item.alias || 'Windows'))

                Stack() {
                  SymbolGlyph($r('sys.symbol.bolt_fill'))
                    .fontSize(22)
                    .fontColor(['#0A59F7'])
                }
                .width(40)
                .height(40)
                .borderRadius(20)
                .backgroundColor('#EFF6FF')
                .onClick(() => this.quickConnectRdp(item))

                Stack() {
                  SymbolGlyph($r('sys.symbol.dot_grid_2x2'))
                    .fontSize(19)
                    .fontColor(['#374151'])
                }
                .width(40)
                .height(40)
                .borderRadius(20)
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
                ? 'Mac 局域网 IP（例如 192.168.1.100）'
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
          if (!this.pageVisible) {
            return;
          }
          const isLand = sw > sh;
          const orientChanged = this.lastOrientationLandscape !== null && this.lastOrientationLandscape !== isLand;
          this.lastOrientationLandscape = isLand;
          if (!this.connected && this.useVirtualDisplay) {
            this.videoAspect = sw / sh;
          } else if (orientChanged && this.connected && !this.sshActive &&
            this.activeSessionKind === 'mac' && this.useVirtualDisplay && this.autoRotateVirtualDisplay) {
            this.scheduleRotateRenegotiate();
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

      // 已连接：顶部状态与快捷控制栏（重连过渡期保持显示，避免控件瞬隐）
      if ((this.connected || this.isRefreshingReconnect) && this.showTopBar) {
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

              if (!this.readOnly) {
                PasteButton({ text: PasteDescription.PASTE })
                  .height(28)
                  .fontSize(11)
                  .backgroundColor('#2563EB')
                  .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                    if (result === PasteButtonOnClickResult.SUCCESS) {
                      this.hideResumePastePill();
                      this.pushPhoneClipboardToMac();
                    } else {
                      this.showToast('未获剪贴板权限');
                    }
                  })
              }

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

              Button('刷帧')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor('#374151')
                .onClick(() => this.triggerFrameRefresh())

              Button(this.autoHideTopBar ? '自动收✓' : '隐藏')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor(this.autoHideTopBar ? '#0284C7' : '#374151')
                .onClick(() => {
                  this.showTopBar = false;
                  this.showPanel = false;
                })
                .gesture(
                  LongPressGesture({ duration: 400 })
                    .onAction(() => {
                      this.autoHideTopBar = !this.autoHideTopBar;
                      this.savePreferences();
                      this.showToast(this.autoHideTopBar ? '已开启顶栏 5 秒自动折叠' : '已关闭顶栏自动折叠');
                      if (this.autoHideTopBar) this.scheduleTopBarAutoHide();
                    })
                )

              Button('手势')
                .fontSize(11)
                .height(28)
                .padding({ left: 6, right: 6 })
                .backgroundColor('#374151')
                .onClick(() => {
                  this.showGestureGuide = true;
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
      } else if (this.connected || this.isRefreshingReconnect) {
        Row({ space: 6 }) {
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
              this.scheduleTopBarAutoHide();
            })
        }
        .width('100%')
        .padding({ left: 8, right: 8, top: 6 })
        .hitTestBehavior(HitTestMode.Transparent)
      }

      // 切回前台自动浮出的 1 步「粘贴到电脑」安全胶囊（4.5 秒自动消失）
      if (this.showResumePastePill && this.connected && !this.sshActive && !this.readOnly) {
        Row({ space: 6 }) {
          Text('📋 粘到电脑')
            .fontSize(12)
            .fontWeight(FontWeight.Medium)
            .fontColor('#F8FAFC')
          PasteButton({ icon: PasteIconStyle.LINES, text: PasteDescription.PASTE, buttonType: ButtonType.Capsule })
            .height(30)
            .fontSize(12)
            .backgroundColor('#2563EB')
            .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
              this.hideResumePastePill();
              if (result === PasteButtonOnClickResult.SUCCESS) {
                this.pushPhoneClipboardToMac();
              } else {
                this.showToast('未获剪贴板权限');
              }
            })
          Text('✕')
            .fontSize(13)
            .fontColor('#94A3B8')
            .padding({ left: 4, right: 4, top: 4, bottom: 4 })
            .onClick(() => this.hideResumePastePill())
        }
        .padding({ left: 12, right: 8, top: 6, bottom: 6 })
        .borderRadius(22)
        .backgroundColor('#E60F172A')
        .border({ width: 1, color: '#603B82F6' })
        .shadow({ radius: 14, color: '#66000000', offsetX: 0, offsetY: 4 })
        .position({ x: Math.max(12, this.screenW - 224), y: this.showTopBar ? 54 : 16 })
      }

      // 未连接屏幕共享且未开启 SSH：浅色现代「远程主机 / 设置」首页（无缝重连过渡期不闪白首页）
      if (!this.connected && !this.sshActive && !this.isRefreshingReconnect) {
        this.HomeOverlay()
      }

      // 全屏交互式 SSH 终端
      if (this.sshActive) {
        SshTerminalView({
          sshTitle: this.sshTitle,
          sshConnected: this.sshConnected,
          sshStateText: this.sshStateText,
          sshOutput: this.sshOutput,
          sshFontSize: this.sshFontSize,
          sshInput: $sshInput,
          imeHeightVp: this.imeHeightVp,
          aliveCount: this.aliveSessionCount(),
          sshScroller: this.sshScroller,
          onFontSizeDelta: (delta: number) => {
            const next = this.sshFontSize + delta;
            if (next >= 10 && next <= 22) {
              this.sshFontSize = next;
              this.savePreferences();
              macshare.sshResize(this.calcSshCols(), this.calcSshRows());
            }
          },
          onClearOutput: () => { this.sshOutput = ''; },
          onCopyOutput: () => this.copySshOutput(),
          onOpenFiles: () => this.openFileModal(),
          onOpenSwitcher: () => this.openSwitcher(),
          onDisconnect: () => this.doSshDisconnect(),
          onSendSeq: (seq: string) => this.sendSshSeq(seq),
          onSendCommandLine: () => this.sendSshCommandLine(),
          onPaste: () => this.pasteToSsh(),
          onToast: (msg: string) => this.showToast(msg)
        })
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
      if ((this.connected || this.isRefreshingReconnect) && this.showVirtualMouse) {
        VirtualMouseOverlay({
          vMouseX: this.vMouseX,
          vMouseY: this.vMouseY,
          vMouseDragLock: this.vMouseDragLock,
          readOnly: this.readOnly,
          onToggleDragLock: () => this.setVMouseDragLock(!this.vMouseDragLock),
          onClose: () => {
            if (this.vMouseDragLock) this.setVMouseDragLock(false);
            this.showVirtualMouse = false;
          },
          onLeftTouch: (e: TouchEvent) => {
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
          },
          onBodyTouch: (e: TouchEvent) => this.handleVMouseBodyTouch(e),
          onRightTouch: (e: TouchEvent) => {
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
          },
          onWheelTouch: (e: TouchEvent) => this.handleVMouseWheelTouch(e)
        })
      }

      // 浮动悬浮虚拟键盘（3 态：0=右边缘小巧半透明把手 / 1=底部精简实用悬浮胶囊 / 2=完整3模式全键盘）
      if (this.connected || this.isRefreshingReconnect) {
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
                  Button(this.voiceAutoSend ? '说完发送' : '完成识别')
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
                this.triggerHaptic();
                this.cancelVoiceInput();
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
                  .fontSize(19)
                  .fontColor(['#FFFFFF'])
              }
              .width(40).height(40).borderRadius(20)
              .backgroundColor(this.voiceListening ? '#EF4444' : '#2563EB')
              .onClick(() => this.toggleDirectVoiceInput())

              // 向上滚动（支持长按高速连续滚轮）
              Stack() {
                SymbolGlyph($r('sys.symbol.chevron_up'))
                  .fontSize(19)
                  .fontColor(['#F8FAFC'])
              }
              .width(40).height(40).borderRadius(20)
              .backgroundColor('#263348')
              .onTouch((e: TouchEvent) => this.handleRepeatableScrollTouch(e, 1))

              // 向下滚动（支持长按高速连续滚轮）
              Stack() {
                SymbolGlyph($r('sys.symbol.chevron_down'))
                  .fontSize(19)
                  .fontColor(['#F8FAFC'])
              }
              .width(40).height(40).borderRadius(20)
              .backgroundColor('#263348')
              .onTouch((e: TouchEvent) => this.handleRepeatableScrollTouch(e, -1))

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
                this.handleRepeatableKeyTouch(e, 0xFF08);
              })

              // 回车键
              Stack() {
                SymbolGlyph($r('sys.symbol.arrow_down_left'))
                  .fontSize(19)
                  .fontColor(['#F8FAFC'])
              }
              .width(40).height(40).borderRadius(20)
              .backgroundColor('#263348')
              .onClick(() => this.tapQuickKey({ label: '↵', keysym: 0xFF0D, mod: 0 }))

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
                  this.triggerHaptic();
                  macshare.clickAtCursor(2);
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
                  this.triggerHaptic();
                  macshare.sendKeyTap(0x0076, this.activeSessionKind === 'rdp' ? 4 : 1);
                }
              })

              // 粘贴手机剪贴板
              PasteButton({ text: PasteDescription.PASTE })
                .height(38)
                .fontSize(12)
                .backgroundColor('#2563EB')
                .onClick((_event: ClickEvent, result: PasteButtonOnClickResult) => {
                  if (result === PasteButtonOnClickResult.SUCCESS) {
                    this.pushPhoneClipboardToMac();
                  } else {
                    this.showToast('未获剪贴板权限');
                  }
                })

              // 按会话平台自适应的常用快捷组合键（Mac: ⌘S/⌘Z/⌘W/⌘Tab/⌘C；Windows: Ctrl+S/Z/W/Alt+Tab/Ctrl+C）
              ForEach(this.activeCapsuleShortcuts(), (sc: QuickKey) => {
                Text(sc.label)
                  .fontSize(12)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#E2E8F0')
                  .height(38)
                  .padding({ left: 10, right: 10 })
                  .borderRadius(19)
                  .backgroundColor('#1E293B')
                  .border({ width: 0.8, color: '#475569' })
                  .onClick(() => this.tapQuickKey(sc))
              }, (sc: QuickKey) => `sc_${this.activeSessionKind}_${sc.label}`)

              // 自定义快捷片段（设置页每行 名称|内容）
              ForEach(this.parseSnippets(), (sn: QuickSnippet) => {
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
                    this.triggerHaptic();
                    macshare.sendText(sn.text);
                    this.showToast(`已发送片段: ${sn.label}`);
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
                this.triggerHaptic();
                this.cancelVoiceInput();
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
        SessionSwitcherSheet({
          connected: this.connected,
          sshActive: this.sshActive,
          activeSessionKind: this.activeSessionKind,
          bgMacAlive: this.bgMacAlive,
          bgRdpAlive: this.bgRdpAlive,
          bgSshAlive: this.bgSshAlive,
          activeMacHostKey: this.activeMacHostKey,
          activeRdpHostKey: this.activeRdpHostKey,
          activeSshHostKey: this.activeSshHostKey,
          recentHosts: this.recentHosts,
          rdpHosts: this.rdpHosts,
          sshHosts: this.sshHosts,
          onClose: () => { this.showSwitcher = false; },
          onDisconnectAll: () => {
            if (this.bgSshAlive) this.doSshDisconnect();
            this.doDisconnectAll();
          },
          onSelectMac: (item: HostProfile) => { this.switchFromSwitcherToMac(item); },
          onSelectRdp: (item: RdpHostProfile) => { this.switchFromSwitcherToRdp(item); },
          onSelectSsh: (item: SshHostProfile) => { this.switchFromSwitcherToSsh(item); },
          onDisconnectBg: (kind: 'mac' | 'rdp' | 'ssh') => { this.disconnectBgSession(kind); }
        })
      }

      if (this.showFileModal) {
        FileTransferSheet({
          rdpShareMode: this.rdpShareMode,
          macFsMode: this.macFsMode,
          connected: this.connected,
          sshActive: this.sshActive,
          activeSessionKind: this.activeSessionKind,
          sftpHostLabel: this.sftpHostLabel,
          rdpShareEntries: this.rdpShareEntries,
          macClipImgSize: this.macClipImgSize,
          macFsOnline: this.macFsOnline,
          macFsNeedToken: this.macFsNeedToken,
          macFsToken: $macFsToken,
          macFsPath: this.macFsPath,
          macFsEntries: this.macFsEntries,
          macFsBusy: this.macFsBusy,
          macFsError: this.macFsError,
          macFsCertFp: this.macFsCertFp,
          pendingRetrustFp: this.pendingRetrustFp,
          macFsProgressText: this.macFsProgressText,
          failedUploadCount: this.failedUploadCount,
          transferHistory: this.transferHistory,
          sftpConnected: this.sftpConnected,
          sftpBusy: this.sftpBusy,
          sftpStateText: this.sftpStateText,
          sftpErrorText: this.sftpErrorText,
          sftpPath: this.sftpPath,
          sftpHomePath: this.sftpHomePath,
          sftpEntries: this.sftpEntries,
          sftpTransferOp: this.sftpTransferOp,
          sftpTransferName: this.sftpTransferName,
          sftpTransferred: this.sftpTransferred,
          sftpTotal: this.sftpTotal,
          showNewFolderInput: $showNewFolderInput,
          newFolderName: $newFolderName,
          onClose: () => this.closeFileModal(),
          onToast: (msg: string) => this.showToast(msg),
          onRetryUploads: () => { this.retryFailedUploads(); },
          onPickAndAddToRdpShare: () => { this.pickAndAddToRdpShare(); },
          onRefreshRdpShareList: () => this.refreshRdpShareList(),
          onSaveFromRdpShare: (entry: SftpEntry) => { this.saveFromRdpShare(entry); },
          onDeleteFromRdpShare: (entry: SftpEntry) => this.deleteFromRdpShare(entry),
          onPickAndUploadMacFs: () => { this.pickAndUploadMacFs(); },
          onRefreshMacFs: () => {
            if (this.macFsToken) {
              this.loadMacFsDir(this.macFsPath);
            } else {
              MacFileClient.ping(this.getActiveFsHost()).then((ok: boolean) => { this.macFsOnline = ok; });
            }
          },
          onRedetectMacFs: () => {
            MacFileClient.pingInfo(this.getActiveFsHost()).then((info: MacCertPinResult) => {
              this.macFsOnline = info.ok;
              if (info.ok && info.error === 'CERT_MISMATCH') {
                this.macFsError = '服务器证书已变更，请点击下方「重新信任服务器证书」核对新指纹';
                this.logConnection(`证书变更 ${this.getActiveFsHost()}`);
                return;
              }
              if (info.fingerprint) this.macFsCertFp = info.fingerprint;
              if (info.ok && this.macFsToken) this.loadMacFsDir(this.macFsPath);
            });
          },
          onOpenMacSftpFallback: () => this.openMacSftpFallback(),
          onLoadMacFsDir: (relPath: string) => { this.loadMacFsDir(relPath); },
          onCreateMacFsFolder: () => { this.createMacFsFolder(); },
          onPickAndDownloadMacFs: (entry: SftpEntry) => { this.pickAndDownloadMacFs(entry); },
          onDeleteMacFsEntry: (entry: SftpEntry) => { this.deleteMacFsEntry(entry); },
          onPickAndSendMacClipImage: () => { this.pickAndSendMacClipImage(); },
          onSaveMacClipImage: () => { this.saveMacClipImage(); },
          onPickAndUploadSftp: () => { this.pickAndUploadFile(); },
          onSftpListDir: (path: string) => macshare.sftpListDir(path),
          onSftpGoParent: () => macshare.sftpListDir(this.parentRemotePath(this.sftpPath)),
          onSftpGoSubdir: (sub: string) => macshare.sftpListDir(this.joinRemotePath(this.sftpHomePath, sub)),
          onCreateSftpFolder: () => this.createRemoteFolder(),
          onSftpCancel: () => macshare.sftpCancel(),
          onPickAndDownloadSftp: (entry: SftpEntry) => { this.pickAndDownloadFile(entry); },
          onSftpRemove: (entry: SftpEntry) => {
            if (!this.sftpBusy) {
              const target = this.joinRemotePath(this.sftpPath || this.sftpHomePath || '.', entry.name);
              macshare.sftpRemove(target, entry.isDir);
            }
          },
          onSftpEnterDir: (entry: SftpEntry) => {
            if (entry.isDir && !this.sftpBusy) {
              const nextDir = this.joinRemotePath(this.sftpPath || this.sftpHomePath || '.', entry.name);
              macshare.sftpListDir(nextDir);
            }
          },
          onRetrustCert: () => { this.retrustActiveLanCert(); },
          onConfirmRetrustCert: () => { this.confirmRetrustLanCert(); },
          onCancelRetrustCert: () => { this.cancelRetrustLanCert(); },
          onScanPairQr: () => { this.scanPairQrCode(); },
          onPullLanClipboard: () => { this.pullLanClipboard(); },
          onPushLanClipboard: () => { this.pushLanClipboard(); },
          onClearHistory: () => {
            this.transferHistory = [];
            this.savePreferences();
          }
        })
      }

      // 局域网安全文件服务（Mac / Windows 离线待发队列）：首页与会话中均可实时浮窗接收
      if (!this.sshActive && this.pendingInboxItems.length > 0) {
        Column({ space: 6 }) {
          Row({ space: 6 }) {
            Column({ space: 2 }) {
              Text(this.inboxDownloadingId
                ? `正在下载${this.inboxBatchLabel ? ' ' + this.inboxBatchLabel : ''} (${this.inboxDlTotal > 0 ? Math.min(100, Math.round(this.inboxDlReceived * 100 / this.inboxDlTotal)) : 0}%)`
                : (this.pendingInboxItems.length > 1
                  ? `${this.inboxSourceLabel} 发来 ${this.pendingInboxItems.length} 个文件 · 共 ${this.formatBytes(this.totalInboxBytes())}`
                  : `${this.inboxSourceLabel} 发来文件`))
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

      // 左下角实时帧率波形 HUD 小胶囊（隐藏顶栏时显示）
      if (this.connected && !this.showTopBar && this.showStatsHud) {
        Row({ space: 6 }) {
          Column()
            .width(6)
            .height(6)
            .borderRadius(3)
            .backgroundColor(this.fps > 0 ? '#22C55E' : '#F59E0B')

          Text(`${this.fps} 帧/秒`)
            .fontSize(11)
            .fontColor('#F3F4F6')

          Polyline({ width: 44, height: 14 })
            .points(this.fpsWavePoints())
            .stroke('#22C55E')
            .strokeWidth(1.5)
            .fillOpacity(0)

          Column()
            .width(0.8)
            .height(10)
            .backgroundColor('#44FFFFFF')

          Text(this.activeSessionKind === 'rdp' ? 'RDP' : this.codec.toUpperCase())
            .fontSize(11)
            .fontColor('#9CA3AF')
        }
        .padding({ left: 10, right: 10, top: 5, bottom: 5 })
        .borderRadius(14)
        .backgroundColor('#B8111827')
        .border({ width: 0.6, color: '#26FFFFFF' })
        .position({ x: 12, y: '100%' })
        .translate({ y: -38 })
        .hitTestBehavior(HitTestMode.None)
      }

      // 手势说明弹窗
      if (this.showGestureGuide) {
        GestureGuideModal({
          currentTrackpadMode: this.trackpadMode,
          isMacSession: this.activeSessionKind !== 'rdp',
          onClose: () => { this.showGestureGuide = false; },
          onSwitchMode: (useTrackpad: boolean) => {
            this.trackpadMode = useTrackpad;
            this.savePreferences();
            this.showToast(useTrackpad ? '已切换为触控板模式' : '已切换为直接点按模式');
          }
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#000000')
  }
}
