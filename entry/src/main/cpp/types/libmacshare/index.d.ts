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
  expectedFingerprint?: string
) => boolean;

export const disconnect: () => void;

export const sendPointer: (nx: number, ny: number, buttons: number) => void;

export const sendScroll: (nx: number, ny: number, dx: number, dy: number) => void;

export const clickAtCursor: (button: number) => void;

export const sendKey: (keysym: number, down: boolean) => void;

export const sendKeyTap: (keysym: number, modMask?: number) => void;

export const sendText: (text: string) => void;

export const sendClipboard: (text: string) => void;

export const getServerClipboard: () => string;

export const getLogs: () => string;

export const requestKeyframe: () => void;

export const setAudioMuted: (muted: boolean) => void;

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
