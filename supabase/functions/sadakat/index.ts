// CepOS sadakat Edge Function: SMS doğrulama kodu (Netgsm OTP SMS) + müşteri portalı (sadakat.ankailetisimtr.com) + kasa kodu.
// Kampanyaların hepsi bu fonksiyonu kullanır: Sadakat (üye kaydı, puan kullanımı, portal girişi) ve Ömür Boyu Garanti (değişimde sahip doğrulaması).
// Supabase > Edge Functions > adı tam olarak "sadakat". "Verify JWT" KAPALI olmalı: müşteri portalı giriş yapmadan çağırır;
// kasiyer işlemleri bu kodun içinde oturum anahtarıyla doğrulanır.
//
// Gizli anahtarlar (Supabase > Edge Functions > Secrets). Bunları kimseyle paylaşmayın.
//   NETGSM_USER   : Netgsm abone numarası (850…, 212… gibi; başında 0 yok)
//   NETGSM_PASS   : türü "API Kullanıcısı" olan alt kullanıcının şifresi (ana hesap şifresi DEĞİL)
//   NETGSM_HEADER : Netgsm'de onaylı SMS başlığınız (gönderici adı), ör. ANKA ILETISIM — büyük/küçük harf ve boşluklar birebir
//   SMS_MARKA     : (isteğe bağlı) mesajın başındaki ad; varsayılan "Anka Iletisim"
//   NETGSM_OTP_URL: (isteğe bağlı) Netgsm OTP adresi değişirse; varsayılan https://api.netgsm.com.tr/sms/rest/v2/otp
//   NETGSM_SMS_URL: (isteğe bağlı, 092) normal SMS adresi; varsayılan https://api.netgsm.com.tr/sms/rest/v2/send
//
// 092 doğum günü SMS'i: ticari ileti olduğu için NORMAL SMS ile (OTP paketiyle değil) ve İYS süzgeci "11" ile gönderilir.
// Netgsm hesabında SMS paketi ve İYS'de marka kaydı olmalıdır. Zamanlanmış iş (pg_cron + pg_net) bu fonksiyonu
// {action:'sms_gonder', key} ile çağırır; anahtar veri tabanında doğrulanır (ayrıca gizli anahtar gerekmez).
// SUPABASE_URL ve SUPABASE_SERVICE_ROLE_KEY Supabase tarafından kendiliğinden verilir.
//
// Netgsm OTP SMS kuralları: yalnız API ile, tek tek gönderilir; Türkçe karakter desteklenmez; en çok 1 boy (160 karakter).
import { createClient } from 'npm:@supabase/supabase-js@2.45.4';

const env = (k: string, d = '') => (Deno.env.get(k) ?? d).trim();
const admin = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false, autoRefreshToken: false } });
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const out = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...CORS, 'content-type': 'application/json; charset=utf-8' } });
const fail = (error: string, status = 400) => out({ error }, status);

// ---- sürüm (CepOS › Yönetim › Sistem durumu). Kod her değiştiğinde SURUM da değişir. Eksik gizli anahtarların yalnız ADI,
// yalnız oturum açmış kullanıcıya gösterilir; değerler hiçbir zaman dönmez.
const SURUM = '2026.12.12';
const GEREKLI: string[] = ['NETGSM_USER', 'NETGSM_PASS', 'NETGSM_HEADER'];
async function surum(req: Request) {
  const jwt = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  let eksik: string[] | undefined;
  if (jwt) { try { const { data } = await admin.auth.getUser(jwt); if (data?.user) eksik = GEREKLI.filter((k) => !(Deno.env.get(k) ?? '').trim()); } catch { /* yok say */ } }
  return { fn: 'sadakat', surum: SURUM, ...(eksik ? { eksik } : {}) };
}
const b64 = (t: string) => { let s = ''; for (const c of new TextEncoder().encode(t)) s += String.fromCharCode(c); return btoa(s); };

