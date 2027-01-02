export interface SessionStats {
  state: string;
  lastError: string;
  running: boolean;
  canvasW: number;
  canvasH: number;
  payloadType: number;
  udpPackets: number;
  srtpOk: number;
  srtpBad: number;
  videoFrames: number;
  keyframes: number;
  decodedFrames: number;
  packetGaps: number;
  audioPackets: number;
  certFingerprint: string;
}

export const connect: (
  host: string,
  username: string,
  password: string,
  codec: 'hevc' | 'avc',
  scale: number,
  useVirtualDisplay?: boolean,
  enableAudio?: boolean,
  enableUdpLog?: boolean
) => boolean;

export const connectRdp: (
  host: string,
  port: number,
  username: string,
  password: string,
  domain?: string,
  width?: number,
  height?: number,
  expectedFingerprint?: string,
  shareDir?: string
) => boolean;

export interface AliveSessions {
  mac: boolean;
  rdp: boolean;
  ssh: boolean;
  active: string;
}

export const switchSession: (mode: 'mac' | 'rdp') => boolean;

export const disconnect: () => void;

export const disconnectMode: (mode: 'mac' | 'rdp' | 'all') => void;

export const getAliveSessions: () => AliveSessions;

export const sendPointer: (nx: number, ny: number, buttons: number) => void;

export const sendScroll: (nx: number, ny: number, dx: number, dy: number) => void;

export const clickAtCursor: (button: number) => void;

export const sendKey: (keysym: number, down: boolean) => void;

export const sendKeyTap: (keysym: number, modMask?: number) => void;

export const sendText: (text: string) => void;

export const sendClipboard: (text: string) => boolean;

export const sendClipboardImageFd: (localFd: number) => boolean;

export const getServerClipboard: () => string;

export interface ClipboardImageInfo {
  size: number;
  ext: string;
  rev: number;
}

export const getServerClipboardImageInfo: () => ClipboardImageInfo;

export const saveServerClipboardImageFd: (localFd: number) => boolean;

export const getLogs: () => string;

export const requestKeyframe: () => void;

export const setAudioMuted: (muted: boolean) => void;

export const setBackgroundPaused: (paused: boolean) => void;

export const getStats: () => SessionStats;

export interface SshStatus {
  running: boolean;
  connected: boolean;
  state: string;
  lastError: string;
  hostFingerprint: string;
}

export const sshConnect: (
  host: string,
  port: number,
  username: string,
  password: string,
  cols?: number,
  rows?: number,
  expectedFingerprint?: string
) => boolean;

export const sshDisconnect: () => void;

export const sshSend: (data: string) => boolean;

export const sshResize: (cols: number, rows: number) => boolean;

export const sshPollOutput: () => string;

export const sshGetStatus: () => SshStatus;

export interface SftpEntry {
  name: string;
  isDir: boolean;
  size: number;
  mtime: number;
}

export interface SftpStatus {
  running: boolean;
  connected: boolean;
  busy: boolean;
  state: string;
  lastError: string;
  currentPath: string;
  homePath: string;
  transferOp: string;
  transferName: string;
  transferredBytes: number;
  totalBytes: number;
  revision: number;
  entries: SftpEntry[];
}

export const sftpConnect: (host: string, port: number, username: string, password: string) => boolean;

export const sftpDisconnect: () => void;

export const sftpListDir: (path: string) => boolean;

export const sftpUploadFd: (localFd: number, remotePath: string, displayName: string, totalSize: number) => boolean;

export const sftpDownloadFd: (remotePath: string, localFd: number, displayName: string) => boolean;

export const sftpMkdir: (remotePath: string) => boolean;

export const sftpRemove: (remotePath: string, isDir: boolean) => boolean;

export const sftpCancel: () => void;

export const sftpGetStatus: () => SftpStatus;

export const sendWolPacket: (macAddress: string, hostIp?: string) => boolean;
