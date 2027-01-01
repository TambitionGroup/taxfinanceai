// The script of the forms of step 7 (R-250, R-251; field rules F-468 to F-495). Each field is checked while it is typed with the same rule
// and the same words as the database uses (tfai_trade_value); the database decides again when the form arrives. A form keeps what was typed when
// the connection is gone or a check fails. A logo is made smaller here, because the server takes 0.5 MB only. No company data.
import { SCRIPT_HEAD } from './look.js';
import { bindSale } from './sale_script.js';
import { bindSettle } from './settle_script.js';

export const SAYS = { email: 'This is not an e-mail address. It has the form name@domain.', phone: 'A phone number has 7 to 15 digits.', scheme: 'The address begins with https://', url: 'This is not a web address. Example: www.company.ca, with https:// in front',
  need: 'Enter a name.', decimals: 'The price has at most 4 decimals.', price: 'Enter a price from 0.00 to 999,999,999.99.', noprice: 'Enter a price. 0.00 is possible.', gst: 'This is not a GST/HST number. Example: 123456782RT0001',
  hex: 'A colour has six characters from 0 to 9 and A to F. Example: 1F4E79', colour: 'This colour is too light to read on white paper.', days: 'Enter at most six numbers of days from -60 to 180, with commas between them.', postal: 'The postal code has the form A1A 1A1.',
  rate: 'Enter a rate from 0 to 100 percent with at most 4 decimals.', customer: 'Choose a customer.', reason: 'Give a reason. It stands on the credit note.', qty4: 'The quantity has at most 4 decimals.', qty0: 'The quantity is above 0. For money back use a credit note.', qty: 'Enter a quantity, for example 1.5.',
  below: 'The price is not below 0. Use the discount.', amount: 'Enter an amount from 0.00 to 999,999,999.99.', count: 'Enter a number from 1 to 999.', short: 'Enter the short name that stands on the invoice.', day: 'Enter the day.', account: 'Choose the account of the money.', above: 'Enter an amount above 0.00.', why: 'Enter the reason, at least 3 characters.',
  supplier: 'Choose a supplier.', bill: 'Enter the amount of the bill.', billday: 'Enter the day of the bill.', cost: 'Choose an account.', part: 'Enter an amount, for example 120.00.', use: 'Enter the first day of use.', person: 'Choose who paid.', for: 'Enter what the entry is for.', cca: 'Enter the class, for example 50 for computers.', cls: 'Enter the class as a number, for example 50 or 14.1.',
  accountname: 'Enter the name of the account.', group: 'Choose the group of the account.', gifi: 'A CRA code has four digits.', order: 'The last day is before the first.',
  months: 'Enter 1 to 12 months.', shares: 'Enter the number of shares, or 0.', four: 'Enter a number with at most 4 decimals.', payday: 'Enter the day of payment.', declared: 'Enter the day of the signed resolution.', signed: 'Choose the file with the signed resolution.',
  type: 'Choose a picture as PNG or JPG.', small: 'The picture could not be made smaller here. Choose a picture of at most 0.5 MB.', big: 'At most 5 MB are accepted for one picture.', csv: 'At most 2 MB are accepted for one file.' };
export const OFFLINE = 'There is no connection at present. What you typed stays here; press the button again when the connection is back.';

