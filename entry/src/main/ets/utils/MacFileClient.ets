import { http } from '@kit.NetworkKit';
import { fileIo } from '@kit.CoreFileKit';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { SftpEntry } from 'libmacshare.so';

export interface MacInboxItem {
  id: string;
  name: string;
  relPath: string;
  size: number;
  ts: number;
}

export interface MacFileListResult {
  ok: boolean;
  statusCode: number;
  path: string;
  entries: SftpEntry[];
  error: string;
}

export interface MacFileOpResult {
  ok: boolean;
  statusCode: number;
  error: string;
  bytes?: number;
}

export interface MacCertPinResult {
  ok: boolean;
  fingerprint: string;
  error: string;
  pem?: string;
}

export interface MacPairInfo {
  host: string;
  port: number;
  token: string;
  os: string;
  fp: string;
}

export interface MacTransferRecord {
  id: string;
  direction: 'up' | 'down';
  name: string;
  size: number;
  host: string;
  ok: boolean;
  ts: number;
}

export interface MacStatResult {
  size: number;
  headHex: string;
}

interface StatResponse {
  exists?: boolean;
  size?: number;
  headHex?: string;
}

interface PingResponse {
  ok?: boolean;
  fingerprint?: string;
}

interface CertResponse {
  pem?: string;
  fingerprint?: string;
}

interface ListResponse {
  path?: string;
  entries?: SftpEntry[];
  error?: string;
}

interface ErrorResponse {
  error?: string;
}

interface InboxResponse {
  items?: MacInboxItem[];
}

interface ClipboardTextResponse {
  text?: string;
  changed?: boolean;
  rev?: string;
}

export interface ClipboardPollResult {
  changed: boolean;
  rev: string;
  text: string;
}

export const MAC_FILE_SERVER_PORT: number = 15910;
const UPLOAD_CHUNK_BYTES: number = 2 * 1024 * 1024; // 2 MB constant memory per chunk

export class MacFileClient {
  private static caBaseDir: string = '/data/storage/el2/base/haps/entry/files';
  private static hostPorts: Map<string, number> = new Map<string, number>();

  static setHostPort(host: string, port: number): void {
    const h = host.trim();
    if (h && port > 0 && port <= 65535) {
      MacFileClient.hostPorts.set(h, port);
    }
  }

  static getHostPort(host: string): number {
    const p = MacFileClient.hostPorts.get(host.trim());
    return (p && p > 0 && p <= 65535) ? p : MAC_FILE_SERVER_PORT;
  }

  static loadHostPorts(mapObj: Record<string, number>): void {
    const keys = Object.keys(mapObj);
    for (let i = 0; i < keys.length; i++) {
      const p = mapObj[keys[i]];
      if (typeof p === 'number' && p > 0 && p <= 65535) {
        MacFileClient.hostPorts.set(keys[i].trim(), p);
      }
    }
  }

  static exportHostPorts(): Record<string, number> {
    const out: Record<string, number> = {};
    MacFileClient.hostPorts.forEach((p: number, h: string) => {
      out[h] = p;
    });
    return out;
  }

  static setCaDir(dir: string): void {
    if (dir && dir.length > 0) {
      MacFileClient.caBaseDir = dir;
    }
  }

  private static sanitizeHost(host: string): string {
    return host.trim().replace(/[^a-zA-Z0-9._-]/g, '_');
  }

  static caPathFor(host: string): string {
    return `${MacFileClient.caBaseDir}/macfs_ca_${MacFileClient.sanitizeHost(host)}.pem`;
  }

  static hasPinnedCert(host: string): boolean {
    if (!host.trim()) return false;
    try {
      return fileIo.accessSync(MacFileClient.caPathFor(host));
    } catch (_e) {
      return false;
    }
  }

  static clearPinnedCert(host: string): void {
    if (!host.trim()) return;
    try {
      const p = MacFileClient.caPathFor(host);
      if (fileIo.accessSync(p)) {
        fileIo.unlinkSync(p);
      }
    } catch (_e) {}
  }

