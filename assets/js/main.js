const header = document.getElementById('header');
const onScroll = () => header.classList.toggle('solid', scrollY > 40);
addEventListener('scroll', onScroll, { passive: true });
onScroll();

const nav = document.getElementById('nav');
const setMenu = open => {
  nav.classList.toggle('open', open);
  document.body.classList.toggle('menu-open', open);
  document.getElementById('burger')?.setAttribute('aria-expanded', open);
};
document.getElementById('burger')?.addEventListener('click', () => setMenu(!nav.classList.contains('open')));
nav.querySelectorAll('a').forEach(a => a.addEventListener('click', () => setMenu(false)));

const io = new IntersectionObserver(entries => entries.forEach(e => {
  if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); }
}), { threshold: 0.12 });
document.querySelectorAll('.rv').forEach((el, i) => {
  el.style.transitionDelay = (i % 4) * 80 + 'ms';
  io.observe(el);
});

// Product gallery: swipe track + thumbnails
const slides = document.getElementById('pslides');
const thumbs = [...document.querySelectorAll('.thumbs button')];
if (slides) thumbs.forEach((b, i) => b.addEventListener('click', () =>
  slides.scrollTo({ left: slides.clientWidth * i, behavior: 'smooth' })));

// Dots for swipe carousels (mobile)
document.querySelectorAll('[data-dots]').forEach(track => {
  const items = [...track.children];
  const dots = document.createElement('div');
  dots.className = 'dots';
  items.forEach((_, i) => {
    const d = document.createElement('button');
    d.setAttribute('aria-label', 'Слайд ' + (i + 1));
    d.addEventListener('click', () => track.scrollTo({ left: items[i].offsetLeft - items[0].offsetLeft, behavior: 'smooth' }));
    dots.append(d);
  });
  track.after(dots);
  const sync = () => {
    const x = track.scrollLeft + track.clientWidth / 2;
    let idx = 0;
    items.forEach((it, i) => { if (it.offsetLeft - items[0].offsetLeft <= x - it.offsetWidth / 2 + 1) idx = i; });
    if (track.scrollLeft + track.clientWidth >= track.scrollWidth - 2) idx = items.length - 1;
    [...dots.children].forEach((d, i) => d.classList.toggle('on', i === idx));
    thumbs.forEach((b, i) => track === slides && b.classList.toggle('on', i === idx));
  };
  track.addEventListener('scroll', sync, { passive: true });
  addEventListener('resize', sync);
  sync();
});

// Mobile bottom bar: appears after the first screen, hides over the contact form
const bar = document.getElementById('mbar');
const contacts = document.getElementById('contacts');
let formVisible = false;
if (contacts) new IntersectionObserver(([e]) => { formVisible = e.isIntersecting; updBar(); }, { threshold: 0.15 }).observe(contacts);
function updBar() { bar?.classList.toggle('show', scrollY > innerHeight * 0.6 && !formVisible); }
addEventListener('scroll', updBar, { passive: true });
updBar();

const CFG = window.SITE_CFG || {};

// Telegram: until the bot link is set in content/site.json, explain instead of navigating
document.querySelectorAll('[data-tg]').forEach(a => a.addEventListener('click', e => {
  e.preventDefault();
  alert('Telegram-консультант скоро запрацює. Поки що зателефонуйте нам: +38 (098) 267 85 61');
}));

