# Описание потока BTCUSD за обучающий день 1 ноября 2026, выбор шага сетки и объёма заявки, сравнение с BTC 2020 года и RTS.
#   ./jl.sh btc26/describe.jl      -> btc26/describe_2026-11-01.txt
# Проверочный день 1 декабря скрипт не читает. Из RTS берётся только калибровка до 14:00.
# Сверка стакана, проверка сценариев и мелкие функции — из btc/describe.jl; его последняя строка main() не выполняется.
include(ex -> ex == :(main()) ? nothing : ex, joinpath(@__DIR__, "..", "btc", "describe.jl"))
include(joinpath(@__DIR__, "..", "btc26_data.jl"))
include(joinpath(@__DIR__, "..", "pools.jl"))

mul(x) = round(x; sigdigits = 3)

# ---- Лента ----

function feed_section(io, b::BookFeed, tr::Orders26)
    n = length(b.mt)
    gaps = [b.mt[m+1] - b.mt[m] for m in 1:(n-1)] ./ 1000
    @printf(io, "Лента: строк стакана %d в %d сообщениях, снимков %d; строк сделок %d, ордеров (одно время и сторона) %d\n", b.nlines, n, count(b.snap), tr.nlines, length(tr.t))
    @printf(io, "  промежуток между сообщениями, мс: медиана %.0f, 90%% %.0f, 99%% %.0f, наибольший %.0f\n", med(gaps), quantile(gaps, 0.9), quantile(gaps, 0.99), maximum(gaps))
    # Полный проход: сколько снято ордером в каждом сообщении, лучшие цены, глубина обзора
    F = FullBook(price_range(b, tr)..., STEP26)
    prev = zeros(Int32, length(b.p))
    bb = zeros(Int32, n); ba = zeros(Int32, n)
    depth = Float64[]
    for m in 1:n
        for r in b.first[m]:(b.first[m+1]-1)
            i = b.p[r] - F.lo + 1
            prev[r] = b.snap[m] ? 0 : b.side[r] == 1 ? F.bid[i] : F.ask[i]
        end
        apply_msg!(F, b, m)
        bb[m] = F.lo + F.bb - 1; ba[m] = F.lo + F.ba - 1
        m % 50 == 0 && push!(depth, (F.bb - F.lb) / 10, (F.ha - F.ba) / 10)
    end
    fell(m, s, p) = (r = findfirst(r -> b.side[r] == s && b.p[r] == p, b.first[m]:(b.first[m+1]-1)); r === nothing ? 0 : (q = b.first[m] + r - 1; prev[q] - b.a[q]))
    @printf(io, "  50 цен стороны — это в долларах от лучшей: 1%% %.1f, медиана %.1f, 99%% %.1f\n", quantile(depth, 0.01), med(depth), quantile(depth, 0.99))
    println(io, "  сделка в каком сообщении: доля одноценовых ордеров (от 100 долларов), чей объём точно равен падению объёма цены,")
    println(io, "  если отнести их к первому сообщению m не раньше s + L, и для соседних сообщений")
    one = [j for j in eachindex(tr.t) if tr.near[j] == tr.far[j] && tr.v[j] >= 100]
    for L in 0:4
        e = zeros(4)
        c = 0
        for j in one
            m = searchsortedfirst(b.mt, tr.t[j] + 1000L)
            5 < m < n - 2 || continue
            c += 1
            for k in 1:4
                e[k] += fell(m + k - 2, -Int(tr.s[j]), tr.near[j]) == tr.v[j]
            end
        end
        @printf(io, "    L=%d мс: m−1 %5.2f%%, m %5.2f%%, m+1 %5.2f%%, m+2 %5.2f%% (ордеров %d)\n", L, 100 .* e ./ c..., c)
    end
    for s in (1, -1)
        sel = [(j, searchsortedfirst(b.mt, tr.t[j] + LAG26_US) - 1) for j in eachindex(tr.t) if tr.s[j] == s]
        filter!(x -> x[2] > 5, sel)
        @printf(io, "  side=%s: цена не ниже лучшего аска в %.1f%%, не выше лучшего бида в %.1f%%\n", s == 1 ? "buy " : "sell",
            pct(mean(tr.near[j] >= ba[m] for (j, m) in sel)), pct(mean(tr.near[j] <= bb[m] for (j, m) in sel)))
    end
