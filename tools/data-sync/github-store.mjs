const API = 'https://api.github.com';
const LIMIT = 8_000_000;
export class GitHubSyncError extends Error {}
export class RevisionConflict extends GitHubSyncError {}

export function fromBase64(text) {
  return Uint8Array.from(atob(text), c => c.charCodeAt(0));
}

export function toBase64(bytes) {
  let binary = '';
  for (let i = 0; i < bytes.length; i += 8192) binary += String.fromCharCode(...bytes.subarray(i, i + 8192));
  return btoa(binary);
}

export async function importKey(text) {
  try {
    const bytes = fromBase64(text);
    if (bytes.length !== 32) throw new Error();
    return await crypto.subtle.importKey('raw', bytes, 'AES-GCM', false, ['encrypt', 'decrypt']);
  } catch { throw new GitHubSyncError('请输入手机上生成的完整同步密钥'); }
}

const encoder = new TextEncoder();
export async function seal(data, key, domain = '') {
  const iv = crypto.getRandomValues(new Uint8Array(12));
  const encrypted = await crypto.subtle.encrypt({ name: 'AES-GCM', iv, additionalData: encoder.encode(domain) },
    key, encoder.encode(JSON.stringify(data)));
  const combined = new Uint8Array(iv.length + encrypted.byteLength);
  combined.set(iv);
  combined.set(new Uint8Array(encrypted), iv.length);
  return combined;
}

export async function open(bytes, key, domain = '') {
  try {
    const data = await crypto.subtle.decrypt({ name: 'AES-GCM', iv: bytes.slice(0, 12), additionalData: encoder.encode(domain) },
      key, bytes.subarray(12));
    return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(data));
  } catch { throw new GitHubSyncError('密钥不匹配或文件已损坏，未覆盖数据'); }
}

export function validateRecords(records) {
  const invalid = () => { throw new GitHubSyncError('记录格式不兼容，已停止同步'); };
  if (!records || Array.isArray(records) || typeof records !== 'object') invalid();
  for (const [key, row] of Object.entries(records)) {
    const food = key.startsWith('food:');
    if (!food && !key.startsWith('habit:')) continue;
    if (!/^(food|habit):[a-f0-9]{8}(-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(key) ||
        key.split(':')[1] !== row?.id || !Number.isFinite(row.createdAt) ||
        !Number.isFinite(new Date(row.createdAt * 1000).getTime())) invalid();
    const name = food ? row.foodName : row.keyword;
    if (typeof name !== 'string' || !name.trim() || typeof (food ? row.rawInput : row.defaultDescription) !== 'string') invalid();
    for (const field of ['brand', 'categoryRawValue', 'energyUnitRawValue', 'mealTypeRawValue']) {
      if (row[field] != null && typeof row[field] !== 'string') invalid();
    }
    if (food && row.nutritionEstimatedByAI != null && typeof row.nutritionEstimatedByAI !== 'boolean') invalid();
    if (!food && (!Number.isSafeInteger(row.usageCount) || row.usageCount < 0)) invalid();
    const fields = food ? ['grams','calories','protein','carbohydrates','fat'] :
      ['defaultGrams','defaultCalories','defaultProtein','defaultCarbs','defaultFat','caloriesPer100','proteinPer100','carbsPer100','fatPer100'];
    for (const field of fields) {
      if (!food && row[field] == null) continue;
      if (!Number.isFinite(row[field]) || row[field] < 0) invalid();
    }
  }
}

export class GitHubStore {
  constructor(token, key, fetchImpl = fetch) {
    if (!token || !key) throw new GitHubSyncError('缺少 GitHub 令牌或同步密钥');
    this.token = token;
    this.key = key;
    this.fetch = fetchImpl.bind(globalThis);
  }

  async request(path, options = {}) {
    const response = await this.fetch(API + '/repos/ZongyYang/CalorieCapture-data' + path, {
      ...options, cache: 'no-store', credentials: 'omit', redirect: 'error', signal: AbortSignal.timeout(35000),
      headers: {
        Accept: 'application/vnd.github+json', Authorization: 'Bearer ' + this.token,
        'X-GitHub-Api-Version': '2022-11-28', ...options.headers
      }
    });
    if (response.status === 401 || response.status === 403 || (response.status === 404 && !path)) {
      throw new GitHubSyncError('无法访问私有仓库，请检查令牌的有效期及 Contents 读写权限');
    }
    return response;
  }

  async checkPrivate() {
    const response = await this.request('');
    if (!response.ok) throw new GitHubSyncError('无法验证仓库权限');
    const repo = await response.json();
    if (repo.private !== true || repo.archived !== false) throw new GitHubSyncError('仅支持未归档的私有仓库');
  }

  async read() {
    await this.checkPrivate();
    const response = await this.request('/contents/records.enc');
    if (response.status === 404) throw new GitHubSyncError('未找到加密文件。请先在 iPhone 上完成首次同步，再检查令牌权限。');
    if (!response.ok) throw new GitHubSyncError('读取失败：HTTP ' + response.status);
    let file = await response.json();
    if (file.size > LIMIT) throw new GitHubSyncError('数据超过 8 MB，已停止同步');
    if (!/^[a-f0-9]{40}$/.test(file.sha)) throw new GitHubSyncError('文件版本无效');
    if (file.encoding === 'none') {
      const blob = await this.request('/git/blobs/' + file.sha);
      if (!blob.ok) throw new GitHubSyncError('读取大文件失败');
      const full = await blob.json();
      if (full.sha !== file.sha) throw new GitHubSyncError('文件版本不一致');
      file = full;
    }
    if (file.encoding !== 'base64' || typeof file.content !== 'string') throw new GitHubSyncError('文件格式无效');
    const bytes = fromBase64(file.content);
    if (bytes.length !== file.size || bytes.length > LIMIT) throw new GitHubSyncError('文件大小异常');
    const document = await open(bytes, this.key);
    if (document?.schemaVersion !== 1) throw new GitHubSyncError('数据版本不兼容');
    validateRecords(document.records);
    return { sha: file.sha, document };
  }

  async write(document, sha) {
    if (!sha) throw new GitHubSyncError('缺少云端文件版本');
    validateRecords(document.records);
    const bytes = await seal(document, this.key);
    if (bytes.length > LIMIT) throw new GitHubSyncError('数据超过 8 MB，已停止同步');
    await this.checkPrivate();
    const body = { message: 'Update encrypted CalorieCapture records', content: toBase64(bytes), sha };
    const response = await this.request('/contents/records.enc', {
      method: 'PUT', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body)
    });
    if (response.status === 409 || response.status === 422) throw new RevisionConflict('版本冲突，请稍后重试');
    if (!response.ok) throw new GitHubSyncError('写入失败：HTTP ' + response.status);
    const result = await response.json();
    if (!result?.content?.sha) throw new GitHubSyncError('未确认写入结果，请重试');
    return result.content.sha;
  }
}
