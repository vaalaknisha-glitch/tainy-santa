// «когда?» — серверная часть. Edge Function "kd" (Supabase, проект «Золотые номера»). Verify JWT: OFF.
// Секрет: KD_BOT_TOKEN. Маршруты: POST /kd (приложение, initData), POST /kd/hook (вебхук), GET /kd/setup, GET /kd/avatar, GET /kd/health.
// Кто нажал, не хранится: в базу идёт только HMAC(секрет из токена, telegram id).
const TOKEN = Deno.env.get('KD_BOT_TOKEN') ?? '';
const SB = Deno.env.get('SUPABASE_URL') ?? '';
function secretKey(): string {
  const k = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (k) return k;
  try { const m = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}'); return m.default ?? Object.values(m)[0] ?? ''; } catch { return ''; }
}
const KEY = secretKey();
const APP_URL = Deno.env.get('KD_APP_URL') ?? 'https://vaalaknisha-glitch.github.io/tainy-santa/kogda/';
const AMOUNTS = [10, 50, 100, 500];
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'content-type', 'Access-Control-Allow-Methods': 'POST, GET, OPTIONS' };
const json = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { ...CORS, 'Content-Type': 'application/json' } });

async function rpc(fn: string, args: Record<string, unknown>) {
  const h: Record<string, string> = { apikey: KEY, 'Content-Type': 'application/json' };
  if (KEY.startsWith('eyJ')) h.Authorization = 'Bearer ' + KEY;
  const r = await fetch(`${SB}/rest/v1/rpc/${fn}`, { method: 'POST', headers: h, body: JSON.stringify(args) });
  const t = await r.text();
  if (!r.ok) throw new Error(`rpc ${fn} ${r.status} ${t.slice(0, 200)}`);
  return t ? JSON.parse(t) : null;
}

const enc = new TextEncoder();
async function hmac(key: ArrayBuffer | Uint8Array, data: string) {
  const k = await crypto.subtle.importKey('raw', key, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return new Uint8Array(await crypto.subtle.sign('HMAC', k, enc.encode(data)));
}
const hex = (b: Uint8Array) => [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
const sha = async (s: string) => hex(new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode(s))));
// метка человека: из неё id не восстановить без токена бота
const mark = async (id: number) => hex(await hmac(enc.encode('kd-mark:' + TOKEN), String(id)));

