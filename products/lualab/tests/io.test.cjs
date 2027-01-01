'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
require('../src/io.js');
const { clean, parse, merge, csv, json, markers } = globalThis.LabIO;
const row = Object.freeze({
  date: '2020-02-29', time: '', name: '가상 항목', unit: '단위',
  value: 12.5, low: null, high: null, note: '',
});

test('clean projects only measured fields and keeps zero distinct from a missing value', () => {
  assert.deepEqual(clean({
    date: row.date, name: ' 가상 항목 ', unit: ' 단위 ', value: ' 1.25e1 ',
    low: '', high: ' ', extra: 'discard',
  }), row);
  assert.deepEqual(clean({ ...row, value: '0', low: 0, high: '0.0' }),
    { ...row, value: 0, low: 0, high: 0 });
  assert.equal(clean({ ...row, value: '.5' }).value, 0.5);
  assert.equal(clean({ ...row, low: 2 }).high, null);
  assert.equal(clean({ ...row, high: '2' }).low, null);
});

test('clean checks real calendar days, local today and optional 24 hour times', () => {
  const local = date => [date.getFullYear(), String(date.getMonth() + 1).padStart(2, '0'),
    String(date.getDate()).padStart(2, '0')].join('-');
  const today = new Date();
  const tomorrow = new Date(today.getFullYear(), today.getMonth(), today.getDate() + 1);
  assert.equal(clean({ ...row, date: local(today) }).date, local(today));
  assert.throws(() => clean({ ...row, date: local(tomorrow) }), /미래/);
  for (const date of ['1900-02-29', '2022-02-29', '2020-02-30', '2020-04-31', '2020-12-00',
    '2020-13-31', '0000-01-01', '20-1-1', '2020/01/01', true, '']) {
    assert.throws(() => clean({ ...row, date }), /날짜|검사일/);
  }
  for (const time of ['24:00', '00:60', '9:01', '19:10:11', 1]) {
    assert.throws(() => clean({ ...row, time }), /시간/);
  }
  assert.equal(clean({ ...row, time: '23:59' }).time, '23:59');
  assert.equal(clean({ ...row, time: '00:00' }).time, '00:00');
});

test('wrong types, lossy number conversions, invalid ranges and long input fail', () => {
  for (const value of ['', '  ', null, undefined]) assert.throws(() => clean({ ...row, value }), /검사값/);
  for (const key of ['value', 'low', 'high']) {
    for (const v of [-3, '-1', 'abc', 'NaN', NaN, Infinity, 'Infinity', true, false, {}, [], [1],
      '1e-900', '1e999', '0xff', '0b10', '2,000', '=2', '3%']) {
      assert.throws(() => clean({ ...row, [key]: v }), /숫자/);
    }
  }
  assert.throws(() => clean({ ...row, low: 1, high: 0 }), /하한/);
  for (const field of ['name', 'unit']) {
    for (const v of [1, '', '\t', 'a\nb', {}, '\ud800', '\ufffd']) {
      assert.throws(() => clean({ ...row, [field]: v }), /검사명|단위/);
    }
  }
  for (const [key, n] of [['name', 80], ['unit', 40], ['note', 500]]) {
    assert.equal(clean({ ...row, [key]: '가'.repeat(n) })[key].length, n);
    assert.throws(() => clean({ ...row, [key]: '가'.repeat(n + 1) }), /입력/);
  }
});

test('CSV reads reordered English or Korean headers, UTF-8 BOM and multiline doubled quotes', () => {
  const source = '\ufeff검사 항목,단위,검사 날짜,측정값,참고 하한,참고 상한,시각,메모\r\n' +
    '"가상 항목",단위,2020-02-29,12.5,0,15,09:32,"쉼표, ""인용""\r\n다음 줄"\r\n\r\n';
  assert.deepEqual(parse(source), [{ ...row, low: 0, high: 15, time: '09:32', note: '쉼표, "인용"\r\n다음 줄' }]);
  assert.deepEqual(parse('DATE, name ,unit,Value\n2020-02-29,가상 항목,단위,12.5'), [row]);
  assert.deepEqual(parse('날짜,항목,단위,값,비고\r2020-02-29,가상 항목,단위,12.5,'), [row]);
});

test('malformed CSV rejects the whole import and reports useful locations', () => {
  const header = 'date,name,unit,value\n';
  const line = '2020-02-29,가상 항목,단위,12.5\n';
  assert.throws(() => parse(header + line + '2020-02-29,가,단위,'), /3행.*검사값/);
  assert.throws(() => parse(header + '2020-02-29,"가,단위,0'), /2행.*따옴표/);
  assert.throws(() => parse(header + '2020-02-29,"가"x,단위,0'), /2행.*따옴표/);
  assert.throws(() => parse(header + '2020-02-29,가"나,단위,0'), /2행.*따옴표/);
  assert.throws(() => parse(header + '2020-02-29,가,단위'), /2행.*열/);
  assert.throws(() => parse(header + '2020-02-29,가,단위,1,2'), /2행.*열/);
  assert.throws(() => parse('date,name,unit,value,값'), /중복/);
  assert.throws(() => parse('date,name,value'), /단위/);
  assert.throws(() => parse('date,name,unit,value,unknown'), /5열/);
  assert.throws(() => parse(header + ',,,'), /2행/);
});

