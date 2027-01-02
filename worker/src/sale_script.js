// The script of the form for quotes, invoices and recurring invoices (R-253, R-254, R-256). It adds, moves and copies lines, asks the server for the finished paper
// and its figures while a person types, and shows them beside the form. It counts nothing itself: without it the form works the same, with one press more.
// Self-contained: the text of the function goes to the browser (form_script.js). tools: say(field, text) and wrong(field) of the checks. No company data.
export function bindSale(doc, win, tools) {
  // the paper is as wide as a letter page (816 pixels) and is made smaller to fit beside the form
  const fit = (holder, frame) => {
    const k = Math.min(1, holder.clientWidth / 816);
    const h = Math.max(1056, frame.contentDocument?.documentElement?.scrollHeight ?? 0);
    frame.style.height = `${h}px`;
    frame.style.transform = `scale(${k})`;
    holder.style.height = `${Math.ceil(h * k)}px`;
  };
  for (const holder of doc.querySelectorAll('[data-paper]')) {
    const first = holder.querySelector('iframe');
    if (first) { first.addEventListener('load', () => fit(holder, first)); fit(holder, first); }
    let width = holder.clientWidth;
    new win.ResizeObserver(() => {
      const frame = holder.querySelector('iframe:not(.next)');
      if (frame && holder.clientWidth !== width) { width = holder.clientWidth; fit(holder, frame); }
    }).observe(holder);
  }
  for (const form of doc.querySelectorAll('form[data-sale]')) {
    if (form.querySelector('.save button').disabled) continue;  // the person reads it only
    const box = form.querySelector('[data-lines]');
    const blank = form.querySelector('template[data-new-line]');
    const choice = form.elements.namedItem('add_product');
    const holder = doc.querySelector('[data-paper="live"]');
    const beside = holder.closest('.beside');
    const away = beside.querySelector('[data-away]');
    const sorry = away.textContent;
    const touched = new Set();  // what the person changed: only there a fault is said while the form is not complete
    const lines = () => [...box.querySelectorAll('[data-line]')];
    let last = Math.max(0, ...lines().map((x) => Number(x.dataset.line.slice(1)) || 0));
    let turn = 0;
    let timer = null;
    const field = (name) => { const x = form.elements.namedItem(name); return x && !x.tagName ? x[0] : x; };
    const put = (name, value) => { const x = field(name); if (!x) return; x.value = value ?? ''; if (x.tagName === 'SELECT' && x.selectedIndex < 0) x.value = ''; };
    const buyer = () => field('customer').selectedOptions[0]?.dataset ?? {};
    const money = () => field('currency').value || buyer().currency || 'CAD';

    // ---- the paper of what stands in the form now, in a frame of its own, so that the pages before it stay where they are
    const apply = (c) => {
      for (const out of box.querySelectorAll('[data-amount]')) out.textContent = c.lines[out.dataset.amount] ?? '';
      const row = (tag, text, cls) => { const x = doc.createElement(tag); x.textContent = text; if (cls) x.className = cls; return x; };
      form.querySelector('[data-sums]').replaceChildren(...c.sums.flatMap(([label, value, cls]) => [row('dt', label, cls), row('dd', value, cls)]));
      for (const [k, v] of Object.entries(c.fill)) for (const x of form.querySelectorAll(`[data-fill="${k}"]`)) x.textContent = v;
      const days = form.querySelector('[data-days-box]');
      if (days) { days.hidden = !c.days.length; days.querySelector('[data-days]').textContent = c.days.join(', '); }
      for (const [k, v] of [['total', c.total], ['tax', c.tax]]) for (const x of beside.querySelectorAll(`[data-${k}]`)) x.textContent = v;
      const needs = beside.querySelector('[data-needs-box]');
      if (needs) {
        needs.hidden = !c.needs.length;
        needs.querySelector('[data-needs]').replaceChildren(...c.needs.map(([text, to]) => {
          const li = doc.createElement('li');
          li.append(row('span', text));
          if (to) { const a = row('a', c.open); a.href = to; li.append(' ', a); }
          return li;
        }));
      }
      const seen = new Set();
      for (const x of form.elements) {
        if (!x.name || x.type === 'hidden' || seen.has(x.name)) continue;
        seen.add(x.name);
        const text = c.faults[x.name] || (x.dataset.check ? tools.wrong(x) : '');
        if (touched.has(x.name) || (!text && x.closest('.field')?.classList.contains('bad'))) tools.say(x, text);
      }
    };
    const fail = (text) => { away.textContent = text; away.hidden = false; };
    const show = (frame, n) => {
      if (frame.className !== 'next') return;  // it is shown already
      const page = frame.contentDocument;
      if (page && page.URL === 'about:blank') return;  // the empty page before the answer
      if (n !== turn) { frame.remove(); return; }
      const c = page?.body?.dataset.count ? JSON.parse(page.body.dataset.count) : null;
      if (!c || c.refused) { frame.remove(); fail(c?.refused ?? sorry); return; }
      away.hidden = true;
      for (const x of [...holder.children]) if (x !== frame) x.remove();  // the frame itself is not moved: a browser empties a frame that leaves the page
      frame.className = '';
      fit(holder, frame);
      apply(c);
    };
    const ask = () => {
      if (win.navigator.onLine === false) { fail(sorry); return; }
      turn += 1;
      const n = turn;
      for (const old of holder.querySelectorAll('.next')) old.remove();
      const frame = doc.createElement('iframe');
      frame.className = 'next';
      frame.name = `paper-${n}`;
      frame.title = holder.parentElement.getAttribute('aria-label');
      holder.append(frame);
      frame.addEventListener('load', () => show(frame, n));
      const action = form.getAttribute('action');
      form.setAttribute('action', '/app/sales/paper');
      form.setAttribute('target', frame.name);
      win.HTMLFormElement.prototype.submit.call(form);
      form.setAttribute('action', action);
      form.removeAttribute('target');
    };
    const later = (ms) => { win.clearTimeout(timer); timer = win.setTimeout(ask, ms); };
    const changed = () => form.dispatchEvent(new win.Event('input', { bubbles: true }));

    // ---- the lines
    const taxes = (line, codes) => {
      const want = new Set(String(codes ?? '').split(' ').filter(Boolean));
      const list = line.querySelector('select[name$=".taxes"]');
      list.value = [...list.options].find((o) => want.has(o.value) && o.dataset.off === undefined)?.value ?? '';
      for (const x of line.querySelectorAll('input[name$=".taxes"]')) x.checked = want.has(x.value) && x.dataset.off === undefined;
    };
    const open = (line) => { for (const b of line.querySelectorAll('[data-line-do]')) b.hidden = false; };
    const fresh = () => {
      last += 1;
      const t = doc.createElement('template');
      t.innerHTML = blank.innerHTML.replaceAll('@@', `k${last}`);
      const line = t.content.firstElementChild;
      box.append(line);
      open(line);
      return line;
    };
    const add = () => {
      const from = choice.selectedOptions[0];
      const p = from?.dataset ?? {};
      const line = fresh();
      const k = line.dataset.line;
      if (from?.value) {
        const same = (p.currency ?? 'CAD') === money();
        line.querySelector('[data-name]').textContent = p.name;
        put(`${k}.product`, from.value);
        put(`${k}.description`, p.description);
        put(`${k}.unit`, p.unit);
        put(`${k}.price`, same ? p.price : '');
        if (!same) touched.add(`${k}.price`);  // the price is in another currency: the page says so at once
      }
      taxes(line, p.taxes ?? buyer().taxes);
      put(`${k}.account`, p.account ?? buyer().account);
      choice.value = '';
      changed();
      field(from?.value ? `${k}.quantity` : `${k}.description`).focus();
    };
    const twin = (line) => {
      const copy = fresh();
      const [from, to] = [line.dataset.line, copy.dataset.line];
      for (const x of line.querySelectorAll('[name]')) {
        if (x.name === 'line') continue;
        const name = to + x.name.slice(from.length);
        if (x.type === 'checkbox') { for (const y of copy.querySelectorAll('input[type="checkbox"]')) if (y.value === x.value) y.checked = x.checked; } else copy.querySelector(`[name="${name}"]`).value = x.value;
      }
      copy.querySelector('[data-name]').textContent = line.querySelector('[data-name]').textContent;
      line.after(copy);
      field(`${to}.description`).focus();
    };
    form.querySelector('button[name="add"]').addEventListener('click', (ev) => { ev.preventDefault(); add(); });
    box.addEventListener('click', (ev) => {
      const b = ev.target.closest('[data-line-do]');
      if (!b) return;
      const line = b.closest('[data-line]');
      if (b.dataset.lineDo === 'up') { line.previousElementSibling?.before(line); b.focus(); }
      if (b.dataset.lineDo === 'down') { line.nextElementSibling?.after(line); b.focus(); }
      if (b.dataset.lineDo === 'copy') twin(line);
      if (b.dataset.lineDo === 'drop') {
        const next = line.nextElementSibling ?? line.previousElementSibling;
        line.remove();
        (next?.querySelector('textarea') ?? choice).focus();
      }
      changed();
    });
    lines().forEach(open);

    // ---- what a change does
    form.addEventListener('input', () => {
      for (const b of beside.querySelectorAll('[data-saved]')) b.disabled = true;
      for (const x of beside.querySelectorAll('[data-unsaved]')) x.hidden = false;
      later(400);
    });
    form.addEventListener('change', (ev) => {
      if (ev.target.name) touched.add(ev.target.name);
      if (ev.target.name === 'customer') {  // lines that have no tax and no account yet take those of the customer
        for (const line of lines()) {
          const k = line.dataset.line;
          if (!touched.has(`${k}.taxes`) && !field(`${k}.taxes`).value && !line.querySelector('input[name$=".taxes"]:checked')) taxes(line, buyer().taxes);
          if (!touched.has(`${k}.account`) && !field(`${k}.account`).value) put(`${k}.account`, buyer().account);
        }
      }
      later(50);
    });
    const end = field('end_kind');
    if (end) {
      const turnTo = () => { for (const [kind, name] of [['DAY', 'end_day'], ['COUNT', 'end_count']]) field(name).closest('.field').hidden = end.value !== kind; };
      end.addEventListener('change', turnTo);
      turnTo();
    }
    if (form.dataset.now !== undefined) later(0);
  }
}