async function checkInit(initData: string): Promise<{ id: number; src: string } | null> {
  if (!TOKEN || !initData || initData.length > 4096) return null;
  const p = new URLSearchParams(initData);
  const hash = p.get('hash'); if (!hash) return null;
  p.delete('hash');
  const dcs = [...p.entries()].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => `${k}=${v}`).join('\n');
  const calc = hex(await hmac(await hmac(enc.encode('WebAppData'), TOKEN), dcs));
  if (calc.length !== hash.length) return null;
  let diff = 0; for (let i = 0; i < calc.length; i++) diff |= calc.charCodeAt(i) ^ hash.charCodeAt(i);
  if (diff) return null;
  if (!(Date.now() / 1000 - Number(p.get('auth_date') || 0) < 86400)) return null;
  const sp = String(p.get('start_param') || ''); const src = /^s_[a-z0-9]{1,16}$/.test(sp) ? sp : '';
  try { const u = JSON.parse(p.get('user') || '{}'); return u.id ? { id: Number(u.id), src } : null; } catch { return null; }
}
async function tg(method: string, body: unknown) {
  const r = await fetch(`https://api.telegram.org/bot${TOKEN}/${method}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  return await r.json();
}
let BOT = Deno.env.get('KD_BOT_NAME') ?? '';
async function botName() {
  if (!BOT) { const r = await tg('getMe', {}); if (r.ok) BOT = r.result.username; }
  return BOT;
}
const appLink = async () => `https://t.me/${await botName()}?startapp=s`;
const hookSecret = async () => (await sha('kd-hook:' + TOKEN)).slice(0, 48);

// Картинка «поделиться» = реальное небо: одна на 10 минут для всех, кладём в публичную папку kd
async function shot(dataUrl: string): Promise<string | null> {
  const slot = Math.floor(Date.now() / 600000);
  const pub = `${SB}/storage/v1/object/public/kd/share/${slot}.jpg`;
  try {
    const head = await fetch(pub, { method: 'HEAD' });
    if (head.ok) return pub;
    const m = /^data:image\/jpeg;base64,([A-Za-z0-9+/=]+)$/.exec(dataUrl);
    if (!m || m[1].length > 900000) return null;
    const bin = Uint8Array.from(atob(m[1]), (c) => c.charCodeAt(0));
    if (bin[0] !== 0xff || bin[1] !== 0xd8) return null;
    const h: Record<string, string> = { apikey: KEY, 'Content-Type': 'image/jpeg', 'x-upsert': 'true', 'cache-control': '86400' };
    if (KEY.startsWith('eyJ')) h.Authorization = 'Bearer ' + KEY;
    const r = await fetch(`${SB}/storage/v1/object/kd/share/${slot}.jpg`, { method: 'POST', headers: h, body: bin });
    if (!r.ok) { console.error('shot', r.status, (await r.text()).slice(0, 200)); return null; }
    return pub;
  } catch (e) { console.error('shot', e); return null; }
}

// ---------- приложение ----------
async function api(req: Request) {
  let b: any; try { b = await req.json(); } catch { return json({ error: 'bad_json' }, 400); }
  const me = await checkInit(String(b.initData || ''));
  if (!me) return json({ error: TOKEN ? 'auth' : 'no_token' }, 403);
  const id = me.id;
  const op = String(b.op || '');
  const h = await mark(id);
  if (op === 'state') {
    if (b.first) await rpc('kd_open', { p_src: me.src }).catch((e) => console.error(e));
    return json(await rpc('kd_state', { p_h: h }));
  }
  if (op === 'tap') return json(await rpc('kd_tap2', { p_h: h, p_src: me.src }));
  if (op === 'share') {
    const img = (await shot(String(b.img || ''))) || APP_URL + 'brand/share.jpg?v=1';
    const r = await tg('savePreparedInlineMessage', { user_id: id, result: { type: 'photo', id: 'k' + (Date.now() % 1e9), photo_url: img, thumbnail_url: img, caption: 'Когда?',
      reply_markup: { inline_keyboard: [[{ text: 'Играть', url: await appLink() }]] } }, allow_user_chats: true, allow_bot_chats: false, allow_group_chats: true, allow_channel_chats: true });
    if (r.ok) return json({ ok: true, prepared: r.result.id });
    console.error('share', r.description);
    return json({ ok: false, link: await appLink() });
  }
  if (op === 'give') {
    const s = Number(b.stars);
    if (!AMOUNTS.includes(s)) return json({ error: 'bad_amount' }, 400);
    const r = await tg('createInvoiceLink', { title: 'Поддержка', description: 'Поддержать автора', payload: `kd1|${s}`, currency: 'XTR', prices: [{ label: 'Поддержка', amount: s }] });
    return r.ok ? json({ link: r.result }) : json({ error: 'invoice', desc: r.description }, 502);
  }
  return json({ error: 'bad_op' }, 400);
}

// ---------- бот ----------
const DESC = 'Одно слово — и все понимают.\nНажми, и твоя звезда загорится рядом с остальными.';
const SHORT = 'Одно слово. Все понимают.';
async function hook(req: Request) {
  if (req.headers.get('x-telegram-bot-api-secret-token') !== await hookSecret()) return new Response('forbidden', { status: 403 });
  let up: any; try { up = await req.json(); } catch { return new Response('ok'); }
  const q = up.pre_checkout_query;
  if (q) {
    const m = /^kd1\|(\d+)$/.exec(String(q.invoice_payload || ''));
    const ok = !!m && q.currency === 'XTR' && AMOUNTS.includes(Number(m[1])) && q.total_amount === Number(m[1]);
    await tg('answerPreCheckoutQuery', ok ? { pre_checkout_query_id: q.id, ok: true } : { pre_checkout_query_id: q.id, ok: false, error_message: 'Не получилось. Попробуй ещё раз.' });
    return new Response('ok');
  }
  const msg = up.message;
  if (msg?.successful_payment) {
    const sp = msg.successful_payment;
    if (sp.currency === 'XTR') await rpc('kd_don', { p_stars: sp.total_amount }).catch((e) => console.error(e));
    await tg('sendMessage', { chat_id: msg.chat.id, text: 'спасибо 🤍' });
    return new Response('ok');
  }
  if (msg?.chat?.type === 'private') {
    const t = String(msg.text || '');
    if (t.startsWith('/paysupport')) {
      await tg('sendMessage', { chat_id: msg.chat.id, text: 'Поддержка — это добровольный подарок автору, взамен ничего не выдаётся. Если списались звёзды по ошибке, напиши здесь, что случилось, и дату — разберёмся вручную.' });
    } else if (t.startsWith('/terms')) {
      await tg('sendMessage', { chat_id: msg.chat.id, text: 'Нажатие бесплатно и анонимно: мы не храним, кто нажал, только общее число. Поддержка звёздами добровольная, ничего не даёт и не возвращается, кроме ошибочных списаний (/paysupport).' });
    } else if (t.startsWith('/')) {
      await tg('sendMessage', { chat_id: msg.chat.id, text: '?', reply_markup: { inline_keyboard: [[{ text: 'Играть', web_app: { url: APP_URL } }]] } });
    }
  }
  return new Response('ok');
}
async function avatar() {
  if (!TOKEN) return json({ error: 'no_token' }, 500);
  const img = await fetch(APP_URL + 'brand/icon.jpg');
  if (!img.ok) return json({ error: 'no_icon', status: img.status }, 502);
  const fd = new FormData();
  fd.append('photo', JSON.stringify({ type: 'static', photo: 'attach://pic' }));
  fd.append('pic', new Blob([await img.arrayBuffer()], { type: 'image/jpeg' }), 'icon.jpg');
  const r = await fetch(`https://api.telegram.org/bot${TOKEN}/setMyProfilePhoto`, { method: 'POST', body: fd });
  const j = await r.json();
  return json({ ok: j.ok, desc: j.description });
}
async function setup(origin: string) {
  if (!TOKEN) return json({ error: 'no_token' }, 500);
  const a = await tg('setWebhook', { url: `${origin}/functions/v1/kd/hook`, secret_token: await hookSecret(), allowed_updates: ['message', 'pre_checkout_query'], drop_pending_updates: true });
  const b = await tg('setMyCommands', { commands: [{ command: 'start', description: 'Играть' }, { command: 'paysupport', description: 'Помощь с оплатой' }, { command: 'terms', description: 'Условия' }] });
  const c = await tg('setMyDescription', { description: DESC });
  const d = await tg('setMyShortDescription', { short_description: SHORT });
  const n = await tg('setMyName', { name: '?' });
  const e = await tg('setChatMenuButton', { menu_button: { type: 'web_app', text: 'Играть', web_app: { url: APP_URL } } });
  return json({ bot: await botName(), webhook: a.ok, commands: b.ok, description: c.ok, short: d.ok, menu: e.ok, name: n.ok, desc: a.description || c.description || e.description });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: CORS });
  const path = new URL(req.url).pathname;
  try {
    if (path.endsWith('/hook')) return await hook(req);
    if (path.endsWith('/setup')) return await setup(SB);
    if (path.endsWith('/avatar')) return await avatar();
    if (path.endsWith('/health')) return json({ ok: true, token: !!TOKEN, key: !!KEY });
    if (req.method === 'POST') return await api(req);
    return json({ ok: true });
  } catch (e) {
    console.error(e);
    return json({ error: 'server' }, 500);
  }
});
