import assert from 'node:assert/strict';
import { toHabit, fromHabit, dayOf, makeFood, summary, localDate } from './data.mjs';
import { list, grouped } from './views.mjs';
import { validateRecords } from '../tools/data-sync/github-store.mjs';
import { synchronize } from '../tools/data-sync/synchronize.mjs';

const input = { foodName:'燕麦', brand:'', grams:'50', calories:'190', protein:'6', fat:'3', carbohydrates:'30',
  category:'正餐', meal:'早餐', date:'2026-11-17T08:30' };
const food = makeFood(input);
const habit = toHabit(food);
const records = { ['food:' + food.id]: food, ['habit:' + habit.id]: habit };
validateRecords(records);
assert.equal(dayOf(food), '2026-11-17');
assert.equal(fromHabit(habit, 25).calories, 95);
assert.equal(summary([food,food]).protein,12);
assert.equal(makeFood({...input, date: localDate(food.createdAt*1000)}, {...food,createdAt:food.createdAt+0.123}).createdAt, food.createdAt+0.123);
assert.ok(!list([{...food,foodName:'<svg onload=alert()>'}]).includes('<svg onload'));
assert.ok(grouped([food]).includes('燕麦'));
const store = { async read(){ return { sha:'current', document:{ schemaVersion:1, records } }; },
  async write(){ throw new Error('read-only sync must not commit'); } };
const result = await synchronize(store, {}, {});
assert.equal(result.sha,'current');
assert.deepEqual({...result.records}, records);
console.log('Food, habit, escaping and no-op sync tests passed');
