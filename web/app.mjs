import { GitHubStore, GitHubSyncError, importKey, validateRecords } from '../tools/data-sync/github-store.mjs';
import { synchronize } from '../tools/data-sync/synchronize.mjs';
import { equal, SyncConflict } from '../tools/data-sync/merge.mjs';
import { cached, unlock, persist, dayOf, localDate, fromHabit, toHabit, makeFood, nutrients, recognize } from './data.mjs';
import { icon, esc, list, grouped, recent, trend, nutrition, paint, editor } from './views.mjs';

const $ = selector => document.querySelector(selector);
const tabs = {
  today: ['今日','chart-pie'], record: ['记录','circle-plus'], stats: ['统计','chart-no-axes-combined'],
  history: ['历史','calendar-days'], settings: ['设置','settings']
};
const modal = $('#modal');
const connect = $('#connect-form');
const blank = () => ({ baseline: {}, local: {}, pending: false });
let state = blank();
let store, key, cacheID, hasCache = false, busy = false, conflicts, error = '';
let page = '', limit = 50, foods = [], habits = [], toastTimer;
let ai, image, candidates = [];
let lastAttempt = 0;

$('nav').innerHTML = Object.entries(tabs).map(([id,[name,symbol]]) =>
  `<a href="#${id}">${icon(symbol)}${name}</a>`).join('');
document.querySelectorAll('[data-icon]').forEach(el => el.outerHTML = icon(el.dataset.icon));

function toast(message) {
  clearTimeout(toastTimer);
  (modal.open ? modal : document.body).append($('#toast'));
  $('#toast').textContent = message;
  $('#toast').hidden = false;
  toastTimer = setTimeout(() => $('#toast').hidden = true, 3500);
}

function status() {
  const label = busy ? '同步中' : conflicts ? '处理冲突' : state.pending ? '待同步' : error ? '重试连接' :
    store ? '已同步' : key ? '离线模式' : hasCache ? '解锁副本' : '连接 GitHub';
  $('#sync').innerHTML = icon(busy ? 'refresh-cw' : store && !state.pending && !error ? 'cloud-check' : 'cloud') + label;
  $('#sync').disabled = busy;
  $('#connect').disabled = busy;
  $('#disconnect').hidden = !key;
  $('#forget').hidden = !hasCache;
  $('#connection').textContent = (key ? `${foods.length} 条记录 · ${habits.length} 条习惯 · ${label}` : label) +
    (state.last ? ' · ' + new Date(state.last).toLocaleString() : '') + (cacheID ? ' · 加密副本已启用' : '');
  connect.hidden = !!store && !error;
  const notice = error || (state.pending ? (cacheID ? '变更已加密保存在本机，等待同步。' :
    '有待同步的记录仅保存在此页面，关闭前请连接并完成同步。') : hasCache && !key ? '本机有加密副本，请在设置中解锁。' : '');
  $('#notice').textContent = notice;
  $('#notice').hidden = !notice;
}

