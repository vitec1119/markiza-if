# Builds the static site into docs/ from content/*.json + assets/.
# Run:  ruby -Eutf-8 tools/build.rb            (site at the domain root)
#       BASE=/repo ruby -Eutf-8 tools/build.rb (site under a sub-path, e.g. GitHub project page)
require 'json'
require 'cgi'
require 'fileutils'

ROOT = File.expand_path('..', __dir__)
OUT  = File.join(ROOT, 'docs')
BASE = ENV['BASE'].to_s.sub(%r{/\z}, '')
SITE = JSON.parse(File.read(File.join(ROOT, 'content/site.json')))
IMGS = JSON.parse(File.read(File.join(ROOT, 'content/images.json')))
# Own photos and videos of finished jobs (files in assets/work and assets/video), grouped by product page
WORKS = JSON.parse(File.read(File.join(ROOT, 'content/works.json')))
WORK_ALT = WORKS.values.flat_map { |x| x['photos'] }.map { |i| [i['img'], i['alt']] }.to_h
WORKS.each_value { |x| x['photos'].each { |i| IMGS[i['img']] = { 'name' => i['img'].sub('work/', ''), 'w' => i['w'], 'h' => i['h'], 'dir' => 'work', 'ext' => 'jpg' } } }
PAGES_BUNDLE = File.join(ROOT, 'content/pages.json')
PAGES = (File.exist?(PAGES_BUNDLE) ? JSON.parse(File.read(PAGES_BUNDLE)) : Dir[File.join(ROOT, 'content/pages/*.json')].map { |f| JSON.parse(File.read(f)) }).map { |j| [j['slug'], j] }.to_h
VERSION = Time.now.strftime('%Y%m%d%H%M')

