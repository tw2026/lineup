/* Connects the Lineup page to its own database. The page itself is the same one that runs in Claude. */
(() => {
const cfg = window.LINEUP || {}, base = String(cfg.url || '').trim().replace(/\/+$/, '').replace(/\/rest\/v1$/, ''), pub = String(cfg.key || '').trim();
const get = k => { try { return localStorage.getItem(k) || ''; } catch { return ''; } }, put = (k, v) => { try { v ? localStorage.setItem(k, v) : localStorage.removeItem(k); } catch {} };
const keyOf = s => [...String(s || '').trim().toLowerCase()].map(x => x.codePointAt(0).toString(36)).join('_');
const L = window.LineupLive = { ready: !!(base && pub), me: null, crew: null, members: [], hint: '', offline: false, change() {}, out() {} };
let token = get('lineup-token'), state = null, busy = null, timer = 0;

L.say = {
  signed_out: 'You were signed out. Join your crew again.', name_taken: 'Someone in this crew already has that name. Add a last initial.', bad_name: 'Use a name between 1 and 30 letters.',
  bad_code: 'That code does not match a crew. Check it with whoever invited you.', crew_full: 'This crew is full.', full: 'Lineup is out of photo space. Delete an old cut, then try again.',
  not_yours: 'Only the person who posted it can do that.', own_cut: 'You can’t vote on your own cut.', gone: 'That was deleted a moment ago.', too_large: 'That photo is too big to save.',
  no_photo: 'That photo is missing. Add it again.', bad_cut: 'Check the date and price, then try again.', bad_plan: 'Pick 2 to 4 options.', offline: 'No connection. Check your internet and try again.',
  asleep: 'Lineup’s database isn’t answering. If nobody has used it for a week, its owner needs to wake it up in Supabase.'
};
const call = async (fn, args) => {
  let r; try { r = await fetch(`${base}/rest/v1/rpc/${fn}`, { method: 'POST', headers: { apikey: pub, 'Content-Type': 'application/json' }, body: JSON.stringify(args) }); }
  catch { throw { code: navigator.onLine === false ? 'offline' : 'asleep' }; }
  const t = await r.text(); let j = null; try { j = t ? JSON.parse(t) : null; } catch {}
  if (!r.ok) { const m = j?.message || '', code = L.say[m] ? m : r.status === 429 ? 'rate_limited' : r.status >= 500 || r.status === 404 ? 'asleep' : 'upstream_error'; if (code === 'signed_out' && token) drop(); throw { code, message: m }; }
  return j;
};
const as = (fn, args) => call(fn, { p_token: token, ...args });
const drop = () => { token = ''; put('lineup-token', ''); state = null; L.me = L.crew = null; L.members = []; clearTimeout(timer); for (const u of pics.values()) u.url && URL.revokeObjectURL(u.url); pics.clear(); try { caches.delete('lineup-photos'); } catch {} L.out(); };

/* what the page reads, in the shape it already expects */
const subs = {}, uid = {}, docs = { cuts: [], votes: [], plans: [], picks: [], saves: [] };
const emit = k => { const s = { docs: docs[k].map(d => ({ id: d.id, data: () => d })) }; subs[k]?.forEach(f => f(s)); };
const pull = () => busy ??= (async () => { try {
  const s = await as('lu_state', { p_rev: state?.rev || 0 }); L.offline = false;
  if (!s.same) { state = s; L.me = s.me; L.crew = s.crew; L.members = s.members; docs.cuts = s.cuts; docs.plans = s.plans;
    docs.votes = s.votes.map(v => { const id = v.cut + '-' + keyOf(v.who); uid[id] = v.uid; return { ...v, id }; });
    docs.picks = s.picks.map(p => ({ ...p, id: p.plan + '-' + keyOf(p.who) })); docs.saves = [{ ...s.saved, id: keyOf(s.me.name) }];
    Object.keys(docs).forEach(emit); L.change(); }
} finally { busy = null; } })();
const loop = () => { clearTimeout(timer); timer = setTimeout(async () => { if (token && !document.hidden) await pull().catch(() => { L.offline = true; }); if (token) loop(); }, 7000); };
document.addEventListener('visibilitychange', () => { if (!document.hidden && token) pull().catch(() => {}); });
const did = async p => { await p; if (busy) await busy.catch(() => {}); await pull().catch(() => {}); };

const db = {
  collection: k => ({ onSnapshot: f => { (subs[k] ??= []).push(f); if (state) f({ docs: docs[k].map(d => ({ id: d.id, data: () => d })) }); } }),
  doc: path => { const i = path.indexOf('/'), k = path.slice(0, i), id = path.slice(i + 1); return {
    set: v => k === 'cuts' ? did(as('lu_post_cut', { p_id: id, p_body: v, p_self: v.self, p_b: v.b, p_a: v.a, p_plan: v.plan || null }))
      : k === 'votes' ? did(as('lu_vote', { p_cut: v.cut, p_score: { idea: v.idea, exec: v.exec }, p_prompt: v.prompt, p_roast: v.roast }))
      : k === 'plans' ? did(as('lu_plan', { p_id: id, p_body: v, p_opts: v.opts, p_b: v.b }))
      : k === 'picks' ? did(as('lu_pick', { p_plan: v.plan, p_opt: v.opt })) : as('lu_save', { p_saved: v }),
    update: v => k === 'cuts' ? did(as('lu_open', { p_cut: id })) : did(as('lu_unroast', { p_vote: uid[id] })),
    delete: () => k === 'cuts' ? did(as('lu_delete_cut', { p_cut: id })) : k === 'plans' ? did(as('lu_delete_plan', { p_plan: id })) : Promise.resolve() }; }
};

/* photos: fetched once with the crew's permission, then kept on this phone */
const pics = new Map(), BLANK = 'data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7';
const b64 = b => new Promise((r, j) => { const f = new FileReader(); f.onload = () => r(f.result.slice(f.result.indexOf(',') + 1)); f.onerror = j; f.readAsDataURL(b); });
const bytes = s => { const t = atob(s), a = new Uint8Array(t.length); for (let i = 0; i < t.length; i++) a[i] = t.charCodeAt(i); return new Blob([a], { type: 'image/jpeg' }); };
const shelf = () => window.caches ? caches.open('lineup-photos').catch(() => null) : null;
const seat = id => { if (!/^[0-9a-f-]{36}$/.test(id || '')) return null; let p = pics.get(id); if (p) return p; p = { url: '' }; pics.set(id, p);
  p.job = (async () => { const c = await shelf(), k = '/photo/' + id; let b = await (await c?.match(k))?.blob(); if (!b) { b = bytes(await as('lu_photo', { p_id: id })); c?.put(k, new Response(b.slice(0, b.size, b.type))).catch(() => {}); }
    p.url = URL.createObjectURL(b); document.querySelectorAll(`img[src$="#${id}"]`).forEach(i => i.src = p.url); return p.url; })();
  p.job.catch(() => pics.delete(id)); return p; };
L.img = id => { const p = seat(id); return p ? p.url || BLANK + '#' + id : ''; };
L.wait = id => { const p = seat(id); return p ? p.job : Promise.reject(); };
const assets = { upload: async b => { const id = await as('lu_put_photo', { p_data: await b64(b) }); (await shelf())?.put('/photo/' + id, new Response(b)).catch(() => {}); return { id }; }, delete: id => as('lu_drop_photo', { p_id: id }) };

/* signing in */
const enter = async r => { token = r.token; put('lineup-token', token); await pull(); loop(); };
L.create = async (crew, name) => enter(await call('lu_create', { p_crew: crew, p_name: name }));
L.join = async (code, name) => enter(await call('lu_join', { p_code: code, p_name: name }));
L.adopt = async t => { const old = token; token = t; state = null; try { await pull(); put('lineup-token', t); loop(); } catch (e) { token = e.code === 'signed_out' ? '' : old; throw e; } };
L.rename = n => did(as('lu_rename', { p_name: n }));
L.kick = id => did(as('lu_remove', { p_member: id }));
L.leave = async () => { await as('lu_remove', { p_member: L.me.id }); drop(); };
L.recode = () => did(as('lu_newcode', {}));
L.token = () => token;
L.link = h => location.href.split('#')[0] + '#' + h;
L.boot = async () => { const [, k, v] = location.hash.match(/^#(join|me)=([\w-]+)$/) || [];
  if (k) history.replaceState(null, '', location.href.split('#')[0]); if (k === 'join') L.hint = v.toUpperCase();
  if (!L.ready) return; try { if (k === 'me') return await L.adopt(v); if (token) { await pull(); loop(); } } catch (e) { if (e.code !== 'signed_out') { L.offline = true; if (token) loop(); throw e; } } };
L.use = async n => n === 'db' ? db : n === 'assets' ? assets : null;
})();
