// Тайный Санта | Дед Мороз онлайн — серверная часть. Edge Function "ts" (Supabase, проект «Золотые номера»). Verify JWT: OFF.
// Секрет: TS_BOT_TOKEN (вводит владелец бота в Supabase → Edge Functions → Secrets).
// Маршруты: POST /ts (приложение, авторизация по Telegram initData), POST /ts/hook (вебхук Telegram), GET /ts/setup (поставить вебхук и описание).
const TOKEN = Deno.env.get('TS_BOT_TOKEN') ?? '';
const SB = Deno.env.get('SUPABASE_URL') ?? '';
function secretKey(): string {
  const k = Deno.env.get('SUPABASE_SERVICE_ROLE_KEY');
  if (k) return k;
  try { const m = JSON.parse(Deno.env.get('SUPABASE_SECRET_KEYS') ?? '{}'); return m.default ?? Object.values(m)[0] ?? ''; } catch { return ''; }
}
const KEY = secretKey();
const APP_URL = Deno.env.get('TS_APP_URL') ?? 'https://vaalaknisha-glitch.github.io/tainy-santa/';
const CHANNEL = 'https://t.me/igry_v_tg_dev';
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'content-type', 'Access-Control-Allow-Methods': 'POST, GET, OPTIONS' };
const json = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { ...CORS, 'Content-Type': 'application/json' } });

// ---------- база ----------
async function rpc(fn: string, args: Record<string, unknown>) {
  const h: Record<string, string> = { apikey: KEY, 'Content-Type': 'application/json' };
  if (KEY.startsWith('eyJ')) h.Authorization = 'Bearer ' + KEY;
  const r = await fetch(`${SB}/rest/v1/rpc/${fn}`, { method: 'POST', headers: h, body: JSON.stringify(args) });
  const t = await r.text();
  if (!r.ok) throw new Error(`rpc ${fn} ${r.status} ${t.slice(0, 200)}`);
  return t ? JSON.parse(t) : null;
}

// ---------- Telegram ----------
const enc = new TextEncoder();
async function hmac(key: ArrayBuffer | Uint8Array, data: string) {
  const k = await crypto.subtle.importKey('raw', key, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  return new Uint8Array(await crypto.subtle.sign('HMAC', k, enc.encode(data)));
}
const hex = (b: Uint8Array) => [...b].map((x) => x.toString(16).padStart(2, '0')).join('');
type U = { id: number; name: string; username: string; start: string };
async function checkInit(initData: string): Promise<U | null> {
  if (!TOKEN || !initData || initData.length > 4096) return null;
  const p = new URLSearchParams(initData);
  const hash = p.get('hash'); if (!hash) return null;
  p.delete('hash');
  const dcs = [...p.entries()].sort(([a], [b]) => (a < b ? -1 : 1)).map(([k, v]) => `${k}=${v}`).join('\n');
  const secret = await hmac(enc.encode('WebAppData'), TOKEN);
  const calc = hex(await hmac(secret, dcs));
  if (calc.length !== hash.length) return null;
  let diff = 0; for (let i = 0; i < calc.length; i++) diff |= calc.charCodeAt(i) ^ hash.charCodeAt(i);
  if (diff) return null;
  const age = Date.now() / 1000 - Number(p.get('auth_date') || 0);
  if (!(age < 86400)) return null;
  try {
    const u = JSON.parse(p.get('user') || '{}'); if (!u.id) return null;
    const un = /^[A-Za-z0-9_]{4,32}$/.test(String(u.username || '')) ? String(u.username) : '';
    const nm = [u.first_name, u.last_name].filter(Boolean).join(' ').trim();
    return { id: Number(u.id), name: (nm || 'Участник').slice(0, 30), username: un, start: String(p.get('start_param') || '').slice(0, 64) };
  } catch { return null; }
}
async function tg(method: string, body: unknown) {
  const r = await fetch(`https://api.telegram.org/bot${TOKEN}/${method}`, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(body) });
  return await r.json();
}
let BOT = Deno.env.get('TS_BOT_NAME') ?? 'tainy_santa_igra_bot';
async function botName() {
  if (!BOT) { const r = await tg('getMe', {}); if (r.ok) BOT = r.result.username; }
  return BOT;
}
async function hookSecret() { return hex(new Uint8Array(await crypto.subtle.digest('SHA-256', enc.encode('ts-hook:' + TOKEN)))).slice(0, 48); }
const esc = (s: string) => String(s || '').replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
const gameLink = async (code: string) => `https://t.me/${await botName()}?startapp=g_${code}`;
// Сообщение в личку; если пользователь заблокировал бота — помечаем, чтобы больше не слать
async function dm(to: number, text: string, code: string, btn: string, extra?: any[]) {
  const kb: any[] = [[{ text: btn, url: await gameLink(code) }]];
  if (extra) kb.push(extra);
  const r = await tg('sendMessage', { chat_id: to, text, parse_mode: 'HTML', link_preview_options: { is_disabled: true },
    reply_markup: { inline_keyboard: kb } });
  if (!r.ok && r.error_code === 403) await rpc('ts_set_dm', { p_tg: to, p_ok: false }).catch(() => null);
  return !!r.ok;
}