  private static baseUrl(host: string, port?: number): string {
    const p = (port && port > 0 && port <= 65535) ? port : MacFileClient.getHostPort(host);
    return `https://${host.trim()}:${p}`;
  }

  private static normalizeFp(fp: string): string {
    return fp.replace(/[^0-9a-fA-F]/g, '').toUpperCase();
  }

  private static bytesToHex(buf: ArrayBuffer, len: number): string {
    const view = new Uint8Array(buf, 0, len);
    let out = '';
    for (let i = 0; i < view.length; i++) {
      const hex = view[i].toString(16);
      out += hex.length === 1 ? '0' + hex : hex;
    }
    return out;
  }

  private static applyTlsOptions(host: string, opts: http.HttpRequestOptions, allowTofuBootstrap: boolean = false): void {
    const caPath = MacFileClient.caPathFor(host);
    if (MacFileClient.hasPinnedCert(host)) {
      opts.caPath = caPath;
      opts.remoteValidation = 'system';
    } else if (allowTofuBootstrap) {
      opts.remoteValidation = 'skip';
    }
  }

  private static parseErr(raw: Object | undefined, fallback: string): string {
    if (typeof raw === 'string' && raw.length > 0) {
      try {
        const parsed = JSON.parse(raw) as ErrorResponse;
        if (parsed && parsed.error) return parsed.error;
      } catch (_e) {}
    }
    return fallback;
  }

  private static async computePemSha256(pem: string): Promise<string> {
    try {
      const m = pem.match(/-----BEGIN CERTIFICATE-----([\s\S]*?)-----END CERTIFICATE-----/);
      if (!m || !m[1]) return '';
      const b64 = m[1].replace(/\s+/g, '');
      const helper = new util.Base64Helper();
      const der: Uint8Array = helper.decodeSync(b64);
      const md = cryptoFramework.createMd('SHA256');
      await md.update({ data: der });
      const digest = await md.digest();
      const bytes = digest.data;
      const parts: string[] = [];
      for (let i = 0; i < bytes.length; i++) {
        const h = bytes[i].toString(16).toUpperCase();
        parts.push(h.length === 1 ? '0' + h : h);
      }
      return parts.join(':');
    } catch (_e) {
      return '';
    }
  }