end

function step_section(io, b::BookFeed)
    g = best_grid(b, 5.0)
    g = g[:, findfirst(>(0), g[1, :]):end]          # до первого снимка стакан неизвестен
    all(>(0), g) || error("стакан неизвестен на части сетки времени")
    sd = std(diff((g[1, :] .+ g[2, :]) ./ 20))
    @printf(io, "\nШаг сетки. Ст. отклонение середины за 5 с: %.3f доллара (%d приращений)\n", sd, size(g, 2) - 1)
    println(io, "  шаг, долларов | ст. откл. в шагах | то же по середине укрупнённого стакана | спред 1 шаг, % времени | правило «не больше 2 шагов»")
    chosen = choose_step(sd)
    for s in STEPS26
        lo = fld.(g[1, :], s); hi = cld.(g[2, :], s)
        @printf(io, "  %13g | %17.2f | %38.2f | %22.1f | %s\n", s / 10, sd / (s / 10), std(diff((lo .+ hi) ./ 2)), pct(mean(hi .- lo .== 1)),
            s == chosen ? "ВЫБРАН" : s < chosen ? "нет" : "да, но крупнее нужного")
    end
    chosen == STEP26 || error("правило даёт другой шаг, чем STEP26")
end

function lot_section(io, tr::Orders26, d::RawData)
    v = Float64.(tr.v)
    big = v[v .>= BTC_LOT / 2]
    println(io, "\nОбъём ордера, доллары: 10% $(mul(quantile(v, 0.1))), 25% $(mul(quantile(v, 0.25))), медиана $(mul(med(v))), 75% $(mul(quantile(v, 0.75))), 90% $(mul(quantile(v, 0.9)))")
    @printf(io, "  меньше половины лота (%d долларов) %.1f%% ордеров, %.4f%% объёма; медиана остальных %.0f долларов\n", BTC_LOT ÷ 2, pct(mean(v .< BTC_LOT / 2)), 100 * sum(v[v .< BTC_LOT / 2]) / sum(v), med(big))
    vmax = max(1, round(Int, med(v) / BTC_LOT))
    @printf(io, "  Vmax по плану: медиана всех ордеров %.0f долларов -> %d лота. Для справки: в 2020 году Vmax = 25 брали по ордерам не меньше половины лота; здесь так вышло бы %.0f\n",
        med(v), vmax, med(d.vol[d.typ .== 1]))
    vmax == VMAX26 || error("правило даёт другой объём, чем VMAX26")
end

function conv_section(io, st::ConvStats, fs::FeedStats, d::RawData)
    big = st.trades - st.trades_small - st.trades_edge
    println(io, "\nПреобразование: событий $(length(d)): лимитных $(count(==(0), d.typ)), рыночных $(count(==(1), d.typ)), отмен $(count(==(2), d.typ)); фантомных строк $(count(phantom_mask(d)))")
    @printf(io, "  ордеров не меньше половины лота %d; первая цена попала в лучшую укрупнённую цену у %.2f%%, ещё и объёма хватает у %.2f%%\n", big, pct(st.price_ok / big), pct(st.full_ok / big))
    @printf(io, "  отброшены: мелкие %d (%.4f%% объёма), с ценой по другую сторону стакана %d (%.3f%% объёма); часть цен по другую сторону у %d\n",
        st.trades_small, 100st.usd_small / st.usd, st.trades_cross, 100st.usd_cross / st.usd, st.trades_clipped)
    @printf(io, "  добавлено ради сделок: лимитных %d на %.2f%% объёма сделок, отмен более выгодных цен %d\n", st.pre_limit, 100st.lots_pre_limit / st.lots_mo, st.pre_cancel)
    @printf(io, "  пятая от лучшей укрупнённая цена видна не целиком в %.2f%% случаев (сообщение × сторона), не видна совсем в %.4f%%\n", 100fs.part5 / 2fs.msgs, 100fs.blind5 / 2fs.msgs)
    @printf(io, "  стакан перекрещен %.3f%% времени; наибольшая пауза между сообщениями %.2f с; снимков %d, сверено %d, цен с расхождением %d; потеря сообщений возможна перед %d\n",
        100fs.crossed_us / 86.4e9, fs.pause_us / 1e6, fs.snaps, fs.compared, fs.snap_diff, fs.lost)