// Может ли бот писать человеку (нажимал /start или разрешил в приложении); клиент показывает шаг «Разреши боту писать»
async function canDm(id: number) {
  const h: Record<string, string> = { apikey: KEY };
  if (KEY.startsWith('eyJ')) h.Authorization = 'Bearer ' + KEY;
  const r = await fetch(`${SB}/rest/v1/ts_users?tg=eq.${id}&select=can_dm`, { headers: h }).catch(() => null);
  const j = r && r.ok ? await r.json() : null;
  return Array.isArray(j) && j.length ? !!j[0].can_dm : null;
}
// ---------- приложение ----------
const CODE = /^[a-z0-9]{8}$/;
const DATE = /^\d{4}-\d{2}-\d{2}$/;
const str = (v: unknown, n: number) => (v == null ? null : String(v).slice(0, n));
async function api(req: Request) {
  let b: any; try { b = await req.json(); } catch { return json({ error: 'bad_json' }, 400); }
  const u = await checkInit(String(b.initData || ''));
  if (!u) return json({ error: TOKEN ? 'auth' : 'no_token' }, 403);
  const op = String(b.op || '');
  const code = String(b.code || '');
  if (op !== 'state' && op !== 'create' && op !== 'dm' && !CODE.test(code)) return json({ error: 'bad_code' }, 400);
  const fail = (r: any) => json(r, r.error === 'not_found' ? 404 : 409);
  if (op === 'create' || op === 'join') await rpc('ts_touch', { p_tg: u.id, p_name: u.name, p_username: u.username || null, p_src: null });

  if (op === 'state') {
    const src = /^s_[a-z0-9]{1,12}$/.test(u.start) ? u.start : null;
    await rpc('ts_touch', { p_tg: u.id, p_name: u.name, p_username: u.username || null, p_src: src });
    const g = /^g_[a-z0-9]{8}$/.test(u.start) ? u.start.slice(2) : null;
    const [my, game, dm] = await Promise.all([rpc('ts_my', { p_tg: u.id }), g ? rpc('ts_game', { p_tg: u.id, p_code: g }) : null, canDm(u.id)]);
    return json({ my, game, dm, bot: await botName(), me: u.name });
  }
  if (op === 'dm') { await rpc('ts_set_dm', { p_tg: u.id, p_ok: !!b.ok }); return json({ ok: true, dm: !!b.ok }); }
  if (op === 'create') {
    const d = DATE.test(String(b.xdate || '')) ? String(b.xdate) : null;
    const r = await rpc('ts_create', { p_tg: u.id, p_title: str(b.title, 60), p_budget: str(b.budget, 40), p_date: d, p_wish: str(b.wish, 600) ?? '' });
    if (r.error) return fail(r);
    return json({ code: r.code, link: await gameLink(r.code), game: await rpc('ts_game', { p_tg: u.id, p_code: r.code }) });
  }
  if (op === 'game') {
    const r = await rpc('ts_game', { p_tg: u.id, p_code: code });
    return r.error ? fail(r) : json({ game: r, link: await gameLink(code) });
  }
  if (op === 'join') {
    const r = await rpc('ts_join', { p_tg: u.id, p_code: code, p_wish: str(b.wish, 600) ?? '' });
    if (r.error) return fail(r);
    if (!r.already && r.owner && r.owner !== u.id && (r.count <= 30 || r.count % 10 === 0)) {
      await dm(r.owner, `🎄 В игру «${esc(r.title)}» вступил(а) <b>${esc(u.name)}</b>. Участников: ${r.count}.`, code, 'Открыть игру').catch(() => null);
    }
  } else if (op === 'wish') {
    const r = await rpc('ts_wish', { p_tg: u.id, p_code: code, p_wish: str(b.wish, 600) ?? '' });
    if (r.error) return fail(r);
    if (r.drawn && r.santa) await dm(r.santa, `✏️ Твой получатель в игре «${esc(r.title)}» обновил список желаний.`, code, 'Посмотреть').catch(() => null);
  } else if (op === 'excl') {
    const r = await rpc('ts_excl_set', { p_tg: u.id, p_code: code, p_a: Number(b.a) || 0, p_b: Number(b.b) || 0, p_on: b.on !== false });
    if (r.error) return fail(r);
  } else if (op === 'reveal') {
    const r = await rpc('ts_reveal', { p_tg: u.id, p_code: code });
    if (r.error) return fail(r);
  } else if (op === 'guess') {
    const r = await rpc('ts_guess_set', { p_tg: u.id, p_code: code, p_guess: Number(b.who) || 0 });
    if (r.error) return fail(r);
  } else if (op === 'leave' || op === 'kick') {
    const who = op === 'kick' ? Number(b.who) || 0 : null;
    const r = await rpc('ts_leave', { p_tg: u.id, p_code: code, p_who: who });
    if (r.error) return fail(r);
    if (op === 'leave') return json({ ok: true, my: await rpc('ts_my', { p_tg: u.id }) });
  } else if (op === 'delete') {
    const r = await rpc('ts_delete', { p_tg: u.id, p_code: code });
    if (r.error) return fail(r);
    if (r.to?.length && TOKEN) {
      const url = `https://t.me/${await botName()}?startapp`;
      const text = `🗑 Организатор ${esc(r.owner || '')} удалил игру «${esc(r.title || '')}», жеребьёвки в ней не будет.\n\nМожно устроить свою игру: это минута, потом кидаешь ссылку в чат.`;
      await Promise.all(r.to.slice(0, 100).map((t: number) => tg('sendMessage', { chat_id: t, text, parse_mode: 'HTML',
        reply_markup: { inline_keyboard: [[{ text: '🎄 Создать свою игру', url }]] } }).catch(() => null)));
    }
    return json({ ok: true, my: await rpc('ts_my', { p_tg: u.id }) });
  } else if (op === 'edit') {
    const d = DATE.test(String(b.xdate || '')) ? String(b.xdate) : null;
    const r = await rpc('ts_edit', { p_tg: u.id, p_code: code, p_title: str(b.title, 60), p_budget: str(b.budget, 40), p_date: d });
    if (r.error) return fail(r);
  } else if (op === 'draw') {
    const r = await rpc('ts_draw', { p_tg: u.id, p_code: code });
    if (r.error) return fail(r);
    const list = (r.pairs || []).filter((p: any) => p.dm);
    for (let i = 0; i < list.length; i += 20) {
      await Promise.all(list.slice(i, i + 20).map((p: any) =>
        dm(p.tg, `🎅 Жеребьёвка в игре «${esc(r.title)}» прошла!\n\nТвой получатель спрятан в подарке 🎁 Открой его, чтобы узнать, кому ты даришь. Там же его желания и анонимный чат.`, code, '🎁 Открыть подарок', [{ text: 'Не открывается? Показать текстом', callback_data: 't:' + code }]).catch(() => false)));
      if (i + 20 < list.length) await new Promise((res) => setTimeout(res, 1100));
    }
  } else if (op === 'invite') {
    // Картинка-приглашение: готовим сообщение для tg.shareMessage (Bot API 8.0)
    const g = await rpc('ts_game', { p_tg: u.id, p_code: code });
    if (g.error) return fail(g);
    if (!g.is_member) return json({ error: 'not_member' }, 409);
    const link = await gameLink(code);
    const when = g.xdate ? String(g.xdate).split('-').reverse().join('.') : '';
    const caption = `🎄 ${u.name} зовёт тебя в Тайного Санту «${g.title}»${g.budget ? '\nБюджет: ' + g.budget : ''}${when ? '\nОбмен подарками: ' + when : ''}\n\nЖми кнопку, вступай и напиши, что хочешь получить.`;
    const img = APP_URL + 'brand/invite.jpg?v=3';
    const r = await tg('savePreparedInlineMessage', { user_id: u.id, result: { type: 'photo', id: 'i' + code + (Date.now() % 100000), photo_url: img, thumbnail_url: img, caption,
      reply_markup: { inline_keyboard: [[{ text: '🎁 Вступить в игру', url: link }]] } }, allow_user_chats: true, allow_group_chats: true, allow_channel_chats: true, allow_bot_chats: false });
    if (r.ok) return json({ ok: true, prepared: r.result.id, link });
    console.error('invite', r.description);
    return json({ ok: false, link, text: caption });  // клиент делает запасной t.me/share/url
  } else if (op === 'nudge') {
    const r = await rpc('ts_nudge', { p_tg: u.id, p_code: code });
    if (r.error) return fail(r);
    let sent = 0;
    const to = (r.to || []) as number[];
    for (let i = 0; i < to.length; i += 20) {
      const ok = await Promise.all(to.slice(i, i + 20).map((t) => dm(t, `✍️ Организатор игры «${esc(r.title)}» просит написать желание: так твоему Тайному Санте будет проще выбрать подарок.`, code, '✍️ Написать желание').catch(() => false)));
      sent += ok.filter(Boolean).length;
      if (i + 20 < to.length) await new Promise((res) => setTimeout(res, 1100));
    }
    return json({ ok: true, n: r.n, sent, game: await rpc('ts_game', { p_tg: u.id, p_code: code }) });
  } else if (op === 'report') {
    const r = await rpc('ts_report_pair', { p_tg: u.id, p_code: code, p_kind: b.kind === 'a' ? 'a' : 'q' });
    if (r.error) return fail(r);
  } else if (op === 'say') {
    const kind = b.kind === 'a' ? 'a' : 'q';
    const r = await rpc('ts_say', { p_tg: u.id, p_code: code, p_kind: kind, p_body: str(b.text, 400) });
    if (r.error) return fail(r);
    if (r.dm) {
      const head = kind === 'q' ? `🤫 Твой Тайный Санта в игре «${esc(r.title)}» спрашивает:` : `💬 Получатель в игре «${esc(r.title)}» ответил:`;
      await dm(r.dest, `${head}\n\n«${esc(String(b.text).slice(0, 400))}»`, code, kind === 'q' ? 'Ответить' : 'Открыть').catch(() => null);
    }
  } else return json({ error: 'bad_op' }, 400);
  return json({ ok: true, game: await rpc('ts_game', { p_tg: u.id, p_code: code }) });
}

