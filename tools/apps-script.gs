/**
 * Приймач заявок із сайту Маркіза ІФ: кожну заявку надсилає в Telegram і на пошту.
 *
 * Налаштування (один раз):
 * 1. script.google.com → Новий проєкт → вставити цей код → Зберегти.
 * 2. Налаштування проєкту (шестерня) → Властивості скрипту → Додати:
 *      TG_TOKEN = токен бота від @BotFather
 *      EMAIL    = пошта для заявок (необов'язково; без неї — пошта власника скрипту)
 * 3. Написати боту в Telegram /start (кожен, хто має отримувати заявки).
 * 4. Вибрати функцію connect → Виконати → дозволити доступ. У журналі з'явиться,
 *    які чати підключено.
 * 5. Розгорнути → Нове розгортання → Тип: Вебдодаток → Виконувати як: Я,
 *    Доступ: Усі → Розгорнути. Скопіювати URL вебдодатку (…/exec).
 */

function doPost(e) {
  var p = (e && e.parameter) || {};
  if (/^Що вас/.test(p.interest || '')) p.interest = '';
  if (p.website) return ok_(); // приховане поле: заповнюють лише боти
  if (!String(p.phone || '').replace(/\D/g, '')) return ok_();

  var lines = [
    'Ім\'я: ' + (p.name || '—'),
    'Телефон: ' + p.phone,
    'Цікавить: ' + (p.interest || '—'),
    'Зв\'язок: ' + (p.via || '—'),
    'Повідомлення: ' + (p.message || '—'),
    'Сторінка: ' + (p.page || '—')
  ].map(function (l) { return l.slice(0, 1000); });

  var props = PropertiesService.getScriptProperties();
  var token = props.getProperty('TG_TOKEN');
  var chats = (props.getProperty('TG_CHATS') || '').split(',').filter(String);
  chats.forEach(function (id) {
    try {
      UrlFetchApp.fetch('https://api.telegram.org/bot' + token + '/sendMessage', {
        method: 'post',
        payload: { chat_id: id, text: '🔔 Нова заявка з сайту\n\n' + lines.join('\n') },
        muteHttpExceptions: true
      });
    } catch (err) { console.error(err); }
  });

  var to = props.getProperty('EMAIL') || Session.getEffectiveUser().getEmail();
  MailApp.sendEmail({
    to: to,
    subject: 'Заявка з сайту: ' + (p.name || p.phone) + ' — ' + (p.interest || ''),
    body: lines.join('\n')
  });
  return ok_();
}

/** Запускати вручну: підключає всі чати, які написали боту /start. */
function connect() {
  var props = PropertiesService.getScriptProperties();
  var token = props.getProperty('TG_TOKEN');
  if (!token) throw new Error('Спочатку додайте TG_TOKEN у Властивості скрипту');
  var res = JSON.parse(UrlFetchApp.fetch('https://api.telegram.org/bot' + token + '/getUpdates').getContentText());
  var chats = (props.getProperty('TG_CHATS') || '').split(',').filter(String);
  (res.result || []).forEach(function (u) {
    var m = u.message || u.my_chat_member || u.channel_post;
    if (m && m.chat && chats.indexOf(String(m.chat.id)) < 0) chats.push(String(m.chat.id));
  });
  props.setProperty('TG_CHATS', chats.join(','));
  chats.forEach(function (id) {
    UrlFetchApp.fetch('https://api.telegram.org/bot' + token + '/sendMessage', {
      method: 'post', payload: { chat_id: id, text: '✅ Заявки з сайту Маркіза ІФ приходитимуть сюди.' }, muteHttpExceptions: true
    });
  });
  console.log('Підключено чатів: ' + chats.length + (chats.length ? '' : ' — спершу напишіть боту /start'));
}

/** Тестова заявка, щоб перевірити Telegram і пошту. */
function test() {
  doPost({ parameter: { name: 'Тест', phone: '+380000000000', interest: 'Перголи', via: 'Дзвінок', message: 'Перевірка', page: 'тест' } });
}

function ok_() {
  return ContentService.createTextOutput('ok');
}
