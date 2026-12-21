// The repository Actions queue serializes commands. Only the fresh GitHub assignee list is authoritative.
import {readFileSync} from 'node:fs';
import {pathToFileURL} from 'node:url';
import {task} from '../website/root/contribute/tasks.mjs';

const limit = 3;

async function atLimit(comment, request) {
  if (['OWNER', 'MEMBER', 'COLLABORATOR'].includes(comment.author_association)) return false;
  const login = encodeURIComponent(comment.user.login);
  const active = new Set();
  for (let page = 1; ; page++) {
    const issues = await request('/issues?state=open&assignee=' + login + '&per_page=100&page=' + page);
    for (const issue of issues) {
      if (task(issue) && issue.assignees.some(a => a.id === comment.user.id)) active.add(issue.id);
      if (active.size >= limit) return true;
    }
    if (issues.length < 100) return false;
  }
}

export async function processComment(event, request) {
  const {issue, comment} = event;
  if (event.action !== 'created' || issue.pull_request || comment.user.type !== 'User' ||
      !/^\/(un)?claim(?:\s|$)/i.test(comment.body)) return;
  const path = '/issues/' + issue.number;
  const reply = body => request(path + '/comments', 'POST', {body});
  try {
    await handle(event, path, request, reply);
  } catch (error) {
    // A timed-out write may have succeeded. Don't repeat it or promise anything about ownership.
    try {
      await reply('Could not confirm this command. Check **Assignees** before starting. If needed, post a new command or ask a maintainer.');
    } catch {
      console.error('Could not post the recovery instructions on the issue.');
    }
    throw error;
  }
}

async function handle({issue, comment, repository}, path, request, reply) {
  const live = await request(path);
  if (live.id !== issue.id || live.pull_request || live.locked || live.state !== 'open') return;
  const command = comment.body.trimEnd().toLowerCase();
  const override = /^\/unclaim[ \t]+@([a-z0-9-]+)$/.exec(command);
  if (override) {
    const owner = repository?.owner;
    if (owner?.type !== 'User' || !owner.id || owner.id !== comment.user.id) {
      return reply('Only the repository owner can release another person’s claim with this command.');
    }
  } else if (!['/claim', '/unclaim'].includes(command)) {
    return reply('Post `/claim` or `/unclaim` alone in a new comment.');
  }
  const {login, id} = comment.user;
  const owns = row => row.assignees.some(a => a.id === id);
  const assign = (method, name) => request(path + '/assignees', method, {assignees: [name]});

  if (command === '/unclaim' || override) {
    const target = live.assignees.find(a => override ? a.login.toLowerCase() === override[1] : a.id === id);
    if (!target) return reply(override ? 'That account is no longer assigned. No change made.' :
      'Only the current assignee can release their claim with `/unclaim`. For a handoff, ask a maintainer.');
    const result = await assign('DELETE', target.login);
    if (result.assignees.some(a => a.id === target.id)) throw new Error('GitHub did not remove the assignee');
    if (!task(result)) return reply('Claim released. This issue is no longer on the contribution board.');
    return reply(result.assignees.length ? 'Assignment removed. Other assignees remain.' :
      'Claim released. The next contributor can comment `/claim`.');
  }

  if (!task(live)) return reply('This issue needs a scope, `help wanted` or `good first issue` label before it can be claimed.');
  if (owns(live)) return reply('You already own this task. Comment `/unclaim` to release it.');
  if (live.assignees.length) return reply('Already claimed. Please coordinate with the assignee before starting, or [choose another task](https://apksim.dev/contribute/).');

  if (await atLimit(comment, request)) {
    return reply('You already have ' + limit + ' active tasks. Finish one or comment `/unclaim` on it before taking another.');
  }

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