end

# ---- Поток ----

function flow_stats(d::RawData, t0, t1)
    idx = rows_between(d, t0, t1)
    secs = t1 - t0
    mo = [i for i in idx if d.typ[i] == 1]
    g = [i for i in (at(d, x) for x in t0:1.0:(t1-1)) if goodrow(d, i)]
    touch = vcat([d.depth[1, i] for i in g], [d.depth[2, i] for i in g])
    sp = [(d.ba[i] - d.bb[i]) ÷ TICK for i in g]
    # Середина на сетке h секунд: строка с негодным стаканом пропускается (в RTS они встречаются)
    moves(h) = std(diff([mid(d, i) for i in (at(d, x) for x in t0:h:t1) if goodrow(d, i)]))
    dt5 = [any(i -> d.typ[i] == 1, rows_between(d, x, x + 5)) for x in t0:5.0:(t1-5)]
    lots = sum(Int(d.vol[i]) for i in mo; init = 0) / secs
    return (ev = length(idx) / secs, tr = length(mo) / secs, lots, order = isempty(mo) ? NaN : med(d.vol[mo]), queue = med(touch), q10 = quantile(touch, 0.1),
        one = 100mean(sp .== 1), sp = mean(sp), sd5 = moves(5.0), sd300 = moves(300.0), empty5 = 100 * (1 - mean(dt5)), wait = med(touch) / (lots / 2))
end

function flow_line(io, name, x)
    @printf(io, "  %-10s событий/с %5.1f  сделок/с %5.2f  лотов сделок/с %6.1f  сделка: медиана %3.0f  у лучшей цены: медиана %5.0f, 10%% %5.0f  спред 1 шаг %5.1f%% времени  середина: ст.откл за 5 с %5.2f шага, за 5 мин %5.1f  5 с без сделок %4.1f%%\n",
        name, x.ev, x.tr, x.lots, x.order, x.queue, x.q10, x.one, x.sd5, x.sd300, x.empty5)
end

function compare_section(io, d26::RawData)
    d20 = load_btc(BTC_TRAIN)
    r = load_calib()
    cols = (("RTS 2014, 10–14 ч", flow_stats(r, T_OPEN, T_CALIB_END - 1)), ("BTC 21.10.2020", flow_stats(d20, BTC_T0 + 10, 86400.0 - 70)), ("BTC 01.11.2026", flow_stats(d26, 10.0, 86400.0 - 10)))
    println(io, "\nСравнение рынков (очередь, спред и движение цены — по секундной сетке; рыночный ордер меньше половины лота не считается)")
    @printf(io, "  %-52s %18s %18s %18s\n", "", first.(cols)...)
    for (name, k, f) in (("сделок в секунду", :tr, "%.2f"), ("событий в секунду", :ev, "%.1f"), ("медианная сделка, лотов", :order, "%.0f"), ("лотов сделок в секунду", :lots, "%.1f"),
        ("очередь у лучшей цены, медиана, лотов", :queue, "%.0f"), ("за сколько секунд сделки съедают такую очередь", :wait, "%.1f"),
        ("спред в среднем, шагов", :sp, "%.2f"), ("спред 1 шаг, % времени", :one, "%.1f"), ("середина: ст. отклонение за 5 с, шагов", :sd5, "%.2f"),
        ("середина: ст. отклонение за 5 мин, шагов", :sd300, "%.1f"), ("отрезков 5 с без единой сделки, %", :empty5, "%.1f"))
        @printf(io, "  %-52s %18s %18s %18s\n", name, (Printf.format(Printf.Format(f), getfield(x, k)) for (_, x) in cols)...)
    end
    println(io, "  лот: RTS — 1 контракт, BTC — 100 долларов; шаг: RTS — 10 пунктов, BTC 2020 — 0,5 доллара, BTC 2026 — $(STEP26 / 10) доллара (биржевой 0,1)")
