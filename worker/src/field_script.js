// The checks of every form in the browser (next version, full pass; R-289). A form says what is wrong beside the field and in the language of the
// page, not in the words of the browser: when a person leaves a field, and when the button is pressed. The rule stands on the field itself
// (required, pattern, type, maxlength); the database decides again when the form arrives. The forms of step 7 (data-form) and forms with a script of
// their own (novalidate) are left alone. Part of page.js, so it holds on every page. No company data.
//   data-says            the sentence for a wrong entry, when the one of the pattern does not fit
//   data-if="name:VALUE" the field is needed only while the field `name` has this value (A|B is the value A|B, A,B stands for A or B, * for any
//                        entry); with data-always it is needed in every case, and with this value a button cannot do without it
//   data-free="a b!"     on a button: these fields are not needed for this button; with ! also when another field asks for them
//   data-some="a b*"     on a button: at least one box or choice with one of these names is ticked (* stands for any ending)
//   data-one="a b"       on a button: at least one of these fields is filled in
//   data-need            the sentence for a field that is empty, when the general one does not say enough
export const FIELD_SAYS = {
  need: 'Fill in this field.', pick: 'Choose an entry.', file: 'Choose a file.', tick: 'Tick this box to go on.', day: 'Enter a day, for example 2027-01-31.', wrong: 'This entry does not have the right form.',
  email: 'This is not an e-mail address. It has the form name@domain.', url: 'This is not a web address. Example: www.company.ca, with https:// in front', long: 'This entry is too long.', number: 'Enter a number.', some: 'Mark at least one entry of the list first.', one: 'Fill in at least one of these fields.',
  offline: 'There is no connection at present. What you typed stays here; press the button again when the connection is back.' };
// the sentence that belongs to each pattern of the program; a test compares this list with the pages
export const PATTERN_SAYS = {
  '[0-9]+': 'Enter a whole number.', '[0-9]{1,2}': 'Enter a whole number with at most 2 digits.', '[0-9]{1,3}': 'Enter a whole number with at most 3 digits.', '[0-9]{4}': 'Enter four digits.', '(19|20)[0-9]{2}': 'Enter the year with four digits, for example 2027.',
  '[0-9]{1,6}(\\.[0-9]{1,2})?': 'Enter an amount with at most 2 decimals, for example 120.00.', '[0-9]{1,5}(\\.[0-9]{1,6})?': 'Enter an amount with at most 6 decimals, for example 12.50.', '[0-9]{1,12}([.][0-9]{1,2})?': 'Enter an amount with at most 2 decimals, for example 120.00.',
  '[0-9]{1,12}': 'Enter a whole amount without decimals, for example 1200.', '[0-9]{1,2}(\\.[0-9]{1,2})?': 'Enter a percentage below 100 with at most 2 decimals.', '[0-9]{1,6}(\\.[0-9]{1,10})?': 'Enter a rate with at most 10 decimals, for example 1.3652.',
  '[0-9]{1,2}([.][0-9])?': 'Enter the class as a number, for example 50 or 14.1.', '20[0-9]{2}-(0[1-9]|1[0-2])': 'Enter the month in this form: 2027-01.', '[0-9]{4}-[0-9]{2}-[0-9]{2}': 'Enter a day, for example 2027-01-31.', '[A-Z]{3}': 'Enter the three capital letters of the currency, for example USD.',
  '[0-9]{1,9}(\\.[0-9]{1,2})?': 'Enter an amount with at most 2 decimals, for example 120.00.', '[0-9,]+(\\.[0-9]{1,2})?': 'Enter an amount with at most 2 decimals, for example 120.00.', '-?[0-9,]+(\\.[0-9]{1,2})?': 'Enter an amount with at most 2 decimals, for example 120.00 or -120.00.',
  '-?[0-9]{1,12}([.][0-9]{1,4})?': 'Enter an amount with at most 4 decimals, for example 120.00 or -120.00.', '[0-9]{1,4}(\\.[0-9]{1,2})?': 'Enter a number with at most 2 decimals, for example 37.5.', '[0-9]{1,3}(\\.[0-9]{1,4})?': 'Enter a percentage with at most 4 decimals, for example 5.25.',
  '[0-9]{1,12}(\\.[0-9]{1,6})?': 'Enter a number with at most 6 decimals, for example 100 or 12.5.', '[0-9]{1,4}': 'Enter a whole number with at most 4 digits.', '[0-9]{1,2}(\\.[0-9])?': 'Enter the class as a number, for example 50 or 14.1.', '[0-9]{3,4}': 'Enter a code of 3 or 4 digits.',
  '[A-Za-z]{3}': 'Enter the three letters of the currency, for example USD.', '[0-9]{9}RT[0-9]{4}': 'A GST/HST number has nine digits, the letters RT and four digits.', '[0-9]{9} ?[Rr][Cc] ?[0-9]{4}': 'A corporation income tax number has nine digits, the letters RC and four digits.',
  '[0-9]{3}[ \\-]?[0-9]{3}[ \\-]?[0-9]{3}': 'A social insurance number has nine digits.', '[A-Za-z][A-Za-z0-9]{0,9}': 'Start with a letter; then at most 9 letters or digits.', '[A-Za-z][A-Za-z0-9\\-]{1,11}': 'Start with a letter; then 1 to 11 letters, digits or hyphens.',
  '\\s*(https://drive[.]google[.]com/drive/(u/[0-9]+/)?folders/)?[A-Za-z0-9_\\-]{10,200}([\\/?#].*)?\\s*': 'This is not the link of a folder in Google Drive.' };

