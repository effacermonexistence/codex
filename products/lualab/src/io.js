(() => {
  'use strict';

  const MAX_ROWS = 5000;
  const MAX_BYTES = 16 * 1024 * 1024;
  const fields = ['date', 'time', 'name', 'unit', 'value', 'low', 'high', 'note'];
  const aliases = {
    date: ['날짜', '검사일', '검사일자', '검사날짜', '채혈일'],
    time: ['시간', '시각', '검사시간', '검사시각', '채혈시간'],
    name: ['항목', '항목명', '검사항목', '검사항목명', '검사명'],
    unit: ['단위', '측정단위'],
    value: ['값', '결과', '결과값', '검사결과', '검사값', '측정값', '수치', '검사수치'],
    low: ['하한', '하한값', '참고하한', '참고치하한', '참고범위하한', '기준하한'],
    high: ['상한', '상한값', '참고상한', '참고치상한', '참고범위상한', '기준상한'],
    note: ['메모', '비고', '노트'],
  };

  // Bench v9 LabResult stores a marker ID. Its unit is fixed by the v9
  // catalog in originals/Bench/src/lib/data/labs.ts. Never convert a value.
  const markers = {
    igf1: ['IGF-1', 'ng/mL'],
    hba1c: ['당화혈색소', '%'],
    'glucose-fasting': ['공복혈당', 'mg/dL'],
    'insulin-fasting': ['공복 인슐린', 'µIU/mL'],
    triglycerides: ['중성지방', 'mg/dL'],
    hdl: ['HDL 콜레스테롤', 'mg/dL'],
    ldl: ['LDL 콜레스테롤', 'mg/dL'],
    alt: ['ALT', 'U/L'],
    ast: ['AST', 'U/L'],
    creatinine: ['크레아티닌', 'mg/dL'],
    lipase: ['리파아제', 'U/L'],
    haematocrit: ['헤마토크릿', '%'],
    tsh: ['TSH', 'mIU/L'],
  };
  Object.values(markers).forEach(Object.freeze);
  Object.freeze(markers);

  const pad = value => String(value).padStart(2, '0');
  const localDate = date => [String(date.getFullYear()).padStart(4, '0'),
    pad(date.getMonth() + 1), pad(date.getDate())].join('-');

  function text(value, label, limit, optional = false) {
    if (optional && value == null) return '';
    if (typeof value !== 'string') throw new Error(`${label} 항목을 확인해 주세요.`);
    const result = value.trim().normalize('NFC');
    if (!optional && !result) throw new Error(`${label} 항목이 비어 있습니다.`);
    if (result.length > limit) throw new Error(`${label} 항목은 ${limit}자까지 입력할 수 있습니다.`);
    if (/[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f\ufffd\ud800-\udfff]/u.test(result)
      || (label !== '메모' && /[\r\n\t]/.test(result))) {
      throw new Error(`${label} 항목에 잘못된 문자가 있습니다. UTF-8 형식인지 확인해 주세요.`);
    }
    return result;
  }

  function number(value, label, optional = false) {
    if (typeof value === 'string') value = value.trim();
    if (optional && (value == null || value === '')) return null;
    const invalid = () => new Error(`${label}에 0 이상의 숫자를 입력해 주세요.`);
    if (typeof value === 'string') {
      if (value.length > 64 || !/^\+?(?:\d+(?:\.\d*)?|\.\d+)(?:e[+-]?\d+)?$/i.test(value)) throw invalid();
      const parsed = Number(value);
      if (parsed === 0 && /[1-9]/.test(value.split(/e/i, 1)[0])) throw invalid();
      value = parsed;
    }
    if (!Number.isFinite(value) || value < 0) throw invalid();
    return value === 0 ? 0 : value;
  }

  function clean(row) {
    if (!row || typeof row !== 'object' || Array.isArray(row)) throw new Error('검사 기록 형식을 확인해 주세요.');
    const date = text(row.date, '검사일', 10);
    const time = text(row.time, '검사 시간', 5, true);
    const day = new Date(date + 'T00:00:00Z');
    if (!/^\d{4}-\d{2}-\d{2}$/.test(date) || date.startsWith('0000') ||
        !Number.isFinite(day.getTime()) || day.toISOString().slice(0, 10) !== date) {
      throw new Error('실제 날짜를 YYYY-MM-DD 형식으로 입력해 주세요.');
    }
    if (date > localDate(new Date())) throw new Error('미래 날짜는 기록할 수 없습니다.');
    if (time && !/^(?:[01]\d|2[0-3]):[0-5]\d$/.test(time)) {
      throw new Error('검사 시간을 HH:MM 형식으로 입력해 주세요.');
    }
    const name = text(row.name, '검사명', 80);
    const unit = text(row.unit, '단위', 40);
    const value = number(row.value, '검사값');
    const low = number(row.low, '참고 하한', true);
    const high = number(row.high, '참고 상한', true);
    if (low !== null && high !== null && low > high) throw new Error('하한이 상한보다 큽니다.');
    const note = text(row.note, '메모', 500, true);
    return { date, time, name, unit, value, low, high, note };
  }

  function checkCount(size) {
    if (size > MAX_ROWS) throw new Error('검사 기록은 최대 5,000건까지 가능합니다.');
  }

  function checked(rows) {
    if (!Array.isArray(rows)) throw new Error('검사 기록 배열을 확인해 주세요.');
    checkCount(rows.length);
    return Array.from(rows, (row, index) => {
      try { return clean(row); }
      catch (err) { throw new Error(`${index + 1}번째 기록 · ${err.message}`); }
    });
  }

  function merge(existing, incoming) {
    const output = new Map();
    for (const batch of [existing, incoming]) {
      for (const row of checked(batch)) {
        const key = JSON.stringify([row.date, row.time, row.name, row.unit]);
        const prior = output.get(key);
        if (prior && fields.some(field => prior[field] !== row[field])) {
          throw new Error(`${row.date} ${row.time} ${row.name} (${row.unit}) 기록이 충돌합니다. 검사값, 참고 범위와 메모를 확인해 주세요.`);
        }
        output.set(key, row);
        checkCount(output.size);
      }
    }
    return [...output.values()];
  }

  // Prefix spreadsheet formula indicators and literal leading apostrophes.
  // The reader removes exactly one matching escape from text columns only.
  const needsEscape = /^[=+\-@'＝＋－＠\p{Cf}]/u;
  const isText = key => key === 'name' || key === 'unit' || key === 'note';

  function csv(rows) {
    const lines = checked(rows).map(row => fields.map(key => {
      let cell = String(row[key] ?? '');
      if (isText(key) && needsEscape.test(cell)) cell = "'" + cell;
      return '"' + cell.replace(/"/g, '""') + '"';
    }).join(','));
    return '\uFEFF' + [fields.join(','), ...lines].join('\r\n') + '\r\n';
  }

  function columnNames(cells) {
    const columns = cells.map((cell, index) => {
      const label = cell.trim().toLowerCase().replace(/\s+/g, '');
      const key = fields.find(field => field === label || aliases[field].includes(label));
      if (!key) throw new Error(`CSV ${index + 1}열의 제목을 확인해 주세요.`);
      return key;
    });
    if (new Set(columns).size !== columns.length) throw new Error('CSV에 중복된 열이 있습니다.');
    if (!['date', 'name', 'unit', 'value'].every(key => columns.includes(key))) {
      throw new Error('CSV 첫 줄에는 검사일, 검사명, 단위, 검사값이 필요합니다.');
    }
    return columns;
  }

  function readCsv(source) {
    const rows = [];
    let columns;
    let line = 1;
    let i = 0;
    while (i < source.length) {
      const start = line;
      const cells = [];
      let quoted = false;
      do {
        if (cells.length === fields.length) throw new Error(`CSV ${start}행의 열이 너무 많습니다.`);
        let cell = '';
        if (source[i] === '"') {
          quoted = true;
          i++;
          while (true) {
            if (i >= source.length) throw new Error(`CSV ${start}행의 따옴표가 닫히지 않았습니다.`);
            const char = source[i++];
            if (char === '"') {
              if (source[i] !== '"') break;
              i++;
            }
            if (char === '\n' || (char === '\r' && source[i] !== '\n')) line++;
            cell += char;
            if (cell.length > 1024) throw new Error(`CSV ${start}행의 입력이 너무 깁니다.`);
          }
          while (source[i] === ' ' || source[i] === '\t') i++;
        } else {
          const from = i;
          while (i < source.length && !/[",\r\n]/.test(source[i])) i++;
          cell = source.slice(from, i);
        }
        cells.push(cell);
        if (source[i] !== ',') break;
        i++;
      } while (true);
      if (i < source.length) {
        if (source[i] !== '\r' && source[i] !== '\n') throw new Error(`CSV ${start}행의 따옴표를 확인해 주세요.`);
        if (source[i++] === '\r' && source[i] === '\n') i++;
        line++;
      }
      if (!quoted && cells.length === 1 && cells[0].trim() === '') continue;
      if (!columns) {
        columns = columnNames(cells);
        continue;
      }
      if (cells.length !== columns.length) throw new Error(`CSV ${start}행의 열 개수가 첫 줄과 다릅니다.`);
      checkCount(rows.length + 1);
      const row = {};
      columns.forEach((key, index) => {
        let cell = cells[index];
        if (isText(key) && cell.startsWith("'") && needsEscape.test(cell.slice(1))) cell = cell.slice(1);
        row[key] = cell;
      });
      try { rows.push(clean(row)); }
      catch (err) { throw new Error(`CSV ${start}행 · ${err.message}`); }
    }
    if (!columns) throw new Error('CSV 첫 줄에 열 제목이 필요합니다.');
    return rows;
  }

  function benchRows(data) {
    if (data.version !== 9 || typeof data.activeProfileId !== 'string' || !data.activeProfileId.trim()) {
      throw new Error('활성 프로필이 지정된 Bench v9 백업을 선택해 주세요.');
    }
    checkCount(data.labs.length);
    const rows = [];
    for (const lab of data.labs) {
      if (typeof lab?.profileId !== 'string' || !lab.profileId) throw new Error('Bench 검사 기록의 프로필이 없습니다.');
      if (lab.profileId !== data.activeProfileId) continue;
      if (['bp-systolic', 'bp-diastolic', 'resting-hr'].includes(lab.markerId)) continue;
      if (typeof lab.markerId !== 'string' || !Object.hasOwn(markers, lab.markerId)) {
        throw new Error('Bench에서 확인할 수 없는 검사 항목이 있습니다.');
      }
      const [name, unit] = markers[lab.markerId];
      if ('unit' in lab && lab.unit !== unit) throw new Error('Bench 검사 단위가 항목표와 다릅니다.');
      if (!Number.isSafeInteger(lab.at)) throw new Error('Bench 검사 시각을 확인해 주세요.');
      const at = new Date(lab.at);
      if (!Number.isFinite(at.getTime())) throw new Error('Bench 검사 시각을 확인해 주세요.');
      rows.push({
        date: localDate(at), time: pad(at.getHours()) + ':' + pad(at.getMinutes()),
        name, unit, value: lab.value, low: lab.refLow, high: lab.refHigh,
      });
    }
    if (!rows.length) throw new Error('Bench 활성 프로필에 혈액검사 기록이 없습니다.');
    return checked(rows);
  }

  function parse(source) {
    if (typeof source !== 'string') throw new Error('CSV 또는 JSON 텍스트를 선택해 주세요.');
    if (source.length > MAX_BYTES || new TextEncoder().encode(source).length > MAX_BYTES) {
      throw new Error('16MB 이하의 파일을 선택해 주세요.');
    }
    source = source.replace(/^\uFEFF/, '');
    if (!source.trim()) throw new Error('파일이 비어 있습니다.');
    if (!/^\s*[\[{]/.test(source)) return readCsv(source);
    let data;
    try { data = JSON.parse(source); }
    catch { throw new Error('JSON 파일 형식을 확인해 주세요.'); }
    if (Array.isArray(data)) return checked(data);
    if (Array.isArray(data.labs)) return benchRows(data);
    return checked(data.rows);
  }

  function json(rows) {
    return JSON.stringify(checked(rows), null, 2);
  }

  globalThis.LabIO = Object.freeze({ clean, parse, merge, csv, json, markers });
})();
