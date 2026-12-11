(() => {
const $ = (s, r = document) => r.querySelector(s);
const esc = s => String(s ?? '').replace(/[&<>"']/g, c => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const EUR = new Intl.NumberFormat('en-IE', {style:'currency', currency:'EUR'});
const EUR0 = new Intl.NumberFormat('en-IE', {style:'currency', currency:'EUR', maximumFractionDigits:0});
const eur = (n, whole) => (whole ? EUR0 : EUR).format(n || 0);
const MONTHS = ['January','February','March','April','May','June','July','August','September','October','November','December'];
const shortDate = s => { const [, m, d] = s.split('-'); return `${+d} ${MONTHS[+m-1].slice(0,3)}`; };
const pad = n => String(n).padStart(2, '0');
const TODAY = new Date(); const TODAY_ISO = `${TODAY.getFullYear()}-${pad(TODAY.getMonth()+1)}-${pad(TODAY.getDate())}`;

let S = null;                       // last /api/state
let view = {month: TODAY_ISO.slice(0, 7), merchant:'', storeDays:30, txType:'out', week:null, pendingDelete:null};
let catLabel = {};

async function api(path, opts = {}) {
  const o = {...opts, headers:{'X-Sprout':'1', ...(opts.body && !(opts.body instanceof FormData) ? {'Content-Type':'application/json'} : {}), ...(opts.headers || {})}};
  if (o.body && !(o.body instanceof FormData) && typeof o.body !== 'string') o.body = JSON.stringify(o.body);
  const r = await fetch(path, o);
  const data = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(data.error || `Request failed (${r.status})`);
  return data;
}
let toastT;
function toast(msg) { const t = $('#toast'); t.textContent = msg; t.hidden = false; clearTimeout(toastT); toastT = setTimeout(() => t.hidden = true, 3500); }
const status = pct => pct > 1 ? 'bad' : pct >= .8 ? 'warn' : '';
function catOptions(sel, first) { return (first ? `<option value="">${first}</option>` : '') + S.categories.map(c => `<option value="${c.id}" ${c.id === sel ? 'selected' : ''}>${esc(c.label)}</option>`).join(''); }

/* ---------- load & render ---------- */
async function load() {
  S = await api(`/api/state?month=${view.month}`);
  catLabel = Object.fromEntries(S.categories.map(c => [c.id, c.label]));
  const [y, m] = view.month.split('-').map(Number);
  $('#monthLabel').textContent = `${MONTHS[m-1]} ${y}`;
  $('#demoBadge').hidden = !S.demo;
  $('#connectBanner').hidden = S.has_data;
  $('#syncBtn').hidden = !S.banks.length && !S.eb_accounts.length;
  renderOverview(); renderBudget(); renderGoals(); renderBanks();
  const t = currentTab();
  if (t === 'transactions') loadTx();
  if (t === 'stores') loadStores();
  if (t === 'reports') loadReports();
  if (t === 'budget') loadSuggestions();
  if (t === 'overview') loadTips();
}

function renderOverview() {
  const s = S.summary;
  $('#safeDay').textContent = S.safe_per_day == null ? '–' : eur(S.safe_per_day, true);
  $('#safeNote').textContent = S.days_left > 0
    ? (S.remaining >= 0 ? `${eur(S.remaining, true)} left of your ${eur(S.spend_budget, true)} spending budget, over ${S.days_left} day${S.days_left === 1 ? '' : 's'}.` : `${eur(-S.remaining, true)} over this month's spending budget.`)
    : `Month closed: ${eur(s.spent, true)} spent of ${eur(S.spend_budget, true)}.`;
  $('#sIn').textContent = eur(s.income, true); $('#sOut').textContent = eur(s.spent, true); $('#sSaved').textContent = eur(s.saved, true);
  const bal = S.balance || {};
  $('#sBal').textContent = bal.total == null ? '–' : eur(bal.total);
  const saved = s.income > 0 ? `You've saved ${Math.round(s.saved / s.income * 100)}% of what came in this month. ` : '';
  if (bal.total == null) {
    $('#rateNote').textContent = saved + 'Connect your bank under Banks & settings to see your balance.';
  } else {
    const parts = bal.accounts.length > 1 ? bal.accounts.map(a => `${a.bank} ${eur(a.amount)}`).join(' + ') + '. ' : '';
    const when = bal.as_of ? ` Updated ${bal.as_of.slice(8, 10)}/${bal.as_of.slice(5, 7)} at ${bal.as_of.slice(11, 16)}.` : '';
    $('#rateNote').textContent = `${saved}${parts}With ${eur(S.cash.balance)} cash you have ${eur(bal.total + S.cash.balance)} in total.${when}`;
  }
  const w = S.week, wl = w.allowance - w.spent;
  $('#wkLeft').textContent = eur(wl, true);
  $('#wkFill').style.width = Math.min(100, w.allowance ? w.spent / w.allowance * 100 : 0) + '%';
  $('#wkNote').textContent = `${eur(w.spent, true)} of about ${eur(w.allowance, true)} spent since Monday ${shortDate(w.start)}. ${wl >= 0 ? 'Enjoy the rest, guilt-free.' : 'Resets on Monday.'}`;
  const c = S.cash;
  $('#walletBal').textContent = eur(c.balance);
  $('#walletOut').textContent = eur(c.withdrawn, true);
  $('#walletSpent').textContent = eur(c.spent, true);
  $('#walletGap').textContent = eur(c.unlogged_30d, true);
  $('#walletSet').textContent = c.set ? 'Recount' : 'Count my cash';
  const rows = S.categories.filter(c => c.group === 'needs' || c.group === 'wants')
    .map(c => ({c, v:s.by_cat[c.id] || 0, b:S.budgets[c.id] || 0})).filter(r => r.v > 0).sort((a, b) => b.v - a.v).slice(0, 8);
  $('#ovBars').innerHTML = rows.length ? rows.map(r => { const p = r.b ? r.v / r.b : 1.01; return `<div class="bar-row"><span>${esc(r.c.label)}</span><span class="num small">${eur(r.v, true)} <span class="muted">/ ${eur(r.b, true)}</span></span><div class="track"><div class="fill ${status(p)}" style="width:${Math.min(100, p * 100)}%"></div></div></div>`; }).join('') : `<p class="empty">No spending this month yet.</p>`;
  renderCharts(s);
}

/* ---------- charts: spending by category and by store ---------- */
const SLOTS = ['var(--s1)', 'var(--s2)', 'var(--s3)', 'var(--s4)', 'var(--s5)'];
const tipAttr = (title, lines) => `data-tip-title="${esc(title)}" data-tip="${esc(lines.join('\n'))}"`;
function renderCharts(s) {
  // Category: one whole (this month's spending) split into its parts. Top five keep a colour; the rest fold into Other.
  const cats = S.categories.filter(c => c.group === 'needs' || c.group === 'wants')
    .map(c => ({id:c.id, label:c.label, v:s.by_cat[c.id] || 0})).filter(r => r.v > 0).sort((a, b) => b.v - a.v);
  const total = cats.reduce((a, r) => a + r.v, 0);
  $('#catTotal').textContent = total ? `${eur(total, true)} this month` : '';
  if (!cats.length) { $('#catChart').innerHTML = '<p class="empty">No spending this month yet.</p>'; }
  else {
    const top = cats.slice(0, 5).map((r, i) => ({...r, color:SLOTS[i]}));
    const rest = cats.slice(5);
    if (rest.length) top.push({id:'', label:`Other (${rest.length})`, v:rest.reduce((a, r) => a + r.v, 0), color:'var(--s-other)', members:rest});
    const pct = v => Math.round(v / total * 100);
    const tip = r => tipAttr(r.label, [`${eur(r.v)} · ${pct(r.v)}% of spending`, ...(r.members ? r.members.map(m => `${m.label}: ${eur(m.v, true)}`) : [`Budget ${eur(S.budgets[r.id] || 0, true)} / month`])]);
    $('#catChart').innerHTML =
      `<div class="seg-bar" role="img" aria-label="Spending split: ${esc(top.map(r => `${r.label} ${pct(r.v)}%`).join(', '))}">${top.map(r => `<span style="flex:${r.v} 1 0;background:${r.color}" data-cat="${r.id}" ${tip(r)}></span>`).join('')}</div>
       <div class="cat-legend">${top.map(r => `<button class="cat-row" data-cat="${r.id}" ${tip(r)}><i style="background:${r.color}"></i><span>${esc(r.label)}</span><span class="num small">${eur(r.v)}</span><span class="pct">${pct(r.v)}%</span></button>`).join('')}</div>`;
  }
  // Store: ranked bars, largest first, one hue; bars share a baseline so close values stay comparable.
  const stores = s.stores.slice(0, 8), max = stores[0]?.total || 1;
  $('#storeChart').innerHTML = stores.length ? `<div class="store-chart" role="list">${stores.map(x => `
      <button class="st-row clickable" role="listitem" data-merchant="${esc(x.merchant)}" ${tipAttr(x.merchant, [`${eur(x.total)} · ${Math.round(x.share * 100)}% of spending`, `${x.count} visit${x.count === 1 ? '' : 's'}, avg ${eur(x.avg)}`, catLabel[x.category] || ''])}>
        <span class="nm">${esc(x.merchant)}</span><span class="tr"><span class="br" style="width:${x.total / max * 100}%"></span></span><span class="vl">${eur(x.total, true)}</span>
      </button>`).join('')}</div>${s.stores.length > stores.length ? `<p class="note" style="margin-top:8px">+ ${s.stores.length - stores.length} more stores · ${eur(s.stores.slice(stores.length).reduce((a, x) => a + x.total, 0), true)}</p>` : ''}`
    : '<p class="empty">No purchases this month yet.</p>';
}
// One tooltip for every chart mark.
document.addEventListener('mousemove', e => {
  const el = e.target.closest('[data-tip-title]'), tipEl = $('#vizTip');
  if (!el) { tipEl.hidden = true; return; }
  tipEl.innerHTML = `<strong>${esc(el.dataset.tipTitle)}</strong>${el.dataset.tip.split('\n').filter(Boolean).map(l => `<div>${esc(l)}</div>`).join('')}`;
  tipEl.hidden = false;
  const w = tipEl.offsetWidth, h = tipEl.offsetHeight;
  tipEl.style.left = Math.min(window.innerWidth - w - 8, e.clientX + 14) + 'px';
  tipEl.style.top = Math.min(window.innerHeight - h - 8, e.clientY + 14) + 'px';
});
document.addEventListener('click', e => {
  const c = e.target.closest('[data-cat]');
  if (!c || !c.dataset.cat) return;
  if (!$('#txCat').options.length) $('#txCat').innerHTML = catOptions('', 'All categories');
  $('#txCat').value = c.dataset.cat; view.merchant = ''; $('#vizTip').hidden = true;
  location.hash === '#transactions' ? loadTx() : (location.hash = 'transactions');
});

async function loadTips() {
  loadPlan();
  try {
    const r = await api('/api/reports/current');
    $('#ovTips').innerHTML = tipsHTML(r.advice.slice(0, 4)) || `<p class="empty">Nothing to flag this week. Keep it up.</p>`;
  } catch (e) { $('#ovTips').innerHTML = `<p class="empty">${esc(e.message)}</p>`; }
}
const CH_STATUS = {on_track:['', 'On track'], in_progress:['', 'In progress'], over:['bad', 'Over'], met:['good', 'Done ✓'], missed:['bad', 'Missed']};
const chVal = (c, v) => c.unit === 'eur' ? eur(v, true) : c.unit === 'days' ? `${v} day${v === 1 ? '' : 's'}` : `${v}×`;
function challengesHTML(list) {
  return list.map(c => {
    const pct = c.target ? Math.min(100, c.value / c.target * 100) : (c.value > 0 ? 100 : 0);
    const st = CH_STATUS[c.status] || ['', ''];
    const fill = c.status === 'over' || c.status === 'missed' ? 'bad' : (c.type === 'max' && pct >= 80 && c.status !== 'met' ? 'warn' : '');
    return `<div class="ch"><strong>${esc(c.title)}</strong><span class="pill ${st[0]}">${st[1]}</span>
      <div class="track" style="grid-column:1/-1"><div class="fill ${fill}" style="width:${c.type === 'max' && c.target === 0 ? (c.value ? 100 : 0) : pct}%"></div></div>
      <p class="small muted">${esc(c.detail)} <span class="val">${chVal(c, c.value)} of ${chVal(c, c.target)}${c.type === 'max' ? ' max' : ''}</span></p></div>`;
  }).join('');
}
async function loadPlan() {
  try {
    const {current, last} = await api('/api/plan');
    $('#planList').innerHTML = current.challenges.length ? challengesHTML(current.challenges)
      : '<p class="empty">Your first challenges appear once Sprout has a week of your transactions.</p>';
    $('#planNote').textContent = current.challenges.length ? `${shortDate(current.start)} – ${shortDate(current.end)}` : '';
    $('#planLast').textContent = last.challenges.length ? `Last week you met ${last.met} of ${last.challenges.length} challenges.` : '';
  } catch (e) { $('#planList').innerHTML = `<p class="empty">${esc(e.message)}</p>`; }
}
function tipsHTML(tips) {
  return tips.map(t => `<div class="tip ${t.level}"><div><div class="t"><strong>${esc(t.title)}</strong>${t.saving_month >= 5 ? `<span class="pill good">save ~${eur(t.saving_month, true)}/mo</span>` : ''}</div><p class="small muted" style="margin-top:2px">${esc(t.detail)}</p></div></div>`).join('');
}

/* ---------- transactions ---------- */
async function loadTx() {
  const [y, m] = view.month.split('-').map(Number);
  $('#txTitle').textContent = `${MONTHS[m-1]} transactions`;
  if (!$('#txCat').options.length) $('#txCat').innerHTML = catOptions('', 'All categories');
  if (!$('#fCat').options.length) $('#fCat').innerHTML = catOptions('', 'Auto');
  const q = new URLSearchParams({month:view.month, q:$('#txSearch').value, cat:$('#txCat').value, merchant:view.merchant});
  const list = await api('/api/transactions?' + q);
  $('#txFilterNote').hidden = !view.merchant;
  $('#txFilterNote').innerHTML = view.merchant ? `Showing only <strong>${esc(view.merchant)}</strong>. <button class="linkbtn" id="clearMerchant">Show all</button>` : '';
  $('#txList').innerHTML = list.length ? list.map(t => `
    <div class="row" data-id="${esc(t.id)}">
      <span class="d">${shortDate(t.date)}</span>
      <span class="desc"><strong>${esc(t.merchant)}</strong>${t.source === "cash" ? " <span class=\"chip\">cash</span>" : ""}${t.pending ? ' <span class="pill">pending</span>' : ''}<div class="raw">${esc(t.raw_name)}</div></span>
      <span class="amt ${t.amount > 0 ? 'in' : ''}">${eur(t.amount)}</span>
      <span class="x"><select data-act="cat" aria-label="Category">${catOptions(t.category)}</select>
      ${view.pendingDelete === t.id ? `<button class="btn danger sm" data-act="del-yes">Delete</button><button class="linkbtn" data-act="del-no">Keep</button>` : `<button class="linkbtn" data-act="del">Remove</button>`}</span>
    </div>`).join('') : `<p class="empty">No transactions match.</p>`;
}

/* ---------- stores ---------- */
async function loadStores() {
  const [r, rec] = await Promise.all([api(`/api/stores?days=${view.storeDays}`), api('/api/recurring')]);
  const max = r.stores[0]?.total || 1;
  $('#storeList').innerHTML = r.stores.length ? `<p class="note" style="margin-bottom:6px">${shortDate(r.start)} – ${shortDate(r.end)} · ${eur(r.spent)} across ${r.stores.length} stores</p>` + r.stores.map(x => `
    <div class="store-bar" data-merchant="${esc(x.merchant)}">
      <button class="clickable" data-merchant="${esc(x.merchant)}"><strong>${esc(x.merchant)}</strong> <span class="note">${x.count} visit${x.count === 1 ? '' : 's'} · avg ${eur(x.avg)} · ${Math.round(x.share * 100)}%</span></button>
      <span class="amt">${eur(x.total)}</span>
      <div class="track"><div class="fill" style="width:${x.total / max * 100}%"></div></div>
      <span class="small" style="grid-column:1/-1;display:flex;gap:8px;align-items:center;flex-wrap:wrap">Category for all purchases here: <select data-act="rule" style="width:auto">${catOptions(x.category)}</select>${x.has_rule ? '<span class="pill">your rule</span>' : ''}</span>
    </div>`).join('') : `<p class="empty">No purchases in this period.</p>`;
  $('#recurList').innerHTML = rec.length ? rec.map(x => `<div class="row" style="grid-template-columns:minmax(0,1fr) auto"><span><strong>${esc(x.merchant)}</strong><div class="raw">${esc(catLabel[x.category] || '')} · last ${shortDate(x.last)}</div></span><span class="amt">${eur(x.monthly)}/mo</span></div>`).join('') +
    `<p class="small" style="margin-top:10px">Total about <strong class="num">${eur(rec.reduce((a, x) => a + x.monthly, 0))}</strong> a month.</p>` : `<p class="empty">Needs about two months of data to spot these.</p>`;
}

/* ---------- reports ---------- */
async function loadReports() {
  const list = await api('/api/reports');
  const items = [{week:'current', label:'This week (so far)'}, ...list.map(w => ({...w, label:`${shortDate(w.start)} – ${shortDate(w.end)}`}))];
  if (!view.week) view.week = list[0]?.week || 'current';
  $('#weekList').innerHTML = items.map(w => `<button data-week="${w.week}" aria-pressed="${w.week === view.week}"><span>${esc(w.label)}</span>${w.spent != null ? `<span class="num small ${w.spent > w.allowance ? '' : 'muted'}" style="color:${w.spent > w.allowance * 1.05 ? 'var(--bad)' : ''}">${eur(w.spent, true)}</span>` : '<span></span>'}<span class="note">${w.week === 'current' ? 'updates live' : w.week}${w.has_coach ? ' · coach note' : ''}</span></button>`).join('');
  showReport(view.week);
}
async function showReport(week) {
  view.week = week;
  document.querySelectorAll('#weekList button').forEach(b => b.setAttribute('aria-pressed', b.dataset.week === week));
  const box = $('#reportBox'); box.innerHTML = '<p class="empty">Loading…</p>';
  let r;
  try { r = await api(week === 'current' ? '/api/reports/current' : `/api/reports/${week}`); } catch (e) { box.innerHTML = `<p class="empty">${esc(e.message)}</p>`; return; }
  const diff = r.prev_spent ? (r.spent - r.prev_spent) / r.prev_spent : null;
  const over = r.spent - r.allowance;
  box.innerHTML = `
    <div class="head"><h2>${week === 'current' ? 'This week so far' : `Week of ${shortDate(r.start)}`}</h2><span class="note">${shortDate(r.start)} – ${shortDate(r.end)} · ${r.tx_count} transactions</span></div>
    <div class="kpis">
      <div><div class="label">Spent</div><div class="v">${eur(r.spent)}</div></div>
      <div><div class="label">Weekly budget</div><div class="v" style="color:${over > 0 ? 'var(--bad)' : 'var(--good)'}">${over > 0 ? '+' : ''}${eur(over)}</div></div>
      <div><div class="label">vs last week</div><div class="v">${diff == null ? '–' : (diff > 0 ? '+' : '') + Math.round(diff * 100) + '%'}</div></div>
      <div><div class="label">4-week average</div><div class="v">${r.avg4_spent == null ? '–' : eur(r.avg4_spent)}</div></div>
    </div>
    ${r.complete ? `<div style="margin-bottom:16px">${r.coach ? `<div class="label" style="margin-bottom:6px">Note from your coach</div><div class="coach">${esc(r.coach)}</div>` : (S.coach_available ? `<button class="btn ghost sm" id="coachBtn" data-week="${r.week}">Ask Claude for a written summary</button> <span class="note" id="coachNote"></span>` : '')}</div>` : ''}
    ${r.challenges && r.challenges.challenges.length ? `<h3 style="margin-bottom:8px">Challenges${r.complete ? ` · ${r.challenges.met} of ${r.challenges.challenges.length} met` : ''}</h3><div class="challenges" style="margin-bottom:18px">${challengesHTML(r.challenges.challenges)}</div>` : ''}
    <h3 style="margin-bottom:8px">Advice</h3>
    <div class="tips" style="margin-bottom:18px">${tipsHTML(r.advice) || '<p class="empty">Nothing to flag.</p>'}</div>
    <div class="grid" style="gap:20px">
      <div class="s6"><h3 style="margin-bottom:8px">Stores</h3>${r.stores.map(x => `<div class="store-bar"><span><strong>${esc(x.merchant)}</strong> <span class="note">${x.count}×</span></span><span class="amt">${eur(x.total)}</span></div>`).join('') || '<p class="empty">–</p>'}${r.store_count > r.stores.length ? `<p class="note">+ ${r.store_count - r.stores.length} more</p>` : ''}</div>
      <div class="s6"><h3 style="margin-bottom:8px">Categories</h3><div class="bars">${r.categories.filter(c => c.category !== 'savings').map(c => { const p = c.weekly_budget ? c.spent / c.weekly_budget : 1.01; return `<div class="bar-row"><span>${esc(c.label)}</span><span class="num small">${eur(c.spent, true)} <span class="muted">/ ${eur(c.weekly_budget, true)}</span></span><div class="track"><div class="fill ${status(p)}" style="width:${Math.min(100, p * 100)}%"></div></div></div>`; }).join('') || '<p class="empty">–</p>'}</div></div>
    </div>
    ${r.biggest ? `<p class="small" style="margin-top:16px">Biggest purchase: <strong>${esc(r.biggest.merchant)}</strong>, ${eur(r.biggest.amount)} on ${shortDate(r.biggest.date)}.</p>` : ''}
    ${r.new_stores.length ? `<p class="small muted">New stores this week: ${r.new_stores.map(esc).join(', ')}</p>` : ''}`;
}

/* ---------- budget ---------- */
function renderBudget() {
  const s = S.summary, income = s.income > 0 ? s.income : (+S.settings.expected_income || 0);
  $('#splitBasis').textContent = s.income > 0 ? `Based on ${eur(s.income, true)} in this month` : income ? `Based on expected ${eur(income, true)}` : 'Set your expected income under Banks & settings';
  const groups = [['needs','Needs',.5],['wants','Wants & fun',.3],['save','Savings & investing',.2]];
  $('#splitBars').innerHTML = groups.map(([k, name, target]) => {
    const v = S.categories.filter(c => c.group === k).reduce((a, c) => a + (s.by_cat[c.id] || 0), 0);
    const share = income ? v / income : 0;
    const cls = k === 'save' ? (share >= target ? '' : 'warn') : status(share / target);
    return `<div class="bar-row"><span><strong>${name}</strong> <span class="muted small">guide ${target * 100}%</span></span><span class="num small">${eur(v, true)} · ${income ? Math.round(share * 100) + '%' : '–'}</span><div class="track"><div class="fill ${cls}" style="width:${Math.min(100, share * 100)}%"></div></div></div>`;
  }).join('');
  const rows = S.categories.filter(c => c.group !== 'income' && c.group !== 'transfer').map(c => {
    const spent = s.by_cat[c.id] || 0, b = S.budgets[c.id] || 0, p = b ? spent / b : (spent ? 1.01 : 0);
    const st = c.id === 'savings' ? (spent >= b ? ['good','Hit it'] : ['warn', `${eur(b - spent, true)} to go`]) : p > 1 ? ['bad','Over'] : p >= .8 ? ['warn','Close'] : ['good','On track'];
    return `<tr><td>${esc(c.label)}</td><td class="r"><input type="number" min="0" step="5" data-cat="${c.id}" value="${b}" aria-label="${esc(c.label)} monthly limit"></td><td class="r num">${eur(spent, true)}</td><td class="r num">${c.id === 'savings' ? '' : eur(b - spent, true)}</td><td><span class="pill ${st[0]}">${st[1]}</span></td></tr>`;
  }).join('');
  $('#budgetTable').innerHTML = `<thead><tr><th>Category</th><th class="r">Monthly limit</th><th class="r">Spent</th><th class="r">Left</th><th>Status</th></tr></thead><tbody>${rows}</tbody><tfoot><tr><td><strong>Spending total</strong></td><td class="r num">${eur(S.spend_budget, true)}</td><td class="r num">${eur(s.spent, true)}</td><td class="r num">${eur(S.spend_budget - s.spent, true)}</td><td></td></tr></tfoot>`;
}
let suggestions = [];
async function loadSuggestions() {
  suggestions = await api('/api/budget_suggestions');
  $('#suggestBox').hidden = !suggestions.length;
  $('#suggestTable').innerHTML = `<thead><tr><th>Category</th><th class="r">Now</th><th class="r">Avg spent</th><th class="r">Suggested</th><th>Why</th><th></th></tr></thead><tbody>${suggestions.map((x, i) => `<tr><td>${esc(x.label)}</td><td class="r num">${eur(x.current, true)}</td><td class="r num">${eur(x.avg, true)}</td><td class="r num"><strong>${eur(x.suggested, true)}</strong></td><td class="small muted">${esc(x.reason)}</td><td><button class="btn ghost sm" data-apply="${i}">Apply</button></td></tr>`).join('')}</tbody>`;
}
async function applySuggestions(list) {
  await api('/api/budgets', {method:'PUT', body:Object.fromEntries(list.map(x => [x.category, x.suggested]))});
  toast(list.length === 1 ? `${list[0].label} budget set to ${eur(list[0].suggested, true)}` : 'Budgets updated'); await load();
}

/* ---------- goals ---------- */
function monthsUntil(due) { if (!due) return null; const [y, m] = due.split('-').map(Number); return Math.max(1, (y - TODAY.getFullYear()) * 12 + (m - TODAY.getMonth() - 1)); }
function renderGoals() {
  $('#goalList').innerHTML = S.goals.length ? S.goals.map(g => {
    const pct = Math.min(1, g.saved / g.target), left = Math.max(0, g.target - g.saved), mo = monthsUntil(g.due);
    const plan = left === 0 ? '<span class="pill good">Done</span>' : mo ? `Save <strong class="num">${eur(left / mo, true)}</strong>/month to reach it by ${shortDate(g.due)} ${g.due.slice(0, 4)}` : `${eur(left, true)} to go`;
    return `<div style="display:grid;gap:8px;padding:14px 0;border-top:1px solid var(--line)" data-gid="${esc(g.id)}">
      <div class="head" style="margin:0"><h3>${esc(g.name)}</h3><span class="num">${eur(g.saved, true)} <span class="muted">of ${eur(g.target, true)}</span></span></div>
      <div class="track"><div class="fill" style="width:${pct * 100}%"></div></div>
      <div class="head" style="margin:0"><span class="small muted">${plan}</span><span class="actions"><input type="number" min="0" step="5" placeholder="€" style="width:6em" aria-label="Amount to add"><button class="btn ghost sm" data-act="gadd">Add money</button><button class="linkbtn" data-act="gdel">Remove</button></span></div>
    </div>`;
  }).join('') : `<p class="empty">No goals yet. An emergency fund is a good first one.</p>`;
}

/* ---------- banks & settings ---------- */
let ebBanks = null;
async function renderEB() {
  $('#ebList').innerHTML = S.eb_accounts.length ? S.eb_accounts.map(a => `<div class="row" style="grid-template-columns:minmax(0,1fr) auto"><span><strong>${esc(a.bank)}</strong> · ${esc(a.name)}${a.iban_end ? ` ··${esc(a.iban_end)}` : ''}<div class="raw">${a.expired ? '<span style="color:var(--bad)">Access expired. Log in again below to keep syncing.</span>' : a.last_error ? `<span style="color:var(--bad)">${esc(a.last_error)}</span>` : `${a.last_sync ? `Last synced ${esc(a.last_sync.replace('T', ' '))}` : 'Not synced yet'}${a.valid_until ? ` · access until ${shortDate(a.valid_until.slice(0, 10))} ${a.valid_until.slice(0, 4)}` : ''}`}</div></span><button class="linkbtn" data-eb="${esc(a.uid)}">Disconnect</button></div>`).join('') : '';
  if (S.demo) { $('#ebStatus').textContent = 'off in demo'; $('#ebConnect').hidden = true; $('#ebNote').textContent = 'Start Sprout without --demo to connect your real bank.'; return; }
  if (!S.eb_configured) { $('#ebStatus').textContent = 'not set up'; $('#ebConnect').hidden = true; $('#ebNote').textContent = 'Add ENABLEBANKING_APP_ID to .env and put enablebanking.pem in the app folder, then restart.'; return; }
  $('#ebConnect').hidden = false;
  if (ebBanks) return;
  $('#ebStatus').textContent = 'checking…';
  try {
    const st = await api('/api/eb/status');
    if (!st.active) { $('#ebStatus').textContent = 'app inactive'; $('#ebNote').textContent = 'Enable Banking says your app is not active yet. Finish “Activate by linking accounts” in their control panel, then reload this page.'; $('#ebStart').disabled = true; return; }
    $('#ebStatus').textContent = 'active';
    ebBanks = await api('/api/eb/banks?country=DE');
    fillEBBanks();
    $('#ebNote').textContent = S.eb_accounts.length ? 'Transactions sync every 6 hours while Sprout runs (banks allow a few automatic updates a day).' : 'Use the same bank you linked in the Enable Banking control panel.';
  } catch (e) { $('#ebStatus').textContent = 'error'; $('#ebNote').textContent = e.message; }
}
function fillEBBanks() {
  const q = $('#ebFilter').value.toLowerCase();
  const list = (ebBanks || []).filter(b => b.name.toLowerCase().includes(q));
  $('#ebBank').innerHTML = list.map(b => `<option value="${esc(b.name)}">${esc(b.name)}</option>`).join('');
  if (list.length === 1) $('#ebBank').value = list[0].name;
}
function renderBanks() {
  renderEB();
  $('#plaidCard').hidden = !S.plaid_configured && !S.banks.length;
  $('#plaidEnv').textContent = S.plaid_configured ? `Plaid ${S.plaid_env}` : 'Plaid not set up';
  $('#bankList').innerHTML = S.banks.length ? S.banks.map(b => `<div class="row" style="grid-template-columns:minmax(0,1fr) auto"><span><strong>${esc(b.institution)}</strong><div class="raw">${b.last_error ? `<span style="color:var(--bad)">${esc(b.last_error)}</span>` : b.last_sync ? `Last synced ${esc(b.last_sync.replace('T', ' '))}` : 'Not synced yet'}</div></span><button class="linkbtn" data-item="${esc(b.item_id)}">Disconnect</button></div>`).join('') : `<p class="empty">No banks connected.</p>`;
  $('#connectBtn').disabled = !S.plaid_configured;
  $('#plaidNote').textContent = !S.plaid_configured ? 'Add your Plaid keys to the .env file and restart the app (see README).'
    : S.plaid_env === 'sandbox' ? 'Sandbox mode: Plaid shows test banks with fake data. Switch PLAID_ENV to production once Plaid approves your account to connect your real bank.' : 'New transactions sync automatically every 6 hours, or press Sync bank.';
  if (document.activeElement?.id !== 'setDticket') $('#setDticket').value = S.settings.dticket_price;
  if (document.activeElement?.id !== 'setIncome') $('#setIncome').value = S.settings.expected_income || '';
  $('#setSemester').checked = !!S.settings.has_semesterticket;
}
async function connectBank() {
  if (!window.Plaid) {
    await new Promise(res => { const s = document.createElement('script'); s.src = 'https://cdn.plaid.com/link/v2/stable/link-initialize.js'; s.onload = s.onerror = res; document.head.appendChild(s); });
  }
  if (!window.Plaid) { toast("Plaid Link didn't load. Check your internet connection."); return; }
  try {
    const {link_token} = await api('/api/plaid/link_token', {method:'POST'});
    const handler = Plaid.create({
      token: link_token,
      onSuccess: async (public_token, meta) => {
        toast('Connected. Pulling transactions…');
        try { const r = await api('/api/plaid/exchange', {method:'POST', body:{public_token, institution:meta?.institution?.name}}); toast(`Imported ${r.added} transactions`); await load(); }
        catch (e) { toast(e.message); }
      },
      onExit: (err) => { if (err) toast(err.display_message || err.error_message || 'Bank connection was not completed.'); },
    });
    handler.open();
  } catch (e) { toast(e.message); }
}
async function handleCSV(file, commit) {
  if (!file) return;
  const fd = new FormData(); fd.append('file', file); if (commit) fd.append('commit', '1');
  const box = $('#importPreview'); box.hidden = false;
  try {
    const r = await api('/api/import', {method:'POST', body:fd});
    if (commit) { box.hidden = true; $('#csvFile').value = ''; toast(`Imported ${r.added}${r.skipped ? `, skipped ${r.skipped} already here` : ''}`); view.month = r.last_date.slice(0, 7); await load(); return; }
    box.innerHTML = `<p><strong>${r.count} transactions</strong> from ${shortDate(r.from)} ${r.from.slice(0, 4)} to ${shortDate(r.to)} ${r.to.slice(0, 4)}.</p>
      <div class="scroll" style="margin:8px 0"><table><thead><tr><th>Date</th><th>Store</th><th>Category</th><th class="r">Amount</th></tr></thead><tbody>${r.sample.map(x => `<tr><td>${shortDate(x.date)}</td><td>${esc(x.merchant)}<div class="raw note">${esc(x.raw)}</div></td><td>${esc(x.category)}</td><td class="r num">${eur(x.amount)}</td></tr>`).join('')}</tbody></table></div>
      <div class="actions"><button class="btn" id="doImport">Import ${r.count}</button><button class="btn ghost" id="cancelImport">Cancel</button></div>`;
    pendingFile = file;
  } catch (e) { box.innerHTML = `<p style="color:var(--bad)">${esc(e.message)}</p>`; }
}
let pendingFile = null;

/* ---------- investing ---------- */
function renderInvest() {
  const P = Math.max(0, +$('#ivMonthly').value || 0), Y = Math.min(50, Math.max(1, Math.round(+$('#ivYears').value || 1)));
  const R = Math.max(0, +$('#ivRate').value || 0) / 100, S0 = Math.max(0, +$('#ivStart').value || 0);
  const grow = yrs => { let bal = S0, inn = S0; const pts = [[0, S0, S0]]; for (let m = 1; m <= yrs * 12; m++) { bal = bal * (1 + R / 12) + P; inn += P; if (m % 12 === 0) pts.push([m / 12, bal, inn]); } return pts; };
  const pts = grow(Y), end = pts[pts.length - 1];
  $('#ivIn').textContent = eur(end[2], true); $('#ivGrowth').textContent = eur(end[1] - end[2], true); $('#ivEnd').textContent = eur(end[1], true);
  $('#ivLate').textContent = Y > 10 ? eur(grow(Y - 10).slice(-1)[0][1], true) : '–';
  const W = 640, H = 230, L = 62, Rt = 12, T = 12, B = 28;
  const nice = v => { const p = Math.pow(10, Math.floor(Math.log10(v || 1))); const n = v / p; return (n <= 1 ? 1 : n <= 2 ? 2 : n <= 5 ? 5 : 10) * p; };
  const step = nice(Math.max(1, end[1]) / 4), top = Math.ceil(Math.max(1, end[1]) / step) * step;
  const x = yr => L + (W - L - Rt) * (yr / Y), yv = v => T + (H - T - B) * (1 - v / top);
  const lbl = v => v >= 1e6 ? '€' + (v / 1e6).toFixed(1) + 'M' : v >= 1e3 ? '€' + Math.round(v / 1e3) + 'k' : '€' + Math.round(v);
  let g = '';
  for (let v = 0; v <= top + 1e-6; v += step) g += `<line x1="${L}" x2="${W - Rt}" y1="${yv(v)}" y2="${yv(v)}" stroke="var(--line)"/><text x="${L - 8}" y="${yv(v) + 4}" text-anchor="end" font-size="11" fill="var(--muted)" font-family="IBM Plex Mono,monospace">${lbl(v)}</text>`;
  const xs = Y <= 10 ? 1 : Y <= 25 ? 5 : 10;
  for (let yr = 0; yr <= Y; yr += xs) g += `<text x="${x(yr)}" y="${H - 8}" text-anchor="middle" font-size="11" fill="var(--muted)" font-family="IBM Plex Mono,monospace">${yr}y</text>`;
  const line = k => pts.map((p, i) => `${i ? 'L' : 'M'}${x(p[0]).toFixed(1)},${yv(p[k]).toFixed(1)}`).join('');
  $('#ivChart').innerHTML = `<svg viewBox="0 0 ${W} ${H}" role="img" aria-label="Balance after ${Y} years: ${eur(end[1], true)}">${g}<path d="${line(1)}L${x(Y)},${yv(0)}L${x(0)},${yv(0)}Z" fill="var(--c-main)" fill-opacity=".14"/><path d="${line(1)}" fill="none" stroke="var(--c-main)" stroke-width="2.5"/><path d="${line(2)}" fill="none" stroke="var(--c-base)" stroke-width="1.5" stroke-dasharray="4 4"/><circle cx="${x(Y)}" cy="${yv(end[1])}" r="4.5" fill="var(--c-main)"/></svg>`;
}

/* ---------- routing & events ---------- */
const TABS = ['overview','transactions','stores','reports','budget','goals','invest','banks'];
const currentTab = () => TABS.includes(location.hash.slice(1)) ? location.hash.slice(1) : 'overview';
function route() {
  const t = currentTab();
  document.querySelectorAll('[data-panel]').forEach(p => p.hidden = p.id !== 'p-' + t);
  document.querySelectorAll('#tabs a').forEach(a => a.getAttribute('href') === '#' + t ? a.setAttribute('aria-current', 'page') : a.removeAttribute('aria-current'));
  if (!S) return;
  ({transactions:loadTx, stores:loadStores, reports:loadReports, budget:loadSuggestions, overview:loadTips, invest:renderInvest}[t] || (() => {}))();
}
window.addEventListener('hashchange', route);
const guard = fn => async (...a) => { try { await fn(...a); } catch (e) { toast(e.message); } };

function shiftMonth(d) { const [y, m] = view.month.split('-').map(Number); const dt = new Date(y, m - 1 + d, 1); view.month = `${dt.getFullYear()}-${pad(dt.getMonth() + 1)}`; guard(load)(); }
$('#prevM').onclick = () => shiftMonth(-1);
$('#nextM').onclick = () => shiftMonth(1);
$('#syncBtn').onclick = guard(async () => { $('#syncBtn').disabled = true; try { const r = await api('/api/sync', {method:'POST'}); toast(r.errors.length ? r.errors[0] : `Synced: ${r.added} new, ${r.modified} updated`); await load(); } finally { $('#syncBtn').disabled = false; } });

document.addEventListener('click', e => {
  const m = e.target.closest('[data-merchant].clickable');
  if (m) { view.merchant = m.dataset.merchant; $('#txSearch').value = ''; $('#txCat').value = ''; location.hash === '#transactions' ? loadTx() : (location.hash = 'transactions'); }
  if (e.target.id === 'clearMerchant') { view.merchant = ''; loadTx(); }
});

$('#txSearch').addEventListener('input', () => { clearTimeout(window._qt); window._qt = setTimeout(guard(loadTx), 250); });
$('#txCat').addEventListener('change', guard(loadTx));
$('#txList').addEventListener('change', guard(async e => {
  if (e.target.dataset.act !== 'cat') return;
  await api(`/api/transactions/${e.target.closest('.row').dataset.id}`, {method:'PATCH', body:{category:e.target.value}});
  toast('Category changed for this purchase. To change every purchase at this store, use the Stores tab.'); await load();
}));
$('#txList').addEventListener('click', guard(async e => {
  const b = e.target.closest('button'); if (!b) return; const id = b.closest('.row').dataset.id;
  if (b.dataset.act === 'del') { view.pendingDelete = id; loadTx(); }
  if (b.dataset.act === 'del-no') { view.pendingDelete = null; loadTx(); }
  if (b.dataset.act === 'del-yes') { view.pendingDelete = null; await api(`/api/transactions/${id}`, {method:'DELETE'}); await load(); }
}));
$('#fDate').value = TODAY_ISO;
$('#fPaid').onclick = e => { const b = e.target.closest('button'); if (!b) return; view.paid = b.dataset.v; $('#fPaid').querySelectorAll('button').forEach(x => x.setAttribute('aria-pressed', x === b)); };
$('#quickCash').addEventListener('submit', guard(async e => {
  e.preventDefault();
  const amount = +$('#qcAmt').value; if (!amount) return;
  const description = $('#qcDesc').value.trim() || 'Cash';
  await api('/api/transactions', {method:'POST', body:{description, amount, date:TODAY_ISO, type:'out', paid:'cash'}});
  toast(`Logged ${eur(amount)} cash · ${description}`); $('#qcAmt').value = ''; $('#qcDesc').value = ''; view.month = TODAY_ISO.slice(0, 7); await load();
}));
$('#setCash').addEventListener('change', guard(async e => {
  if (e.target.value === '') return;
  await api('/api/cash/on_hand', {method:'POST', body:{amount:+e.target.value}});
  toast(`Wallet set to ${eur(+e.target.value)}`); e.target.value = ''; await load();
}));
$('#fType').onclick = e => { const b = e.target.closest('button'); if (!b) return; view.txType = b.dataset.v; $('#fType').querySelectorAll('button').forEach(x => x.setAttribute('aria-pressed', x === b)); };
$('#addForm').addEventListener('submit', guard(async e => {
  e.preventDefault();
  await api('/api/transactions', {method:'POST', body:{description:$('#fDesc').value, amount:$('#fAmt').value, date:$('#fDate').value, type:view.txType, paid:view.paid || 'cash', category:$('#fCat').value}});
  toast(`Added ${$('#fDesc').value}`); view.month = $('#fDate').value.slice(0, 7); $('#fDesc').value = ''; $('#fAmt').value = ''; await load();
}));

$('#storeRange').onclick = e => { const b = e.target.closest('button'); if (!b) return; view.storeDays = +b.dataset.d; $('#storeRange').querySelectorAll('button').forEach(x => x.setAttribute('aria-pressed', x === b)); guard(loadStores)(); };
$('#storeList').addEventListener('change', guard(async e => {
  if (e.target.dataset.act !== 'rule') return;
  const merchant = e.target.closest('[data-merchant]').dataset.merchant;
  await api('/api/stores/rule', {method:'POST', body:{merchant, category:e.target.value}});
  toast(`Every purchase at ${merchant} is now ${catLabel[e.target.value]}`); await load();
}));

$('#weekList').addEventListener('click', e => { const b = e.target.closest('button'); if (b) guard(showReport)(b.dataset.week); });
$('#reportBox').addEventListener('click', guard(async e => {
  if (e.target.id !== 'coachBtn') return;
  e.target.disabled = true; $('#coachNote').textContent = 'Writing… this can take up to a minute.';
  try { await api(`/api/reports/${e.target.dataset.week}/coach`, {method:'POST'}); await showReport(e.target.dataset.week); }
  catch (err) { $('#coachNote').textContent = err.message; e.target.disabled = false; }
}));

$('#budgetTable').addEventListener('change', guard(async e => {
  const c = e.target.dataset.cat; if (!c) return;
  await api('/api/budgets', {method:'PUT', body:{[c]: +e.target.value || 0}}); toast(`${catLabel[c]} budget saved`); await load();
}));
$('#suggestTable').addEventListener('click', guard(async e => { const i = e.target.dataset.apply; if (i != null) await applySuggestions([suggestions[+i]]); }));
$('#applyAll').onclick = guard(() => applySuggestions(suggestions));

$('#goalForm').addEventListener('submit', guard(async e => {
  e.preventDefault();
  await api('/api/goals', {method:'POST', body:{name:$('#gName').value, target:$('#gTarget').value, saved:$('#gSaved').value, due:$('#gDue').value}});
  e.target.reset(); toast('Goal added'); await load();
}));
$('#goalList').addEventListener('click', guard(async e => {
  const b = e.target.closest('button'); if (!b) return; const wrap = b.closest('[data-gid]'), id = wrap.dataset.gid;
  if (b.dataset.act === 'gadd') { const v = +wrap.querySelector('input').value; if (!v) return; await api(`/api/goals/${id}`, {method:'PATCH', body:{add:v}}); toast(`Added ${eur(v)}`); await load(); }
  if (b.dataset.act === 'gdel') { await api(`/api/goals/${id}`, {method:'DELETE'}); await load(); }
}));

$('#connectBtn').onclick = connectBank;
$('#ebFilter').addEventListener('input', fillEBBanks);
$('#ebStart').onclick = async () => {
  const bankName = $('#ebBank').value;
  if (!bankName) { toast('Choose your bank first.'); return; }
  // Open the tab right away, inside the click: browsers block tabs opened after waiting for the server.
  const tab = window.open('', '_blank');
  if (tab) tab.document.write('<p style="font:16px system-ui;padding:24px">Opening your bank login…</p>');
  $('#ebStart').disabled = true;
  try {
    const {url} = await api('/api/eb/start', {method:'POST', body:{bank:bankName}});
    $('#ebLink').href = url;
    $('#ebStep2').hidden = false;
    if (tab && !tab.closed) { tab.location.href = url; toast('Your bank login is open in a new tab.'); }
    else { toast('Your browser blocked the new tab. Use the link under the button.'); }
  } catch (e) {
    if (tab && !tab.closed) tab.close();
    toast(e.message);
  } finally { $('#ebStart').disabled = false; }
};
$('#ebFinish').onclick = guard(async () => {
  $('#ebFinish').disabled = true; $('#ebFinish').textContent = 'Connecting and importing…';
  try {
    const r = await api('/api/eb/finish', {method:'POST', body:{url:$('#ebPaste').value}});
    $('#ebPaste').value = ''; $('#ebStep2').hidden = true;
    toast(`Connected ${r.bank}: ${r.accounts} account${r.accounts === 1 ? '' : 's'}, ${r.sync.added} transactions imported${r.sync.errors.length ? '. ' + r.sync.errors[0] : ''}`);
    await load();
  } finally { $('#ebFinish').disabled = false; $('#ebFinish').textContent = 'Finish connecting'; }
});
$('#ebList').addEventListener('click', guard(async e => { const uid = e.target.dataset.eb; if (!uid) return; await api(`/api/eb/accounts/${uid}`, {method:'DELETE'}); toast('Account disconnected. Its past transactions stay in your history.'); await load(); }));
$('#bankList').addEventListener('click', guard(async e => { const id = e.target.dataset.item; if (!id) return; await api(`/api/plaid/items/${id}`, {method:'DELETE'}); toast('Bank disconnected. Its past transactions stay in your history.'); await load(); }));
const drop = $('#drop');
$('#csvFile').addEventListener('change', e => handleCSV(e.target.files[0]));
['dragenter','dragover'].forEach(ev => drop.addEventListener(ev, e => { e.preventDefault(); drop.classList.add('over'); }));
['dragleave','drop'].forEach(ev => drop.addEventListener(ev, e => { e.preventDefault(); drop.classList.remove('over'); }));
drop.addEventListener('drop', e => handleCSV(e.dataTransfer.files[0]));
$('#importPreview').addEventListener('click', e => {
  if (e.target.id === 'doImport') handleCSV(pendingFile, true);
  if (e.target.id === 'cancelImport') { $('#importPreview').hidden = true; $('#csvFile').value = ''; pendingFile = null; }
});
const saveSetting = (k, v) => guard(async () => { await api('/api/settings', {method:'PUT', body:{[k]: v}}); toast('Saved'); await load(); })();
$('#setDticket').addEventListener('change', e => saveSetting('dticket_price', +e.target.value));
$('#setIncome').addEventListener('change', e => saveSetting('expected_income', +e.target.value));
$('#setSemester').addEventListener('change', e => saveSetting('has_semesterticket', e.target.checked));
['ivMonthly','ivYears','ivRate','ivStart'].forEach(id => $('#' + id).addEventListener('input', renderInvest));

route();
guard(load)();
})();