test('CSV never emits a formula and reversibly escapes leading apostrophes and quotes', () => {
  for (const prefix of ['=', '+', '-', '@', "'", "''", "'=", '＝', '＋', '－', '＠', '\u200b=']) {
    const record = { ...row, name: prefix + 'X', unit: prefix + 'Y', note: prefix + 'Z,"가"\n메모' };
    const out = csv([record]);
    assert.equal(out[0], '\ufeff');
    assert.ok(out.includes('"\'' + prefix + 'X"'));
    assert.ok(out.includes('"\'' + prefix + 'Y"'));
    assert.ok(out.includes('"\'' + prefix + 'Z,""가""\n메모"'));
    assert.deepEqual(parse(out), [record]);
  }
  const raw = { ...row, name: '\t=1', unit: ' @x', note: '\n+1' };
  assert.deepEqual(parse(csv([raw])), [clean(raw)]);
  assert.deepEqual(parse(csv([])), []);
});

test('native backups retain all measurement fields, ordering and duplicate rows', () => {
  const rows = [row, row, { ...row, time: '01:23', name: '다른 항목', value: 1.23e-8, low: 0, high: 5, note: '🙂' }];
  assert.deepEqual(parse(csv(rows)), rows);
  assert.deepEqual(parse('\ufeff' + json(rows)), rows);
  assert.deepEqual(parse(JSON.stringify({ rows })), rows);
  assert.deepEqual(parse(json([])), []);
  assert.throws(() => parse(''), /비어/);
  assert.throws(() => parse('[{"error"'), /JSON/);
  assert.throws(() => parse('{}'), /배열/);
  assert.throws(() => parse(JSON.stringify([row, null])), /2번째/);
  assert.throws(() => parse(JSON.stringify([row, { ...row, unit: '' }])), /2번째.*단위/);
});

test('merge is atomic and keeps separate times, dates, names and units', () => {
  const current = Object.freeze([row]);
  const others = [{ ...row, time: '00:00' }, { ...row, date: '2020-03-01' },
    { ...row, unit: '단위2' }, { ...row, name: '항목2' }];
  assert.deepEqual(merge(current, [row, ...others, row]), [row, ...others]);
  for (const delta of [{ value: 1 }, { low: 0 }, { high: 10 }, { note: '다른 메모' }]) {
    assert.throws(() => merge(current, [...others, { ...row, ...delta }]), /충돌/);
    assert.throws(() => merge([], [row, { ...row, ...delta }]), /충돌/);
  }
  assert.deepEqual(current, [row]);
  const result = merge(current, []);
  assert.notEqual(result[0], row);
});

test('Bench v9 keeps only active profile blood results and their per-test bounds, in local time', () => {
  const lab = { profileId: 'selected', at: new Date(2020, 1, 29, 7, 4, 18).getTime(),
    markerId: 'hba1c', value: 3, refLow: 0, refHigh: 6, notes: 'discard', lab: 'discard' };
  const source = {
    version: 9, activeProfileId: 'selected', logs: [{ extra: 'discard' }],
    labs: [{ ...lab, profileId: 'other', value: 9 }, lab, { ...lab, markerId: 'bp-systolic' }],
  };
  const read = patch => parse(JSON.stringify({ ...source, ...patch }));
  assert.deepEqual(read({}), [{ date: '2020-02-29', time: '07:04', name: '당화혈색소', unit: '%',
    value: 3, low: 0, high: 6, note: '' }]);
  assert.equal(Object.keys(markers).length, 13);
  assert.deepEqual(markers['insulin-fasting'], ['공복 인슐린', 'µIU/mL']);
  assert.throws(() => read({ version: 10 }), /v9/);
  assert.throws(() => read({ activeProfileId: null }), /프로필/);
  assert.throws(() => read({ labs: [] }), /없습니다/);
  for (const patch of [{ markerId: 'unknown' }, { markerId: '__proto__' }, { unit: 'mm' }, { at: null },
    { at: 9e15 }, { at: '2020-02-02' }, { profileId: null }, { value: null }]) {
    assert.throws(() => read({ labs: [lab, { ...lab, ...patch }] }), /Bench|기록/);
  }
});

test('5,000 rows are allowed; oversize files, input batches and combined results are refused', () => {
  const rows = Array.from({ length: 5000 }, (_, i) => ({ ...row, name: String(i) }));
  assert.equal(parse(csv(rows)).length, 5000);
  assert.equal(merge(rows, [rows[0]]).length, 5000);
  assert.throws(() => merge(rows, [row]), /5,000/);
  assert.throws(() => parse(JSON.stringify([...rows, row])), /5,000/);
  assert.throws(() => parse(csv(rows) + '2020-01-01,,X,U,1,,,'), /5,000/);
  assert.throws(() => parse('가'.repeat(5600000)), /16MB/);
});
