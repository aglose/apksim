// The per-issue Actions queue serializes commands. Only the fresh GitHub assignee list is authoritative.
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {task} from '../website/root/contribute/tasks.mjs';

export async function processComment(event, request) {
  const {issue, comment} = event;
  if (event.action !== 'created' || issue.pull_request || comment.user.type !== 'User' ||
      !['/claim', '/unclaim'].includes(comment.body)) return;
  const path = '/issues/' + issue.number;
  const reply = body => request(path + '/comments', 'POST', {body});
  const live = await request(path);
  if (live.id !== issue.id || live.pull_request || live.locked || live.state !== 'open') return;
  const {login, id} = comment.user;
  const owns = row => row.assignees.some(a => a.id === id);
  const assign = (method, name) => request(path + '/assignees', method, {assignees: [name]});

  if (comment.body === '/unclaim') {
    if (!owns(live)) return reply('Only the current assignee can release their claim. For a handoff, ask a maintainer.');
    const result = await assign('DELETE', live.assignees.find(a => a.id === id).login);
    if (owns(result)) throw new Error('GitHub did not remove the assignee');
    if (!task(result)) return reply('Claim released. This issue is no longer on the contribution board.');
    return reply(result.assignees.length ? 'Your assignment was removed. Other assignees remain.' :
      'Claim released. The next contributor can comment `/claim`.');
  }

  if (!task(live)) return reply('This issue needs a scope, `help wanted` or `good first issue` label before it can be claimed.');
  if (owns(live)) return reply('You already own this task. Comment `/unclaim` to release it.');
  if (live.assignees.length) return reply('Already claimed. Please coordinate with the assignee before starting, or [choose another task](https://apksim.dev/contribute/).');

  // POST adds instead of replacing. Never displace a manual assignment made during this request.
  const result = await assign('POST', login);
  if (!owns(result)) return reply('GitHub could not assign this task to you. Please ask a maintainer before starting.');
  if (result.assignees.length !== 1) {
    const rollback = await assign('DELETE', login);
    if (owns(rollback)) throw new Error('Manual assignment conflict needs attention');
    return reply('Another assignment arrived at the same time. Check the assignees before starting.');
  }
  return reply('Claim confirmed for @' + login + '. Link this issue in your pull request. Comment `/unclaim` to hand it back.');
}

async function github(path, method = 'GET', data) {
  const response = await fetch('https://api.github.com/repos/' + process.env.GITHUB_REPOSITORY + path, {
    method, redirect: 'error',
    headers: {Authorization: 'Bearer ' + process.env.GH_TOKEN, 'Content-Type': 'application/json'},
    body: JSON.stringify(data),
    signal: AbortSignal.timeout(20000),
  });
  if (!response.ok) throw new Error(method + ' ' + path + ' returned ' + response.status);
  return response.json();
}

if (import.meta.url === pathToFileURL(process.argv[1]).href) {
  await processComment(JSON.parse(readFileSync(process.env.GITHUB_EVENT_PATH)), github);
}