end

# Чем исполняется заявка у лучшей цены: рыночными ордерами или встречной заявкой, цена которой до неё дошла. Второй прогон идёт по той же
# ленте без рыночных ордеров (они пропускаются, как фантомные строки; объём стакана дальше ведут снимки).
function fills_section(io, d26::RawData)
    println(io, "\nЧем исполняется заявка у лучшей цены (лесенка на одну цену, заявка живёт, окна 5 минут, шаг 5 с, прибыль не выводится)")
    for (name, load, V, t0, t1) in (("RTS 2014, 10–14 ч", load_calib, 5.0, T_OPEN, T_CALIB_END), ("BTC 21.10.2020", () -> load_btc(BTC_TRAIN), 25.0, 300.0, 86100.0),
        ("BTC 01.11.2026", () -> d26, VMAX26, 300.0, 86100.0))
        d = load()
        ph = phantom_mask(d)
        filled(mask) = [run_window(ladder_strategy(V, 1, 0, Inf, true), d, mask, T, 60, 5.0; c = 0.0, G = 50.0, Vmax = V).fills for T in t0:300.0:(t1-300)]
        x, y = filled(ph), filled(ph .| (d.typ .== 1))
        mo = [sum(Int(d.vol[i]) for i in rows_between(d, T, T + 300) if d.typ[i] == 1; init = 0) for T in t0:300.0:(t1-300)]
        @printf(io, "  %-18s Vmax %2.0f: исполнено на окно %6.1f лота (%.1f от Vmax) при %.0f лотах рыночных ордеров; без рыночных ордеров осталось бы %6.1f (%.0f%%)\n",
            name, V, mean(x), mean(x) / V, mean(mo), mean(y), 100sum(y) / sum(x))
    end
end

# Исполнения лесенки у лучшей цены: то же, что run_window с delay=0, но возвращается журнал (строка, сторона, цена, объём)
function touch_fills(d, ph, T0; V = VMAX26, N = 60, dt = 5.0)
    rows = rows_between(d, T0, T0 + N * dt)
    base, L = window_grid(d, rows)
    b = book_from_snapshot(d, first(rows), base, L)
    w = Wallet(0.0, 0.0)
    sy = SyncState(level(base, d.bb[first(rows)]), level(base, d.ba[first(rows)]), 0.0)
    ob = own_bounds(b)
    lg = FillLog()
    strat = ladder_strategy(V, 1, 0, Inf, true)
    i = first(rows)
    for k in 0:(N-1)
        k < N - 1 && apply_action!(strat(StratInput(b, w, N - k, 1)), b, w, 0.0, 50.0, k + 1, V, RunStats())
        ob = own_bounds(b)
        while i <= last(rows) && d.t[i] < T0 + (k + 1) * dt
            ph[i] || replay_row!(b, w, d, i, base, 0.0, sy, ob, lg, :prop)
            i < length(d) && !(ph[i+1] && d.typ[i+1] == 2) && sync_snapshot!(b, d, i + 1, base, sy, :prop)
            i += 1
        end
        ob = own_bounds(b)
    end
    return lg.idx
end

