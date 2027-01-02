// The application on the user's own device (Owner order of 2026-12-25): installed from the browser on iPhone, iPad, Samsung and other
// Android devices and on a computer, with its own icon, and notifications when something new waits. This file: the manifest, the icons, the
// device's worker, the page "App and notifications" and its script. Nothing here holds company data.
import { ICONS_PNG } from './app_icons.js';
import { LANGS, textIn } from './lang.js';
import { icon } from './look.js';

const MANIFEST = { id: '/app/', name: 'TaxFinanceAI', short_name: 'TaxFinanceAI', description: 'Company finance and tax workbench',
  start_url: '/app/', scope: '/app/', display: 'standalone', background_color: '#062c44', theme_color: '#062c44', lang: 'en', dir: 'ltr', categories: ['business', 'finance'],
  icons: [{ src: '/app/assets/icon-192.png', sizes: '192x192', type: 'image/png', purpose: 'any' }, { src: '/app/assets/icon-512.png', sizes: '512x512', type: 'image/png', purpose: 'any' },
    { src: '/app/assets/icon-maskable-512.png', sizes: '512x512', type: 'image/png', purpose: 'maskable' }] };

// The device's worker. It keeps nothing and answers no page request; it shows the one sentence, and opens the application at a tap
function deviceWorker(scope, words, code) {
  scope.addEventListener('install', () => scope.skipWaiting());
  scope.addEventListener('activate', (e) => e.waitUntil(scope.clients.claim()));
  scope.addEventListener('push', (e) => e.waitUntil(scope.registration.showNotification('TaxFinanceAI',
    { body: words, lang: code, tag: 'tfai', icon: '/app/assets/icon-192.png', badge: '/app/assets/badge-96.png' })));
  scope.addEventListener('notificationclick', (e) => {
    e.notification.close();
    e.waitUntil(scope.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((all) => {
      const open = all.find((c) => new URL(c.url).pathname.startsWith('/app/'));
      return open ? open.focus() : scope.clients.openWindow('/app/');
    }));
  });
}
export const NEWS = 'You have new to-dos in TaxFinanceAI.';

const ASSET = /^\/app\/assets\/(icon-192|icon-512|icon-maskable-512|apple-touch-icon|badge-96)\.png$/;
export function deviceAsset(path, lang) {
  const send = (body, type, cache = 'no-cache') => new Response(body, { status: 200, headers: { 'content-type': type, 'cache-control': cache, 'x-content-type-options': 'nosniff' } });
  const m = path.match(ASSET);
  if (m) return send(Uint8Array.from(atob(ICONS_PNG[m[1]]), (c) => c.charCodeAt(0)), 'image/png', 'public, max-age=86400');
  if (path === '/app/manifest.webmanifest') return send(JSON.stringify(MANIFEST), 'application/manifest+json');
  if (path === '/app/sw.js') return send(`const __name = (f) => f;\n(${deviceWorker.toString()})(self, ${JSON.stringify(textIn(NEWS, lang))}, ${JSON.stringify(LANGS[lang][1])});\n`, 'text/javascript; charset=utf-8');
  if (path === '/app/assets/device.js') return send(`const __name = (f) => f;\n(${devicePage.toString()})(document, window, navigator);\n`, 'text/javascript; charset=utf-8', 'no-store');
  return null;
}

const STATES = { working: 'One moment.', on: 'Notifications are on for this device.', off: 'Notifications are off for this device.',
  denied: 'Notifications are blocked for this site. Allow them in the settings of the browser or of the device, then open this page again.',
  install: 'On iPhone and iPad, install the app first, open it from the Home Screen and return to this page.',
  none: 'This browser does not support notifications. Use a current version of Chrome, Edge, Samsung Internet, Firefox or Safari.',
  failed: 'The change was not saved. Please try again.' };
export const deviceLabels = () => [...Object.values(STATES), NEWS, ...GUIDES.flatMap(([t, steps]) => [t, ...steps])];

const GUIDES = [
  ['iPhone and iPad', ['Open TaxFinanceAI in Safari.', 'Tap the Share button, then “Add to Home Screen”.', 'Tap “Add”. The icon appears on the Home Screen.']],
  ['Samsung and other Android devices', ['Open TaxFinanceAI in Chrome or Samsung Internet.', 'Open the menu of the browser and tap “Install app” or “Add to Home screen”.', 'Confirm. The icon appears on the Home screen.']],
  ['Windows or Mac computer', ['Open TaxFinanceAI in Chrome or Edge.', 'Select the install icon at the right end of the address bar.', 'Confirm. In Safari on a Mac, choose “Add to Dock” from the File menu.']]];