// ---------- поддержка: всё, что не команда, пишется во входящие; админ отвечает /reply <id> <текст> ----------
const MEDIA: [string, string][] = [['photo', 'фото'], ['video', 'видео'], ['voice', 'голосовое'], ['video_note', 'кружок'], ['audio', 'аудио'],
  ['document', 'файл'], ['sticker', 'стикер'], ['animation', 'гифка'], ['contact', 'контакт'], ['location', 'геопозиция'], ['poll', 'опрос']];
async function support(m: any, pfx: string, label: string) {
  const fu = m.from || {};
  const t = String(m.text || '');
  const rm = /^\/reply(?:@\w+)?\s+#?(\d+)\s+([\s\S]+)$/.exec(t);
  // ответ свайпом на уведомление: номер берём из него
  const ref = t && !t.startsWith("/") && m.reply_to_message && /#(\d+) от /.exec(String(m.reply_to_message.text || m.reply_to_message.caption || ''));
  if (rm || ref) {
    const id = Number(rm ? rm[1] : ref![1]), text = (rm ? rm[2] : t).trim();
    const r = await rpc(pfx + '_inbox_reply', { p_admin: fu.id, p_id: id, p_text: text });
    if (r?.error === 'not_admin') { if (rm) return; }  // чужой /reply молча игнорируем; обычный ответ свайпом — как сообщение
    else {
      if (r?.error) { await tg('sendMessage', { chat_id: m.chat.id, text: `Не нашёл сообщение #${id}` }); return; }
      const s = await tg('sendMessage', { chat_id: r.tg, text: `💬 Ответ поддержки:\n\n${text}` });
      await tg('sendMessage', { chat_id: m.chat.id, text: s.ok ? `✅ Отправлено на #${id}` : `⚠️ Не доставлено на #${id}: ${s.description || 'ошибка'}` });
      return;
    }
  }
  if (t.startsWith('/')) return;  // неизвестные команды не сохраняем
  const kind = MEDIA.find(([k]) => m[k]);
  const body = (t || String(m.caption || '') || '').trim();
  const full = kind ? `[${kind[1]}]${body ? ' ' + body : ''}` : body;
  if (!full) return;
  const nm = [fu.first_name, fu.last_name].filter(Boolean).join(' ').slice(0, 60) || 'Без имени';
  const r = await rpc(pfx + '_inbox_add', { p_tg: fu.id, p_name: nm, p_username: fu.username || null, p_body: full });
  if (!r?.id || r.n > 20) return;  // антиспам: больше 20 за сутки молча копим
  await tg('sendMessage', { chat_id: m.chat.id, text: 'Передали, ответим здесь же 🙌' });
  for (const a of (r.admins || []) as number[]) {
    if (a === fu.id) continue;
    await tg('sendMessage', { chat_id: a, link_preview_options: { is_disabled: true },
      text: `📩 ${label} #${r.id} от ${nm}${fu.username ? ' (@' + fu.username + ')' : ''}, id ${fu.id}\n\n${full.slice(0, 3500)}\n\nОтветить: /reply ${r.id} текст (или свайпом ответь на это сообщение)` });
    if (kind) await tg('copyMessage', { chat_id: a, from_chat_id: m.chat.id, message_id: m.message_id }).catch(() => null);
  }
}

