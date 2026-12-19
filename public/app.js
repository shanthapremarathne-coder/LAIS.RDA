const app = document.querySelector("#app");
const navItems = [
  ["overview", "Overview", "⌂", "Workspace"],
  ["acquisitions", "Acquisitions", "▤"],
  ["workflow", "Statutory workflow", "◷", "Process"],
  ["workbench", "LAM 001–028 workbench", "▦", "Process"],
  ["lots", "Lots & tracing", "⌖"],
  ["claimants", "Claimants", "♙"],
  ["objections", "Objections & inquiry", "⚖"],
  ["valuation", "Valuation & awards", "◈"],
  ["compensation", "Compensation", "↗"],
  ["legal", "Appeals & legal", "§"],
  ["resettlement", "Possession & resettlement", "⌂"],
  ["integrations", "Simulated integrations", "⇄"],
  ["reports", "Reports & deadlines", "▤"],
  ["audit", "Audit trail", "≡"],
  ["users", "User management", "♙", "Administration"]
];
let sessionUser = null;
let appData = null;
let activeNav = "overview";
let modalHandler = null;
let userDirectoryState = { users: [], roles: [], loaded: false, loading: false, error: "" };

const escapeHtml = (value) => String(value ?? "").replace(/[&<>"']/g, (char) => ({
  "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;"
}[char]));
const roleLabel = (role) => appData?.roles?.find((item) => item.id === role)?.label || role;
const money = (value) => new Intl.NumberFormat("en-LK", { style: "currency", currency: "LKR", maximumFractionDigits: 0 }).format(value);
const dateLabel = (value) => value ? new Date(value).toLocaleDateString("en-GB", { day: "2-digit", month: "short", year: "numeric" }) : "—";
const initials = (name) => String(name || "").split(/\s+/).slice(0, 2).map((part) => part[0] || "").join("").toUpperCase();
const statusClass = (status) => {
  const value = String(status || "").toLowerCase();
  if (/not configured|pending/.test(value)) return "neutral";
  if (/objection|court|high|overdue|urgent/.test(value)) return "danger";
  if (/progress|review|pending|scheduled|inquiry/.test(value)) return "warning";
  if (/paid|complete|approved|acquired|resolved/.test(value)) return "neutral";
  return "blue";
};
const route = () => location.hash.replace(/^#\/?/, "") || "overview";
const visibleNavItems = () => navItems.filter(([id]) => id !== "users" || sessionUser?.role === "lands-division");

async function request(path, options = {}) {
  const response = await fetch(path, {
    credentials: "same-origin",
    headers: { "Content-Type": "application/json", ...(options.headers || {}) },
    ...options
  });
  const data = await response.json().catch(() => ({}));
  if (!response.ok) throw new Error(data.error || "The request could not be completed.");
  return data;
}

async function boot() {
  if (route() === "public-lookup") {
    try {
      const session = await request("/api/session");
      if (session.user.role === "public") {
        sessionUser = session.user;
        const status = await request("/api/claimant-status");
        renderLookup(status);
        return;
      }
    } catch { /* An unauthenticated visitor sees the claimant verification form. */ }
    renderLookup();
    return;
  }
  try {
    const session = await request("/api/session");
    sessionUser = session.user;
    if (sessionUser.mustChangePassword) {
      renderForcedPasswordChange();
      return;
    }
    if (sessionUser.role === "public") {
      location.hash = "#public-lookup";
      const status = await request("/api/claimant-status");
      renderLookup(status);
      return;
    }
    const data = await request("/api/app-data");
    appData = data.data;
    activeNav = visibleNavItems().some(([id]) => id === route()) ? route() : "overview";
    renderShell();
  } catch {
    renderLogin();
  }
}

function passwordMeetsStrength(password) {
  return password.length >= 12 && password.length <= 128 &&
    /[a-z]/.test(password) && /[A-Z]/.test(password) &&
    /\d/.test(password) && /[^A-Za-z0-9]/.test(password);
}

function renderForcedPasswordChange() {
  app.innerHTML = `<div class="login-wrap"><section class="login-aside"><div class="brand-lockup"><div class="brand-mark">L</div><div class="brand-name">LAIS.RDA<span class="brand-sub">Land Acquisition Information System</span></div></div><div class="login-message"><div class="eyebrow">Account security</div><h1>Set a new password.</h1><p>Your administrator issued a temporary password. Choose a strong password before continuing.</p></div><div class="login-foot">Demo environment · Passwords are stored as salted hashes</div></section><section class="login-main"><form class="login-card" id="forced-password-form"><div class="eyebrow" style="color:#60816e">Password required</div><h2>Secure your account</h2><p>Signed in as ${escapeHtml(sessionUser.email || sessionUser.name)}.</p><label class="label" for="forced-new-password">New password</label><input class="input" id="forced-new-password" name="newPassword" type="password" minlength="12" maxlength="128" autocomplete="new-password" required><label class="label" for="forced-confirm-password">Confirm new password</label><input class="input" id="forced-confirm-password" name="confirmPassword" type="password" minlength="12" maxlength="128" autocomplete="new-password" required><div class="demo-hint">Use 12–128 characters with uppercase, lowercase, a number, and a symbol.</div><div class="login-error" id="forced-password-error"></div><button class="btn btn-primary btn-block" type="submit">Set password and continue</button><button class="btn btn-outline btn-block" id="forced-logout" type="button">Sign out</button></form></section></div>`;
  document.querySelector("#forced-password-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    const form = event.currentTarget;
    const values = Object.fromEntries(new FormData(form).entries());
    const errorEl = document.querySelector("#forced-password-error");
    const button = form.querySelector('button[type="submit"]');
    errorEl.textContent = "";
    if (values.newPassword !== values.confirmPassword) { errorEl.textContent = "New passwords do not match."; return; }
    if (!passwordMeetsStrength(values.newPassword)) { errorEl.textContent = "Use 12–128 characters with uppercase, lowercase, a number, and a symbol."; return; }
    button.disabled = true;
    try {
      const response = await request("/api/change-password", { method: "POST", body: JSON.stringify({ newPassword: values.newPassword }) });
      sessionUser = response.user;
      appData = (await request("/api/app-data")).data;
      activeNav = "overview";
      location.hash = "#overview";
      renderShell();
    } catch (error) {
      errorEl.textContent = error.message;
      button.disabled = false;
    }
  });
  document.querySelector("#forced-logout").addEventListener("click", logout);
}

function renderLogin(errorMessage = "") {
  app.innerHTML = `
    <div class="login-wrap">
      <section class="login-aside">
        <div class="brand-lockup"><div class="brand-mark">L</div><div class="brand-name">LAIS.RDA<span class="brand-sub">Land Acquisition Information System</span></div></div>
        <div class="login-message">
          <div class="eyebrow">Road Development Authority · Sri Lanka</div>
          <h1>Land, handled with care.</h1>
          <p>A shared, auditable workspace for acquisition teams and the communities affected by infrastructure projects.</p>
          <div class="login-steps">
            <div class="login-step"><span class="step-dot">01</span> One clear view of every lot and stage</div>
            <div class="login-step"><span class="step-dot">02</span> Role-gated statutory decisions</div>
            <div class="login-step"><span class="step-dot">03</span> Claimant-first status and communication</div>
          </div>
        </div>
        <div class="login-foot">Demonstration environment · Fictional project and claimant records</div>
      </section>
      <section class="login-main">
        <form class="login-card" id="login-form">
          <div class="eyebrow" style="color:#60816e">Secure workspace</div>
          <h2>Welcome back</h2>
          <p>Sign in to continue to your acquisition workspace.</p>
          <label class="label" for="email-input">Staff email <span class="muted">(optional for seeded roles)</span></label>
          <input class="input" type="email" id="email-input" autocomplete="username" maxlength="254" placeholder="name@demo.lais.local">
          <label class="label" for="role-select">Choose a demonstration role</label>
          <select class="select" id="role-select" required>
            ${[
              ["acquisition-officer", "Acquisition Officer"], ["lands-division", "Lands Division"],
              ["highway-project", "Highway / Project"], ["survey", "Survey"], ["valuation", "Valuation"],
              ["line-ministry", "Line Ministry"], ["land-ministry", "Land Ministry"], ["legal", "Legal"], ["accounts", "Accounts"]
            ].map(([id, name]) => `<option value="${id}">${name}</option>`).join("")}
          </select>
          <label class="label" for="password-input">Password</label>
          <input class="input" type="password" id="password-input" autocomplete="current-password" required>
          <div class="demo-hint">Demo-only shared password: <strong>Demo-Only-NotASecret-2026!</strong>. Accounts use salted PBKDF2 hashes; change the password after sign-in. Never reuse this credential outside the local demo.</div>
          <div class="login-error" id="login-error">${escapeHtml(errorMessage)}</div>
          <button class="btn btn-primary btn-block" type="submit">Continue to workspace <span>→</span></button>
          <div class="sso-note">SSO-ready sign-in boundary · No external identity service is connected in this demo.</div>
          <a class="public-link" href="#public-lookup">Check claimant status →</a>
        </form>
      </section>
    </div>`;
  document.querySelector("#login-form").addEventListener("submit", async (event) => {
    event.preventDefault();
    const button = event.currentTarget.querySelector("button");
    button.disabled = true;
    try {
      await request("/api/login", { method: "POST", body: JSON.stringify({ email: document.querySelector("#email-input").value, role: document.querySelector("#role-select").value, password: document.querySelector("#password-input").value }) });
      location.hash = "#overview";
      await boot();
    } catch (error) {
      document.querySelector("#login-error").textContent = error.message;
      button.disabled = false;
    }
  });
}

function renderLookup(claimantStatus = null) {
  const resultMarkup = claimantStatus ? `
    <div class="lookup-result">
      <div class="lookup-reference">${escapeHtml(claimantStatus.claimantName)} · ${escapeHtml(claimantStatus.claimReference)}</div>
      <div class="lookup-result-grid"><div><small>Current status</small><strong>${escapeHtml(claimantStatus.status)}</strong></div><div><small>Lot reference</small><strong>${escapeHtml(claimantStatus.lotReference)}</strong></div><div><small>Preferred language</small><strong>${escapeHtml(claimantStatus.preferredLanguage)}</strong></div></div>
      <div class="muted small">Updated ${escapeHtml(dateLabel(claimantStatus.lastUpdated))}</div><p class="muted small">${escapeHtml(claimantStatus.message)}</p>
    </div><button class="btn btn-outline btn-block" id="claimant-logout" type="button">Sign out of claimant view</button>` : `
    <label class="label" for="nic-input">National Identity Card number</label>
    <input id="nic-input" class="input" autocomplete="off" placeholder="e.g. 000000000V" required>
    <div class="notice-box" style="margin-top:13px">This demo verifies the NIC server-side, then creates a claimant-scoped session. It displays only the verified claimant's status; no real claimant data should be used.</div>
    <div class="login-error" id="lookup-error"></div>
    <button class="btn btn-primary btn-block" type="submit">Verify and view my claim</button>
    <div class="demo-hint">Fictional demo NIC: 000000000V</div>`;
  app.innerHTML = `
    <div class="login-wrap">
      <section class="login-aside">
        <div class="brand-lockup"><div class="brand-mark">L</div><div class="brand-name">LAIS.RDA<span class="brand-sub">Public claimant service</span></div></div>
        <div class="login-message"><div class="eyebrow">A clear view of your claim</div><h1>Your claim, in view.</h1><p>Check a demonstration acquisition claim using your National Identity Card number. Only limited status details are shown.</p></div>
        <div class="login-foot">Demo records only · Never use this service for a real claim.</div>
      </section>
      <section class="login-main">
        <div class="lookup-wrap">
          <div class="card lookup-card">
            <h2 class="section-title" style="font-size:18px">${claimantStatus ? "Your claim status" : "Check claim status"}</h2>
            <p class="muted small">${claimantStatus ? "Authenticated claimant view · limited to your verified demo record." : "Enter the NIC used for your claim. The demo accepts only fictional seeded records."}</p>
            ${claimantStatus ? resultMarkup : `<form id="lookup-form">${resultMarkup}</form>`}
            <a class="public-link" href="#login">Staff sign in →</a>
          </div>
        </div>
      </section>
    </div>`;
  document.querySelector("#claimant-logout")?.addEventListener("click", async () => {
    try { await request("/api/logout", { method: "POST", body: "{}" }); } catch { /* Local demo session may expire. */ }
    sessionUser = null;
    renderLookup();
  });
  document.querySelector("#lookup-form")?.addEventListener("submit", async (event) => {
    event.preventDefault();
    const errorEl = document.querySelector("#lookup-error");
    errorEl.textContent = "";
    try {
      const identity = await request("/api/claimant-login", { method: "POST", body: JSON.stringify({ nic: document.querySelector("#nic-input").value }) });
      sessionUser = identity.user;
      const result = await request("/api/claimant-status");
      renderLookup(result);
    } catch (error) {
      if (errorEl) errorEl.textContent = error.message;
    }
  });
}

