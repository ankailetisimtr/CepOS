// CepOS e-posta Edge Function (093, 094: memnuniyet anketi + Google yorum isteği; 158: servis teklifi, hazır servis hatırlatması, iade makbuzu,
// hediye çeki, sahibe özet, geri dönen e-posta / şikâyet takibi; 222: Takas Desteği kuponu): müşteriye otomatik e-postalar (Resend ile gönderim) + önizleme + deneme + bildirimden çıkma.
// Supabase > Edge Functions > adı tam olarak "eposta". "Verify JWT" KAPALI olmalı: zamanlanmış iş ve e-postadaki
// "bildirimlerden çık" bağlantısı giriş yapmadan çağırır; CepOS işlemleri bu kodun içinde oturum anahtarıyla doğrulanır.
//
// Gizli anahtarlar (Supabase > Edge Functions > Secrets). Bunları kimseyle paylaşmayın.
//   RESEND_API_KEY : resend.com > API Keys'te oluşturulan anahtar (re_ ile başlar; "Sending access" yeterli)
//   EMAIL_FROM     : gönderen adres, Resend'de doğrulanmış alan adınızdan, ör. bilgi@ankailetisimtr.com
//                    (isterseniz "Anka İletişim <bilgi@ankailetisimtr.com>" biçiminde de yazabilirsiniz)
//   RESEND_WEBHOOK_SECRET : (isteğe bağlı, 158) Resend > Webhooks'ta bu fonksiyonun adresi için verilen "Signing secret" (whsec_ ile başlar).
//                    Varsa geri dönen e-posta ve spam şikâyetleri CepOS'a işlenir; yoksa olaylar reddedilir.
// SUPABASE_URL ve SUPABASE_SERVICE_ROLE_KEY Supabase tarafından kendiliğinden verilir.
import { createClient } from 'npm:@supabase/supabase-js@2.45.4';

const env = (k: string, d = '') => (Deno.env.get(k) ?? d).trim();
const admin = createClient(env('SUPABASE_URL'), env('SUPABASE_SERVICE_ROLE_KEY'), { auth: { persistSession: false, autoRefreshToken: false } });
const CORS = { 'Access-Control-Allow-Origin': '*', 'Access-Control-Allow-Headers': 'authorization, x-client-info, apikey, content-type', 'Access-Control-Allow-Methods': 'POST, OPTIONS' };
const out = (body: unknown, status = 200) => new Response(JSON.stringify(body), { status, headers: { ...CORS, 'content-type': 'application/json; charset=utf-8' } });
const fail = (error: string, status = 400) => out({ error }, status);

// ---- sürüm (CepOS › Yönetim › Sistem durumu). Kod her değiştiğinde SURUM da değişir. Eksik gizli anahtarların yalnız ADI,
// yalnız oturum açmış kullanıcıya gösterilir; değerler hiçbir zaman dönmez.
const SURUM = '2026.12.16';
const GEREKLI: string[] = ['RESEND_API_KEY', 'EMAIL_FROM'];
async function surum(req: Request) {
  const jwt = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  let eksik: string[] | undefined;
  if (jwt) { try { const { data } = await admin.auth.getUser(jwt); if (data?.user) eksik = GEREKLI.filter((k) => !(Deno.env.get(k) ?? '').trim()); } catch { /* yok say */ } }
  return { fn: 'eposta', surum: SURUM, ...(eksik ? { eksik } : {}) };
}
const RESEND_URL = 'https://api.resend.com/emails';
export const KINDS = ['hosgeldin', 'fis', 'puan_hazir', 'puan_sure', 'odul', 'dogumgunu', 'servis_kabul', 'servis_hazir', 'garanti_bitis', 'rezervasyon', 'anket', 'yorum_istegi', 'cihaz_bulundu', 'yenileme', 'geri_kazan', 'fiyat_alarmi', 'fiyat_dustu', 'teklif_hatirlat', 'degerleme', 'servis_teklif', 'servis_hatirlat', 'iade', 'hediye_ceki', 'sahip_ozet', 'takas_kupon'];

