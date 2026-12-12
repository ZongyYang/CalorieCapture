import { dayOf, localDate, nutrients, summary } from './data.mjs';

export const esc = value => String(value ?? '').replaceAll('&', '&amp;').replaceAll('<', '&lt;')
  .replaceAll('>', '&gt;').replaceAll('"', '&quot;').replaceAll("'", '&#39;');
export const icon = name => `<svg class="icon" aria-hidden="true"><use href="icons.svg#${name}"/></svg>`;
const num = value => Number(value.toFixed(1)).toLocaleString('zh-CN');
const names = ['热量','蛋白质','碳水','脂肪'];
const symbols = ['flame','drumstick','wheat','droplet'];
const unit = item => item.categoryRawValue === '饮品' ? 'ml' : 'g';
const mealSymbol = { 早餐: 'croissant', 午餐: 'sun', 晚餐: 'moon', 饮品: 'coffee', 其他: 'salad' };
const macros = ['red','blue','amber'];

export function list(rows, mode = 'food') {
  const habit = mode !== 'food';
  if (!rows.length) {
    const title = habit ? '暂无常用习惯' : '暂无摄入记录';
    return `<div class="empty">${icon(habit ? 'heart' : 'utensils')}${title}<button class="link" ${habit ? 'data-new-habit' : 'data-add'}>${habit ? '新建习惯' : '添加记录'}</button></div>`;
  }
  return rows.map(item => {
    const key = (habit ? 'habit:' : 'food:') + item.id;
    const meal = item.mealTypeRawValue || item.categoryRawValue || '正餐';
    const symbol = Object.hasOwn(mealSymbol, meal) ? mealSymbol[meal] : 'utensils';
    const grams = habit ? item.defaultGrams : item.grams;
    const calories = habit ? item.defaultCalories : item.calories;
    const detail = habit ? item.brand : localDate(item.createdAt * 1000).slice(11) + ' · ' + meal;
    return `<div class="row">
      <span class="tile ${symbol}">${icon(symbol)}</span>
      <button class="name" ${habit ? 'data-use' : 'data-edit'}="${key}">
        <strong>${esc(item.keyword ?? item.foodName)}</strong>
        <small>${esc([detail, grams != null ? num(grams) + ' ' + unit(item) : null].filter(Boolean).join(' · '))}</small>
      </button>
      <span class="kcal">${calories == null ? '' : num(calories) + ' <small>kcal</small>'}</span>
      ${habit ? `<button title="使用此习惯" data-use="${key}" class="round">${icon('plus')}</button>` : ''}
      ${mode === 'favorites' ? '' : `<button title="编辑" data-edit="${key}">${icon('pencil')}</button>`}
    </div>`;
  }).join('');
}

export function grouped(rows) {
  if (!rows.length) return '<p class="empty">没有匹配的记录</p>';
  const days = new Map();
  for (const item of rows) {
    const day = dayOf(item);
    if (!days.has(day)) days.set(day, []);
    days.get(day).push(item);
  }
  return [...days].map(([day, items]) =>
    `<h3>${day} <small>${num(summary(items).calories)} kcal</small></h3>${list(items)}`).join('');
}

export function recent(items, count) {
  const dates = [];
  for (let i = count - 1; i >= 0; --i) {
    const time = new Date();
    time.setDate(time.getDate() - i);
    const day = localDate(time).slice(0,10);
    dates.push({ day, items: items.filter(row => dayOf(row) === day) });
  }
  return dates;
}

export function trend(days) {
  const data = days.map(d => summary(d.items).calories);
  const max = Math.max(...data, 1);
  const avg = data.reduce((a,b) => a + b, 0) / days.length;
  return `<article><div class="line"><h2>摄入趋势</h2><small>近 ${days.length} 天</small></div>
    <p class="average">日均 <strong>${num(avg)}</strong> kcal · 已记录 ${days.filter(d => d.items.length).length} 天</p>
    <div class="bars ${days.length > 7 ? 'month' : ''}">${days.map(({day}, i) => {
      const title = day + ' · ' + num(data[i]) + ' kcal';
      return `<button title="${title}" aria-label="${title}" data-day="${day}"><span class="track"><span data-height="${100 * data[i]/max}"></span></span><small>${i === days.length-1 ? '今天' : Number(day.slice(5,7)) + '/' + Number(day.slice(8))}</small></button>`;
    }).join('')}</div></article>`;
}

export function nutrition(rows, title) {
  const total = summary(rows);
  const energy = [total.protein * 4, total.carbohydrates * 4, total.fat * 9];
  const sum = energy.reduce((a,b) => a+b,0);
  const shares = energy.map(x => sum ? x * 100 / sum : 0);
  return `<article><h2>${title}</h2><div class="nutrition">
    <div class="ring" data-shares="${shares.join(',')}"><div><strong>${num(total.calories)}</strong><small>摄入 kcal</small></div></div>
    <div class="macros">${macros.map((color, i) =>
      `<div class="macro ${color}"><span class="tile">${icon(symbols[i+1])}</span><span>${names[i+1]}</span>
      <strong>${num(total[nutrients[i+1]])} <small>g</small></strong></div>`).join('')}</div></div></article>`;
}

export function paint() {
  document.querySelectorAll('[data-height]').forEach(el => el.style.height = el.dataset.height + '%');
  document.querySelectorAll('[data-shares]').forEach(el => {
    const [p,c,f] = el.dataset.shares.split(',').map(Number);
    if (p+c+f) el.style.background = `conic-gradient(var(--red) ${p}%,var(--blue) ${p}% ${p+c}%,var(--amber) ${p+c}%)`;
  });
}

export function editor(item = {}, { habit = false, edit = false, linked = false } = {}) {
  const date = localDate(item.createdAt ? item.createdAt * 1000 : Date.now());
  const hour = Number(date.slice(11,13));
  const meal = item.mealTypeRawValue || (hour < 11 ? '早餐' : hour < 17 ? '午餐' : '晚餐');
  const options = (list, selected) => list.map(name => `<option ${name === selected ? 'selected' : ''}>${name}</option>`).join('');
  return `<div class="grid">
    <label>食物名称<input name="foodName" placeholder="例如：鸡胸肉" required maxlength="200" value="${esc(item.foodName)}"></label>
    <label>品牌<input name="brand" placeholder="可选" maxlength="200" value="${esc(item.brand)}"></label>
    <label>类型<select name="category">${options(['正餐','饮品','其他'],item.categoryRawValue)}</select></label>
    ${habit ? '' : `<label>餐次<select name="meal">${options(['早餐','午餐','晚餐'], meal)}</select></label>
    <label>摄入时间<input name="date" type="datetime-local" required value="${date}"></label>`}
    <label>份量（g / ml）<input name="grams" type="number" placeholder="0" step="any" required min="0" value="${esc(item.grams)}"></label>
    ${nutrients.map((key,i) => `<label>${names[i]}（${i ? 'g' : 'kcal'}）<input name="${key}" type="number" step="any" required min="0" placeholder="0" value="${esc(item[key])}"></label>`).join('')}
  </div>
  ${habit || linked ? '' : '<label class="check"><input type="checkbox" name="favorite">同时保存为习惯</label>'}
  <div class="actions">${edit ? `<button type="button" class="danger" id="delete">${icon('trash-2')}删除</button>` : ''}
  <button class="primary">${edit ? '保存修改' : habit ? '保存习惯' : '保存记录'}</button></div>`;
}