function renderShell() {
  if (!sessionUser || !appData) return renderLogin();
  const allowedNavItems = visibleNavItems();
  const current = allowedNavItems.find(([id]) => id === activeNav);
  const openObjectionCount = appData.objections.filter((item) => !/resolved|closed|complete/i.test(item.status)).length;
  app.innerHTML = `
    <div class="app-shell">
      <aside class="sidebar" id="sidebar">
        <a class="sidebar-brand" href="#overview"><div class="brand-mark">L</div><div><strong>LAIS.RDA</strong><span>Acquisition workspace</span></div></a>
        <div class="nav-label">Workspace</div>
        <nav class="nav-list" aria-label="Main navigation">
          ${allowedNavItems.map(([id, label, icon]) => `<button class="nav-item ${id === activeNav ? "active" : ""}" data-nav="${id}"${id === "objections" ? ' aria-label="Objections and inquiry"' : ""}><span class="nav-icon">${icon}</span>${label}${id === "objections" && openObjectionCount ? `<span class="nav-count">${openObjectionCount}</span>` : ""}</button>`).join("")}
        </nav>
        <div class="sidebar-bottom">
          <div class="project-switch"><small>ACTIVE PROJECT</small><strong>${escapeHtml(appData.project.id)} · Matara</strong></div>
          <div class="environment-tag">Demo environment · Role: ${escapeHtml(sessionUser.roleLabel)}</div>
        </div>
      </aside>
      <section class="main-area">
        <header class="topbar">
          <div style="display:flex;align-items:center;gap:10px"><button class="mobile-menu" id="mobile-menu" aria-label="Open navigation">☰</button><div class="crumb">Workspace <span class="muted">/</span> <strong>${escapeHtml(current?.[1] || "Overview")}</strong></div></div>
          <div class="top-actions">
            <div class="search-wrap"><span class="search-icon">⌕</span><input id="global-search" class="search-input" placeholder="Search lots, claims…" aria-label="Search lots or claims"></div>
            <button class="icon-button" title="Deadlines and notifications" aria-label="Deadlines and notifications" data-nav="reports">♧</button>
            <div class="user-menu"><div class="avatar">${escapeHtml(sessionUser.initials)}</div><div class="user-name">${escapeHtml(sessionUser.name)}<span class="user-role">${escapeHtml(sessionUser.roleLabel)}</span></div><button class="icon-button" data-action="change-password" title="Change password" aria-label="Change password">⚿</button><button class="icon-button" id="logout-button" title="Sign out" aria-label="Sign out">↪</button></div>
          </div>
        </header>
        <main class="content" id="page-content">${renderPage()}</main>
      </section>
    </div>`;
  document.querySelector("#mobile-menu").addEventListener("click", () => document.querySelector("#sidebar").classList.toggle("open"));
  document.querySelector("#logout-button").addEventListener("click", logout);
  const search = document.querySelector("#global-search");
  search?.addEventListener("input", () => {
    const query = search.value.toLowerCase();
    if (!query) return;
    if ((appData.lots || []).some((lot) => lot.id.toLowerCase().includes(query) || lot.owner.toLowerCase().includes(query))) {
      activeNav = "lots";
      location.hash = "#lots";
      renderShell();
      document.querySelector("#lot-filter").value = search.value;
      document.querySelector("#lot-filter").dispatchEvent(new Event("input"));
    } else if ((appData.claimants || []).some((claimant) => claimant.name.toLowerCase().includes(query) || claimant.id.toLowerCase().includes(query))) {
      activeNav = "claimants";
      location.hash = "#claimants";
      renderShell();
      document.querySelector("#claimant-filter").value = search.value;
      document.querySelector("#claimant-filter").dispatchEvent(new Event("input"));
    }
  });
  bindPageActions();
}

function pageHead(title, description, actions = "") {
  return `<div class="page-head"><div><h1>${title}</h1><p>${description}</p></div><div class="head-actions">${actions}</div></div>`;
}
function button(label, action, kind = "outline", extra = "") {
  return `<button class="btn btn-${kind}" data-action="${action}" ${extra}>${label}</button>`;
}
function pill(status, extra = "") {
  return `<span class="status-pill ${statusClass(status)} ${extra}">${escapeHtml(status)}</span>`;
}
function project() { return appData.project; }
function completedStages() {
  return appData.stages.filter((stage) => stage.status === "complete" && (stage.branch !== "expedited" || project().route === "expedited")).length;
}
function overallProgress() {
  const applicable = appData.stages.filter((stage) => (stage.branch !== "expedited" || project().route === "expedited") && stage.status !== "not_configured");
  return Math.round(completedStages() / applicable.length * 100);
}

function renderPage() {
  switch (activeNav) {
    case "overview": return overviewPage();
    case "acquisitions": return acquisitionsPage();
    case "workflow": return workflowPage();
    case "workbench": return workbenchPage();
    case "lots": return lotsPage();
    case "claimants": return claimantsPage();
    case "objections": return objectionsPage();
    case "valuation": return valuationPage();
    case "compensation": return compensationPage();
    case "legal": return legalPage();
    case "resettlement": return resettlementPage();
    case "integrations": return integrationsPage();
    case "reports": return reportsPage();
    case "audit": return auditPage();
    case "users": return userManagementPage();
    default: return overviewPage();
  }
}

function overviewPage() {
  const p = project();
  const stages = appData.stages.filter((stage) => stage.status === "complete" && (stage.branch !== "expedited" || p.route === "expedited")).slice(-4).reverse();
  const initiationDate = appData.stages.find((stage) => stage.id === "initiation")?.date;
  const pendingReminders = appData.notifications.filter((item) => /pending|overdue/i.test(item.status)).length;
  const openLotIssues = (appData.issueRecords || []).filter((item) => item.status === "Open").length;
  const attentionItems = pendingReminders + openLotIssues;
  const attentionDetails = [
    pendingReminders ? `${pendingReminders} pending reminder${pendingReminders === 1 ? "" : "s"}` : "",
    openLotIssues ? `${openLotIssues} open lot issue${openLotIssues === 1 ? "" : "s"}` : ""
  ].filter(Boolean).join(" · ");
  const riskProfile = ["Low", "Medium", "High"].map((risk) => ({
    risk,
    count: appData.lots.filter((lot) => lot.risk === risk).length,
    color: risk === "High" ? "#d46d5c" : risk === "Medium" ? "#d8aa4d" : "#4f9b72"
  }));
  const maxRiskCount = Math.max(1, ...riskProfile.map((item) => item.count));
  const chart = riskProfile.map((item) => `<div class="chart-column"><div class="chart-bar" style="height:${Math.max(4, item.count / maxRiskCount * 100)}%;background:${item.color}"></div><small>${escapeHtml(item.risk)} · ${item.count}</small></div>`).join("");
  return `
    ${pageHead("Good morning, " + escapeHtml(sessionUser.name.split(" ")[0]), "Your acquisition portfolio at a glance.", `${button("＋ New acquisition", "new-acquisition", "primary")}`)}
    <div class="alert-banner"><span class="alert-symbol">◷</span><div><strong>${attentionItems ? `${attentionItems} items need attention` : "No pending items need attention"}</strong>${attentionDetails ? ` · ${escapeHtml(attentionDetails)}` : ""}</div><button class="btn btn-outline" style="margin-left:auto;padding:7px 9px" data-nav="${openLotIssues ? "lots" : "reports"}">Review items →</button></div>
    <div class="stats-grid">
      ${statCard("Total acquisition area", `${p.areaHa} ha`, "Across " + p.lotsTotal + " project lots", "⌖")}
      ${statCard("Seeded acquired total", `${p.lotsAcquired} / ${p.lotsTotal}`, "Fictional project baseline from seed data", "▧")}
      ${statCard("Claims in progress", appData.claimants.length, "Across active claimant records", "♙")}
      ${statCard("Project allocation", money(p.budgetLkr), "Approved project budget", "◈")}
    </div>
    <div class="dashboard-grid">
      <section class="card">
        <div class="card-heading"><h2>Acquisition progress</h2><span>${escapeHtml(p.id)} · ${escapeHtml(p.district)} District</span></div>
        <div class="progress-wrap"><div class="progress-copy"><strong>${overallProgress()}%</strong><span>${completedStages()} of ${appData.stages.filter((stage) => (stage.branch !== "expedited" || p.route === "expedited") && stage.status !== "not_configured").length} configured statutory milestones completed</span></div><div class="progress-track"><div class="progress-fill" style="width:${overallProgress()}%"></div></div><div class="progress-legend"><span>Initiated ${escapeHtml(dateLabel(initiationDate))}</span><span>${p.targetDate ? `Target ${escapeHtml(dateLabel(p.targetDate))}` : "Target date not configured"}</span></div></div>
        <div class="card-heading"><h2>Lot risk profile</h2><span>Saved lot records only</span></div><div class="chart">${chart}</div><div class="chart-caption"><span>Risk classification across registered demo lots</span><strong>${appData.lots.length} lots tracked</strong></div>
      </section>
      <section class="card">
        <div class="card-heading"><h2>Current project</h2><span class="route-label">${p.route === "expedited" ? "SECTION 38A ROUTE" : "NORMAL ROUTE"}</span></div>
        <div class="card-pad">
          <div style="font:700 15px Manrope,sans-serif;line-height:1.35">${escapeHtml(p.name)}</div>
          <div class="muted small" style="margin-top:5px">${escapeHtml(p.agency)} · ${escapeHtml(p.division)}, ${escapeHtml(p.district)}</div>
          <div class="detail-grid">
            <div class="detail-item"><small>SLRAMS reference</small><strong>${escapeHtml(p.slramsId)}</strong></div>
            <div class="detail-item"><small>Road / project</small><strong>${escapeHtml(p.road)}</strong></div>
            <div class="detail-item"><small>Current stage</small><strong>${escapeHtml(p.phase)}</strong></div>
            <div class="detail-item"><small>Project area</small><strong>${p.areaHa} ha</strong></div>
          </div>
          <div class="notice-box">Statutory sequence is enforced by role and prerequisite. Stage actions are recorded in the audit trail.</div>
          <button class="btn btn-light" data-nav="workflow" style="margin-top:13px">View statutory workflow →</button>
        </div>
      </section>
    </div>
    <div class="two-column">
      <section class="card map-card"><div class="card-heading"><h2>Lot overview</h2><button class="btn btn-outline" data-nav="lots" style="padding:6px 9px;font-size:9px">Explore lots →</button></div>${lotMap()}</section>
      <section class="card"><div class="card-heading"><h2>Recent milestones</h2><button class="btn btn-outline" data-nav="audit" style="padding:6px 9px;font-size:9px">Audit trail →</button></div><div class="stage-list">${stages.map((stage) => `<div class="stage-row"><span class="stage-symbol">✓</span><div><strong>${escapeHtml(stage.label)}</strong><small>${escapeHtml(stage.owner)}</small></div><span class="stage-status">${escapeHtml(dateLabel(stage.date))}</span></div>`).join("")}</div></section>
    </div>
    <section class="card"><div class="card-heading"><h2>Lots requiring attention</h2><button class="btn btn-outline" data-nav="lots" style="padding:6px 9px;font-size:9px">View all lots →</button></div>${lotTable(appData.lots.filter((lot) => ["High", "Medium"].includes(lot.risk)).slice(0, 5))}</section>`;
}

function statCard(label, value, foot, icon) {
  return `<div class="card stat-card"><div class="stat-head">${label}<span class="stat-icon">${icon}</span></div><div class="stat-value">${escapeHtml(value)}</div><div class="stat-foot"><span class="trend">↗</span> ${escapeHtml(foot)}</div></div>`;
}

