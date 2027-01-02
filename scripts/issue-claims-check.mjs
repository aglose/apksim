// No credentials or network. The fake stores real assignment changes between queued commands.
import {test} from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
import {processComment} from './issue-claims.mjs';
import {task} from '../website/root/contribute/tasks.mjs';

const one = {id: 1, login: 'first', type: 'User'};
const two = {id: 2, login: 'second', type: 'User'};
const open = {number: 42, id: 777, title: 'Example', state: 'open',
  labels: [{name: 'scope: core'}, {name: 'priority: P1'}], assignees: []};
const event = (user, body) => ({action: 'created', issue: open, comment: {user, body}});

function fixture(changes = {}, beforeAdd = () => {}, assigned = []) {
  const live = {...open, assignees: [], ...changes};
  const replies = [];
  async function request(path, method = 'GET', data) {
    if (path.startsWith('/issues?')) {
      assert.equal(method, 'GET');
      const query = new URLSearchParams(path.split('?')[1]);
      assert.equal(query.get('state'), 'open');
      const rows = assigned.filter(i => i.assignees.some(a => a.login === query.get('assignee')));
      const start = (Number(query.get('page')) - 1) * 100;
      return rows.slice(start, start + 100);
    }
    if (method === 'GET') assert.equal(path, '/issues/42');
    else if (path === '/issues/42/comments' && method === 'POST') replies.push(data.body);
    else {
      assert.equal(path, '/issues/42/assignees');
      const user = [one, two].find(u => u.login === data.assignees[0]);
      assert.deepEqual(data.assignees, [user.login]);
      if (method === 'POST') {
        beforeAdd(live);
        live.assignees.push(user);
      } else {
        assert.equal(method, 'DELETE');
        live.assignees = live.assignees.filter(a => a.id !== user.id);
      }
    }
    return structuredClone(live);
  }
  return {live, replies, request, run: (who, command) => processComment(event(who, command), request)};
}

test('workflow declares a shared queue across all issues', () => {
  const workflow = readFileSync(new URL('../.github/workflows/issue-claims.yml', import.meta.url), 'utf8');
  assert.match(workflow, /concurrency:\s+group: issue-claims\s+queue: max/);
  assert.match(workflow, /github.run_attempt == '1'/);
});

test('sequential commands re-read the owner even with stale issue payloads', async () => {
  const {run, live, replies} = fixture();
  await run(one, '/claim');
  await run(two, '/claim');
  await run(one, '/claim');
  await run(two, '/unclaim');
  assert.deepEqual(task(live).owners, ['first']);
  assert.match(replies[1], /Already claimed/);
  assert.match(replies[3], /Only the current/);
  await run(one, '/unclaim');
  assert.deepEqual(task(live).owners, []);
  await run(two, '/claim');
  assert.deepEqual(task(live).owners, ['second']);
});

test('manual assignment before or during a claim survives', async () => {
  for (const f of [fixture({assignees: [two]}), fixture({}, i => i.assignees.push(two))]) {
    await f.run(one, '/claim');
    assert.deepEqual(f.live.assignees, [two]);
    assert.doesNotMatch(f.replies[0], /confirmed/);
  }
});

test('never report a silently refused assignment as success', async () => {
  const replies = [];
  await processComment(event(one, '/claim'), async (path, method, data) => {
    if (path.startsWith('/issues?')) return [];
    if (path.endsWith('/comments')) replies.push(data.body);
    return open;
  });
  assert.match(replies[0], /could not assign/);
});

test('only explicit new user comments on issues enter the queue', async () => {
  for (const e of [event(one, '/claimant'), event({...one, type:'Bot'}, '/claim'),
    {...event(one, '/claim'), action:'edited'}, {...event(one, '/claim'), issue:{pull_request:{}}}]) {
    await processComment(e, () => assert.fail('unexpected API call'));
  }
});

test('board and workflow agree on which issues are claimable', async () => {
  for (const change of [{state:'closed'}, {locked:true}, {pull_request:{}}, {labels:[{name:'bug'}]}]) {
    const f = fixture(change);
    assert.equal(task(f.live), null);
    await f.run(one, '/claim');
    assert.deepEqual(f.live.assignees, []);
  }
  for (const name of ['help wanted', 'good first issue', 'scope: tooling']) {
    const f = fixture({labels:[{name}]});
    await f.run(one, '/claim');
    assert.deepEqual(task(f.live).owners, ['first']);
  }
  assert.equal(task(open).priority, 'P1');
  assert.equal(task(open).scope, 'core');
});

