// One eligibility rule for the public board and the GitHub issue command.
export function task(issue) {
  if (issue.pull_request || issue.state !== 'open' || issue.locked || !Array.isArray(issue.assignees)) return null;
  const labels = issue.labels.map(l => l.name);
  const scope = labels.find(l => l.startsWith('scope: '));
  const starter = labels.includes('good first issue');
  if (!scope && !starter && !labels.includes('help wanted')) return null;
  return {
    number: issue.number,
    title: issue.title,
    scope: scope?.slice(7) || 'Community',
    priority: labels.find(l => l.startsWith('priority: '))?.slice(10) || '',
    starter,
    owners: issue.assignees.map(a => a.login),
  };
}
