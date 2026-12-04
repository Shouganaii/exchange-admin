// Exchange Admin: shared interface for the browser version (App/Server.ps1) and the
// Windows app (Windows/, a WebView2 window that talks to the same engine over pipes).
//
// Security notes (see App/SECURITY.md):
//  - Browser version: the API token arrives in the URL fragment (never sent over the
//    network), is kept in sessionStorage only, and is sent as a header on every call.
//  - Windows app: there is no network API at all. Requests go to the app through
//    WebView2's message channel, and the app relays an allowlist of commands to the engine.
//  - All DOM is built with textContent / createElement. Directory data (display names,
//    messages) is never parsed as HTML, so it can't inject script.
//  - The page's Content-Security-Policy forbids inline script and third-party origins.
"use strict";

(() => {
  // ════════════════════════════════════════════════════════════
  // State
  // ════════════════════════════════════════════════════════════
  const NATIVE = !!(window.chrome && window.chrome.webview);
  const S = {
    token: null,
    ops: [],
    byId: {},
    status: { connected: false },
    signingIn: false,
    lookups: {},
    view: null,
    running: false,
    ent: { plan: NATIVE ? "free" : "dev" },
    showAdvanced: store("xa-adv") === "1",
    pins: (store("xa-pins") || "dl-add-members,dl-remove-members,user-memberships,offboard").split(",").filter(Boolean),
  };

  const CATEGORY_ORDER = ["Distribution groups", "Microsoft 365 groups", "Mailbox access", "Calendars", "Mailboxes", "Mail troubleshooting", "Contacts", "People & offboarding", "Advanced management"];
  const CATEGORY = {
    "Distribution groups":  { icon: "users", hue: "#2F6FB0", blurb: "Email lists that deliver one message to many people." },
    "Microsoft 365 groups": { icon: "grid", hue: "#5B5FC7", blurb: "The groups behind Teams: shared inbox, calendar, files and Planner." },
    "Mailbox access":       { icon: "key", hue: "#C27C0E", blurb: "Let people open, send as, or send on behalf of another mailbox." },
    "Calendars":            { icon: "calendar", hue: "#D14B3D", blurb: "Share calendars and control what everyone can see." },
    "Mailboxes":            { icon: "inbox", hue: "#1F8A8A", blurb: "Shared mailboxes, forwarding, automatic replies and addresses." },
    "Mail troubleshooting": { icon: "trace", hue: "#E06A2C", blurb: "Find lost email, risky rules, full mailboxes and quarantined mail." },
    "Contacts":             { icon: "contact", hue: "#3E9B5F", blurb: "Outside people who appear in your address book." },
    "People & offboarding": { icon: "door", hue: "#8A55B8", blurb: "Look someone up, see their groups, and offboard leavers." },
    "Advanced management":  { icon: "shield", hue: "#4A5568", blurb: "Security checks, deleted mailboxes, holds and group health." },
  };
  const hueOf = (cat) => (CATEGORY[cat] || {}).hue || "#2F6FB0";
  const MAX_PAIRS = 5000;

  function store(key, value) {
    try {
      if (value === undefined) return localStorage.getItem(key);
      localStorage.setItem(key, value);
    } catch { /* storage unavailable: settings last for this session only */ }
    return null;
  }

  // ════════════════════════════════════════════════════════════
  // DOM helpers (no innerHTML anywhere)
  // ════════════════════════════════════════════════════════════
  const $ = (sel, root = document) => root.querySelector(sel);

  function el(tag, props, ...kids) {
    const n = document.createElement(tag);
    for (const [k, v] of Object.entries(props || {})) {
      if (v == null || v === false) continue;
      if (k === "class") n.className = v;
      else if (k === "text") n.textContent = v;
      else if (k === "hue") n.style.setProperty("--hue", v);          // CSSOM, allowed by the CSP
      else if (k.startsWith("on") && typeof v === "function") n.addEventListener(k.slice(2), v);
      else if (k === "value") n.value = v;
      else if (k === "checked") n.checked = !!v;
      else n.setAttribute(k, v === true ? "" : String(v));
    }
    append(n, kids);
    return n;
  }
  function append(n, ...kids) {
    for (const c of kids.flat(Infinity)) {
      if (c == null || c === false) continue;
      n.append(c instanceof Node ? c : document.createTextNode(String(c)));
    }
    return n;
  }
  function clear(n) { while (n.firstChild) n.removeChild(n.firstChild); return n; }

  const ICONS = {
    home: ["M3 11l9-8 9 8v9a1 1 0 0 1-1 1h-5v-6H9v6H4a1 1 0 0 1-1-1z"],
    clock: ["M21 12a9 9 0 1 1-18 0a9 9 0 1 1 18 0", "M12 7v5l3 3"],
    "user-plus": ["M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2", "M13 7a4 4 0 1 1-8 0a4 4 0 1 1 8 0", "M19 8v6M22 11h-6"],
    "user-minus": ["M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2", "M13 7a4 4 0 1 1-8 0a4 4 0 1 1 8 0", "M22 11h-6"],
    users: ["M17 21v-2a4 4 0 0 0-4-4H5a4 4 0 0 0-4 4v2", "M13 7a4 4 0 1 1-8 0a4 4 0 1 1 8 0", "M23 21v-2a4 4 0 0 0-3-3.87M16 3.13a4 4 0 0 1 0 7.75"],
    list: ["M8 6h13M8 12h13M8 18h13M3 6h.01M3 12h.01M3 18h.01"],
    "plus-square": ["M5 3h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V5a2 2 0 0 1 2-2z", "M12 8v8M8 12h8"],
    shield: ["M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"],
    "shield-check": ["M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z", "M9 12l2 2 4-4"],
    globe: ["M21 12a9 9 0 1 1-18 0a9 9 0 1 1 18 0", "M3 12h18", "M12 3a14 14 0 0 1 0 18a14 14 0 0 1 0-18"],
    trash: ["M3 6h18", "M8 6V4h8v2", "M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6"],
    key: ["M15 7a3 3 0 1 1 0 .01", "M21 2l-9.6 9.6", "M7.5 21a5.5 5.5 0 1 1 0-11a5.5 5.5 0 1 1 0 11", "M15.5 7.5l3 3L22 7l-3-3"],
    "key-off": ["M21 2l-9.6 9.6", "M7.5 21a5.5 5.5 0 1 1 0-11a5.5 5.5 0 1 1 0 11", "M15.5 7.5l3 3L22 7l-3-3", "M2 2l20 20"],
    search: ["M19 11a8 8 0 1 1-16 0a8 8 0 1 1 16 0", "M21 21l-4.35-4.35"],
    calendar: ["M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z", "M16 2v4M8 2v4M3 10h18"],
    "calendar-plus": ["M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z", "M16 2v4M8 2v4M3 10h18", "M12 13v6M9 16h6"],
    "calendar-minus": ["M5 4h14a2 2 0 0 1 2 2v14a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2V6a2 2 0 0 1 2-2z", "M16 2v4M8 2v4M3 10h18", "M9 16h6"],
    inbox: ["M22 12h-6l-2 3h-4l-2-3H2", "M5.45 5.11L2 12v6a2 2 0 0 0 2 2h16a2 2 0 0 0 2-2v-6l-3.45-6.89A2 2 0 0 0 16.76 4H7.24a2 2 0 0 0-1.79 1.11z"],
    repeat: ["M17 1l4 4-4 4", "M3 11V9a4 4 0 0 1 4-4h14", "M7 23l-4-4 4-4", "M21 13v2a4 4 0 0 1-4 4H3"],
    forward: ["M15 17l5-5-5-5", "M4 18v-2a4 4 0 0 1 4-4h12"],
    message: ["M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"],
    at: ["M16 12a4 4 0 1 1-8 0a4 4 0 1 1 8 0", "M16 8v5a3 3 0 0 0 6 0v-1a10 10 0 1 0-3.92 7.94"],
    eye: ["M1 12s4-8 11-8 11 8 11 8-4 8-11 8-11-8-11-8z", "M15 12a3 3 0 1 1-6 0a3 3 0 1 1 6 0"],
    contact: ["M3 5h18v14H3z", "M11 10a2 2 0 1 1-4 0a2 2 0 1 1 4 0", "M5.5 16a3.5 3.5 0 0 1 7 0", "M15 9h3M15 13h3"],
    id: ["M3 5h18v14H3z", "M11 10a2 2 0 1 1-4 0a2 2 0 1 1 4 0", "M5.5 16a3.5 3.5 0 0 1 7 0", "M15 9h3M15 13h3"],
    door: ["M3 21h18", "M6 21V4a1 1 0 0 1 1-1h10a1 1 0 0 1 1 1v17", "M14 12h.01"],
    grid: ["M3 3h7v7H3zM14 3h7v7h-7zM14 14h7v7h-7zM3 14h7v7H3z"],
    lock: ["M5 11h14v10H5z", "M8 11V7a4 4 0 0 1 8 0v4"],
    "lock-open": ["M5 11h14v10H5z", "M8 11V7a4 4 0 0 1 7.5-2"],
    file: ["M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z", "M14 2v6h6"],
    trace: ["M22 2L11 13", "M22 2l-7 20-4-9-9-4z"],
    gauge: ["M21 12a9 9 0 1 1-9-9v9z", "M21 12a9 9 0 0 0-9-9"],
    rules: ["M3 6h18", "M6 12h12", "M10 18h4"],
    recover: ["M3 12a9 9 0 1 0 3-6.7", "M3 4v5h5"],
    quarantine: ["M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z", "M12 8v4M12 16h.01"],
    devices: ["M7 2h10a2 2 0 0 1 2 2v16a2 2 0 0 1-2 2H7a2 2 0 0 1-2-2V4a2 2 0 0 1 2-2z", "M11 18h2"],
    "alert-user": ["M16 21v-2a4 4 0 0 0-4-4H6a4 4 0 0 0-4 4v2", "M13 7a4 4 0 1 1-8 0a4 4 0 1 1 8 0", "M20 8v4M20 16h.01"],
    undelete: ["M3 6h18", "M19 6l-1 14a2 2 0 0 1-2 2H8a2 2 0 0 1-2-2L5 6", "M9 14l2-2 2 2M11 12v5"],
    hold: ["M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z", "M9.5 11h5v4h-5z", "M10.5 11V9.5a1.5 1.5 0 0 1 3 0V11"],
    health: ["M22 12h-4l-3 9L9 3l-3 9H2"],
    check: ["M20 6L9 17l-5-5"],
    x: ["M18 6L6 18M6 6l12 12"],
    alert: ["M10.3 3.9L1.8 18a2 2 0 0 0 1.7 3h17a2 2 0 0 0 1.7-3L13.7 3.9a2 2 0 0 0-3.4 0z", "M12 9v4M12 17h.01"],
    info: ["M21 12a9 9 0 1 1-18 0a9 9 0 1 1 18 0", "M12 16v-4M12 8h.01"],
    minus: ["M5 12h14"],
    sparkle: ["M12 3l1.9 5.6L19.5 10l-5.6 1.9L12 17.5l-1.9-5.6L4.5 10l5.6-1.4z", "M19 15l.8 2.2L22 18l-2.2.8L19 21l-.8-2.2L16 18l2.2-.8z"],
    pin: ["M12 17v5", "M9 4h6l-1 5 3 3v2H7v-2l3-3z"],
    cart: ["M3 3h2l2.4 12.2a2 2 0 0 0 2 1.6h8.7a2 2 0 0 0 2-1.6L22 7H6", "M10 21h.01M18 21h.01"],
    book: ["M4 19.5A2.5 2.5 0 0 1 6.5 17H20V3H6.5A2.5 2.5 0 0 0 4 5.5z", "M4 19.5V21h16"],
    seal: ["M12 2l2.4 2.1 3.2-.4.9 3.1 2.8 1.6-1.2 3 1.2 3-2.8 1.6-.9 3.1-3.2-.4L12 22l-2.4-2.1-3.2.4-.9-3.1-2.8-1.6 1.2-3-1.2-3 2.8-1.6.9-3.1 3.2.4z", "M8.5 12l2.5 2.5 4.5-5"],
    "chevron-up": ["M18 15l-6-6-6 6"],
  };
  function icon(name) {
    const NS = "http://www.w3.org/2000/svg";
    const svg = document.createElementNS(NS, "svg");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("fill", "none");
    svg.setAttribute("stroke", "currentColor");
    svg.setAttribute("stroke-width", "1.8");
    svg.setAttribute("stroke-linecap", "round");
    svg.setAttribute("stroke-linejoin", "round");
    svg.setAttribute("aria-hidden", "true");
    for (const d of ICONS[name] || ICONS.list) {
      const p = document.createElementNS(NS, "path");
      p.setAttribute("d", d);
      svg.append(p);
    }
    return svg;
  }
  const ico = (name) => el("span", { class: "ico" }, icon(name));
  const tileIco = (name, hue, lg = false) => el("span", { class: `tile-ico${lg ? " lg" : ""}`, hue }, icon(name));
  const proTag = () => el("span", { class: "pro-tag", title: "Part of Exchange Admin Pro" }, icon("lock"), "PRO");

  /** Animates a number up from 0 (skipped when reduced motion is on). */
  function countUp(node, target) {
    const n = Number(target) || 0;
    if (matchMedia("(prefers-reduced-motion: reduce)").matches || n < 2) { node.textContent = String(n); return node; }
    const start = performance.now(), dur = 700;
    const step = (now) => {
      const p = Math.min(1, (now - start) / dur);
      node.textContent = String(Math.round(n * (1 - Math.pow(1 - p, 3))));
      if (p < 1) requestAnimationFrame(step);
    };
    requestAnimationFrame(step);
    return node;
  }

  // ════════════════════════════════════════════════════════════
  // Status colours (mirror of Shared/ExchangeAdmin.psm1)
  // ════════════════════════════════════════════════════════════
  const FAMILIES = {
    green: ["Added", "Removed", "Granted", "Updated", "Success", "ContactCreated", "Exported", "Created", "Deleted", "Converted", "Hidden", "Shown", "Clear", "Released", "Restored", "Enabled", "Disabled", "Delivered"],
    blue: ["Unchanged", "AlreadyMember", "AlreadyHasAccess", "AlreadyExists", "Member", "Owner", "Found", "Info", "Pending", "Expanded", "Queued", "InProgress"],
    gray: ["Skipped", "NotMember", "NoAccess", "NotFound", "Empty"],
    amber: ["StillHasAccess", "GroupNotFound", "CalendarNotFound", "MailboxNotFound", "UserNotFound", "InvalidEmail", "NoTarget", "Warning", "Quarantined", "FilteredAsSpam", "NearlyFull", "Full", "Risky"],
    red: ["Failed", "Error", "CreateFailed", "NotAllowed"],
  };
  const FAMILY_ICON = { green: "check", blue: "info", gray: "minus", amber: "alert", red: "x", violet: "sparkle" };
  function family(status) {
    if (/^Would/.test(status)) return "violet";
    for (const [f, list] of Object.entries(FAMILIES)) if (list.includes(status)) return f;
    return "gray";
  }
  const pretty = (s) => String(s).replace(/([a-z])([A-Z])/g, "$1 $2");
  const statusChip = (s) => el("span", { class: `status f-${family(s)}`, text: pretty(s) });

  // ════════════════════════════════════════════════════════════
  // Transport: WebView2 message channel (Windows app) or the local HTTP API (browser)
  // ════════════════════════════════════════════════════════════
  const Bridge = NATIVE ? (() => {
    let next = 1;
    const pending = new Map(), streams = new Map(), notices = [];
    window.chrome.webview.addEventListener("message", (e) => {
      const m = e.data;
      if (!m || typeof m !== "object") return;
      if (m.event) {
        if (!m.id) notices.forEach((h) => h(m.event));
        else { const s = streams.get(m.id); if (s) s(m.event); }
        return;
      }
      const p = pending.get(m.id);
      if (!p) return;
      pending.delete(m.id); streams.delete(m.id);
      if (m.ok) p.resolve(m.data); else p.reject(new Error(m.error || "The request failed"));
    });
    return {
      call(cmd, args = {}, onEvent) {
        const id = next++;
        if (onEvent) streams.set(id, onEvent);
        return new Promise((resolve, reject) => {
          pending.set(id, { resolve, reject });
          window.chrome.webview.postMessage({ id, cmd, args });
        });
      },
      onNotice(h) { notices.push(h); },
    };
  })() : null;

  function readToken() {
    if (NATIVE) return "native";
    const m = location.hash.match(/[#&]t=([a-f0-9]{64})/);
    if (m) {
      try { sessionStorage.setItem("xa-token", m[1]); } catch { /* private mode: keep in memory */ }
      history.replaceState(null, "", location.pathname + "#/");
      return m[1];
    }
    try { return sessionStorage.getItem("xa-token"); } catch { return null; }
  }

  async function api(path, body) {
    if (NATIVE) {
      const u = new URL(path, "https://app.invalid/");
      const args = body !== undefined ? body : Object.fromEntries(u.searchParams);
      return Bridge.call(u.pathname.replace(/^\/api\//, ""), args);
    }
    const opts = { method: body === undefined ? "GET" : "POST", headers: { "X-Admin-Token": S.token || "" }, cache: "no-store" };
    if (body !== undefined) {
      opts.headers["Content-Type"] = "application/json";
      opts.body = JSON.stringify(body);
    }
    const res = await fetch(path, opts);
    let data = null;
    try { data = await res.json(); } catch { /* empty body */ }
    if (res.status === 401) { showExpired(); throw new Error("Session expired"); }
    if (!res.ok) throw new Error((data && data.error) || `${res.status} ${res.statusText}`);
    return data;
  }

  // ════════════════════════════════════════════════════════════
  // Free + Pro (Windows app; the browser version is the developer build, all unlocked)
  // ════════════════════════════════════════════════════════════
  const hasPro = () => ["trial", "pro", "dev"].includes(S.ent.plan);
  const isLocked = (op) => !!op.Pro && !hasPro();
  const PRO_FEATURES = [
    ["trace", "Mail troubleshooting", "Message trace, mailbox size & archive, risky inbox rules, recover deleted email, quarantine, email apps & devices"],
    ["shield", "Advanced management", "Compromised account check with fixes, deleted mailbox restore, litigation hold, group health"],
    ["file", "Excel reports", "Save any result as a formatted Excel workbook"],
  ];

  async function refreshEntitlement() {
    if (!NATIVE) return;
    try { S.ent = await Bridge.call("license-status"); } catch { /* keep the last known */ }
    renderPlan();
  }

  function requirePro(action) { if (hasPro()) action(); else showUpgrade(); }

  async function startTrial() {
    try {
      S.ent = await Bridge.call("trial-start");
      toast(`Pro trial started: every tool is unlocked for ${S.ent.trialDays || 14} days.`);
      renderPlan(); renderNav(); route();
    } catch (e) { toast(e.message, "error"); }
  }

  function renderPlan() {
    const box = clear($("#planBox"));
    const e = S.ent;
    const titles = { free: "Free plan", trialEnded: "Free plan", trial: `Pro trial · ${e.daysLeft} day${e.daysLeft === 1 ? "" : "s"} left`,
      pro: `Exchange Admin ${e.planName || "Pro"}`, expired: "Pro expired", dev: "Developer build" };
    const details = { free: `Try Pro free for ${e.trialDays || 14} days`, trialEnded: `Trial ended · Pro from ${(e.prices || {}).pro || "$49"}/year`,
      trial: "All Pro tools unlocked", pro: `Licensed to ${e.name || ""}`, expired: `Ended ${e.expires || ""} · renew to keep Pro`, dev: "All tools unlocked" };
    append(box, el("button", { class: "plan", type: "button", onclick: NATIVE ? showUpgrade : null },
      icon(hasPro() ? "seal" : "sparkle"),
      el("span", {}, el("b", { text: titles[e.plan] || "Free plan" }), el("small", { text: details[e.plan] || "" })),
      NATIVE && (!hasPro() || e.plan === "trial") ? el("span", { class: "up", text: "Upgrade" }) : null));
  }

  function showUpgrade() {
    if (!NATIVE) return;
    const e = S.ent, prices = e.prices || {};
    const keyInput = el("input", { class: "input", placeholder: "XA1.…", autocomplete: "off", spellcheck: "false", "aria-label": "License key" });
    const err = el("div", { class: "help" });
    const status = { free: "The everyday tools are free. Pro adds troubleshooting and power tools.", trial: `Your trial has ${e.daysLeft} day(s) left.`,
      trialEnded: "Your trial has ended. Your free tools keep working.", pro: "Thank you for supporting Exchange Admin.",
      expired: `Your license ended on ${e.expires}. Renew to unlock Pro again.` }[e.plan] || "";
    const licensed = e.plan === "pro";

    const body = el("div", {},
      el("div", { class: "card-head" }, el("div", { class: "actions" }, tileIco("sparkle", "#F0A32A", true),
        el("div", {}, el("h2", { text: "Exchange Admin Pro" }), el("div", { class: "card-sub", text: status })))),
      PRO_FEATURES.map(([i, t, d]) => el("div", { class: "feature" }, icon(i), el("div", {}, el("b", { text: t }), el("span", { text: d })))),
      el("p", { class: "help", text: "Groups, Microsoft 365 groups, mailbox and calendar access, mailboxes, contacts, offboarding, the activity log and CSV export are free, with no time limit." }),
      el("div", { class: "price-row" },
        el("div", { class: "price" }, el("b", { text: "Pro" }), el("div", { class: "amt", text: prices.pro || "$49" }), el("small", { text: prices.proPeriod || "per admin, per year" })),
        el("div", { class: "price" }, el("b", { text: "Pro Team" }), el("div", { class: "amt", text: prices.team || "$149" }), el("small", { text: prices.teamPeriod || "per year, up to 5 admins" }))),
      licensed
        ? el("div", { class: "banner info" }, icon("seal"), el("div", { class: "grow" }, el("b", { text: `Licensed to ${e.name}` }),
            el("small", { text: `${e.planName} · ${e.seats} admin(s) · ${e.email} · renews ${e.expires}` })),
            el("button", { class: "btn small ghost", type: "button", text: "Remove…", onclick: async () => {
              if (!confirm("Remove the license from this computer? Pro tools lock until a key is entered again.")) return;
              S.ent = await Bridge.call("license-remove"); closeModal(); renderPlan(); renderNav(); route();
            } }))
        : el("div", { class: "field" }, el("label", { text: "Have a license key?" }),
            el("div", { class: "actions" }, keyInput, el("button", { class: "btn", type: "button", text: "Activate", onclick: async () => {
              try {
                S.ent = await Bridge.call("license-activate", { key: keyInput.value.trim() });
                closeModal(); toast(`Pro unlocked. Licensed to ${S.ent.name}.`); renderPlan(); renderNav(); route();
              } catch (x) { err.textContent = x.message; err.style.color = "var(--danger)"; }
            } })), err,
            el("div", { class: "help", text: "Keys are checked on this computer. Nothing is sent anywhere." })));
    keyInput.style.flex = "1";

    const actions = [
      e.plan === "free" ? el("button", { class: "btn", type: "button", text: `Start ${e.trialDays || 14}-day free trial`, onclick: () => { closeModal(); startTrial(); } }) : null,
      el("span", { class: "topbar-spacer" }),
      el("button", { class: "btn ghost", type: "button", text: "Close", onclick: closeModal }),
      licensed ? null : el("button", { class: "btn pro", type: "button", onclick: () => Bridge.call("open-purchase").catch((x) => toast(x.message, "error")) }, icon("cart"), "Buy Pro"),
    ];
    openPanel(body, actions, true);
  }

  // ════════════════════════════════════════════════════════════
  // Toasts & modal
  // ════════════════════════════════════════════════════════════
  function toast(message, kind = "", action) {
    const t = el("div", { class: `toast ${kind}` }, el("span", { text: message }));
    if (action) append(t, el("a", { role: "button", tabindex: "0", text: action.label, onclick: action.run }));
    $("#toasts").append(t);
    setTimeout(() => t.remove(), kind === "error" ? 9000 : 6000);
  }

  let closeModal = () => { $("#modal").hidden = true; };

  /** A free-form panel in the modal (upgrade), with its own action buttons. */
  function openPanel(body, actions, wide) {
    const back = $("#modal");
    $("#modalTitle").textContent = "";
    $("#modalTitle").hidden = true;
    clear($("#modalBody")).append(body);
    const bar = $("#modalActions");
    const saved = [...bar.childNodes];
    clear(bar); append(bar, actions);
    back.querySelector(".modal").classList.toggle("wide", !!wide);
    const onKey = (e) => { if (e.key === "Escape") closeModal(); };
    closeModal = () => {
      back.hidden = true; clear(bar); append(bar, saved); $("#modalTitle").hidden = false;
      back.querySelector(".modal").classList.remove("wide");
      document.removeEventListener("keydown", onKey);
      closeModal = () => { back.hidden = true; };
    };
    document.addEventListener("keydown", onKey);
    back.hidden = false;
  }

  function modal({ title, body, ok = "Continue", danger = false, confirmWord = null }) {
    return new Promise((resolve) => {
      const back = $("#modal");
      $("#modalTitle").textContent = title;
      const content = clear($("#modalBody"));
      append(content, [body]);
      const okBtn = $("#modalOk");
      okBtn.textContent = ok;
      okBtn.className = `btn ${danger ? "danger" : "primary"}`;
      okBtn.disabled = false;
      let input = null;
      if (confirmWord) {
        input = el("input", { class: "input", autocomplete: "off", "aria-label": `Type ${confirmWord} to confirm`, placeholder: `Type ${confirmWord}` });
        append(content, [el("p", {}, "Type ", el("strong", { text: confirmWord }), " to confirm."), input]);
        okBtn.disabled = true;
        input.addEventListener("input", () => { okBtn.disabled = input.value.trim() !== confirmWord; });
      }
      const done = (v) => {
        back.hidden = true;
        okBtn.onclick = null; $("#modalCancel").onclick = null; document.removeEventListener("keydown", onKey);
        resolve(v);
      };
      const onKey = (e) => {
        if (e.key === "Escape") done(false);
        if (e.key === "Enter" && !okBtn.disabled && document.activeElement !== $("#modalCancel")) done(true);
      };
      okBtn.onclick = () => done(true);
      $("#modalCancel").onclick = () => done(false);
      document.addEventListener("keydown", onKey);
      back.hidden = false;
      (input || okBtn).focus();
    });
  }

  function showExpired() {
    const main = clear($("#main"));
    append(main, el("div", { class: "stopped" },
      el("h1", { text: "Session ended" }),
      el("p", { class: "lead", text: "This browser tab no longer has access to the Exchange Admin app. Open the app again from its launcher to start a new secure session." })));
  }

  // ════════════════════════════════════════════════════════════
  // Connection
  // ════════════════════════════════════════════════════════════
  async function refreshStatus() {
    try {
      const wasConnected = S.status.connected;
      S.status = await api("/api/status");
      if (wasConnected && !S.status.connected) signedOut(S.status.signedOutReason);
      renderConn();
    } catch { /* surfaced elsewhere */ }
    refreshEntitlement();
  }

  function signedOut(reason) {
    S.status.connected = false;
    S.lookups = {};
    clear($("#lookups"));
    toast(reason || "Signed out of Exchange Online.");
    renderConn();
    if (!S.running) route();
  }

  function renderConn() {
    const box = clear($("#conn"));
    if (S.status.connected) {
      append(box, [
        el("span", { class: "pill", title: `Signed in to Exchange Online as ${S.status.upn}` }, el("span", { class: "dot on" }), S.status.upn),
        el("button", { class: "btn small", text: "Sign out", onclick: signOut }),
      ]);
    } else if (S.signingIn) {
      append(box, el("span", { class: "pill waiting" }, el("span", { class: "spinner" }), "Finish signing in in your browser…"));
    } else {
      const upn = el("input", { class: "upn-input", type: "email", placeholder: "admin@company.com (optional)", "aria-label": "Admin account (optional)", autocomplete: "username" });
      append(box, [upn, el("button", { class: "btn small primary", text: "Sign in", onclick: () => signIn(upn.value.trim()) })]);
    }
  }

  async function signIn(upn) {
    S.signingIn = true;
    renderConn();
    try {
      S.status = await api("/api/connect", upn ? { upn } : {});
      toast(`Signed in as ${S.status.upn}`);
    } catch (e) {
      toast(`Sign-in failed: ${e.message}`, "error");
    } finally {
      S.signingIn = false;
      renderConn();
      route();
    }
  }

  async function signOut() {
    try { S.status = await api("/api/disconnect", {}); } catch (e) { toast(e.message, "error"); }
    S.lookups = {};
    clear($("#lookups"));
    renderConn();
    route();
  }

  // Autocomplete lists (loaded on first use, after sign-in)
  async function ensureLookup(kind) {
    if (!kind || !S.status.connected || S.lookups[kind]) return;
    S.lookups[kind] = "loading";
    try {
      const items = await api(`/api/lookup?kind=${encodeURIComponent(kind)}`);
      const list = el("datalist", { id: `dl-${kind}` });
      for (const it of items || []) list.append(el("option", { value: it.v, label: it.l ? `${it.l}` : it.v }));
      $(`#dl-${kind}`)?.remove();
      $("#lookups").append(list);
      S.lookups[kind] = "ready";
    } catch (e) {
      S.lookups[kind] = null;
      toast(`Couldn't load suggestions: ${e.message}`, "error");
    }
  }

  // ════════════════════════════════════════════════════════════
  // Sidebar
  // ════════════════════════════════════════════════════════════
  function categories(filter = "", includeAdvanced = true) {
    const f = filter.toLowerCase();
    const cats = new Map(CATEGORY_ORDER.map((c) => [c, []]));
    for (const op of S.ops) {
      if (f ? !`${op.Title} ${op.Description} ${op.Category}`.toLowerCase().includes(f) : (!includeAdvanced && op.Advanced)) continue;
      if (!cats.has(op.Category)) cats.set(op.Category, []);
      cats.get(op.Category).push(op);
    }
    return [...cats].filter(([, ops]) => ops.length);
  }

  function navItem(op, route = `op/${op.Id}`) {
    return el("a", { class: "nav-item", href: `#/${route}`, "data-route": route, hue: hueOf(op.Category) },
      el("span", { class: "nav-ico", hue: op.Destructive ? "#C0392B" : hueOf(op.Category) }, icon(op.Icon)),
      el("span", { text: op.Title }),
      el("span", { class: "tail" }, isLocked(op) ? proTag() : op.Advanced ? el("span", { class: "adv", text: "Advanced" }) : null));
  }

  function renderNav() {
    const search = $("#opSearch").value;
    const top = clear($("#topNav"));
    append(top, el("div", { class: "nav-home" },
      el("a", { class: "nav-item", href: "#/", "data-route": "home" }, el("span", { class: "nav-ico", hue: "#2F6FB0" }, icon("home")), "Home"),
      el("a", { class: "nav-item", href: "#/activity", "data-route": "activity", hue: "#6B5FB5" }, el("span", { class: "nav-ico", hue: "#6B5FB5" }, icon("health")), "Activity")));
    const pinned = S.pins.map((id) => S.byId[id]).filter(Boolean);
    if (!search && pinned.length) {
      append(top, el("div", { class: "nav-group" }, el("div", { class: "nav-heading plain" }, ico("pin"), "Quick access"),
        pinned.map((op) => navItem(op, `op/${op.Id}`))));
    }
    const nav = clear($("#opNav"));
    for (const [cat, ops] of categories(search, S.showAdvanced)) {
      append(nav, el("div", { class: "nav-group", hue: hueOf(cat) },
        el("div", { class: "nav-heading", text: cat }),
        ops.map((op) => navItem(op))));
    }
    const adv = S.ops.filter((o) => o.Advanced).length;
    $("#advCount").textContent = `${adv} less common tools`;
    markNav();
  }

  function markNav() {
    const current = location.hash.replace(/^#\/?/, "") || "home";
    document.querySelectorAll(".nav-item").forEach((a) => a.classList.toggle("active", a.dataset.route === current));
  }

  // ════════════════════════════════════════════════════════════
  // Routing
  // ════════════════════════════════════════════════════════════
  function route() {
    if (!S.token) return showExpired();
    const h = location.hash.replace(/^#\/?/, "");
    $("#sidebar").classList.remove("open");
    if (h.startsWith("op/") && S.byId[h.slice(3)]) renderOp(S.byId[h.slice(3)]);
    else if (h === "activity") renderActivity();
    else renderHome();
    markNav();
    $("#main").focus({ preventScroll: true });
    $("#main").scrollTo(0, 0);
  }

  function signInBanner() {
    if (S.status.connected) return null;
    return el("div", { class: "banner info" },
      tileIco("lock", "#2F6FB0"),
      el("div", { class: "grow" }, el("strong", { text: "Sign in to Exchange Online to start" }),
        el("small", { text: "Microsoft's own sign-in page (with MFA) opens in your browser. This app never sees or stores your password." })),
      S.signingIn ? el("span", { class: "spinner" }) : el("button", { class: "btn primary", text: "Sign in", onclick: () => signIn("") }));
  }

  function heroCard({ icon: name, hue, crumb, title, lead, badges = [], trailing = null, danger = false }) {
    return el("div", { class: `hero-card${danger ? " danger" : ""}`, hue },
      el("div", { class: "watermark" }, icon(name)),
      tileIco(name, danger ? "#C0392B" : hue, true),
      el("div", { class: "hero-body" },
        crumb, el("h1", {}, title, badges.length ? el("span", { class: "badges" }, badges) : null),
        lead ? el("p", { class: "lead", text: lead }) : null),
      trailing);
  }

  // ════════════════════════════════════════════════════════════
  // Home
  // ════════════════════════════════════════════════════════════
  async function renderHome() {
    S.view = null;
    const main = clear($("#main"));
    const recent = el("div", {}, el("div", { class: "empty", text: "Loading…" }));
    const hour = new Date().getHours();
    const greeting = hour < 12 ? "Good morning" : hour < 18 ? "Good afternoon" : "Good evening";
    const advanced = S.ops.filter((o) => o.Advanced).length;
    const runsN = el("div", { class: "n", text: "0" });
    const stat = (n, k, color) => { const s = el("div", { class: "stat" }, typeof n === "number" ? countUp(el("div", { class: "n" }), n) : n, el("div", { class: "k", text: k })); s.style.setProperty("--sc", color); return s; };

    const jumpInput = el("input", { type: "search", placeholder: "Jump to a task: try \"trace\", \"forward\" or \"owner\"", "aria-label": "Jump to a task" });
    const results = el("div", {});
    jumpInput.addEventListener("input", () => {
      clear(results);
      const q = jumpInput.value.trim().toLowerCase();
      if (!q) return;
      const hits = S.ops.filter((o) => `${o.Title} ${o.Description} ${o.Category}`.toLowerCase().includes(q)).slice(0, 8);
      append(results, el("section", { class: "card" }, hits.length
        ? el("ul", { class: "cat-card" }, hits.map((op) => el("li", { hue: hueOf(op.Category) }, el("a", { href: `#/op/${op.Id}` }, ico(op.Icon), op.Title, isLocked(op) ? proTag() : null, el("span", { class: "help", text: ` · ${op.Category}` })))))
        : el("div", { class: "empty", text: "No task matches." })));
    });
    jumpInput.addEventListener("keydown", (e) => { if (e.key === "Enter") { const a = results.querySelector("a"); if (a) location.hash = a.getAttribute("href"); } });

    const pinned = S.pins.map((id) => S.byId[id]).filter(Boolean);
    append(main, el("div", { class: "page" },
      heroCard({ icon: "home", hue: "#2F6FB0", title: greeting,
        crumb: el("div", { class: "crumb" }, el("span", { class: "badge ok", text: S.status.connected ? "Connected" : "Not signed in" })),
        lead: `${S.ops.length} Exchange Online admin tasks. Pick one, preview exactly what will change, then apply.`,
        trailing: el("div", { class: "stats" }, stat(S.ops.length - advanced, "Everyday", "#2F6FB0"), stat(advanced, "Advanced", "#6B5FB5"), stat(runsN, "Recent runs", "#2F855A")) }),
      signInBanner(),
      el("label", { class: "jump" }, ico("search"), jumpInput, el("kbd", { text: "Ctrl K" })),
      results,
      pinned.length ? [el("div", { class: "section-title" }, icon("pin"), "Quick access"),
        el("div", { class: "quick-grid" }, pinned.map((op) => el("a", { class: "card lift", href: `#/op/${op.Id}`, hue: hueOf(op.Category) },
          el("div", { class: "actions" }, tileIco(op.Icon, hueOf(op.Category)), el("div", {}, el("b", { text: op.Title }), el("div", { class: "help", text: op.Category })))))) ] : null,
      el("div", { class: "section-title" }, icon("grid"), "Task areas"),
      el("div", { class: "cat-grid" },
        categories("", S.showAdvanced).map(([cat, ops]) => el("section", { class: "card cat-card lift", hue: hueOf(cat) },
          el("header", {}, tileIco((CATEGORY[cat] || {}).icon || "list", hueOf(cat)), el("h2", {}, cat, el("small", { text: (CATEGORY[cat] || {}).blurb || "" }))),
          el("ul", {}, ops.map((op) => el("li", {}, el("a", { href: `#/op/${op.Id}` }, ico(op.Icon), op.Title,
            isLocked(op) ? proTag() : op.Advanced ? el("span", { class: "badge adv", text: "Advanced" }) : null))))))),
      el("section", { class: "card" },
        el("div", { class: "card-head" }, el("h2", { text: "Recent activity" }), el("a", { href: "#/activity", text: "See all" })),
        recent),
      el("section", { class: "card" },
        el("div", { class: "card-head" }, el("h2", {}, "How this app keeps changes safe")),
        el("div", { class: "safety" },
          el("div", {}, el("strong", { text: "Runs only on this computer" }), NATIVE ? "No network port: the window talks to its PowerShell engine over a private pipe." : "The app listens on 127.0.0.1 and needs a one-time key that only this browser tab has."),
          el("div", {}, el("strong", { text: "Microsoft sign-in" }), "Modern authentication with MFA and Conditional Access. No passwords are stored."),
          el("div", {}, el("strong", { text: "Preview first" }), "Every change can be previewed. Removals and deletions need typed confirmation."),
          el("div", {}, el("strong", { text: "Audited" }), "Each run is logged locally with who ran it, and Exchange records it in the Microsoft 365 audit log."),
          el("div", {}, el("strong", { text: "Auto sign-out" }), `Signs out after ${S.status.idleMinutes || 30} idle minutes and when the app quits.`)))));

    try {
      const all = await api("/api/history");
      countUp(runsN, all.length);
      const items = all.slice(0, 6);
      clear(recent);
      append(recent, items.length ? historyTable(items) : el("div", { class: "empty", text: "Nothing yet. Runs you do will appear here." }));
    } catch (e) { clear(recent); append(recent, el("div", { class: "empty", text: e.message })); }
  }

  // ════════════════════════════════════════════════════════════
  // Form controls
  // ════════════════════════════════════════════════════════════
  function chipInput({ lookup, emails = true, placeholder, onChange, initial = [] }) {
    let values = [];
    const box = el("div", { class: "chips" });
    const input = el("input", { type: "text", placeholder: placeholder || "Type or paste, then Enter", autocomplete: "off", spellcheck: "false" });
    if (lookup) input.setAttribute("list", `dl-${lookup}`);
    const count = el("span", {});
    const tools = el("div", { class: "chip-tools" }, count,
      el("button", { class: "link-btn", type: "button", text: "Clear", onclick: () => { values = []; draw(); } }));

    // Outlook "Name <addr>" lines and Excel columns both become plain addresses
    const split = (text) => {
      if (emails) {
        const found = text.match(/[^\s<>,;"'()]+@[^\s<>,;"'()]+\.[^\s<>,;"'()]+/g);
        if (found) return found.map((s) => s.toLowerCase());
      }
      return text.split(emails ? /[\s,;]+/ : /[\r\n,;\t]+/).map((s) => s.trim()).filter(Boolean);
    };
    function add(text) {
      const before = values.length;
      for (const v of split(text)) if (!values.some((x) => x.toLowerCase() === v.toLowerCase())) values.push(v);
      input.value = "";
      if (values.length !== before) draw();
    }
    function draw() {
      [...box.querySelectorAll(".chip")].forEach((c) => c.remove());
      values.forEach((v, i) => {
        const bad = emails && !/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(v);
        box.insertBefore(el("span", { class: `chip${bad ? " invalid" : ""}`, title: bad ? "Doesn't look like an email address" : v }, v,
          el("button", { type: "button", "aria-label": `Remove ${v}`, text: "×", onclick: (e) => { e.stopPropagation(); values.splice(i, 1); draw(); } })), input);
      });
      count.textContent = values.length ? `${values.length} added` : "";
      onChange && onChange();
    }
    input.addEventListener("keydown", (e) => {
      if ((e.key === "Enter" || e.key === "," || e.key === ";" || e.key === "Tab") && input.value.trim()) { e.preventDefault(); add(input.value); }
      else if (e.key === "Backspace" && !input.value && values.length) { values.pop(); draw(); }
    });
    input.addEventListener("change", () => input.value.trim() && add(input.value));
    input.addEventListener("blur", () => input.value.trim() && add(input.value));
    input.addEventListener("paste", (e) => {
      const text = e.clipboardData.getData("text");
      if (/[\r\n,;\t<]/.test(text)) { e.preventDefault(); add(text); }
    });
    input.addEventListener("focus", () => ensureLookup(lookup));
    box.addEventListener("click", () => input.focus());
    box.append(input);
    if (initial.length) add(initial.join("\n"));
    return { el: el("div", {}, box, tools), get: () => values.slice(), set: (arr) => { values = []; add((arr || []).join("\n")); } };
  }

  function fieldControl(f) {
    const id = `f-${f.Name}`;
    const help = f.Help ? el("div", { class: "help", text: f.Help }) : null;
    const label = (forId) => el("label", { for: forId }, f.Label, f.Required ? el("span", { class: "req", text: "*", "aria-hidden": "true" }) : null);
    let get, node;

    switch (f.Type) {
      case "list": {
        const c = chipInput({ lookup: f.Lookup, emails: f.Lookup === "people", initial: [].concat(f.Default || []) });
        node = el("div", { class: "field" }, el("div", { class: "field-label" }, f.Label, f.Required ? el("span", { class: "req", text: "*" }) : null), c.el, help);
        get = c.get;
        break;
      }
      case "textarea": {
        const t = el("textarea", { class: "input", id, value: f.Default || "", spellcheck: "true" });
        node = el("div", { class: "field" }, label(id), t, help); get = () => t.value;
        break;
      }
      case "select": {
        const s = el("select", { class: "input", id }, (f.Options || []).map((o) => el("option", { value: o, text: o })));
        if (f.Default) s.value = f.Default;
        node = el("div", { class: "field" }, label(id), s, help); get = () => s.value;
        s.addEventListener("change", () => S.view && S.view.onOptionsChange());
        break;
      }
      case "checks": {
        const defaults = [].concat(f.Default || []);
        const boxes = (f.Options || []).map((o) => el("input", { type: "checkbox", value: o, checked: defaults.includes(o) }));
        node = el("fieldset", { class: "field" }, el("legend", { class: "field-label", text: f.Label }),
          el("div", { class: "checks" }, boxes.map((b) => el("label", { class: "check-pill" }, b, pretty(b.value)))), help);
        get = () => boxes.filter((b) => b.checked).map((b) => b.value);
        break;
      }
      case "toggle": {
        const cb = el("input", { type: "checkbox", id, checked: f.Default === true });
        cb.addEventListener("change", () => S.view && S.view.onOptionsChange());
        node = el("div", { class: "field" }, el("label", { class: "toggle", for: id }, cb, el("span", { class: "switch" }), el("span", { text: f.Label })), help);
        get = () => cb.checked;
        break;
      }
      case "datetime": {
        const d = el("input", { class: "input", type: "datetime-local", id });
        node = el("div", { class: "field" }, label(id), d, help); get = () => d.value;
        break;
      }
      default: { // text, email
        const i = el("input", { class: "input", id, type: f.Type === "email" ? "email" : "text", value: f.Default || "", autocomplete: "off", spellcheck: "false" });
        if (f.Lookup) { i.setAttribute("list", `dl-${f.Lookup}`); i.addEventListener("focus", () => ensureLookup(f.Lookup)); }
        node = el("div", { class: "field" }, label(id), i, help); get = () => i.value.trim();
      }
    }
    return { node, get };
  }

  // ════════════════════════════════════════════════════════════
  // Operation view
  // ════════════════════════════════════════════════════════════
  function isDestructive(op, options) {
    if (op.Destructive) return true;
    if (!op.DangerWhen) return false;
    return Object.entries(op.DangerWhen).every(([k, v]) => options[k] === v);
  }

  function guidePanel(op) {
    const g = op.Guide || {};
    const list = (x) => [].concat(x || []).filter(Boolean);
    return el("section", { class: "card reveal", hue: hueOf(op.Category) }, el("div", { class: "guide" },
      list(g.How).length ? el("div", {}, el("h3", { text: "How it works" }), el("ol", {}, list(g.How).map((s) => el("li", { text: s })))) : el("p", { class: "lead", text: op.Description }),
      list(g.Results).length ? el("div", {}, el("h3", { text: "What the results mean" }),
        el("div", { class: "meaning" }, list(g.Results).map((r) => [statusChip(r.Status), el("span", { text: r.Meaning })]))) : null,
      list(g.Tips).length ? el("div", {}, el("h3", { text: "Tips" }), el("ul", {}, list(g.Tips).map((s) => el("li", { text: s })))) : null,
      el("div", { class: "facts" },
        el("div", {}, el("b", { text: "Changes" }), op.ReadOnly ? "Nothing: read-only" : op.Destructive ? "Removes or deletes" : "Adds or updates"),
        el("div", {}, el("b", { text: "Exchange role needed" }), g.Role || "Recipient Management"),
        list(g.Cmdlets).length ? el("div", {}, el("b", { text: "Cmdlets it runs" }), list(g.Cmdlets).map((c, i) => [i ? " " : "", el("code", { text: c })])) : null)));
  }

  function renderOp(op) {
    const main = clear($("#main"));
    const hue = hueOf(op.Category);
    const v = S.view = { op, getters: {}, mode: "combine", workbookPairs: [], results: [], lastPreviewKey: null, lastPreviewCounts: null, step: 0 };
    v.onOptionsChange = () => updateButtons();
    const locked = isLocked(op);

    // Header: banner, step tracker, guide toggle
    const pinBtn = el("button", { class: "icon-btn", type: "button", title: "Pin to Quick access", "aria-label": "Pin to Quick access" }, icon("pin"));
    const drawPin = () => { pinBtn.style.color = S.pins.includes(op.Id) ? hue : ""; };
    pinBtn.addEventListener("click", () => {
      S.pins = S.pins.includes(op.Id) ? S.pins.filter((x) => x !== op.Id) : [...S.pins, op.Id];
      store("xa-pins", S.pins.join(",")); drawPin(); renderNav();
    });
    drawPin();
    const stepsBox = el("div", { class: "steps" });
    const stepNames = op.ReadOnly ? ["Fill in details", "Run", "Review results"] : ["Fill in details", "Preview", "Apply"];
    v.setStep = (n) => {
      v.step = n;
      clear(stepsBox);
      stepNames.forEach((s, i) => {
        if (i) stepsBox.append(el("span", { class: `step-line${i <= n ? " done" : ""}` }));
        stepsBox.append(el("span", { class: `step${i === n ? " on" : i < n ? " done" : ""}` }, el("i", {}, i < n ? icon("check") : String(i + 1)), s));
      });
    };
    v.setStep(0);
    const guideHost = el("div", {});
    const guideBtn = el("button", { class: "btn ghost small", type: "button" });
    const drawGuideBtn = (open) => { clear(guideBtn); append(guideBtn, icon(open ? "chevron-up" : "info"), open ? "Hide details" : "How this tool works"); };
    drawGuideBtn(false);
    guideBtn.addEventListener("click", () => {
      const open = !guideHost.firstChild;
      clear(guideHost); if (open) guideHost.append(guidePanel(op));
      drawGuideBtn(open);
    });

    const header = [
      heroCard({ icon: op.Icon, hue, danger: !!op.Destructive, title: op.Title, lead: op.Description,
        crumb: el("div", { class: "crumb" }, el("a", { href: "#/", text: "Home" }), "›", el("span", { text: op.Category })),
        badges: [op.ReadOnly ? el("span", { class: "badge ok", text: "Read-only" }) : null, op.Kind === "pairs" ? el("span", { class: "badge bulk", text: "Bulk" }) : null,
          op.Destructive ? el("span", { class: "badge danger", text: "Removes access" }) : null, op.Advanced ? el("span", { class: "badge adv", text: "Advanced" }) : null,
          op.Pro ? el("span", { class: "badge pro", text: "Pro" }) : null].filter(Boolean),
        trailing: pinBtn }),
      el("div", { class: "steps-row", hue }, stepsBox, guideBtn),
      guideHost,
    ];

    if (locked) {
      const trialEnded = S.ent.plan === "trialEnded";
      append(main, el("div", { class: "page" }, header,
        el("section", { class: "card pro-lock" }, tileIco("lock-open", "#F0A32A", true),
          el("div", { class: "grow" },
            el("h2", { text: `${op.Title} is part of Exchange Admin Pro` }),
            el("p", { class: "lead", text: trialEnded
              ? `Your free trial has ended. Pro is ${(S.ent.prices || {}).pro || "$49"} per admin, per year. Everything you used before stays free.`
              : `Try every Pro tool free for ${S.ent.trialDays || 14} days, no payment details needed. Afterwards Pro is ${(S.ent.prices || {}).pro || "$49"} per admin, per year.` }),
            el("p", { class: "help", text: "Open “How this tool works” above to see exactly what it does." }),
            el("div", { class: "actions" },
              S.ent.plan === "free" ? el("button", { class: "btn pro", type: "button", onclick: startTrial }, icon("sparkle"), "Start free trial") : el("button", { class: "btn pro", type: "button", onclick: showUpgrade }, icon("sparkle"), "Upgrade to Pro"),
              S.ent.plan === "free" ? el("button", { class: "btn", type: "button", text: "See Pro", onclick: showUpgrade }) : null)))));
      return;
    }

    // Pairs input
    let pairsCard = null;
    if (op.Kind === "pairs") {
      const countLine = el("div", { class: "pair-count" });
      const users = chipInput({ lookup: op.Users.Lookup, emails: op.Users.Email !== false, placeholder: `Add ${op.Users.Label.toLowerCase()}…`, onChange: () => updateCount() });
      const targets = chipInput({ lookup: op.Targets.Lookup, emails: op.Targets.Email !== false, placeholder: `Add ${op.Targets.Label.toLowerCase()}…`, onChange: () => updateCount() });
      const paste = el("textarea", { class: "input", spellcheck: "false", placeholder: `One row per change, two columns (paste straight from Excel):\nperson@company.com\t${op.Targets.Label.toLowerCase().replace(/s$/, "")}@company.com` });
      paste.addEventListener("input", () => updateCount());
      const workbookBox = el("div", {});

      const panes = {
        combine: el("div", { class: "grid-2" },
          el("div", { class: "field" }, el("div", { class: "field-label", text: op.Users.Label }), users.el, op.Users.Help ? el("div", { class: "help", text: op.Users.Help }) : null),
          el("div", { class: "field" }, el("div", { class: "field-label", text: op.Targets.Label }), targets.el, op.Targets.Help ? el("div", { class: "help", text: op.Targets.Help }) : null)),
        paste: el("div", { class: "field" }, paste,
          el("div", { class: "help", text: `Column 1: ${op.Users.Label.toLowerCase()} · Column 2: ${op.Targets.Label.toLowerCase()}${op.Id === "cal-grant" ? " · optional column 3: access level" : ""}. Tabs or commas both work.` })),
        workbook: workbookBox,
      };
      const seg = el("div", { class: "segmented", role: "tablist" });
      const modes = [["combine", "Pick lists"], ["paste", "Paste rows"]];
      if (op.Workbook) modes.push(["workbook", "From workbook"]);
      const setMode = (m) => {
        v.mode = m;
        [...seg.children].forEach((b) => { b.classList.toggle("on", b.dataset.mode === m); b.setAttribute("aria-selected", b.dataset.mode === m); });
        Object.entries(panes).forEach(([k, p]) => { p.hidden = k !== m; });
        updateCount();
      };
      modes.forEach(([m, label]) => seg.append(el("button", { type: "button", role: "tab", "data-mode": m, text: label, onclick: () => setMode(m) })));

      if (op.Workbook) {
        const file = op.Workbook === "distro" ? "users_distro.xlsx" : "users_calendar.xlsx";
        const info = el("div", { class: "help", text: `Reads the saved rows from ${file}. Save the workbook in Excel first.` });
        const preview = el("div", {});
        append(workbookBox, [
          el("div", { class: "actions" },
            el("button", { class: "btn", type: "button", onclick: async () => {
              try {
                const data = await api("/api/workbook", { source: op.Workbook });
                v.workbookPairs = data.pairs || [];
                clear(preview);
                append(preview, miniTable(v.workbookPairs.slice(0, 8), op), v.workbookPairs.length > 8 ? el("div", { class: "help", text: `…and ${v.workbookPairs.length - 8} more` }) : null);
                updateCount();
                toast(`Loaded ${v.workbookPairs.length} change(s) from ${file}`);
              } catch (e) { toast(e.message, "error"); }
            } }, ico("file"), `Load from ${file}`),
            el("button", { class: "btn", type: "button", text: "Open workbook", onclick: () => api("/api/open", { what: op.Workbook }).catch((e) => toast(e.message, "error")) })),
          info, preview]);
      }

      function updateCount() {
        const n = collectPairs().length;
        clear(countLine);
        if (v.mode === "combine") {
          const u = users.get().length, t = targets.get().length;
          append(countLine, [icon("sparkle"), el("strong", { text: `${u}` }), ` ${op.Users.Label.toLowerCase()} × `, el("strong", { text: `${t}` }), ` ${op.Targets.Label.toLowerCase()} = `, el("strong", { text: `${n}` }), " change(s)"]);
        } else {
          append(countLine, [el("strong", { text: `${n}` }), " change(s)"]);
        }
        countLine.querySelector("svg")?.setAttribute("width", "14");
        countLine.classList.toggle("over", n > MAX_PAIRS);
        updateButtons();
      }

      v.collectPairs = collectPairs;
      v.setPasteRows = (rows) => { setMode("paste"); paste.value = rows.map((r) => r.join("\t")).join("\n"); updateCount(); };
      function collectPairs() {
        if (v.mode === "combine") {
          const out = [];
          for (const u of users.get()) for (const t of targets.get()) out.push({ user: u, target: t });
          return out;
        }
        if (v.mode === "paste") {
          return paste.value.split(/\r?\n/).map((line) => line.split(/\t|,/).map((c) => c.trim()))
            .filter((c) => c[0] && c[1] && !/^(user|useremail|email|person)$/i.test(c[0]))
            .map((c) => (c[2] ? { user: c[0], target: c[1], rights: c[2] } : { user: c[0], target: c[1] }));
        }
        return v.workbookPairs;
      }

      pairsCard = el("section", { class: "card" },
        el("div", { class: "card-head" }, el("div", {}, el("h2", { text: "Who and where" }), el("div", { class: "card-sub", text: "Every person is paired with every target, or paste exact rows." })), seg),
        Object.values(panes), countLine);
      setMode("combine");
    }

    // Options
    const fields = op.Fields.map((f) => { const c = fieldControl(f); v.getters[f.Name] = c.get; return c.node; });
    const optionsCard = fields.length ? el("section", { class: "card" },
      el("div", { class: "card-head" }, el("h2", { text: op.Kind === "pairs" ? "Options" : "Details" })), fields) : null;

    // Actions
    const previewBtn = el("button", { class: "btn", type: "button", onclick: () => run(true) }, ico("eye"), "Preview changes");
    const applyBtn = el("button", { class: "btn primary", type: "button", onclick: () => run(false) });
    const note = el("span", { class: "note" });
    v.previewBtn = previewBtn; v.applyBtn = applyBtn; v.note = note;
    const actions = el("div", { class: "action-bar" }, el("div", { class: "actions" }, op.ReadOnly ? null : previewBtn, applyBtn, note));

    const resultsHost = el("div", {});
    v.resultsHost = resultsHost;

    append(main, el("div", { class: "page" }, header, signInBanner(), pairsCard, optionsCard, resultsHost), actions);

    updateButtons();
    if (S.pendingRows && op.Kind === "pairs") { v.setPasteRows(S.pendingRows); S.pendingRows = null; }
  }

  function collectOptions() {
    const o = {};
    for (const [k, get] of Object.entries(S.view.getters)) o[k] = get();
    return o;
  }

  function updateButtons() {
    const v = S.view;
    if (!v || !v.applyBtn) return;   // still building the form, or a locked task
    const { op } = v;
    const options = collectOptions();
    const danger = isDestructive(op, options);
    clear(v.applyBtn);
    append(v.applyBtn, op.ReadOnly ? [ico("search"), "Run"] : [ico(danger ? "trash" : "shield-check"), danger ? "Apply removals…" : "Apply changes…"]);
    v.applyBtn.className = `btn ${danger ? "danger" : "primary"}`;
    const blocked = S.running || !S.status.connected;
    const policyBlocked = S.status.readOnlyMode && !op.ReadOnly;
    v.applyBtn.disabled = blocked || policyBlocked;
    v.previewBtn.disabled = blocked;
    v.note.textContent = !S.status.connected ? "Sign in to run tasks."
      : S.running ? "Working…"
      : policyBlocked ? "Read-only mode is on (settings.json): you can preview, but not apply."
      : op.ReadOnly ? "Read-only: nothing is changed."
      : "Preview (Ctrl+Enter) shows exactly what will change. Nothing changes until you apply.";
  }

  function miniTable(pairs, op) {
    return el("div", { class: "table-wrap" }, el("table", {},
      el("thead", {}, el("tr", {}, el("th", { text: op.Users.Label }), el("th", { text: op.Targets.Label }), pairs.some((p) => p.rights) ? el("th", { text: "Access" }) : null)),
      el("tbody", {}, pairs.map((p) => el("tr", {}, el("td", { class: "addr", text: p.user }), el("td", { class: "addr", text: p.target }), p.rights ? el("td", { text: p.rights }) : null)))));
  }

  // ════════════════════════════════════════════════════════════
  // Running
  // ════════════════════════════════════════════════════════════
  async function run(dryRun) {
    const v = S.view;
    if (!v || !v.applyBtn) return;
    const { op } = v;
    if (!S.status.connected) { toast("Sign in to Exchange Online first.", "error"); return; }

    const options = collectOptions();
    for (const f of op.Fields) {
      const val = options[f.Name];
      if (f.Required && (val == null || (Array.isArray(val) ? !val.length : !String(val).trim()))) { toast(`“${f.Label}” is required.`, "error"); return; }
    }
    let pairs;
    if (op.Kind === "pairs") {
      pairs = v.collectPairs();
      if (!pairs.length) { toast(`Add at least one ${op.Users.Label.toLowerCase()} and one ${op.Targets.Label.toLowerCase()}.`, "error"); return; }
      if (pairs.length > MAX_PAIRS) { toast(`That's ${pairs.length} changes; the limit per run is ${MAX_PAIRS}. Split it into smaller batches.`, "error"); return; }
    }

    const payload = { op: op.Id, dryRun: !!dryRun && !op.ReadOnly, options, pairs };
    const key = JSON.stringify({ options, pairs });

    if (!dryRun && !op.ReadOnly) {
      const danger = isDestructive(op, options);
      const n = pairs ? pairs.length : null;
      const previewed = v.lastPreviewKey === key;
      const body = el("div", {},
        el("p", {}, "This will make live changes in Exchange Online as ", el("strong", { text: S.status.upn }), "."),
        el("p", {}, el("strong", { text: op.Title }), n ? ` · ${n} change(s)` : ""),
        previewed
          ? el("div", { class: "count-chips" }, Object.entries(v.lastPreviewCounts).map(([s, c]) => el("span", { class: `status f-${family(s)}`, text: `${c} ${pretty(s)}` })))
          : el("div", { class: "banner warn" }, "You haven't previewed these exact changes. Preview first to see what will happen."));
      const ok = await modal({ title: danger ? "Apply removals?" : "Apply changes?", body, ok: danger ? "Apply removals" : "Apply changes", danger, confirmWord: danger ? "CONFIRM" : null });
      if (!ok) return;
    }

    S.running = true;
    updateButtons();
    const mode = payload.dryRun ? "Preview" : op.ReadOnly ? "Run" : "Apply";
    const panel = resultsPanel({ op, mode, live: true });
    clear(v.resultsHost).append(panel.el);
    panel.el.scrollIntoView({ behavior: "smooth", block: "start" });

    try {
      if (NATIVE) {
        await Bridge.call("run", payload, (ev) => panel.event(ev));
      } else {
        const res = await fetch("/api/run", {
          method: "POST", cache: "no-store",
          headers: { "Content-Type": "application/json", "X-Admin-Token": S.token },
          body: JSON.stringify(payload),
        });
        if (res.status === 401) { showExpired(); return; }
        if (!res.ok || !res.body) throw new Error(`${res.status} ${res.statusText}`);
        const reader = res.body.getReader();
        const dec = new TextDecoder();
        let buf = "";
        for (;;) {
          const { value, done } = await reader.read();
          if (done) break;
          buf += dec.decode(value, { stream: true });
          let i;
          while ((i = buf.indexOf("\n")) >= 0) {
            const line = buf.slice(0, i).trim();
            buf = buf.slice(i + 1);
            if (line) panel.event(JSON.parse(line));
          }
        }
        if (buf.trim()) panel.event(JSON.parse(buf));
      }
      if (panel.ok()) {
        if (payload.dryRun) { v.lastPreviewKey = key; v.lastPreviewCounts = panel.counts(); }
        v.setStep(op.ReadOnly ? 3 : payload.dryRun ? 1 : 3);
      }
    } catch (e) {
      panel.event({ type: "error", message: e.message });
    } finally {
      S.running = false;
      updateButtons();
      refreshStatus();
    }
  }

  // ════════════════════════════════════════════════════════════
  // Results panel (used live and in Activity)
  // ════════════════════════════════════════════════════════════
  function resultsPanel({ op, mode, title, live = false, results = [] }) {
    const rows = results.slice();
    let failed = false, finished = !live, statusFilter = "", textFilter = "";

    const heading = el("h2", { text: live ? `${mode} in progress…` : title || mode });
    const sub = el("div", { class: "card-sub" });
    const bar = el("div", {});
    const progress = el("div", { class: "progress indeterminate", role: "progressbar", "aria-valuemin": "0", "aria-valuemax": "100" }, bar);
    const progressLabel = el("div", { class: "progress-label", "aria-live": "polite" });
    const tiles = el("div", { class: "tiles" });
    const errorBox = el("div", {});
    const log = el("div", { class: "log", "aria-live": "off" });
    const filterInput = el("input", { class: "input", type: "search", placeholder: "Filter rows…", "aria-label": "Filter rows" });
    const statusSelect = el("select", { class: "input", "aria-label": "Filter by status" }, el("option", { value: "", text: "All statuses" }));
    const tableHost = el("div", {});
    const after = el("div", { class: "actions" });

    const tabResults = el("button", { type: "button", class: "on", text: "Results", onclick: () => setTab("results") });
    const tabLog = el("button", { type: "button", text: "Log", onclick: () => setTab("log") });
    const resultsPane = el("div", {}, el("div", { class: "toolbar" }, filterInput, statusSelect,
      el("button", { class: "btn small", type: "button", text: "Download CSV", onclick: downloadCsv }),
      el("button", { class: "btn small", type: "button", onclick: () => requirePro(saveReport) }, hasPro() ? null : icon("lock"), "Save Excel report"),
      useAsInput()), tableHost);
    resultsPane.querySelectorAll(".btn svg").forEach((s) => { s.setAttribute("width", "13"); s.setAttribute("height", "13"); });
    const logPane = el("div", { hidden: true }, log);
    if (!live) { progress.hidden = true; tabLog.hidden = true; }

    function setTab(t) {
      tabResults.classList.toggle("on", t === "results"); tabLog.classList.toggle("on", t === "log");
      resultsPane.hidden = t !== "results"; logPane.hidden = t !== "log";
    }
    filterInput.addEventListener("input", () => { textFilter = filterInput.value.toLowerCase(); drawTable(); });
    statusSelect.addEventListener("change", () => { statusFilter = statusSelect.value; drawTable(); drawTiles(); });

    function counts() { const c = {}; rows.forEach((r) => { c[r.Status] = (c[r.Status] || 0) + 1; }); return c; }

    const tileNodes = {};
    function drawTiles() {
      const c = counts();
      const order = ["red", "amber", "violet", "green", "blue", "gray"];
      const sorted = Object.entries(c).sort((a, b) => order.indexOf(family(a[0])) - order.indexOf(family(b[0])) || b[1] - a[1]);
      clear(tiles);
      sorted.forEach(([s, n]) => {
        let t = tileNodes[s];
        if (!t) {
          const num = el("div", { class: "n" });
          t = tileNodes[s] = { num, node: el("button", { type: "button", class: `tile f-${family(s)}`, title: `Show only ${pretty(s)}`,
            onclick: () => { statusFilter = statusFilter === s ? "" : s; statusSelect.value = statusFilter; drawTable(); drawTiles(); } },
            el("span", { class: "orb" }, icon(FAMILY_ICON[family(s)])), el("div", {}, num, el("div", { class: "k", text: pretty(s) }))), last: 0 };
        }
        if (finished && t.last === 0 && n > 1) countUp(t.num, n); else t.num.textContent = String(n);
        t.last = n;
        t.node.classList.toggle("selected", statusFilter === s);
        tiles.append(t.node);
      });
      const known = new Set([...statusSelect.options].map((o) => o.value));
      Object.keys(c).forEach((s) => { if (!known.has(s)) statusSelect.append(el("option", { value: s, text: pretty(s) })); });
    }

    function columns() {
      const keys = [];
      rows.forEach((r) => Object.keys(r).forEach((k) => { if (!keys.includes(k)) keys.push(k); }));
      const middle = keys.filter((k) => !["Time", "User", "Target", "Status", "Message"].includes(k));
      return ["Time", "User", "Target", "Status", ...middle, "Message"].filter((k) => keys.includes(k) && rows.some((r) => r[k] !== "" && r[k] != null));
    }
    function header(k) {
      const named = (op && op.Columns) || {};
      if (named[k]) return named[k];
      if (k === "User") return op?.Users?.Label || "Who";
      if (k === "Target") return op?.Targets?.Label || "Target";
      return pretty(k);
    }
    function visible() {
      return rows.filter((r) => (!statusFilter || r.Status === statusFilter) &&
        (!textFilter || Object.values(r).some((x) => String(x ?? "").toLowerCase().includes(textFilter))));
    }

    let drawQueued = false;
    function queueDraw() { if (!drawQueued) { drawQueued = true; requestAnimationFrame(() => { drawQueued = false; drawTable(); drawTiles(); }); } }
    function drawTable() {
      clear(tableHost);
      const list = visible();
      if (!list.length) { tableHost.append(el("div", { class: "empty", text: rows.length ? "No rows match the filter." : finished ? "No results." : "Waiting for results…" })); return; }
      const cols = columns();
      const shown = list.slice(0, 3000);
      tableHost.append(el("div", { class: "table-wrap" }, el("table", {},
        el("thead", {}, el("tr", {}, cols.map((k) => el("th", { scope: "col", text: header(k) })))),
        el("tbody", {}, shown.map((r) => el("tr", {}, cols.map((k) =>
          k === "Status" ? el("td", {}, statusChip(r.Status)) : el("td", { class: k === "Time" ? "mono" : (k === "User" || k === "Target") ? "addr" : null, text: r[k] ?? "" })))))),
        list.length > shown.length ? el("div", { class: "help", text: `Showing the first ${shown.length} of ${list.length} rows. Download for everything.` }) : null));
    }

    function useAsInput() {
      const targets = S.ops.filter((o) => o.Kind === "pairs");
      const sel = el("select", { class: "input", "aria-label": "Send results to another task" },
        el("option", { value: "", text: "Send rows to…" }), targets.map((o) => el("option", { value: o.Id, text: `${o.Category}: ${o.Title}` })));
      sel.addEventListener("change", () => {
        const id = sel.value;
        sel.value = "";
        if (!id) return;
        const pairs = visible().filter((r) => r.User && r.Target && !/^\(/.test(r.Target)).map((r) => [r.User, r.Target.replace(/^.*<([^>]+)>$/, "$1")]);
        if (!pairs.length) { toast("These rows don't have both a person and a target to send.", "error"); return; }
        S.pendingRows = pairs;
        location.hash = `#/op/${id}`;
        toast(`${pairs.length} row(s) loaded. Review, then preview.`);
      });
      return sel;
    }

    // CSV export with formula-injection protection (cells starting = + - @ are prefixed)
    function downloadCsv() {
      const list = visible();
      if (!list.length) return;
      const cols = columns();
      const cell = (x) => {
        let s = String(x ?? "");
        if (/^[=+\-@\t\r]/.test(s)) s = "'" + s;
        return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
      };
      const csv = "﻿" + [cols.map(header).map(cell).join(","), ...list.map((r) => cols.map((k) => cell(r[k])).join(","))].join("\r\n");
      const url = URL.createObjectURL(new Blob([csv], { type: "text/csv;charset=utf-8" }));
      const a = el("a", { href: url, download: `${(op?.Title || "results").replace(/[^\w-]+/g, "_")}_${new Date().toISOString().slice(0, 16).replace(/[:T]/g, "-")}.csv` });
      document.body.append(a); a.click(); a.remove();
      setTimeout(() => URL.revokeObjectURL(url), 2000);
    }

    async function saveReport() {
      const list = visible();
      if (!list.length) return;
      try {
        const cols = columns();
        const res = await api("/api/report", { title: `${op?.Title || "Results"}${mode === "Preview" ? " (preview)" : ""}`, columns: cols, results: list });
        toast(`Report saved: ${String(res.path).split(/[\\/]/).pop()}`, "", { label: "Open folder", run: () => api("/api/open", { what: "reports" }) });
      } catch (e) { toast(e.message, "error"); }
    }

    function event(e) {
      switch (e.type) {
        case "start": sub.textContent = `${e.title} · started ${new Date().toLocaleTimeString()}`; break;
        case "log": log.append(el("div", { class: e.level }, el("span", { class: "t", text: e.time || "" }), e.text)); log.scrollTop = log.scrollHeight; break;
        case "progress": {
          const pct = e.total ? Math.round((100 * e.done) / e.total) : 0;
          progress.classList.toggle("indeterminate", !e.total);
          bar.style.width = `${pct}%`;
          progress.setAttribute("aria-valuenow", pct);
          progressLabel.textContent = e.total ? `${e.done} of ${e.total}${e.label && e.label !== "Done" ? ` · ${e.label}` : ""}` : "";
          break;
        }
        case "result": rows.push(e.row); queueDraw(); break;
        case "done": {
          finished = true;
          progress.classList.remove("indeterminate");
          bar.style.width = "100%";
          heading.textContent = mode === "Preview" ? "Preview: nothing has been changed yet" : mode === "Run" ? "Results" : "Changes applied";
          sub.textContent = `${rows.length} row(s) · ${e.seconds}s · saved to Activity`;
          progressLabel.textContent = "";
          Object.values(tileNodes).forEach((t) => { t.last = 0; });
          queueDraw();
          const would = rows.filter((r) => /^Would/.test(r.Status)).length;
          clear(after);
          if (mode === "Preview" && would) {
            append(after, [el("button", { class: `btn ${isDestructive(op, collectOptions()) ? "danger" : "primary"}`, type: "button", onclick: () => run(false) }, ico("shield-check"), `Apply these ${would} change(s)…`),
              el("span", { class: "note", text: "Rows marked Would… are what will change." })]);
          } else if (mode === "Preview") {
            append(after, el("span", { class: "note", text: "Nothing needs to change." }));
          }
          break;
        }
        case "error":
          failed = true; finished = true;
          progress.classList.remove("indeterminate");
          heading.textContent = "Stopped";
          clear(errorBox).append(el("div", { class: "banner error" }, el("strong", { text: "Error: " }), e.message));
          queueDraw();
          break;
      }
    }

    const panelEl = el("section", { class: "card", hue: op ? hueOf(op.Category) : null },
      el("div", { class: "card-head" }, el("div", {}, el("div", { class: "eyebrow help", text: mode }), heading, sub)),
      progress, progressLabel, errorBox, tiles, after,
      el("div", { class: "tabs", role: "tablist" }, tabResults, tabLog),
      resultsPane, logPane);
    if (!live) { finished = true; drawTiles(); drawTable(); sub.textContent = `${rows.length} row(s)`; }
    else drawTable();
    return { el: panelEl, event, counts, ok: () => !failed };
  }

  // ════════════════════════════════════════════════════════════
  // Activity
  // ════════════════════════════════════════════════════════════
  function historyTable(items, onPick) {
    return el("div", { class: "table-wrap" }, el("table", {},
      el("thead", {}, el("tr", {}, ["When", "Task", "Mode", "By", "Outcome"].map((h) => el("th", { scope: "col", text: h })))),
      el("tbody", {}, items.map((it) => el("tr", {
        class: "history-row", tabindex: "0",
        onclick: () => (onPick ? onPick(it) : (location.hash = "#/activity")),
        onkeydown: (e) => { if (e.key === "Enter") (onPick ? onPick(it) : (location.hash = "#/activity")); },
      },
        el("td", { class: "mono", text: new Date(it.time).toLocaleString() }),
        el("td", {}, el("div", { text: it.title }), el("div", { class: "help", text: it.category })),
        el("td", {}, el("span", { class: `badge${it.mode === "Apply" ? " danger" : it.mode === "Preview" ? " adv" : ""}`, text: it.mode })),
        el("td", { text: it.admin || "" }),
        el("td", {}, el("div", { class: "count-chips" }, Object.entries(it.counts || {}).map(([s, c]) => el("span", { class: `status f-${family(s)}`, text: `${c} ${pretty(s)}` })))))))));
  }

  async function renderActivity() {
    S.view = null;
    const main = clear($("#main"));
    const list = el("div", {}, el("div", { class: "empty", text: "Loading…" }));
    const detail = el("div", {});
    append(main, el("div", { class: "page" },
      heroCard({ icon: "health", hue: "#6B5FB5", title: "Activity", crumb: el("div", { class: "crumb", text: "Audit trail" }),
        lead: "Every preview and change made from this app on this computer, newest first. Click a row to see its results. Exchange also records changes in the Microsoft 365 unified audit log.",
        trailing: el("button", { class: "btn", type: "button", onclick: () => api("/api/open", { what: "reports" }).catch((e) => toast(e.message, "error")) }, ico("file"), "Open reports folder") }),
      el("section", { class: "card" }, list), detail));
    try {
      const items = await api("/api/history");
      clear(list);
      append(list, items.length ? historyTable(items, async (it) => {
        try {
          const full = await api(`/api/history?id=${encodeURIComponent(it.id)}`);
          const panel = resultsPanel({ op: S.byId[full.op], mode: full.mode, title: `${full.title} · ${full.mode} · ${new Date(full.time).toLocaleString()}`, results: full.results || [] });
          clear(detail).append(panel.el);
          panel.el.scrollIntoView({ behavior: "smooth" });
        } catch (e) { toast(e.message, "error"); }
      }) : el("div", { class: "empty", text: "No activity yet." }));
    } catch (e) { clear(list).append(el("div", { class: "empty", text: e.message })); }
  }

  // ════════════════════════════════════════════════════════════
  // Quit
  // ════════════════════════════════════════════════════════════
  async function quit() {
    const ok = await modal({ title: "Quit Exchange Admin?", body: el("p", { text: "This signs you out of Exchange Online and closes the app." }), ok: "Quit" });
    if (!ok) return;
    if (NATIVE) { Bridge.call("quit").catch(() => {}); return; }
    try { await api("/api/shutdown", {}); } catch { /* already gone */ }
    try { sessionStorage.removeItem("xa-token"); } catch { /* ignore */ }
    S.token = null;
    clear($("#conn"));
    const main = clear($("#main"));
    append(main, el("div", { class: "stopped" }, el("h1", { text: "Exchange Admin has stopped" }),
      el("p", { class: "lead", text: "You've been signed out. You can close this tab." })));
  }

  // ════════════════════════════════════════════════════════════
  // Boot
  // ════════════════════════════════════════════════════════════
  async function boot() {
    S.token = readToken();
    $("#quitBtn").addEventListener("click", quit);
    $("#menuToggle").addEventListener("click", () => $("#sidebar").classList.toggle("open"));
    $("#opSearch").addEventListener("input", renderNav);
    $("#opSearch").addEventListener("keydown", (e) => {
      if (e.key === "Enter") { const first = $("#opNav .nav-item"); if (first) location.hash = first.getAttribute("href"); }
    });
    const adv = $("#advToggle");
    adv.checked = S.showAdvanced;
    adv.addEventListener("change", () => { S.showAdvanced = adv.checked; store("xa-adv", adv.checked ? "1" : "0"); renderNav(); if (!S.view) route(); });
    document.addEventListener("keydown", (e) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") { e.preventDefault(); $("#opSearch").focus(); }
      if ((e.metaKey || e.ctrlKey) && e.key === "Enter" && S.view && !S.running) { e.preventDefault(); run(!S.view.op.ReadOnly); }
    });
    if (!S.token) return showExpired();
    if (NATIVE) {
      Bridge.onNotice((n) => { if (n.type === "signedOut") signedOut(n.reason); });
      await refreshEntitlement();
    }
    try {
      const [status, ops] = await Promise.all([api("/api/status"), api("/api/operations")]);
      S.status = status;
      S.ops = ops;
      S.byId = Object.fromEntries(ops.map((o) => [o.Id, o]));
    } catch (e) {
      if (e.message !== "Session expired") toast(`Couldn't reach the app: ${e.message}`, "error");
      return;
    }
    renderConn();
    renderPlan();
    renderNav();
    window.addEventListener("hashchange", route);
    route();
    setInterval(refreshStatus, 60000);
  }

  boot();
})();