  static async peekServerCert(host: string, port?: number): Promise<MacCertPinResult> {
    const req = http.createHttp();
    try {
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/cert`, {
        method: http.RequestMethod.GET,
        connectTimeout: 2500,
        readTimeout: 3000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
      if (res.responseCode === 200 && typeof res.result === 'string') {
        const parsed = JSON.parse(res.result) as CertResponse;
        if (parsed.pem && parsed.pem.indexOf('BEGIN CERTIFICATE') >= 0) {
          // Always derive SHA-256 locally from the PEM DER bytes; never trust server-claimed fingerprint
          const localFp = await MacFileClient.computePemSha256(parsed.pem);
          if (!localFp) {
            return { ok: false, fingerprint: '', error: '证书格式无效，无法计算指纹' };
          }
          return {
            ok: true,
            fingerprint: localFp,
            pem: parsed.pem,
            error: ''
          };
        }
      }
      return { ok: false, fingerprint: '', error: '获取服务器证书失败' };
    } catch (_e) {
      return { ok: false, fingerprint: '', error: '无法连接局域网安全文件服务' };
    } finally {
      req.destroy();
    }
  }

  static commitPinnedCert(host: string, pem: string): boolean {
    if (!host.trim() || !pem || pem.indexOf('BEGIN CERTIFICATE') < 0) return false;
    try {
      const p = MacFileClient.caPathFor(host);
      const f = fileIo.openSync(p, fileIo.OpenMode.CREATE | fileIo.OpenMode.WRITE_ONLY | fileIo.OpenMode.TRUNC);
      fileIo.writeSync(f.fd, pem);
      fileIo.closeSync(f);
      return true;
    } catch (_e) {
      return false;
    }
  }

  static async fetchAndPinCert(host: string, port?: number, expectedFp?: string): Promise<MacCertPinResult> {
    const peek = await MacFileClient.peekServerCert(host, port);
    if (!peek.ok || !peek.pem) return peek;
    if (expectedFp && expectedFp.trim().length > 0) {
      const want = MacFileClient.normalizeFp(expectedFp);
      const got = MacFileClient.normalizeFp(peek.fingerprint);
      if (!got || want !== got) {
        return {
          ok: false,
          fingerprint: peek.fingerprint,
          error: '服务器证书指纹与配对码不匹配，已阻止连接'
        };
      }
    }
    if (!MacFileClient.commitPinnedCert(host, peek.pem)) {
      return { ok: false, fingerprint: peek.fingerprint, error: '保存证书失败' };
    }
    return { ok: true, fingerprint: peek.fingerprint, error: '' };
  }

  static parsePairUri(raw: string): MacPairInfo | null {
    const s = raw.trim();
    if (!s.startsWith('macdeck://pair?')) return null;
    const query = s.substring('macdeck://pair?'.length);
    let host = '';
    let port = MAC_FILE_SERVER_PORT;
    let token = '';
    let os = '';
    let fp = '';
    const parts = query.split('&');
    for (let i = 0; i < parts.length; i++) {
      const eq = parts[i].indexOf('=');
      if (eq <= 0) continue;
      let k = '';
      let v = '';
      try {
        k = decodeURIComponent(parts[i].substring(0, eq));
        v = decodeURIComponent(parts[i].substring(eq + 1));
      } catch (_e) {
        continue;
      }
      if (k === 'host') host = v.trim();
      else if (k === 'port') {
        const p = parseInt(v, 10);
        if (!isNaN(p) && p > 0 && p <= 65535) port = p;
      } else if (k === 'token') token = v.trim();
      else if (k === 'os') os = v.trim();
      else if (k === 'fp') fp = v.trim();
    }
    if (!host || !token) return null;
    return { host, port, token, os, fp };
  }

  static async pingInfo(host: string, port?: number): Promise<MacCertPinResult> {
    const tryPing = async (skipTls: boolean): Promise<MacCertPinResult> => {
      const req = http.createHttp();
      try {
        const opts: http.HttpRequestOptions = {
          method: http.RequestMethod.GET,
          connectTimeout: 1200,
          readTimeout: 1200,
          expectDataType: http.HttpDataType.STRING
        };
        if (skipTls) {
          opts.remoteValidation = 'skip';
        } else {
          MacFileClient.applyTlsOptions(host, opts, true);
        }
        const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/ping`, opts);
        if (res.responseCode === 200 && typeof res.result === 'string') {
          const parsed = JSON.parse(res.result) as PingResponse;
          if (parsed.ok === true) {
            let fp = parsed.fingerprint ? parsed.fingerprint : '';
            if (!skipTls && MacFileClient.hasPinnedCert(host)) {
              try {
                const pem = fileIo.readTextSync(MacFileClient.caPathFor(host));
                const localFp = await MacFileClient.computePemSha256(pem);
                if (localFp) fp = localFp;
              } catch (_e2) {}
            }
            return {
              ok: true,
              fingerprint: fp,
              error: skipTls ? 'CERT_MISMATCH' : ''
            };
          }
        }
        return { ok: false, fingerprint: '', error: '' };
      } catch (_e) {
        return { ok: false, fingerprint: '', error: '' };
      } finally {
        req.destroy();
      }
    };

    const strictRes = await tryPing(false);
    if (strictRes.ok) return strictRes;
    // If a pinned cert exists and strict ping failed, probe unauthenticated /api/ping to distinguish
    // "server offline" from "server online with rotated certificate" so the UI can offer two-step re-trust.
    if (MacFileClient.hasPinnedCert(host)) {
      return await tryPing(true);
    }
    return strictRes;
  }

  static async ping(host: string, port?: number): Promise<boolean> {
    const info = await MacFileClient.pingInfo(host, port);
    return info.ok;
  }

  static async statFile(host: string, token: string, relPath: string,
                        port?: number): Promise<MacStatResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/stat?path=${encodeURIComponent(relPath)}`;
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 3000,
        readTimeout: 4000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(url, opts);
      if (res.responseCode === 200 && typeof res.result === 'string') {
        const parsed = JSON.parse(res.result) as StatResponse;
        if (parsed.exists && typeof parsed.size === 'number' && parsed.size > 0) {
          return { size: parsed.size, headHex: parsed.headHex ? parsed.headHex : '' };
        }
      }
      return { size: 0, headHex: '' };
    } catch (_e) {
      return { size: 0, headHex: '' };
    } finally {
      req.destroy();
    }
  }

  static async listDir(host: string, token: string, relPath: string,
                       port?: number): Promise<MacFileListResult> {
    if (!MacFileClient.hasPinnedCert(host)) {
      await MacFileClient.fetchAndPinCert(host, port);
    }
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/list?path=${encodeURIComponent(relPath)}`;
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 5000,
        readTimeout: 10000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(url, opts);
      if (res.responseCode === 200 && typeof res.result === 'string') {
        const parsed = JSON.parse(res.result) as ListResponse;
        return {
          ok: true,
          statusCode: 200,
          path: parsed.path ? parsed.path : '',
          entries: Array.isArray(parsed.entries) ? parsed.entries : [],
          error: ''
        };
      }
      return {
        ok: false,
        statusCode: res.responseCode,
        path: relPath,
        entries: [],
        error: MacFileClient.parseErr(res.result, `请求失败 (${res.responseCode})`)
      };
    } catch (_e) {
      return {
        ok: false,
        statusCode: 0,
        path: relPath,
        entries: [],
        error: 'TLS 证书校验未通过或无法连接 Mac 安全文件服务 (HTTPS:15910)'
      };
    } finally {
      req.destroy();
    }
  }

  static async uploadFromUri(
    host: string,
    token: string,
    relPath: string,
    localUri: string,
    onProgress?: (sent: number, total: number) => void,
    port?: number
  ): Promise<MacFileOpResult> {
    if (!MacFileClient.hasPinnedCert(host)) {
      await MacFileClient.fetchAndPinCert(host, port);
    }
    let src: fileIo.File | null = null;
    try {
      src = fileIo.openSync(localUri, fileIo.OpenMode.READ_ONLY);
      const totalSize = fileIo.statSync(src.fd).size;
      if (totalSize === 0) {
        const emptyRes = await MacFileClient.putChunk(host, token, relPath, new ArrayBuffer(0), 0, false, port);
        if (onProgress && emptyRes.ok) onProgress(0, 0);
        return { ok: emptyRes.ok, statusCode: emptyRes.statusCode, error: emptyRes.error, bytes: 0 };
      }

      let offset = 0;
      if (totalSize > UPLOAD_CHUNK_BYTES) {
        const existing = await MacFileClient.statFile(host, token, relPath, port);
        if (existing.size > 0 && existing.size < totalSize && existing.headHex.length > 0) {
          const headBuf = new ArrayBuffer(Math.min(64, totalSize));
          const hn = fileIo.readSync(src.fd, headBuf, { offset: 0, length: headBuf.byteLength });
          if (hn > 0 && MacFileClient.bytesToHex(headBuf, hn) === existing.headHex.toLowerCase()) {
            offset = existing.size;
            if (onProgress) onProgress(offset, totalSize);
          }
        }
      }
      const chunkBuf = new ArrayBuffer(Math.min(UPLOAD_CHUNK_BYTES, totalSize));
      while (offset < totalSize) {
        const toRead = Math.min(chunkBuf.byteLength, totalSize - offset);
        const n = fileIo.readSync(src.fd, chunkBuf, { offset: offset, length: toRead });
        if (n <= 0) break;
        const payload = (n === chunkBuf.byteLength) ? chunkBuf : chunkBuf.slice(0, n);
        const res = await MacFileClient.putChunk(host, token, relPath, payload, offset, offset > 0, port);
        if (!res.ok) {
          return { ok: false, statusCode: res.statusCode, error: res.error, bytes: offset };
        }
        offset += n;
        if (onProgress) onProgress(offset, totalSize);
      }
      return { ok: true, statusCode: 200, error: '', bytes: totalSize };
    } catch (_e) {
      return { ok: false, statusCode: 0, error: '读取本地文件或流式上传失败' };
    } finally {
      if (src) {
        try { fileIo.closeSync(src); } catch (_e2) {}
      }
    }
  }

  private static async putChunk(
    host: string,
    token: string,
    relPath: string,
    data: ArrayBuffer,
    offset: number,
    append: boolean,
    port?: number
  ): Promise<MacFileOpResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/file?path=${encodeURIComponent(relPath)}&offset=${offset}&append=${append ? 1 : 0}`;
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.PUT,
        header: {
          'X-MacDeck-Token': token,
          'Content-Type': 'application/octet-stream'
        },
        extraData: data,
        connectTimeout: 10000,
        readTimeout: 120000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(url, opts);
      if (res.responseCode === 200) {
        return { ok: true, statusCode: 200, error: '' };
      }
      return {
        ok: false,
        statusCode: res.responseCode,
        error: MacFileClient.parseErr(res.result, `上传失败 (${res.responseCode})`)
      };
    } catch (_e) {
      return { ok: false, statusCode: 0, error: '上传连接中断' };
    } finally {
      req.destroy();
    }
  }

  static async downloadToFd(
    host: string,
    token: string,
    relPath: string,
    dstFd: number,
    onProgress?: (received: number, total: number) => void,
    port?: number
  ): Promise<MacFileOpResult> {
    if (!MacFileClient.hasPinnedCert(host)) {
      await MacFileClient.fetchAndPinCert(host, port);
    }
    const req = http.createHttp();
    let writeErr = '';
    let receivedBytes = 0;
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/file?path=${encodeURIComponent(relPath)}`;
      req.on('dataReceive', (chunk: ArrayBuffer) => {
        if (writeErr || !chunk || chunk.byteLength === 0) return;
        try {
          fileIo.writeSync(dstFd, chunk);
          receivedBytes += chunk.byteLength;
        } catch (_e) {
          writeErr = '写入手机存储失败';
        }
      });
      if (onProgress) {
        req.on('dataReceiveProgress', (info: http.DataReceiveProgressInfo) => {
          onProgress(info.receiveSize, info.totalSize);
        });
      }
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 10000,
        readTimeout: 600000
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const code = await req.requestInStream(url, opts);
      if (writeErr) {
        return { ok: false, statusCode: code, error: writeErr };
      }
      if (code === 200) {
        if (onProgress && receivedBytes > 0) onProgress(receivedBytes, receivedBytes);
        return { ok: true, statusCode: 200, error: '' };
      }
      return { ok: false, statusCode: code, error: `下载失败 (${code})` };
    } catch (_e) {
      return { ok: false, statusCode: 0, error: '下载连接中断或证书校验失败' };
    } finally {
      req.off('dataReceive');
      req.off('dataReceiveProgress');
      req.destroy();
    }
  }

  static async mkdir(host: string, token: string, relPath: string,
                     port?: number): Promise<MacFileOpResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/mkdir?path=${encodeURIComponent(relPath)}`;
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 5000,
        readTimeout: 10000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(url, opts);
      if (res.responseCode === 200) return { ok: true, statusCode: 200, error: '' };
      return { ok: false, statusCode: res.responseCode, error: MacFileClient.parseErr(res.result, '创建失败') };
    } catch (_e) {
      return { ok: false, statusCode: 0, error: '连接失败' };
    } finally {
      req.destroy();
    }
  }

  static async remove(host: string, token: string, relPath: string,
                      port?: number): Promise<MacFileOpResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/file?path=${encodeURIComponent(relPath)}`;
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.DELETE,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 5000,
        readTimeout: 10000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(url, opts);
      if (res.responseCode === 200) return { ok: true, statusCode: 200, error: '' };
      return { ok: false, statusCode: res.responseCode, error: MacFileClient.parseErr(res.result, '删除失败') };
    } catch (_e) {
      return { ok: false, statusCode: 0, error: '连接失败' };
    } finally {
      req.destroy();
    }
  }

  static async pollInbox(host: string, token: string,
                         port?: number): Promise<MacInboxItem[]> {
    if (!host.trim() || !token.trim() || !MacFileClient.hasPinnedCert(host)) return [];
    const req = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 2000,
        readTimeout: 3000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/inbox`, opts);
      if (res.responseCode === 200 && typeof res.result === 'string') {
        const parsed = JSON.parse(res.result) as InboxResponse;
        return Array.isArray(parsed.items) ? parsed.items : [];
      }
      return [];
    } catch (_e) {
      return [];
    } finally {
      req.destroy();
    }
  }

  static async ackInbox(host: string, token: string, id: string,
                        port?: number): Promise<boolean> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/inbox/ack?id=${encodeURIComponent(id)}`;
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 3000,
        readTimeout: 5000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(url, opts);
      return res.responseCode === 200;
    } catch (_e) {
      return false;
    } finally {
      req.destroy();
    }
  }

  static async getClipboardText(host: string, token: string,
                                port?: number): Promise<string> {
    if (!host.trim() || !token.trim()) return '';
    if (!MacFileClient.hasPinnedCert(host)) {
      await MacFileClient.fetchAndPinCert(host, port);
    }
    const req = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 2500,
        readTimeout: 4000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/clipboard?type=text`, opts);
      if (res.responseCode === 200 && typeof res.result === 'string') {
        const parsed = JSON.parse(res.result) as ClipboardTextResponse;
        return parsed.text ? parsed.text : '';
      }
      return '';
    } catch (_e) {
      return '';
    } finally {
      req.destroy();
    }
  }

  static async getClipboardTextIfChanged(host: string, token: string, sinceRev: string,
                                         port?: number): Promise<ClipboardPollResult> {
    if (!host.trim() || !token.trim()) return { changed: false, rev: sinceRev, text: '' };
    if (!MacFileClient.hasPinnedCert(host)) return { changed: false, rev: sinceRev, text: '' };
    const req = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 2000,
        readTimeout: 3000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const q = sinceRev ? `&since=${encodeURIComponent(sinceRev)}` : '';
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/clipboard?type=text${q}`, opts);
      if (res.responseCode === 200 && typeof res.result === 'string') {
        const parsed = JSON.parse(res.result) as ClipboardTextResponse;
        if (parsed.changed === false) {
          return { changed: false, rev: parsed.rev ? parsed.rev : sinceRev, text: '' };
        }
        return {
          changed: true,
          rev: parsed.rev ? parsed.rev : '',
          text: parsed.text ? parsed.text : ''
        };
      }
      return { changed: false, rev: sinceRev, text: '' };
    } catch (_e) {
      return { changed: false, rev: sinceRev, text: '' };
    } finally {
      req.destroy();
    }
  }

  static async setClipboardText(host: string, token: string, text: string,
                                port?: number): Promise<boolean> {
    if (!host.trim() || !token.trim() || !text) return false;
    if (!MacFileClient.hasPinnedCert(host)) {
      await MacFileClient.fetchAndPinCert(host, port);
    }
    const req = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.POST,
        header: {
          'X-MacDeck-Token': token,
          'Content-Type': 'application/json; charset=utf-8'
        },
        extraData: JSON.stringify({ text: text }),
        connectTimeout: 2500,
        readTimeout: 4000,
        expectDataType: http.HttpDataType.STRING
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/clipboard`, opts);
      return res.responseCode === 200;
    } catch (_e) {
      return false;
    } finally {
      req.destroy();
    }
  }

  static async getClipboardImage(host: string, token: string,
                                 port?: number): Promise<ArrayBuffer | null> {
    if (!host.trim() || !token.trim()) return null;
    if (!MacFileClient.hasPinnedCert(host)) {
      await MacFileClient.fetchAndPinCert(host, port);
    }
    const req = http.createHttp();
    try {
      const opts: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 3000,
        readTimeout: 10000,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      };
      MacFileClient.applyTlsOptions(host, opts, false);
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/clipboard?type=image`, opts);
      if (res.responseCode === 200 && res.result instanceof ArrayBuffer && res.result.byteLength > 0) {
        return res.result;
      }
      return null;
    } catch (_e) {
      return null;
    } finally {
      req.destroy();
    }
  }
}
