#!/usr/bin/env python3
"""Builds docs/index.html (English) from docs/ru.html (Russian). Fails if a phrase is missing or any Russian text is left.
    python3 demo/make_en.py"""
import re, sys
from pathlib import Path

DOCS = Path(__file__).resolve().parent.parent / "docs"
PAIRS = [
 ('<html lang="ru">', '<html lang="en">'), ('"ru-RU"', '"en-US"'),
 ('href="index.html" hreflang="en">English', 'href="ru.html" hreflang="ru">In Russian'),
 ("Как модель торгует в стакане", "Watch the model trade the order book"),
 ("Запись прошлых торгов: модель прогнали по историческим данным в симуляторе, настоящих сделок не было. Это примеры, а не прогноз дохода.",
  "A replay of past trading: the model was run on historical data in a simulator, and no real trades were made. These are examples, not a forecast of income."),
 ("Нет файла data.js с записью. Он создаётся командой <kbd>./run_demo.sh --rebuild</kbd>.", "The recording data.js is missing. It is created by <kbd>./run_demo.sh --rebuild</kbd>."),
 ("Выбор окна", "Choose a window"), ("Управление записью", "Replay controls"),
 ('type="button">Пуск<', 'type="button">Play<'), ('on ? "Пауза" : "Пуск"', 'on ? "Pause" : "Play"'),
 ("Шаг назад, 1 секунда", "Step back, 1 second"), ("Шаг назад, 1 с", "Step back, 1 s"), ("−1 с<", "−1 s<"),
 ("Шаг вперёд, 1 секунда", "Step forward, 1 second"), ("Шаг вперёд, 1 с", "Step forward, 1 s"), ('<span class="long">Шаг </span>+1 с', '<span class="long">Step </span>+1 s'),
 ("К сделке", "Next trade"), ("Время записи", "Replay time"), ('aria-label="Скорость"', 'aria-label="Speed"'),
 ("<dt>Позиция</dt>", "<dt>Position</dt>"), ("Исполнено наших заявок", "Our orders executed"), ("Получено минус уплачено", "Received minus paid"),
 ("Стакан: чужие и наши заявки, лоты", "Order book: others' orders and ours, lots"),
 ('<th scope="col">Цена</th><th scope="col">Очередь</th><th scope="col">Чужие</th><th scope="col">Наши</th>', '<th scope="col">Price</th><th scope="col">Queue</th><th scope="col">Others</th><th scope="col">Ours</th>'),
 ("</svg>середина цены<", "</svg>mid price<"), ("</svg>заявка на покупку<", "</svg>our buy order<"), ("</svg>заявка на продажу<", "</svg>our sell order<"), ("</svg>купили<", "</svg>bought<"), ("</svg>продали<", "</svg>sold<"),
 ("Бледное справа от черты ещё не произошло, модель этого не видит. Щелчок переносит запись в это время.", "The faded part to the right of the line has not happened yet, and the model cannot see it. Click to move the replay to that moment."),
 ("<h2>Что делает модель</h2>", "<h2>What the model does</h2>"), ("<h2>Как читать экран</h2>", "<h2>How to read the screen</h2>"),
 ("<b>Стакан.</b> Список ждущих заявок, каждая строка — одна цена. Лучшие цены выделены: самая высокая у покупателей и самая низкая у продавцов.",
  "<b>Order book.</b> The list of waiting orders, one price per row. The best prices are in bold: the highest among buyers and the lowest among sellers."),
 ("<b>Очередь.</b> Заявки на одной цене исполняются слева направо: кто встал раньше, тот и первый. Яркая часть полосы — наша заявка, слева от неё те, кто впереди нас. Совсем малая заявка нарисована чуть шире, чтобы её было видно, точные числа стоят рядом.",
  "<b>Queue.</b> Orders at one price are executed from left to right: first come, first served. The bright part of the bar is our order, and to its left are those ahead of us. A very small order is drawn slightly wider so that you can see it; the exact numbers are next to it."),
 ("<b>Позиция.</b> Сколько лотов у нас на руках. Плюс — купили больше, чем продали. Минус — продали больше, чем купили, и должны откупить обратно.",
  "<b>Position.</b> How many lots we hold. Plus means we bought more than we sold. Minus means we sold more than we bought and have to buy back."),
 ("<b>Прибыль по середине цены.</b> Всё полученное за продажи минус уплаченное за покупки плюс позиция, оценённая посередине между лучшими ценами. Закрыть позицию по рынку стоит дороже, поэтому итог окна может отличаться.",
  "<b>Profit at the mid price.</b> Everything received for sales minus everything paid for purchases, plus the position valued halfway between the best prices. Closing the position at market costs more, so the final result of the window may differ."),
 ("<b>Расчёт модели.</b> Среднее изменение прибыли за 10 секунд по построенным вариантам. Сюда входят уже стоящие заявки и закрытие позиции, поэтому число бывает отрицательным. На деле всё может пойти иначе.",
  "<b>Model estimate.</b> The average change of profit over 10 seconds across the scenarios it built. It includes orders already waiting and the closing of the position, so it can be negative. Reality may turn out differently."),
 ("<b>Условности.</b> Остальные участники на наши заявки не реагируют. Кто именно снял заявку, в записи не видно, поэтому отмены делятся по всей очереди пропорционально. Из-за этого объёмы бывают дробными.",
  "<b>Simplifications.</b> Other participants do not react to our orders. The record does not show who cancelled an order, so cancellations are spread over the whole queue in proportion. This is why some volumes are fractional."),
 ("<h2>Как отобраны окна</h2>", "<h2>How the windows were chosen</h2>"),
 ('Модель прогнали по <span id="count"></span> пятиминутным окнам каждого рынка и взяли по три: с наибольшим убытком, с наибольшей прибылью и первое по времени без сделок. Это крайние случаи: они показывают, как работает программа, и ничего не говорят о том, хорошо ли она зарабатывает. Каждое окно посчитано один раз, с одним набором случайных вариантов.',
  'The model was run on <span id="count"></span> five-minute windows of each market, and three were kept: the largest loss, the largest profit and the first one without trades. These are extreme cases. They show how the program works and say nothing about whether it earns well. Each window was computed once, with one set of random scenarios.'),
 ("С другим набором вариантов итог того же окна может быть другим. Окно РТС 12:15 посчитали восемь раз: от убытка 1220 пунктов до прибыли 566. По всем 24 окнам РТС и восьми наборам средний итог — убыток 34,6 пункта на окно.",
  "With another set of scenarios the same window can end differently. The RTS window at 12:15 was computed eight times, with results from a loss of 1220 points to a profit of 566. Over all 24 RTS windows and eight sets the average result is a loss of 34.6 points per window."),
 ("Главная проверка была на двух других днях, их окон здесь нет. С той же настройкой (12 вариантов на шаг, решение раз в 5 секунд) и без комиссий модель потеряла на BTCUSD около 330 долларов за 22 октября 2020 года и около 21 доллара за 1 декабря 2026 года.",
  "The main tests were on two other days, whose windows are not shown here. With the same settings (12 scenarios per step, one decision every 5 seconds) and no fees, the model lost about 330 dollars on BTCUSD on 22 October 2020 and about 21 dollars on 1 December 2026."),
 ("Все просмотренные окна таблицей", "All windows as a table"), ("Сделки и решения этого окна таблицей", "Trades and decisions of this window as a table"),
 ("<kbd>Пробел</kbd> пуск и пауза", "<kbd>Space</kbd> play and pause"), ("<kbd>→</kbd> 1 секунда", "<kbd>→</kbd> 1 second"), ("<kbd>→</kbd> 5 секунд, одно решение", "<kbd>→</kbd> 5 seconds, one decision"),
 ("<kbd>N</kbd> к следующей сделке", "<kbd>N</kbd> next trade"), ("<kbd>End</kbd> начало и конец", "<kbd>End</kbd> start and end"), ("<kbd>6</kbd> выбор окна", "<kbd>6</kbd> choose a window"), ("<kbd>−</kbd> скорость", "<kbd>−</kbd> speed"),
 ('"как в системе"', '"system"'), ('"светлая"', '"light"'), ('"тёмная"', '"dark"'), ('"Тема: "', '"Theme: "'),
 ("""  if (Math.abs(x - Math.round(x)) > 0.04) return few;
  const n = Math.abs(Math.round(x)), d = n % 10, h = n % 100;
  return d === 1 && h !== 11 ? one : d >= 2 && d <= 4 && (h < 12 || h > 14) ? few : many;""", """  return Math.abs(Math.abs(x) - 1) < 0.04 ? one : many;"""),
 ('"лот", "лота", "лотов"', '"lot", "lots", "lots"'), ('"пункт", "пункта", "пунктов"', '"point", "points", "points"'),
 ('worst: "наибольший убыток", best: "наибольшая прибыль", idle: "без сделок"', 'worst: "largest loss", best: "largest profit", idle: "no trades"'),
 ("Фьючерс на индекс РТС, 1 июля 2014, время московское", "RTS index future, 1 July 2014, Moscow time"), ('moneyTitle: "пункты"', 'moneyTitle: "points"'),
 ("Двадцать четыре окна подряд, с 12:00 до 14:00. На этой части дня подбирались настройки, поэтому проверкой она служить не может. Варианты будущего взяты из торгов с 10:00 до 12:00.",
  "Twenty-four windows in a row, from 12:00 to 14:00. This part of the day was used to choose settings, so it cannot serve as a test. The scenarios come from trading between 10:00 and 12:00."),
 ("Биткоин, BTCUSD на Bybit, 21 октября 2020, UTC", "Bitcoin, BTCUSD on Bybit, 21 October 2020, UTC"), ('moneyTitle: "доллары"', 'moneyTitle: "dollars"'),
 ("По одному окну в каждом часе: в 00:30, 01:30 и так далее. Варианты будущего взяты из того же дня, до и после окна, кроме него самого и двух соседних пятиминуток. В настоящей торговле более поздних данных не было бы, поэтому и это не проверка.",
  "One window in every hour: at 00:30, 01:30 and so on. The scenarios come from the same day, before and after the window, except the window itself and the two next to it. In real trading later data would not exist, so this is not a test either."),
 ('"Единицы. "', '"Units. "'),
 ("`Лот — один фьючерсный контракт, цена — в пунктах индекса. Прибыль — разница цен в пунктах, сложенная по всем лотам. На одной цене модель держит не больше ${win.cfg.Vmax} лотов. Комиссия ${fmt(win.cfg.c)} пункта за лот с каждой сделки уже вычтена.`",
  "`A lot is one futures contract, and the price is in index points. Profit is the price difference in points summed over all lots. The model holds at most ${win.cfg.Vmax} lots at one price. A fee of ${fmt(win.cfg.c)} points per lot is already deducted from every trade.`"),
 ("`Лот — ${win.cfg.lot} долларов контракта, на одной цене модель держит не больше ${win.cfg.Vmax} лотов. Комиссия не учтена. Прибыль переведена в доллары приблизительно: контракт рассчитывается в биткоинах.`",
  "`A lot is ${win.cfg.lot} dollars of the contract, and the model holds at most ${win.cfg.Vmax} lots at one price. Fees are not included. Profit is converted to dollars approximately, because the contract settles in bitcoin.`"),
 ("`▲ куплено ${fmt(v)}` : `▼ продано ${fmt(v)}`", "`▲ bought ${fmt(v)}` : `▼ sold ${fmt(v)}`"), ("${fmt(mine[2])}, впереди ${fmt(mine[3], 0)}", "${fmt(mine[2])}, ahead ${fmt(mine[3], 0)}"),
 ('"За краем лесенки: "', '"Outside the ladder: "'), ('${o[0] === 1 ? "покупка" : "продажа"} ${fmt(o[2])} по ${win.price(o[1])}', '${o[0] === 1 ? "buy" : "sell"} ${fmt(o[2])} at ${win.price(o[1])}'),
 ("Продавцы выше черты, покупатели ниже. В записи видны пять лучших цен каждой стороны.", "Sellers are above the line, buyers below. The record shows the five best prices on each side."),
 ("""  const who = asked === 1 ? "Прошлая заявка в стакан не попала" : all === asked ? `Ни одна из ${asked} прошлых заявок в стакан не попала`
    : `Из ${asked} прошлых заявок в стакан не ${plural(all, "попала", "попали", "попали")} ${all}`;
  const why = far && now ? `${far} ${plural(far, "оказалась", "оказались", "оказались")} слишком далеко от лучших цен, ${now} ${plural(now, "исполнилась", "исполнились", "исполнились")} бы сразу`
    : (all === 1 ? "она " : "они ") + (far ? `${all === 1 ? "оказалась" : "оказались"} слишком далеко от лучших цен` : `${all === 1 ? "исполнилась" : "исполнились"} бы сразу`);
  return `${who}: за 5 секунд цена сдвинулась, ${why}.`;""",
  """  const who = asked === 1 ? "The previous order did not reach the book" : all === asked ? `None of the ${asked} previous orders reached the book`
    : `${all} of the ${asked} previous orders did not reach the book`;
  const why = far && now ? `${far} ended up too far from the best prices and ${now} would have been executed at once`
    : (all === 1 ? "it " : "they ") + (far ? "ended up too far from the best prices" : "would have been executed at once");
  return `${who}: the price moved within 5 seconds, and ${why}.`;"""),
 ('side === 1 ? "покупать" : "продавать"', 'side === 1 ? "buy" : "sell"'),
 ("`${verb} ${lots(p[0][2])} по ${price(p[0])}`", "`${verb} ${lots(p[0][2])} at ${price(p[0])}`"),
 ("`${verb} по ${lots(p[0][2])} на каждой из ${p.length} цен от ${price(p[0])} до ${price(p[p.length - 1])}`", "`${verb} ${lots(p[0][2])} at each of ${p.length} prices from ${price(p[0])} to ${price(p[p.length - 1])}`"),
 ("`${verb} по ${lots(p[0][2])} на ценах ${price(p[0])} и ${price(p[1])}`", "`${verb} ${lots(p[0][2])} each at ${price(p[0])} and ${price(p[1])}`"),
 ("`${lots(x[2])} по ${price(x)}`", "`${lots(x[2])} at ${price(x)}`"),
 ('` Окно закончилось. Остаток, ${lots(Math.abs(S))}, ${S > 0 ? "продан" : "куплен"} по рынку. Итог: ${win.m.money(win.final, true)}.`', '` The window is over. The remaining ${lots(Math.abs(S))} ${S > 0 ? "sold" : "bought"} at market. Result: ${win.m.money(win.final, true)}.`'),
 ("` Окно закончилось с нулевой позицией, закрывать нечего. Итог: ${win.m.money(win.final, true)}.`", "` The window ended with no position, so there is nothing to close. Result: ${win.m.money(win.final, true)}.`"),
 ("` До конца окна меньше периода, новых решений нет. В ${clock(win.t0 + END)} остаток позиции закроется по рынку.`", "` Less than one period is left, so there are no new decisions. At ${clock(win.t0 + END)} the remaining position will be closed at market.`"),
 ('` Решение: ${what}. ${post.length > 1 ? "Заявки дойдут" : "Заявка дойдёт"} до стакана в ${clock(at + PERIOD)}.`', '` Decision: ${what}. ${post.length > 1 ? "The orders reach" : "The order reaches"} the book at ${clock(at + PERIOD)}.`'),
 ("` Решение: новых заявок не ставить. Ни одна не улучшает средний результат.`", "` Decision: no new orders. None of them improves the average result.`"),
 ('"стоящие заявки"', '"waiting orders"'), ('"открытую позицию"', '"the open position"'), ('.join(" и ")', '.join(" and ")'),
 ('`Расчёт модели на 10 секунд, среднее по ${paths} вариантам: ${win.m.money(promise * win.k, true)}${extra ? ", считая " + extra : ""}.`', '`Model estimate for 10 seconds, average of ${paths} scenarios: ${win.m.money(promise * win.k, true)}${extra ? ", including " + extra : ""}.`'),
 ('`${x[0].side === 1 ? "куплено" : "продано"} ${lots(v)} по ${lo === hi', '`${x[0].side === 1 ? "bought" : "sold"} ${lots(v)} at ${lo === hi'),
 ('"За эти 5 секунд нас исполнили: "', '"Executed in these 5 seconds: "'),
 ('"Итог после закрытия" : "Прибыль по середине цены"', '"Result after closing" : "Profit at the mid price"'),
 ('"Цена, пункты" : "Цена, доллары"', '"Price, points" : "Price, dollars"'), ('"Позиция, лоты"', '"Position, lots"'), ("`Прибыль по середине цены, ${win.m.moneyTitle}`", "`Profit at the mid price, ${win.m.moneyTitle}`"),
 ("`Цена, позиция и прибыль за окно ${clock(win.t0, false)}–${clock(win.t0 + END, false)}. Сделок: ${win.fills.length}. Итог: ${win.m.money(win.final, true)}. Числа есть в таблице ниже.`",
  "`Price, position and profit over the window ${clock(win.t0, false)}–${clock(win.t0 + END, false)}. Trades: ${win.fills.length}. Result: ${win.m.money(win.final, true)}. The numbers are in the table below.`"),
 ('", ещё впереди"', '", still ahead"'), ('win.price(win.midLevel[j]), "середина цены"', 'win.price(win.midLevel[j]), "mid price"'), ('"позиция")', '"position")'),
 ('"итог после закрытия" : "прибыль"', '"result after closing" : "profit"'),
 ('${o[0] === 1 ? "покупка" : "продажа"} ${fmt(o[2])}`, `по ${win.price(o[1])}, впереди ${fmt(o[3], 0)}`', '${o[0] === 1 ? "buy" : "sell"} ${fmt(o[2])}`, `at ${win.price(o[1])}, ahead ${fmt(o[3], 0)}`'),
 ('${f.side === 1 ? "▲ куплено" : "▼ продано"} ${fmt(f.vol)}`, `по ${win.price(f.l)}`', '${f.side === 1 ? "▲ bought" : "▼ sold"} ${fmt(f.vol)}`, `at ${win.price(f.l)}`'),
 ('`${v} ${plural(v, "секунда", "секунды", "секунд")} записи за секунду`', '`${v} ${plural(v, "second", "seconds", "seconds")} of the record per second`'),
 ("`Каждые ${D.dt} секунд смотрит на стакан: цены, объёмы, свои заявки и позицию.`", "`Every ${D.dt} seconds it looks at the order book: prices, volumes, its own orders and position.`"),
 ("`Берёт из прошлых торгов ${D.dt}-секундные отрезки, которые начинались похоже, и собирает варианты ближайших ${inner} секунд: ${D.B} вариантов первых ${D.dt} секунд и по ${D.B} продолжений у каждого, всего ${D.B ** D.H}.`",
  "`It takes ${D.dt}-second pieces of past trading that started in a similar way and builds scenarios for the next ${inner} seconds: ${D.B} scenarios for the first ${D.dt} seconds and ${D.B} continuations of each, ${D.B ** D.H} in total.`"),
 ("Решает задачу линейного программирования: какие заявки поставить, чтобы средняя по вариантам прибыль была наибольшей. Учтены место в очереди и комиссия. Заявка исполняется, когда до неё дошла очередь, даже если это уже невыгодно.",
  "It solves a linear program: which orders to post so that the average profit over the scenarios is largest. Queue position and fees are included. An order is executed when its turn comes, even if that is no longer profitable."),
 ("`Новые заявки встают в стакан через ${D.dt} секунд, в конец очереди, а прежние снимаются. Если за это время цена сдвинулась, заявка может не попасть в стакан: она оказалась дальше пяти лучших цен или исполнилась бы сразу. Рыночных ордеров модель внутри окна не подаёт.`",
  "`New orders join the back of the queue ${D.dt} seconds later, and the previous ones are cancelled. If the price has moved in the meantime, an order may not reach the book: it is deeper than the five best prices, or it would be executed at once. The model sends no market orders within the window.`"),
 ("В конце окна остаток позиции закрывается по рынку, то есть сразу, по ценам, которые есть в стакане.", "At the end of the window the remaining position is closed at market, that is, at once and at the prices available in the book."),
 ('"Фьючерс РТС: итог окна, пункты" : "Биткоин: итог окна, доллары"', '"RTS future: result per window, points" : "Bitcoin: result per window, dollars"'),
 ('`${m.about} Сделки были в ${traded.length} ${plural(traded.length, "окне", "окнах", "окнах")} из ${all.length}: ${up} с прибылью, ${down} с убытком. Показанные окна выделены.`',
  '`${m.about} There were trades in ${traded.length} of ${all.length} windows: ${up} with a profit, ${down} with a loss. The windows shown here are highlighted.`'),
 ('"Фьючерс РТС" : "Биткоин"', '"RTS future" : "Bitcoin"'), ('"Начало"', '"Start"'), ('"Решений с заявками"', '"Decisions with orders"'), ('"Исполнено, лоты"', '"Executed, lots"'), ('el("th", {}, "Итог")', 'el("th", {}, "Result")'),
 ("Итог каждого из ${s.all.length} окон. Числа есть в таблице ниже.", "Result of each of the ${s.all.length} windows. The numbers are in the table below."),
 ('"сделок не было"', '"no trades"'), ("`исполнено ${lots(w.fills)}, решений с заявками ${w.posting} из ${END / PERIOD - 1}`", "`${lots(w.fills)} executed, ${w.posting} of ${END / PERIOD - 1} decisions with orders`"),
 ('"▲ купили" : "▼ продали"', '"▲ bought" : "▼ sold"'), ("`. Не принято: ${win.refused[k].all} из ${d.post.length}`", "`. Not accepted: ${win.refused[k].all} of ${d.post.length}`"), ('"не ставить"', '"none"'),
 ('"Исполнения наших заявок", [["Время", 1], ["Сторона", 1], ["Лоты"], ["Цена"], ["Середина перед сделкой"]]', '"Executions of our orders", [["Time", 1], ["Side", 1], ["Lots"], ["Price"], ["Mid before the trade"]]'),
 ('"Сделок в этом окне не было."', '"There were no trades in this window."'),
 ('"Решения раз в 5 секунд", [["Время", 1], ["Новые заявки", 1], ["Расчёт модели на 10 с"], ["Позиция"], ["Прибыль по середине"]]', '"Decisions every 5 seconds", [["Time", 1], ["New orders", 1], ["Model estimate for 10 s"], ["Position"], ["Profit at mid"]]'),
]

s = (DOCS / "ru.html").read_text(encoding="utf-8")
s = re.sub(r"(?m)^\s*//.*\n", "", s)                                    # comments are kept only in the Russian file
s = re.sub(r"(?m)\s+//[^\n]*[а-яА-ЯёЁ][^\n]*$", "", s)
s = re.sub(r"/\*[^*]*[а-яА-ЯёЁ][^*]*\*/", "", s)
s = re.sub(r"[ \t]*<!--[^>]*[а-яА-ЯёЁ][^>]*-->\n?", "", s)
missing = [a for a, _ in PAIRS if a not in s]
for a, b in PAIRS:
    s = s.replace(a, b)
left = [l.strip()[:160] for l in s.splitlines() if re.search("[а-яА-ЯёЁ]", l)]
if missing or left:
    sys.exit("not found:\n  " + "\n  ".join(x[:120] for x in missing) + "\nstill Russian:\n  " + "\n  ".join(left))
(DOCS / "index.html").write_text(s, encoding="utf-8")
print("docs/index.html written")
