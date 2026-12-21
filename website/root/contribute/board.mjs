import {task} from './tasks.mjs';

const $ = selector => document.querySelector(selector);
const filters = [...document.querySelectorAll('#filters button')];
const repo = 'https://github.com/aglose/apksim/issues/';
let tasks = [], state = 'all', refreshed = 0, nextCheck = 0;

function element(tag, text, className) {
  const el = document.createElement(tag);
  el.textContent = text;
  el.className = className;
  return el;
}

function details(item) {
  const claimed = item.owners.length > 0;
  $('#heading').textContent = claimed ? 'Hand off #' + item.number : 'Claim #' + item.number;
  $('#subject').textContent = item.title;
  $('#instructions').textContent = claimed
    ? 'If you’re the assignee, leave a progress note and post this command as a separate GitHub comment. Otherwise, ask the assignee to hand it off.'
    : 'Open the issue and check the assignees. If it’s still free, post this command as a new comment. Wait for GitHub to list you as the assignee.';
  $('#command').textContent = claimed ? '/unclaim' : '/claim';
  $('#override').hidden = !claimed;
  $('#override').open = false;
  $('#targets').replaceChildren(...item.owners.map(name => element('code', '/unclaim @' + name, 'target')));
  $('#feedback').textContent = '';
  $('#github').href = repo + item.number;
  $('dialog').showModal();
}

function row(item) {
  const li = document.createElement('li');
  const info = document.createElement('div');
  const meta = ['#' + item.number, item.priority, item.scope, item.starter && 'Good first issue'];
  const title = element('a', item.title, 'title');
  title.href = repo + item.number;
  info.append(element('p', meta.filter(Boolean).join(' · '), 'meta'), title);
  const owners = item.owners.map(name => '@' + name).join(', ');
  const action = element('button', owners ? 'Handoff' : 'Claim', 'action');
  action.setAttribute('aria-label', action.textContent + ' #' + item.number);
  action.onclick = () => details(item);
  li.append(info, element('span', owners || 'Available', owners ? 'owner' : 'owner free'), action);
  return li;
}

function render() {
  const query = $('#query').value.trim().toLowerCase();
  const scope = $('#scope').value;
  const hits = tasks.filter(t => (!scope || t.scope === scope) &&
    [t.title, '#' + t.number, t.priority, t.scope, ...t.owners.map(o => '@' + o)]
      .some(value => value.toLowerCase().includes(query)));
  const subset = key => hits.filter(t => key === 'all' || (key === 'taken') === Boolean(t.owners.length));
  for (const button of filters) {
    button.setAttribute('aria-pressed', String(button.dataset.state === state));
    button.querySelector('span').textContent = subset(button.dataset.state).length;
  }
  const visible = subset(state);
  $('#results').replaceChildren(...visible.map(row));
  $('#empty').hidden = !refreshed || visible.length > 0 || tasks.length === 0;
}

async function refresh() {
  if ($('#refresh').disabled) return;
  if ($('dialog').open) $('dialog').close();
  nextCheck = Date.now() + 10000;
  $('#refresh').disabled = true;
  $('#status').textContent = 'Checking GitHub…';
  try {
    const byNumber = new Map();
    // The issues endpoint includes PRs and can return the same row twice if the page shifts.
    for (let page = 1; ; page++) {
      const url = 'https://api.github.com/repos/aglose/apksim/issues?state=open&per_page=100&page=' + page;
      const response = await fetch(url, {cache: 'no-store', credentials: 'omit', signal: AbortSignal.timeout(12000)});
      if (!response.ok) throw response;
      for (const issue of await response.json()) {
        const item = task(issue);
        if (item) byNumber.set(item.number, item);
      }
      if (!response.headers.get('link')?.includes('rel="next"')) break;
    }
    tasks = [...byNumber.values()].sort((a, b) => (a.priority || 'Z').localeCompare(b.priority || 'Z') || b.number - a.number);
    const scope = $('#scope');
    const previous = scope.value;
    const names = [...new Set(tasks.map(t => t.scope))].sort();
    scope.replaceChildren(new Option('All scopes', ''), ...names.map(s => new Option(s, s)));
    if (names.includes(previous)) scope.value = previous;
    refreshed = Date.now();
    $('#status').textContent = tasks.length ? 'Checked GitHub at ' + new Date(refreshed).toLocaleTimeString() :
      'No open tasks right now. See all issues below.';
  } catch (error) {
    // Never present stale availability as a reservation.
    tasks = [];
    refreshed = 0;
    nextCheck = Date.now() + 60000;
    const limited = error.status === 429 || (error.status === 403 && error.headers.get('x-ratelimit-remaining') === '0');
    if (limited) nextCheck = Math.max(nextCheck, Number(error.headers.get('x-ratelimit-reset')) * 1000 || 0);
    $('#status').textContent = limited
      ? 'GitHub rate limit reached. Try again later or open all issues below.'
      : 'Couldn’t check assignments. Retry or open all issues on GitHub below.';
  } finally {
    $('#refresh').disabled = false;
    render();
  }
}

for (const button of filters) button.onclick = () => { state = button.dataset.state; render(); };
$('#query').oninput = $('#scope').onchange = render;
$('#reset').onclick = () => {
  $('#query').value = $('#scope').value = '';
  state = 'all';
  render();
  $('#query').focus();
};
$('#copy').onclick = async () => {
  try {
    await navigator.clipboard.writeText($('#command').textContent);
    $('#feedback').textContent = 'Copied. Paste it into the issue comment box.';
  } catch {
    $('#feedback').textContent = 'Select the command above and copy it manually.';
  }
};
$('#github').onclick = () => $('dialog').close();
$('#refresh').onclick = refresh;
document.addEventListener('visibilitychange', () => {
  if (!document.hidden && Date.now() >= nextCheck) refresh();
});
window.addEventListener('pageshow', event => { if (event.persisted && Date.now() >= nextCheck) refresh(); });
refresh();