export function deviceHtml(publicKey, csrf) {
  const words = Object.entries(STATES).map(([k, t]) => `<span data-say="${k}" hidden>${t}</span>`).join('');
  return `<section><h2>Install the app</h2><p>TaxFinanceAI can be installed on phones, tablets and computers. It opens in its own window from its own icon.</p>`
    + `<p id="install" hidden><button type="button">${icon('save')}Install on this device</button></p>`
    + GUIDES.map(([t, steps]) => `<details><summary>${t}</summary><ol>${steps.map((s) => `<li>${s}</li>`).join('')}</ol></details>`).join('')
    + `</section><section><h2>Notifications</h2><p>This device shows a notification when a new to-do is waiting. The notification contains no company name, file name or amount.</p>`
    + (publicKey ? `<div id="notify" data-key="${publicKey}" data-csrf="${csrf}"><p role="status">${words}</p><p class="row"><button type="button" data-do="on" hidden>${icon('later')}Turn on notifications</button> `
      + `<button type="button" class="quiet" data-do="off" hidden>${icon('no')}Turn off notifications</button></p></div>` : '<p>Notifications are not set up for this installation yet.</p>')
    + '<p class="hint">Each device has its own setting. Reminders by e-mail are independent of it.</p></section><script type="module" src="/app/assets/device.js"></script>';
}

function devicePage(document, window, navigator) {
  const $ = (q) => document.querySelector(q);
  // Chrome, Edge and Samsung Internet offer the installation themselves; the button hands their offer on
  const install = $('#install');
  let offer = null;
  window.addEventListener('beforeinstallprompt', (e) => {
    e.preventDefault();
    offer = e;
    install.hidden = false;
  });
  install.querySelector('button').addEventListener('click', async () => {
    if (!offer) return;
    offer.prompt();
    await offer.userChoice;
    offer = null;
    install.hidden = true;
  });

  const box = $('#notify');
  if (!box) return;
  const button = (k) => box.querySelector(`[data-do="${k}"]`);
  const say = (state, on, off) => {
    box.querySelectorAll('[data-say]').forEach((x) => { x.hidden = x.dataset.say !== state; });
    button('on').hidden = !on;
    button('off').hidden = !off;
  };
  const standalone = window.matchMedia('(display-mode: standalone)').matches || navigator.standalone === true;
  if (!('serviceWorker' in navigator) || !('PushManager' in window) || !('Notification' in window)) {
    // an iPhone or iPad gives a web page these functions only in the installed app
    say('standalone' in navigator && !standalone ? 'install' : 'none');
    return;
  }
  const key = Uint8Array.from(atob(box.dataset.key.replace(/-/g, '+').replace(/_/g, '/')), (c) => c.charCodeAt(0));
  const save = async (endpoint, on) => {
    const res = await window.fetch('/app/device/notify', { method: 'POST', body: new URLSearchParams({ csrf: box.dataset.csrf, endpoint, on: String(on) }) });
    if (!res.ok) throw new Error('refused');
  };
  const run = (work) => async () => {
    say('working');
    try {
      await work();
    } catch {
      say(window.Notification.permission === 'denied' ? 'denied' : 'failed', true);
    }
  };
  // the language of the page is the language of the sentence
  const registered = async () => {
    await navigator.serviceWorker.register(`/app/sw.js?lang=${document.documentElement.lang}`, { scope: '/app/' });
    return navigator.serviceWorker.ready;
  };
  const sameKey = (s) => {
    const k = s.options && s.options.applicationServerKey ? new Uint8Array(s.options.applicationServerKey) : null;
    return !k || (k.length === key.length && k.every((b, i) => b === key[i]));
  };
  button('on').addEventListener('click', run(async () => {
    if (await window.Notification.requestPermission() !== 'granted') {
      say(window.Notification.permission === 'denied' ? 'denied' : 'off', window.Notification.permission !== 'denied');
      return;
    }
    const reg = await registered();
    let sub = await reg.pushManager.getSubscription();
    if (sub && !sameKey(sub)) {
      await sub.unsubscribe();
      sub = null;
    }
    sub = sub || await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: key });
    await save(sub.endpoint, true);
    say('on', false, true);
  }));
  button('off').addEventListener('click', run(async () => {
    const reg = await registered();
    const sub = await reg.pushManager.getSubscription();
    if (sub) {
      await save(sub.endpoint, false);
      await sub.unsubscribe();
    }
    say('off', true);
  }));
  // the state of this device; an address that is still good is confirmed, so that it belongs to the user who is signed in now
  run(async () => {
    if (window.Notification.permission === 'denied') {
      say('denied');
      return;
    }
    const old = await navigator.serviceWorker.getRegistration('/app/');
    const sub = old ? await old.pushManager.getSubscription() : null;
    if (!sub || window.Notification.permission !== 'granted' || !sameKey(sub)) {
      say('off', true);
      return;
    }
    await registered();
    await save(sub.endpoint, true);
    say('on', false, true);
  })();
}