function lotMap() {
  const points = appData.lots.map((lot) => {
    const [x, y] = lot.coordinates;
    const color = lot.risk === "High" ? "#d46d5c" : lot.risk === "Medium" ? "#d8aa4d" : "#4f9b72";
    return `<g class="map-lot" data-lot="${escapeHtml(lot.id)}" tabindex="0" role="button" aria-label="${escapeHtml(lot.id + " " + lot.status)}"><circle cx="${x}%" cy="${y}%" r="8" fill="${color}" opacity=".18"/><circle cx="${x}%" cy="${y}%" r="3.1" fill="${color}"/><title>${escapeHtml(lot.id)} · ${escapeHtml(lot.status)}</title></g>`;
  }).join("");
  return `<div class="map-wrap"><svg class="lot-map" viewBox="0 0 100 100" preserveAspectRatio="none" role="img" aria-label="Schematic lot map. Not a cadastral or legal survey."><path d="M5 46 Q23 28 40 39 T72 30 T96 38 M10 68 Q28 52 49 67 T89 59 M18 14 Q21 38 14 92 M42 8 Q49 34 43 92 M68 12 Q61 48 73 91 M86 10 Q79 48 92 90" fill="none" stroke="#d7e1d7" stroke-width=".8" stroke-dasharray="2 1.7"/><path d="M3 53 Q25 35 40 46 T71 37 T98 45" fill="none" stroke="#92b9a2" stroke-width="2.2" stroke-linecap="round"/>${points}</svg><div class="map-legend"><span><i class="legend-dot" style="background:#4f9b72"></i>On track</span><span><i class="legend-dot" style="background:#d8aa4d"></i>Needs review</span><span><i class="legend-dot" style="background:#d46d5c"></i>High risk</span><span style="margin-left:auto">Schematic view · Not for legal use</span></div></div>`;
}

function lotTable(lots) {
  if (!lots.length) return `<div class="empty-state">No matching lots found.</div>`;
  return `<div class="table-wrap"><table class="table"><thead><tr><th>Lot reference</th><th>Owner / claimant</th><th>Survey plan</th><th>Area</th><th>Current stage</th><th>Risk</th></tr></thead><tbody>${lots.map((lot) => `<tr data-lot-row="${escapeHtml(lot.id)}" tabindex="0" role="button" aria-label="Open details for ${escapeHtml(lot.id)}"><td><span class="text-link">${escapeHtml(lot.id)}</span></td><td>${escapeHtml(lot.owner)}</td><td>${escapeHtml(lot.plan)}</td><td>${lot.area.toFixed(2)} ha</td><td>${escapeHtml(lot.stage)}</td><td>${pill(lot.risk)}</td></tr>`).join("")}</tbody></table></div>`;
}

function acquisitionsPage() {
  const p = project();
  return `${pageHead("Acquisitions", "Projects, schemes, road references and parcel progress.", button("＋ New acquisition", "new-acquisition", "primary"))}
    <div class="stats-grid">${statCard("Active projects", "1", "Selected local demo project", "▤")}${statCard("Registered lot records", `${appData.lots.length} / ${p.lotsTotal}`, "Current demo register / project total", "⌖")}${statCard("Seeded acquired total", p.lotsAcquired, "Project baseline from fictional seed data", "✓")}${statCard("Expedited route", p.route === "expedited" ? "1" : "0", "Selected project route", "◷")}</div>
    <div class="toolbar"><div class="toolbar-group"><select class="filter-select"><option>All projects</option><option>Active</option><option>Closed</option></select><select class="filter-select"><option>All routes</option><option>Normal</option><option>Expedited · 38A</option></select></div>${button("Export list", "export", "outline")}</div>
    <section class="card"><div class="card-heading"><h2>Project register</h2><span>Showing selected demonstration project</span></div>
    <div class="table-wrap"><table class="table"><thead><tr><th>Project / reference</th><th>Agency</th><th>District</th><th>Lots</th><th>Route</th><th>Current stage</th><th>Progress</th></tr></thead><tbody><tr><td><a href="#workflow" class="text-link">${escapeHtml(p.name)}</a><div class="muted small">${escapeHtml(p.id)} · SLRAMS ${escapeHtml(p.slramsId)}</div></td><td>${escapeHtml(p.agency)}</td><td>${escapeHtml(p.district)}</td><td>${p.lotsAcquired}/${p.lotsTotal}</td><td><span class="route-label">${p.route === "expedited" ? "38A EXPEDITED" : "NORMAL"}</span></td><td>${escapeHtml(p.phase)}</td><td>${overallProgress()}%</td></tr></tbody></table></div></section>
    <section class="card" style="margin-top:14px"><div class="card-heading"><h2>New initiation requests</h2><span>${appData.acquisitionRequests.length} saved demo requests</span></div>${appData.acquisitionRequests.length ? `<div class="table-wrap"><table class="table"><thead><tr><th>Reference</th><th>Summary</th><th>Status</th><th>Due</th><th>Actor</th></tr></thead><tbody>${appData.acquisitionRequests.map((item) => `<tr><td>${escapeHtml(item.reference || item.id)}</td><td>${escapeHtml(item.summary)}</td><td>${pill(item.status)}</td><td>${escapeHtml(dateLabel(item.dueDate))}</td><td>${escapeHtml(item.actor)}</td></tr>`).join("")}</tbody></table></div>` : `<div class="empty-hint">Use “New acquisition” to persist an initiation/design request.</div>`}</section>`;
}

function workbenchPage() {
  const groups = [...new Set(appData.workAreas.map((area) => area.group))];
  return `${pageHead("LAM 001–028 workbench", "Persistent demo registers for the supplied acquisition process areas. Statutory mappings remain subject to authorized review.", `<span class="route-label">LOCAL JSON STORE · DEMO ONLY</span>`)}
    <div class="alert-banner"><span class="alert-symbol">§</span><div><strong>All 28 process areas are navigable.</strong> Entries persist in the local JSON store and are role-gated. Notices, deadlines, integration responses and legal rules shown here are prototype controls, not legal advice.</div></div>
    ${groups.map((group) => `<section class="work-area-group"><div class="work-area-heading"><h2>${escapeHtml(group)}</h2><span>${appData.workAreas.filter((area) => area.group === group).length} areas</span></div><div class="work-area-grid">${appData.workAreas.filter((area) => area.group === group).map(workAreaCard).join("")}</div></section>`).join("")}
    <section class="card" style="margin-top:16px"><div class="card-heading"><h2>Recent workflow records</h2><span>${appData.workItems.length} saved demo actions</span></div>${workItemTable(appData.workItems.slice(0, 12))}</section>`;
}

function workAreaCard(area) {
  const count = appData.workItems.filter((item) => item.areaId === area.id).length;
  const permitted = area.roles.includes(sessionUser.role);
  return `<article class="card work-area-card"><div class="work-area-meta"><span>${escapeHtml(area.id)}</span>${pill(count ? `${count} record${count === 1 ? "" : "s"}` : "Ready")}</div><h3>${escapeHtml(area.title)}</h3><p>${escapeHtml(area.description)}</p><div class="work-area-details"><span>Owner: ${escapeHtml(area.roles.map(roleLabel).join(", "))}</span><span>Demo system: ${escapeHtml(area.integration)}</span></div><button class="btn ${permitted ? "btn-outline" : "btn-light"}" data-work-area="${escapeHtml(area.id)}" ${permitted ? "" : "disabled"}>${permitted ? "Open register" : "Role restricted"} →</button></article>`;
}

function workItemTable(items) {
  if (!items.length) return `<div class="empty-state">No workflow actions recorded yet. Open a process area to create the first persistent demo record.</div>`;
  return `<div class="table-wrap"><table class="table"><thead><tr><th>Area</th><th>Action</th><th>Lot / reference</th><th>Summary</th><th>Status</th><th>Actor</th><th>Recorded</th></tr></thead><tbody>${items.map((item) => `<tr><td><strong>${escapeHtml(item.areaId)}</strong><div class="muted small">${escapeHtml(item.areaTitle)}</div></td><td>${escapeHtml(item.action)}</td><td>${escapeHtml(item.lot || item.reference || "—")}</td><td>${escapeHtml(item.summary)}</td><td>${pill(item.status)}</td><td>${escapeHtml(item.actor)}</td><td>${escapeHtml(dateLabel(item.createdAt))}</td></tr>`).join("")}</tbody></table></div>`;
}

const workflowFieldLabels = {
  reference: "Reference", dueDate: "Due date", slramsId: "SLRAMS project reference", roadCode: "Road code",
  owner: "Owner / claimant label", area: "Lot area (hectares)", landUse: "Land use", matter: "Legal matter",
  claimType: "Claim type", nominee: "Nominee / authorization",
  chainageStart: "Chainage start", chainageEnd: "Chainage end", dsDivision: "DS division",
  authorityOne: "Line Ministry authority decision", authorityTwo: "Lands Division authority decision", dsConsent: "Divisional Secretary consent",
  lot: "Lot reference", plan: "Survey plan", damageType: "Damage / impact type",   evidence: "Evidence notes",
  noticeDate: "Notice date", route: "Acquisition route", gazetteReference: "Gazette reference", publicationDate: "Publication date",
  language: "Preferred / publication language", publicationChannel: "Publication channel", date: "Date",
  documentReference: "Document reference", claimantName: "Claimant name", claimType: "Claim type", nominee: "Nominee / authorization",
  hearingDate: "Hearing date", filedDate: "Filed date", attendance: "Attendance", outcome: "Outcome / finding", noticeReference: "Notice reference",
  caseNumber: "Court case number", nextDate: "Next court / review date", valuationReference: "Valuation request reference",
  valuationAmount: "Valuation amount (LKR)", reportReference: "Valuation report reference", summary: "Notes / decision summary",
  awardReference: "Award reference", amount: "Amount (LKR)", reviewLevel: "Review level", caseReference: "Case reference",
  decision: "Decision", appealStatus: "Appeal status", recordId: "Open appeal record ID to resolve",
  court: "Court", depositDate: "Deposit date", acceptance: "Claimant acceptance", voucherReference: "Voucher reference",
  paymentDate: "Payment date", possessionDate: "Possession date", principalAmount: "Compensation principal (LKR)",
  interestRate: "Demo annual interest rate (%)", compensationDueDate: "Compensation due date", household: "Household reference",
  assignment: "Assignment type", sourceLot: "Source lot", destinationLot: "Destination lot", reason: "Reason",
  vestingReference: "Vesting reference", assetReference: "Fixed-asset reference", completionDate: "Completion date",
  courtReference: "Court reference", divestingReason: "Divesting basis", decisionDate: "Decision date",
  retentionUntil: "Retention until", releaseReason: "Release reason", approval: "Release approval",
  integration: "Simulated integration", status: "Demo status", reportType: "Report type", fromDate: "From date",
  toDate: "To date", format: "Export format", documentType: "Document type", deliveryDate: "Delivery date",
  notificationType: "Notification type", recipientRole: "Recipient role", message: "Message", issueType: "Issue type",
  claimantReference: "Claim reference", tracingType: "Tracing type",
  priority: "Priority", owner: "Responsible role", lateClaim: "Late claim?"
};
const workflowActionChoices = {
  "LAM-002": ["record", "validate"], "LAM-003": ["record", "approve"], "LAM-006": ["record", "approve"], "LAM-010": ["record", "schedule"],
  "LAM-013": ["record", "approve"], "LAM-014": ["record", "award"], "LAM-015": ["appeal", "resolve", "close"],
  "LAM-016": ["record", "deposit"], "LAM-017": ["record", "pay", "simulate"], "LAM-018": ["record", "take-possession"],
  "LAM-019": ["record", "swap"], "LAM-020": ["record", "vest"], "LAM-021": ["record", "divest"],
  "LAM-022": ["record", "retain", "release"], "LAM-023": ["record", "simulate"], "LAM-024": ["record", "report"]
};
const workflowFieldOptions = {
  authorityOne: ["Pending", "Approved", "Declined"], authorityTwo: ["Pending", "Approved", "Declined"],
  dsConsent: ["Not required", "Pending", "Granted", "Declined"], route: ["normal", "expedited"],
  tracingType: ["Initial tracing", "Advanced tracing", "Preliminary plan update"],
  language: ["Sinhala", "Tamil", "English"], publicationChannel: ["Gazette", "Newspaper", "Notice board", "Other"],
  acceptance: ["Accepted", "Disputed", "Not received"], approval: ["Pending", "Approved", "Rejected"],
  appealStatus: ["Open", "Resolved"], priority: ["Low", "Medium", "High"], format: ["CSV", "Register entry"],
  lateClaim: ["No", "Yes"]
};