export function bindFields(doc, win, S, P) {
  const mine = (form) => form && !form.noValidate && form.dataset.form === undefined;
  const textOf = (el) => {
    const v = el.validity;
    if (!v || v.valid) return '';
    if (v.customError) return el.validationMessage;
    if (v.valueMissing) return el.dataset.need || (el.type === 'file' ? S.file : el.type === 'checkbox' ? S.tick : el.type === 'date' ? S.day : el.tagName === 'SELECT' || el.type === 'radio' ? S.pick : S.need);
    if (el.dataset.says) return el.dataset.says;
    if (v.badInput && el.type === 'date') return S.day;
    if (v.typeMismatch) return el.type === 'email' ? S.email : S.url;
    if (v.patternMismatch) return P[el.getAttribute('pattern')] || S.wrong;
    return v.tooLong ? S.long : v.badInput || v.stepMismatch || v.rangeUnderflow || v.rangeOverflow ? S.number : S.wrong;
  };
  let n = 0;
  const say = (el, text) => {
    const box = el.closest('.field,.share');
    const within = !box && el.type === 'checkbox' && el.closest('table');  // the boxes of a list: the message stands above the list
    const table = within && el.form.contains(within) ? within : null;
    const old = (el.getAttribute('aria-describedby') || '').split(' ').map((id) => id && doc.getElementById(id)).find((x) => x && x.classList.contains('msg'));
    let msg = old;
    if (!msg && !text) return;
    if (!msg) {
      msg = doc.createElement('span');
      msg.className = 'msg wrong';
      n += 1;
      msg.id = `wrong-${n}`;
      if (box) box.append(msg); else if (table) table.before(msg); else (el.closest('label') || el).after(msg);
      el.setAttribute('aria-describedby', `${el.getAttribute('aria-describedby') || ''} ${msg.id}`.trim());
    }
    if (msg.textContent !== text) { msg.removeAttribute('translate'); msg.textContent = text; }
    if (box) box.classList.toggle('bad', Boolean(text));
    if (text) el.setAttribute('aria-invalid', 'true'); else el.removeAttribute('aria-invalid');
  };
  // a field that is needed only for one entry of another field
  const asked = (el) => {
    const [name, ...rest] = (el.dataset.if || '').split(':');
    const now = el.form.elements[name]?.value ?? '';
    const value = rest.join(':');
    return Boolean(name) && (value === '*' ? Boolean(now.trim()) : value.split(',').includes(now));
  };
  const settle = (form) => { for (const el of form.querySelectorAll('[data-if]')) el.required = el.dataset.always !== undefined || asked(el); };
  for (const form of doc.querySelectorAll('form')) if (mine(form)) settle(form);
  doc.addEventListener('click', (ev) => {
    const button = ev.target.closest?.('button');
    const form = button?.form;
    if (!mine(form) || button.type !== 'submit') return;
    settle(form);
    renew(form);
    const named = (names) => [...form.elements].filter((el) => !el.disabled && el.type !== 'hidden' && names.split(' ').some((n) => (n.endsWith('*') ? el.name.startsWith(n.slice(0, -1)) : el.name === n)));
    const ask = (list, full, text) => { if (list.length && !list.some(full)) list[0].setCustomValidity(text); };
    if (button.dataset.some) ask(named(button.dataset.some), (el) => el.checked, button.dataset.says || S.some);
    if (button.dataset.one) ask(named(button.dataset.one), (el) => (['checkbox', 'radio'].includes(el.type) ? el.checked : el.value.trim()), button.dataset.says || S.one);
    // the fields that only some buttons need: what was set aside for the last button comes back first
    for (const el of form.querySelectorAll('[data-was-needed]')) { el.required = true; delete el.dataset.wasNeeded; }
    if (button.dataset.free === undefined) return;
    button.formNoValidate = false;
    for (const free of button.dataset.free.split(' ')) {
      const el = form.elements[free.replace('!', '')];
      if (el && el.required && (free.endsWith('!') || !asked(el))) { el.required = false; el.dataset.wasNeeded = ''; say(el, ''); }
    }
  }, true);
  // what only a button asked for goes as soon as something is entered
  const renew = (form) => { for (const el of form.elements) if (el.validity?.customError) { el.setCustomValidity(''); say(el, ''); } };
  let first = null;
  doc.addEventListener('invalid', (ev) => {
    const el = ev.target;
    if (!mine(el.form)) return;
    ev.preventDefault();
    say(el, textOf(el));
    if (first) return;
    first = el;
    for (let d = el.closest('details'); d; d = d.parentElement.closest('details')) d.open = true;
    el.focus();
    win.setTimeout(() => { first = null; }, 0);
  }, true);
  doc.addEventListener('input', (ev) => {
    const el = ev.target;
    if (mine(el.form)) renew(el.form);
    if (mine(el.form) && el.getAttribute('aria-invalid') === 'true' && (el.validity?.valid ?? true)) say(el, '');
  });
  doc.addEventListener('change', (ev) => {
    const el = ev.target;
    if (!mine(el.form) || !el.validity) return;
    settle(el.form);
    say(el, textOf(el));
  });
  // without a connection the page stays with everything that was typed
  doc.addEventListener('submit', (ev) => {
    const form = ev.target;
    if (ev.defaultPrevented || !mine(form)) return;
    let note = form.querySelector('.notice.msg');
    if (win.navigator?.onLine !== false) { if (note) note.remove(); return; }
    ev.preventDefault();
    if (!note) { note = doc.createElement('p'); note.className = 'notice warn msg'; note.setAttribute('role', 'alert'); form.prepend(note); }
    note.textContent = S.offline;
    note.scrollIntoView({ block: 'nearest' });
  }, true);
}
