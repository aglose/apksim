'use strict';
const find = selector => document.querySelector(selector);
const rows = [...document.querySelectorAll('.list details')];
const cards = [...document.querySelectorAll('.cards button')];
const form = find('form');
const state = find('#outcome');
const journey = find('#journey');
const kind = find('#kind');

function filter() {
  const query = find('[type=search]').value.trim().toLowerCase();
  const starters = find('[type=checkbox]').checked;
  let count = 0;
  for (const row of rows) {
    const d = row.dataset;
    const cause = d.kind || (['ok', 'pending'].includes(d.state) ? '' : 'unknown');
    row.hidden = !!((query && ![row.id, row.querySelector('summary').textContent].join(' ').toLowerCase().includes(query))
        || (state.value && state.value !== d.state) || (kind.value && kind.value !== cause)
        || (journey.value && !d.journey.split(' ').includes(journey.value))
        || (starters && d.task !== '1'));
    if (!row.hidden) count++;
  }
  find('#empty').hidden = count > 0;
  find('#total').textContent = count + (count === 1 ? ' app' : ' apps');
  for (const card of cards) card.setAttribute('aria-pressed', String(card.value === state.value));
}

function jump() {
  const row = rows.find(item => item.id === location.hash.slice(1));
  if (row) {
    form.reset();
    filter();
    row.open = true;
    row.scrollIntoView({block: 'center'});
  }
}

for (const card of cards) {
  card.disabled = false;
  card.onclick = () => {
    state.value = state.value === card.value ? '' : card.value;
    filter();
  };
}
form.hidden = false;
form.oninput = filter;
form.onsubmit = event => event.preventDefault();
form.onreset = () => queueMicrotask(filter);
window.addEventListener('hashchange', jump);
jump();
const stamp = find('[data-stale]');
if (stamp.textContent === 'Weekly run' && Date.now() >= Date.parse(stamp.dataset.stale)) {
  stamp.textContent = 'Update overdue · last complete run';
  stamp.classList.add('overdue');
}
