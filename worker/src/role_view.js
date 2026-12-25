// What a client may do in the web application (Owner order of 2026-12-25): every page is the same as the CPA's, and what the
// client cannot do is grey. This only draws the page: the database refuses every other tool to a client as well.
const ALLOWED = new Set(['/app/language', '/app/look', '/app/signout', '/app/ask', '/app/todo/answer', '/app/inbox/recheck', '/app/costs/area']);
export const clientMay = (path) => ALLOWED.has(path);

const CONTROL = /<(button|select|textarea|input)\b(?![^>]*\bdisabled\b)(?![^>]*\btype="hidden")/g;
const SCRIPTS = /<script type="module" src="\/app\/assets\/(?:settings|reset|confirm|attest)\.js"><\/script>/g;

// The finished page of a client: the controls of every form that is not the client's are disabled
export function forClient(html) {
  let grey = false;
  const out = html.replace(/<form\b[^>]*>[^]*?<\/form>/g, (form) => {
    const action = form.match(/^<form\b[^>]*\baction="([^"?#]*)/)?.[1];
    if (!action || !/^<form\b[^>]*\bmethod="post"/.test(form) || clientMay(action)) return form;
    grey = true;
    return form.replace(CONTROL, '<$1 disabled');
  }).replace(SCRIPTS, '');
  return grey ? `${out}<p class="hint grey">Grey buttons and fields are for the CPA.</p>` : out;
}
