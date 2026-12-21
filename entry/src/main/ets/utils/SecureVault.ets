import { asset } from '@kit.AssetStoreKit';
import { util } from '@kit.ArkTS';

function strToBytes(s: string): Uint8Array {
  const enc = new util.TextEncoder();
  return enc.encodeInto(s);
}

function bytesToStr(b: Uint8Array): string {
  const dec = util.TextDecoder.create('utf-8');
  return dec.decodeToString(b);
}

function makeAlias(host: string, username: string): Uint8Array {
  return strToBytes(`macshare_pw_${username.trim()}@${host.trim()}`);
}

export class SecureVault {
  static savePassword(host: string, username: string, password: string): boolean {
    const h = host.trim();
    const u = username.trim();
    if (!h || !u) return false;
    const alias = makeAlias(h, u);
    if (!password) {
      SecureVault.deletePassword(h, u);
      return true;
    }
    // Try persistent storage first (survives reinstalls when STORE_PERSISTENT_DATA is granted),
    // then gracefully fall back to standard AssetStore if unavailable.
    const tryAdd = (persistent: boolean): boolean => {
      try {
        const attr: asset.AssetMap = new Map();
        attr.set(asset.Tag.ALIAS, alias);
        attr.set(asset.Tag.SECRET, strToBytes(password));
        attr.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
        attr.set(asset.Tag.CONFLICT_RESOLUTION, asset.ConflictResolution.OVERWRITE);
        if (persistent) {
          attr.set(asset.Tag.IS_PERSISTENT, true);
        }
        asset.addSync(attr);
        return true;
      } catch (_e) {
        try {
          const rmQuery: asset.AssetMap = new Map();
          rmQuery.set(asset.Tag.ALIAS, alias);
          asset.removeSync(rmQuery);
        } catch (_e2) {
          // Ignore
        }
        try {
          const attr2: asset.AssetMap = new Map();
          attr2.set(asset.Tag.ALIAS, alias);
          attr2.set(asset.Tag.SECRET, strToBytes(password));
          attr2.set(asset.Tag.ACCESSIBILITY, asset.Accessibility.DEVICE_UNLOCKED);
          if (persistent) {
            attr2.set(asset.Tag.IS_PERSISTENT, true);
          }
          asset.addSync(attr2);
          return true;
        } catch (_e3) {
          return false;
        }
      }
    };
    if (tryAdd(true)) return true;
    return tryAdd(false);
  }

  static loadPassword(host: string, username: string): string {
    const h = host.trim();
    const u = username.trim();
    if (!h || !u) return '';
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, makeAlias(h, u));
      query.set(asset.Tag.RETURN_TYPE, asset.ReturnType.ALL);
      const res: Array<asset.AssetMap> = asset.querySync(query);
      if (res && res.length > 0) {
        const secret = res[0].get(asset.Tag.SECRET) as Uint8Array;
        if (secret) {
          return bytesToStr(secret);
        }
      }
    } catch (_e) {
      // Ignore if not found
    }
    return '';
  }

  static deletePassword(host: string, username: string): void {
    const h = host.trim();
    const u = username.trim();
    if (!h || !u) return;
    try {
      const query: asset.AssetMap = new Map();
      query.set(asset.Tag.ALIAS, makeAlias(h, u));
      asset.removeSync(query);
    } catch (_e) {
      // Ignore
    }
  }
}