function workflowField(field, preset = {}) {
  const label = workflowFieldLabels[field] || field;
  if (workflowFieldOptions[field]) {
    const selectedValue = preset[field] ?? (field === "route" ? project().route : "");
    return `<label class="label" for="work-${field}">${escapeHtml(label)}</label><select class="select" id="work-${field}" name="${escapeHtml(field)}">${workflowFieldOptions[field].map((value) => `<option value="${escapeHtml(value)}" ${selectedValue === value ? "selected" : ""}>${escapeHtml(value)}</option>`).join("")}</select>`;
  }
  if (field === "lot" || field === "sourceLot" || field === "destinationLot") {
    return `<label class="label" for="work-${field}">${escapeHtml(label)}</label><input class="input" id="work-${field}" name="${escapeHtml(field)}" value="${escapeHtml(preset[field] || "")}" placeholder="e.g. LOT-001">`;
  }
  const type = /Date$|^date$/.test(field) ? "date" : field === "area" || /Amount$|^amount$|Rate$/.test(field) ? "number" : "text";
  const required = ["reference", "slramsId", "roadCode", "chainageStart", "chainageEnd", "dsDivision", "lot", "noticeDate", "hearingDate", "reportReference", "awardReference", "caseReference", "amount", "voucherReference", "possessionDate", "integration", "reportType", "claimantName", "claimType", "plan", "owner", "area", "documentType", "documentReference"].includes(field);
  return `<label class="label" for="work-${field}">${escapeHtml(label)}</label><input class="input" id="work-${field}" name="${escapeHtml(field)}" type="${type}" ${type === "number" ? 'min="0" step="any"' : ""} value="${escapeHtml(preset[field] || "")}" ${required ? "required" : ""}>`;
}

function openWorkArea(areaId, preset = {}) {
  const area = appData.workAreas.find((item) => item.id === areaId);
  if (!area) return;
  const actions = workflowActionChoices[area.id] || ["record", "submit", "close"];
  const pendingAuthority = area.id === "LAM-003"
    ? appData.workItems.find((item) => item.areaId === "LAM-003" && item.status === "Pending Lands Division approval")
    : null;
  const fieldPreset = { ...(pendingAuthority?.fields || {}), ...preset };
  const fields = area.fields.map((field) => workflowField(field, fieldPreset)).join("");
  const records = appData.workItems.filter((item) => item.areaId === area.id).slice(0, 4);
  const documentRecords = area.id === "LAM-025" ? appData.documentRecords : [];
  const attachmentField = area.id === "LAM-025" ? `<label class="label" for="work-attachment">Attach a document (optional · PDF, PNG, JPEG or UTF-8 text · 5 MiB maximum)</label><input class="input" id="work-attachment" name="attachment" type="file" accept=".pdf,.png,.jpg,.jpeg,.txt">` : "";
  const savedDocuments = documentRecords.slice(0, 4).map((item) => `<div class="document-row"><span>${escapeHtml(item.documentType)} · ${escapeHtml(item.fileName || item.documentReference)} · ${escapeHtml(item.language)}</span>${item.metadataOnly ? pill("Metadata only") : `<button class="btn btn-outline" type="button" data-document-download="${escapeHtml(item.id)}">Download</button>`}</div>`).join("");
  const message = area.id === "LAM-025"
    ? "Optional attachments are stored in the local demo data directory and are available only to authorized document roles. Use fictional, non-sensitive files."
    : area.id === "LAM-003"
      ? "Line Ministry records the first approval. Lands Division must record the distinct second decision; Western Province DS consent is checked before final approval."
    : "Records persist locally and external system results are simulated. The minimum inquiry notice is a configurable 14-day demo policy, not a statutory rule.";
  openModal(`Record · ${area.id}`, `<p class="muted small">${escapeHtml(area.title)}. ${escapeHtml(area.description)}</p><label class="label" for="work-action">Action</label><select class="select" id="work-action" name="action">${actions.map((action) => `<option value="${escapeHtml(action)}" ${preset.action === action ? "selected" : ""}>${escapeHtml(action.replace(/-/g, " "))}</option>`).join("")}</select>${fields}${attachmentField}<div class="notice-box" style="margin-top:13px">${message}</div>${savedDocuments ? `<h3 class="section-title" style="margin-top:16px">Saved documents</h3>${savedDocuments}` : ""}${records.length ? `<h3 class="section-title" style="margin-top:16px">Recent records</h3>${records.map((item) => `<div class="document-row"><span>${escapeHtml(item.action)} · ${escapeHtml(item.summary)}</span>${pill(item.status)}</div>`).join("")}` : ""}`, (values) => saveWorkItem(area.id, values), "Save demo record");
}

async function saveWorkItem(areaId, values) {
  const action = String(values.action || "record");
  const file = values.attachment instanceof File && values.attachment.size > 0 ? values.attachment : null;
  delete values.action;
  delete values.attachment;
  try {
    if (file && file.size > 5 * 1024 * 1024) throw new Error("Choose a file no larger than 5 MiB.");
    let attachment;
    if (file) {
      const dataUrl = await new Promise((resolve, reject) => {
        const reader = new FileReader();
        reader.onload = () => resolve(String(reader.result));
        reader.onerror = () => reject(new Error("The selected document could not be read."));
        reader.readAsDataURL(file);
      });
      attachment = { fileName: file.name, contentType: file.type, data: dataUrl.split(",")[1] };
    }
    const response = await request("/api/work-items", { method: "POST", body: JSON.stringify({ areaId, action, fields: values, attachment }) });
    appData = response.data;
    showToast(response.message);
    renderShell();
  } catch (error) {
    showToast(error.message, true);
  }
}

function integrationsPage() {
  return `${pageHead("Simulated integrations", "Local adapters show the shape of an agency exchange without contacting external systems.", `<span class="route-label">NO NETWORK CALLS</span>`)}
    <div class="alert-banner"><span class="alert-symbol">⇄</span><div><strong>Simulation only.</strong> Each run is written to the local integration log with an explicit externalCallMade=false marker. No credentials or external services are used.</div></div>
    <div class="integration-grid">${appData.integrationProviders.map((provider) => {
      const event = appData.integrationEvents.find((item) => item.provider === provider.name);
      const canSimulate = appData.workAreas.find((area) => area.id === "LAM-023").roles.includes(sessionUser.role);
      return `<article class="card integration-card"><div class="work-area-meta"><span>${escapeHtml(provider.name)}</span>${pill(event ? event.status : "Not connected")}</div><h3>${escapeHtml(provider.purpose)}</h3><p>Simulated demo adapter · no external endpoint configured.</p>${event ? `<div class="muted small">Last simulated: ${escapeHtml(dateLabel(event.at))} · ${escapeHtml(event.reference || "No reference")}</div>` : `<div class="muted small">No simulation run yet.</div>`}<button class="btn btn-outline" data-simulate-integration="${escapeHtml(provider.name)}" ${canSimulate ? "" : "disabled"}>${canSimulate ? "Run local simulation" : "Role restricted"}</button></article>`;
    }).join("")}</div>
    <section class="card" style="margin-top:16px"><div class="card-heading"><h2>Integration event log</h2><span>${appData.integrationEvents.length} simulated events</span></div>${appData.integrationEvents.length ? `<div class="table-wrap"><table class="table"><thead><tr><th>Provider</th><th>Reference</th><th>Result</th><th>Actor</th><th>Time</th><th>External call</th></tr></thead><tbody>${appData.integrationEvents.map((event) => `<tr><td>${escapeHtml(event.provider)}</td><td>${escapeHtml(event.reference || "—")}</td><td>${escapeHtml(event.message)}</td><td>${escapeHtml(event.actor)}</td><td>${escapeHtml(dateLabel(event.at))}</td><td>${event.externalCallMade ? "Yes" : "No"}</td></tr>`).join("")}</tbody></table></div>` : `<div class="empty-state">No simulated integrations have been run.</div>`}</section>`;
}

function reportsPage() {
  return `${pageHead("Reports & deadlines", "Live demo reports from the local project registers and deadline reminders.", button("＋ Record report request", "report-request", "primary"))}
    <div class="report-grid">${[
      ["lots", "Lot / road register"], ["claims", "Claim and language register"], ["payments", "Voucher / payment register"], ["workflow", "Workflow and audit register"]
    ].map(([kind, label]) => `<article class="card report-card"><h3>${escapeHtml(label)}</h3><p>Export fictional demo records as CSV.</p><button class="btn btn-outline" data-export-report="${kind}">Download CSV</button></article>`).join("")}</div>
    <section class="card" style="margin-top:16px"><div class="card-heading"><h2>Upcoming reminders</h2><span>${appData.notifications.length} demo notifications</span></div><div class="table-wrap"><table class="table"><thead><tr><th>Reminder</th><th>Reference</th><th>Due</th><th>Recipient role</th><th>Status</th></tr></thead><tbody>${appData.notifications.map((item) => `<tr><td>${escapeHtml(item.title)}</td><td>${escapeHtml(item.reference)}</td><td>${escapeHtml(dateLabel(item.dueDate))}</td><td>${escapeHtml(roleLabel(item.recipientRole))}</td><td>${pill(item.status)}</td></tr>`).join("")}</tbody></table></div></section>
    <div class="notice-box" style="margin-top:13px">Report contents are limited to this fictional project. Do not treat generated dates, deadlines or statutory calculations as legal advice.</div>`;
}

function workflowPage() {
  const applicable = appData.stages.filter((stage) => stage.branch !== "expedited" || project().route === "expedited");
  const isCurrentRole = (stage) => stage.roles.includes(sessionUser.role);
  let lastGroup = "";
  const htmlGroups = applicable.map((stage) => {
    const heading = stage.group === lastGroup ? "" : `<div class="workflow-group-title">${escapeHtml(stage.group)}</div>`;
    lastGroup = stage.group;
    return `${heading}<div class="workflow-stage"><div class="stage-num ${stage.status}">${stage.status === "complete" ? "✓" : stage.id.replace("s", "")}</div><div><div class="stage-name">${escapeHtml(stage.label)}</div><div class="stage-owner">Responsible: ${escapeHtml(stage.owner)}</div></div>${pill(stage.status.replace("_", " "))}<div class="stage-action">${stage.status === "in_progress" && isCurrentRole(stage) ? `<button class="btn btn-primary" data-stage-complete="${escapeHtml(stage.id)}" style="padding:6px 8px;font-size:8px">Complete</button>` : stage.status === "pending" && isCurrentRole(stage) && appData.stages.find((item) => item.status === "in_progress")?.id === stage.id ? `<button class="btn btn-outline" data-stage-start="${escapeHtml(stage.id)}" style="padding:6px 8px;font-size:8px">Start</button>` : ""}</div></div>`;
  }).join("");
  return `${pageHead("Statutory workflow", "Ordered milestones, role ownership and auditable stage gates.", `<span class="route-label">${project().route === "expedited" ? "SECTION 38A EXPEDITED" : "NORMAL ACQUISITION"}</span>`)}
    <div class="alert-banner"><span class="alert-symbol">§</span><div><strong>Statutory sequence active</strong> · Only the assigned role may start or complete the current stage. A completion note is required and written to the audit trail.</div></div>
    <div class="workflow-layout"><section class="card"><div class="card-heading"><h2>Acquisition milestones</h2><span>${completedStages()} / ${applicable.filter((stage) => stage.status !== "not_configured").length} configured milestones complete</span></div><div>${htmlGroups}</div><div class="notice-box" style="margin:12px 14px 14px">Sections labeled "procedure mapping required" are visible placeholders, not approved statutory steps. Map them against the requirements PDF and authorized legal guidance before operational use.</div></section>
    <aside class="workflow-side"><section class="card"><div class="card-heading"><h2>Current assignment</h2></div><div class="card-pad"><div class="eyebrow" style="color:#688477">${escapeHtml(project().id)}</div><div style="font:700 14px Manrope,sans-serif;margin-top:8px">${escapeHtml(project().phase)}</div><p class="muted small">The next action belongs to the stage's assigned role. You are signed in as <strong>${escapeHtml(sessionUser.roleLabel)}</strong>.</p><div class="notice-box">This interface demonstrates sequence and separation of duties. Confirm statutory interpretation and notice periods with authorized counsel before operational use.</div></div></section>
    <section class="card" style="margin-top:13px"><div class="card-heading"><h2>Recent stage activity</h2></div><div class="activity-list">${appData.audit.filter((event) => event.type === "workflow").slice(0, 4).map(activityMarkup).join("")}</div></section></aside></div>`;
}

