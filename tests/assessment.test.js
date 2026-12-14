// node tests/assessment.test.js, or run via assessment-parity.R for full R comparisons.
const assert = require('node:assert/strict');
global.window = global;
require('../shared/js/success-criteria.js');
require('../explorer/js/assessment.js');
const { assess, compareEffects } = FReD.assessment;
const pair = (es_o, es_r) => ({ es_o, es_r, n_o: 100, n_r: 100 });

// FReD tests/testthat/test-outcome-alpha.R at 1b60723.
for (const [criterion, a, b, harder] of [
  ['significance_r', .4, .22, true],
  ['significance_agg', .16, .16, true],
  ['consistency_ci', .22, 0, false],
  ['consistency_pi', .32, 0, false],
  ['homogeneity', .32, 0, false],
  ['homogeneity_significance', .48, .2, false],
  ['homogeneity_significance', .29, .04, true],
  ['small_telescopes', .4, .15, true],
  ['small_telescopes', -.4, -.15, true]
]) {
  assert.deepEqual([undefined, .01].map(alpha => assess(pair(a, b), criterion, alpha).outcome),
    harder ? ['success', 'failure'] : ['failure', 'success'], criterion);
}
for (const alpha of [0, 1, -1, Infinity, NaN, '.05', null, [.05]]) {
  assert.throws(() => assess({}, 'homogeneity', alpha), RangeError);
}
for (const alpha of [.33, .5, .75]) {
  assert.throws(() => assess({}, 'small_telescopes', alpha), RangeError);
  assert.equal(assess({ result: 'mixed' }, 'reported_success', alpha).outcome, 'mixed');
}
assert.equal(assess(pair(-.4, .4), 'small_telescopes').outcome, 'failure');
assert.equal(assess(pair(.22, .4), 'homogeneity_significance', .01).outcome, 'OS not significant');
const coded = { ...pair(.4, .4), pval_value_o: .002, pval_value_r: .006, pval_tails_r: 1 };
assert.equal(assess(coded, 'significance_r', .01, { coded: true }).outcome, 'failure');
assert.equal(FReD.assessment.codedSignificance(.05, '≤', 2, .05), null);
assert.equal(FReD.assessment.codedSignificance(.05, '<', 2, .05), true);
assert.equal(assess(pair(.1, -.8), 'significance_agg').outcomeReport, 'failure (reversal)');
for (const invalid of [null, NaN, Infinity, -1, 1, 1.1]) {
  for (const id of ['significance_agg', 'homogeneity', 'homogeneity_significance']) {
    assert.equal(assess(pair(.01, invalid), id).outcome, 'Not calculable');
    assert.equal(assess({ ...pair(.01, .4), n_o: 3 }, id).outcome, 'Not calculable');
  }
}
assert.equal(compareEffects(.1, Infinity, .4, 100), null);
// FReD test-fisher.R, compare_effectsizes(.82, 18, -.11, 142).
const comparison = compareEffects(.82, 18, -.11, 142);
const reference = [0.0129871962092225,-0.143943764699309,0.169280967107376,3.11722519283458e-06];
Object.values(comparison).forEach((x, i) => assert.ok(Math.abs(x - reference[i]) < 1e-12));

FReD.successCriteria.getColor = () => '';
const unknownDirection = { ...coded, es_o: null, direction_assessable: false };
assert.equal(FReD.successCriteria.getOutcome(unknownDirection, 'significance_r', .05).outcome, 'success');
assert.equal(FReD.successCriteria.getOutcome(unknownDirection, 'significance_r', .01).outcome, 'failure');

require('../explorer/js/state.js');
let params = { criterion: 'homogeneity', alpha: '0.5' };
FReD.utils = {
  parseQueryParams: () => params,
  updateQueryParams: next => { params = next; }
};
window.addEventListener = () => {};
FReD.state.init();
assert.equal(FReD.state.get('alpha'), .5);
FReD.state.set('criterion', 'small_telescopes');
assert.equal(FReD.state.get('alpha'), .05);
assert.equal(params.alpha, null);
FReD.state.set('alpha', .01);
assert.equal(params.alpha, .01);
FReD.state.reset();
assert.equal(FReD.state.get('alpha'), .05);
params = { criterion: 'small_telescopes', alpha: '.33' };
FReD.state.init();
assert.equal(params.alpha, null);

if (process.argv[2]) {
  const { studies, cases } = require(process.argv[2]);
  for (const { criterion, alpha, coded, expected } of cases) {
    const actual = studies.map((s, i) => {
      const value = assess(s, criterion, alpha, { coded });
      const { outcome, outcome_report } = expected[i];
      assert.deepEqual(value, { outcome: outcome ?? 'Not calculable', outcomeReport: outcome_report ?? 'Not calculable' },
        `${criterion} alpha=${alpha} coded=${coded} row=${i + 1}`);
      return value.outcome;
    });
    if (!coded && alpha === .05 && criterion !== 'reported_success') console.log(criterion, actual.filter(x => x === 'success').length,
      'successes /', actual.filter(x => x !== 'Not calculable').length, 'assessed');
  }
  console.log(studies.length * cases.length, 'assessments matched R');
}