test('release is by account id and preserves other manual assignees even after label removal', async () => {
  const f = fixture({labels: [], assignees:[one, two]});
  await f.run({...one, id:9}, '/unclaim');
  assert.deepEqual(f.live.assignees, [one, two]);
  await f.run(one, '/unclaim');
  assert.deepEqual(f.live.assignees, [two]);
});

test('accept trailing whitespace but never execute a command with arguments', async () => {
  const f = fixture();
  await f.run(one, '/claim extra');
  assert.match(f.replies[0], /alone/);
  assert.deepEqual(f.live.assignees, []);
  await f.run(one, '/claim \r\n');
  assert.deepEqual(f.live.assignees, [one]);
  await f.run(one, '/unclaim\n');
  assert.deepEqual(f.live.assignees, []);
});

test('a timeout after a write leaves recovery instructions without retrying the assignment', async () => {
  const replies = [];
  let writes = 0;
  await assert.rejects(processComment(event(one, '/claim'), async (path, method, data) => {
    if (path.endsWith('/assignees')) {
      writes++;
      throw new Error('timeout');
    }
    if (path.startsWith('/issues?')) return [];
    if (path.endsWith('/comments')) replies.push(data.body);
    return open;
  }), /timeout/);
  assert.equal(writes, 1);
  assert.match(replies[0], /Assignees/);
});

test('outside claim limit counts only assigned board tasks, including later pages', async () => {
  const assigned = id => ({...open, id, assignees:[one]});
  const rows = [assigned(1), assigned(2), {...assigned(3), locked:true},
    ...Array(97).fill({...assigned(4), pull_request:{}})];
  const below = fixture({}, undefined, rows);
  await below.run(one, '/claim');
  assert.deepEqual(below.live.assignees, [one]);
  const full = fixture({}, undefined, [...rows, assigned(5)]);
  await full.run(one, '/claim');
  assert.match(full.replies[0], /3 active/);
  assert.deepEqual(full.live.assignees, []);
  await full.run(two, '/claim');
  assert.deepEqual(full.live.assignees, [two]);
});

test('the owner can claim more tasks and outside contributors can always release their own', async () => {
  const rows = [1,2,3].map(id => ({...open, id, assignees:[one]}));
  const f = fixture({}, undefined, rows);
  const claim = event(one, '/claim');
  claim.comment.author_association = 'OWNER';
  await processComment(claim, f.request);
  assert.deepEqual(f.live.assignees, [one]);
  await f.run(one, '/unclaim');
  assert.deepEqual(f.live.assignees, []);
});

test('repository owner can release a named assignee, preserving other and replacement assignees', async () => {
  const owner = {id:3, type:'User', login:'maintainer'};
  const request = {...event(owner, '/unclaim @First'), repository:{owner}};
  const f = fixture({assignees:[one, two]});
  await processComment(request, f.request);
  assert.deepEqual(f.live.assignees, [two]);
  await processComment(request, f.request);
  assert.deepEqual(f.live.assignees, [two]);
  assert.match(f.replies[1], /No change/);
  const single = fixture({assignees:[one]});
  await processComment(request, single.request);
  assert.deepEqual(task(single.live).owners, []);
});

test('only the repository owner account can override, even with a matching name or association', async () => {
  const f = fixture({assignees:[one]});
  for (const owner of [undefined, {...two, id:3}, {...two, type:'Organization'}]) {
    const e = event(two, '/unclaim @first');
    e.comment.author_association = 'OWNER';
    await processComment({...e, repository:{owner}}, f.request);
    assert.deepEqual(f.live.assignees, [one]);
    assert.match(f.replies.at(-1), /Only the repository owner/);
  }
  for (const command of ['/unclaim @first @second', '/unclaim @first extra', '/unclaim']) {
    await processComment({...event(two, command), repository:{owner:two}}, f.request);
    assert.deepEqual(f.live.assignees, [one]);
  }
});
