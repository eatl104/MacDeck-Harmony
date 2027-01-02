export interface QuickKey {
  label: string;
  keysym: number;
  mod: number; // bit0=Cmd, bit1=Opt, bit2=Ctrl, bit3=Shift
}

export interface QuickSnippet {
  label: string;
  text: string;
}

export interface HostProfile {
  alias?: string;
  host: string;
  username: string;
  useVirtualDisplay?: boolean;
  codec?: 'hevc' | 'avc';
  renderScale?: number;
  macAddress?: string;
}

export interface SshHostProfile {
  alias?: string;
  host: string;
  port: number;
  username: string;
  fingerprint?: string;
}

export interface RdpHostProfile {
  alias?: string;
  host: string;
  port: number;
  username: string;
  domain?: string;
  fingerprint?: string;
  macAddress?: string;
}

export interface SshQuickKey {
  label: string;
  seq: string;
}

export interface DiscoveredMac {
  name: string;
  ip: string;
}

export interface MacKeyDef {
  label: string;
  shiftLabel?: string;
  keysym: number;
  shiftKeysym?: number;
  weight?: number;
  repeatable?: boolean;
}

export const SSH_QUICK_KEYS: SshQuickKey[] = [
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

export const ROW_NUMS: MacKeyDef[] = [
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

export const ROW_QWERTY: MacKeyDef[] = [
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

export const ROW_ASDF: MacKeyDef[] = [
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

export const ROW_ZXCV: MacKeyDef[] = [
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

export const FN_KEYS_1: QuickKey[] = [
  { label: 'F1', keysym: 0xFFBE, mod: 0 },
  { label: 'F2', keysym: 0xFFBF, mod: 0 },
  { label: 'F3', keysym: 0xFFC0, mod: 0 },
  { label: 'F4', keysym: 0xFFC1, mod: 0 },
  { label: 'F5', keysym: 0xFFC2, mod: 0 },
  { label: 'F6', keysym: 0xFFC3, mod: 0 },
];

export const FN_KEYS_2: QuickKey[] = [
  { label: 'F7', keysym: 0xFFC4, mod: 0 },
  { label: 'F8', keysym: 0xFFC5, mod: 0 },
  { label: 'F9', keysym: 0xFFC6, mod: 0 },
  { label: 'F10', keysym: 0xFFC7, mod: 0 },
  { label: 'F11', keysym: 0xFFC8, mod: 0 },
  { label: 'F12', keysym: 0xFFC9, mod: 0 },
];

export const SYSTEM_COMBOS: QuickKey[] = [
  { label: '⌃C 中断', keysym: 0x0063, mod: 4 },
  { label: '⌘Space 聚焦', keysym: 0x0020, mod: 1 },
  { label: '⌃↑ 调度', keysym: 0xFF52, mod: 4 },
  { label: '⌘` 切窗', keysym: 0x0060, mod: 1 },
  { label: '⌘⇧4 截图', keysym: 0x0034, mod: 9 },
  { label: '⌃⌘F 全屏', keysym: 0x0066, mod: 5 },
  { label: '⌃⌘Q 锁屏', keysym: 0x0071, mod: 5 },
  { label: '⌥⌘Esc 强退', keysym: 0xFF1B, mod: 3 },
];

export const QUICK_KEYS: QuickKey[] = [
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

export function formatBytes(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}
