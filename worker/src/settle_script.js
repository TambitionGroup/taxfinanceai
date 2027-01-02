// The script of the form of a payment, a credit, a refund, a write-off, a bill or a transaction (R-258, R-261 to R-263). When a field was changed it asks the server for the same form with
// its figures, its proposal and what is wrong, and changes only what is different, so that the cursor stays where the person is. A line more or less comes the same way. It counts nothing itself and stores
// nothing: without it the button "Count anew" does the same. Self-contained: the text of the function goes to the browser (form_script.js). No company data.
export function bindSettle(doc, win) {
  // an element is known by its id, or by the field that it holds; without one it is known by its place
  const key = (x) => (x.nodeType === 1 ? x.id || x.querySelector(':scope > [id]')?.id || '' : '');
  const like = (a, b) => a.nodeType === b.nodeType && a.nodeName === b.nodeName && (a.nodeType !== 1 || a.className === b.className);
  const turnInto = (now, next) => {
    if (now.nodeType !== 1) {
      if (now.nodeValue !== next.nodeValue) now.nodeValue = next.nodeValue;
      return;
    }
    const { value, checked } = next;
    for (const x of [...now.attributes]) if (!next.hasAttribute(x.name) && x.name !== 'open') now.removeAttribute(x.name);  // what a person has unfolded stays unfolded
    for (const x of next.attributes) if (now.getAttribute(x.name) !== x.value) now.setAttribute(x.name, x.value);
    let at = now.firstChild;
    const drop = () => { const gone = at; at = at.nextSibling; gone.remove(); };
    for (const x of [...next.childNodes]) {
      const k = key(x);
      let hit = at;
      if (k) while (hit && !(key(hit) === k && hit.nodeName === x.nodeName)) hit = hit.nextSibling;
      else if (hit && (key(hit) || !like(hit, x))) hit = null;
      if (hit) {
        while (at !== hit) drop();
        turnInto(hit, x);
        at = hit.nextSibling;
      } else now.insertBefore(x, at);
    }
    while (at) drop();
    if (/^(INPUT|SELECT)$/.test(now.nodeName)) {
      if (now.value !== value) now.value = value;
      if (now.checked !== checked) now.checked = checked;
    }
  };
  const QUIET = new Set(['note', 'method', 'why', 'reason', 'separate', 'tag', 'name', 'apart', 'what']);  // nothing is counted from these, also not in a line
  for (const form of doc.querySelectorAll('form[data-settle]')) {
    if (form.querySelector('.save button').disabled) continue;  // the person reads it only
    form.parentElement.classList.add('live');
    const path = form.getAttribute('action').replace(/[a-z]+$/, 'check');
    const print = () => new win.URLSearchParams(new win.FormData(form)).toString();
    let turn = 0;
    let late = false;  // an answer came for something that was typed on meanwhile
    let timer = null;
    const ask = async (step = null) => {
      turn += 1;
      const mine = turn;
      const was = print();
      const body = new win.URLSearchParams(was);
      body.set('live', '1');
      if (step) body.set(step.name, step.value);
      form.querySelector('.beside').setAttribute('aria-busy', 'true');
      let page = '';
      try {
        const r = await win.fetch(path, { method: 'POST', body });
        if (r.ok) page = await r.text();
      } catch {
        page = '';  // no connection: the form stays as it is, and the press says so
      }
      if (mine !== turn) return;
      form.querySelector('.beside').removeAttribute('aria-busy');
      const next = page ? new win.DOMParser().parseFromString(page, 'text/html').querySelector('form[data-settle]') : null;
      late = print() !== was;
      if (next && late && step) { ask(step); return; }  // the step is done with what was typed meanwhile
      if (next && !late) turnInto(form, next);
      if (next && step) form.querySelector('[data-fresh] select, [data-fresh] input:not([type="hidden"])')?.focus();
    };
    form.addEventListener('click', (event) => {
      const step = event.target.closest('button[data-live]');
      if (!step) return;
      event.preventDefault();
      win.clearTimeout(timer);
      ask({ name: step.name, value: step.value });
    });
    form.addEventListener('change', (event) => {
      if (QUIET.has(event.target.name.split('.').pop()) && !late) return;
      win.clearTimeout(timer);
      timer = win.setTimeout(() => ask(), 120);
    });
  }
}