# Что меняет сетка 5 долларов: середина и лучшие цены укрупнённого стакана против настоящих
function grid_section(io, d::RawData, b::BookFeed)
    F = FullBook(Int(minimum(b.p)), Int(maximum(b.p)), STEP26)
    bb = zeros(length(b.mt)); ba = zeros(length(b.mt))            # настоящие лучшие цены после сообщения, доллары
    for m in eachindex(b.mt)
        apply_msg!(F, b, m)
        bb[m] = (F.lo + F.bb - 1) / 10; ba[m] = (F.lo + F.ba - 1) / 10
    end
    tm = accumulate(max, b.mt)
    u = TICK / (STEP26 / 10)                                       # единиц цены в долларе
    fine(m) = u * (bb[m] + ba[m]) / 2
    ph = phantom_mask(d)
    s = zeros(4); vol = 0.0; cross = 0.0; n = 0
    for T0 in 300.0:300.0:86100.0
        idx = touch_fills(d, ph, T0)
        r = run_window(ladder_strategy(VMAX26, 1, 0, Inf, true), d, ph, T0, 60, 5.0; c = 0.0, G = 50.0, Vmax = VMAX26, delay = 0)
        sum(x -> x[4], idx; init = 0.0) ≈ r.fills || error("журнал исполнений разошёлся с run_window")
        for (j, side, p, x) in idx
            sg = side == 2 ? 1.0 : -1.0
            us = round(Int64, 1e6d.t[j])
            m0 = searchsortedfirst(tm, us) - 1                     # состояние до события
            m10 = searchsortedlast(tm, us + 10_000_000)
            j10 = min(searchsortedfirst(d.t, d.t[j] + 10.0), length(d))
            s .+= x * sg .* (p .- ((d.bb[j] + d.ba[j]) / 2, fine(m0), (d.bb[j10] + d.ba[j10]) / 2, fine(m10)))
            vol += x; n += 1
            cross += d.typ[j] == 1 ? 0.0 : x
        end
    end
    s ./= vol
    g = [at(d, x) for x in 10.0:1.0:86390.0]
    k = [searchsortedfirst(tm, round(Int64, 1e6d.t[i])) - 1 for i in g]
    slip = (mean(u .* bb[k] .- d.bb[g]) + mean(d.ba[g] .- u .* ba[k])) / 2
    println(io, "\nИскажения от сетки 5 долларов (заявка у лучшей укрупнённой цены, Vmax $(Int(VMAX26)), $n исполнений за день; единица цены = 0,5 доллара)")
    @printf(io, "  выгода исполнения на лот в момент сделки: по середине укрупнённого стакана %+.2f, по настоящей %+.2f единицы\n", s[1], s[2])
    @printf(io, "  то же через 10 с: %+.2f и %+.2f; изменение за 10 с: %+.2f и %+.2f\n", s[3], s[4], s[3] - s[1], s[4] - s[2])
    over = (s[1] - s[3]) - (s[2] - s[4])
    @printf(io, "  значит, падение выгоды, которое проверяет Г3, сетка %s на %.2f единицы на лот\n", over > 0 ? "завышает" : "занижает", abs(over))
    @printf(io, "  доля объёма, исполненного не рыночным ордером, а встречной заявкой (цена дошла до нашей): %.0f%%\n", 100cross / vol)
    @printf(io, "  закрытие по лучшей укрупнённой цене хуже настоящей лучшей цены в среднем на %.2f единицы на лот: здесь прибыль занижена\n", slip)
end

