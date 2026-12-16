// Football XI: reads your real Google Analytics numbers for the owner dashboard.
//
// Deploy in Supabase > Edge Functions > Deploy a new function > Via editor, name it "ga-report",
// paste this file, and turn OFF "Verify JWT" (the function checks your dashboard key itself).
// It needs two secrets (Supabase > Edge Functions > Secrets):
//   GA_PROPERTY_ID  the number in Google Analytics > Admin > Property details
//   GA_SA_KEY       the whole JSON key file of a Google Cloud service account that has
//                   Viewer access to that Google Analytics property
// Nothing secret is ever sent to the browser: only the report numbers.

const GA = "https://analyticsdata.googleapis.com/v1beta/properties/";
const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, apikey, content-type, x-client-info",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const env = (k) => (globalThis.Deno ? Deno.env.get(k) : process.env[k]) || "";

function json(body, status = 200) {
  return new Response(JSON.stringify(body), { status, headers: { ...CORS, "Content-Type": "application/json" } });
}

// ---------- Google sign-in with the service account (signed JWT -> access token) ----------
let tok = { v: "", exp: 0 };
function b64url(buf) {
  const s = typeof buf === "string" ? btoa(buf) : btoa(String.fromCharCode(...new Uint8Array(buf)));
  return s.replace(/=+$/, "").replace(/\+/g, "-").replace(/\//g, "_");
}
async function accessToken(sa) {
  const now = Math.floor(Date.now() / 1000);
  if (tok.v && tok.exp > now + 60) return tok.v;
  const head = b64url(JSON.stringify({ alg: "RS256", typ: "JWT" }));
  const claim = b64url(JSON.stringify({
    iss: sa.client_email, scope: "https://www.googleapis.com/auth/analytics.readonly",
    aud: "https://oauth2.googleapis.com/token", iat: now, exp: now + 3600,
  }));
  const pem = String(sa.private_key || "").replace(/-----[^-]+-----/g, "").replace(/\s+/g, "");
  const der = Uint8Array.from(atob(pem), (c) => c.charCodeAt(0));
  const key = await crypto.subtle.importKey("pkcs8", der, { name: "RSASSA-PKCS1-v1_5", hash: "SHA-256" }, false, ["sign"]);
  const sig = await crypto.subtle.sign("RSASSA-PKCS1-v1_5", key, new TextEncoder().encode(head + "." + claim));
  const r = await fetch("https://oauth2.googleapis.com/token", {
    method: "POST",
    headers: { "Content-Type": "application/x-www-form-urlencoded" },
    body: "grant_type=" + encodeURIComponent("urn:ietf:params:oauth:grant-type:jwt-bearer") + "&assertion=" + head + "." + claim + "." + b64url(sig),
  });
  const j = await r.json();
  if (!r.ok) throw new Error("Google sign-in failed: " + (j.error_description || j.error || r.status));
  tok = { v: j.access_token, exp: now + (j.expires_in || 3600) };
  return tok.v;
}

// ---------- the dashboard key check (same key as the rest of the dashboard) ----------
async function isAdmin(key) {
  const url = env("SUPABASE_URL"), anon = env("SUPABASE_ANON_KEY");
  if (!url || !anon || !key) return false;
  const r = await fetch(url + "/rest/v1/rpc/is_admin", {
    method: "POST",
    headers: { apikey: anon, Authorization: "Bearer " + anon, "Content-Type": "application/json" },
    body: JSON.stringify({ admin_key: key }),
  });
  return r.ok && (await r.json()) === true;
}

// ---------- reports ----------
// Date ranges are whole days, like Google Analytics: today, the last 2 days, 7 days or 30 days,
// each compared with the same number of days before.
function ranges(hours) {
  const days = hours <= 24 ? 1 : hours <= 48 ? 2 : hours <= 168 ? 7 : hours <= 720 ? 30 : 90;
  return {
    days,
    now: { startDate: (days - 1) + "daysAgo", endDate: "today", name: "now" },
    before: { startDate: (2 * days - 1) + "daysAgo", endDate: days + "daysAgo", name: "before" },
  };
}
const M = (names) => names.map((name) => ({ name }));
const D = (names) => names.map((name) => ({ name }));
const TOTALS = ["activeUsers", "newUsers", "userEngagementDuration", "eventCount", "screenPageViews", "sessions", "engagedSessions", "bounceRate"];

function rowsOf(rep) {
  const dh = (rep.dimensionHeaders || []).map((h) => h.name), mh = (rep.metricHeaders || []).map((h) => h.name);
  return (rep.rows || []).map((r) => {
    const o = {};
    (r.dimensionValues || []).forEach((v, i) => { o[dh[i]] = v.value; });
    (r.metricValues || []).forEach((v, i) => { o[mh[i]] = Number(v.value); });
    return o;
  });
}
function totals(rep) {
  const out = { now: {}, before: {} };
  for (const r of rowsOf(rep)) {
    const k = r.dateRange === "before" ? "before" : "now";
    for (const m of TOTALS) out[k][m] = r[m] ?? 0;
    out[k].avgEngagementSec = r.activeUsers ? Math.round(r.userEngagementDuration / r.activeUsers) : 0;
    out[k].bounceRate = Math.round((r.bounceRate || 0) * 1000) / 10;
  }
  return out;
}

let cache = { at: 0, key: "", body: null };

async function report(hours) {
  const prop = env("GA_PROPERTY_ID").replace(/\D/g, "");
  const raw = env("GA_SA_KEY");
  if (!prop || !raw) return { setup: "missing_secrets" };
  const ck = prop + ":" + hours;
  if (cache.key === ck && Date.now() - cache.at < 60_000) return cache.body;

  const sa = JSON.parse(raw);
  const t = await accessToken(sa);
  const rg = ranges(hours), now = [rg.now], both = [rg.now, rg.before];
  const call = async (path, body) => {
    const r = await fetch(GA + prop + path, {
      method: "POST", headers: { Authorization: "Bearer " + t, "Content-Type": "application/json" }, body: JSON.stringify(body),
    });
    const j = await r.json();
    if (!r.ok) throw new Error("Google Analytics said: " + (j.error && j.error.message || r.status));
    return j;
  };
  const top = (dim, metric, limit) => ({
    dateRanges: now, dimensions: D([dim]), limit,
    metrics: M([metric, "activeUsers", "eventCount", "bounceRate"].filter((v, i, a) => a.indexOf(v) === i)),
    orderBys: [{ metric: { metricName: metric }, desc: true }],
  });

  const [batch, batch2, rt] = await Promise.all([
    call(":batchRunReports", { requests: [
      { dateRanges: both, metrics: M(TOTALS) },
      top("unifiedScreenClass", "screenPageViews", 25),
      { dateRanges: now, dimensions: D(["sessionSource", "sessionMedium"]), metrics: M(["activeUsers", "newUsers", "sessions", "engagedSessions", "userEngagementDuration"]), orderBys: [{ metric: { metricName: "activeUsers" }, desc: true }], limit: 15 },
      { dateRanges: now, dimensions: D(["country"]), metrics: M(["activeUsers", "newUsers", "sessions"]), orderBys: [{ metric: { metricName: "activeUsers" }, desc: true }], limit: 15 },
      { dateRanges: now, dimensions: D(["deviceCategory"]), metrics: M(["activeUsers", "sessions", "bounceRate"]), orderBys: [{ metric: { metricName: "activeUsers" }, desc: true }] },
    ] }),
    call(":batchRunReports", { requests: [
      { dateRanges: [{ startDate: Math.max(rg.days, 7) - 1 + "daysAgo", endDate: "today" }], dimensions: D(["date"]), metrics: M(["activeUsers", "screenPageViews", "eventCount"]), orderBys: [{ dimension: { dimensionName: "date" } }] },
      { dateRanges: now, dimensions: D(["eventName"]), metrics: M(["eventCount", "totalUsers"]), orderBys: [{ metric: { metricName: "eventCount" }, desc: true }], limit: 20 },
      { dateRanges: now, dimensions: D(["landingPagePlusQueryString"]), metrics: M(["sessions", "activeUsers", "bounceRate"]), orderBys: [{ metric: { metricName: "sessions" }, desc: true }], limit: 10 },
    ] }),
    call(":runRealtimeReport", { metrics: M(["activeUsers"]) }).catch(() => null),
  ]);
  const r = batch.reports, r2 = batch2.reports;
  const pct = (x) => Math.round((x || 0) * 1000) / 10;
  const body = {
    source: "google-analytics", property: prop, days: rg.days, fetched_at: new Date().toISOString(),
    realtime_users: rt ? Number(rt.rows?.[0]?.metricValues?.[0]?.value || 0) : null,
    totals: totals(r[0]),
    pages: rowsOf(r[1]).map((x) => ({ page: x.unifiedScreenClass, views: x.screenPageViews, active_users: x.activeUsers, event_count: x.eventCount, bounce_rate: pct(x.bounceRate) })),
    sources: rowsOf(r[2]).map((x) => ({ source: x.sessionSource + " / " + x.sessionMedium, active_users: x.activeUsers, new_users: x.newUsers, sessions: x.sessions, engaged_pct: x.sessions ? Math.round(1000 * x.engagedSessions / x.sessions) / 10 : 0, avg_engagement_sec: x.activeUsers ? Math.round(x.userEngagementDuration / x.activeUsers) : 0 })),
    countries: rowsOf(r[3]).map((x) => ({ country: x.country, active_users: x.activeUsers, new_users: x.newUsers, sessions: x.sessions })),
    devices: rowsOf(r[4]).map((x) => ({ device: x.deviceCategory, active_users: x.activeUsers, sessions: x.sessions, bounce_rate: pct(x.bounceRate) })),
    daily: rowsOf(r2[0]).map((x) => ({ t: x.date.slice(0, 4) + "-" + x.date.slice(4, 6) + "-" + x.date.slice(6, 8), users: x.activeUsers, views: x.screenPageViews, events: x.eventCount })),
    events: rowsOf(r2[1]).map((x) => ({ event: x.eventName, count: x.eventCount, users: x.totalUsers })),
    landing: rowsOf(r2[2]).map((x) => ({ page: x.landingPagePlusQueryString, sessions: x.sessions, active_users: x.activeUsers, bounce_rate: pct(x.bounceRate) })),
  };
  cache = { at: Date.now(), key: ck, body };
  return body;
}

export async function handler(req) {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  try {
    const b = await req.json().catch(() => ({}));
    if (!(await isAdmin(String(b.admin_key || req.headers.get("x-admin-key") || "")))) return json({ error: "not allowed" }, 401);
    return json(await report(Math.max(1, Math.min(2160, Number(b.hours) || 24))));
  } catch (e) {
    return json({ error: String(e && e.message || e) }, 500);
  }
}

if (globalThis.Deno) Deno.serve(handler);
