/** Scalar counterpart of FReD::assess_replication_outcome, on common-metric r. */
window.FReD = window.FReD || {};

FReD.assessment = (() => {
  const finite = Number.isFinite;
  const validN = n => finite(n) && n > 3;
  const validR = r => finite(r) && Math.abs(r) < 1;
  const validAlpha = (alpha, criterion) => finite(alpha) && alpha > 0 &&
    alpha < (criterion === 'small_telescopes' ? 0.33 : 1);

  // Invert the normal upper tail once per alpha. Use the power series near
  // zero and Laplace's continued fraction for the Mills ratio in the tail.
  function normalTail(z) {
    const density = Math.exp(-z * z / 2) / Math.sqrt(2 * Math.PI);
    if (z < 2) {
      let sum = z, term = z;
      for (let i = 3; i < 51; i += 2) {
        term *= z * z / i;
        sum += term;
      }
      return 0.5 - density * sum;
    }
    let fraction = 0;
    for (let i = 100; i > 0; i--) fraction = i / (z + fraction);
    return density / (z + fraction);
  }

  function bisect(target, decreasing, upper) {
    let lower = 0;
    for (let i = 0; i < 60; i++) {
      const mid = (lower + upper) / 2;
      if (decreasing(mid) > target) lower = mid;
      else upper = mid;
    }
    return (lower + upper) / 2;
  }

  let lastAlpha, critical;
  const powerThresholds = new Map();
  const zPower = -bisect(0.33, normalTail, 40);

  function criticalZ(alpha) {
    if (alpha !== lastAlpha) {
      critical = bisect(alpha / 2, normalTail, 40);
      lastAlpha = alpha;
      powerThresholds.clear();
    }
    return critical;
  }

  function compareEffects(a, n, b, m, alpha = 0.05) {
    if (!validR(a) || !validR(b) || !validN(n) || !validN(m)) return null;
    const x = Math.atanh(a), y = Math.atanh(b);
    const w = n - 3, v = m - 3;
    const pooled = (w * x + v * y) / (w + v);
    const margin = criticalZ(alpha) / Math.sqrt(w + v);
    const Q = (x - y) ** 2 / (1 / w + 1 / v);
    // Chi-square with one degree of freedom is a squared standard normal.
    return {
      est: Math.tanh(pooled), lower: Math.tanh(pooled - margin),
      upper: Math.tanh(pooled + margin), QEp: 2 * normalTail(Math.sqrt(Q))
    };
  }

  function operator(type) {
    const s = String(type ?? '').trim().toLowerCase().replace(/^["']+|["']+$/g, '').trim();
    if (/<=|=<|≤|^le\b/.test(s)) return '≤';
    if (/>=|=>|≥|^ge\b/.test(s)) return '≥';
    if (/<|^l\b/.test(s)) return '<';
    if (/>|^g\b/.test(s)) return '>';
    if (!s || /=|^e\b/.test(s)) return '=';
    return null;
  }

  const oneTailed = tails => /^(1\b|one\b|one[- ]?(tailed|sided))/i.test(String(tails).trim());

  function codedSignificance(value, type, tails, alpha) {
    if (value == null || String(value).trim() === '') return null;
    let p = Number(value);
    if (!finite(p) || p < 0 || p > 1) return null;
    if (oneTailed(tails)) p = Math.min(2 * p, 1);
    switch (operator(type)) {
      case '=': return p < alpha;
      case '<': return p <= alpha ? true : null;
      case '≤': return p < alpha ? true : null;
      case '>': case '≥': return p >= alpha ? false : null;
      default: return null;
    }
  }

  function significant(study, side, alpha, coded) {
    if (coded) {
      const sig = codedSignificance(study['pval_value_' + side], study['pval_type_' + side],
        study['pval_tails_' + side], alpha);
      if (sig !== null) return sig;
    }
    const p = FReD.successCriteria.pFromR(study['es_' + side], study['n_' + side]);
    return p === null ? null : p < alpha;
  }

  function smallTelescope(n, alpha) {
    if (!powerThresholds.has(n)) {
      // Invert the two-sided correlation test at 2*alpha for a directional test.
      const rc = bisect(2 * alpha, r => FReD.successCriteria.pFromR(r, n), 1);
      const required = Math.atanh(rc) + zPower / Math.sqrt(n - 3);
      const correction = 1 / (2 * (n - 1));
      const adjusted = Math.tanh(required) * (1 - correction);
      powerThresholds.set(n, Math.tanh(required - adjusted * correction));
    }
    return powerThresholds.get(n);
  }

  function result(outcome = 'Not calculable', outcomeReport = outcome) {
    return { outcome, outcomeReport };
  }

  function assess(study, criterion, alpha = 0.05, { coded = false, checkDirection = true } = {}) {
    if (!validAlpha(alpha, criterion)) throw new RangeError('Invalid alpha for ' + criterion);
    if (criterion === 'reported_success') return result(study.reported_success || study.result || undefined);
    const { es_o: a, n_o: n, es_r: b, n_r: m } = study;
    const z = criticalZ(alpha);
    const binary = success => result(success ? 'success' : 'failure');
    const reversal = () => result('failure', 'failure (reversal)');

    if (criterion === 'significance_r') {
      const original = significant(study, 'o', alpha, coded);
      if (original === false) return result('OS not significant');
      const replication = significant(study, 'r', alpha, coded);
      if (original === null || replication === null) return result();
      if (!replication) return binary(false);
      // Explorer counts two significant results when direction is unavailable
      // and reports how many successes could conceal a reversal.
      if (!checkDirection) return binary(true);
      if (!finite(a) || !finite(b) || !a || !b) return result();
      return Math.sign(a) === Math.sign(b) ? binary(true) : reversal();
    }
    if (criterion === 'small_telescopes') {
      if (!validN(n) || !finite(b)) return result();
      return binary((a < 0 ? -b : b) >= smallTelescope(n, alpha));
    }
    if (criterion === 'consistency_ci' || criterion === 'consistency_pi') {
      const ci = criterion === 'consistency_ci';
      const center = ci ? b : a, observed = ci ? a : b;
      if (!validR(center) || !finite(observed) || !validN(m) || (!ci && !validN(n))) return result();
      const margin = z * Math.sqrt(1 / (m - 3) + (ci ? 0 : 1 / (n - 3)));
      const x = Math.atanh(center);
      return binary(observed > Math.tanh(x - margin) && observed < Math.tanh(x + margin));
    }

    const pair = compareEffects(a, n, b, m, alpha);
    if (!pair) return result();
    const homogeneous = pair.QEp >= alpha;
    if (criterion === 'homogeneity') return binary(homogeneous);
    const sig = pair.lower > 0 || pair.upper < 0;
    if (sig && a === 0) return result();
    const opposite = sig && Math.sign(pair.est) !== Math.sign(a);
    if (criterion === 'significance_agg') return opposite ? reversal() : binary(sig);
    if (criterion !== 'homogeneity_significance') return result();
    if (significant(study, 'o', alpha, coded) === false) return result('OS not significant');
    const outcome = homogeneous && sig && !opposite ? 'success' : 'failure';
    const detail = !sig ? 'not significant' : opposite
      ? 'jointly significant in opposite direction' : 'jointly significantly different from 0';
    const sameDirection = sig && !opposite;
    const join = homogeneous === sameDirection ? 'and' : 'but';
    return result(outcome, `${outcome} (${homogeneous ? '' : 'not '}homogeneous ${join} ${detail})`);
  }

  return { assess, compareEffects, validAlpha, operator, oneTailed, codedSignificance };
})();