// ---------- вебхук ----------
async function hook(req: Request) {
  if (req.headers.get('x-telegram-bot-api-secret-token') !== await hookSecret()) return new Response('forbidden', { status: 403 });
  const up = await req.json().catch(() => ({}));
  const cm = up.my_chat_member;
  if (cm && cm.chat?.type === 'private') {
    const st = cm.new_chat_member?.status;
    await rpc('ts_set_dm', { p_tg: cm.from.id, p_ok: st === 'member' }).catch(() => null);
    return new Response('ok');
  }
  // Запасной путь, если Mini App не грузится: показать получателя текстом
  const cq = up.callback_query;
  if (cq) {
    const d = String(cq.data || '');
    if (/^t:[a-z0-9]{8}$/.test(d)) {
      const g = await rpc('ts_game', { p_tg: cq.from.id, p_code: d.slice(2) }).catch(() => null);
      const t = g && !g.error && g.target;
      if (t) {
        await tg('sendMessage', { chat_id: cq.from.id, parse_mode: 'HTML', link_preview_options: { is_disabled: true },
          text: `🎁 Игра «${esc(g.title)}»\n\nТы Тайный Санта для: <b>${esc(t.name)}</b>${t.username ? ' (@' + esc(t.username) + ')' : ''}\n\nЖелание: ${t.wish ? esc(t.wish) : 'пока не написано'}\n\n🤫 Никому не говори. Анонимные вопросы — в приложении игры.` });
        await tg('answerCallbackQuery', { callback_query_id: cq.id });
      } else await tg('answerCallbackQuery', { callback_query_id: cq.id, text: 'Жеребьёвки в этой игре для тебя нет', show_alert: true });
    } else await tg('answerCallbackQuery', { callback_query_id: cq.id });
    return new Response('ok');
  }
  const m = up.message;
  if (!m || m.chat?.type !== 'private') return new Response('ok');
  const t = String(m.text || '');
  const fu = m.from || {};
  if (t.startsWith('/start')) {
    const pl = t.split(' ')[1] || '';
    const nm = [fu.first_name, fu.last_name].filter(Boolean).join(' ').slice(0, 30) || 'Участник';
    const src = /^s_[a-z0-9]{1,12}$/.test(pl) ? pl : null;
    await rpc('ts_touch', { p_tg: fu.id, p_name: nm, p_username: fu.username || null, p_src: src }).catch(() => null);
    await rpc('ts_set_dm', { p_tg: fu.id, p_ok: true }).catch(() => null);
    const bot = await botName();
    if (/^g_[a-z0-9]{8}$/.test(pl)) {
      await tg('sendMessage', { chat_id: m.chat.id, text: '🎄 Тебя позвали в игру «Тайный Санта». Жми кнопку, вступай и напиши, что хочешь получить в подарок.',
        reply_markup: { inline_keyboard: [[{ text: '🎁 Открыть игру', url: `https://t.me/${bot}?startapp=${pl}` }]] } });
    } else {
      await tg('sendMessage', { chat_id: m.chat.id, parse_mode: 'HTML',
        text: `🎅 Привет, ${esc(nm)}!\n\nЗдесь можно устроить <b>Тайного Санту</b> (он же Тайный Дед Мороз) для друзей, коллег, класса или семьи:\n\n1. Создай игру: название, бюджет, дату обмена.\n2. Кинь ссылку в свой чат.\n3. Все вступают и пишут желания.\n4. Жми «Жеребьёвка» — каждому придёт, кому он дарит.\n\n🤫 Можно анонимно спросить у получателя, что ему подарить.\nБесплатно, без регистрации.`,
        reply_markup: { inline_keyboard: [[{ text: '🎄 Создать игру', web_app: { url: APP_URL } }]] } });
    }
  } else if (t.startsWith('/help')) {
    await tg('sendMessage', { chat_id: m.chat.id, text: 'Как играть: создай игру → отправь ссылку в чат → все вступают и пишут желания → организатор жмёт «Жеребьёвка» (нужно от 3 человек). Каждый дарит одному человеку, и никто не знает, кто дарит ему. Анонимные вопросы — внутри игры. Вопрос или проблема — просто напиши сюда. Новости и другие игры: ' + CHANNEL });
  } else await support(m, 'ts', '🎅 Тайный Санта').catch((e) => console.error('support', e));
  return new Response('ok');
}
// Ежедневные рассылки (pg_cron дёргает /ts/cron). Повторный вызов безопасен: ts_due помечает игры.
async function cron() {
  if (!TOKEN) return json({ error: 'no_token' }, 500);
  const d = await rpc('ts_due', {});
  const jobs: [number, string, string, string][] = [];
  for (const g of d.rem || []) for (const t of g.to || [])
    jobs.push([t, `⏰ До обмена подарками в игре «${esc(g.title)}» ${g.days === 1 ? 'остался 1 день' : 'осталось 2 дня'}!\n\nПодарок уже готов? Напомнить себе, кому даришь и что он хочет, можно в игре.`, g.code, '🎁 Кому я дарю']);
  for (const g of d.guess || []) for (const t of g.to || [])
    jobs.push([t, `🎄 Обмен подарками в игре «${esc(g.title)}» прошёл!\n\nУгадай, кто был твоим Тайным Сантой. Одна попытка, потом мы покажем ответ.`, g.code, '🕵️ Угадать Санту']);
  for (const g of d.draw || []) {
    const n = `${g.n} ${g.n % 10 >= 2 && g.n % 10 <= 4 && (g.n % 100 < 12 || g.n % 100 > 14) ? 'участника' : 'участников'}`;
    const when = g.days == null ? '' : g.days <= 0 ? ' Обмен уже сегодня!' : ` До обмена ${g.days} ${g.days === 1 ? 'день' : g.days < 5 ? 'дня' : 'дней'}.`;
    const head = g.stage === 1 ? `🎉 В игре «${esc(g.title)}» уже ${n}, можно проводить жеребьёвку!` : `🎲 В игре «${esc(g.title)}» ${n}, а жеребьёвки ещё не было.${when}`;
    jobs.push([g.owner, `${head}\n\nКогда вступят все, кого ждёшь, жми «Провести жеребьёвку»: каждому придёт, кому он дарит. После жеребьёвки новые участники вступить не смогут, так что если кого-то ждёшь, позови сейчас.`, g.code, '🎲 К жеребьёвке']);
  }
  let ok = 0;
  for (let i = 0; i < jobs.length; i += 20) {
    const res = await Promise.all(jobs.slice(i, i + 20).map(([t, text, c, btn]) => dm(t, text, c, btn).catch(() => false)));
    ok += res.filter(Boolean).length;
    if (i + 20 < jobs.length) await new Promise((r) => setTimeout(r, 1100));
  }
  return json({ rem: (d.rem || []).length, guess: (d.guess || []).length, draw: (d.draw || []).length, sent: ok, total: jobs.length });
}
const DESC = '🎅 Тайный Санта (Тайный Дед Мороз) онлайн — жеребьёвка подарков для друзей, коллег, класса и семьи.\n\n🎄 Создай игру и кинь ссылку в чат\n🎁 Каждый пишет, что хочет получить\n🎲 Жеребьёвка в одну кнопку, каждому придёт его получатель\n🤫 Анонимные вопросы получателю\n\nБесплатно, без регистрации. Нажми «Старт».';
const SHORT = 'Тайный Санта онлайн: жеребьёвка подарков в одну кнопку, желания и анонимные вопросы. Бесплатно.';
// Аватар бота из brand/icon.jpg (Bot API setMyProfilePhoto)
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
  const url = `${origin}/functions/v1/ts/hook`;
  const a = await tg('setWebhook', { url, secret_token: await hookSecret(), allowed_updates: ['message', 'my_chat_member', 'callback_query'], drop_pending_updates: true });
  const b = await tg('setMyCommands', { commands: [{ command: 'start', description: 'Создать игру' }, { command: 'help', description: 'Как играть' }] });
  const c = await tg('setMyDescription', { description: DESC });
  const d = await tg('setMyShortDescription', { short_description: SHORT });
  const e = await tg('setChatMenuButton', { menu_button: { type: 'web_app', text: 'Играть', web_app: { url: APP_URL } } });
  return json({ bot: await botName(), webhook: a.ok, commands: b.ok, description: c.ok, short: d.ok, menu: e.ok, desc: a.description || c.description || d.description || e.description });
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response(null, { headers: CORS });
  const path = new URL(req.url).pathname;
  try {
    if (path.endsWith('/hook')) return await hook(req);
    if (path.endsWith('/setup')) return await setup(SB);
    if (path.endsWith('/cron')) return await cron();
    if (path.endsWith('/avatar')) return await avatar();
    if (path.endsWith('/health')) return json({ ok: true, token: !!TOKEN, key: !!KEY });
    // замер доступности из РФ: ответ заданного размера (КБ), чтобы поймать обрыв после ~16 КБ
    if (path.endsWith('/diag')) { const kb = Math.min(256, Math.max(1, Number(new URL(req.url).searchParams.get('kb')) || 1)); return new Response('x'.repeat(kb * 1024), { headers: { ...CORS, 'Content-Type': 'text/plain', 'Cache-Control': 'no-store' } }); }
    if (req.method === 'POST') return await api(req);
    return json({ ok: true });
  } catch (e) {
    console.error(e);
    return json({ error: 'server' }, 500);
  }
});