# ---------- text clean-up of the content imported from Wix ----------
# "Тентові Перголи: Ідеальне Рішення" -> "Тентові перголи: ідеальне рішення" (Ukrainian sentence case),
# keeping proper names, abbreviations and Latin model names.
KEEP_CAPS = /\A(Івано|Франків|Україн|Італ|Німеч|Австр|Нідерланд|Польщ|Європ|Маркіза ІФ)/
def sentence_case(str)
  return str unless str.is_a?(String)
  words = str.split(/(\s+)/)
  first = true; after_stop = false
  words.map do |w|
    next w if w =~ /\A\s+\z/
    out = w
    if !first && !after_stop && w =~ /\A[«"(]?[А-ЯІЇЄҐ][а-яіїєґ'’ʼ-]+/ && w !~ KEEP_CAPS && !(w.start_with?('Маркіза') && str.include?('Маркіза ІФ'))
      out = w.sub(/[А-ЯІЇЄҐ]/) { |c| c.downcase }
    end
    first = false
    after_stop = w =~ /[.!?]\z/
    out
  end.join
end
def title_cased?(str)
  str.to_s.split(/\s+/)[1..].to_a.any? { |w| w =~ /\A[«"(]?[А-ЯІЇЄҐ][а-яіїєґ'’ʼ-]{2,}/ && w !~ KEEP_CAPS }
end
def fix_case(str)
  return str unless str.is_a?(String)
  str = sentence_case(str) if title_cased?(str)
  # after a colon Ukrainian continues in lower case; mixed Cyrillic/Latin letters (Сommeo) -> Latin
  str.gsub(/: ([А-ЯІЇЄҐ])(?=[а-яіїєґ])/) { ": #{$1.downcase}" }.gsub(/С(?=[a-z])/, 'C')
end
TYPOS = { 'склінння' => 'скління', 'Прарусних' => 'Парусних', 'прарусних' => 'парусних', 'гільотиного' => 'гільйотинного', 'гільотиної' => 'гільйотинної', 'гільотиною' => 'гільйотинною', 'Гільотина-Система' => 'Гільйотинна система', 'гільотин' => 'гільйотин', 'Гільотин' => 'Гільйотин',
  'Вартысть тентовоъ перголи' => 'Тентова пергола Gonta 400', 'Оранжерельна' => 'Оранжерейна', 'Терасна маркіза р2010' => 'Терасна маркіза', 'Терасна маркіза р201' => 'Терасна маркіза',
  'CarРort' => 'CarPort', 'СarРort' => 'CarPort', 'Нстворюючи' => 'створюючи', 'Маркіза Р ' => 'Маркіза P ', 'Маркіза c 870' => 'Касетна маркіза C 870',
  'Маркіза і 780' => 'Балконна маркіза i 780', 'i 790' => 'i 780', 'Ковшева маркіза К 120' => 'Ковшева маркіза K 120' }.freeze
H1_FIX = { 'sail' => 'Парусні системи' }.freeze
def fix_typos(o)
  case o
  when String then TYPOS.reduce(o) { |s, (a, b)| s.gsub(a, b) }
  when Array then o.map { |x| fix_typos(x) }
  when Hash then o.transform_values { |x| fix_typos(x) }
  else o
  end
end
PAGES.each_value do |p|
  p['title'] = H1_FIX[p['slug']] || fix_case(p['title']); p['subtitle'] = fix_case(p['subtitle']) if p['subtitle']
  p['blocks'].each do |b|
    b['text'] = fix_case(b['text']) if %w[heading subheading].include?(b['type'])
    (b['items'] || []).each { |it| it['title'] = fix_case(it['title']) if it.is_a?(Hash) && it['title'] }
  end
end

PAGES.transform_values! { |p| fix_typos(p) }

# meta descriptions: Wix cut them mid-word and reused them across pages -> rebuild from the page text
def clip(text, max = 158)
  text = text.gsub(/\s+/, ' ').strip
  return text if text.length <= max
  sentences = text.scan(/[^.!?]+[.!?]+/).map(&:strip)
  acc = ''
  sentences.each { |x| break if (acc + ' ' + x).strip.length > max; acc = (acc + ' ' + x).strip }
  return acc if acc.length >= 70
  text[0, max - 1].sub(/[\s,;:–—-]+\S*\z/, '').sub(/[\s,;:–—-]+\z/, '') + '…'
end
def page_text(p)
  p['blocks'].select { |b| b['type'] == 'text' }.flat_map { |b| b['paras'] }.reject { |x| x.length < 40 }.join(' ')
end
DESC = {}
PAGES.each_value do |p|
  d = p['seo']['description'].to_s.gsub(/\s+/, ' ').strip
  d = clip(page_text(p)) if d.length < 50 || d !~ /[.!?…»)"]\z/ || d.length > 170
  d = clip(p['seo']['description'].to_s) if d.empty?
  DESC[p['slug']] = d
end
DESC.group_by { |_, d| d }.each_value do |list|
  next if list.size < 2
  list.each { |slug, d| DESC[slug] = clip("#{PAGES[slug]['title']}. #{d}") }
end
# hand-written SEO texts (content/seo.json) win over the imported ones
SEO = File.exist?(File.join(ROOT, 'content/seo.json')) ? JSON.parse(File.read(File.join(ROOT, 'content/seo.json'))).reject { |k, _| k.start_with?('_') && k != '_home' } : {}
SEO.each do |slug, o|
  DESC[slug] = o['description'] unless o['description'].to_s.empty?
  PAGES[slug]['title'] = o['h1'] if PAGES[slug] && !o['h1'].to_s.empty?
end
def seo_title(slug, fallback) SEO.dig(slug, 'title').to_s.empty? ? fallback : SEO[slug]['title'] end
def desc_for(p) DESC[p['slug']] end
SPECIAL = %w[_home aboutus support contacts gallery blog products].freeze
EXTRA_AUTOMATICS = %w[st45 st45i st45r st45nhk 45r magneticdeluxe magneticdeluxe15 meteosol2 shake singlechannelblock selvesepluss].freeze

def h(s) CGI.escapeHTML(s.to_s) end
# where the site is served right now (GitHub gives it in the workflow); canonical/og links use it
# (on the real domain always the exact https://www address, whatever GitHub reports)
ON_DOMAIN = ENV['SITE_URL'].to_s.empty? || ENV['SITE_URL'].include?(SITE['domain'].sub(%r{\Ahttps?://(www\.)?}, ''))
SITE_URL = (ON_DOMAIN ? SITE['domain'] : ENV['SITE_URL']).sub(%r{/\z}, '')
# index only on the real domain: a temporary *.github.io copy must not compete with it in Google
INDEX = ON_DOMAIN
# GitHub Pages serves folders as /page/ — link there directly, no redirect
def slash(path)
  pth, frag = path.split('#', 2)
  pth += '/' unless pth.end_with?('/') || File.basename(pth).include?('.')
  frag ? "#{pth}##{frag}" : pth
end
def url(path) "#{BASE}#{slash(path)}" end
def abs(path) SITE_URL + slash(path).split('/', -1).map { |x| CGI.escape(x).gsub('+', '%20') }.join('/') end
def asset(path) "#{BASE}/assets/#{path}" end

# ---------- data relations ----------
CATS = SITE['categories']
CAT_BY = CATS.map { |c| [c['slug'], c] }.to_h
PARENT = {}
PAGES.each_value do |p|
  next unless p['kind'] == 'category' && !SPECIAL.include?(p['slug'])
  p['blocks'].each { |b| next unless b['type'] == 'cards'; b['items'].each { |c| PARENT[c['href'].sub(%r{\A/}, '')] ||= p['slug'] } }
end
EXTRA_AUTOMATICS.each { |s| PARENT[s] ||= 'automatics' if PAGES[s] }
# subcategories (kind "subcategory", slug like "markiza/terrace"): a model listed in one gets it in its breadcrumbs
SUBCATS = PAGES.values.select { |p| p['kind'] == 'subcategory' }
SUBCAT = {}
SUBCATS.each { |p| p['blocks'].each { |b| next unless b['type'] == 'cards'; b['items'].each { |c| SUBCAT[c['href'].sub(%r{\A/}, '')] ||= p['slug'] } } }
POSTS = PAGES.values.select { |p| p['slug'].start_with?('post__') }
POST_ORDER = ['shcho-take-markiza', 'bioklimatychna-chy-tentova-pergola', 'pergola-chy-altanka', 'markiza-chy-pergola', 'vertykalni-markizy']
POSTS.sort_by! { |p| POST_ORDER.index { |k| p['slug'].include?(k) } || 9 }
def post_path(p) "/post/#{p['slug'].sub('post__', '')}" end
def card_title(slug)
  p = PAGES[slug] or return slug
  (p['subtitle'] && p['subtitle'].length < 40) ? p['subtitle'] : p['title']
end
def first_image(p)
  return p['hero']['img'] if p['hero']
  p['blocks'].each { |b| return b['items'][0]['img'] if b['type'] == 'images' && b['items'][0] }
  nil
end

# ---------- image helpers ----------
# Product pictures on a white background: shown whole in cards and sliders instead of being cropped
CUTOUT = %w[
  471ee207b7e447 e83a14dc81494b 24f0026b09694b 9059e3e1f2ca4f 9494e283e7ec4f 445212d183b441 e89d4d74ff794c
  cec9f9a90be345 4a29a768b22243 cc1d31c4eb274f dc5c4350eb304e dcc538d56b224e 292daf68c64043 6f7122c75f1949
  b3b0a1f05a4a48 eb989ca0d2804b b630c8c06a3348 35f90470ac5542 2a7517b7c1c542 f9729784e65743 b3961d33ed2444
  add5d7344aff47 c207debf752b42 0f4b6f8c8b9b49 52107b6dfe6846 a96c52d080ac43 659c3fcd880e41
  b1c4791fb0a542 efa4367fb16844 f85a8d206f5f43 fe11730ee4d545 f03b59a6d2be48 f9670f6d77664b 473232450fe940
  aae6809295ca45 b17cca2a67e049 1dbb9486530944 2c54954318204b bd496a0ac59f47 b2a6817308284b
  73a3b663d14f40 00dd39a7bcee4c 26c36e2cca5545 fc83b1f5c4d047 328d2dea43114e 93c31623ab3b49
].freeze
def pic(id, alt: '', sizes: '100vw', cls: nil, eager: false, attrs: '')
  info = IMGS[id] or (id ? abort("Немає фото #{id} у content/images.json") : (return ''))
  n = info['name']; w = info['w']; hh = info['h']
  small_w = [w, 800].min
  srcset = w > 800 ? "#{asset("#{info['dir'] || 'img'}/#{n}-800.avif")} #{small_w}w, #{asset("#{info['dir'] || 'img'}/#{n}-1600.avif")} #{w}w" : "#{asset("#{info['dir'] || 'img'}/#{n}-800.avif")} #{small_w}w"
  srcset += ", #{asset("#{info['dir'] || 'img'}/#{n}-2560.avif")} #{info['xl']}w" if info['xl']
  cls = [cls, 'cut'].compact.join(' ') if CUTOUT.include?(n)
  load = eager ? 'fetchpriority="high"' : 'loading="lazy"'
  %(<picture#{cls ? %( class="#{cls}") : ''}><source type="image/avif" srcset="#{srcset}" sizes="#{sizes}"><img src="#{asset("#{info['dir'] || 'img'}/#{n}-800.#{info['ext'] || 'webp'}")}" width="#{w}" height="#{hh}" alt="#{h(alt)}" #{load} decoding="async"#{attrs}></picture>)
end
def preload(id, sizes = '100vw')
  info = IMGS[id] or return ''
  n = info['name']
  set = info['w'] > 800 ? "#{asset("#{info['dir'] || 'img'}/#{n}-800.avif")} 800w, #{asset("#{info['dir'] || 'img'}/#{n}-1600.avif")} #{info['w']}w" : "#{asset("#{info['dir'] || 'img'}/#{n}-800.avif")} #{info['w']}w"
  set += ", #{asset("#{info['dir'] || 'img'}/#{n}-2560.avif")} #{info['xl']}w" if info['xl']
  %(<link rel="preload" as="image" type="image/avif" imagesrcset="#{set}" imagesizes="#{sizes}" fetchpriority="high">)
end

# ---------- icons ----------
ICON = {
  tg: '<svg class="tg-ic" viewBox="0 0 24 24" aria-hidden="true"><path fill="currentColor" d="M21.9 4.3 18.7 19.5c-.2 1-.9 1.3-1.7.8l-4.8-3.5-2.3 2.2c-.3.3-.5.5-1 .5l.3-4.9 8.9-8c.4-.3-.1-.5-.6-.2L6.5 13.3 1.8 11.8c-1-.3-1-1 .2-1.5L20.6 3.2c.9-.3 1.6.2 1.3 1.1z"/></svg>',
  phone: '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 15.9v3a2 2 0 0 1-2.2 2 19.8 19.8 0 0 1-8.6-3.1 19.5 19.5 0 0 1-6-6A19.8 19.8 0 0 1 1.1 3.2 2 2 0 0 1 3.1 1h3a2 2 0 0 1 2 1.7c.1 1 .4 1.9.7 2.8a2 2 0 0 1-.5 2.1L7 8.9a16 16 0 0 0 6 6l1.3-1.3a2 2 0 0 1 2.1-.4c.9.3 1.8.6 2.8.7a2 2 0 0 1 1.7 2z"/></svg>',
  pin: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M20 10c0 6-8 12-8 12S4 16 4 10a8 8 0 0 1 16 0z"/><circle cx="12" cy="10" r="3"/></svg>',
  mail: '<svg viewBox="0 0 24 24" width="18" height="18" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><rect x="2" y="4" width="20" height="16" rx="2"/><path d="m22 7-10 6L2 7"/></svg>',
  mark: '<svg class="mark" viewBox="-4 -4 108 108" aria-hidden="true"><g fill="currentColor" stroke="currentColor" stroke-width="5" stroke-linejoin="round"><polygon points="2,50 19,33 19,67"/><polygon points="33,19 50,2 70,22 33,59"/><polygon points="80,30 98,48 78,68 60,50"/><polygon points="52,60 69,77 51,95 34,78"/></g></svg>',
  google: '<svg class="g-logo" viewBox="0 0 48 48" aria-hidden="true"><path fill="#FFC107" d="M43.6 20.1H42V20H24v8h11.3C33.7 32.7 29.2 36 24 36c-6.6 0-12-5.4-12-12s5.4-12 12-12c3.1 0 5.8 1.2 7.9 3.1l5.7-5.7C34 6.1 29.3 4 24 4 13 4 4 13 4 24s9 20 20 20 20-9 20-20c0-1.3-.1-2.6-.4-3.9z"/><path fill="#FF3D00" d="m6.3 14.7 6.6 4.8C14.7 15.1 19 12 24 12c3.1 0 5.8 1.2 7.9 3.1l5.7-5.7C34 6.1 29.3 4 24 4 16.3 4 9.7 8.3 6.3 14.7z"/><path fill="#4CAF50" d="M24 44c5.2 0 9.9-2 13.4-5.2l-6.2-5.2A11.9 11.9 0 0 1 24 36c-5.2 0-9.6-3.3-11.3-7.9l-6.5 5C9.5 39.6 16.2 44 24 44z"/><path fill="#1976D2" d="M43.6 20.1H42V20H24v8h11.3a12 12 0 0 1-4.1 5.6l6.2 5.2C37 39.2 44 34 44 24c0-1.3-.1-2.6-.4-3.9z"/></svg>',
  chat: '<svg viewBox="0 0 24 24" width="20" height="20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg>'
}.freeze
def tg_href() SITE['telegram'].to_s.empty? ? '#telegram' : SITE['telegram'] end
def tg_attrs() SITE['telegram'].to_s.empty? ? 'data-tg' : 'target="_blank" rel="noopener"' end

# ---------- layout ----------
def logo_html(cls = 'logo')
  %(<a href="#{url('/')}" class="#{cls}" aria-label="Маркіза ІФ — на головну">#{ICON[:mark]}<span class="wm"><b>МАРКІЗА<br> IF</b><small>Ваш захист від сонця</small></span></a>)
end

# Google Analytics 4: set "ga4": "G-XXXXXXX" in content/site.json; only on the real domain
def ga4_html
  id = SITE['ga4'].to_s
  return '' if id.empty? || !INDEX
  %(<script async src="https://www.googletagmanager.com/gtag/js?id=#{id}"></script><script>window.dataLayer=window.dataLayer||[];function gtag(){dataLayer.push(arguments)}gtag('js',new Date());gtag('config','#{id}');</script>)
end

def head(title:, desc:, path:, image: nil, preload_html: '', jsonld: nil, noindex: false)
  full_title = title.include?('Маркіза ІФ') || title.size > 52 ? title : "#{title} | Маркіза ІФ"
  image = SITE['home']['hero'] unless image && IMGS[image]
  og_img = "#{SITE_URL}/assets/img/#{IMGS[image]['name']}-800.webp"
  <<~HTML
    <!DOCTYPE html>
    <html lang="uk">
    <head>
    <meta charset="UTF-8">
    <meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
    <title>#{h(full_title)}</title>
    <meta name="description" content="#{h(desc)}">
    #{noindex || !INDEX ? '<meta name="robots" content="noindex">' : ''}#{noindex ? '' : %(<link rel="canonical" href="#{abs(path)}"><meta property="og:url" content="#{abs(path)}">)}
    <meta property="og:type" content="website"><meta property="og:locale" content="uk_UA"><meta property="og:site_name" content="Маркіза ІФ">
    <meta property="og:title" content="#{h(full_title)}"><meta property="og:description" content="#{h(desc)}"><meta property="og:image" content="#{og_img}"><meta name="twitter:card" content="summary_large_image">
    <meta name="theme-color" content="#202a52">
    <link rel="icon" href="#{asset('favicon.svg')}" type="image/svg+xml">
    <link rel="preload" href="#{asset('fonts/manrope-cyrillic.woff2')}" as="font" type="font/woff2" crossorigin>
    #{preload_html}
    <link rel="stylesheet" href="#{asset("css/style.css?v=#{VERSION}")}">
    <script src="#{asset("js/main.js?v=#{VERSION}")}" defer></script>
    #{jsonld ? %(<script type="application/ld+json">#{JSON.generate(jsonld)}</script>) : ''}
    #{ga4_html}
    </head>
  HTML
end

def header(active: nil, light: false)
  nav = SITE['nav'].map { |label, path| %(<a href="#{url(path)}"#{active == path ? ' class="active" aria-current="page"' : ''}>#{label}</a>) }.join
  <<~HTML
    <body>
    <header class="header#{light ? ' light' : ''}" id="header">
      <div class="wrap">
        #{logo_html}
        <nav class="nav" id="nav" aria-label="Головне меню">#{nav}
          <div class="nav-extra">
            <a class="btn btn-accent" href="#{url('/contacts')}#form">Безкоштовний замір</a>
            <div class="nav-msg"><a class="btn btn-line" href="tel:#{SITE['phone']}">#{ICON[:phone]} Подзвонити</a><a class="btn btn-line" #{tg_attrs} href="#{tg_href}">Telegram</a><a class="btn btn-line" href="#{SITE['viber']}">Viber</a></div>
            <p class="nav-addr">#{SITE['address']}</p>
          </div>
        </nav>
        <div class="header-cta">
          <a class="phone" href="tel:#{SITE['phone']}">#{SITE['phone_short']}</a>
          <a class="btn btn-accent" href="#contacts">Розрахувати вартість</a>
          <a class="h-call" href="tel:#{SITE['phone']}" aria-label="Зателефонувати">#{ICON[:phone]}</a>
          <button class="burger" id="burger" aria-label="Меню" aria-expanded="false" aria-controls="nav"><span></span><span></span><span></span></button>
        </div>
      </div>
    </header>
    <main>
  HTML
end

def cta_section(title: 'Розрахуємо вартість вашого проєкту', interest: nil)
  opts = ['Що вас цікавить?'] + CATS.map { |c| c['title'] } + ['Інше']
  <<~HTML
    <section class="cta" id="contacts">
      <div class="wrap">
        <div class="cta-box rv">
          #{pic(SITE['home']['cta_bg'], sizes: '100vw', cls: 'cta-bg')}
          <div>
            <span class="eyebrow" style="color:#ffb77a">Професійні консультації</span>
            <h2>#{h(title)}</h2>
            <p>Залиште заявку — консультант зв'яжеться з вами, допоможе обрати систему та запропонує безкоштовний замір.</p>
            <a class="btn btn-tg" #{tg_attrs} href="#{tg_href}" style="margin-top:26px">#{ICON[:tg]} Швидше — у Telegram</a>
            <p class="fast" style="margin:12px 0 0"><i class="dot"></i> Відповідаємо протягом <b>15 хвилин</b></p>
            <ul class="c-list"><li>#{ICON[:pin]}#{SITE['address']}</li><li>#{ICON[:phone]}<a href="tel:#{SITE['phone']}">#{SITE['phone_display']}</a></li><li>#{ICON[:mail]}<a href="mailto:#{SITE['email']}">#{SITE['email']}</a></li></ul>
          </div>
          <form class="form" id="form" data-lead>
            <div class="row"><input name="name" autocomplete="given-name" placeholder="Ім'я" aria-label="Ім'я"><input name="phone" type="tel" inputmode="tel" autocomplete="tel" placeholder="Телефон*" aria-label="Телефон" required></div>
            <input class="hp" name="website" tabindex="-1" autocomplete="off" aria-hidden="true">
            <select class="opt" name="interest" aria-label="Що вас цікавить">#{opts.map { |o| %(<option#{o == interest ? ' selected' : ''}>#{h(o)}</option>) }.join}</select>
            <textarea class="opt" name="message" rows="3" placeholder="Повідомлення" aria-label="Повідомлення"></textarea>
            <fieldset class="chips"><legend>Як зручніше зв’язатися?</legend><label><input type="radio" name="via" value="Дзвінок" checked><span>Дзвінок</span></label><label><input type="radio" name="via" value="Viber"><span>Viber</span></label><label><input type="radio" name="via" value="Telegram"><span>Telegram</span></label></fieldset>
            <button class="btn btn-accent">Надіслати заявку</button>
            <small>Передзвонимо протягом 15 хвилин у робочий час</small>
          </form>
        </div>
      </div>
    </section>
  HTML
end

def footer
  prod = (CATS.map { |c| [c['title'], "/#{c['slug']}"] }).map { |t, pth| %(<li><a href="#{url(pth)}">#{h(t)}</a></li>) }.join +
         [['ZIP-системи', '/zip'], ['Для кафе й ресторанів', '/horeca'], ['Вартість', '/cost']].select { |_, pth| PAGES[pth[1..]] }.map { |t, pth| %(<li><a href="#{url(pth)}">#{h(t)}</a></li>) }.join
  comp = SITE['nav'][1..-1].reject { |_, p| p == '/products' }.map { |l, p| %(<li><a href="#{url(p)}">#{l}</a></li>) }.join
  s = SITE['socials']
  <<~HTML
    </main>
    <footer>
      <div class="wrap">
        <div class="foot">
          <div>
            #{logo_html}
            <p>Маркізи, перголи, парасолі, безрамне скління та системи сонцезахисту в Івано-Франківську.</p>
            <div class="socials">
              <a href="#{s['instagram']}" aria-label="Instagram" target="_blank" rel="noopener"><svg width="18" height="18" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="2" width="14" height="14" rx="4"/><circle cx="9" cy="9" r="3.2"/></svg></a>
              <a href="#{s['tiktok']}" aria-label="TikTok" target="_blank" rel="noopener"><svg width="18" height="18" fill="currentColor"><path d="M12.6 2h-2.5v9.9a2.2 2.2 0 1 1-1.6-2.1V7.2a4.7 4.7 0 1 0 4.1 4.7V7a5.6 5.6 0 0 0 3.3 1.1V5.6A3.3 3.3 0 0 1 12.6 2z"/></svg></a>
            </div>
          </div>
          <div><h4>Продукти</h4><ul>#{prod}</ul></div>
          <div><h4>Компанія</h4><ul>#{comp}</ul></div>
          <div><h4>Контакти</h4><ul><li>#{SITE['address'].sub('м. ', '').sub(', вул.', ',<br>вул.')}</li><li><a href="tel:#{SITE['phone']}">#{SITE['phone_display']}</a></li><li><a href="mailto:#{SITE['email']}">#{SITE['email']}</a></li></ul></div>
        </div>
        <div class="copy"><span>© #{Time.now.year} Маркіза ІФ. Усі права захищені.</span><span>Івано-Франківськ · Україна</span></div>
      </div>
    </footer>
    <div class="fab-group">
      <a class="fab-tg" #{tg_attrs} href="#{tg_href}">#{ICON[:tg]}<span><b>Написати в Telegram</b><small><i class="dot"></i>Відповідаємо за 15 хвилин</small></span></a>
      <a class="fab" href="tel:#{SITE['phone']}" aria-label="Зателефонувати">#{ICON[:phone]}</a>
    </div>
    <nav class="mbar" id="mbar" aria-label="Швидкий зв’язок">
      <a class="mbar-call" href="tel:#{SITE['phone']}">#{ICON[:phone]} Подзвонити</a>
      <a class="mbar-msg" #{tg_attrs} href="#{tg_href}">#{ICON[:tg]} Telegram</a>
    </nav>
    <script>window.SITE_CFG=#{JSON.generate({ telegram: SITE['telegram'], email: SITE['email'], formEndpoint: SITE['form_endpoint'].to_s })}</script>
    </body>
    </html>
  HTML
end

# ---------- blocks ----------
def cat_card(c, cls = '')
  %(<a class="cat rv #{cls}" href="#{url("/#{c['slug']}")}">#{pic(c['img'], alt: c['title'], sizes: '(max-width:600px) 100vw, 50vw')}<div class="cat-body"><div><h3>#{h(c['title'])}</h3><p>#{h(c['desc'])}</p></div><span class="go">→</span></div></a>)
end

def model_card(href, img, title, alt = '')
  slug = href.sub(%r{\A/}, '')
  t = title.to_s.empty? ? card_title(slug) : title
  %(<a class="mcard rv" href="#{url(href)}"><div class="mcard-img">#{pic(img, alt: alt.to_s.empty? ? t : alt, sizes: '(max-width:600px) 50vw, 300px')}</div><div class="mcard-body"><h3>#{h(t)}</h3><span>Детальніше <span class="arrow">→</span></span></div></a>)
end

# escaped text with inner-site links written as [words](/path)
LINK_RE = %r{\[([^\]]+)\]\((/[^)\s]*)\)}
def rich(s) h(s).gsub(LINK_RE) { %(<a href="#{url($2)}">#{$1}</a>) }.gsub(/\*\*(.+?)\*\*/, '<b>\\1</b>').gsub(/(?<![*\w])\*([^*]+)\*(?![*\w])/, '<em>\\1</em>') end
def plain(s) s.to_s.gsub(LINK_RE, '\1').gsub(/\*\*?([^*]+)\*\*?/, '\1') end

def render_blocks(blocks, skip_images: false)
  out = []
  blocks.each_with_index do |b, i|
    case b['type']
    when 'heading' then out << %(<h2 class="b-h rv">#{h(b['text'])}</h2>)
    when 'subheading' then out << %(<h3 class="b-sh rv">#{h(b['text'])}</h3>)
    when 'text'
      out << %(<div class="prose rv">#{b['paras'].map { |p| %(<p>#{rich(p)}</p>) }.join}</div>)
    when 'table'
      head = b['head'].map { |c| %(<th scope="col">#{h(c)}</th>) }.join
      rows = b['rows'].map { |r| %(<tr>#{r.each_with_index.map { |c, j| j.zero? ? %(<th scope="row">#{h(c)}</th>) : %(<td>#{h(c)}</td>) }.join}</tr>) }.join
      out << %(<div class="b-table rv"><table><thead><tr>#{head}</tr></thead><tbody>#{rows}</tbody></table></div>)
    when 'videos'
      vids = b['from'].flat_map { |s| WORKS.dig(s, 'videos') || [] }
      out << work_videos(vids) unless vids.empty?
    when 'steps'
      out << %(<ol class="steps-list prose rv">#{b['items'].map { |li| %(<li>#{rich(li)}</li>) }.join}</ol>)
    when 'list'
      out << %(<ul class="checks prose rv">#{b['items'].map { |li| %(<li><span>#{rich(li)}</span></li>) }.join}</ul>)
    when 'checks'
      out << %(<ul class="checks checks-grid rv">#{b['items'].map { |li| %(<li>#{h(li)}</li>) }.join}</ul>)
    when 'faq'
      out << %(<div class="faq rv">#{b['items'].map { |f| %(<details><summary>#{h(f['q'])}</summary><p>#{rich(f['a'])}</p></details>) }.join}</div>)
      faq_ld = { '@context' => 'https://schema.org', '@type' => 'FAQPage', 'mainEntity' => b['items'].map { |f| { '@type' => 'Question', 'name' => f['q'], 'acceptedAnswer' => { '@type' => 'Answer', 'text' => plain(f['a']) } } } }
      out << %(<script type="application/ld+json">#{JSON.generate(faq_ld)}</script>)
    when 'images', 'works'
      next if skip_images
      # 'works': real-object photos from content/works.json, as [[model slug, how many], ...]
      src = b['type'] == 'works' ? b['from'].flat_map { |s, n| (WORKS.dig(s, 'photos') || []).first(n || 99) } : b['items']
      items = src.uniq { |x| x['img'] }
      cls = items.size == 1 ? 'one' : items.size == 2 ? 'two' : 'many'
      out << %(<div class="b-gal #{cls} rv" data-lightbox>#{items.map { |x| pic(x['img'], alt: x['alt'], sizes: items.size == 1 ? '(max-width:1200px) 100vw, 1200px' : '(max-width:600px) 100vw, 50vw') }.join}</div>)
    when 'cards'
      out << %(<div class="mcards">#{b['items'].map { |c| model_card(c['href'], c['img'], c['title'], c['alt']) }.join}</div>)
    when 'tiles'
      out << %(<div class="tiles">#{b['items'].map { |t| %(<div class="tile rv">#{pic(t['img'], alt: t['alt'], sizes: '200px')}<h3>#{h(t['title'])}</h3></div>) }.join}</div>)
    end
  end
  out.join("\n")
end

def crumbs(items)
ld = { '@context' => 'https://schema.org', '@type' => 'BreadcrumbList', 'itemListElement' => items.each_with_index.map { |(l, p), i| e = { '@type' => 'ListItem', 'position' => i + 1, 'name' => l }; e['item'] = abs(p) if p; e } }
%(<nav class="crumbs" aria-label="Навігація">) + items.map { |l, p| p ? %(<a href="#{url(p)}">#{h(l)}</a>) : %(<span aria-current="page">#{h(l)}</span>) }.join(' / ') + '</nav>' +
  %(<script type="application/ld+json">#{JSON.generate(ld)}</script>)
end

def write(path, html)
  file = path == '/' ? File.join(OUT, 'index.html') : path.end_with?('.html') ? File.join(OUT, path) : File.join(OUT, path, 'index.html')
  FileUtils.mkdir_p(File.dirname(file))
  # light minify: drop indentation and blank lines, keep pre-formatted text untouched (none used)
  html = html.gsub(/^\s+/, '').gsub(/\n{2,}/, "\n")
  File.write(file, html)
  $written << path
end

# ---------- page templates ----------
def page_category(p)
  slug = p['slug']; cat = CAT_BY[slug]
  title = cat ? cat['title'] : p['title']
  blocks = JSON.parse(JSON.generate(p['blocks']))
  # move intro text (before first heading) to the hero
  intro = []
  intro << blocks.shift while blocks.first && %w[text subheading list].include?(blocks.first['type'])
  lead = intro.find { |b| b['type'] == 'text' }
  lead_p = lead ? lead['paras'].first : nil
  lead['paras'] = lead['paras'][1..-1] if lead
  intro.reject! { |b| b['type'] == 'text' && b['paras'].empty? }
  # extra automatics devices not linked from the old page
  if slug == 'automatics'
    extra = EXTRA_AUTOMATICS.select { |s| PAGES[s] && PAGES[s]['hero'] }
    blocks << { 'type' => 'heading', 'text' => 'Мотори та датчики' }
    blocks << { 'type' => 'cards', 'items' => extra.map { |s| { 'href' => "/#{s}", 'img' => PAGES[s]['hero']['img'], 'title' => card_title(s) } } }
  end
  sections = blocks.each_with_index.select { |b, i| b['type'] == 'heading' && blocks[i + 1] && (blocks[i + 1]['type'] == 'cards' || (blocks[i + 2] && blocks[i + 2]['type'] == 'cards')) }
  chips = sections.size >= 2 ? %(<div class="chipnav">#{sections.map { |b, i| %(<a href="#s#{i}">#{h(b['text'])}</a>) }.join}</div>) : ''
  sections.each { |b, i| b['anchor'] = "s#{i}" }
  body = render_blocks(blocks).gsub(/<h2 class="b-h rv">/) { '<h2 class="b-h rv">' }
  # add anchors
  blocks_html = blocks.map.with_index do |b, i|
    html = render_blocks([b])
    b['anchor'] ? html.sub('<h2 class="b-h rv">', %(<h2 class="b-h rv" id="#{b['anchor']}">)) : html
  end.join("\n")
  others = CATS.reject { |c| c['slug'] == slug }.first(3)
  hero = p['hero'] ? p['hero']['img'] : cat && cat['img']
  html = head(title: seo_title(slug, "#{title} в Івано-Франківську"), desc: desc_for(p), path: "/#{slug}", image: hero, preload_html: preload(hero)) +
    header(active: '/products') + <<~HTML
      <section class="c-hero">
        #{pic(hero, alt: p['hero'] ? p['hero']['alt'] : title, cls: 'c-hero-bg', eager: true)}
        <div class="wrap">
          #{crumbs([['Головна', '/'], ['Продукти', '/products'], [title, nil]])}
          <h1>#{h(p['title'])}</h1>
          #{p['subtitle'] ? %(<p class="c-sub">#{h(p['subtitle'])}</p>) : ''}
          <div class="hero-actions">
            <a class="btn btn-tg" #{tg_attrs} href="#{tg_href}">#{ICON[:tg]} Консультація в Telegram</a>
            <a class="btn btn-ghost" href="#contacts">Розрахувати вартість</a>
          </div>
          <p class="fast"><i class="dot"></i> Відповідаємо протягом <b>15 хвилин</b></p>
        </div>
      </section>
      <section class="c-intro">
        <div class="wrap">
          #{lead_p ? %(<p class="c-lead rv">#{h(lead_p)}</p>) : ''}
          #{render_blocks(intro)}
          #{chips}
        </div>
      </section>
      <section class="c-body">
        <div class="wrap">
          #{blocks_html}
        </div>
      </section>
      <section class="c-more">
        <div class="wrap">
          <div class="section-head rv"><div><span class="eyebrow">Інші продукти</span><h2>Також може зацікавити</h2></div><a class="btn btn-dark" href="#{url('/products')}">Усі продукти <span class="arrow">→</span></a></div>
          <div class="related">#{others.map { |c| cat_card(c) }.join}</div>
        </div>
      </section>
    HTML
  html += cta_section(interest: cat && cat['title']) + footer
  write("/#{slug}", html)
end

# subcategory: hand-written commercial page under a category, e.g. /markiza/terrace/
def page_subcategory(p)
  slug = p['slug']; path = "/#{slug}"
  pcat = CAT_BY[p['parent']]
  hero = p['hero'] ? p['hero']['img'] : pcat && pcat['img']
  models = p['blocks'].select { |b| b['type'] == 'cards' }.flat_map { |b| b['items'] }
  item_ld = { '@context' => 'https://schema.org', '@type' => 'ItemList', 'name' => p['title'],
              'itemListElement' => models.each_with_index.map { |c, i| { '@type' => 'ListItem', 'position' => i + 1, 'name' => c['title'] || card_title(c['href'].sub(%r{\A/}, '')), 'url' => abs(c['href']) } } }
  service_ld = { '@context' => 'https://schema.org', '@type' => 'Service', 'name' => p['crumb'] || p['title'], 'serviceType' => p['crumb'] || p['title'], 'url' => abs(path),
                 'provider' => { '@type' => 'HomeAndConstructionBusiness', 'name' => 'Маркіза ІФ', 'url' => abs('/'), 'telephone' => SITE['phone'],
                                 'address' => { '@type' => 'PostalAddress', 'streetAddress' => 'вул. Галицька 34б, офіс 402', 'addressLocality' => 'Івано-Франківськ', 'postalCode' => '76019', 'addressCountry' => 'UA' } },
                 'areaServed' => [{ '@type' => 'AdministrativeArea', 'name' => 'Івано-Франківська область' }, { '@type' => 'AdministrativeArea', 'name' => 'Закарпатська область' }] }
  crumb = [['Головна', '/']]
  crumb << ['Продукти', '/products'] unless p['root']
  crumb << [pcat['title'], "/#{p['parent']}"] if pcat
  crumb << [p['crumb'] || p['title'], nil]
  html = head(title: seo_title(slug, p.dig('seo', 'title') || p['title']), desc: desc_for(p), path: path, image: hero, preload_html: preload(hero), jsonld: [(service_ld unless p['root']), (item_ld unless models.empty?)].compact) +
    header(active: '/products') + <<~HTML
      <section class="c-hero">
        #{pic(hero, alt: p['hero'] ? p['hero']['alt'] : p['title'], cls: 'c-hero-bg', eager: true)}
        <div class="wrap">
          #{crumbs(crumb)}
          <h1>#{h(p['title'])}</h1>
          #{p['subtitle'] ? %(<p class="c-sub">#{h(p['subtitle'])}</p>) : ''}
          <div class="hero-actions">
            <a class="btn btn-accent" href="#contacts">Розрахувати вартість</a>
            <a class="btn btn-tg" #{tg_attrs} href="#{tg_href}">#{ICON[:tg]} Telegram</a>
            <a class="btn btn-ghost" href="#{SITE['viber']}">Viber</a>
          </div>
          <p class="fast"><i class="dot"></i> Відповідаємо протягом <b>15 хвилин</b></p>
        </div>
      </section>
      #{p['lead'] ? %(<section class="c-intro"><div class="wrap"><p class="c-lead rv">#{rich(p['lead'])}</p></div></section>) : ''}
      <section class="c-body">
        <div class="wrap">
          #{render_blocks(p['blocks'])}
        </div>
      </section>
    HTML
  html += cta_section(title: p['cta'] || 'Розрахуємо вартість вашого проєкту', interest: pcat && pcat['title']) + footer
  write(path, html)
end

def page_product(p)
  slug = p['slug']; parent = PARENT[slug]; pcat = parent && CAT_BY[parent]
  blocks = JSON.parse(JSON.generate(p['blocks']))
  # slider: hero + every image block
  slides = []
  slides << p['hero'] if p['hero']
  works = WORKS[slug] || { 'photos' => [], 'videos' => [] }
  slides.concat(works['photos'])
  blocks.each { |b| slides.concat(b['items']) if b['type'] == 'images' }
  slides = slides.uniq { |x| x['img'] }.select { |x| IMGS[x['img']] }
  rest = blocks.reject { |b| b['type'] == 'images' }
  lead_block = rest.find { |b| b['type'] == 'text' }
  lead = lead_block ? lead_block['paras'].first(2) : []
  lead_block['paras'] = lead_block['paras'][2..-1] || [] if lead_block
  rest.reject! { |b| b['type'] == 'text' && b['paras'].empty? }
  rest.pop while rest.last && %w[heading subheading].include?(rest.last['type'])
  name = p['title']
  specs = (p['specs'] || []).map do |s|
    %(<div class="spec"><span>#{h(s['label'].sub(/:\z/, ''))}</span><b>#{h(s['value']).gsub("\n", '<br>')}</b></div>)
  end.join
  siblings = []
  if parent
    PAGES[parent]['blocks'].each { |b| siblings.concat(b['items']) if b['type'] == 'cards' }
    siblings += EXTRA_AUTOMATICS.select { |s| PAGES[s] && PAGES[s]['hero'] }.map { |s| { 'href' => "/#{s}", 'img' => PAGES[s]['hero']['img'], 'title' => nil } } if parent == 'automatics'
    siblings = siblings.uniq { |c| c['href'] }.reject { |c| c['href'] == "/#{slug}" }.first(8)
  end
  thumbs = slides.size > 1 ? %(<div class="thumbs">#{slides.first(8).each_with_index.map { |s, i| %(<button#{i.zero? ? ' class="on"' : ''} aria-label="Фото #{i + 1}">#{pic(s['img'], alt: '', sizes: '120px')}</button>) }.join}</div>) : ''
  crumb = [['Головна', '/'], ['Продукти', '/products']]
  sub = SUBCAT[slug] && PAGES[SUBCAT[slug]]
  crumb << [pcat['title'], "/#{parent}"] if pcat && !(sub && sub['parent'].nil?)
  crumb << [sub['crumb'] || sub['title'], "/#{sub['slug']}"] if sub
  crumb << [name, nil]
  desc = desc_for(p)
  hero_img = slides.first && slides.first['img']
  html = head(title: seo_title(slug, name), desc: desc, path: "/#{slug}", image: hero_img, preload_html: hero_img ? preload(hero_img, '(max-width:1000px) 100vw, 640px') : '') +
    header(active: '/products', light: true) + <<~HTML
      <section class="p-hero">
        <div class="wrap">
          #{crumbs(crumb)}
          <div class="p-grid">
            <div>
              <div class="p-main" id="pslides" data-dots data-lightbox>#{slides.each_with_index.map { |s, i| pic(s['img'], alt: s['alt'].to_s.empty? ? name : s['alt'], sizes: '(max-width:1000px) 100vw, 640px', eager: i.zero?) }.join}</div>
              #{thumbs}
            </div>
            <div class="p-info">
              <span class="eyebrow">#{h(pcat ? pcat['title'] : 'Маркіза ІФ')}</span>
              <h1>#{h(name)}</h1>
              #{lead.map { |l| %(<p class="lead">#{h(l)}</p>) }.join}
              #{specs.empty? ? '' : %(<div class="specs">#{specs}</div>)}
              <div class="p-actions">
                <a class="btn btn-accent" href="#contacts">Дізнатись вартість <span class="arrow">→</span></a>
                <a class="btn btn-tg p-tg" #{tg_attrs} href="#{tg_href}">#{ICON[:tg]} Запитати в Telegram</a>
              </div>
              <p class="fast dark"><i class="dot"></i> Консультант відповість протягом <b>15 хвилин</b></p>
            </div>
          </div>
        </div>
      </section>
      #{works['videos'].empty? ? '' : %(<section class="w-videos"><div class="wrap"><div class="section-head rv"><div><span class="eyebrow">Наші роботи</span><h2>Відео з об’єктів</h2></div></div>#{work_videos(works['videos'])}</div></section>)}
      #{rest.empty? ? '' : %(<section class="c-body p-more"><div class="wrap"><span class="eyebrow rv">Про модель</span>#{render_blocks(rest)}</div></section>)}
      #{CAT_BY[slug] ? %(<section class="c-more"><div class="wrap"><div class="section-head rv"><div><span class="eyebrow">Інші продукти</span><h2>Також може зацікавити</h2></div><a class="btn btn-dark" href="#{url('/products')}">Усі продукти <span class="arrow">→</span></a></div><div class="related">#{CATS.reject { |c| c['slug'] == slug }.first(3).map { |c| cat_card(c) }.join}</div></div></section>) : ''}
      #{siblings.empty? ? '' : %(<section class="c-more"><div class="wrap"><div class="section-head rv"><div><span class="eyebrow">Схожі продукти</span><h2>#{h(pcat ? "Інші моделі: #{pcat['title'].downcase}" : 'Інші моделі')}</h2></div><a class="btn btn-dark" href="#{url("/#{parent}")}">Усі моделі <span class="arrow">→</span></a></div><div class="mcards scroll">#{siblings.map { |c| model_card(c['href'], c['img'], c['title'], c['alt']) }.join}</div></div></section>)}
    HTML
  html += cta_section(title: "Розрахуємо вартість: #{name}", interest: pcat && pcat['title']) + footer
  write("/#{slug}", html)
end

def work_videos(list)
  cards = list.map do |v|
    <<~HTML
      <div class="prod-video rv"><button type="button" data-video="#{asset("video/#{v['src']}.mp4")}" data-muted aria-label="Дивитися відео: #{h(v['title'])}">
        <picture><source type="image/avif" srcset="#{asset("video/#{v['src']}.avif")}"><img src="#{asset("video/#{v['src']}.jpg")}" width="#{v['w']}" height="#{v['h']}" alt="#{h(v['title'])}" loading="lazy" decoding="async"></picture>
        <span class="prod-play"><svg width="26" height="26" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M7 4.5v15l13-7.5z"/></svg></span>
        <span class="prod-cap"><b>#{h(v['title'])}</b>#{h(v['time'])}</span>
      </button></div>
    HTML
  end
  %(<div class="w-row">#{cards.join}</div>)
end

def social_section
  s = SITE['socials']
  <<~HTML
    <div class="soc rv">
      <div><h2>Більше робіт у TikTok та Instagram</h2><p>Там ви можете дізнатися більше про наші вироби й побачити приклади готових робіт.</p></div>
      <div class="soc-links">
        <a class="btn btn-accent" href="#{s['tiktok']}" target="_blank" rel="noopener"><svg viewBox="0 0 18 18" width="22" height="22" aria-hidden="true" fill="currentColor"><path d="M12.6 2h-2.5v9.9a2.2 2.2 0 1 1-1.6-2.1V7.2a4.7 4.7 0 1 0 4.1 4.7V7a5.6 5.6 0 0 0 3.3 1.1V5.6A3.3 3.3 0 0 1 12.6 2z"/></svg> TikTok</a>
        <a class="btn btn-ghost" href="#{s['instagram']}" target="_blank" rel="noopener"><svg viewBox="0 0 18 18" width="22" height="22" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="2" width="14" height="14" rx="4"/><circle cx="9" cy="9" r="3.2"/></svg> Instagram</a>
      </div>
    </div>
  HTML
end

def simple_hero(title, sub = nil, crumb = nil)
  <<~HTML
    <section class="s-hero">
      <div class="wrap">
        #{crumbs(crumb || [['Головна', '/'], [title, nil]])}
        <h1>#{h(title)}</h1>
        #{sub ? %(<p class="lead">#{h(sub)}</p>) : ''}
      </div>
    </section>
  HTML
end

def reviews_section
  r = SITE['reviews']
  place = SITE['google_place_id']
  <<~HTML
    <section class="reviews" id="reviews">
      <div class="wrap">
        <div class="rev-head rv">
          <div><span class="eyebrow">Відгуки клієнтів</span><h2 style="margin-top:14px">Нам довіряють — і пишуть про це в Google</h2></div>
          <a class="g-score" href="#{SITE['maps_url']}" target="_blank" rel="noopener">#{ICON[:google]}<div><div class="g-num">#{r['rating']} <span class="stars">★★★★★</span></div><div class="g-sub">#{r['count']} відгуків у Google</div></div></a>
        </div>
        <div class="rev-track rv">
          #{r['items'].map { |x| %(<article class="rev"><div class="rev-top"><div class="ava">#{h(x['name'][0])}</div><div><b>#{h(x['name'])}</b><small>#{h(x['when'])}</small></div></div><div class="stars">★★★★★</div><p>#{h(x['text'])}</p></article>) }.join}
        </div>
        <div class="rev-actions rv">
          <a class="btn btn-dark" href="#{SITE['maps_url']}" target="_blank" rel="noopener">Усі відгуки в Google <span class="arrow">→</span></a>
          <a class="btn btn-line" href="https://search.google.com/local/writereview?placeid=#{place}" target="_blank" rel="noopener">Залишити відгук</a>
        </div>
      </div>
    </section>
  HTML
end

def features_section
  <<~HTML
    <section class="features" id="about">
      <div class="wrap feat-grid">
        <div class="feat-img rv">
          #{pic(SITE['home']['about_img'], alt: 'Пергола для двору', sizes: '(max-width:1000px) 100vw, 600px')}
          <div class="feat-badge"><b>3–10</b><span>років гарантії на маркізи,<br>перголи та автоматику</span></div>
        </div>
        <div class="rv">
          <span class="eyebrow">Чому Маркіза ІФ</span>
          <h2 style="margin:14px 0 18px">Якісні, прості й безпечні рішення під ваші потреби</h2>
          <p class="lead">Ми віримо у високу якість і індивідуальний підхід — від першої консультації до монтажу та сервісу.</p>
          <div class="feat-list">
            <div><div class="ic"><svg width="24" height="24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 2v20M17 6H9.5a3.5 3.5 0 0 0 0 7h5a3.5 3.5 0 0 1 0 7H6"/></svg></div><h3>Доступні ціни</h3><p>Ексклюзивні партнерські умови дають кращу ціну на ринку.</p></div>
            <div><div class="ic"><svg width="24" height="24" fill="none" stroke="currentColor" stroke-width="2"><path d="M12 22s8-4 8-10V5l-8-3-8 3v7c0 6 8 10 8 10z"/><path d="m9 12 2 2 4-4"/></svg></div><h3>Гарантія</h3><p>Від 3 до 10 років на маркізи, перголи та автоматику.</p></div>
            <div><div class="ic"><svg width="24" height="24" fill="none" stroke="currentColor" stroke-width="2"><path d="M21 15a2 2 0 0 1-2 2H7l-4 4V5a2 2 0 0 1 2-2h14a2 2 0 0 1 2 2z"/></svg></div><h3>Якісний сервіс</h3><p>Швидко, ефективно й з особистим підходом до кожного.</p></div>
            <div><div class="ic"><svg width="24" height="24" fill="none" stroke="currentColor" stroke-width="2"><circle cx="12" cy="8" r="6"/><path d="M8.2 13.4 7 22l5-3 5 3-1.2-8.6"/></svg></div><h3>Якість</h3><p>Комплектуючі з Італії, Нідерландів, Австрії; автоматика з Німеччини й Польщі.</p></div>
          </div>
        </div>
      </div>
    </section>
  HTML
end

def steps_section
  <<~HTML
    <section class="process">
      <div class="wrap">
        <div class="section-head rv"><div><span class="eyebrow">Як ми працюємо</span><h2>Від ідеї до готової тераси</h2></div></div>
        <div class="steps">
          <div class="step rv"><h3>Консультація</h3><p>Обговорюємо задачу, підбираємо тип системи й тканину.</p></div>
          <div class="step rv"><h3>Замір</h3><p>Виїжджаємо на об'єкт, робимо точні заміри й розрахунок.</p></div>
          <div class="step rv"><h3>Виготовлення</h3><p>Виготовляємо конструкцію під ваші розміри та колір RAL.</p></div>
          <div class="step rv"><h3>Монтаж і сервіс</h3><p>Встановлюємо, налаштовуємо автоматику, даємо гарантію.</p></div>
        </div>
      </div>
    </section>
  HTML
end

def production_section
  <<~HTML
    <section class="prod" id="production">
      <div class="wrap prod-grid">
        <div class="rv">
          <span class="eyebrow">Наше виробництво</span>
          <h2>Робимо самі — від профілю до готового виробу</h2>
          <p class="lead">Маркізи й перголи ми виготовляємо у власному цеху, тому відповідаємо за кожен розмір, колір і шов.</p>
          <p class="prod-stat"><b>10 000+ м²</b><span>площа нашого<br>виробництва</span></p>
          <ol class="prod-list">
            <li><h3>Обробка алюмінію</h3><p>Готуємо алюмінієвий профіль під розміри вашого об’єкта.</p></li>
            <li><h3>Фарбування</h3><p>Фарбуємо у власній камері в колір за палітрою RAL.</p></li>
            <li><h3>Робота з тканиною</h3><p>Розкроюємо, зварюємо та зшиваємо полотно на професійному обладнанні.</p></li>
          </ol>
        </div>
        <div class="prod-video rv">
          <button type="button" data-video="#{asset('video/production.mp4')}" aria-label="Дивитися відео про наше виробництво">
            <picture><source type="image/avif" srcset="#{asset('video/production.avif')}"><img src="#{asset('video/production.jpg')}" width="720" height="1280" alt="Виробничий цех Маркіза ІФ: обробка алюмінієвого профілю" loading="lazy" decoding="async"></picture>
            <span class="prod-play"><svg width="26" height="26" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path d="M7 4.5v15l13-7.5z"/></svg></span>
            <span class="prod-cap"><b>Як ми працюємо зсередини</b>50 секунд із нашого цеху</span>
          </button>
        </div>
      </div>
    </section>
  HTML
end

def post_card(p, sizes = '(max-width:600px) 80vw, 33vw')
  img = first_image(p)
  tag = p['tag'] || (p['slug'] =~ /перголи/ ? 'Перголи' : p['slug'] =~ /маркізи/ ? 'Маркізи' : p['slug'] =~ /скління/ ? 'Скління' : 'Блог')
  excerpt = plain((p['blocks'].find { |b| b['type'] == 'text' } || { 'paras' => [''] })['paras'].first.to_s)
  excerpt = excerpt.length > 140 ? excerpt[0, 140].sub(/\s\S*\z/, '') + '…' : excerpt
  %(<a class="post rv" href="#{url(post_path(p))}">#{pic(img, alt: p['title'], sizes: sizes)}<span class="tag">#{tag}</span><h3>#{h(p['title'])}</h3><p>#{h(excerpt)}</p></a>)
end

def page_home
  s = SITE; hm = s['home']
  cats = s['categories']
  cats_html = cats.each_with_index.map { |c, i| cat_card(c, i.zero? ? 'big' : i == 5 ? 'wide' : '') }.join
  gal = hm['gallery'].each_with_index.map { |g, i| pic(g, alt: WORK_ALT[g] || 'Наші роботи', sizes: '(max-width:600px) 84vw, 25vw', cls: (i == 0 || i == 3) ? 't' : nil) }.join
  ld = { '@context' => 'https://schema.org', '@type' => 'HomeAndConstructionBusiness', 'name' => 'Маркіза ІФ', 'url' => abs('/'), 'telephone' => s['phone'], 'email' => s['email'],
         'address' => { '@type' => 'PostalAddress', 'streetAddress' => 'вул. Галицька 34б, офіс 402', 'addressLocality' => 'Івано-Франківськ', 'postalCode' => '76019', 'addressCountry' => 'UA' },
         'image' => "#{SITE_URL}/assets/img/#{IMGS[hm['hero']]['name']}-800.webp", 'hasMap' => s['maps_url'],
         'areaServed' => [{ '@type' => 'AdministrativeArea', 'name' => 'Івано-Франківська область' }, { '@type' => 'AdministrativeArea', 'name' => 'Закарпатська область' }],
         'sameAs' => s['socials'].values }
  video_ld = { '@context' => 'https://schema.org', '@type' => 'VideoObject', 'name' => 'Виробництво Маркіза ІФ', 'description' => 'Як у нашому цеху виготовляють маркізи та перголи: обробка алюмінію, фарбування, розкрій і пошиття тканини.',
               'thumbnailUrl' => "#{SITE_URL}/assets/video/production.jpg", 'contentUrl' => "#{SITE_URL}/assets/video/production.mp4", 'uploadDate' => '2026-12-17T12:00:00+02:00', 'duration' => 'PT50S' }
  html = head(title: seo_title('_home', 'Маркіза ІФ — маркізи, перголи та сонцезахист в Івано-Франківську'), desc: SEO.dig('_home', 'description') || 'Маркізи, перголи, парасолі, безрамне скління та автоматика. Безкоштовна консультація, замір, виготовлення й монтаж в Івано-Франківську та області.', path: '/', image: hm['hero'], preload_html: preload(hm['hero']), jsonld: [ld, video_ld]) +
    header(active: '/') + <<~HTML
      <section class="hero">
        #{pic(hm['hero'], alt: 'Ламельна пергола над терасою з басейном', cls: 'hero-bg', eager: true)}
        <div class="wrap">
          <span class="eyebrow">Маркізи · Перголи · Сонцезахист</span>
          <h1>Маркізи та перголи <br>для вашої <em>тераси</em></h1>
          <p>Проєктуємо, виготовляємо та монтуємо системи захисту від сонця й дощу для дому, кафе та бізнесу в Івано-Франківську.</p>
          <div class="hero-actions">
            <a class="btn btn-tg" #{tg_attrs} href="#{tg_href}">#{ICON[:tg]} Написати в Telegram</a>
            <a class="btn btn-ghost hero-calc" href="#contacts">Розрахувати вартість <span class="arrow">→</span></a>
          </div>
          <p class="fast"><i class="dot"></i> Онлайн-консультант відповідає протягом <b>15 хвилин</b></p>
          <div class="hero-stats">
            <div><b>до 10 років</b><span>гарантії на системи</span></div>
            <div><b>#{cats.size} напрямів</b><span>від маркіз до обігрівачів</span></div>
            <div><b>IT · NL · AT · DE</b><span>комплектуючі й автоматика</span></div>
          </div>
        </div>
      </section>
      <section id="products">
        <div class="wrap">
          <div class="section-head rv"><div><span class="eyebrow">Наші продукти</span><h2>Знайдіть рішення для свого простору</h2></div><a class="btn btn-dark" href="#contacts">Підібрати з консультантом <span class="arrow">→</span></a></div>
          <div class="cats">#{cats_html}</div>
        </div>
      </section>
      #{features_section}
      #{steps_section}
      #{production_section}
      <section class="gallery" id="gallery">
        <div class="wrap">
          <div class="section-head rv"><div><span class="eyebrow" style="color:#ffb77a">Наші роботи</span><h2>Усе наше натхнення</h2></div><a class="btn btn-ghost" href="#{url('/gallery')}">Вся галерея <span class="arrow">→</span></a></div>
          <div class="gal rv" data-dots data-lightbox>#{gal}</div>
          <p class="gal-more rv">З більшою кількістю наших робіт можете ознайомитись у нас в <span><a href="#{s['socials']['instagram']}" target="_blank" rel="noopener"><svg viewBox="0 0 18 18" width="22" height="22" aria-hidden="true" fill="none" stroke="currentColor" stroke-width="2"><rect x="2" y="2" width="14" height="14" rx="4"/><circle cx="9" cy="9" r="3.2"/></svg>Instagram</a> і <a href="#{s['socials']['tiktok']}" target="_blank" rel="noopener"><svg viewBox="0 0 18 18" width="22" height="22" aria-hidden="true" fill="currentColor"><path d="M12.6 2h-2.5v9.9a2.2 2.2 0 1 1-1.6-2.1V7.2a4.7 4.7 0 1 0 4.1 4.7V7a5.6 5.6 0 0 0 3.3 1.1V5.6A3.3 3.3 0 0 1 12.6 2z"/></svg>TikTok</a></span></p>
        </div>
      </section>
      #{reviews_section}
      <div class="partners">
        <p>Нам довіряють та з нами працюють</p>
        <div class="marquee">#{(s['partners'] * 2).each_with_index.map { |pt, i| pic(pt['img'], alt: i < s['partners'].size ? pt['name'] : '', sizes: '160px') }.join}</div>
      </div>
      <section id="blog">
        <div class="wrap">
          <div class="section-head rv"><div><span class="eyebrow">Блог</span><h2>Корисне про тераси та сонцезахист</h2></div><a class="btn btn-dark" href="#{url('/blog')}">Усі статті <span class="arrow">→</span></a></div>
          <div class="posts" data-dots>#{POSTS.first(3).map { |p| post_card(p) }.join}</div>
        </div>
      </section>
    HTML
  html += cta_section + footer
  write('/', html)
end

SECTION_LINKS = [['Маркізи на терасу', '/markiza/terrace'], ['Маркізи на балкон', '/markiza/balcony'], ['Тентові перголи', '/pergola/tent'], ['Біокліматичні перголи', '/pergola/bioclimatic'], ['ZIP-системи', '/zip'], ['Для кафе й ресторанів', '/horeca'], ['Вартість', '/cost']].freeze
def section_chips
  links = SECTION_LINKS.select { |_, pth| PAGES[pth[1..]] }
  links.empty? ? '' : %(<div class="chipnav" style="margin-top:28px">#{links.map { |t, pth| %(<a href="#{url(pth)}">#{h(t)}</a>) }.join}</div>)
end

def page_products
  seo = SITE['seo']['products']
  cats_html = CATS.each_with_index.map { |c, i| cat_card(c, i.zero? ? 'big' : i == 5 ? 'wide' : '') }.join
  html = head(title: seo['title'], desc: seo['description'], path: '/products', image: CATS[0]['img']) + header(active: '/products', light: true) +
    simple_hero('Продукти', 'Ми віримо у високу якість, прості у використанні та безпечні рішення, адаптовані до потреб наших клієнтів.') +
    %(<section class="s-body"><div class="wrap"><div class="cats">#{cats_html}</div>#{section_chips}</div></section>) +
    steps_section + cta_section + footer
  write('/products', html)
end

def page_generic(slug, extra_html = '')
  p = PAGES[slug]
  imgs = []
  blocks = p['blocks'].reject { |b| b['type'] == 'images' && (imgs.concat(b['items']); true) }
  hero = p['hero'] || imgs.shift
  html = head(title: p['seo']['title'].to_s.empty? ? p['title'] : p['title'], desc: desc_for(p), path: "/#{slug}", image: hero && hero['img']) +
    header(active: "/#{slug}", light: true) + simple_hero(p['title'], p['subtitle']) + <<~HTML
      <section class="s-body">
        <div class="wrap s-grid">
          <div>#{render_blocks(blocks)}</div>
          #{hero ? %(<div class="s-img rv">#{pic(hero['img'], alt: hero['alt'], sizes: '(max-width:1000px) 100vw, 520px')}</div>) : ''}
        </div>
        #{imgs.empty? ? '' : %(<div class="wrap"><div class="b-gal many rv" data-lightbox>#{imgs.map { |x| pic(x['img'], alt: x['alt'], sizes: '(max-width:600px) 100vw, 33vw') }.join}</div></div>)}
      </section>
    HTML
  html += extra_html + cta_section + footer
  write("/#{slug}", html)
end

def page_contacts
  seo = SITE['seo']['contacts']; s = SITE
  map_q = CGI.escape('Маркіза ІФ, вулиця Галицька 34Б, Івано-Франківськ')
  html = head(title: seo['title'], desc: seo['description'], path: '/contacts') + header(active: '/contacts', light: true) +
    simple_hero('Контакти', 'Зателефонуйте, напишіть у Telegram або залиште заявку — консультант зв’яжеться з вами.') + <<~HTML
      <section class="s-body">
        <div class="wrap contact-grid">
          <a class="ccard rv" href="tel:#{s['phone']}">#{ICON[:phone]}<span>Телефон</span><b>#{s['phone_display']}</b></a>
          <a class="ccard tg rv" #{tg_attrs} href="#{tg_href}">#{ICON[:tg]}<span>Telegram</span><b>Відповідаємо за 15 хв</b></a>
          <a class="ccard rv" href="mailto:#{s['email']}">#{ICON[:mail]}<span>Email</span><b>#{s['email']}</b></a>
          <a class="ccard rv" href="#{s['maps_url']}" target="_blank" rel="noopener">#{ICON[:pin]}<span>Адреса</span><b>#{s['address'].sub('м. Івано-Франківськ, ', '')}</b></a>
        </div>
        <div class="wrap">
          <div class="map rv" data-map="https://www.google.com/maps?q=#{map_q}&output=embed">
            <button class="btn btn-dark">#{ICON[:pin]} Показати на карті</button>
          </div>
        </div>
      </section>
    HTML
  html += cta_section(title: 'Напишіть нам') + footer
  write('/contacts', html)
end

def page_gallery
  seo = SITE['seo']['gallery']; p = PAGES['gallery']
  imgs = []
  WORKS.each_value { |x| imgs.concat(x['photos']) }
  videos = WORKS.values.flat_map { |x| x['videos'] }
  imgs << p['hero'] if p['hero']
  p['blocks'].each { |b| imgs.concat(b['items']) if b['type'] == 'images' }
  imgs = imgs.uniq { |x| x['img'] }
  html = head(title: seo['title'], desc: seo['description'], path: '/gallery', image: p['hero'] && p['hero']['img']) + header(active: '/gallery', light: true) +
    simple_hero('Галерея', 'Надихайтеся нашими проєктами!') +
    %(<section class="s-body"><div class="wrap"><div class="masonry" data-lightbox>#{imgs.map { |x| pic(x['img'], alt: x['alt'].to_s.empty? ? 'Наш проєкт — Маркіза ІФ' : x['alt'], sizes: '(max-width:600px) 50vw, 33vw') }.join}</div>#{videos.empty? ? '' : %(<h2 class="w-title rv">Відео з об’єктів</h2>#{work_videos(videos)})}#{social_section}</div></section>) +
    reviews_section + cta_section + footer
  write('/gallery', html)
end

def page_blog
  seo = SITE['seo']['blog']
  html = head(title: seo['title'], desc: seo['description'], path: '/blog', image: first_image(POSTS[0])) + header(active: '/blog', light: true) +
    simple_hero('Блог', 'Корисні поради про перголи, маркізи та облаштування тераси.') +
    %(<section class="s-body"><div class="wrap"><div class="posts grid">#{POSTS.map { |p| post_card(p, '(max-width:600px) 100vw, 33vw') }.join}</div></div></section>) +
    cta_section + footer
  write('/blog', html)
end

def page_post(p)
  img = first_image(p)
  blocks = JSON.parse(JSON.generate(p['blocks']))
  # drop the first image block if it is the cover
  i = blocks.index { |b| b['type'] == 'images' }
  blocks[i]['items'] = blocks[i]['items'].reject { |x| x['img'] == img } if i
  blocks.reject! { |b| b['type'] == 'images' && b['items'].empty? }
  others = POSTS.reject { |x| x == p }.first(3)
  ld = { '@context' => 'https://schema.org', '@type' => 'BlogPosting', 'headline' => p['title'], 'author' => { '@type' => 'Organization', 'name' => 'Маркіза ІФ', 'url' => abs('/') }, 'publisher' => { '@type' => 'Organization', 'name' => 'Маркіза ІФ' } }
  html = head(title: seo_title(p['slug'], p['title']), desc: desc_for(p), path: post_path(p), image: img, preload_html: img ? preload(img, '(max-width:900px) 100vw, 860px') : '', jsonld: ld) +
    header(active: '/blog', light: true) + <<~HTML
      <article class="article">
        <div class="wrap narrow">
          #{crumbs([['Головна', '/'], ['Блог', '/blog'], [p['title'], nil]])}
          <h1>#{h(p['title'])}</h1>
          #{img ? %(<div class="a-cover">#{pic(img, alt: p['title'], sizes: '(max-width:900px) 100vw, 860px', eager: true)}</div>) : ''}
          #{render_blocks(blocks)}
        </div>
      </article>
      <section class="c-more"><div class="wrap"><div class="section-head rv"><div><span class="eyebrow">Блог</span><h2>Читайте також</h2></div></div><div class="posts" data-dots>#{others.map { |x| post_card(x) }.join}</div></div></section>
    HTML
  html += cta_section + footer
  write(post_path(p), html)
end

def page_404
  html = head(title: 'Сторінку не знайдено', desc: 'Сторінку не знайдено', path: '/404', noindex: true) + header(light: true) +
    simple_hero('Сторінку не знайдено', 'Можливо, її перенесли. Перегляньте наші продукти або зв’яжіться з нами.', [['Головна', '/'], ['404', nil]]) +
    %(<section class="s-body"><div class="wrap"><div class="cats">#{CATS.each_with_index.map { |c, i| cat_card(c, i.zero? ? 'big' : i == 5 ? 'wide' : '') }.join}</div></div></section>) + footer
  write('404.html', html)
end

def redirect(from, to)
  write(from, %(<!DOCTYPE html><html lang="uk"><head><meta charset="utf-8"><title>Переадресація</title><meta name="robots" content="noindex"><link rel="canonical" href="#{abs(to)}"><meta http-equiv="refresh" content="0; url=#{url(to)}"></head><body><a href="#{url(to)}">Перейти</a></body></html>))
end

# ---------- assets ----------
def minify_css(css)
  css.gsub(%r{/\*.*?\*/}m, '').gsub(/\s+/, ' ').gsub(/\s*([{};:,>])\s*/, '\1').gsub(';}', '}').strip
end

def copy_assets
  FileUtils.mkdir_p(File.join(OUT, 'assets/css'))
  FileUtils.mkdir_p(File.join(OUT, 'assets/js'))
  css = File.read(File.join(ROOT, 'assets/css/style.css'))
  css = css.gsub('url(../fonts/', "url(#{asset('fonts/')}")
  File.write(File.join(OUT, 'assets/css/style.css'), minify_css(css))
  js = File.read(File.join(ROOT, 'assets/js/main.js'))
  File.write(File.join(OUT, 'assets/js/main.js'), js.gsub(%r{^\s*//.*$}, '').gsub(/^\s+/, '').gsub(/\n+/, "\n"))
  FileUtils.cp_r(File.join(ROOT, 'assets/fonts'), File.join(OUT, 'assets/'))
  FileUtils.cp(File.join(ROOT, 'assets/favicon.svg'), File.join(OUT, 'assets/favicon.svg'))
  # images: copy only the ones in use (rsync keeps unchanged files)
  FileUtils.cp_r(File.join(ROOT, 'assets/video'), File.join(OUT, 'assets/'))
  FileUtils.cp_r(File.join(ROOT, 'assets/work'), File.join(OUT, 'assets/'))
  FileUtils.mkdir_p(File.join(OUT, 'assets/img'))
  system('rsync', '-a', '--delete', File.join(ROOT, 'assets/img/'), File.join(OUT, 'assets/img/'))
end

# ---------- run ----------
$written = []
FileUtils.mkdir_p(OUT)
Dir[File.join(OUT, '*')].each { |f| FileUtils.rm_rf(f) unless File.basename(f) == 'assets' || File.basename(f) == 'CNAME' }
copy_assets
page_home
page_products
page_contacts
page_gallery
page_blog
page_generic('aboutus', features_section + reviews_section)
page_generic('support', steps_section)
POSTS.each { |p| page_post(p) }
PAGES.each_value do |p|
  next if SPECIAL.include?(p['slug']) || p['slug'].start_with?('post__')
  case p['kind']
  when 'category' then page_category(p)
  when 'subcategory' then page_subcategory(p)
  else page_product(p)
  end
end
page_404
redirect('/terraced', '/products')
redirect('/c850', '/markiza')
OLD_SLUGS = { '/а200' => '/a200', '/р100' => '/p100', '/р200' => '/p200', '/р400' => '/p400', '/с870' => '/c870', '/blank-15-3-1' => '/k120', '/blank-15-3-2-1-1-1-1-1-1' => '/a201', '/gota100' => '/gonta100', '/gota200' => '/gonta200', '/gota300' => '/gonta300', '/barga100' => '/barda100', '/blank-8-1-1-1' => '/side-umbrellas', '/m855' => '/m850', '/selvesem-r' => '/selvesemr', '/post/безрамне-скління-інноваційна-технологія-для-сучасного-будівництва' => '/framelessglazing', '/post/перголи-як-обрати-ідеальний-дизайн-для-вашого-саду-або-тераси' => '/post/pergola-chy-altanka', '/post/сонцезахисні-маркізи-вибір-інтер-єру-для-дому-або-офісу' => '/post/shcho-take-markiza', '/post/тентові-перголи-ідеальне-рішення-для-вашого-відпочинку-на-свіжому-повітрі' => '/post/bioklimatychna-chy-tentova-pergola' }.freeze
OLD_SLUGS.each { |from, to| redirect(from, to) }
redirect('/post/як-правильно-вибрати-тераснадошка', '/blog')
File.write(File.join(OUT, '.nojekyll'), '')
File.write(File.join(OUT, 'robots.txt'), "User-agent: *\nAllow: /\nSitemap: #{SITE_URL}/sitemap.xml\n")
urls = $written.reject { |p| p.end_with?('.html') || p == '/terraced' || p == '/c850' || p.include?('тераснадошка') || OLD_SLUGS.key?(p) }
File.write(File.join(OUT, 'sitemap.xml'), %(<?xml version="1.0" encoding="UTF-8"?>\n<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">\n) +
  urls.map { |p| "<url><loc>#{abs(p)}</loc></url>" }.join("\n") + "\n</urlset>\n")
puts "built #{$written.size} pages into docs/ (base: '#{BASE}')"