function matches(rows, query) {
  const needle = query.trim().toLowerCase();
  return rows.filter(row => [row.foodName, row.brand, row.keyword].join(' ').toLowerCase().includes(needle));
}
function history() {
  const day = $('#filter-date').value;
  const filtered = matches(foods, $('#query').value).filter(row => !day || dayOf(row) === day);
  $('#history-list').innerHTML = grouped(filtered.slice(0,limit));
  $('#more').hidden = filtered.length <= limit;
}
function suggest() {
  const q = $('#quick').value.trim();
  $('#matches').innerHTML = q ? listSuggestions(q) : '';
}
function listSuggestions(q) {
  const found = matches(habits, q).slice(0,4);
  const seen = new Set(found.map(row => row.keyword));
  const previous = matches(foods, q).filter(item => {
    if (seen.has(item.foodName)) return false;
    seen.add(item.foodName);
    return true;
  }).slice(0,3);
  return (found.length ? list(found, 'favorites') : '') +
    previous.map(item => `<button class="suggest" data-repeat="food:${item.id}">${icon('clock-3')}${esc(item.foodName)} · ${item.calories} kcal</button>`).join('') +
    `<button class="suggest link" data-add>${icon('plus')}记录「${esc(q)}」</button>`;
}
function render() {
  foods = []; habits = [];
  for (const [id,row] of Object.entries(state.local)) {
    if (id.startsWith('food:')) foods.push(row);
    if (id.startsWith('habit:')) habits.push(row);
  }
  foods.sort((a,b) => b.createdAt-a.createdAt);
  habits.sort((a,b) => b.usageCount-a.usageCount || b.createdAt-a.createdAt);
  status();
  if (page === 'today') {
    const days = recent(foods,7);
    const today = days.at(-1).items;
    $('#date').textContent = new Date().toLocaleDateString('zh-CN', { month:'long',day:'numeric',weekday:'long' });
    $('#summary').innerHTML = nutrition(today,'营养摄入') + trend(days);
    $('#today-count').textContent = today.length;
    $('#today-list').innerHTML = list(today);
    $('#favorites').innerHTML = list(habits.slice(0,5), 'favorites');
    suggest();
  } else if (page === 'history') history();
  else if (page === 'habits') $('#habit-list').innerHTML = list(matches(habits, $('#habit-query').value), 'habit');
  else if (page === 'stats') {
    const days = recent(foods,Number($('#period').value));
    const rows = days.flatMap(day => day.items);
    $('#charts').innerHTML = `<div class="panels">${nutrition(rows,'累计营养摄入')}${trend(days)}</div><article><h2>每日明细</h2>
      <div class="table"><table><thead><tr><th>日期</th><th>摄入 (kcal)</th><th>蛋白质 (g)</th><th>碳水 (g)</th><th>脂肪 (g)</th></tr></thead><tbody>${days.reverse().map(({day,items}) =>
        `<tr><td><button class="link" data-day="${day}">${day}</button></td>${nutrients.map(k => `<td>${items.length ? +items.reduce((s,r)=>s+r[k],0).toFixed(1) : '—'}</td>`).join('')}</tr>`).join('')}</tbody></table></div></article>`;
  }
  paint();
}
function navigate() {
  const name = location.hash.slice(1);
  page = Object.hasOwn(tabs, name) || name === 'habits' ? name : 'today';
  if (page === 'record' && !$('#new').elements.foodName.value && !$('#new').elements.grams.value) {
    $('#new').elements.date.value = localDate();
  }
  document.querySelectorAll('main > section').forEach(el => el.hidden = el.id !== page);
  document.querySelectorAll('nav a').forEach(el => el.classList.toggle('active',el.hash === '#' + (page === 'habits' ? 'settings' : page)));
  window.scrollTo(0,0);
  render();
}
window.addEventListener('hashchange', navigate);
window.addEventListener('beforeunload', e => {
  if ((state.pending && !cacheID) || busy) { e.preventDefault(); e.returnValue = ''; }
});

async function commit(next) {
  if (cacheID) cacheID = await persist(next, key, cacheID);
  state = next;
  render();
}

async function sync() {
  if (busy || !store || conflicts) return;
  busy = true;
  lastAttempt = Date.now();
  status();
  try {
    const result = await synchronize(store, state.baseline, state.local);
    error = '';
    await commit({ local: result.records, baseline: result.records, last: Date.now(), pending: false });
  } catch (e) {
    if (e instanceof SyncConflict) {
      conflicts = e;
      error = '多台设备修改了同一条记录，点击「处理冲突」选择保留的版本。';
    } else error = e instanceof GitHubSyncError ? e.message : '同步未完成，请检查网络并重试。';
    if (!cacheID && state.pending) error += ' 待同步内容仅在此页面，请勿关闭。';
  } finally {
    busy = false;
    status();
  }
}

connect.onsubmit = async event => {
  event.preventDefault();
  if (busy || conflicts) return;
  busy = true; status();
  try {
    const credentials = new FormData(connect);
    const token = credentials.get('token').trim();
    const secret = await importKey(credentials.get('key').trim());
    const copy = await cached();
    const decoded = copy && await unlock(copy, secret);
    if (copy && !cacheID && state.pending) throw new GitHubSyncError('另一个页面已保存副本，请先处理本页记录。');
    if (!token && !copy) throw new GitHubSyncError('首次连接需要 GitHub 访问令牌');
    const candidate = token && new GitHubStore(token, secret);
    if (candidate) await candidate.read();
    const next = decoded || state;
    if (!copy && credentials.has('remember')) cacheID = await persist(next, secret, undefined);
    if (copy) cacheID = copy.id;
    hasCache = !!cacheID;
    key = secret;
    store = candidate;
    state = next;
    error = '';
    connect.reset();
    render();
  } catch (e) {
    error = e instanceof GitHubSyncError ? e.message : '连接失败，请检查网络、浏览器存储权限或密钥。';
    return;
  } finally { busy = false; status(); }
  await sync();
};
$('#disconnect').onclick = () => {
  if (busy || (state.pending && !cacheID)) return toast('请先完成同步');
  location.reload();
};
$('#forget').onclick = async () => {
  if (busy) return;
  try {
    const copy = await cached();
    if (copy?.pending || state.pending) return toast('请先完成待同步的记录');
    if (!copy || !confirm('移除此浏览器的加密副本？云端记录不受影响。')) return;
    await persist(null,null,copy.id);
    cacheID = undefined; hasCache = false;
    status();
  } catch (e) { toast(e.message); }
};
$('#sync').onclick = () => {
  if (conflicts) resolveConflict();
  else if (!store || (error && page !== 'settings')) location.hash = 'settings';
  else sync();
};
function refresh() {
  if (document.hidden) return;
  if (page === 'today') render();
  if (store && !error && !modal.open && Date.now() - lastAttempt > 60000) sync();
}
document.addEventListener('visibilitychange',refresh);
window.addEventListener('online', () => { if (store && !document.hidden) sync(); });
setInterval(refresh, 120000);