// One value against one rule: '' when it is right or empty, else what is wrong. Self-contained: the page runs the same code.
export function checkField(spec, value, S, country = '') {
  const [k, a, b] = String(spec).split(':');
  const t = String(value ?? '').trim().replace(/\s+/g, ' ');
  if (k === 'NEED') return t ? '' : S[a];
  if (!t) return k === 'AMOUNT' && a ? S[a] : '';
  switch (k) {
    case 'EMAIL': return t.length <= 254 && /^[a-z0-9.!#$%&'*+/=?^_`{|}~-]+@[a-z0-9](?:[a-z0-9-]*[a-z0-9])?(?:\.[a-z0-9](?:[a-z0-9-]*[a-z0-9])?)*\.[a-z]{2,}$/i.test(t) ? '' : S.email;
    case 'PHONE': {
      const m = t.match(/^\+?([0-9 ().\-/]+?)( ?(ext\.?|x|#) ?[0-9]{1,6})?$/i);
      const n = m ? m[1].replace(/[^0-9]/g, '').length : 0;
      return n >= 7 && n <= 15 ? '' : S.phone;
    }
    case 'URL': return !/^https?:\/\//i.test(t) ? S.scheme : /^https?:\/\/[a-z0-9]([a-z0-9.-]*[a-z0-9])?\.[a-z]{2,}(:[0-9]{1,5})?([/?#][^\s<>"]*)?$/i.test(t) ? '' : S.url;
    case 'INT': return /^[0-9]{1,4}$/.test(t) && Number(t) >= Number(a) && Number(t) <= Number(b) ? '' : `Enter ${a} to ${b} days.`;
    case 'MONTHS': return /^[0-9]{1,2}$/.test(t) && Number(t) >= 1 && Number(t) <= 12 ? '' : S.months;
    case 'SHARES': return /^([0-9]{1,9}|[0-9]{1,3}(,[0-9]{3}){1,2})(\.[0-9]{0,4})?$/.test(t) ? '' : S.four;  // 0 is a number of shares as well
    case 'COUNT': return /^[0-9]{1,3}$/.test(t) && Number(t) >= 1 ? '' : S.count;
    case 'QTY': {
      const n = /^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]*)?$/.test(t) ? t.replaceAll(',', '') : t;
      return /^[0-9]+\.[0-9]{5,}$/.test(n) ? S.qty4 : /^-/.test(n) || /^0+(\.0*)?$/.test(n) ? S.qty0 : /^[0-9]{1,9}(\.[0-9]{0,4})?$/.test(n) ? '' : S.qty;
    }
    case 'AMOUNT': {
      const m = t.replace(/^(CA|US)?\$ ?/, '').replace(/ ?%$/, '');
      const n = /^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]*)?$/.test(m) ? m.replaceAll(',', '') : m;
      return !/^[0-9]{1,9}(\.[0-9]{0,4})?$/.test(n) ? S.amount : a && Number(n) === 0 ? S[a] : '';
    }
    case 'PART': {  // the amount of a line, which may also be below zero
      const m = t.replace(/^[-\u2212] ?/, '').replace(/^(CA|US)?\$ ?/, '');
      const n = /^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]*)?$/.test(m) ? m.replaceAll(',', '') : m;
      return /^[0-9]{1,9}(\.[0-9]{0,4})?$/.test(n) ? '' : S.part;
    }
    case 'ORDER': return country && t < country ? S.order : '';  // the last day against the first
    case 'GIFI': return /^[0-9]{4}$/.test(t) ? '' : S.gifi;
    case 'CLASS': return /^[0-9]{1,2}(\.[0-9])?$/.test(t) ? '' : S.cls;
    case 'PRICE': {
      if (a === 'LINE' && t.startsWith('-')) return S.below;
      const m = t.replace(/^(CA|US)?\$ ?/, '');
      const p = /^[0-9]{1,3}(,[0-9]{3})+(\.[0-9]*)?$/.test(m) ? m.replaceAll(',', '') : m;
      return /^[0-9]+\.[0-9]{5,}$/.test(p) ? S.decimals : /^[0-9]{1,9}(\.[0-9]{0,4})?$/.test(p) ? '' : S.price;
    }
    case 'GSTNO': return /^[0-9]{9}RT[0-9]{4}$/i.test(t.replace(/[ .-]/g, '')) ? '' : S.gst;
    case 'COLOUR': {
      const c = t.replace('#', '');
      if (!/^[0-9a-f]{6}$/i.test(c)) return S.hex;
      const [r, g, u] = [0, 2, 4].map((i) => parseInt(c.slice(i, i + 2), 16) / 255).map((v) => (v <= 0.04045 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4));
      return 1.05 / (0.2126 * r + 0.7152 * g + 0.0722 * u + 0.05) >= 4.5 ? '' : S.colour;
    }
    case 'DAYS': {
      const xs = t.split(/[,;\s]+/).filter(Boolean);
      return xs.length <= 6 && xs.every((x) => /^-?[0-9]{1,3}$/.test(x) && Number(x) >= -60 && Number(x) <= 180) ? '' : S.days;
    }
    case 'POSTAL': return country !== 'CA' || /^[ABCEGHJKLMNPRSTVXY][0-9][A-Z][0-9][A-Z][0-9]$/i.test(t.replace(/[ -]/g, '')) ? '' : S.postal;
    case 'RATE': return /^[0-9]{1,3}(\.[0-9]{1,4})?$/.test(t.replace('%', '').trim()) && Number(t.replace('%', '')) <= 100 ? '' : S.rate;
    default: return '';
  }
}