function activityMarkup(event) {
  return `<div class="activity-item"><div class="activity-mark">✓</div><div class="activity-copy"><strong>${escapeHtml(event.action)}</strong><small>${escapeHtml(event.actor)} · ${escapeHtml(dateLabel(event.at))} · ${escapeHtml(event.reference)}</small></div></div>`;
}

function lotsPage() {
  const registeredPlans = new Set(appData.lots.map((lot) => lot.plan).filter(Boolean)).size;
  const openIssues = (appData.issueRecords || []).filter((issue) => issue.status === "Open").length;
  const coverage = project().lotsTotal > 0 ? Math.min(100, Math.round(appData.lots.length / project().lotsTotal * 100)) : 0;
  return `${pageHead("Lots & tracing", "Survey references, claimant interests and parcel-level acquisition state.", button("＋ Add lot", "add-lot", "primary"))}
    <div class="toolbar"><div class="toolbar-group"><input class="input" id="lot-filter" style="width:220px;height:33px;font-size:9px" placeholder="Filter by lot, owner or plan…"><select class="filter-select" id="lot-status-filter"><option value="">All statuses</option>${[...new Set(appData.lots.map((lot) => lot.status))].map((status) => `<option>${escapeHtml(status)}</option>`).join("")}</select><select class="filter-select" id="lot-risk-filter"><option value="">All risk levels</option><option>Low</option><option>Medium</option><option>High</option></select></div><span class="muted small">${appData.lots.length} demonstration lots</span></div>
    <div class="two-column"><section class="card map-card"><div class="card-heading"><h2>Spatial overview</h2><span>Tap a marker to open lot detail</span></div>${lotMap()}</section><section class="card"><div class="card-heading"><h2>Lot register coverage</h2></div><div class="progress-wrap"><div class="progress-copy"><strong>${coverage}%</strong><span>${appData.lots.length} lot records represented of ${project().lotsTotal} project lots</span></div><div class="progress-track"><div class="progress-fill" style="width:${coverage}%"></div></div><div class="detail-grid"><div class="detail-item"><small>Survey plan references</small><strong>${registeredPlans}</strong></div><div class="detail-item"><small>Open lot issues</small><strong>${openIssues}</strong></div></div></div><div class="notice-box" style="margin:0 16px 16px">Map is a schematic UI preview, not cadastral geometry or a legal survey plan.</div></section></div>
    <div class="lot-grid" id="lot-grid">${appData.lots.map(lotCard).join("")}</div>`;
}

function lotCard(lot) {
  return `<article class="card lot-card" data-lot-card="${escapeHtml(lot.id)}" tabindex="0"><div class="lot-top"><div class="lot-code">${escapeHtml(lot.id)} <span class="muted">· ${escapeHtml(lot.plan)}</span></div>${pill(lot.risk)}</div><div class="lot-owner">${escapeHtml(lot.owner)}</div><div class="lot-meta">${lot.area.toFixed(2)} ha · ${escapeHtml(lot.landUse)}</div><div class="lot-progress"><div style="width:${lotProgress(lot)}%"></div></div><div class="lot-foot"><span>${escapeHtml(lot.status)}</span><strong>${escapeHtml(lot.stage)}</strong></div></article>`;
}
function lotProgress(lot) { return /payment|possession|award|court/i.test(lot.status) ? 78 : /survey|objection/i.test(lot.status) ? 52 : 27; }

function claimantsPage() {
  return `${pageHead("Claimants", "Claim records, preferred language, nominees and evidence checklist.", button("＋ Register claimant", "register-claimant", "primary"))}
    <div class="toolbar"><div class="toolbar-group"><input class="input" id="claimant-filter" style="width:230px;height:33px;font-size:9px" placeholder="Search name or claim reference…"><select class="filter-select"><option>All statuses</option><option>Under inquiry</option><option>Objection review</option><option>Payment processing</option></select></div><button class="btn btn-outline" data-nav="public-lookup">Public lookup preview ↗</button></div>
    <div class="two-column"><section class="card"><div class="card-heading"><h2>Claim register</h2><span>${appData.claimants.length} seeded demo claimants</span></div><div class="table-wrap"><table class="table" id="claimant-table"><thead><tr><th>Claimant</th><th>Claim ref</th><th>Lot</th><th>Claim type</th><th>Status</th><th>Language</th><th>Updated</th></tr></thead><tbody>${appData.claimants.map((claimant) => `<tr data-claimant-row="${escapeHtml(claimant.id)}" tabindex="0" role="button" aria-label="Open claim profile for ${escapeHtml(claimant.name)}"><td><strong>${escapeHtml(claimant.name)}</strong></td><td>${escapeHtml(claimant.id)}</td><td>${escapeHtml(claimant.lot)}</td><td>${escapeHtml(claimant.claim)}</td><td>${pill(claimant.status)}</td><td>${escapeHtml(claimant.language)}</td><td>${escapeHtml(dateLabel(claimant.updated))}</td></tr>`).join("")}</tbody></table></div></section>
    <aside><div class="card claimant-card"><div class="claimant-header"><div class="claimant-avatar">CL</div><div><div class="claimant-name">Claimant profile</div><div class="claimant-ref">Select a claim to inspect</div></div></div><div class="detail-grid"><div class="detail-item"><small>Preferred language</small><strong>Sinhala · Tamil · English</strong></div><div class="detail-item"><small>Nominee support</small><strong>Recorded per claim</strong></div></div><div class="notice-box">NIC values are excluded from staff API responses. New demo claims store no NIC; optional fictional files are stored locally with role-gated downloads.</div></div><div class="card" style="margin-top:13px"><div class="card-heading"><h2>Privacy by design</h2></div><div class="card-pad muted small">The authenticated public view returns only the verified claimant's name, claim reference, lot, status, preferred language and update date—not contact, bank, identity-document or compensation details.</div></div></aside></div>`;
}

function objectionsPage() {
  const activeObjections = appData.objections.filter((item) => !/resolved|closed|complete/i.test(item.status));
  const upcomingHearings = activeObjections.filter((item) => item.hearing && new Date(item.hearing) >= new Date()).sort((a, b) => new Date(a.hearing) - new Date(b.hearing));
  const nextHearing = upcomingHearings[0];
  const evidenceRequests = activeObjections.filter((item) => /evidence/i.test(item.status)).length;
  const courtReferrals = appData.objections.filter((item) => /court/i.test(item.status)).length + appData.legalCases.filter((item) => /court/i.test(item.status)).length;
  return `${pageHead("Objections & inquiry", "Hearing schedules, representations, evidence and inquiry outcomes.", button("＋ Record objection", "record-objection", "primary"))}
    <div class="stats-grid">${statCard("Open objections", activeObjections.length, "Across active lots", "⚖")}${statCard("Next hearing", nextHearing ? dateLabel(nextHearing.hearing) : "None scheduled", nextHearing ? `${nextHearing.lot} · ${nextHearing.id}` : "No future hearing date", "◷")}${statCard("Evidence follow-ups", evidenceRequests, "Open objection records", "▤")}${statCard("Court referrals", courtReferrals, "Objections and legal cases", "§")}</div>
    <section class="card"><div class="card-heading"><h2>Objections and inquiries</h2><span>Claimant rights and hearing trail</span></div><div class="table-wrap"><table class="table"><thead><tr><th>Reference</th><th>Lot / claimant</th><th>Issue type</th><th>Filed</th><th>Hearing</th><th>Status</th><th>Owner</th></tr></thead><tbody>${appData.objections.map((o) => `<tr><td><a class="text-link" href="#legal">${escapeHtml(o.id)}</a></td><td>${escapeHtml(o.lot)}<div class="muted small">${escapeHtml(o.claimant)}</div></td><td>${escapeHtml(o.type)}</td><td>${escapeHtml(dateLabel(o.filed))}</td><td>${escapeHtml(dateLabel(o.hearing))}</td><td>${pill(o.status)}</td><td>${escapeHtml(o.owner)}</td></tr>`).join("")}</tbody></table></div></section>
    <div class="notice-box" style="margin-top:13px">Procedural deadlines and inquiry outcomes must be validated by the responsible statutory officer. This demo does not calculate legal time limits.</div>`;
}

function valuationPage() {
  const valuations = appData.valuations || [];
  const awards = appData.awardRecords || [];
  const awaitingReview = valuations.filter((item) => !/approved|complete|final/i.test(item.status)).length;
  const courtReferrals = appData.objections.filter((item) => /court/i.test(item.status)).length + appData.legalCases.filter((item) => /court/i.test(item.status)).length;
  const valuationRows = appData.lots.map((lot) => {
    const valuation = valuations.find((item) => item.lot === lot.id);
    const award = awards.find((item) => item.lot === lot.id);
    const objection = appData.objections.find((item) => item.lot === lot.id);
    const recordedAmount = Number(award ? award.amount : valuation?.amount);
    return { lot, valuation, award, objection, amountLabel: Number.isFinite(recordedAmount) ? money(recordedAmount) : "—" };
  });
  return `${pageHead("Valuation & awards", "Assessment inputs, valuation review, awards and appeal readiness.", button("＋ New valuation", "new-valuation", "primary"))}
    <div class="stats-grid">${statCard("Valuation records", valuations.length, "Persisted project valuations", "◈")}${statCard("Awaiting review", awaitingReview, "Unapproved valuation records", "◷")}${statCard("Awards prepared", awards.length, "Saved award decisions", "▤")}${statCard("Referred to court", courtReferrals, "Open demo court matters", "§")}</div>
    <section class="card"><div class="card-heading"><h2>Lot valuation and award register</h2><span>Values from persisted demo records</span></div><div class="table-wrap"><table class="table"><thead><tr><th>Lot / claimant</th><th>Land use</th><th>Valuation status</th><th>Offer / award</th><th>Objection</th><th>Stage</th></tr></thead><tbody>${valuationRows.map(({ lot, valuation, objection, amountLabel }) => `<tr><td><strong>${escapeHtml(lot.id)}</strong><div class="muted small">${escapeHtml(lot.owner)}</div></td><td>${escapeHtml(lot.landUse)}</td><td>${valuation ? pill(valuation.status) : "Not requested"}</td><td>${amountLabel}</td><td>${objection ? pill(objection.status) : "—"}</td><td>${escapeHtml(lot.stage)}</td></tr>`).join("")}</tbody></table></div></section>
    ${appData.valuations.length || appData.awardRecords.length ? `<section class="card" style="margin-top:14px"><div class="card-heading"><h2>Saved valuation and award actions</h2><span>Local persistent records</span></div><div class="table-wrap"><table class="table"><thead><tr><th>Record</th><th>Lot</th><th>Value</th><th>Status</th><th>Owner</th></tr></thead><tbody>${appData.valuations.map((item) => `<tr><td>${escapeHtml(item.id)} · valuation</td><td>${escapeHtml(item.lot)}</td><td>${item.amount ? money(Number(item.amount)) : "—"}</td><td>${pill(item.status)}</td><td>${escapeHtml(item.actor)}</td></tr>`).join("")}${appData.awardRecords.map((item) => `<tr><td>${escapeHtml(item.id)} · award</td><td>${escapeHtml(item.lot)}</td><td>${item.amount ? money(Number(item.amount)) : "—"}</td><td>${pill(item.status)}</td><td>${escapeHtml(item.actor)}</td></tr>`).join("")}</tbody></table></div></section>` : ""}
    <div class="notice-box" style="margin-top:13px">All figures shown are fabricated demonstration data. Statutory assessment methods, valuation authority and appeal deadlines require the governing documents and agency approval.</div>`;
}

