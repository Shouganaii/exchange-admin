// Exchange Admin: local app UI
//
// Security notes (see App/SECURITY.md):
//  - The API token arrives in the URL fragment (never sent over the network), is kept
//    in sessionStorage only, and is sent as a header on every API call.
//  - All DOM is built with textContent / createElement. Directory data (display names,
//    messages) is never parsed as HTML, so it can't inject script.
//  - The page's Content-Security-Policy forbids inline script and third-party origins.
"use strict";

(() => {
  // ════════════════════════════════════════════════════════════
  // State
  // ════════════════════════════════════════════════════════════
  const S = {
    token: null,
    ops: [],
    byId: {},
    status: { connected: false },
    signingIn: false,
    lookups: {},
    view: null,      // current op view state
    running: false,
  };

  const CATEGORY_ORDER = ["Distribution groups", "Microsoft 365 groups", "Mailbox access", "Calendars", "Mailboxes", "Contacts", "People & offboarding"];
  const CATEGORY_ICON = {
    "Distribution groups": "users", "Microsoft 365 groups": "grid", "Mailbox access": "key", "Calendars": "calendar",
    "Mailboxes": "inbox", "Contacts": "contact", "People & offboarding": "door",
  };
  const MAX_PAIRS = 5000;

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
    file: ["M14 2H6a2 2 0 0 0-2 2v16a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2V8z", "M14 2v6h6"],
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

  // ════════════════════════════════════════════════════════════
  // Status colours (mirror of Shared/ExchangeAdmin.psm1)
  // ════════════════════════════════════════════════════════════
  const FAMILIES = {
    green: ["Added", "Removed", "Granted", "Updated", "Success", "ContactCreated", "Exported", "Created", "Deleted", "Converted", "Hidden", "Shown"],
    blue: ["Unchanged", "AlreadyMember", "AlreadyHasAccess", "AlreadyExists", "Member", "Owner", "Found", "Info"],
    gray: ["Skipped", "NotMember", "NoAccess", "NotFound"],
    amber: ["StillHasAccess", "GroupNotFound", "CalendarNotFound", "MailboxNotFound", "UserNotFound", "InvalidEmail", "NoTarget", "Warning"],
    red: ["Failed", "Error", "CreateFailed"],
  };
  function family(status) {
    if (/^Would/.test(status)) return "violet";
    for (const [f, list] of Object.entries(FAMILIES)) if (list.includes(status)) return f;
    return "gray";
  }
  const pretty = (s) => String(s).replace(/([a-z])([A-Z])/g, "$1 $2");
  const statusChip = (s) => el("span", { class: `status f-${family(s)}`, text: pretty(s) });

  // ════════════════════════════════════════════════════════════
  // API
  // ════════════════════════════════════════════════════════════
  function readToken() {
    const m = location.hash.match(/[#&]t=([a-f0-9]{64})/);
    if (m) {
      try { sessionStorage.setItem("xa-token", m[1]); } catch { /* private mode: keep in memory */ }
      history.replaceState(null, "", location.pathname + "#/");
      return m[1];
    }
    try { return sessionStorage.getItem("xa-token"); } catch { return null; }
  }

  async function api(path, body) {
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
  // Toasts & modal
  // ════════════════════════════════════════════════════════════
  function toast(message, kind = "", action) {
    const t = el("div", { class: `toast ${kind}` }, message);
    if (action) append(t, [" ", el("a", { role: "button", tabindex: "0", text: action.label, onclick: action.run })]);
    $("#toasts").append(t);
    setTimeout(() => t.remove(), kind === "error" ? 9000 : 6000);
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
      if (wasConnected && !S.status.connected) {
        S.lookups = {};
        clear($("#lookups"));
        toast(S.status.signedOutReason || "Signed out of Exchange Online.");
      }
      renderConn();
    } catch { /* surfaced elsewhere */ }
  }

  function renderConn() {
    const box = clear($("#conn"));
    if (S.status.connected) {
      append(box, [
        el("span", { class: "pill", title: `Signed in to Exchange Online as ${S.status.upn}` }, el("span", { class: "dot on" }), S.status.upn),
        el("button", { class: "btn small", text: "Sign out", onclick: signOut }),
      ]);
    } else if (S.signingIn) {
      append(box, el("span", { class: "pill" }, el("span", { class: "spinner" }), "Finish signing in in the Microsoft window…"));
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
  function categories(filter = "") {
    const f = filter.toLowerCase();
    const cats = new Map(CATEGORY_ORDER.map((c) => [c, []]));
    for (const op of S.ops) {
      if (f && !`${op.Title} ${op.Description} ${op.Category}`.toLowerCase().includes(f)) continue;
      if (!cats.has(op.Category)) cats.set(op.Category, []);
      cats.get(op.Category).push(op);
    }
    return [...cats].filter(([, ops]) => ops.length);
  }

  function renderNav() {
    const nav = clear($("#opNav"));
    for (const [cat, ops] of categories($("#opSearch").value)) {
      append(nav, el("div", { class: "nav-group" },
        el("div", { class: "nav-heading", text: cat }),
        ops.map((op) => el("a", { class: "nav-item", href: `#/op/${op.Id}`, "data-route": `op/${op.Id}` },
          ico(op.Icon), op.Title, isAlwaysDestructive(op) ? el("span", { class: "danger-dot", title: "Makes removals or deletions" }) : null))));
    }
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
    window.scrollTo(0, 0);
  }

  function signInBanner() {
    if (S.status.connected) return null;
    return el("div", { class: "banner info" },
      ico("lock"),
      el("div", { class: "grow" }, el("strong", { text: "Sign in to Exchange Online to start. " }),
        "You'll use Microsoft's own sign-in page (with MFA). This app never sees or stores your password."),
      el("button", { class: "btn small primary", text: "Sign in", onclick: () => signIn("") }));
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

    append(main, el("div", { class: "page" },
      el("div", { class: "hero" },
        el("div", {},
          el("div", { class: "eyebrow", text: "Exchange Online" }),
          el("h1", { text: greeting }),
          el("p", { class: "lead", text: `${S.ops.length} admin tasks. Pick one, preview what will change, then apply.` })),
        el("a", { class: "btn", href: "#/activity" }, ico("clock"), "Activity log")),
      signInBanner(),
      el("div", { class: "cat-grid" },
        categories().map(([cat, ops]) => el("section", { class: "card cat-card" },
          el("h2", {}, el("span", { class: "op-icon" }, icon(CATEGORY_ICON[cat] || "list")), cat),
          el("ul", {}, ops.map((op) => el("li", {}, el("a", { href: `#/op/${op.Id}` }, ico(op.Icon), op.Title))))))),
      el("section", { class: "card" },
        el("div", { class: "card-head" }, el("h2", { text: "Recent activity" }), el("a", { href: "#/activity", text: "See all" })),
        recent),
      el("section", { class: "card" },
        el("div", { class: "card-head" }, el("h2", {}, "How this app keeps changes safe")),
        el("div", { class: "safety" },
          el("div", {}, el("strong", { text: "Runs only on this computer" }), "The app listens on 127.0.0.1 and needs a one-time key that only this browser tab has."),
          el("div", {}, el("strong", { text: "Microsoft sign-in" }), "Modern authentication with MFA and Conditional Access. No passwords are stored."),
          el("div", {}, el("strong", { text: "Preview first" }), "Every change can be previewed. Removals and deletions need typed confirmation."),
          el("div", {}, el("strong", { text: "Audited" }), "Each run is logged locally with who ran it, and Exchange records it in the Microsoft 365 audit log."),
          el("div", {}, el("strong", { text: "Auto sign-out" }), `Signs out after ${S.status.idleMinutes || 30} idle minutes and when the app quits.`)))));

    try {
      const items = (await api("/api/history")).slice(0, 6);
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

    const split = (text) => text.split(emails ? /[\s,;]+/ : /[\r\n,;\t]+/).map((s) => s.trim()).filter(Boolean);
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
      if (/[\r\n,;\t]/.test(text)) { e.preventDefault(); add(text); }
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
  const isAlwaysDestructive = (op) => !!op.Destructive;
  function isDestructive(op, options) {
    if (op.Destructive) return true;
    if (!op.DangerWhen) return false;
    return Object.entries(op.DangerWhen).every(([k, v]) => options[k] === v);
  }

  function renderOp(op) {
    const main = clear($("#main"));
    const v = S.view = { op, getters: {}, mode: "combine", workbookPairs: [], results: [], lastPreviewKey: null, lastPreviewCounts: null };
    v.onOptionsChange = () => updateButtons();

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
          append(countLine, [el("strong", { text: `${u}` }), ` ${op.Users.Label.toLowerCase()} × `, el("strong", { text: `${t}` }), ` ${op.Targets.Label.toLowerCase()} = `, el("strong", { text: `${n}` }), " change(s)"]);
        } else {
          append(countLine, [el("strong", { text: `${n}` }), " change(s)"]);
        }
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
    const actions = el("div", { class: "actions sticky-actions" }, op.ReadOnly ? null : previewBtn, applyBtn, note);

    const resultsHost = el("div", {});
    v.resultsHost = resultsHost;

    const danger = isAlwaysDestructive(op);
    append(main, el("div", { class: "page" },
      el("div", { class: "op-head" },
        el("div", { class: `op-icon${danger ? " danger" : ""}` }, icon(op.Icon)),
        el("div", {},
          el("div", { class: "eyebrow", text: op.Category }),
          el("h1", {}, op.Title, el("span", { class: "badges" },
            op.ReadOnly ? el("span", { class: "badge ok", text: "Read-only" }) : null,
            op.Kind === "pairs" ? el("span", { class: "badge", text: "Bulk" }) : null,
            danger ? el("span", { class: "badge danger", text: "Removes access" }) : null)),
          el("p", { class: "lead", text: op.Description }))),
      signInBanner(), pairsCard, optionsCard, actions, resultsHost));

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
    if (!v || !v.applyBtn) return;   // still building the form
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
      : policyBlocked ? "Read-only mode is on (App/settings.json): you can preview, but not apply."
      : op.ReadOnly ? "Read-only: nothing is changed."
      : "Preview shows exactly what will change. Nothing is changed until you apply.";
  }

  function miniTable(pairs, op) {
    return el("div", { class: "table-wrap" }, el("table", {},
      el("thead", {}, el("tr", {}, el("th", { text: op.Users.Label }), el("th", { text: op.Targets.Label }), pairs.some((p) => p.rights) ? el("th", { text: "Access" }) : null)),
      el("tbody", {}, pairs.map((p) => el("tr", {}, el("td", { text: p.user }), el("td", { text: p.target }), p.rights ? el("td", { text: p.rights }) : null)))));
  }

  // ════════════════════════════════════════════════════════════
  // Running
  // ════════════════════════════════════════════════════════════
  async function run(dryRun) {
    const v = S.view;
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
    const panel = resultsPanel({ op, mode: payload.dryRun ? "Preview" : op.ReadOnly ? "Run" : "Apply", live: true });
    clear(v.resultsHost).append(panel.el);
    panel.el.scrollIntoView({ behavior: "smooth", block: "start" });

    try {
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
      if (payload.dryRun && panel.ok()) { v.lastPreviewKey = key; v.lastPreviewCounts = panel.counts(); }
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
    let failed = false, finished = !live, statusFilter = "", textFilter = "", tab = "results";

    const heading = el("h2", { text: live ? `${mode} in progress…` : title || mode });
    const sub = el("div", { class: "card-sub" });
    const bar = el("div", {});
    const progress = el("div", { class: "progress", role: "progressbar", "aria-valuemin": "0", "aria-valuemax": "100" }, bar);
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
      el("button", { class: "btn small", type: "button", text: "Save Excel report", onclick: saveReport }),
      useAsInput()), tableHost);
    const logPane = el("div", { hidden: true }, log);
    if (!live) { progress.hidden = true; tabLog.hidden = true; }

    function setTab(t) {
      tab = t;
      tabResults.classList.toggle("on", t === "results"); tabLog.classList.toggle("on", t === "log");
      resultsPane.hidden = t !== "results"; logPane.hidden = t !== "log";
    }
    filterInput.addEventListener("input", () => { textFilter = filterInput.value.toLowerCase(); drawTable(); });
    statusSelect.addEventListener("change", () => { statusFilter = statusSelect.value; drawTable(); drawTiles(); });

    function counts() { const c = {}; rows.forEach((r) => { c[r.Status] = (c[r.Status] || 0) + 1; }); return c; }

    function drawTiles() {
      clear(tiles);
      const c = counts();
      const order = ["red", "amber", "violet", "green", "blue", "gray"];
      Object.entries(c).sort((a, b) => order.indexOf(family(a[0])) - order.indexOf(family(b[0])) || b[1] - a[1]).forEach(([s, n]) => {
        tiles.append(el("button", { type: "button", class: `tile f-${family(s)}${statusFilter === s ? " selected" : ""}`, title: `Show only ${pretty(s)}`,
          onclick: () => { statusFilter = statusFilter === s ? "" : s; statusSelect.value = statusFilter; drawTable(); drawTiles(); } },
          el("div", { class: "n", text: n }), el("div", { class: "k", text: pretty(s) })));
      });
      const known = new Set([...statusSelect.options].map((o) => o.value));
      Object.keys(c).forEach((s) => { if (!known.has(s)) statusSelect.append(el("option", { value: s, text: pretty(s) })); });
    }

    function columns() {
      const keys = [];
      rows.forEach((r) => Object.keys(r).forEach((k) => { if (!keys.includes(k)) keys.push(k); }));
      const middle = keys.filter((k) => !["Time", "User", "Target", "Status", "Message"].includes(k));
      return ["Time", "User", "Target", ...middle, "Status", "Message"].filter((k) => keys.includes(k) && rows.some((r) => r[k] !== "" && r[k] != null));
    }
    function header(k) {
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
          k === "Status" ? el("td", {}, statusChip(r.Status)) : el("td", { class: k === "Time" ? "mono" : null, text: r[k] ?? "" })))))),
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
        toast(`Report saved: ${res.path.split("/").pop()}`, "", { label: "Open folder", run: () => api("/api/open", { what: "reports" }) });
      } catch (e) { toast(e.message, "error"); }
    }

    function event(e) {
      switch (e.type) {
        case "start": sub.textContent = `${e.title} · started ${new Date().toLocaleTimeString()}`; break;
        case "log": log.append(el("div", { class: e.level }, el("span", { class: "t", text: e.time || "" }), e.text)); log.scrollTop = log.scrollHeight; break;
        case "progress": {
          const pct = e.total ? Math.round((100 * e.done) / e.total) : 0;
          bar.style.width = `${pct}%`;
          progress.setAttribute("aria-valuenow", pct);
          progressLabel.textContent = e.total ? `${e.done} of ${e.total}${e.label && e.label !== "Done" ? ` · ${e.label}` : ""}` : "";
          break;
        }
        case "result": rows.push(e.row); queueDraw(); break;
        case "done": {
          finished = true;
          bar.style.width = "100%";
          heading.textContent = mode === "Preview" ? "Preview: nothing has been changed yet" : mode === "Run" ? "Results" : "Changes applied";
          sub.textContent = `${rows.length} row(s) · ${e.seconds}s · saved to Activity`;
          progressLabel.textContent = "";
          queueDraw();
          const would = rows.filter((r) => /^Would/.test(r.Status)).length;
          clear(after);
          if (mode === "Preview" && would) {
            append(after, [el("button", { class: "btn primary", type: "button", onclick: () => run(false) }, ico("shield-check"), `Apply these ${would} change(s)…`),
              el("span", { class: "note", text: "Rows marked Would… are what will change." })]);
          } else if (mode === "Preview") {
            append(after, el("span", { class: "note", text: "Nothing needs to change." }));
          }
          break;
        }
        case "error":
          failed = true; finished = true;
          heading.textContent = "Stopped";
          clear(errorBox).append(el("div", { class: "banner error" }, el("strong", { text: "Error: " }), e.message));
          queueDraw();
          break;
      }
    }

    const panelEl = el("section", { class: "card" },
      el("div", { class: "card-head" }, el("div", {}, heading, sub)),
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
        el("td", {}, el("span", { class: `badge${it.mode === "Apply" ? " danger" : ""}`, text: it.mode })),
        el("td", { text: it.admin || "" }),
        el("td", {}, el("div", { class: "count-chips" }, Object.entries(it.counts || {}).map(([s, c]) => el("span", { class: `status f-${family(s)}`, text: `${c} ${pretty(s)}` })))))))));
  }

  async function renderActivity() {
    S.view = null;
    const main = clear($("#main"));
    const list = el("div", {}, el("div", { class: "empty", text: "Loading…" }));
    const detail = el("div", {});
    append(main, el("div", { class: "page" },
      el("div", { class: "hero" },
        el("div", {}, el("div", { class: "eyebrow", text: "Audit trail" }), el("h1", { text: "Activity" }),
          el("p", { class: "lead", text: "Every preview and change made from this app on this computer, newest first. Click a row to see its results. Exchange also records changes in the Microsoft 365 unified audit log." })),
        el("button", { class: "btn", type: "button", onclick: () => api("/api/open", { what: "reports" }).catch((e) => toast(e.message, "error")) }, ico("file"), "Open reports folder")),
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
    const ok = await modal({ title: "Quit Exchange Admin?", body: el("p", { text: "This signs you out of Exchange Online and stops the app on this computer." }), ok: "Quit" });
    if (!ok) return;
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
    document.addEventListener("keydown", (e) => {
      if ((e.metaKey || e.ctrlKey) && e.key.toLowerCase() === "k") { e.preventDefault(); $("#opSearch").focus(); }
    });
    if (!S.token) return showExpired();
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
    renderNav();
    window.addEventListener("hashchange", route);
    route();
    setInterval(refreshStatus, 60000);
  }

  boot();
})();