// OTP SMS Türkçe karakter kabul etmez: harfleri sadeleştir, 160 karakterle sınırla
const TR: Record<string, string> = { 'ç': 'c', 'Ç': 'C', 'ğ': 'g', 'Ğ': 'G', 'ı': 'i', 'İ': 'I', 'ö': 'o', 'Ö': 'O', 'ş': 's', 'Ş': 'S', 'ü': 'u', 'Ü': 'U', 'â': 'a', 'Â': 'A', 'î': 'i', 'û': 'u' };
export const ascii = (s: string, max = 160) => s.replace(/[çÇğĞıİöÖşŞüÜâÂîû]/g, (c) => TR[c] ?? c).replace(/[^\x20-\x7E]/g, '').replace(/\s+/g, ' ').trim().slice(0, max);

function smsConfig() {
  const user = env('NETGSM_USER'), pass = env('NETGSM_PASS'), header = env('NETGSM_HEADER');
  return { user, header, token: user && pass ? 'Basic ' + b64(user + ':' + pass) : '', url: env('NETGSM_OTP_URL', 'https://api.netgsm.com.tr/sms/rest/v2/otp'),
           smsUrl: env('NETGSM_SMS_URL', 'https://api.netgsm.com.tr/sms/rest/v2/send'),
           brand: env('SMS_MARKA', 'Anka Iletisim'), configured: !!(user && pass && header) };
}

export function smsText(purpose: string, code: string, ttl: number, brand: string) {
  const m = ttl > 0 ? ` ${ttl} dk gecerlidir.` : '';
  const t: Record<string, string> = {
    kayit: `${brand} sadakat uyelik kodunuz: ${code}.${m} Kodu yalnizca kasadaki personele soyleyin.`,
    kullanim: `${brand} puan kullanim kodunuz: ${code}.${m} Alisveris yapmiyorsaniz kimseyle paylasmayin.`,
    portal: `${brand} sadakat portali giris kodunuz: ${code}.${m} Kimseyle paylasmayin.`,
    garanti: `${brand} garanti degisim onay kodunuz: ${code}.${m} Cihaziniz sizde degilse kodu paylasmayin.`,
    test: `${brand} SMS dogrulama denemesi. Kod: ${code}. Bu mesaj geldiyse kurulum tamam.`,
    site: `${brand} web sitesi giris kodunuz: ${code}.${m} Kimseyle paylasmayin.`,
    site_puan: `${brand} web sitesinde puan kullanim kodunuz: ${code}.${m} Siparis vermiyorsaniz kimseyle paylasmayin.`,
  };
  return ascii(t[purpose] || `${brand} dogrulama kodunuz: ${code}.${m}`);
}

// Netgsm hata kodları (OTP SMS); açıklama Netgsm'in yanıtından da eklenir
const NETGSM_ERR: Record<string, string> = {
  '20': 'Mesaj metni hatalı ya da 1 boyu (160 karakter) aşıyor',
  '30': 'Kullanıcı adı / şifre hatalı, API erişim izni yok ya da IP sınırlaması var (Netgsm › Abonelik İşlemleri › API İşlemleri)',
  '40': 'SMS başlığı (NETGSM_HEADER) Netgsm hesabınızda tanımlı değil',
  '41': 'SMS başlığı hatalı; Netgsm\'deki onaylı başlıkla birebir aynı yazın',
  '50': 'Hesap bu gönderim türüne kapalı (İYS / hesap ayarı); Netgsm\'e sorun',
  '51': 'Alıcı numara hatalı',
  '60': 'Hesapta OTP SMS paketi tanımlı değil ya da bitti',
  '61': 'İYS: alıcının ticari ileti onayı yok ya da marka İYS\'de kayıtlı değil',
  '70': 'Parametre hatası (eksik ya da hatalı alan)',
  '80': 'Gönderim sınırı aşıldı',
  '85': 'Aynı numaraya kısa sürede çok fazla gönderim (mükerrer gönderim sınırı)',
  '100': 'Netgsm sistem hatası; biraz sonra tekrar deneyin',
};

// Netgsm OTP SMS: POST, Basic Auth (abone no : API alt kullanıcı şifresi), JSON {msgheader, msg, no}. Yanıt {code: "00", jobid}.
export async function sendSms(phone: string, text: string): Promise<{ ok: boolean; ref?: string; error?: string }> {
  const c = smsConfig();
  return netgsmPost(c.url, { msgheader: c.header, msg: text, no: phone });
}