async function saveLocal(local, baseline = state.baseline) {
  if (busy || conflicts) { toast('请先等待同步完成或处理冲突'); return false; }
  if (hasCache && !cacheID) { toast('请先在设置中解锁本机副本'); return false; }
  busy = true; status();
  try {
    validateRecords(local);
    await commit({ ...state, local, baseline, pending:true });
  } catch (e) { toast(e.message); return false; }
  finally { busy = false; status(); }
  sync();
  return true;
}

function resolveConflict() {
  if (!conflicts || modal.open || busy) return;
  const id = conflicts.recordIDs[0];
  const local = state.local[id], remote = conflicts.remote[id];
  const info = row => row ? esc(JSON.stringify(row,null,2)) : '已删除';
  $('#title').textContent = '选择保留的版本';
  $('#edit').innerHTML = `<p class="hint">剩余 ${conflicts.recordIDs.length} 项</p><h3>本机</h3><pre>${info(local)}</pre><h3>云端</h3><pre>${info(remote)}</pre>
    <div class="actions"><button name="local" class="secondary">保留本机</button><button name="remote" class="primary">保留云端</button></div>`;
  $('#edit').onsubmit = async event => {
    event.preventDefault();
    const baseline = { ...state.baseline }, next = { ...state.local };
    if (remote === undefined) delete baseline[id]; else baseline[id] = remote;
    if (event.submitter.name === 'remote') {
      if (remote === undefined) delete next[id]; else next[id] = remote;
    }
    const previous = conflicts;
    conflicts = undefined;
    if (!await saveLocal(next, baseline)) { conflicts = previous; return; }
    modal.close();
  };
  modal.showModal();
}

function setupEditor(form, { id, linked, initial = {}, habit = false, after } = {}) {
  const original = state.local[id];
  const reference = state.local[linked];
  const item = original && habit ? fromHabit(original) : original || initial;
  form.innerHTML = editor(item,{ habit, edit:!!id, linked });
  const fields = form.elements;
  const mealState = () => { if (fields.meal) fields.meal.disabled = fields.category.value !== '正餐'; };
  fields.category.onchange = mealState;
  mealState();
  if (reference) fields.grams.oninput = () => {
    const recalculated = fromHabit(reference, Number(fields.grams.value));
    for (const k of nutrients) fields[k].value = recalculated[k];
  };
  async function submit(remove) {
    if ((id && !equal(state.local[id], original)) || (linked && !equal(state.local[linked], reference))) {
      return toast('该记录已在其他设备变更，请重新打开');
    }
    const next = { ...state.local };
    if (remove) {
      if (!confirm('确认删除？同步后其他设备也会删除此项。')) return;
      delete next[id];
    } else {
      const data = Object.fromEntries(new FormData(form));
      if (!data.foodName.trim()) return toast('请填写食物名称');
      const food = makeFood(data, habit ? null : original);
      if (item.nutritionEstimatedByAI) food.nutritionEstimatedByAI = true;
      if (!habit) next['food:' + food.id] = food;
      if (habit || data.favorite) {
        const saved = toHabit(food, original && habit ? original : undefined);
        next['habit:' + saved.id] = saved;
      }
      if (reference) next[linked] = { ...reference, usageCount: reference.usageCount + 1 };
    }
    if (!await saveLocal(next)) return;
    if (form === $('#edit')) modal.close();
    else setupEditor(form);
    $('#quick').value = '';
    suggest();
    after?.();
    toast(!store && !cacheID ? '仅在当前页保存，请连接 GitHub 完成同步' : remove ? '已删除' : '已保存');
  }
  if (id) form.querySelector('#delete').onclick = () => submit(true);
  form.onsubmit = event => { event.preventDefault(); submit(false); };
}
function edit(options) {
  $('#title').textContent = (options.id ? '编辑' : '新增') + (options.habit ? '习惯' : '摄入');
  setupEditor($('#edit'), options);
  modal.showModal();
}
$('#close').onclick = () => modal.close();
document.addEventListener('click', event => {
  const button = event.target.closest('button');
  if (!button) return;
  const d = button.dataset;
  if (d.edit) edit({ id:d.edit, habit:d.edit.startsWith('habit:') });
  if (d.use) edit({ linked:d.use, initial:fromHabit(state.local[d.use]) });
  if (d.repeat) edit({ initial:{ ...state.local[d.repeat], createdAt:null, mealTypeRawValue:null } });
  if ('add' in d) edit({ initial:{ foodName: page === 'today' ? $('#quick').value.trim() : '' } });
  if ('newHabit' in d || button.id === 'add-habit') edit({ habit:true });
  if ('habits' in d) location.hash = 'habits';
  if (d.day) {
    $('#filter-date').value = d.day; $('#query').value = ''; limit = 50;
    location.hash = 'history';
  }
  if ('ai' in d || 'pick' in d) {
    if (page === 'today') $('#prompt').value = $('#quick').value;
    location.hash = 'record';
    setTimeout(() => $('#assistant').scrollIntoView({block:'nearest'}),100);
    if ('pick' in d) $('#file').click();
  }
  if (d.candidate) {
    const item = candidates[Number(d.candidate)];
    edit({ initial:item, after() {
      candidates = candidates.filter(row => row !== item);
      showCandidates();
    } });
  }
});
$('#quick').oninput = suggest;
$('#quick').onkeydown = e => { if (e.key === 'Enter') $('#matches button')?.click(); };
$('#query').oninput = $('#filter-date').onchange = () => { limit = 50; history(); };
$('#reset').onclick = () => { $('#query').value = $('#filter-date').value = ''; limit = 50; history(); };
$('#more').onclick = () => { limit += 50; history(); };
$('#period').onchange = $('#habit-query').oninput = render;

