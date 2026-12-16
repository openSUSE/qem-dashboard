export const VISIBLE_STATES = ['failed', 'accepted', 'passed', 'stopped', 'waiting'];
export const DEFAULT_STATES = ['failed', 'accepted', 'stopped', 'waiting'];

// RegExp.escape() is not available in all browsers yet
function escapeRegExp(text) {
  if (typeof RegExp.escape === 'function') return RegExp.escape(text);
  return text.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
}

export function makeGroupNamesFilters(groupNames) {
  if (!groupNames) return [];
  return groupNames
    .split(',')
    .map(groupName => groupName.trim())
    .filter(groupName => groupName.length > 0)
    .map(groupName => {
      try {
        return new RegExp(groupName, 'i');
      } catch {
        // Incomplete or invalid regex (e.g. "["): match it literally instead of breaking the page
        return new RegExp(escapeRegExp(groupName), 'i');
      }
    });
}

export function checkResult(result, filters) {
  if (filters.length === 0) return true;
  return filters.some(filter => filter.test(result.name));
}

export function checkResults(results, filters) {
  return Object.values(results).some(result => checkResult(result, filters));
}

export function getResultState(result) {
  const stopped = result.stopped || 0;
  const passed = result.passed || 0;
  const waiting = result.waiting || 0;
  const failed = result.failed || 0;
  const accepted = result.accepted || 0;
  const total = stopped + failed + waiting + passed + accepted;

  // "failed" wins even when some failures are accepted (still blocking) - ResultSummary shows the accepted
  // count as a badge on top of the failed state rather than as a separate filterable state.
  if (failed > 0) return 'failed';
  if (stopped > 0) return 'stopped';
  if (waiting > 0) return 'waiting';
  if (accepted > 0) return 'accepted';
  if (passed === total && total > 0) return 'passed';
  return 'other';
}

export function checkState(result, selectedStates) {
  return selectedStates.includes(getResultState(result));
}

export function hasAnyState(results, selectedStates) {
  return Object.values(results).some(result => checkState(result, selectedStates));
}