function bindForms(doc, win, check, S) {
  const say = (el, text) => {
    const box = el.closest('.field,.share');
    if (!box) return;
    let msg = box.querySelector('.msg');
    if (!msg && text) { msg = doc.createElement('span'); msg.className = 'msg'; msg.id = `m-${el.id.replace(/^t-/, '')}`; box.append(msg); el.setAttribute('aria-describedby', msg.id); }
    if (msg && msg.textContent !== text) msg.textContent = text;
    box.classList.toggle('bad', Boolean(text));
    if (text) el.setAttribute('aria-invalid', 'true'); else el.removeAttribute('aria-invalid');
  };
  const wrong = (el) => {
    const land = el.dataset.with ? el.form.elements[el.dataset.with]?.value : '';
    for (const spec of el.dataset.check.split(' ')) { const t = check(spec, el.value, S, land); if (t) return t; }
    return '';
  };
  for (const form of doc.querySelectorAll('form[data-form]')) {
    let typed = false;
    const fields = () => [...form.querySelectorAll('[data-check]')].filter((x) => !x.disabled);
    // while a field is typed only a mark that stands there already is taken away; what is wrong is said when the person leaves the field
    form.addEventListener('input', (ev) => {
      typed = true;
      const el = ev.target;
      if (el.dataset?.check && el.closest('.field,.share')?.classList.contains('bad') && !wrong(el)) say(el, '');
    });
    form.addEventListener('change', (ev) => {
      const el = ev.target;
      if (el.dataset?.check) say(el, wrong(el));
      for (const x of fields()) if (x.dataset.with === el.name) say(x, wrong(x));
    });
    form.addEventListener('submit', (ev) => {
      if (ev.submitter?.formNoValidate) { typed = false; return; }
      let first = null;
      for (const x of fields()) { const t = wrong(x); say(x, t); if (t && !first) first = x; }
      if (first) { ev.preventDefault(); first.closest('details')?.setAttribute('open', ''); first.focus(); return; }
      const note = form.querySelector('[data-offline]');
      if (win.navigator.onLine === false) { ev.preventDefault(); if (note) { note.hidden = false; note.scrollIntoView({ block: 'nearest' }); } return; }
      if (note) note.hidden = true;
      typed = false;
    });
    if (form.dataset.form !== 'ask') win.addEventListener('beforeunload', (ev) => { if (typed) ev.preventDefault(); });  // the question of a report is nothing to lose
  }
  // a picture of up to 5 MB becomes one of at most 1,200 by 600 pixels before it is sent
  const smaller = async (file) => {
    const bitmap = await win.createImageBitmap(file);
    const k = Math.min(1, 1200 / bitmap.width, 600 / bitmap.height);
    const canvas = doc.createElement('canvas');
    canvas.width = Math.max(1, Math.round(bitmap.width * k));
    canvas.height = Math.max(1, Math.round(bitmap.height * k));
    const pen = canvas.getContext('2d');
    const blob = (type) => new Promise((go) => { canvas.toBlob(go, type, 0.9); });
    pen.drawImage(bitmap, 0, 0, canvas.width, canvas.height);
    let out = await blob('image/png');
    if (out && out.size > 524288) {  // a photograph: white behind it, then JPG
      pen.globalCompositeOperation = 'destination-over';
      pen.fillStyle = '#ffffff';
      pen.fillRect(0, 0, canvas.width, canvas.height);
      out = await blob('image/jpeg');
    }
    return out && out.size <= 524288 ? out : null;
  };
  for (const input of doc.querySelectorAll('input[type="file"][data-picture], input[type="file"][data-csv]')) {
    const button = input.form.querySelector('button');
    input.addEventListener('change', async () => {
      const file = input.files[0];
      say(input, '');
      if (!file) return;
      if (input.dataset.csv !== undefined) { if (file.size > 2097152) { say(input, S.csv); input.value = ''; } return; }
      const no = (text) => { say(input, text); input.value = ''; };
      if (!/^image\/(png|jpeg)$/.test(file.type)) return no(S.type);
      if (file.size > 5242880) return no(S.big);
      button.disabled = true;
      try {
        const size = file.size <= 524288 ? await win.createImageBitmap(file) : null;
        if (!size || size.width > 1200 || size.height > 600) {
          const out = await smaller(file);
          if (!out) return no(S.small);
          const list = new win.DataTransfer();
          list.items.add(new win.File([out], out.type === 'image/png' ? 'logo.png' : 'logo.jpg', { type: out.type }));
          input.files = list.files;
        }
      } catch {
        no(S.type);
      } finally {
        button.disabled = false;
      }
    });
  }
  return { say, wrong };
}
export const formScript = () => `${SCRIPT_HEAD}(${bindSale.toString()})(document, window, (${bindForms.toString()})(document, window, ${checkField.toString()}, ${JSON.stringify(SAYS)}));\n(${bindSettle.toString()})(document, window);\n`;
