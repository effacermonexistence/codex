import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {lawSkills, lawTiers, routingLawTable} from '../../Resources/openclaw-os1-bridge/rcc-runtime.mjs';

// Pure application of the canonical source policy, not a second selector or
// row-specific quota preference. No provider, app, memory, filesystem mutation.
const source = JSON.parse(readFileSync(fileURLToPath(new URL('../routing-law-policy.json', import.meta.url)), 'utf8'));
const table = routingLawTable();
const candidate = {...table, skills: {...table.skills, rules: source.skill_rules}};
for (const task_type of ['write', 'design', 'action']) {
  for (const [difficulty, tier] of [['light', 'C1'], ['standard', 'C2'], ['deep', 'C3']]) {
    test(`${task_type}/${difficulty}: required execution cost does not author complexity`, () => {
      const reading = {task_type, difficulty, needs_tools: 'execution', skills: ['coding']};
      const selected = lawSkills(candidate.skills, reading, {agentic: true});
      const long = difficulty === 'deep' && task_type !== 'action';
      assert.deepEqual(selected, [{skill: 'coding', variant: long ? 'long_agentic' : 'scoped'}]);
      assert.deepEqual(lawTiers(candidate, 'F7', reading, true), [tier]);
    });
  }
}
test('positive control: removing the deep condition restores the old scope-to-complexity bug', () => {
  const rules = structuredClone(source.skill_rules);
  const rule = rules.find(r => r.skill === 'coding' && r.variant === 'long_agentic');
  assert.deepEqual(rule.when.difficulty, ['deep']);
  delete rule.when.difficulty;
  const poisoned = {...table, skills: {...table.skills, rules}};
  for (const difficulty of ['light', 'standard']) {
    const reading = {task_type: 'write', difficulty, needs_tools: 'execution', skills: ['coding']};
    assert.deepEqual(lawTiers(poisoned, 'F7', reading, true), ['C3']);
    assert.notDeepEqual(lawTiers(candidate, 'F7', reading, true), ['C3']);
  }
});
test('policy retains numeric tolerances, coverage and all other skill rules', () => {
  const old = JSON.parse(readFileSync(fileURLToPath(new URL('../../Resources/routing-law-table.json', import.meta.url)), 'utf8'));
  const changed = candidate.skills.rules;
  const actual = old.skills.rules;
  assert.equal(changed.length, actual.length);
  for (let i = 0; i < changed.length; i++) {
    if (changed[i].skill === 'coding' && changed[i].variant === 'long_agentic') {
      const a = structuredClone(changed[i]), b = structuredClone(actual[i]);
      delete a.when.difficulty; delete b.when.difficulty;
      assert.deepEqual(a, b);
    } else assert.deepEqual(changed[i], actual[i]);
  }
  assert.deepEqual(candidate.tau, table.tau);
  assert.deepEqual(candidate.capability, table.capability);
  assert.deepEqual(candidate.admission, table.admission);
});