// 092: normal (toplu altyapı) SMS — ticari iletilerde İYS süzgeci "11" (bireysel ticari), bilgilendirme / denemede "0"
export async function sendSmsNormal(phone: string, text: string, iys: '0' | '11'): Promise<{ ok: boolean; ref?: string; error?: string }> {
  const c = smsConfig();
  return netgsmPost(c.smsUrl, { msgheader: c.header, messages: [{ msg: text, no: phone }], iysfilter: iys });
}

async function netgsmPost(url: string, body: Record<string, unknown>): Promise<{ ok: boolean; ref?: string; error?: string }> {
  const c = smsConfig();
  if (!c.configured) return { ok: false, error: 'SMS ayarları eksik (NETGSM_USER, NETGSM_PASS ve NETGSM_HEADER gizli anahtarları)' };
  try {
    const r = await fetch(url, { method: 'POST', headers: { 'content-type': 'application/json', Authorization: c.token },
      body: JSON.stringify(body) });
    const txt = await r.text();
    let j: any = {};
    try { j = JSON.parse(txt); } catch { j = {}; }
    // eski XML yanıtı da okunabilsin: <code>00</code><jobID>…</jobID>
    const rc = j?.code != null ? String(j.code) : (txt.match(/<code>\s*(\d+)\s*<\/code>/i)?.[1] ?? (/^\s*\d{1,3}\s*$/.test(txt) ? txt.trim() : ''));
    const job = j?.jobid ?? j?.jobID ?? txt.match(/<jobID>\s*([^<\s]+)\s*<\/jobID>/i)?.[1] ?? '';
    if (r.ok && (rc === '00' || rc === '0')) return { ok: true, ref: String(job) };
    const known = NETGSM_ERR[rc];
    const desc = j?.description || j?.message || j?.error || (!rc && txt && txt.length < 200 ? txt : '');
    return { ok: false, error: `Netgsm SMS hatası (${rc ? 'kod ' + rc : 'HTTP ' + r.status})${known ? ': ' + known : ''}${desc && desc !== known ? ' — ' + desc : ''}` };
  } catch (e) {
    return { ok: false, error: 'Netgsm sunucusuna ulaşılamadı: ' + (e instanceof Error ? e.message : String(e)) };
  }
}

async function rpc(fn: string, args: Record<string, unknown>) {
  const { data, error } = await admin.rpc(fn, args);
  if (error) throw new Error(error.message || 'Veri tabanı hatası');
  return data;
}

// kod üret → SMS → sonucu yaz
async function issueAndSend(fn: 'ly_otp_issue' | 'w_otp_issue' | 'site_otp_issue', p: Record<string, unknown>, purpose: string) {
  const r = await rpc(fn, { p });
  if (r?.skip) return { sent: true, to: r.to };                  // portal: üye olmayan numara (aynı yanıt)
  const s = await sendSms(r.phone, smsText(purpose, r.code, Number(r.ttl) || 0, smsConfig().brand));
  await rpc('ly_otp_sent', { p_id: r.id, p_ok: s.ok, p_ref: s.ref ?? null, p_err: s.error ?? null });
  if (!s.ok) throw new Error(s.error || 'Kod gönderilemedi');
  return { sent: true, id: r.id, to: r.to, ttl: r.ttl, expires_at: r.expires_at };
}

// 092: bekleyen doğum günü SMS'lerini gönder (en çok 20)
async function sendQueue() {
  const list = (await rpc('ly_sms_take', { p_limit: 20 })) as { id: string; phone: string; text: string }[];
  const brand = smsConfig().brand;
  let sent = 0, failed = 0; const errors: string[] = [];
  for (const m of list || []) {
    const s = await sendSmsNormal(m.phone, ascii(String(m.text).replaceAll('{marka}', brand), 306), '11');
    await rpc('ly_sms_done', { p_id: m.id, p_ok: s.ok, p_ref: s.ref ?? null, p_err: s.error ?? null });
    if (s.ok) sent++; else { failed++; if (s.error && !errors.includes(s.error)) errors.push(s.error); }
  }
  return { sent, failed, errors };
}