// ===================================================================== biçim yardımcıları
export const esc = (s: unknown) => String(s ?? '').replace(/[&<>"']/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;', "'": '&#39;' }[c] as string));
const n = (v: unknown) => Number(v) || 0;
export const money = (v: unknown) => n(v).toLocaleString('tr-TR', { minimumFractionDigits: n(v) % 1 ? 2 : 0, maximumFractionDigits: 2 }) + ' ₺';
export const num = (v: unknown) => n(v).toLocaleString('tr-TR', { maximumFractionDigits: 0 });
const AY = ['Ocak', 'Şubat', 'Mart', 'Nisan', 'Mayıs', 'Haziran', 'Temmuz', 'Ağustos', 'Eylül', 'Ekim', 'Kasım', 'Aralık'];
const parts = (s: unknown) => {
  if (!s) return null;
  const str = String(s);
  if (/^\d{4}-\d{2}-\d{2}$/.test(str)) { const [y, m, d] = str.split('-').map(Number); return { y, m, d, hh: null as null | string }; }
  const t = new Date(str);
  if (isNaN(t.getTime())) return null;
  const f = new Intl.DateTimeFormat('tr-TR', { timeZone: 'Europe/Istanbul', year: 'numeric', month: 'numeric', day: 'numeric', hour: '2-digit', minute: '2-digit', hour12: false }).formatToParts(t);
  const g = (k: string) => f.find((x) => x.type === k)?.value ?? '';
  return { y: Number(g('year')), m: Number(g('month')), d: Number(g('day')), hh: g('hour') + ':' + g('minute') };
};
export const fdate = (s: unknown) => { const p = parts(s); return p ? `${p.d} ${AY[p.m - 1]} ${p.y}` : ''; };
export const fdt = (s: unknown) => { const p = parts(s); return p ? `${p.d} ${AY[p.m - 1]} ${p.y}${p.hh ? ', ' + p.hh : ''}` : ''; };
const last4 = (s: unknown) => { const d = String(s ?? '').replace(/\D/g, ''); return d.length > 4 ? '•••• ' + d.slice(-4) : d; };
const PAY: Record<string, string> = { nakit: 'Nakit', pos: 'Kredi / banka kartı', havale: 'Havale / EFT', hediye_ceki: 'Hediye çeki' };
const RET_R: Record<string, string> = { cayma: 'Cayma hakkı', arizali: 'Arızalı ürün', uyumsuz: 'Cihazla uyumsuz', yanlis_urun: 'Yanlış ürün', begenmedi: 'Beğenilmedi',
  fiyat: 'Fiyat', kozmetik: 'Kozmetik kusur', eksik_hasarli: 'Eksik / hasarlı', diger: 'Diğer' };
const REFUND: Record<string, string> = { nakit: 'Nakit olarak ödendi', pos: 'Kartınıza iade edildi', havale: 'Hesabınıza havale edildi', hediye_ceki: 'Hediye çekine yüklendi' };

// ===================================================================== tasarım
const C = { pink: '#C20C77', pink2: '#E2579F', soft: '#FCEAF4', ink: '#14212B', muted: '#5D6B78', line: '#E6ECF1', bg: '#F4F7FA', ok: '#1A8F4E', gold: '#E2A33B', goldbg: '#FFF6E5' };
const FONT = "-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,'Helvetica Neue',Arial,sans-serif";
type Blk = { h: string; t: string };
const B = (h: string, t = ''): Blk => ({ h, t });
const P = (s: string, st = '') => `<p style="margin:0 0 14px;font-size:15px;line-height:1.6;color:${C.ink};${st}">${s}</p>`;
const row = (inner: string, pad = '0 40px 20px') => `<tr><td class="px" style="padding:${pad}">${inner}</td></tr>`;

function kv(rows: Array<[string, unknown] | null | false>): Blk {
  const R = rows.filter(Boolean) as Array<[string, unknown]>;
  const h = `<table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="border:1px solid ${C.line};border-radius:12px;border-collapse:separate">${R.map(([k, v], i) =>
    `<tr><td style="padding:11px 16px;font-size:13px;color:${C.muted};${i ? `border-top:1px solid ${C.line};` : ''}width:40%;vertical-align:top">${esc(k)}</td><td style="padding:11px 16px;font-size:14px;color:${C.ink};font-weight:600;${i ? `border-top:1px solid ${C.line};` : ''}text-align:right">${esc(v)}</td></tr>`).join('')}</table>`;
  return B(row(h), R.map(([k, v]) => `${k}: ${v}`).join('\n'));
}
function stat(label: string, value: string, sub = '', tone: 'pink' | 'gold' = 'pink'): Blk {
  const bg = tone === 'gold' ? C.goldbg : C.soft, fg = tone === 'gold' ? '#9A6200' : C.pink;
  const h = `<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td align="center" style="background:${bg};border-radius:14px;padding:22px 16px">
    <div style="font-size:12px;letter-spacing:.08em;text-transform:uppercase;color:${C.muted};font-weight:600">${esc(label)}</div>
    <div style="font-size:${value.length > 14 ? 26 : 38}px;line-height:1.2;font-weight:800;color:${fg};margin:6px 0 4px">${esc(value)}</div>${sub ? `<div style="font-size:13px;color:${C.muted}">${esc(sub)}</div>` : ''}</td></tr></table>`;
  return B(row(h), `${label}: ${value}${sub ? ' (' + sub + ')' : ''}`);
}
function note(html: string, txt: string, icon = 'ℹ️'): Blk {
  return B(row(`<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td style="background:${C.bg};border-radius:12px;padding:14px 16px;font-size:13.5px;line-height:1.55;color:${C.muted}"><span style="font-size:15px">${icon}</span>&nbsp; ${html}</td></tr></table>`), txt);
}
function button(text: string, url: string): Blk {
  if (!/^https?:\/\//.test(url) && !/^tel:/.test(url)) return B('');
  const h = `<table role="presentation" cellpadding="0" cellspacing="0" style="margin:4px auto 0"><tr><td align="center" bgcolor="${C.pink}" style="border-radius:999px;background:${C.pink}">
    <a href="${esc(url)}" target="_blank" style="display:inline-block;padding:14px 30px;font-size:15px;font-weight:700;color:#ffffff;text-decoration:none;border-radius:999px;font-family:${FONT}">${esc(text)}</a></td></tr></table>`;
  return B(row(`<div style="text-align:center">${h}</div>`, '4px 40px 24px'), `${text}: ${url}`);
}
function h2(t: string): Blk { return B(row(`<div style="font-size:16px;font-weight:700;color:${C.ink}">${esc(t)}</div>`, '6px 40px 10px'), '\n' + t.toUpperCase()); }
function steps(L: Array<[string, string]>): Blk {
  const h = `<table role="presentation" width="100%" cellpadding="0" cellspacing="0">${L.map(([t, d], i) => `<tr><td width="40" style="vertical-align:top;padding:0 0 14px">
    <div style="width:30px;height:30px;line-height:30px;border-radius:50%;background:${C.pink};color:#fff;text-align:center;font-weight:700;font-size:14px">${i + 1}</div></td>
    <td style="vertical-align:top;padding:4px 0 14px"><div style="font-size:15px;font-weight:700;color:${C.ink}">${esc(t)}</div><div style="font-size:14px;line-height:1.5;color:${C.muted};margin-top:2px">${esc(d)}</div></td></tr>`).join('')}</table>`;
  return B(row(h), L.map(([t, d], i) => `${i + 1}. ${t}: ${d}`).join('\n'));
}
function dots(stamps: number, size: number, rewardsAt: number[] = []): string {
  const sz = Math.max(1, Math.min(20, size || 10)), per = sz > 10 ? Math.ceil(sz / 2) : sz;
  let h = '';
  for (let r = 0; r < Math.ceil(sz / per); r++) {
    h += '<tr>';
    for (let c = 0; c < per; c++) {
      const k = r * per + c + 1; if (k > sz) { h += '<td></td>'; continue; }
      const on = k <= stamps, rw = rewardsAt.includes(k);
      const bg = on ? (rw ? C.gold : C.pink) : '#ffffff', bd = rw ? C.gold : on ? C.pink : '#D9C2D0', fg = on ? '#fff' : rw ? '#9A6200' : '#B08AA2';
      h += `<td align="center" style="padding:3px"><div style="width:32px;height:32px;line-height:30px;border-radius:50%;border:2px ${on || rw ? 'solid' : 'dashed'} ${bd};background:${bg};color:${fg};font-size:12px;font-weight:700;text-align:center">${rw ? '🎁' : k}</div></td>`;
    }
    h += '</tr>';
  }
  return `<table role="presentation" cellpadding="0" cellspacing="0" style="margin:0 auto">${h}</table>`;
}
export function rwText(type: string, value: unknown, items: unknown): string {
  const L = Array.isArray(items) ? items.map(String).filter(Boolean) : [];
  const what = L.length ? (L.length > 3 ? L.slice(0, 3).join(', ') + ' vb.' : L.join(', ')) : 'seçili ürün';
  if (type === 'yuzde') return `${what} için %${num(value)} indirim`;
  if (type === 'hediye') return `${what} hediye`;
  return `${money(value)} indirim`;
}

type Rules = Record<string, any>;
type Shop = Record<string, any>;
type Mail = { eyebrow: string; icon: string; title: string; intro: string; blocks: Blk[]; pre: string; subject: string; legal?: string; why?: string; unsubText?: string };

function layout(m: Mail, R0: Rules, S: Shop, unsub: string | null): { html: string; text: string } {
  // 096: e-posta ayarındaki alan boşsa İşletme profilindeki web / Instagram / çalışma saatleri
  const R: Rules = { ...R0, site_url: R0.site_url || S.web || '', instagram: R0.instagram || S.instagram || '', hours: R0.hours || S.hours || '' };
  const logo = String(R.logo_url || '');
  const shop = esc(S.name || 'Anka İletişim');
  const contact = [S.phone ? `<a href="tel:${esc(String(S.phone).replace(/[^\d+]/g, ''))}" style="color:${C.muted};text-decoration:none">${esc(S.phone)}</a>` : '',
    S.email ? `<a href="mailto:${esc(S.email)}" style="color:${C.muted};text-decoration:none">${esc(S.email)}</a>` : '',
    R.site_url ? `<a href="${esc(R.site_url)}" style="color:${C.muted};text-decoration:none">${esc(String(R.site_url).replace(/^https?:\/\//, '').replace(/\/$/, ''))}</a>` : '',
    R.instagram ? `<a href="https://instagram.com/${esc(String(R.instagram).replace(/^@/, ''))}" style="color:${C.muted};text-decoration:none">Instagram @${esc(String(R.instagram).replace(/^@/, ''))}</a>` : ''].filter(Boolean).join(' &nbsp;·&nbsp; ');
  const html = `<!DOCTYPE html><html lang="tr" xmlns="http://www.w3.org/1999/xhtml"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="x-apple-disable-message-reformatting"><meta name="color-scheme" content="light"><meta name="supported-color-schemes" content="light"><title>${esc(m.subject)}</title>
<style>body{margin:0;padding:0;width:100%!important}img{border:0;outline:none;text-decoration:none}a{color:${C.pink}}
@media only screen and (max-width:620px){.wrap{width:100%!important}.px{padding-left:22px!important;padding-right:22px!important}.h1{font-size:23px!important}}</style></head>
<body style="margin:0;padding:0;background:${C.bg};font-family:${FONT};-webkit-font-smoothing:antialiased">
<div style="display:none;max-height:0;overflow:hidden;opacity:0;color:transparent">${esc(m.pre)}${'&nbsp;&zwnj;'.repeat(40)}</div>
<table role="presentation" width="100%" cellpadding="0" cellspacing="0" bgcolor="${C.bg}" style="background:${C.bg}"><tr><td align="center" style="padding:28px 12px 36px">
<table role="presentation" class="wrap" width="600" cellpadding="0" cellspacing="0" style="width:600px;max-width:600px">
 <tr><td style="padding:0 6px 16px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr>
  <td style="vertical-align:middle">${logo ? `<img src="${esc(logo)}" alt="${shop}" height="34" style="height:34px;width:auto;display:block">` : `<span style="font-size:20px;font-weight:800;color:${C.ink}">${shop}</span>`}</td>
  <td align="right" style="vertical-align:middle;font-size:12px;font-weight:600;color:${C.muted};letter-spacing:.04em">${esc(m.eyebrow)}</td></tr></table></td></tr>
 <tr><td style="background:#ffffff;border:1px solid ${C.line};border-radius:18px;overflow:hidden">
  <table role="presentation" width="100%" cellpadding="0" cellspacing="0">
   <tr><td height="6" bgcolor="${C.pink}" style="height:6px;line-height:6px;font-size:0;background:${C.pink};background-image:linear-gradient(90deg,${C.pink},${C.pink2})">&nbsp;</td></tr>
   <tr><td class="px" style="padding:34px 40px 6px">
    <div style="width:56px;height:56px;line-height:56px;border-radius:16px;background:${C.soft};text-align:center;font-size:28px;margin:0 0 18px">${m.icon}</div>
    <h1 class="h1" style="margin:0 0 12px;font-size:26px;line-height:1.25;font-weight:800;color:${C.ink};letter-spacing:-.01em">${esc(m.title)}</h1>
    ${m.intro ? P(esc(m.intro).replace(/\n/g, '<br>'), `color:${C.muted}`) : ''}
   </td></tr>
   ${m.blocks.map((b) => b.h).join('\n')}
   <tr><td style="padding:0 0 10px"></td></tr>
  </table></td></tr>
 <tr><td align="center" style="padding:22px 24px 0;font-size:12.5px;line-height:1.65;color:${C.muted}">
  <div style="font-weight:700;color:${C.ink};font-size:13.5px">${shop}</div>
  ${S.address ? `<div>${esc(S.address)}</div>` : ''}${contact ? `<div>${contact}</div>` : ''}${R.hours ? `<div>${esc(R.hours)}</div>` : ''}
  ${m.legal ? `<div style="margin-top:10px">${esc(m.legal)}</div>` : ''}
  <div style="margin-top:10px">${m.why ? esc(m.why) : `Bu e-postayı ${shop} müşterisi olarak e-posta ile bilgilendirilmeyi kabul ettiğiniz için aldınız.`}${unsub ? ` <a href="${esc(unsub)}" style="color:${C.muted};text-decoration:underline">${esc(m.unsubText || 'E-posta bildirimlerinden çıkın')}</a>.` : ''}</div>
 </td></tr>
</table></td></tr></table></body></html>`;
  const text = [m.title, '', m.intro, ...m.blocks.map((b) => b.t).filter(Boolean), '', '—', S.name || 'Anka İletişim', S.address, [S.phone, S.email].filter(Boolean).join(' · '),
    m.legal || '', m.why || '', unsub ? (m.unsubText || 'E-posta bildirimlerinden çıkmak için') + ': ' + unsub : ''].filter((x) => x !== undefined && x !== null).join('\n').replace(/\n{3,}/g, '\n\n').trim();
  return { html, text };
}

// ===================================================================== bildirimler
const portalBtn = (R: Rules, d: any, t = 'Puanlarımı görüntüle') => (d?.portal_on !== false && d?.ly?.portal_on !== false && R.portal_url ? button(t, R.portal_url) : B(''));
const intro = (R: Rules, kind: string, d: any, def: string) => {
  const c = String(R?.texts?.[kind] ?? '').trim();
  return (c || def).replace(/\{ad\}/g, d.ad || '').replace(/\s+([,!.])/g, '$1');
};
const hi = (d: any) => (d.ad ? `, ${d.ad}` : '');

function earnText(L: any): string {
  if (L.mode === 'sabit') return `Her ${money(L.fix_amount)} alışverişe ${num(L.fix_points)} puan kazanırsınız.`;
  const p = [n(L.pct_dev) ? `cihazda %${num(L.pct_dev)}` : '', n(L.pct_acc) ? `aksesuarda %${num(L.pct_acc)}` : '', n(L.pct_svc) ? `hizmetlerde %${num(L.pct_svc)}` : ''].filter(Boolean);
  return `Her alışverişte puan kazanırsınız: ${p.join(', ')}.`;
}
function stampRule(L: any): string {
  const m = money(L.stamp_min);
  return ({ ikisi: `${m} ve üzeri, seçili ürün içeren her alışverişte 1 damga`, biri: `${m} ve üzeri ya da seçili ürün içeren her alışverişte 1 damga`,
    tutar: `${m} ve üzeri her alışverişte 1 damga`, urun: 'Seçili ürün içeren her alışverişte 1 damga' } as Record<string, string>)[L.stamp_rule] || '';
}

export function build(kind: string, d: any, R: Rules, S: Shop): Mail {
  const shop = S.name || 'Anka İletişim';
  switch (kind) {
    case 'hosgeldin': {
      const L = d.ly || {}, bl: Blk[] = [];
      if (n(d.avail) > 0) bl.push(stat('Kullanılabilir puanınız', num(d.avail), `${money(d.avail)} değerinde · 1 puan = 1 ₺`));
      else if (n(L.welcome) > 0) bl.push(stat('Hoş geldin hediyeniz', `${num(L.welcome)} puan`, 'İlk alışverişinizde hesabınıza yüklenir · 1 puan = 1 ₺'));
      bl.push(h2('Nasıl çalışır?'));
      bl.push(steps([['Kazanın', earnText(L)],
        ['Biriktirin', n(L.wait_days) ? `Puanlarınız alışverişten ${num(L.wait_days)} gün sonra kullanılabilir hale gelir.` : 'Puanlarınız hemen kullanılabilir.'],
        ['Kullanın', `Puanlarınızı sonraki alışverişlerinizde indirim olarak kullanın (en az ${num(L.min_use)} puan; tutarın en çok %${num(L.max_use_pct)} kadarı puanla ödenebilir).${n(L.expiry_months) ? ` Puanlar ${num(L.expiry_months)} ay geçerlidir.` : ''}`]]));
      if (L.stamp_on && n(L.stamp_size) > 0) {
        const rw = (L.stamp_rewards || []) as any[];
        bl.push(h2('Damga kartınız'));
        bl.push(B(row(`<div style="text-align:center">${dots(n(d.stamps), n(L.stamp_size), rw.map((x) => n(x.at)))}</div>
          <div style="font-size:13.5px;color:${C.muted};text-align:center;margin-top:10px;line-height:1.55">${esc(stampRule(L))}.${rw.length ? '<br>' + rw.map((x) => `<b style="color:${C.ink}">${num(x.at)}. damga:</b> ${esc(rwText(x.type, x.value, x.items))}`).join(' &nbsp;·&nbsp; ') : ''}</div>`),
          `${stampRule(L)}. ` + rw.map((x) => `${x.at}. damga: ${rwText(x.type, x.value, x.items)}`).join(' · ')));
      }
      if (n(L.birthday) > 0) bl.push(note(`Doğum gününüzde size <b>${num(L.birthday)} puan</b> hediye ediyoruz.${d.birth_set ? '' : ' Doğum tarihinizi bir sonraki ziyaretinizde mağazamızda kaydettirmeyi unutmayın.'}`,
        `Doğum gününüzde ${num(L.birthday)} puan hediye.`, '🎂'));
      if (L.portal_on !== false && R.portal_url) {
        bl.push(B(row(P(`Puanlarınızı, damga kartınızı ve hareketlerinizi dilediğiniz zaman <b>Sadakat Portalı</b>'ndan takip edebilirsiniz. Giriş için üyelikteki cep numaranızı${d.phone ? ` (${esc(d.phone)})` : ''} yazmanız yeterli; SMS ile gelen kodla giriş yaparsınız.`, `color:${C.muted};font-size:14px`), '4px 40px 8px'),
          'Puanlarınızı Sadakat Portalı\'ndan takip edebilirsiniz.'));
        bl.push(portalBtn(R, d, 'Sadakat Portalı\'na git'));
      }
      return { eyebrow: 'SADAKAT PROGRAMI', icon: '🎉', title: `Aramıza hoş geldiniz${hi(d)}!`, subject: `${shop} Sadakat Programı'na hoş geldiniz`,
        pre: 'Her alışverişte puan kazanın, bir sonrakinde indirim olarak kullanın.',
        intro: intro(R, kind, d, `${shop} Sadakat Programı'na katıldığınız için teşekkür ederiz. Artık her alışverişinizde puan kazanacak, puanlarınızı sonraki alışverişlerinizde indirim olarak kullanabileceksiniz.`), blocks: bl };
    }
    case 'fis': {
      const bl: Blk[] = [];
      if (d.status === 'iptal') bl.push(note('<b>Bu satış iptal edilmiştir.</b>', 'Bu satış iptal edilmiştir.', '⚠️'));
      bl.push(kv([['Fiş no', d.sale_no], ['Tarih', fdt(d.sold_at)], d.staff ? ['Satışı yapan', d.staff] : null]));
      const L = (d.lines || []) as any[];
      const lineH = L.map((l, i) => `<tr><td style="padding:12px 0;${i ? `border-top:1px solid ${C.line};` : ''}vertical-align:top">
          <div style="font-size:14.5px;font-weight:700;color:${C.ink};${l.returned ? 'text-decoration:line-through;' : ''}">${esc(l.name)}${n(l.qty) > 1 ? ` <span style="color:${C.muted};font-weight:600">× ${num(l.qty)}</span>` : ''}</div>
          ${l.detail ? `<div style="font-size:12.5px;color:${C.muted};margin-top:2px;line-height:1.45">${esc(l.detail)}</div>` : ''}${n(l.qty) > 1 ? `<div style="font-size:12.5px;color:${C.muted}">${num(l.qty)} × ${money(l.unit)}</div>` : ''}${l.returned ? `<div style="font-size:12.5px;color:#C0362C;font-weight:600">İade edildi</div>` : ''}</td>
          <td align="right" style="padding:12px 0 12px 12px;${i ? `border-top:1px solid ${C.line};` : ''}vertical-align:top;font-size:14.5px;font-weight:700;color:${C.ink};white-space:nowrap">${money(l.amount)}</td></tr>`).join('');
      const tr = (k: string, v: string, st = '') => `<tr><td style="padding:5px 0;font-size:14px;color:${C.muted};${st}">${k}</td><td align="right" style="padding:5px 0;font-size:14px;color:${C.ink};font-weight:600;${st}">${v}</td></tr>`;
      const tot = `${tr('Ara toplam', money(d.subtotal))}${n(d.save) > 0 ? `<tr><td colspan="2" style="padding:6px 0"><table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td bgcolor="${C.soft}" style="background:${C.soft};border-radius:10px;padding:10px 14px"><table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td style="font-size:14px;font-weight:700;color:${C.pink}">Tasarrufunuz</td><td align="right" style="font-size:14px;font-weight:800;color:${C.pink}">−${money(d.save)}</td></tr></table></td></tr></table></td></tr>` : ''}
        ${((d.trades || []) as any[]).map((t) => tr('Takas: ' + esc(t.name), '−' + money(t.value))).join('')}
        <tr><td style="padding:12px 0 4px;font-size:17px;font-weight:800;color:${C.ink};border-top:2px solid ${C.ink}">TOPLAM</td><td align="right" style="padding:12px 0 4px;font-size:22px;font-weight:800;color:${C.ink};border-top:2px solid ${C.ink}">${money(d.total)}</td></tr>`;
      const pays = ((d.pays || []) as any[]).map((p) => tr(esc(PAY[p.method] || p.method) + (p.card ? ' · ' + esc(p.card) : ''), money(p.amount))).join('') + (n(d.rest) > 0.5 ? tr('<b>Kalan</b>', '<b>' + money(d.rest) + '</b>') : '');
      bl.push(B(row(`<table role="presentation" width="100%" cellpadding="0" cellspacing="0">${lineH}</table>
        <table role="presentation" width="100%" cellpadding="0" cellspacing="0" style="margin-top:6px;border-top:1px solid ${C.line}">${tot}</table>
        ${pays ? `<div style="font-size:12px;letter-spacing:.06em;text-transform:uppercase;color:${C.muted};font-weight:700;margin:18px 0 4px">Ödeme</div><table role="presentation" width="100%" cellpadding="0" cellspacing="0">${pays}</table>` : ''}`),
        [...L.map((l) => `• ${l.name}${n(l.qty) > 1 ? ' x' + l.qty : ''} — ${money(l.amount)}${l.returned ? ' (iade)' : ''}`), `Ara toplam: ${money(d.subtotal)}`, n(d.save) > 0 ? `Tasarrufunuz: -${money(d.save)}` : '',
          `TOPLAM: ${money(d.total)}`, ...((d.pays || []) as any[]).map((p) => `${PAY[p.method] || p.method}: ${money(p.amount)}`)].filter(Boolean).join('\n')));
      const ly = d.loyalty;
      if (ly) {
        const sz = n(ly.size), st = n(ly.stamps);
        bl.push(B(row(`<table role="presentation" width="100%" cellpadding="0" cellspacing="0"><tr><td style="background:${C.soft};border-radius:14px;padding:18px 18px">
          <div style="font-size:12px;letter-spacing:.08em;text-transform:uppercase;color:${C.pink};font-weight:700;margin-bottom:8px">Sadakat Programı</div>
          <table role="presentation" width="100%" cellpadding="0" cellspacing="0">
           ${n(ly.earned) ? tr('Bu alışverişte kazandığınız', `<span style="color:${C.ok}">+${num(ly.earned)} puan</span>`) : ''}${n(ly.spent) ? tr('Kullandığınız puan', `${num(ly.spent)} puan`) : ''}
           ${tr('Kullanılabilir bakiyeniz', `<b>${num(ly.balance)} puan</b>`)}${ly.stamp && sz ? tr('Damga kartı', `${num(st)} / ${num(sz)} damga`) : ''}</table>
          ${n(ly.earned) && n(ly.wait_days) ? `<div style="font-size:12.5px;color:${C.muted};margin-top:8px">Kazandığınız puanlar ${num(ly.wait_days)} gün sonra kullanılabilir. 1 puan = 1 ₺.</div>` : ''}</td></tr></table>`),
          `Sadakat: +${num(ly.earned)} puan, bakiye ${num(ly.balance)} puan`));
      }
      for (const w of (d.warranties || []) as any[]) {
        bl.push(note(`<b>${esc(w.model)}</b> için <b>${num(w.months)} ay</b> işletme garantiniz başladı (belge no ${esc(w.cert_no)}, bitiş ${esc(fdate(w.end_date))}).${w.url ? ` <a href="${esc(w.url)}" style="color:${C.pink};font-weight:700">Garanti belgenizi görüntüleyin →</a>` : ''}`,
          `Garanti belgesi ${w.cert_no}: ${w.url || ''}`, '🛡️'));
      }
      if (d.receipt_note) bl.push(B(row(P(esc(d.receipt_note), `font-size:13.5px;color:${C.muted};text-align:center`), '4px 40px 8px'), d.receipt_note));
      return { eyebrow: 'SATIŞ FİŞİ', icon: '🧾', title: `Alışverişiniz için teşekkür ederiz${hi(d)}!`, subject: `Satış fişiniz · ${d.sale_no || ''}`.trim(),
        pre: `${money(d.total)} tutarındaki alışverişinizin fişi${n(d.save) > 0 ? ` · ${money(d.save)} tasarruf ettiniz` : ''}`,
        intro: intro(R, kind, d, 'Satış fişiniz aşağıdadır. İade ve değişim işlemlerinde bu e-postayı gösterebilirsiniz.'), blocks: bl,
        legal: 'Bu e-posta bilgi fişidir; mali belge (fatura / e-arşiv / yazarkasa fişi) yerine geçmez.' };
    }
    case 'puan_hazir':
      return { eyebrow: 'SADAKAT PROGRAMI', icon: '⭐', title: `${num(d.points)} puanınız kullanıma hazır!`, subject: `${num(d.points)} puanınız kullanıma hazır`,
        pre: `Toplam ${num(d.avail)} puanınızı bir sonraki alışverişinizde indirim olarak kullanabilirsiniz.`,
        intro: intro(R, kind, d, `Merhaba {ad}, alışverişlerinizden kazandığınız ${num(d.points)} puan artık kullanılabilir. Bir sonraki alışverişinizde kasada indirim olarak kullanabilirsiniz.`),
        blocks: [stat('Kullanılabilir puanınız', num(d.avail), `${money(d.avail)} değerinde · 1 puan = 1 ₺`), portalBtn(R, d),
          note('Kasada puan kullanmak için cep numaranızı söylemeniz yeterli. Portaldan tek kullanımlık kasa kodu da alabilirsiniz.', 'Kasada cep numaranızı söyleyin.', '💡')] };
    case 'puan_sure':
      return { eyebrow: 'SADAKAT PROGRAMI', icon: '⏳', title: `${num(d.points)} puanınızın süresi doluyor`, subject: `${num(d.points)} puanınızın süresi ${fdate(d.expires_at)} tarihinde doluyor`,
        pre: 'Süresi dolmadan mağazamızda indirim olarak kullanın.',
        intro: intro(R, kind, d, `Merhaba {ad}, hesabınızdaki ${num(d.points)} puanın süresi ${fdate(d.expires_at)} tarihinde dolacak. Puanlarınızı kaybetmemek için bu tarihten önce mağazamızda kullanmayı unutmayın.`),
        blocks: [stat('Süresi dolacak puan', num(d.points), `Son kullanım: ${fdate(d.expires_at)}`, 'gold'), kv([['Toplam kullanılabilir puan', `${num(d.avail)} puan`], ['Değeri', money(d.avail)]]), portalBtn(R, d)] };
    case 'odul': {
      const ready = !d.avail_at || new Date(d.avail_at).getTime() <= Date.now() + 60000;
      return { eyebrow: 'DAMGA KARTI', icon: '🎁', title: `Tebrikler${hi(d)}, ödülünüzü kazandınız!`, subject: `Tebrikler! ${num(d.at)}. damga ödülünüzü kazandınız`,
        pre: rwText(d.type, d.value, d.items),
        intro: intro(R, kind, d, `Damga kartınızda ${num(d.at)}. damgaya ulaştınız. Sadakatiniz için teşekkür ederiz; ödülünüz sizi bekliyor.`),
        blocks: [B(row(`<div style="text-align:center">${dots(n(d.at), n(d.size) || n(d.at), [n(d.at)])}</div>`), ''),
          stat('Ödülünüz', rwText(d.type, d.value, d.items), ready ? 'Bir sonraki alışverişinizde kullanabilirsiniz' : `${fdate(d.avail_at)} tarihinden itibaren kullanabilirsiniz`, 'gold'),
          portalBtn(R, d, 'Ödüllerimi görüntüle')] };
    }
    case 'dogumgunu': {
      const vd = n(d.valid_days);
      return { eyebrow: 'DOĞUM GÜNÜ', icon: '🎂', title: `İyi ki doğdunuz${hi(d)}!`, subject: `İyi ki doğdunuz${d.ad ? ' ' + d.ad : ''}! 🎂 Size ${num(d.points)} puan hediye`,
        pre: `Doğum gününüz için hesabınıza ${num(d.points)} puan yükledik.`,
        intro: intro(R, kind, d, `Yeni yaşınızın size sağlık, mutluluk ve başarı getirmesini dileriz. Bu özel günü birlikte kutlamak için hesabınıza hediye puan yükledik.`),
        blocks: [B(row(`<div style="text-align:center;font-size:26px;letter-spacing:6px">🎈🎉🎁🎉🎈</div>`, '0 40px 12px'), ''),
          stat('Doğum günü hediyeniz', `${num(d.points)} puan`, `${money(d.points)} değerinde${vd ? ` · ${num(vd)} gün geçerli${d.expires_at ? ` (son gün ${fdate(d.expires_at)})` : ''}` : ''}`),
          kv([['Toplam kullanılabilir puan', `${num(d.avail)} puan`]]), portalBtn(R, d),
          note('Hediye puanınızı mağazamızdaki bir sonraki alışverişinizde indirim olarak kullanabilirsiniz.', '', '💝')] };
    }
    case 'servis_kabul':
      return { eyebrow: 'TEKNİK SERVİS', icon: '🔧', title: 'Cihazınızı teslim aldık', subject: `Cihazınız servise alındı · ${d.ticket || ''}`.trim(),
        pre: `${d.device || 'Cihazınız'} servis kaydımıza alındı.`,
        intro: intro(R, kind, d, `Merhaba {ad}, cihazınız servis kaydımıza alındı. İşlemler tamamlandığında sizi bilgilendireceğiz.`),
        blocks: [kv([['Servis no', d.ticket], ['Cihaz', d.device], d.imei ? ['IMEI', last4(d.imei)] : null, d.issue ? ['Bildirilen sorun', d.issue] : null, ['Kabul tarihi', fdt(d.received_at)],
          d.promised_date ? ['Tahmini teslim', fdate(d.promised_date)] : null, n(d.estimate) ? ['Tahmini ücret', money(d.estimate)] : null]),
          d.track_url ? button('Servis durumunu takip edin', d.track_url) : B(''),
          note('Servis numaranızı saklayın; cihazınızı teslim alırken gereklidir. Ek bir işlem ya da ücret gerekirse onayınızı almadan işlem yapmayız.', 'Servis numaranızı saklayın.', '📌')] };
    case 'servis_hazir':
      return { eyebrow: 'TEKNİK SERVİS', icon: '✅', title: 'Cihazınız teslime hazır', subject: `Cihazınız teslime hazır · ${d.ticket || ''}`.trim(),
        pre: 'Mağazamıza uğrayarak cihazınızı teslim alabilirsiniz.',
        intro: intro(R, kind, d, `Merhaba {ad}, cihazınızın işlemleri tamamlandı. Mağazamıza uğrayarak teslim alabilirsiniz.`),
        blocks: [kv([['Servis no', d.ticket], ['Cihaz', d.device], d.work_done ? ['Yapılan işlem', d.work_done] : null, n(d.price) ? ['Ücret', money(d.price)] : null,
          n(d.warranty_days) ? ['Servis garantisi', `${num(d.warranty_days)} gün`] : null]),
          d.track_url ? button('Servis kaydınızı görüntüleyin', d.track_url) : (S.phone ? button('Mağazamızı arayın', 'tel:' + String(S.phone).replace(/[^\d+]/g, '')) : B('')),
          note(`Teslim alırken servis numaranızı${S.address ? ' ve kimliğinizi yanınızda getirin. Adresimiz: ' + esc(S.address) : ' yanınızda getirin.'}`, `Adres: ${S.address || ''}`, '📍')] };
    case 'garanti_bitis':
      return { eyebrow: 'GARANTİ', icon: '🛡️', title: 'Garantinizin bitmesine 30 gün kaldı', subject: `Garantinizin bitmesine 30 gün kaldı · ${d.model || ''}`.trim(),
        pre: `${d.model || 'Cihazınızın'} işletme garantisi ${fdate(d.end_date)} tarihinde sona eriyor.`,
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.model || 'cihazınızın'} işletme garantisi ${fdate(d.end_date)} tarihinde sona eriyor. Cihazınızda bir sorun fark ettiyseniz garanti bitmeden mağazamıza uğrayın; ücretsiz kontrol edelim.`),
        blocks: [kv([['Belge no', d.cert_no], ['Cihaz', d.model], d.imei ? ['IMEI', last4(d.imei)] : null, ['Garanti bitişi', fdate(d.end_date)]]),
          note('Garanti sonrasında cihazınızı korumak için koruma paketlerimiz ve ekran koruyucularımız hakkında bilgi alabilirsiniz.', '', '💡')] };
    case 'fiyat_alarmi':
      return { eyebrow: 'FİYAT ALARMI', icon: '🔔', title: 'Fiyat alarmınız kuruldu', subject: `Fiyat alarmınız kuruldu · ${d.model || ''}`.trim(),
        pre: `${d.model || 'Cihazın'} fiyatı ${n(d.target) ? money(d.target) + ' ya da altına' : 'düşünce'} inince size haber vereceğiz.`,
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.model || 'cihaz'} için fiyat alarmınızı kurduk. ${n(d.target) ? 'Fiyat ' + money(d.target) + ' ya da altına inince' : 'Fiyatı düşünce'} size bu adresten bir kez haber vereceğiz.`),
        blocks: [kv([['Cihaz', [d.model, d.sub].filter(Boolean).join(' · ')], n(d.price) ? ['Şu anki fiyat', money(d.price)] : null, n(d.target) ? ['Beklediğiniz fiyat', money(d.target)] : null, ['Alarm süresi', '90 gün']]),
          d.link ? button('Cihazı inceleyin', d.link) : B(''),
          note('Alarmı siz kurmadıysanız ya da artık istemiyorsanız aşağıdaki "Bu fiyat alarmını iptal edin" bağlantısına tıklayın. Adresiniz başka bir amaçla kullanılmaz.', 'Alarmı iptal etmek için alttaki bağlantıyı kullanın.', '🔒')],
        why: 'Bu e-postayı katalogda bu cihaz için fiyat alarmı kurulduğu için aldınız.' };
    case 'fiyat_dustu': {
      const gb = n(d.gb) ? (n(d.gb) >= 1024 ? num(n(d.gb) / 1024) + ' TB' : num(d.gb) + ' GB') : '';
      return { eyebrow: 'FİYAT DÜŞTÜ', icon: '📉', title: 'Beklediğiniz fiyat düştü', subject: `Fiyatı düştü: ${d.model || ''} · ${money(d.new)}`.trim(),
        pre: `${d.model || 'Cihaz'} ${money(d.old)} yerine ${money(d.new)}${n(d.pct) ? ' (%' + String(d.pct).replace('.', ',') + ' indirim)' : ''}.`,
        intro: intro(R, kind, d, `Merhaba {ad}, fiyat alarmı kurduğunuz ${d.model || 'cihazın'} fiyatı düştü. Stoktaki tek cihaz olabileceği için ilginizi çekiyorsa erken davranmanızı öneririz.`),
        blocks: [stat(d.deal ? 'Fırsat fiyatı' : 'Yeni fiyat', money(d.new), `Önceki fiyat ${money(d.old)}${n(d.pct) ? ' · %' + String(d.pct).replace('.', ',') + ' indirim' : ''}`),
          kv([['Cihaz', d.model], d.sub ? ['Durum', d.sub] : null, gb ? ['Hafıza', gb] : null, d.color ? ['Renk', d.color] : null, n(d.battery) ? ['Pil sağlığı', '%' + num(d.battery)] : null, d.warranty ? ['Garanti', d.warranty] : null]),
          d.link ? button(d.reserve ? 'İnceleyin ve rezerve edin' : 'Cihazı inceleyin', d.link) : (S.phone ? button('Mağazamızı arayın', 'tel:' + String(S.phone).replace(/[^\d+]/g, '')) : B('')),
          note('Fiyat ve stok bilgisi değişebilir; son fiyat mağazamızda teyit edilir. Bu alarm için başka e-posta gönderilmeyecek.', 'Fiyat ve stok bilgisi değişebilir.', '💡')],
        why: 'Bu e-postayı katalogda bu cihaz için fiyat alarmı kurduğunuz için aldınız.' };
    }
    case 'teklif_hatirlat': {
      const K: Record<string, string> = { alis: 'cihaz alış', takas: 'takas', satis: 'satış' };
      const L = (d.items || []) as any[], sell = L.filter((x) => x.side !== 'alis'), buy = L.filter((x) => x.side === 'alis');
      const wa = String(d.whatsapp || '').replace(/\D/g, '').replace(/^(90|0)/, '');
      const waUrl = wa.length === 10 ? `https://wa.me/90${wa}?text=${encodeURIComponent(`Merhaba, ${d.quote_no || ''} numaralı teklifiniz hakkında yazıyorum.`.trim())}` : '';
      const tot = n(d.total), lbl = d.kind === 'alis' ? 'Size ödenecek tutar' : d.kind === 'takas' ? (tot >= 0 ? 'Ödeyeceğiniz fark' : 'Size ödenecek fark') : 'Teklif tutarı';
      const lines = [...sell.map((x) => [x.desc + (n(x.qty) > 1 ? ' × ' + num(x.qty) : ''), money(x.amount)] as [string, unknown]),
        ...buy.map((x) => [(d.kind === 'takas' ? 'Takas: ' : '') + x.desc, (d.kind === 'takas' ? '−' : '') + money(x.amount)] as [string, unknown])];
      return { eyebrow: 'TEKLİF', icon: '⏰', title: 'Teklifinizin süresi yarın doluyor', subject: `Teklifiniz ${fdate(d.valid_until)} tarihine kadar geçerli · ${d.quote_no || ''}`.trim(),
        pre: `${d.quote_no || 'Teklifiniz'} için son gün ${fdate(d.valid_until)}.`,
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.created_at ? fdate(d.created_at) + ' tarihinde ' : ''}size hazırladığımız ${K[d.kind] || ''} teklifinin geçerlilik süresi ${fdate(d.valid_until)} tarihinde doluyor. Teklifteki fiyatlardan yararlanmak için bu tarihe kadar mağazamıza uğrayabilirsiniz.`),
        blocks: [stat(lbl, money(Math.abs(tot)), `Son gün: ${fdate(d.valid_until)}`, 'gold'),
          kv([['Teklif no', d.quote_no], ...lines.slice(0, 8)]),
          d.kind !== 'satis' ? note('Cihazınızı getirdiğinizde mağazada yeniden kontrol edilir; teklifteki durumdan farklılık varsa bedel buna göre güncellenebilir. iCloud / Google hesabınızdan çıkış yapmayı ve kimliğinizi getirmeyi unutmayın.', 'Cihaz mağazada yeniden kontrol edilir.', '🔍') : B(''),
          waUrl ? button('WhatsApp\'tan yazın', waUrl) : (S.phone ? button('Mağazamızı arayın', 'tel:' + String(S.phone).replace(/[^\d+]/g, '')) : B('')),
          note(`Süre dolduktan sonra fiyatlar güncel piyasaya göre yeniden belirlenir.${d.staff ? ' Teklifinizi hazırlayan: ' + esc(d.staff) + '.' : ''}`, '', 'ℹ️')],
        why: 'Bu e-postayı mağazamızdan teklif aldığınız için aldınız.' };
    }
    case 'degerleme': {
      const A = d.answers || {}, gb = n(d.gb) ? (n(d.gb) >= 1024 ? num(n(d.gb) / 1024) + ' TB' : num(d.gb) + ' GB') : '';
      const QA: Array<[string, string, Record<string, string>]> = [['screen', 'Ekran', { saglam: 'Sağlam', cizik: 'Çizik var', kirik: 'Kırık / çatlak' }],
        ['body', 'Kasa', { '10': 'Kusursuz', '8': 'Hafif izler', '6': 'Belirgin çizikler', '4': 'Darbe / ezik' }],
        ['battery', 'Pil', { iyi: 'İyi', dusuk: 'Zayıf', bilmiyor: 'Bilinmiyor' }], ['faceid', 'Face ID / parmak izi', { evet: 'Çalışıyor', hayir: 'Çalışmıyor' }],
        ['camera', 'Kamera', { saglam: 'Sağlam', arka: 'Arka kamerada sorun', on: 'Ön kamerada sorun', ikisi: 'İki kamerada sorun' }],
        ['other', 'Başka arıza', { yok: 'Yok', var: 'Var' }], ['repair', 'Daha önce onarım', { hayir: 'Hayır', evet: 'Evet', bilmiyor: 'Bilinmiyor' }], ['box', 'Kutu', { var: 'Var', yok: 'Yok' }]];
      const ans = QA.filter(([k]) => A[k] != null && A[k] !== '').map(([k, l, m]) => [l, m[String(A[k])] || String(A[k])] as [string, unknown]);
      const when = d.visit_date ? fdate(d.visit_date) + (d.visit_slot ? ', ' + d.visit_slot : '') : '';
      const wa = String(d.whatsapp || '').replace(/\D/g, '').replace(/^(90|0)/, '');
      const waUrl = wa.length === 10 ? `https://wa.me/90${wa}?text=${encodeURIComponent(`Merhaba, ${d.req_no || ''} numaralı değerleme talebim hakkında yazıyorum.`.trim())}` : '';
      const est = n(d.est_high) ? `${money(d.est_low)} – ${money(d.est_high)}` : '';
      return { eyebrow: 'ONLINE DEĞERLEME', icon: d.changed ? '📅' : '🔄', title: d.changed ? 'Randevunuz güncellendi' : 'Değerleme talebinizi aldık',
        subject: (d.changed ? `Randevunuz güncellendi · ${d.req_no || ''}` : `Değerleme talebiniz alındı · ${d.req_no || ''}`).trim(),
        pre: `${[d.model, gb].filter(Boolean).join(' ')}${est ? ' · tahmini ' + est : ''}${when ? ' · randevu ' + when : ''}`,
        intro: intro(R, kind, d, d.changed ? `Merhaba {ad}, ${d.model || 'telefonunuz'} için değerleme randevunuz güncellendi. Yeni randevu bilgileriniz aşağıdadır.`
          : `Merhaba {ad}, ${d.model || 'telefonunuz'} için online değerleme talebinizi aldık. Ekibimiz ${d.pref === 'whatsapp' ? 'WhatsApp\'tan' : 'telefonla'} sizinle iletişime geçecek; randevu gününüzde cihazınızı ücretsiz kontrol edip kesin fiyatı söyleyeceğiz.`),
        blocks: [when ? stat(d.changed ? 'Yeni randevunuz' : 'Randevunuz', when, 'Mağazamızda', 'gold') : B(''),
          kv([['Talep no', d.req_no], ['Cihaz', [d.model, gb].filter(Boolean).join(' · ')], est ? ['Tahmini değer', est] : null, d.phone ? ['İletişim numaranız', '0' + String(d.phone).replace(/^0/, '')] : null]),
          ans.length ? h2('Bildirdiğiniz durum') : B(''), ans.length ? kv(ans) : B(''),
          steps([['Hazırlık', 'iCloud / Google hesabınızdan çıkış yapın, verilerinizi yedekleyin.'], ['Yanınıza alın', 'Kimliğinizi, varsa kutusunu ve faturasını getirin.'],
            ['Mağazada', 'Cihazınızı birkaç dakikada kontrol eder, kesin fiyatı söyleriz; isterseniz takasla yeni telefonunuzdan düşeriz.']]),
          waUrl ? button('WhatsApp\'tan yazın', waUrl) : (S.phone ? button('Mağazamızı arayın', 'tel:' + String(S.phone).replace(/[^\d+]/g, '')) : B('')),
          note(esc(d.terms || 'Gösterilen tutar tahmini bir aralıktır; kesin fiyat mağazadaki kontrolden sonra belirlenir.') + ' Randevunuzu değiştirmek ya da iptal etmek için bize yazabilirsiniz.', 'Tutar tahminidir; kesin fiyat mağazada belirlenir.', 'ℹ️')],
        why: 'Bu e-postayı katalogdan değerleme talebi bıraktığınız için aldınız.' };
    }
    case 'servis_teklif': {
      return { eyebrow: 'TEKNİK SERVİS', icon: '🧾', title: 'Servis teklifiniz hazır', subject: `Servis teklifi · ${money(d.amount)} · ${d.ticket || ''}`.trim(),
        pre: `${d.device || 'Cihazınız'} için onarım teklifimiz: ${money(d.amount)}.`,
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.device || 'cihazınızın'} incelemesi tamamlandı. Onarım için teklifimiz aşağıdadır. Onayınızı aldıktan sonra işleme başlayacağız.`),
        blocks: [stat('Onarım teklifi', money(d.amount), d.valid_until ? `${fdate(d.valid_until)} tarihine kadar geçerli` : ''),
          kv([['Servis no', d.ticket], ['Cihaz', d.device], d.issue ? ['Bildirilen sorun', d.issue] : null, d.quote_note ? ['Açıklama', d.quote_note] : null]),
          d.track_url ? button('Teklifi inceleyin ve onaylayın', d.track_url) : (S.phone ? button('Onay için mağazamızı arayın', 'tel:' + String(S.phone).replace(/[^\d+]/g, '')) : B('')),
          note('Teklifi takip sayfasından onaylayabilir ya da reddedebilirsiniz; bizi arayarak da bildirebilirsiniz. Onayınız olmadan ücretli işlem yapılmaz. Teklifi kabul etmezseniz cihazınızı onarılmadan teslim alabilirsiniz.',
            'Onayınız olmadan ücretli işlem yapılmaz.', '✅')],
        why: 'Bu e-postayı mağazamıza servis için cihaz bıraktığınız için aldınız.' };
    }
    case 'servis_hatirlat': {
      const days = n(d.days) || 3;
      return { eyebrow: 'TEKNİK SERVİS', icon: '⏰', title: `Cihazınız ${num(days)} gündür sizi bekliyor`, subject: `Cihazınız teslime hazır, sizi bekliyor · ${d.ticket || ''}`.trim(),
        pre: `${d.device || 'Cihazınız'} ${fdate(d.ready_at)} tarihinden beri teslime hazır.`,
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.device || 'cihazınız'} ${fdate(d.ready_at)} tarihinden beri teslime hazır. Uygun olduğunuzda mağazamıza uğrayarak teslim alabilirsiniz.`),
        blocks: [kv([['Servis no', d.ticket], ['Cihaz', d.device], d.work_done ? ['Yapılan işlem', d.work_done] : null, n(d.price) ? ['Ücret', money(d.price)] : null,
          ['Hazır olduğu tarih', fdate(d.ready_at)], n(d.warranty_days) ? ['Servis garantisi', `${num(d.warranty_days)} gün`] : null]),
          d.track_url ? button('Servis kaydınızı görüntüleyin', d.track_url) : (S.phone ? button('Mağazamızı arayın', 'tel:' + String(S.phone).replace(/[^\d+]/g, '')) : B('')),
          note(`Teslim alırken servis numaranızı yanınızda getirin.${S.address ? ' Adresimiz: ' + esc(S.address) : ''}${R.hours ? ' · ' + esc(R.hours) : ''}`, `Adres: ${S.address || ''}`, '📍')],
        why: 'Bu e-postayı mağazamıza servis için cihaz bıraktığınız için aldınız.' };
    }
    case 'iade': {
      const L = (d.lines || []) as any[];
      const methods = [...new Set(L.map((l) => l.method).filter(Boolean))] as string[];
      return { eyebrow: 'İADE MAKBUZU', icon: '↩️', title: 'İadeniz tamamlandı', subject: `İade makbuzunuz · ${d.sale_no || ''}`.trim(),
        pre: `${money(d.total)} iade edildi.`,
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.sale_no || ''} numaralı alışverişinize ait iade işleminiz tamamlandı. Ayrıntılar aşağıdadır.`),
        blocks: [stat('İade edilen tutar', money(d.total), methods.map((m) => REFUND[m] || PAY[m] || m).join(' · ')),
          kv([['Fiş no', d.sale_no], ['Alışveriş tarihi', fdate(d.sold_at)], ['İade tarihi', fdt(d.returned_at)],
            ...L.map((l) => [`${l.name}${n(l.qty) > 1 ? ' × ' + num(l.qty) : ''}${l.detail ? ' · ' + l.detail : ''}`, money(l.amount) + (l.reason && RET_R[l.reason] ? ` (${RET_R[l.reason]})` : '')] as [string, unknown])]),
          note('Kartınıza yapılan iadelerin hesabınıza yansıması bankanıza göre birkaç iş günü sürebilir. Sorunuz olursa bu e-postayı yanıtlayabilirsiniz.', '', 'ℹ️')],
        legal: 'Bu e-posta bilgi amaçlıdır; mali belge (fatura / iade faturası) yerine geçmez.' };
    }
    case 'takas_kupon': {
      // 222 · Takas Desteği kuponu: Cihazını Sat ile telefonunu bize satan müşteriye (sahip kararı, 16.12.2026; "sen" diliyle)
      const amt = money(d.amount || 1000), code = String(d.code || 'TAKAS-ÖRNEK'), site = String(d.site_url || 'https://ankailetisimtr.com');
      return { eyebrow: 'TAKAS DESTEĞİ', icon: '🎉', title: `Tebrikler${hi(d)}! ${amt} indirim kuponu kazandın`,
        subject: `Tebrikler! ${amt} Takas Desteği kuponun hazır 🎉`, pre: `Kupon kodun ${code}. Yeni telefonunda mağazada ya da sitede kullan.`,
        intro: intro(R, kind, d, `Tebrikler {ad}, takas desteği kampanyamız dahilinde ${amt} indirim kuponu kazandın! Telefonunu bize sattığın için teşekkür ederiz. Bizden alacağın yeni telefonda bu kuponu kullanabilirsin.`),
        blocks: [stat('Takas Desteği kupon kodun', code, `${amt} indirim${d.expires_on ? ' · son gün ' + fdate(d.expires_on) : ''}`),
          h2('Nasıl kullanırım?'),
          steps([['Mağazada', 'Telefonunu seçtikten sonra kasada kupon kodunu söylemen yeterli.'],
            ['ankailetisimtr.com\'da', 'Telefonunu sepete ekle, ödeme adımındaki "İndirim kodu" alanına kupon kodunu yaz.']]),
          button('Telefonlara göz at', site),
          note(`Kupon <b>yalnız telefon alışverişinde</b> ve <b>tek sefer</b> kullanılır; sitede başka bir indirim koduyla birleşmez.${d.expires_on ? ' Son kullanma tarihi: <b>' + esc(fdate(d.expires_on)) + '</b>.' : ''}`,
            'Kupon yalnız telefon alışverişinde ve tek sefer kullanılır.', '🎁')],
        why: 'Bu e-postayı Cihazını Sat ile telefonunu mağazamıza sattığın için aldın.' };
    }
    case 'hediye_ceki': {
      return { eyebrow: 'HEDİYE ÇEKİ', icon: '🎁', title: d.gift ? 'Size bir hediye çeki tanımlandı' : 'Hediye çekinize bakiye yüklendi',
        subject: `Hediye çekiniz · ${money(d.amount)} · ${d.card_no || ''}`.trim(), pre: `Güncel bakiyeniz ${money(d.balance)}.`,
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.card_no || ''} numaralı hediye çekinize ${money(d.amount)} yüklendi. Mağazamızdaki alışverişlerinizde ödeme olarak kullanabilirsiniz.`),
        blocks: [stat('Kullanılabilir bakiye', money(d.balance), d.expires_on ? `Son kullanma: ${fdate(d.expires_on)}` : ''),
          kv([['Çek no', d.card_no], d.code_last ? ['Kodun son 4 hanesi', '•••• ' + d.code_last] : null, ['Yüklenen tutar', money(d.amount)], d.note ? ['Not', d.note] : null]),
          note('Ödeme sırasında çek numaranızı söylemeniz yeterli; bakiyenin bir kısmını da kullanabilirsiniz. Kalan bakiye son kullanma tarihine kadar geçerlidir.', '', '💳')],
        why: 'Bu e-postayı adınıza hediye çeki tanımlandığı için aldınız.' };
    }
    case 'sahip_ozet': {
      const pr = d.profit || {}, ay = d.period === 'ay';
      const span = ay ? `${AY[Number(String(d.from).slice(5, 7)) - 1] || ''} ${String(d.from).slice(0, 4)}` : `${fdate(d.from)} – ${fdate(d.to)}`;
      const ch = n(d.prev_revenue) > 0 ? Math.round((n(d.revenue) - n(d.prev_revenue)) / n(d.prev_revenue) * 100) : null;
      const chTxt = ch === null ? '' : `${ay ? 'önceki aya' : 'önceki haftaya'} göre ${ch >= 0 ? '+' : '−'}%${num(Math.abs(ch))}`;
      const top = (d.top || []) as any[], pe = d.pending_expenses || {};
      const att = [n(d.ready_services) ? [`Teslim bekleyen servis`, `${num(d.ready_services)} cihaz`] : null, n(d.open_services) ? ['Açık servis kaydı', num(d.open_services)] : null,
        n(d.aging) ? ['Uzun süredir bekleyen cihaz', num(d.aging)] : null, n(d.low_stock) ? ['Azalan aksesuar', `${num(d.low_stock)} ürün`] : null,
        n(pe.n) ? ['Ödenmemiş gider', `${num(pe.n)} · ${money(pe.amount)}`] : null].filter(Boolean) as Array<[string, unknown]>;
      return { eyebrow: ay ? 'AYLIK ÖZET' : 'HAFTALIK ÖZET', icon: '📊', title: `${ay ? 'Aylık' : 'Haftalık'} özet · ${span}`,
        subject: `CepOS ${ay ? 'aylık' : 'haftalık'} özet · ${span} · ${money(d.revenue)}`, pre: `${num(d.sales_n)} satış, ${money(d.revenue)} ciro${chTxt ? ' (' + chTxt + ')' : ''}.`,
        intro: `${shop} için ${span} döneminin özeti. Rakamlar CepOS'taki Kazanç Raporu ile aynı hesaplanır.`,
        blocks: [stat('Ciro', money(d.revenue), `${num(d.sales_n)} satış${chTxt ? ' · ' + chTxt : ''}`),
          pr.net !== undefined && pr.net !== null ? stat('İşletme sahibi kazancı', money(pr.net), `Satış kârı ${money(pr.sales_profit)} − giderler ${money(pr.costs)}`, 'gold') : B(''),
          kv([['Satış sayısı', `${num(d.sales_n)} (önceki dönem ${num(d.prev_sales_n)})`], n(d.returns) ? ['İadeler', money(d.returns)] : null,
            ['Yeni müşteri', num(d.new_customers)], ['Servise gelen / teslim edilen', `${num(d.services_new)} / ${num(d.services_done)}`]]),
          top.length ? kv(top.map((x, i) => [`${i + 1}. ${x.name}`, `${num(x.qty)} adet · ${money(x.ciro)}`] as [string, unknown])) : B(''),
          att.length ? kv(att) : note('Dikkat isteyen bekleyen iş yok.', 'Dikkat isteyen bekleyen iş yok.', '👍'),
          note('Ayrıntılar için CepOS › Raporlar › Kazanç Raporu. Bu özetin adresini ve sıklığını E-posta Bildirimleri › Ayarlar\'dan değiştirebilirsiniz.', '', 'ℹ️')],
        why: `Bu e-posta ${shop} işletme yönetimi için CepOS tarafından gönderildi.` };
    }
    case 'rezervasyon':
      return { eyebrow: 'KATALOG', icon: '📱', title: 'Rezervasyon talebinizi aldık', subject: `Rezervasyon talebiniz alındı · ${d.res_no || ''}`.trim(),
        pre: `${d.model || 'Cihaz'} için talebiniz bize ulaştı.`,
        intro: intro(R, kind, d, `Merhaba {ad}, talebiniz bize ulaştı. Ekibimiz en kısa sürede ${d.pref === 'whatsapp' ? 'WhatsApp\'tan' : 'telefonla'} sizinle iletişime geçecek.`),
        blocks: [kv([['Talep no', d.res_no], ['Cihaz', [d.model, d.sub].filter(Boolean).join(' · ')], n(d.price) ? ['Fiyat', money(d.price)] : null,
          d.hold_until ? ['Sizin için ayrıldı', fdt(d.hold_until) + "'a kadar"] : null, d.phone ? ['İletişim numaranız', d.phone] : null]),
          note('Cihazı yerinde görmek ve denemek için mağazamıza bekleriz. Talebinizi iptal etmek isterseniz bizi arayabilirsiniz.', '', '🤝')] };
    case 'cihaz_bulundu': {
      const gb = n(d.gb) ? (n(d.gb) >= 1024 ? num(n(d.gb) / 1024) + ' TB' : num(d.gb) + ' GB') : '';
      const wa = String(d.whatsapp || '').replace(/\D/g, '').replace(/^(90|0)/, '');
      const waUrl = wa.length === 10 ? `https://wa.me/90${wa}?text=${encodeURIComponent(`Merhaba, ${d.order_no || ''} numaralı talebim için yazıyorum: ${d.model || ''}`.trim())}` : '';
      return { eyebrow: 'ARADIĞINIZ CİHAZ', icon: '📱', title: 'Aradığınız cihaz mağazamıza geldi', subject: `Aradığınız cihaz geldi · ${d.model || d.asked || ''}`.trim(),
        pre: `${d.model || 'Cihaz'}${n(d.price) ? ' · ' + money(d.price) : ''} — sizin için haber veriyoruz.`,
        intro: intro(R, kind, d, `Merhaba {ad}, bize bıraktığınız ${d.asked ? esc(d.asked) + ' ' : ''}talebinize uygun bir cihaz mağazamıza geldi. Stoklar hızlı değiştiği için cihazı görmek ya da ayırtmak isterseniz bize en kısa sürede ulaşın.`),
        blocks: [n(d.price) ? stat(d.model || 'Cihaz', money(d.price), [d.sub, gb].filter(Boolean).join(' · ')) : B(''),
          kv([['Cihaz', d.model], d.sub ? ['Durum', d.sub] : null, gb ? ['Hafıza', gb] : null, d.color ? ['Renk', d.color] : null,
            n(d.battery) ? ['Pil sağlığı', '%' + num(d.battery)] : null, d.warranty ? ['Garanti', d.warranty] : null, d.order_no ? ['Talep no', d.order_no] : null]),
          d.link ? button('Cihazı fotoğraflarıyla incele', d.link) : (waUrl ? button('WhatsApp\'tan yazın', waUrl) : (S.phone ? button('Mağazamızı arayın', 'tel:' + String(S.phone).replace(/[^\d+]/g, '')) : B(''))),
          note(`Cihazı sizin için ayırmamızı isterseniz bu e-postayı yanıtlayın${S.phone ? ' ya da ' + esc(S.phone) + ' numarasından bizi arayın' : ''}. Fiyat ve stok bilgisi değişebilir; son fiyat mağazamızda teyit edilir.`,
            'Fiyat ve stok bilgisi değişebilir.', '🤝')] };
    }
    case 'yenileme': {
      const wa = String(d.whatsapp || '').replace(/\D/g, '').replace(/^(90|0)/, '');
      const waUrl = wa.length === 10 ? `https://wa.me/90${wa}?text=${encodeURIComponent(`Merhaba, ${d.model || 'telefonumu'} yenilemek istiyorum. Takas değerlemesi için bilgi alabilir miyim?`)}` : '';
      const age = n(d.months) >= 24 ? '2 yaşında' : n(d.months) >= 18 ? '1,5 yaşında' : '1 yaşında';
      return { eyebrow: 'TELEFON YENİLEME', icon: '🔄', title: `Telefonunuz ${age}!`, subject: `${d.ad ? d.ad + ', ' : ''}telefonunuz ${age} · takasla yenileme fırsatı`,
        pre: `${d.model || 'Telefonunuzu'} takasa verin, yeni modele geçişte değerini hemen düşelim.`,
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.sold_on ? fdate(d.sold_on) + ' tarihinde ' : ''}mağazamızdan aldığınız ${d.model || 'telefon'} ${num(d.months)} aylık oldu. Yeni bir modele geçmeyi düşünüyorsanız eski telefonunuzu takasa alıp değerini yeni cihazınızın fiyatından hemen düşebiliriz.`),
        blocks: [h2('Mağazamızda neler yapabiliriz?'),
          steps([['Ücretsiz değerleme', `${d.model || 'Telefonunuzu'} mağazamıza getirin; birkaç dakikada kontrol edip takas değerini söyleyelim.`],
            ['Takasla yenileme', 'Takas değeri yeni telefonunuzun fiyatından düşülür; isterseniz kalan tutar için taksit seçeneklerimizden yararlanın.'],
            ['Verileriniz güvende', 'Rehber, fotoğraf ve uygulamalarınızı yeni telefonunuza taşımanıza yardımcı oluruz.']]),
          n(d.points) ? stat('Sadakat puanınız', `${num(d.points)} puan`, `${money(d.points)} değerinde · yeni telefonunuzda kullanabilirsiniz`, 'gold') : B(''),
          d.catalog ? button('Stoktaki telefonları inceleyin', d.catalog) : (waUrl ? button('WhatsApp\'tan bilgi alın', waUrl) : (S.phone ? button('Mağazamızı arayın', 'tel:' + String(S.phone).replace(/[^\d+]/g, '')) : B(''))),
          note('Takas değeri telefonun durumuna (ekran, pil sağlığı, kozmetik) göre mağazada belirlenir. Telefonunuz iyi çalışıyorsa yenilemeniz gerekmez; koruma ve bakım için de bize uğrayabilirsiniz.', 'Takas değeri mağazada belirlenir.', '💡')] };
    }
    case 'geri_kazan': {
      const nx = d.next || null, left = nx ? Math.max(0, n(nx.at) - n(d.stamps)) : 0, bl: Blk[] = [];
      const months = Math.max(6, Math.floor(n(d.days) / 30));
      if (n(d.avail) > 0) bl.push(stat('Kullanılabilir puanınız', `${num(d.avail)} puan`, `${money(d.avail)} değerinde · 1 puan = 1 ₺`, 'gold'));
      else if (n(d.pending) > 0) bl.push(stat('Yakında kullanılabilecek puanınız', `${num(d.pending)} puan`, `${money(d.pending)} değerinde`, 'gold'));
      if (n(d.exp_points) > 0 && d.exp_at) bl.push(note(`<b>${num(d.exp_points)} puanınızın</b> süresi ${esc(fdate(d.exp_at))} tarihinde doluyor. Bu tarihten önce kullanmayı unutmayın.`,
        `${num(d.exp_points)} puanın süresi ${fdate(d.exp_at)} tarihinde doluyor.`, '⏳'));
      if (d.stamp_on && n(d.size) > 0) {
        bl.push(h2('Damga kartınız'));
        bl.push(B(row(`<div style="text-align:center">${dots(n(d.stamps), n(d.size), nx ? [n(nx.at)] : [])}</div>
          <div style="font-size:13.5px;color:${C.muted};text-align:center;margin-top:10px;line-height:1.55">${num(d.stamps)} / ${num(d.size)} damga${nx ? ` · <b style="color:${C.ink}">${left ? num(left) + ' damga sonra' : 'Sıradaki alışverişte'}:</b> ${esc(rwText(nx.type, nx.value, nx.items))}` : ''}</div>`),
          `Damga kartınız: ${d.stamps} / ${d.size}.` + (nx ? ` ${left ? left + ' damga sonra' : 'Sıradaki alışverişte'}: ${rwText(nx.type, nx.value, nx.items)}` : '')));
      }
      bl.push(h2('Sizi mağazamızda görmek isteriz'));
      bl.push(steps([['Puanlarınızı kullanın', n(d.avail) > 0 ? `Kasada cep numaranızı söylemeniz yeterli; ${num(d.avail)} puanınız indirim olarak düşülür${n(d.min_use) ? ` (en az ${num(d.min_use)} puan)` : ''}.` : 'Her alışverişinizde puan kazanmaya devam edin; biriken puanlarınızı indirim olarak kullanın.'],
        ['Yeni gelenlere göz atın', 'Telefon, aksesuar ve koruma ürünlerinde yeni modeller sizi bekliyor.'],
        ['Ücretsiz kontrol', 'Telefonunuzda bir sorun varsa mağazamıza uğrayın; hızlıca bakalım.']]));
      bl.push(d.catalog ? button('Ürünlerimizi inceleyin', d.catalog) : portalBtn(R, d));
      if (d.catalog) bl.push(portalBtn(R, d));
      return { eyebrow: 'SADAKAT PROGRAMI', icon: '💌', title: `Sizi özledik${hi(d)}!`,
        subject: n(d.avail) > 0 ? `${d.ad ? d.ad + ', ' : ''}${num(d.avail)} puanınız sizi bekliyor` : `${d.ad ? d.ad + ', ' : ''}sizi özledik`,
        pre: n(d.avail) > 0 ? `${money(d.avail)} değerindeki puanınızı bir sonraki alışverişinizde kullanabilirsiniz.` : 'Sadakat kartınız sizi bekliyor.',
        intro: intro(R, kind, d, d.never ? `Merhaba {ad}, sadakat programımıza katılalı ${num(months)} ay oldu ama sizi henüz alışverişte ağırlayamadık. Üyeliğiniz ve avantajlarınız sizi bekliyor.`
          : `Merhaba {ad}, sizi en son ${d.last ? fdate(d.last) + ' tarihinde, yani ' : ''}yaklaşık ${num(months)} ay önce mağazamızda ağırladık. Sizi tekrar görmek isteriz; sadakat hesabınızdaki avantajlar sizi bekliyor.`),
        blocks: bl };
    }
    case 'anket': {
      const url = R.portal_url && d.token ? String(R.portal_url).replace(/\/$/, '') + '/#anket=' + d.token : '';
      return { eyebrow: 'MEMNUNİYET ANKETİ', icon: '📝', title: 'Alışverişinizi nasıl buldunuz?', subject: `${d.ad ? d.ad + ', ' : ''}alışverişinizi nasıl buldunuz?`,
        pre: n(d.points) ? `3 kısa soruyu yanıtlayın, ${num(d.points)} puan kazanın.` : '3 kısa soruyla görüşünüzü bizimle paylaşın.',
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.sold_at ? fdate(d.sold_at) + ' tarihindeki ' : ''}alışverişiniz için teşekkür ederiz. Üç kısa soruyu yanıtlayarak hizmetimizi geliştirmemize yardımcı olur musunuz? Yalnızca bir dakikanızı alır.`),
        blocks: [n(d.points) ? stat('Anketi tamamlayınca', `${num(d.points)} puan`, 'Sadakat hesabınıza hemen yüklenir · 1 puan = 1 ₺', 'gold') : B(''),
          url ? button('Anketi doldur', url) : B(''),
          note(`Cevaplarınız yalnızca mağazamız tarafından görülür ve herkese açık paylaşılmaz.${d.expires_at ? ` Anket bağlantısı ${esc(fdate(d.expires_at))} tarihine kadar geçerlidir.` : ''}`,
            d.expires_at ? `Bağlantı ${fdate(d.expires_at)} tarihine kadar geçerli.` : '', '🔒')] };
    }
    case 'yorum_istegi': {
      const direct = String(d.review_url || R.review_url || '');
      const url = d._qid && R.portal_url ? String(R.portal_url).replace(/\/$/, '') + '/#yorum=' + d._qid + '&u=' + encodeURIComponent(direct) : direct;
      return { eyebrow: 'GERİ BİLDİRİM', icon: '💬', title: 'Deneyiminizi paylaşır mısınız?', subject: `${d.ad ? d.ad + ', ' : ''}deneyiminizi bizimle paylaşır mısınız?`,
        pre: 'Google\'daki yorumunuz mağazamızı araştıran diğer müşterilere yol gösterir.',
        intro: intro(R, kind, d, `Merhaba {ad}, ${d.sold_at ? fdate(d.sold_at) + ' tarihindeki ' : ''}alışverişiniz için teşekkür ederiz. Deneyiminizi Google'da paylaşırsanız hem bize hem de mağazamızı araştıran diğer müşterilere çok yardımcı olursunuz.`),
        blocks: [url ? button('Google\'da değerlendir', url) : B(''),
          note('Olumlu ya da olumsuz, her görüş bizim için değerli. Yorum yazmak yaklaşık bir dakika sürer. Bir sorun yaşadıysanız bu e-postayı yanıtlayarak bize doğrudan da ulaşabilirsiniz.', '', '🙏')] };
    }
  }
  throw new Error('Bilinmeyen bildirim türü: ' + kind);
}