function compensationPage() {
  const payments = appData.payments || [];
  const currentMonth = new Date().toISOString().slice(0, 7);
  const pendingPayments = payments.filter((item) => /review|pending|draft/i.test(item.status)).length;
  const paidThisMonth = payments.filter((item) => item.status === "Paid" && String(item.date || "").slice(0, 7) === currentMonth).reduce((total, item) => total + Number(item.amount || 0), 0);
  const courtDeposits = (appData.courtDeposits || []).length + payments.filter((item) => /court deposit/i.test(`${item.type} ${item.status}`)).length;
  return `${pageHead("Compensation", "Voucher preparation, approvals, payment and court deposits.", button("＋ Prepare voucher", "prepare-voucher", "primary"))}
    <div class="stats-grid">${statCard("Pending approval", pendingPayments, "Voucher records awaiting Accounts", "◷")}${statCard("Paid this month", money(paidThisMonth), "Fictional demo payments", "↗")}${statCard("Court deposits", courtDeposits, "Recorded in deposits and voucher registers", "§")}${statCard("Payment records", payments.length, "All saved voucher / payment entries", "✓")}</div>
    <section class="card"><div class="card-heading"><h2>Voucher register</h2><span>All sample amounts are fictional</span></div><div class="table-wrap"><table class="table"><thead><tr><th>Voucher</th><th>Lot / claimant</th><th>Type</th><th>Amount</th><th>Status</th><th>Date</th></tr></thead><tbody>${appData.payments.map((item) => `<tr><td class="text-link">${escapeHtml(item.voucher)}</td><td>${escapeHtml(item.lot)}<div class="muted small">${escapeHtml(item.claimant)}</div></td><td>${escapeHtml(item.type)}</td><td>${item.amount ? money(item.amount) : "Held for court"}</td><td>${pill(item.status)}</td><td>${escapeHtml(dateLabel(item.date))}</td></tr>`).join("")}</tbody></table></div></section>
    <div class="notice-box" style="margin-top:13px">Never use this demonstration interface to transmit actual banking details or initiate payments. Financial integrations are intentionally not configured.</div>`;
}

function legalPage() {
  const matters = [
    ...appData.objections.map((o) => ({ id: o.id, lot: o.lot, claimant: o.claimant, matter: o.type, nextDate: o.hearing, status: o.status, owner: o.owner })),
    ...appData.legalCases.map((item) => ({ id: item.id, lot: item.lot, claimant: item.claimant, matter: item.matter, nextDate: item.nextDate, status: item.status, owner: item.owner })),
    ...appData.workItems.filter((item) => item.areaId === "LAM-015" && item.action === "appeal").map((item) => ({ id: item.id, lot: item.lot, claimant: item.fields.claimantName || "—", matter: `${item.fields.reviewLevel || "Review"} appeal`, nextDate: item.fields.nextDate, status: item.status, owner: item.actor }))
  ];
  const today = new Date();
  const activeMatters = matters.filter((item) => !/resolved|closed|complete/i.test(item.status));
  const upcomingHearings = activeMatters.filter((item) => item.nextDate && new Date(item.nextDate) >= today).sort((a, b) => new Date(a.nextDate) - new Date(b.nextDate));
  const courtReferrals = appData.objections.filter((item) => /court/i.test(item.status)).length + appData.legalCases.filter((item) => /court/i.test(item.status)).length;
  const legalReminders = appData.notifications.filter((item) => item.recipientRole === "legal" && /pending|overdue/i.test(item.status)).length;
  return `${pageHead("Appeals & legal", "Objection hearings, court referrals, appeal decisions and legal recordkeeping.", button("＋ Add legal matter", "add-legal", "primary"))}
    <div class="stats-grid">${statCard("Active matters", activeMatters.length, "Objections, cases and appeals", "§")}${statCard("Hearings scheduled", upcomingHearings.length, upcomingHearings.length ? `Next: ${dateLabel(upcomingHearings[0].nextDate)}` : "No future hearing date", "◷")}${statCard("Court referrals", courtReferrals, "Open demo court matters", "⚖")}${statCard("Legal reminders", legalReminders, "Pending legal notifications", "▤")}</div>
    <section class="card"><div class="card-heading"><h2>Legal matter register</h2><span>Access restricted by role in operational deployment</span></div><div class="table-wrap"><table class="table"><thead><tr><th>Reference</th><th>Lot / claimant</th><th>Matter</th><th>Next date</th><th>Status</th><th>Responsible</th></tr></thead><tbody>${matters.map((item) => `<tr><td class="text-link">${escapeHtml(item.id)}</td><td>${escapeHtml(item.lot)} · ${escapeHtml(item.claimant)}</td><td>${escapeHtml(item.matter)}</td><td>${escapeHtml(dateLabel(item.nextDate))}</td><td>${pill(item.status)}</td><td>${escapeHtml(item.owner)}</td></tr>`).join("")}</tbody></table></div></section>
    <div class="notice-box" style="margin-top:13px">Case numbers, court names and hearing dates in this demo are illustrative. Legal advice and case filings must be handled through approved channels.</div>`;
}

function resettlementPage() {
  const records = [
    ...appData.possessionRecords.map((item) => ({ type: "Possession", reference: item.id, lot: item.lot, status: item.status })),
    ...appData.vestingRecords.map((item) => ({ type: "Vesting", reference: item.vestingReference || item.id, lot: item.lot, status: item.status })),
    ...appData.resettlements.map((item) => ({ type: item.assignment || "Resettlement", reference: item.id, lot: item.lot, status: item.status })),
    ...appData.divestitures.map((item) => ({ type: "Section 39A", reference: item.id, lot: item.lot, status: item.status }))
  ];
  const closeOutProgress = [
    ["Possession records", appData.possessionRecords.length],
    ["Expedited possession", appData.possessionRecords.filter((item) => item.route === "expedited").length],
    ["Court deposits", appData.courtDeposits.length],
    ["Vesting records", appData.vestingRecords.length],
    ["Divestitures", appData.divestitures.length],
    ["Resettlement records", appData.resettlements.length],
    ["Retention actions", appData.workItems.filter((item) => item.areaId === "LAM-022").length]
  ];
  return `${pageHead("Possession & resettlement", "Taking possession, vesting, relocation support and retention readiness.", button("＋ Add possession record", "add-possession", "primary"))}
    <div class="stats-grid">${statCard("Possession records", appData.possessionRecords.length, "Persisted in the local demo register", "⌂")}${statCard("Vesting records", appData.vestingRecords.length, "Section 44 / fixed asset entries", "✓")}${statCard("Resettlement assignments", appData.resettlements.length, "Including assignment swaps", "♙")}${statCard("Retention actions", appData.workItems.filter((item) => item.areaId === "LAM-022").length, "Retain / release records", "▤")}</div>
    <div class="two-column"><section class="card"><div class="card-heading"><h2>Possession & vesting records</h2><span>Persisted local demo state</span></div><div class="stage-list">${closeOutProgress.map(([label, count]) => `<div class="stage-row"><span class="stage-symbol ${count ? "" : "pending"}">${count ? "✓" : "·"}</span><div><strong>${label}</strong><small>${count} saved record${count === 1 ? "" : "s"}</small></div>${pill(count ? "Recorded" : "No records")}</div>`).join("")}</div></section>
    <section class="card"><div class="card-heading"><h2>Resettlement safeguards</h2></div><div class="card-pad"><div class="notice-box">Demo summary only. Household eligibility, displacement impacts, livelihood restoration and resettlement entitlements must follow the approved project framework and current law.</div><div class="detail-grid"><div class="detail-item"><small>Households identified</small><strong>${appData.resettlements.length}</strong></div><div class="detail-item"><small>Plans reviewed</small><strong>${appData.resettlements.filter((item) => /review|complete|approved/i.test(item.status)).length}</strong></div><div class="detail-item"><small>Open divesting records</small><strong>${appData.divestitures.length}</strong></div><div class="detail-item"><small>Retention actions</small><strong>${appData.workItems.filter((item) => item.areaId === "LAM-022").length}</strong></div></div></div></section></div>
    <section class="card"><div class="card-heading"><h2>Saved close-out and relocation records</h2><span>${records.length} persistent records</span></div>${records.length ? `<div class="table-wrap"><table class="table"><thead><tr><th>Record type</th><th>Reference</th><th>Lot</th><th>Status</th></tr></thead><tbody>${records.map((item) => `<tr><td>${escapeHtml(item.type)}</td><td>${escapeHtml(item.reference)}</td><td>${escapeHtml(item.lot)}</td><td>${pill(item.status)}</td></tr>`).join("")}</tbody></table></div>` : `<div class="empty-hint">No possession, vesting, divesting or resettlement actions have been saved.</div>`}</section>`;
}

function auditPage() {
  return `${pageHead("Audit trail", "Append-only record of workflow actions and key file events.", `<span class="route-label">${escapeHtml(sessionUser.roleLabel.toUpperCase())}</span>`)}
    <section class="card"><div class="card-heading"><h2>Project activity log</h2><span>Newest first · ${appData.audit.length} events</span></div><div class="table-wrap"><table class="table"><thead><tr><th>Date / time</th><th>Actor / role</th><th>Action</th><th>Reference</th><th>Category</th></tr></thead><tbody>${appData.audit.map((event) => `<tr><td>${escapeHtml(new Date(event.at).toLocaleString("en-GB", { dateStyle: "medium", timeStyle: "short" }))}</td><td>${escapeHtml(event.actor)}</td><td>${escapeHtml(event.action)}</td><td class="audit-ref">${escapeHtml(event.reference)}</td><td>${pill(event.type)}</td></tr>`).join("")}</tbody></table></div></section>
    <div class="notice-box" style="margin-top:13px">The demo API appends workflow events to its local data store. Production audit records should be tamper-evident, permission-scoped, monitored and retained under approved schedules.</div>`;
}

function userManagementPage() {
  if (!userDirectoryState.loaded) {
    if (!userDirectoryState.error) loadUserDirectory();
    const retry = userDirectoryState.error ? `<button class="btn btn-outline" type="button" data-user-action="reload">Retry</button>` : "";
    return `${pageHead("User management", "Manage demo staff and claimant portal accounts. Only Lands Division can administer accounts.", retry)}<section class="card"><div class="empty-state">${escapeHtml(userDirectoryState.error || "Loading account directory…")}</div></section>`;
  }
  const roles = [...new Set(userDirectoryState.users.map((account) => account.role))];
  return `${pageHead("User management", "Manage demo staff and claimant portal accounts. Changes are saved locally and appended to the security audit trail.", `<button class="btn btn-primary" type="button" data-user-action="create">＋ Create staff account</button>`)}
    <div class="alert-banner"><span class="alert-symbol">♙</span><div><strong>Restricted administration.</strong> Staff passwords are stored only as salted hashes. Claimant rows contain no NIC values; claimant access uses the separate fictional demo verification flow.</div></div>
    <section class="card">
      <div class="toolbar" style="padding:13px 15px 0">
        <div class="toolbar-group"><input class="input" id="user-search" type="search" placeholder="Search name or email" aria-label="Search users"><select class="filter-select" id="user-role-filter" aria-label="Filter by role"><option value="">All roles</option>${roles.map((role) => `<option value="${escapeHtml(role)}">${escapeHtml(roleLabel(role))}</option>`).join("")}</select><select class="filter-select" id="user-status-filter" aria-label="Filter by status"><option value="">All statuses</option><option value="active">Active</option><option value="inactive">Inactive</option><option value="locked">Locked</option></select></div>
        <span class="muted small">${userDirectoryState.users.length} accounts · ${userDirectoryState.users.filter((account) => account.accountType === "Staff").length} staff · ${userDirectoryState.users.filter((account) => account.accountType === "Claimant").length} claimants</span>
      </div>
      <div class="table-wrap"><table class="table"><thead><tr><th>Name / email</th><th>Type</th><th>Role</th><th>Status</th><th>Last login</th><th>Created</th><th>Updated</th><th>Actions</th></tr></thead><tbody>${userDirectoryState.users.map((account) => {
    const claimant = account.accountType === "Claimant";
    const statusText = account.isLocked ? "Locked" : account.status;
    return `<tr data-user-row data-account-role="${escapeHtml(account.role)}" data-account-status="${escapeHtml(account.status)}" data-account-locked="${account.isLocked ? "true" : "false"}"><td><strong>${escapeHtml(account.name)}</strong><div class="muted small">${escapeHtml(account.email || account.claimantReference || "No staff email")}</div>${account.mustChangePassword ? `<div class="status-pill warning">Password change required</div>` : ""}</td><td>${escapeHtml(account.accountType)}</td><td>${escapeHtml(account.roleLabel)}</td><td>${pill(statusText)}</td><td>${escapeHtml(dateTimeLabel(account.lastLoginAt))}</td><td>${escapeHtml(dateTimeLabel(account.createdAt))}</td><td>${escapeHtml(dateTimeLabel(account.updatedAt))}</td><td><div class="toolbar-group"><button class="btn btn-outline" type="button" data-user-action="edit" data-user-id="${escapeHtml(account.id)}" ${claimant ? "disabled title=\"Claimant profile roles are not editable here\"" : ""}>Edit</button><button class="btn ${account.status === "active" ? "btn-danger" : "btn-light"}" type="button" data-user-action="status" data-user-id="${escapeHtml(account.id)}">${account.status === "active" ? "Deactivate" : "Activate"}</button><button class="btn btn-outline" type="button" data-user-action="unlock" data-user-id="${escapeHtml(account.id)}" ${claimant || !account.isLocked ? "disabled" : ""}>Unlock</button><button class="btn btn-outline" type="button" data-user-action="reset" data-user-id="${escapeHtml(account.id)}" ${claimant ? "disabled title=\"Claimant accounts do not have staff passwords\"" : ""}>Reset password</button></div></td></tr>`;
  }).join("")}</tbody></table></div>
      ${userDirectoryState.error ? `<div class="notice-box" role="alert" style="margin:12px">${escapeHtml(userDirectoryState.error)}</div>` : ""}
    </section>
    <div class="notice-box" style="margin-top:13px">Deactivation revokes staff sessions or disables claimant portal verification. At least one active Lands Division administrator must remain. Legacy account creation dates may show “Not recorded.”</div>`;
}

