import { http } from '@kit.NetworkKit';
import { fileIo } from '@kit.CoreFileKit';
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
}

export interface MacFileDownloadResult {
  ok: boolean;
  statusCode: number;
  data: ArrayBuffer | null;
  error: string;
}

interface PingResponse {
  ok?: boolean;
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
}

export const MAC_FILE_SERVER_PORT: number = 15910;

export class MacFileClient {
  private static baseUrl(host: string, port: number = MAC_FILE_SERVER_PORT): string {
    return `https://${host.trim()}:${port}`;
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

  static async ping(host: string, port: number = MAC_FILE_SERVER_PORT): Promise<boolean> {
    const req = http.createHttp();
    try {
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/ping`, {
        method: http.RequestMethod.GET,
        connectTimeout: 1500,
        readTimeout: 1500,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
      if (res.responseCode === 200 && typeof res.result === 'string') {
        const parsed = JSON.parse(res.result) as PingResponse;
        return parsed.ok === true;
      }
      return false;
    } catch (_e) {
      return false;
    } finally {
      req.destroy();
    }
  }

  static async listDir(host: string, token: string, relPath: string,
                       port: number = MAC_FILE_SERVER_PORT): Promise<MacFileListResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/list?path=${encodeURIComponent(relPath)}`;
      const res = await req.request(url, {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 5000,
        readTimeout: 10000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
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
        error: '无法连接 Mac 安全文件服务 (HTTPS:15910)'
      };
    } finally {
      req.destroy();
    }
  }

  static async uploadBytes(host: string, token: string, relPath: string, data: ArrayBuffer,
                           port: number = MAC_FILE_SERVER_PORT): Promise<MacFileOpResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/file?path=${encodeURIComponent(relPath)}`;
      const res = await req.request(url, {
        method: http.RequestMethod.PUT,
        header: {
          'X-MacDeck-Token': token,
          'Content-Type': 'application/octet-stream'
        },
        extraData: data,
        connectTimeout: 10000,
        readTimeout: 120000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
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
    port: number = MAC_FILE_SERVER_PORT
  ): Promise<MacFileOpResult> {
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
      const code = await req.requestInStream(url, {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 10000,
        readTimeout: 600000,
        remoteValidation: 'skip'
      });
      if (writeErr) {
        return { ok: false, statusCode: code, error: writeErr };
      }
      if (code === 200) {
        if (onProgress && receivedBytes > 0) onProgress(receivedBytes, receivedBytes);
        return { ok: true, statusCode: 200, error: '' };
      }
      return { ok: false, statusCode: code, error: `下载失败 (${code})` };
    } catch (_e) {
      return { ok: false, statusCode: 0, error: '下载连接中断' };
    } finally {
      req.off('dataReceive');
      req.off('dataReceiveProgress');
      req.destroy();
    }
  }

  static async downloadBytes(host: string, token: string, relPath: string,
                             port: number = MAC_FILE_SERVER_PORT): Promise<MacFileDownloadResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/file?path=${encodeURIComponent(relPath)}`;
      const res = await req.request(url, {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 10000,
        readTimeout: 120000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
      if (res.responseCode === 200 && res.result instanceof ArrayBuffer) {
        return { ok: true, statusCode: 200, data: res.result, error: '' };
      }
      return {
        ok: false,
        statusCode: res.responseCode,
        data: null,
        error: `下载失败 (${res.responseCode})`
      };
    } catch (_e) {
      return { ok: false, statusCode: 0, data: null, error: '下载连接中断' };
    } finally {
      req.destroy();
    }
  }

  static async mkdir(host: string, token: string, relPath: string,
                     port: number = MAC_FILE_SERVER_PORT): Promise<MacFileOpResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/mkdir?path=${encodeURIComponent(relPath)}`;
      const res = await req.request(url, {
        method: http.RequestMethod.POST,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 5000,
        readTimeout: 10000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
      if (res.responseCode === 200) return { ok: true, statusCode: 200, error: '' };
      return { ok: false, statusCode: res.responseCode, error: MacFileClient.parseErr(res.result, '创建失败') };
    } catch (_e) {
      return { ok: false, statusCode: 0, error: '连接失败' };
    } finally {
      req.destroy();
    }
  }

  static async remove(host: string, token: string, relPath: string,
                      port: number = MAC_FILE_SERVER_PORT): Promise<MacFileOpResult> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/file?path=${encodeURIComponent(relPath)}`;
      const res = await req.request(url, {
        method: http.RequestMethod.DELETE,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 5000,
        readTimeout: 10000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
      if (res.responseCode === 200) return { ok: true, statusCode: 200, error: '' };
      return { ok: false, statusCode: res.responseCode, error: MacFileClient.parseErr(res.result, '删除失败') };
    } catch (_e) {
      return { ok: false, statusCode: 0, error: '连接失败' };
    } finally {
      req.destroy();
    }
  }

  static async pollInbox(host: string, token: string,
                         port: number = MAC_FILE_SERVER_PORT): Promise<MacInboxItem[]> {
    if (!host.trim() || !token.trim()) return [];
    const req = http.createHttp();
    try {
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/inbox`, {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 2000,
        readTimeout: 3000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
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
                        port: number = MAC_FILE_SERVER_PORT): Promise<boolean> {
    const req = http.createHttp();
    try {
      const url = `${MacFileClient.baseUrl(host, port)}/api/inbox/ack?id=${encodeURIComponent(id)}`;
      const res = await req.request(url, {
        method: http.RequestMethod.POST,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 3000,
        readTimeout: 5000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
      return res.responseCode === 200;
    } catch (_e) {
      return false;
    } finally {
      req.destroy();
    }
  }

  static async getClipboardText(host: string, token: string,
                                port: number = MAC_FILE_SERVER_PORT): Promise<string> {
    if (!host.trim() || !token.trim()) return '';
    const req = http.createHttp();
    try {
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/clipboard?type=text`, {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 2500,
        readTimeout: 4000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.STRING
      });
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

  static async getClipboardImage(host: string, token: string,
                                 port: number = MAC_FILE_SERVER_PORT): Promise<ArrayBuffer | null> {
    if (!host.trim() || !token.trim()) return null;
    const req = http.createHttp();
    try {
      const res = await req.request(`${MacFileClient.baseUrl(host, port)}/api/clipboard?type=image`, {
        method: http.RequestMethod.GET,
        header: { 'X-MacDeck-Token': token },
        connectTimeout: 3000,
        readTimeout: 10000,
        remoteValidation: 'skip',
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      });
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