export function render(kind: string, data: any, rules: Rules, shop: Shop, unsub: string | null = null, test = false) {
  const m = build(kind, data || {}, rules || {}, shop || {});
  if (test) m.subject = 'DENEME · ' + m.subject;
  // fiyat alarmları müşteri kaydına bağlı olmayabilir: çıkış bağlantısı alarmın kendi iptal bağlantısıdır
  const un = (kind === 'fiyat_alarmi' || kind === 'fiyat_dustu') && data?.cancel_url ? String(data.cancel_url) : unsub;
  if (un !== unsub) m.unsubText = 'Bu fiyat alarmını iptal edin';
  const { html, text } = layout(m, rules || {}, shop || {}, un);
  return { subject: m.subject, html, text };
}

// ===================================================================== gönderim (Resend)
function cfg() {
  const key = env('RESEND_API_KEY'), from = env('EMAIL_FROM');
  return { key, from, configured: !!(key && from), missing: [['RESEND_API_KEY', key], ['EMAIL_FROM', from]].filter((x) => !x[1]).map((x) => x[0]) };
}
export function fromHeader(from: string, name: string) {
  if (/<[^>]+>/.test(from)) return from;
  const nm = String(name || '').replace(/["\\\r\n]/g, '').trim();
  return nm ? `"${nm}" <${from}>` : from;
}
const sleep = (ms: number) => new Promise((r) => setTimeout(r, ms));
export async function sendMail(to: string, m: { subject: string; html: string; text: string }, R: Rules, S: Shop, kind: string, unsubPost: string | null):
  Promise<{ ok: boolean; id?: string; error?: string; final?: boolean; rate?: boolean }> {
  const c = cfg();
  if (!c.configured) return { ok: false, error: 'E-posta ayarları eksik (' + c.missing.join(', ') + ' gizli anahtarları)' };
  const body: Record<string, unknown> = { from: fromHeader(c.from, R.from_name || S.name), to: [to], subject: m.subject, html: m.html, text: m.text,
    tags: [{ name: 'tur', value: kind.replace(/[^a-z0-9_-]/gi, '') || 'diger' }] };
  const reply = R.reply_to || S.email;
  if (reply) body.reply_to = reply;
  if (unsubPost) body.headers = { 'List-Unsubscribe': `<${unsubPost}>`, 'List-Unsubscribe-Post': 'List-Unsubscribe=One-Click' };
  for (let attempt = 0; attempt < 2; attempt++) {
    try {
      const r = await fetch(RESEND_URL, { method: 'POST', headers: { Authorization: 'Bearer ' + c.key, 'content-type': 'application/json' }, body: JSON.stringify(body) });
      let j: any = {};
      try { j = await r.json(); } catch { j = {}; }
      if (r.ok && j?.id) return { ok: true, id: String(j.id) };
      if (r.status === 429 && attempt === 0) { await sleep(1200); continue; }
      const msg = String(j?.message || j?.error || '').slice(0, 200);
      const hint = r.status === 401 || r.status === 403 ? (/domain/i.test(msg) ? ' — gönderen alan adı Resend\'de doğrulanmamış' : ' — RESEND_API_KEY hatalı ya da yetkisiz')
        : r.status === 422 ? ' — alıcı adresi ya da içerik geçersiz' : r.status === 429 ? ' — gönderim sınırı aşıldı' : '';
      return { ok: false, error: `Resend hatası (HTTP ${r.status})${hint}${msg ? ': ' + msg : ''}`, final: r.status === 422, rate: r.status === 429 };
    } catch (e) {
      return { ok: false, error: 'Resend sunucusuna ulaşılamadı: ' + (e instanceof Error ? e.message : String(e)) };
    }
  }
  return { ok: false, error: 'Resend: gönderim sınırı aşıldı', rate: true };
}

async function rpc(fn: string, args: Record<string, unknown>) {
  const { data, error } = await admin.rpc(fn, args);
  if (error) throw new Error(error.message || 'Veri tabanı hatası');
  return data;
}
const fnUrl = () => env('SUPABASE_URL').replace(/\/$/, '') + '/functions/v1/eposta';
const unsubLinks = (R: Rules, token: string | null) => token ? {
  page: R.portal_url ? String(R.portal_url).replace(/\/$/, '') + '/#eposta-ret=' + token : fnUrl() + '?ret=' + token,
  post: fnUrl() + '?ret=' + token } : { page: null, post: null };

export async function sendQueue(limit = 20) {
  const q = await rpc('em_take', { p_limit: limit }) as any;
  const R = q?.rules || {}, S = q?.shop || {}, items = (q?.items || []) as any[];
  let sent = 0, failed = 0, stop = false; const errors: string[] = [];
  for (const it of items) {
    if (stop) { await rpc('em_done', { p_id: it.id, p_ok: false, p_ref: null, p_err: 'Gönderim sınırı; sonra yeniden denenecek', p_subject: null, p_final: false }); continue; }
    let m: { subject: string; html: string; text: string } | null = null, res: any;
    const u = unsubLinks(R, it.token || null);
    try { m = render(it.kind, { ...(it.data || {}), _qid: it.id }, R, S, u.page); res = await sendMail(it.to, m, R, S, it.kind, u.post); }
    catch (e) { res = { ok: false, error: 'Şablon hatası: ' + (e instanceof Error ? e.message : String(e)), final: true }; }
    await rpc('em_done', { p_id: it.id, p_ok: res.ok, p_ref: res.id ?? null, p_err: res.error ?? null, p_subject: m?.subject ?? null, p_final: !!res.final });
    if (res.ok) sent++; else { failed++; if (!errors.includes(res.error)) errors.push(res.error); if (res.rate) stop = true; }
    if (items.length > 1) await sleep(550);   // Resend: saniyede en çok 2 istek
  }
  return { sent, failed, errors };
}

// ===================================================================== Resend olayları (158): geri dönen e-posta, şikâyet, teslim
// Resend webhook'ları Svix ile imzalanır: imza = HMAC-SHA256(gizli, "id.zaman.gövde"), "v1,<base64>" biçiminde.
export async function svixOk(secret: string, id: string, ts: string, body: string, sig: string, now = Date.now()): Promise<boolean> {
  if (!secret || !id || !ts || !sig) return false;
  const t = Number(ts);
  if (!Number.isFinite(t) || Math.abs(now / 1000 - t) > 300) return false;
  let raw: Uint8Array;
  try { raw = Uint8Array.from(atob(secret.replace(/^whsec_/, '')), (c) => c.charCodeAt(0)); } catch { return false; }
  const key = await crypto.subtle.importKey('raw', raw, { name: 'HMAC', hash: 'SHA-256' }, false, ['sign']);
  const mac = new Uint8Array(await crypto.subtle.sign('HMAC', key, new TextEncoder().encode(`${id}.${ts}.${body}`)));
  let bin = ''; for (const b of mac) bin += String.fromCharCode(b);
  const exp = btoa(bin);
  return sig.split(' ').some((p) => { const [v, s] = p.split(','); return v === 'v1' && s === exp; });
}
export async function resendHook(req: Request): Promise<Response> {
  const secret = env('RESEND_WEBHOOK_SECRET');
  const body = await req.text();
  if (!secret) return fail('RESEND_WEBHOOK_SECRET tanımlı değil', 401);
  if (!(await svixOk(secret, req.headers.get('svix-id') || '', req.headers.get('svix-timestamp') || '', body, req.headers.get('svix-signature') || ''))) return fail('İmza geçersiz', 401);
  let e: any = {};
  try { e = JSON.parse(body); } catch { return fail('Geçersiz istek'); }
  const d = e?.data || {};
  const to = Array.isArray(d.to) ? d.to[0] : d.to;
  const r = await rpc('em_event', { p: { type: String(e?.type || ''), email_id: d.email_id || d.id || null, to: to || null,
    bounce_type: d.bounce?.type || null, message: d.bounce?.message || d.bounce?.subType || null } });
  return out(r);
}

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
// 163: iki adımlı girişi açık kullanıcı yalnız kodla açılmış (aal2) oturumla işlem yapabilir (getUser anahtarı doğruladıktan sonra okunur)
function jwtAal(jwt: string): string { try { const p = jwt.split('.')[1].replace(/-/g, '+').replace(/_/g, '/'); return String(JSON.parse(atob(p + '='.repeat((4 - p.length % 4) % 4))).aal || 'aal1'); } catch { return 'aal1'; } }
const mfaEksik = (u: any, jwt: string) => (u?.factors || []).some((f: any) => f?.status === 'verified') && jwtAal(jwt) !== 'aal2';
async function user(req: Request) {
  const jwt = (req.headers.get('authorization') || '').replace(/^Bearer\s+/i, '');
  if (!jwt) return null;
  const { data, error } = await admin.auth.getUser(jwt);
  return error || !data?.user || mfaEksik(data.user, jwt) ? null : data.user;
}

Deno.serve(async (req) => {
  if (req.method === 'OPTIONS') return new Response('ok', { headers: CORS });
  if (req.method !== 'POST') return fail('Yalnız POST', 405);
  const url = new URL(req.url);
  try {
    if (req.headers.get('svix-id')) return await resendHook(req);
    // tek tıkla abonelikten çıkma (e-posta uygulamasının "Aboneliği iptal et" düğmesi; RFC 8058)
    const ret = url.searchParams.get('ret');
    if (ret) {
      if (!UUID.test(ret)) return fail('Geçersiz bağlantı');
      const r = await rpc('em_unsub', { p_token: ret }) as any;
      return out({ ok: !!r?.ok });
    }
    let b: Record<string, any>;
    try { b = await req.json(); } catch { return fail('Geçersiz istek'); }
    const action = String(b?.action || '');
    if (action === 'surum') return out(await surum(req));
    if (action === 'ret') {
      if (!UUID.test(String(b.token || ''))) return fail('Geçersiz bağlantı');
      const r = await rpc('em_unsub', { p_token: String(b.token) }) as any;
      return r?.ok ? out(r) : fail('Bağlantı geçersiz ya da süresi dolmuş');
    }
    if (action === 'gonder') {
      if (b.key) { if (!(await rpc('em_key_ok', { p_key: String(b.key).slice(0, 128) }))) return fail('Yetkisiz', 401); }
      else { const u = await user(req); if (!u || !(await rpc('em_user_ok', { p_uid: u.id, p_perm: null }))) return fail('Oturum geçersiz; yeniden giriş yapın', 401); }
      if (!cfg().configured) return fail('E-posta ayarları eksik (' + cfg().missing.join(', ') + ')');
      return out(await sendQueue(Math.min(Math.max(Number(b.limit) || 20, 1), 40)));
    }
    if (action === 'durum' || action === 'onizle' || action === 'deneme') {
      const u = await user(req);
      if (!u) return fail('Oturum geçersiz; yeniden giriş yapın', 401);
      if (action === 'durum') {
        if (!(await rpc('em_user_ok', { p_uid: u.id, p_perm: 'view_email|manage_email' }))) return fail('Yetkiniz yok', 403);
        const c = cfg();
        return out({ configured: c.configured, missing: c.missing, from: c.from || null, provider: 'resend', webhook: !!env('RESEND_WEBHOOK_SECRET') });
      }
      const kind = String(b.kind || '');
      if (!KINDS.includes(kind)) return fail('Geçersiz bildirim türü');
      const s = await rpc('em_sample', { p_uid: u.id, p_kind: kind }) as any;
      if (action === 'onizle') {
        const m = render(kind, s.data, s.rules, s.shop, (s.rules?.portal_url || '#') + '/#eposta-ret=ornek');
        return out({ subject: m.subject, html: m.html });
      }
      if (!(await rpc('em_user_ok', { p_uid: u.id, p_perm: 'manage_email' }))) return fail('Deneme göndermek için e-posta yönetimi yetkisi gerekir', 403);
      const to = String(b.to || s.to || '').trim().toLowerCase();
      if (!/^[^@\s<>",;]+@[^@\s<>",;]+\.[a-z]{2,}$/i.test(to)) return fail('Geçerli bir e-posta adresi yazın');
      const m = render(kind, s.data, s.rules, s.shop, null, true);
      const r = await sendMail(to, m, s.rules, s.shop, 'deneme', null);
      await rpc('em_log_test', { p_uid: u.id, p_to: to, p_kind: kind, p_ok: r.ok, p_ref: r.id ?? null, p_err: r.error ?? null });
      return r.ok ? out({ sent: true, to, id: r.id }) : fail(r.error || 'Gönderilemedi');
    }
    return fail('Bilinmeyen işlem');
  } catch (e) {
    const m = e instanceof Error ? e.message : String(e);
    console.error('eposta', m);
    return fail(m.replace(/^ERROR:\s*/, ''));
  }
});