const PHONE = /^[0-9+\s()-]{10,20}$/;
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return fail('Yalnız POST', 405);
  let b: Record<string, any>;
  try { b = await req.json(); } catch { return fail('Geçersiz istek'); }
  const action = String(b?.action || '');
  if (action === 'surum') return out(await surum(req));
  const ip = (req.headers.get('x-forwarded-for') || '').split(',')[0].trim() || req.headers.get('cf-connecting-ip') || '';
  try {
    // ----- 092 doğum günü SMS'i: zamanlanmış iş (anahtar) ya da oturumlu kullanıcı -----
    if (action === 'sms_gonder' || action === 'sms_deneme') {
      let uid = '';
      if (action === 'sms_gonder' && b.key) {
        if (!(await rpc('ly_sms_key_ok', { p_key: String(b.key).slice(0, 128) }))) return fail('Geçersiz anahtar', 401);
      } else {
        const jwt = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
        const { data: u, error } = jwt ? await admin.auth.getUser(jwt) : { data: null, error: { message: 'yok' } } as any;
        if (error || !u?.user) return fail('Oturum geçersiz; yeniden giriş yapın', 401);
        uid = u.user.id;
      }
      if (action === 'sms_gonder') return out(await sendQueue());
      if (!PHONE.test(String(b.phone || ''))) return fail('Geçerli bir cep telefonu yazın');
      const t = await rpc('ly_sms_test', { p_uid: uid, p_phone: String(b.phone) });
      const text = ascii(String(t.text).replaceAll('{marka}', smsConfig().brand), 306);
      const s = await sendSmsNormal(t.phone, text, '0');
      if (!s.ok) return fail(s.error || 'SMS gönderilemedi');
      return out({ sent: true, text, ref: s.ref });
    }
    // ----- kasiyer (CepOS) işlemleri: oturum gerekli -----
    if (action === 'kod' || action === 'durum') {
      const jwt = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
      const { data: u, error } = jwt ? await admin.auth.getUser(jwt) : { data: null, error: { message: 'yok' } } as any;
      if (error || !u?.user) return fail('Oturum geçersiz; yeniden giriş yapın', 401);
      if (action === 'durum') {
        const c = smsConfig();
        return out({ configured: c.configured, provider: 'netgsm', channel: 'sms', header: c.header || null, brand: c.brand,
                     missing: ['NETGSM_USER', 'NETGSM_PASS', 'NETGSM_HEADER'].filter((k) => !env(k)) });
      }
      const purpose = String(b.purpose || '');
      if (purpose === 'garanti') {
        if (!UUID.test(String(b.warranty_id || ''))) return fail('Garanti kaydı seçilmedi');
        return out(await issueAndSend('w_otp_issue', { uid: u.user.id, warranty_id: String(b.warranty_id), ip }, 'garanti'));
      }
      if (!['kayit', 'kullanim', 'test'].includes(purpose)) return fail('Geçersiz kod amacı');
      if (!PHONE.test(String(b.phone || ''))) return fail('Geçerli bir cep telefonu yazın');
      return out(await issueAndSend('ly_otp_issue', { uid: u.user.id, phone: String(b.phone), purpose, ip }, purpose));
    }
    // ----- müşteri portalı (giriş gerekmez) -----
    if (action === 'portal_kod') {
      if (!PHONE.test(String(b.phone || ''))) return fail('Geçerli bir cep telefonu yazın');
      return out(await issueAndSend('ly_otp_issue', { phone: String(b.phone), purpose: 'portal', ip }, 'portal'));
    }
    if (action === 'portal_giris') {
      if (!PHONE.test(String(b.phone || ''))) return fail('Geçerli bir cep telefonu yazın');
      const r = await rpc('ly_portal_login', { p: { phone: String(b.phone), code: String(b.code || '').slice(0, 12), ip } });
      return r?.ok ? out({ token: r.token, expires_at: r.expires_at }) : fail(r?.error || 'Giriş yapılamadı');
    }
    // ----- 2026.12.12 web sitesi (ankailetisimtr.com): üyelik ve giriş. Site sunucusu çağırır; kurallar veri tabanında -----
    if (action === 'site_kod') {
      if (!PHONE.test(String(b.phone || ''))) return fail('Geçerli bir cep telefonu yazın');
      return out(await issueAndSend('site_otp_issue', { phone: String(b.phone), purpose: 'site', ip }, 'site'));
    }
    if (action === 'site_giris') {
      if (!PHONE.test(String(b.phone || ''))) return fail('Geçerli bir cep telefonu yazın');
      const r = await rpc('site_login', { p: { phone: String(b.phone), code: String(b.code || '').slice(0, 12), ip } });
      return r?.ok ? out(r) : fail(r?.error || 'Giriş yapılamadı');
    }
    if (action === 'site_kayit') {
      if (!UUID.test(String(b.ticket || ''))) return fail('Doğrulama süresi doldu; yeni kod isteyin');
      const c = b.consents || {};
      return out(await rpc('site_signup', { p: {
        ticket: String(b.ticket), name: String(b.name || '').slice(0, 120), email: String(b.email || '').slice(0, 120),
        consents: { uyelik: c.uyelik === true, sadakat: c.sadakat === true, iys: c.iys === true },
        version: String(b.version || '').slice(0, 40), ip } }));
    }
    const tok = String(b.token || '').slice(0, 128);
    if (action === 'site_bilgi') return out(await rpc('site_account_info', { p_token: tok }));
    if (action === 'site_guncelle') {
      const p: Record<string, unknown> = {};
      if (typeof b.iys === 'boolean') p.iys = b.iys;
      if (b.sadakat === true) p.sadakat = true;
      if (typeof b.email === 'string' && b.email.trim()) p.email = b.email.slice(0, 120);
      return out(await rpc('site_account_update', { p_token: tok, p }));
    }
    if (action === 'site_puan_kod') return out(await issueAndSend('site_otp_issue', { token: tok, purpose: 'site_puan', ip }, 'site_puan'));
    if (action === 'site_cikis') return out(await rpc('site_logout', { p_token: tok }));
    if (action === 'portal_bilgi') return out(await rpc('ly_portal_info', { p_token: tok }));
    if (action === 'portal_kasa') return out(await rpc('ly_portal_kasa', { p_token: tok }));
    // 121: izinler ve KVKK silme başvurusu
    if (action === 'portal_izin') {
      const p: Record<string, boolean> = {};
      if (typeof b.marketing === 'boolean') p.marketing = b.marketing;
      if (typeof b.email_ok === 'boolean') p.email_ok = b.email_ok;
      return out(await rpc('ly_portal_prefs', { p_token: tok, p }));
    }
    if (action === 'portal_kvkk') return out(await rpc('ly_portal_kvkk', { p_token: tok, p: { note: String(b.note || '').slice(0, 400) } }));
    // 125: Fişlerim (alışverişler ve fiş ayrıntısı)
    if (action === 'portal_fisler') {
      const p: Record<string, unknown> = { limit: Math.min(Math.max(Number(b.limit) || 10, 1), 50) };
      if (typeof b.before === 'string' && /^\d{4}-\d{2}-\d{2}T[\d:.]+(Z|[+-]\d{2}:?\d{2})?$/.test(b.before)) p.before = b.before;
      return out(await rpc('ly_portal_sales', { p_token: tok, p }));
    }
    if (action === 'portal_fis') {
      const id = String(b.id || '');
      if (!/^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(id)) return fail('Fiş bulunamadı');
      return out(await rpc('ly_portal_receipt', { p_token: tok, p_sale: id }));
    }
    if (action === 'portal_cikis') { await rpc('ly_portal_logout', { p_token: tok }); return out({ ok: true }); }
    return fail('Bilinmeyen işlem');
  } catch (e) {
    const m = e instanceof Error ? e.message : String(e);
    if (m.startsWith('OTURUM:')) return fail(m.slice(7).trim(), 401);
    console.error('sadakat', action, m);
    return fail(m.replace(/^ERROR:\s*/, ''));
  }
});
