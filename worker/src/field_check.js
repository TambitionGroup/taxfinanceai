// Field rule check for the R1a web views (FSD 1.0 FU-27 items 3 and 7; UI-017). It reads the same rule file as K3
// (field_rules.js, generated from proposals/rules/tfai_field_rules.json) and applies the same checks as
// tfai_field_valid, except that a reference is checked for its format only: K3 checks that the record exists.
// makeFieldCheck is self-contained: the settings view sends its source with the rule file to the browser
// (web.js, /app/assets/settings.js), so the page and the Worker run the same code on the same rules.
import { FIELD_RULES } from "./field_rules.js";

export function makeFieldCheck(RULES) {
  const AMOUNT = /^-?(0|[1-9][0-9]{0,11})(\.[0-9]{1,2})?$/;
  const INT = /^(0|[1-9][0-9]{0,9})$/;
  const DATE = /^[0-9]{4}-[0-9]{2}-[0-9]{2}$/;

  function rule(id) {
    return RULES.rules[id] || null;
  }

  // "today" for the "not after today" rules: the calendar day in Ontario, as K3's tfai_today()
  function torontoToday(now = new Date()) {
    const parts = new Intl.DateTimeFormat("en-CA", { timeZone: "America/Toronto", year: "numeric", month: "2-digit", day: "2-digit" })
      .formatToParts(now);
    const get = (t) => parts.find((p) => p.type === t).value;
    return `${get("year")}-${get("month")}-${get("day")}`;
  }

  function isoDate(v) {
    if (typeof v !== "string" || !DATE.test(v)) return false;
    const [y, m, d] = v.split("-").map(Number);
    if (y < 1 || m < 1 || m > 12 || d < 1) return false;
    return d <= new Date(Date.UTC(y, m, 0)).getUTCDate();
  }

  function scalar(v) {
    if (typeof v === "number" && Number.isFinite(v)) return String(v);
    if (typeof v === "string") return v;
    return null;
  }

  function cents(text) {
    // exact comparison of decimal strings with at most 2 decimals, as integer cents (BigInt: 12 digits + 2 fit)
    const neg = text.startsWith("-");
    const [i, f = ""] = (neg ? text.slice(1) : text).split(".");
    const c = BigInt(i) * 100n + BigInt((f + "00").slice(0, 2));
    return neg ? -c : c;
  }

  // true when value satisfies the rule's format, range or enumeration (presence and cross-field rules are separate)
  function valid(id, value, today = torontoToday()) {
    const s = rule(id);
    if (!s) throw new Error(`no field rule ${id}`);
    if (value === null || value === undefined) return false;
    switch (s.type) {
      case "bool":
        return typeof value === "boolean";
      case "confirm":
        return value === true;
      case "int": {
        const v = scalar(value);
        if (v === null || !INT.test(v)) return false;
        const n = Number(v);
        return n >= s.min && n <= s.max;
      }
      case "amount": {
        const v = scalar(value);
        if (v === null || !AMOUNT.test(v)) return false;
        if (v.startsWith("-") && !s.signed) return false;
        const c = cents(v);
        if (c > cents(s.max)) return false;
        if (s.min !== undefined) return s.min_exclusive ? c > cents(s.min) : c >= cents(s.min);
        return true;
      }
    }
    if (typeof value !== "string") return false;
    switch (s.type) {
      case "date":
        return isoDate(value) && !(s.not_after_today && value > today);
      case "enum":
        return s.values.includes(value);
      case "code":
        return new RegExp(s.pattern, "u").test(value) && (s.max === undefined || value.length <= s.max);
      case "text":
        return [...value].length <= s.max && new RegExp(s.pattern, "u").test(value) && !/^ | $|  /.test(value);
      case "ref":
        return new RegExp(s.pattern, "u").test(value);
      default:
        throw new Error(`field rule ${id} has unknown type ${s.type}`);
    }
  }

  // The message shown with a refusal: the rule's own message, prefixed with its ID (at most 120 characters, FU-27 item 3)
  function message(id) {
    const s = rule(id);
    return `${id}: ${s ? s.message : "invalid value"}`.slice(0, 120);
  }

  return { rule, torontoToday, isoDate, valid, message };
}

const CHECK = makeFieldCheck(FIELD_RULES);
export const { rule, torontoToday, valid, message } = CHECK;