function dateTimeLabel(value) {
  if (!value) return "Not recorded";
  const date = new Date(value);
  return Number.isNaN(date.getTime()) ? "Not recorded" : date.toLocaleString("en-GB", { dateStyle: "medium", timeStyle: "short" });
}

function loadUserDirectory() {
  if (userDirectoryState.loading || userDirectoryState.loaded) return;
  userDirectoryState.loading = true;
  userDirectoryState.error = "";
  request("/api/user-admin/users").then((result) => {
    userDirectoryState.users = result.users || [];
    userDirectoryState.roles = result.roles || [];
    userDirectoryState.loaded = true;
  }).catch((error) => {
    userDirectoryState.error = error.message;
    userDirectoryState.loaded = false;
  }).finally(() => {
    userDirectoryState.loading = false;
    if (activeNav === "users") renderShell();
  });
}

function refreshUserDirectory() {
  userDirectoryState.loaded = false;
  userDirectoryState.loading = false;
  loadUserDirectory();
}

function filterUserRows() {
  const query = document.querySelector("#user-search")?.value.trim().toLowerCase() || "";
  const role = document.querySelector("#user-role-filter")?.value || "";
  const status = document.querySelector("#user-status-filter")?.value || "";
  document.querySelectorAll("[data-user-row]").forEach((row) => {
    const locked = row.dataset.accountLocked === "true";
    const roleMatches = !role || row.dataset.accountRole === role;
    const statusMatches = !status || (status === "locked" ? locked : row.dataset.accountStatus === status);
    row.hidden = !(row.textContent.toLowerCase().includes(query) && roleMatches && statusMatches);
  });
}

function adminRoleOptions(selectedRole = "") {
  return userDirectoryState.roles.map((role) => `<option value="${escapeHtml(role.id)}" ${selectedRole === role.id ? "selected" : ""}>${escapeHtml(role.label)}</option>`).join("");
}

function createStaffAccount() {
  openModal("Create staff account", `<p class="muted small">Only existing staff roles can be assigned. The initial password is hashed immediately and is never returned by the API.</p><label class="label" for="user-name">Full name</label><input class="input" id="user-name" name="name" minlength="2" maxlength="80" autocomplete="name" required><label class="label" for="user-email">Email</label><input class="input" id="user-email" name="email" type="email" maxlength="254" autocomplete="email" required><label class="label" for="user-role">Role</label><select class="select" id="user-role" name="role" required>${adminRoleOptions()}</select><label class="label" for="user-password">Initial password</label><input class="input" id="user-password" name="password" type="password" minlength="12" maxlength="128" autocomplete="new-password" required><label class="label" for="user-password-confirm">Confirm initial password</label><input class="input" id="user-password-confirm" name="confirmPassword" type="password" minlength="12" maxlength="128" autocomplete="new-password" required><div class="demo-hint">Use 12–128 characters with uppercase, lowercase, a number, and a symbol.</div><label class="label"><input type="checkbox" name="mustChangePassword" value="true" checked> Require password change at next sign-in</label>`, async (values) => {
    if (values.password !== values.confirmPassword) { showToast("Passwords do not match.", true); return; }
    if (!passwordMeetsStrength(values.password)) { showToast("Use 12–128 characters with uppercase, lowercase, a number, and a symbol.", true); return; }
    const body = { name: values.name, email: values.email, role: values.role, password: values.password, mustChangePassword: values.mustChangePassword === "true" };
    try {
      const result = await request("/api/user-admin/users", { method: "POST", body: JSON.stringify(body) });
      showToast(result.message);
      refreshUserDirectory();
    } catch (error) { showToast(error.message, true); }
  }, "Create account");
}

function editStaffAccount(account) {
  openModal("Edit staff profile", `<p class="muted small">Changing profile or role details revokes the staff member’s other sessions. Existing roles only.</p><label class="label" for="edit-user-name">Full name</label><input class="input" id="edit-user-name" name="name" minlength="2" maxlength="80" value="${escapeHtml(account.name)}" required><label class="label" for="edit-user-email">Email</label><input class="input" id="edit-user-email" name="email" type="email" maxlength="254" value="${escapeHtml(account.email)}" required><label class="label" for="edit-user-role">Role</label><select class="select" id="edit-user-role" name="role" required>${adminRoleOptions(account.role)}</select>`, async (values) => {
    try {
      const result = await request(`/api/user-admin/users/${encodeURIComponent(account.id)}`, { method: "PATCH", body: JSON.stringify(values) });
      showToast(result.message);
      refreshUserDirectory();
    } catch (error) { showToast(error.message, true); }
  }, "Save profile");
}

function confirmUserAction(action, account) {
  if (action === "create") { createStaffAccount(); return; }
  if (action === "reload") { refreshUserDirectory(); return; }
  if (!account) return;
  if (action === "edit" && account.accountType === "Staff") { editStaffAccount(account); return; }
  if (action === "status") {
    const nextStatus = account.status === "active" ? "inactive" : "active";
    const effect = account.accountType === "Claimant" ? "Claimant status lookup will be disabled." : "Active staff sessions will be revoked and sign-in blocked.";
    openModal(`${nextStatus === "inactive" ? "Deactivate" : "Activate"} account?`, `<p>${escapeHtml(account.name)} (${escapeHtml(account.email || account.claimantReference)}) will be ${nextStatus}.</p><div class="notice-box">${escapeHtml(effect)}</div>`, async () => {
      try {
        const result = await request(`/api/user-admin/users/${encodeURIComponent(account.id)}/status`, { method: "POST", body: JSON.stringify({ status: nextStatus }) });
        showToast(result.message);
        refreshUserDirectory();
      } catch (error) { showToast(error.message, true); }
    }, `${nextStatus === "inactive" ? "Deactivate" : "Activate"} account`);
    return;
  }
  if (action === "unlock") {
    openModal("Clear sign-in lockout?", `<p>Clear failed-login lockouts for ${escapeHtml(account.name)}?</p><div class="notice-box">This does not change the account password.</div>`, async () => {
      try {
        const result = await request(`/api/user-admin/users/${encodeURIComponent(account.id)}/unlock`, { method: "POST", body: "{}" });
        showToast(result.message);
        refreshUserDirectory();
      } catch (error) { showToast(error.message, true); }
    }, "Clear lockout");
    return;
  }
  if (action === "reset") {
    openModal("Reset staff password", `<p class="muted small">Set a temporary password. It is hashed before storage and is never returned or written to the audit trail.</p><label class="label" for="reset-user-password">Temporary password</label><input class="input" id="reset-user-password" name="password" type="password" minlength="12" maxlength="128" autocomplete="new-password" required><label class="label" for="reset-user-password-confirm">Confirm temporary password</label><input class="input" id="reset-user-password-confirm" name="confirmPassword" type="password" minlength="12" maxlength="128" autocomplete="new-password" required><div class="demo-hint">Use 12–128 characters with uppercase, lowercase, a number, and a symbol.</div><label class="label"><input type="checkbox" name="mustChangePassword" value="true" checked> Require password change at next sign-in</label>`, async (values) => {
      if (values.password !== values.confirmPassword) { showToast("Passwords do not match.", true); return; }
      if (!passwordMeetsStrength(values.password)) { showToast("Use 12–128 characters with uppercase, lowercase, a number, and a symbol.", true); return; }
      const body = { password: values.password, mustChangePassword: values.mustChangePassword === "true" };
      try {
        const result = await request(`/api/user-admin/users/${encodeURIComponent(account.id)}/reset-password`, { method: "POST", body: JSON.stringify(body) });
        showToast(result.message);
        refreshUserDirectory();
      } catch (error) { showToast(error.message, true); }
    }, "Reset password");
  }
}

function bindPageActions() {
  document.querySelectorAll("[data-nav]").forEach((button) => button.addEventListener("click", () => navigateTo(button.dataset.nav)));
  document.querySelectorAll("[data-action]").forEach((button) => button.addEventListener("click", () => handleAction(button.dataset.action)));
  document.querySelectorAll("[data-user-action]").forEach((button) => button.addEventListener("click", () => {
    const account = userDirectoryState.users.find((item) => item.id === button.dataset.userId);
    confirmUserAction(button.dataset.userAction, account);
  }));
  document.querySelector("#user-search")?.addEventListener("input", filterUserRows);
  document.querySelector("#user-role-filter")?.addEventListener("change", filterUserRows);
  document.querySelector("#user-status-filter")?.addEventListener("change", filterUserRows);
  document.querySelectorAll("[data-work-area]").forEach((button) => button.addEventListener("click", () => openWorkArea(button.dataset.workArea)));
  document.querySelectorAll("[data-simulate-integration]").forEach((button) => button.addEventListener("click", () => {
    const name = button.dataset.simulateIntegration;
    openWorkArea("LAM-023", { action: "simulate", integration: name, reference: `SIM-${Date.now()}`, status: "Demo response", summary: `${name} local simulation` });
  }));
  document.querySelectorAll("[data-export-report]").forEach((button) => button.addEventListener("click", () => downloadReport(button.dataset.exportReport)));
  document.querySelectorAll("[data-stage-complete]").forEach((button) => button.addEventListener("click", () => showStageModal(button.dataset.stageComplete, "complete")));
  document.querySelectorAll("[data-stage-start]").forEach((button) => button.addEventListener("click", () => mutateStage(button.dataset.stageStart, "start", "")));
  document.querySelectorAll("[data-lot-card], [data-lot]").forEach((element) => element.addEventListener("click", () => openLot(element.dataset.lotCard || element.dataset.lot)));
  document.querySelectorAll("[data-lot-row]").forEach((element) => {
    element.addEventListener("click", () => openLot(element.dataset.lotRow));
    element.addEventListener("keydown", (event) => { if (event.key === "Enter" || event.key === " ") { event.preventDefault(); openLot(element.dataset.lotRow); } });
  });
  document.querySelectorAll("[data-claimant-row]").forEach((element) => {
    element.addEventListener("click", () => showClaimant(element.dataset.claimantRow));
    element.addEventListener("keydown", (event) => { if (event.key === "Enter" || event.key === " ") { event.preventDefault(); showClaimant(element.dataset.claimantRow); } });
  });
  const lotFilter = document.querySelector("#lot-filter");
  const lotStatus = document.querySelector("#lot-status-filter");
  const lotRisk = document.querySelector("#lot-risk-filter");
  const filterLots = () => {
    document.querySelectorAll("[data-lot-card]").forEach((card) => {
      const lot = appData.lots.find((item) => item.id === card.dataset.lotCard);
      const q = lotFilter.value.toLowerCase();
      card.hidden = !(`${lot.id} ${lot.owner} ${lot.plan}`.toLowerCase().includes(q) && (!lotStatus.value || lot.status === lotStatus.value) && (!lotRisk.value || lot.risk === lotRisk.value));
    });
  };
  lotFilter?.addEventListener("input", filterLots);
  lotStatus?.addEventListener("change", filterLots);
  lotRisk?.addEventListener("change", filterLots);
  document.querySelector("#claimant-filter")?.addEventListener("input", (event) => {
    const q = event.target.value.toLowerCase();
    document.querySelectorAll("[data-claimant-row]").forEach((row) => {
      const claimant = appData.claimants.find((item) => item.id === row.dataset.claimantRow);
      row.hidden = !`${claimant.name} ${claimant.id} ${claimant.lot}`.toLowerCase().includes(q);
    });
  });
}