// Lightbox for photo groups
document.querySelectorAll('[data-lightbox]').forEach(group => {
  const pics = [...group.querySelectorAll('img')];
  pics.forEach((img, i) => img.addEventListener('click', () => open(i)));
  function src(img) {
    const s = img.parentElement.querySelector('source');
    const set = s ? s.srcset.split(',').map(x => x.trim().split(' ')[0]) : [img.src];
    return set[set.length - 1];
  }
  function open(i) {
    const lb = document.createElement('div');
    lb.className = 'lb';
    lb.innerHTML = '<img alt=""><button class="x" aria-label="Закрити">✕</button>' + (pics.length > 1 ? '<button class="pv" aria-label="Назад">‹</button><button class="nx" aria-label="Далі">›</button>' : '');
    const im = lb.querySelector('img');
    const show = k => { i = (k + pics.length) % pics.length; im.src = src(pics[i]); im.alt = pics[i].alt; };
    show(i);
    const close = () => { lb.remove(); removeEventListener('keydown', key); };
    const key = e => { if (e.key === 'Escape') close(); if (e.key === 'ArrowRight') show(i + 1); if (e.key === 'ArrowLeft') show(i - 1); };
    lb.addEventListener('click', e => { if (e.target === lb || e.target.classList.contains('x')) close(); });
    lb.querySelector('.pv')?.addEventListener('click', () => show(i - 1));
    lb.querySelector('.nx')?.addEventListener('click', () => show(i + 1));
    addEventListener('keydown', key);
    document.body.append(lb);
  }
});

// Google map loads only on request (keeps the page fast)
document.querySelectorAll('[data-map]').forEach(m => m.querySelector('button').addEventListener('click', () => {
  m.innerHTML = '<iframe src="' + m.dataset.map + '" loading="lazy" referrerpolicy="no-referrer-when-downgrade" title="Карта"></iframe>';
}));

// Lead form: posts to the Google Apps Script relay (Telegram + email); without one, opens an email draft
document.querySelectorAll('form[data-lead]').forEach(f => f.addEventListener('submit', async e => {
  e.preventDefault();
  const d = Object.fromEntries(new FormData(f));
  if (d.website) return; // bot filled the hidden field
  d.page = location.href;
  const text = `Заявка з сайту\nІм'я: ${d.name || '-'}\nТелефон: ${d.phone}\nЦікавить: ${d.interest || '-'}\nЗв'язок: ${d.via}\nПовідомлення: ${d.message || '-'}\nСторінка: ${d.page}`;
  const done = () => { f.innerHTML = '<div class="sent"><b>Дякуємо! Заявку отримано ✓</b>Ми зв’яжемося з вами найближчим часом.</div>'; };
  if (CFG.formEndpoint) {
    const btn = f.querySelector('button'); btn.disabled = true; btn.textContent = 'Надсилаємо…';
    try {
      await fetch(CFG.formEndpoint, { method: 'POST', mode: 'no-cors', body: new URLSearchParams(d) });
      track('generate_lead', { method: 'form', interest: d.interest || '' });
      done();
    } catch { btn.disabled = false; btn.textContent = 'Надіслати заявку'; alert('Не вдалося надіслати. Зателефонуйте нам: +38 (098) 267 85 61'); }
  } else {
    location.href = `mailto:${CFG.email}?subject=${encodeURIComponent('Заявка з сайту')}&body=${encodeURIComponent(text)}`;
    done();
  }
}));

// Production video: the file is fetched only after a tap
document.querySelectorAll('[data-video]').forEach(b => b.addEventListener('click', () => {
  const v = document.createElement('video');
  v.src = b.dataset.video; v.controls = true; v.autoplay = true; v.playsInline = true;
  v.muted = 'muted' in b.dataset;
  v.poster = b.querySelector('img').currentSrc;
  b.replaceWith(v); v.focus(); v.play().catch(() => {});
}));

// Analytics (GA4 only when it is installed): leads from the form and taps on phone / Telegram / Viber
function track(name, params) { if (window.gtag) gtag('event', name, params || {}); }
document.addEventListener('click', e => {
  const a = e.target.closest('a[href]'); if (!a) return;
  const href = a.getAttribute('href');
  if (href.startsWith('tel:')) track('click_phone', { link_url: href });
  else if (href.includes('t.me/') || a.hasAttribute('data-tg')) track('click_telegram');
  else if (href.startsWith('viber:')) track('click_viber');
});