$('#ai-form').onsubmit = event => {
  event.preventDefault();
  const form = event.target;
  ai = { api: form.elements.api.value.trim(), region: form.elements.region.value };
  form.elements.api.value = '';
  $('#ai-note').textContent = '已配置，仅本次会话有效';
};
$('#forget-ai').onclick = () => { ai = undefined; $('#ai-form').reset(); $('#ai-note').textContent = '已清除'; };
async function chooseImage(file) {
  if (!file) return;
  location.hash = 'record';
  try {
    if (file.size > 20 * 1024 * 1024) return toast('请选择 20 MB 以内的图片');
    const bitmap = await createImageBitmap(file);
    const canvas = document.createElement('canvas');
    const scale = Math.min(1, 1800 / Math.max(bitmap.width, bitmap.height));
    canvas.width = bitmap.width * scale; canvas.height = bitmap.height * scale;
    canvas.getContext('2d').drawImage(bitmap,0,0,canvas.width,canvas.height);
    bitmap.close();
    image = canvas.toDataURL('image/jpeg',0.85);
    $('#preview img').src = image;
    $('#preview').hidden = false;
    $('#preview').scrollIntoView({ block:'nearest' });
  } catch { toast('无法读取图片，请选择 JPG 或 PNG'); }
}
$('#file').onchange = e => { chooseImage(e.target.files[0]); e.target.value = ''; };
document.addEventListener('paste',e => {
  if (modal.open || !['record','today'].includes(page)) return;
  const file = e.clipboardData.files[0];
  if (file?.type.startsWith('image/')) { e.preventDefault(); chooseImage(file); }
});
$('#remove').onclick = () => { image = null; $('#preview').hidden = true; $('#preview img').removeAttribute('src'); };
function showCandidates() {
  $('#ai-status').textContent = candidates.length ? 'AI 估算 · 请逐项确认份量与营养值' : '已完成记录';
  $('#results').innerHTML = candidates.map((v,i) => `<button class="line wide" data-candidate="${i}"><strong>${esc(v.foodName)}</strong> ${v.calories} kcal ${icon('plus')}</button>`).join('');
}
$('#analyze').onclick = async () => {
  if (!ai) { location.hash = 'settings'; return toast('请先配置 Qwen API Key'); }
  if (!image && !$('#prompt').value.trim()) return toast('请先输入描述或选择图片');
  $('#analyze').disabled = true;
  $('#ai-status').textContent = '正在识别…';
  $('#results').replaceChildren();
  try {
    candidates = await recognize(ai, $('#prompt').value, image);
    showCandidates();
  } catch (e) {
    $('#ai-status').textContent = e instanceof SyntaxError ? '未返回有效的食物数据，请重试' : e.message;
  } finally { $('#analyze').disabled = false; }
};

setupEditor($('#new'));
try { hasCache = !!(await cached()); } catch { error = '浏览器存储不可用，请检查站点权限。'; }
navigate();
if ('serviceWorker' in navigator) navigator.serviceWorker.register('./sw.js').catch(() => {});