function handleAction(action) {
  if (action === "change-password") {
    openModal("Change demo password", `<p class="muted small">Changing the password rotates your current session. Password hashes are stored locally; this demo account is not an organizational identity.</p><label class="label" for="current-password">Current password</label><input class="input" id="current-password" name="currentPassword" type="password" autocomplete="current-password" required><label class="label" for="new-password">New password</label><input class="input" id="new-password" name="newPassword" type="password" minlength="12" maxlength="128" autocomplete="new-password" required><label class="label" for="confirm-password">Confirm new password</label><input class="input" id="confirm-password" name="confirmPassword" type="password" minlength="12" maxlength="128" autocomplete="new-password" required><div class="demo-hint">Use 12–128 characters with uppercase, lowercase, a number, and a symbol.</div>`, async (values) => {
      if (values.newPassword !== values.confirmPassword) { showToast("New passwords do not match.", true); return; }
      if (!passwordMeetsStrength(values.newPassword)) { showToast("Use 12–128 characters with uppercase, lowercase, a number, and a symbol.", true); return; }
      delete values.confirmPassword;
      try {
        const response = await request("/api/change-password", { method: "POST", body: JSON.stringify(values) });
        sessionUser = response.user;
        appData = (await request("/api/app-data")).data;
        showToast(response.message);
        renderShell();
      } catch (error) {
        showToast(error.message, true);
      }
    }, "Change password");
    return;
  }
  const workflowActions = {
    "new-acquisition": "LAM-001", "add-lot": "LAM-004", "register-claimant": "LAM-009",
    "record-objection": "LAM-011", "new-valuation": "LAM-013", "prepare-voucher": "LAM-017",
    "add-legal": "LAM-012", "add-possession": "LAM-018", "report-request": "LAM-024"
  };
  if (action === "export") {
    downloadReport("lots");
    return;
  }
  if (workflowActions[action]) openWorkArea(workflowActions[action]);
}

function downloadReport(kind) {
  const reportRows = {
    lots: { file: "lots", headers: ["Lot", "Owner", "Plan", "Area ha", "Stage", "Risk"], rows: appData.lots.map((lot) => [lot.id, lot.owner, lot.plan, lot.area, lot.stage, lot.risk]) },
    claims: { file: "claims", headers: ["Claim reference", "Claimant", "Lot", "Claim type", "Status", "Language"], rows: appData.claimants.map((claimant) => [claimant.id, claimant.name, claimant.lot, claimant.claim, claimant.status, claimant.language]) },
    payments: { file: "payments", headers: ["Voucher", "Lot", "Claimant", "Amount LKR", "Type", "Status", "Date"], rows: appData.payments.map((payment) => [payment.voucher, payment.lot, payment.claimant, payment.amount, payment.type, payment.status, payment.date]) },
    workflow: { file: "workflow", headers: ["Area", "Action", "Lot", "Reference", "Summary", "Status", "Actor"], rows: appData.workItems.map((item) => [item.areaId, item.action, item.lot, item.reference, item.summary, item.status, item.actor]) }
  };
  const report = reportRows[kind];
  if (!report) return;
  const csv = [report.headers, ...report.rows].map((row) => row.map((value) => `"${String(value ?? "").replace(/"/g, '""')}"`).join(",")).join("\r\n");
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([csv], { type: "text/csv;charset=utf-8" }));
  link.download = `${project().id}-${report.file}-demo.csv`;
  link.click();
  URL.revokeObjectURL(link.href);
}

function openModal(title, body, onSubmit, submitLabel = "Save draft") {
  modalHandler = onSubmit;
  app.insertAdjacentHTML("beforeend", `<div class="modal-backdrop" id="modal-backdrop"><form class="modal" id="action-modal"><div class="modal-head"><h2>${escapeHtml(title)}</h2><button type="button" class="modal-close" id="modal-close" aria-label="Close">×</button></div>${body}<div class="modal-actions"><button type="button" class="btn btn-outline" id="modal-cancel">Cancel</button><button type="submit" class="btn btn-primary">${escapeHtml(submitLabel)}</button></div></form></div>`);
  document.querySelectorAll("[data-document-download]").forEach((button) => button.addEventListener("click", async () => {
    try {
      const response = await fetch(`/api/documents/${encodeURIComponent(button.dataset.documentDownload)}/download`, { credentials: "same-origin" });
      if (!response.ok) {
        const data = await response.json().catch(() => ({}));
        throw new Error(data.error || "The document could not be downloaded.");
      }
      const link = document.createElement("a");
      link.href = URL.createObjectURL(await response.blob());
      link.download = "";
      link.click();
      setTimeout(() => URL.revokeObjectURL(link.href), 1000);
    } catch (error) {
      showToast(error.message, true);
    }
  }));
  const close = () => document.querySelector("#modal-backdrop")?.remove();
  document.querySelector("#modal-close").addEventListener("click", close);
  document.querySelector("#modal-cancel").addEventListener("click", close);
  document.querySelector("#modal-backdrop").addEventListener("click", (event) => { if (event.target.id === "modal-backdrop") close(); });
  document.querySelector("#action-modal").addEventListener("submit", (event) => {
    event.preventDefault();
    const values = Object.fromEntries(new FormData(event.currentTarget).entries());
    close();
    modalHandler?.(values);
  });
}

function navigateTo(destination) {
  if (destination === "public-lookup") {
    location.hash = "#public-lookup";
    renderLookup();
    return;
  }
  activeNav = visibleNavItems().some(([id]) => id === destination) ? destination : "overview";
  location.hash = `#${activeNav}`;
  document.querySelector("#sidebar")?.classList.remove("open");
  renderShell();
}

function showStageModal(stageId) {
  const stage = appData.stages.find((item) => item.id === stageId);
  openModal("Complete statutory stage", `<p class="muted small">${escapeHtml(stage.label)}</p><label class="label" for="stage-note">Completion note <span class="muted">(required)</span></label><input id="stage-note" class="input" name="note" required placeholder="Record the evidence / decision reference"><div class="notice-box" style="margin-top:12px">This action updates the workflow state and appends an audit event. It cannot be undone in the demo.</div>`, (values) => {
    mutateStage(stageId, "complete", String(values.note || "").trim());
  });
}

async function mutateStage(stageId, action, note) {
  try {
    const response = await request(`/api/workflow/${encodeURIComponent(stageId)}/${action}`, { method: "POST", body: JSON.stringify({ note }) });
    appData = response.data;
    showToast(response.message);
    renderShell();
  } catch (error) {
    showToast(error.message, true);
  }
}

function openLot(lotId) {
  const lot = appData.lots.find((item) => item.id === lotId);
  if (!lot) return;
  const claimant = appData.claimants.find((item) => item.lot === lot.id);
  openModal(`${escapeHtml(lot.id)} · Lot detail`, `<div class="claimant-header"><div class="claimant-avatar">${escapeHtml(initials(lot.owner))}</div><div><div class="claimant-name">${escapeHtml(lot.owner)}</div><div class="claimant-ref">${escapeHtml(lot.plan)} · ${lot.area.toFixed(2)} ha</div></div>${pill(lot.risk)}</div><div class="detail-grid"><div class="detail-item"><small>Land use</small><strong>${escapeHtml(lot.landUse)}</strong></div><div class="detail-item"><small>Lot status</small><strong>${escapeHtml(lot.status)}</strong></div><div class="detail-item"><small>Current stage</small><strong>${escapeHtml(lot.stage)}</strong></div><div class="detail-item"><small>Claimant reference</small><strong>${claimant ? escapeHtml(claimant.id) : "Not linked"}</strong></div></div><div class="notice-box">Schematic lot records are fictional demo data. Cadastral boundaries and owner identity must be validated from authoritative sources.</div>`, () => {});
  document.querySelector(".modal-actions").innerHTML = `<button type="button" class="btn btn-outline" id="modal-cancel">Close</button><button type="button" class="btn btn-primary" data-nav="claimants">Open claimant register</button>`;
  document.querySelector("#modal-cancel").addEventListener("click", () => document.querySelector("#modal-backdrop").remove());
  document.querySelector("[data-nav='claimants']").addEventListener("click", () => { document.querySelector("#modal-backdrop").remove(); activeNav = "claimants"; location.hash = "#claimants"; renderShell(); });
}

function showClaimant(claimantId) {
  const claimant = appData.claimants.find((item) => item.id === claimantId);
  if (!claimant) return;
  const records = appData.documentRecords.filter((item) => item.claimantReference === claimant.id);
  const canManageEvidence = ["acquisition-officer", "lands-division", "legal"].includes(sessionUser.role);
  openModal(`${escapeHtml(claimant.name)} · Claim profile`, `<div class="claimant-header"><div class="claimant-avatar">${escapeHtml(initials(claimant.name))}</div><div><div class="claimant-name">${escapeHtml(claimant.name)}</div><div class="claimant-ref">${escapeHtml(claimant.id)} · ${escapeHtml(claimant.lot)}</div></div>${pill(claimant.status)}</div><div class="detail-grid"><div class="detail-item"><small>Claim type</small><strong>${escapeHtml(claimant.claim)}</strong></div><div class="detail-item"><small>Preferred language</small><strong>${escapeHtml(claimant.language)}</strong></div><div class="detail-item"><small>Nominee</small><strong>${escapeHtml(claimant.nominee)}</strong></div><div class="detail-item"><small>Evidence records</small><strong>${records.length} saved · ${claimant.documents} seeded</strong></div></div><div class="document-row"><span>Title / deed evidence</span>${pill("Metadata checklist")}</div><div class="document-row"><span>Identity verification</span>${pill("Staff-only")}</div><div class="document-row"><span>Nominee authorization</span>${pill(claimant.nominee === "None" ? "Not applicable" : "Metadata checklist")}</div>${records.map((item) => `<div class="document-row"><span>${escapeHtml(item.documentType)} · ${escapeHtml(item.documentReference)} · ${escapeHtml(item.language)}</span>${item.metadataOnly ? pill(item.status) : canManageEvidence ? `<button class="btn btn-outline" type="button" data-document-download="${escapeHtml(item.id)}">Download</button>` : pill("Restricted")}</div>`).join("")}<div class="notice-box" style="margin-top:13px">Use fictional evidence only. Uploaded demo files are stored locally and downloads are restricted to authorized document roles.</div>`, () => {});
  document.querySelector(".modal-actions").innerHTML = `<button type="button" class="btn btn-outline" id="modal-cancel">Close</button><button type="button" class="btn btn-light" id="record-evidence">Add evidence</button>`;
  document.querySelector("#modal-cancel").addEventListener("click", () => document.querySelector("#modal-backdrop").remove());
  if (canManageEvidence) {
    document.querySelector("#record-evidence").addEventListener("click", () => {
      document.querySelector("#modal-backdrop").remove();
      openWorkArea("LAM-025", { claimantReference: claimant.id, claimantName: claimant.name, lot: claimant.lot, language: claimant.language, documentType: "Evidence record", action: "record" });
    });
  } else {
    document.querySelector("#record-evidence").remove();
  }
}

function showToast(message, error = false) {
  document.querySelector(".toast")?.remove();
  const toast = document.createElement("div");
  toast.className = `toast${error ? " error" : ""}`;
  toast.textContent = message;
  document.body.append(toast);
  setTimeout(() => toast.remove(), 3500);
}

async function logout() {
  try { await request("/api/logout", { method: "POST", body: "{}" }); } catch { /* The local demo session can expire independently. */ }
  sessionUser = null;
  appData = null;
  location.hash = "#login";
  renderLogin();
}

window.addEventListener("hashchange", () => {
  const currentRoute = route();
  if (currentRoute === "public-lookup") {
    if (sessionUser?.role === "public") {
      request("/api/claimant-status").then(renderLookup).catch(() => renderLookup());
    } else {
      renderLookup();
    }
    return;
  }
  if (!sessionUser) {
    renderLogin();
    return;
  }
  activeNav = visibleNavItems().some(([id]) => id === currentRoute) ? currentRoute : "overview";
  if (currentRoute !== activeNav) location.hash = `#${activeNav}`;
  renderShell();
});

boot();