function main26()
    io = IOBuffer()
    println(io, "BTCUSD, 1 ноября 2026 (обучающий день, $(["понедельник", "вторник", "среда", "четверг", "пятница", "суббота", "воскресенье"][dayofweek(Date(BTC26_TRAIN))])). Лот $BTC_LOT долларов, шаг сетки $(STEP26 / 10) доллара.\n")
    b = read_book26(BTC26_TRAIN)
    tr = read_trades26(BTC26_TRAIN)
    feed_section(io, b, tr)
    step_section(io, b)
    c, st, fs = to_events26(b, tr)
    d = load_btc26(BTC26_TRAIN)
    all(getfield(d, f) == getfield(c, f) for f in fieldnames(RawData)) || error("файл btc26/btc_$BTC26_TRAIN.bin.gz собран другой версией кода")
    lot_section(io, tr, d)
    conv_section(io, st, fs, d)
    ph = phantom_mask(d)
    n, mis, lots = recon_rate(d, ph, 14 * 3600.0, 16 * 3600.0)
    @printf(io, "  стакан replay.jl против снимка следующей строки, 14:00–16:00: строк %d, расхождение на уже известных ценах в %d (%.3f%%), %.3f лота на строку\n", n, mis, pct(mis / n), lots / n)
    grid_section(io, d, b)
    b = nothing; tr = nothing; c = nothing
    GC.gc()
    compare_section(io, d)
    fills_section(io, d)
    println(io, "\nПоток по часам")
    flow_line(io, "весь день", flow_stats(d, 10.0, 86400.0 - 10))
    for h in 0:23
        flow_line(io, @sprintf("%02d:00", h), flow_stats(d, max(3600.0h, 10.0), min(3600.0 * (h + 1), 86400.0 - 10)))
    end
    pool = full_day_pool(d, 5.0)
    println(io, "\nСценарии бутстрапа, пул — весь день, окна 5 с (сравнение на том же дне, на котором построен пул)")
    @printf(io, "  окон %d, событий %d, медиана 5-й цены %.0f лотов, медиана b1+a1 %.0f; окон с движением за сетку дерева (12 шагов) за 10 с: %.2f%%\n", length(pool.ranges), length(pool.ev), pool.deep_fill, pool.touch_med,
        pct(mean(abs(mid(d, at(d, x + 10)) - mid(d, at(d, x))) > 12 for x in 10.0:5.0:86380.0)))
    scenario_check(io, d, pool, "весь день", 10.0, 86390.0, 5.0)
    println(io, "\nОкна run_window по 5 минут за весь день, шаг 5 с, комиссия 0 (прибыль намеренно не выводится)")
    wins = collect(300.0:300.0:86100.0)
    rn = [length(rows_between(d, T, T + 300)) for T in wins]
    @printf(io, "  окон %d, событий в окне: медиана %.0f, наибольшее %d; сделок в окне: медиана %.0f, наименьшее %d\n", length(wins), med(rn), maximum(rn),
        med([count(i -> d.typ[i] == 1, rows_between(d, T, T + 300)) for T in wins]), minimum(count(i -> d.typ[i] == 1, rows_between(d, T, T + 300)) for T in wins))
    run_window(ladder_strategy(1.0, 1, 0, Inf, true), d, ph, wins[1], 60, 5.0; c = 0.0, G = 50.0, Vmax = 1.0)
    for (name, V, strat) in (("без торговли", VMAX26, no_trade),
        (("у лучшей цены, Vmax $V, " * (p ? "живёт" : "переставляется"), Float64(V), ladder_strategy(Float64(V), 1, 0, Inf, p)) for V in (3, 25) for p in (true, false))...)
        tm = Float64[]; fl = 0.0; dr = 0.0; zero_wins = 0
        for T in wins
            push!(tm, @elapsed x = run_window(strat, d, ph, T, 60, 5.0; c = 0.0, G = 50.0, Vmax = V))
            fl += x.fills; dr += x.drift; zero_wins += x.fills == 0
        end
        @printf(io, "  %-42s время окна: медиана %.3f с, наибольшее %.3f с; исполнено на окно %6.2f лота = %5.2f от Vmax; окон без исполнений %5.1f%%; поправка сверки %.2f лота на строку\n",
            name, med(tm), maximum(tm), fl / length(wins), fl / length(wins) / V, 100zero_wins / length(wins), dr / sum(rn))
    end
    s = String(take!(io))
    print(s)
    write(joinpath(@__DIR__, "describe_$BTC26_TRAIN.txt"), s)
    println("память до $(round(Int, Sys.maxrss() / 2^20)) МБ")
end
main26()
