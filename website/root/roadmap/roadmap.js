// Keep the plan readable and expandable without JavaScript.
const statusMessage = document.querySelector('[role=status]');
let dismiss;
function offerCopy(button, fragment) {
  const url = new URL(document.querySelector('link[rel=canonical]').href);
  url.hash = fragment;
  button.hidden = false;
  button.addEventListener('click', async () => {
    try {
      await navigator.clipboard.writeText(url.href);
      statusMessage.textContent = 'Link copied';
      clearTimeout(dismiss);
      dismiss = setTimeout(() => statusMessage.textContent = '', 2500);
    } catch {
      window.prompt('Copy this link', url.href);
    }
  });
}
offerCopy(document.querySelector('.actions button'), '');
for (const topic of document.querySelectorAll('details')) {
  const button = document.createElement('button');
  button.type = 'button';
  button.textContent = 'Copy link';
  button.setAttribute('aria-label', 'Copy link to ' + topic.querySelector('strong').textContent);
  offerCopy(button, '#' + topic.id);
  topic.append(button);
}

function revealTopic() {
  const topic = document.getElementById(location.hash.slice(1));
  if (topic instanceof HTMLDetailsElement) {
    topic.open = true;
    topic.scrollIntoView({block: 'center'});
  }
}
window.addEventListener('hashchange', revealTopic);
revealTopic();
