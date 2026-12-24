# Описание потока BTCUSD за обучающий день 21 октября 2020 и качество преобразования в события.
#   ./jl.sh btc/describe.jl      -> btc/describe_2020-10-21.txt
# День 22 октября скрипт не читает: его статистики не должны быть известны до заморозки настроек.
include(joinpath(@__DIR__, "..", "sddp_strategy.jl"))
include(joinpath(@__DIR__, "..", "btc_data.jl"))
using Statistics

pct(x) = round(100x; digits = 2)
med(x) = median(Float64.(x))
at(d, x) = min(searchsortedfirst(d.t, x), length(d))
mid(d, i) = (d.bb[i] + d.ba[i]) / 2 / TICK

# ---- Что значат поля CSV: числа, на которых держатся утверждения в шапке btc_data.jl ----
function field_checks(io, b::BybitDay)
    n = length(b.lt)
    vol_at(i, p) = p <= b.bp[1, i] ? (p < b.bp[10, i] ? -1 : snap_vol(b, i, -1, p)) : p >= b.ap[1, i] ? (p > b.ap[10, i] ? -1 : snap_vol(b, i, 1, p)) : 0
    println(io, "Поля CSV ($(b.nlines) строк: $n сообщений стакана, $(length(b.tt)) сделок)")
    own = 0; seen = 0
    hit = zeros(Int, 2); cnt = zeros(Int, 2)
    for i in 1:(n-1)
        v0 = vol_at(i, b.lp[i]); v1 = vol_at(i + 1, b.lp[i])
        v0 >= 0 && (seen += 1; own += v0 == b.lv[i])
        v1 >= 0 && (k = b.hid[i] + 1; cnt[k] += 1; hit[k] += v1 == b.lv[i])
    end
    @printf(io, "  volume строки стакана совпал с объёмом цены price в своём снимке: %.2f%%; в следующем снимке: %.2f%% при lob_actual=0, %.2f%% при lob_actual=1\n", pct(own / seen), pct(hit[1] / cnt[1]), pct(hit[2] / cnt[2]))
    @printf(io, "  доля lob_actual=1 %.1f%%; промежуток до следующего сообщения, медиана: %.0f мс при lob_actual=0, %.0f мс при 1\n", pct(mean(b.hid)),
        med(diff(b.lt)[.!b.hid[1:end-1]]) / 1e6, med(diff(b.lt)[b.hid[1:end-1]]) / 1e6)
    # Сторона сделки: снимок строки, предшествующей по времени биржи
    k = [searchsortedlast(b.lt, t) for t in b.tt]
    ok = [k[j] > 0 && b.tlo[j] == b.thi[j] for j in eachindex(k)]
    for s in (1, -1)
        sel = [j for j in eachindex(k) if ok[j] && b.td[j] == s]
        @printf(io, "  trade_dir=%+d (агрессор %s): цена не ниже лучшего аска в %.1f%%, не выше лучшего бида в %.1f%%\n", -s, s == 1 ? "покупает" : "продаёт",
            pct(mean(b.tlo[j] >= b.ap[1, k[j]] for j in sel)), pct(mean(b.tlo[j] <= b.bp[1, k[j]] for j in sel)))
    end
    # Запаздывание стакана относительно сделки: одиночные сделки, ни одной другой ближе 150 мс, пропущенных сообщений рядом нет
    println(io, "  одиночные сделки, доля точного падения объёма на их размер в сообщении m (первом после сделки) и в m+1, по запаздыванию m:")
    for (a, z) in ((0, 5), (5, 7), (7, 10), (10, 15), (15, 20), (20, 30))
        c = 0; e0 = 0; e1 = 0
        for j in 2:(length(b.tt)-1)
            (b.tt[j] - b.tt[j-1] > 150_000_000 && b.tt[j+1] - b.tt[j] > 150_000_000 && b.tlo[j] == b.thi[j] && b.tv[j] > 200) || continue
            m = searchsortedfirst(b.lt, b.tt[j])
            (2 <= m <= n - 2 && !b.hid[m-1] && a <= (b.lt[m] - b.tt[j]) / 1e6 < z) || continue
            f(i) = snap_vol(b, i, Int(b.td[j]), b.tlo[j])
            c += 1
            e0 += f(m) - f(m + 1) == b.tv[j]
            e1 += f(m + 1) - f(m + 2) == b.tv[j]
        end
        @printf(io, "    %2d–%2d мс: сделок %5d, m %.1f%%, m+1 %.1f%%\n", a, z, c, pct(e0 / c), pct(e1 / c))
    end
end

function lot_table(io, b::BybitDay)
    v = Float64.(b.tv)
    println(io, "Размер лота: доля сделок меньше половины лота, их доля в объёме, медиана остальных сделок и объёма у лучшей цены в лотах")
    touch = med(vcat(b.bv[1, :], b.av[1, :]))
    for lot in (10, 50, 100, 200, 500, 1000)
        small = v .< lot / 2
        @printf(io, "  %4d долларов: %5.2f%% сделок, %.4f%% объёма; сделка %4.0f, у лучшей цены %6.0f\n", lot, pct(mean(small)), 100 * sum(v[small]) / sum(v), med(round.(v[.!small] ./ lot, RoundNearestTiesUp)), touch / lot)
    end
    @printf(io, "  выбран лот %d долларов; медианная сделка по всем, включая мелкие, %.0f долларов\n", BTC_LOT, med(v))
end

function conversion(io, st::ConvStats, d::RawData, b::BybitDay)
    big = st.trades - st.trades_small - st.trades_edge
    println(io, "Преобразование: событий $(length(d)): лимитных $(count(==(0), d.typ)), рыночных $(count(==(1), d.typ)), отмен $(count(==(2), d.typ)); фантомных строк $(count(phantom_mask(d)))")
    @printf(io, "  сделок не меньше половины лота %d; первая цена равна лучшей цене снимка у %.2f%%, ещё и объёма хватает у %.2f%%\n", big, pct(st.price_ok / big), pct(st.full_ok / big))
    @printf(io, "  отброшены: мелкие %d (%.4f%% объёма), с ценой по другую сторону стакана %d (%.3f%% объёма); часть цен по другую сторону у %d\n",
        st.trades_small, 100st.usd_small / st.usd, st.trades_cross, 100st.usd_cross / st.usd, st.trades_clipped)
    @printf(io, "  добавлено ради сделок: лимитных %d на %.2f%% объёма сделок, отмен более выгодных цен %d\n", st.pre_limit, 100st.lots_pre_limit / st.lots_mo, st.pre_cancel)
    pos = assign_trades(b) .÷ 2
    first_after = [searchsortedfirst(b.lt, t) for t in b.tt]
    lag = [(b.lt[clamp(p, 1, length(b.lt))] - t) / 1e6 for (p, t) in zip(pos, b.tt)]
    @printf(io, "  сообщение, в которое попала сделка, позже первого после неё больше чем на 5 штук у %.2f%% сделок; запаздывание больше 100 мс у %.2f%%\n",
        pct(mean(pos .- first_after .> 5)), pct(mean(lag .> 100)))
end

# Как recon() в run_real.jl: стакан симулятора после строки против снимка следующей строки на уровнях, уже бывших видимыми
function recon_rate(d, ph, T0, T1)
    rows = rows_between(d, T0, T1)
    base, L = window_grid(d, rows)
    b = book_from_snapshot(d, first(rows), base, L)
    w = Wallet(0.0, 0.0)
    sy = SyncState(level(base, d.bb[first(rows)]), level(base, d.ba[first(rows)]), 0.0)
    ob = own_bounds(b)
    lg = FillLog()
    kb = falses(L); ka = falses(L)
    n = 0; mis = 0; lots = 0.0
    for i in rows
        for k in 0:4
            l = level(base, d.bb[i]) - k; 1 <= l <= L && (kb[l] = true)
            l = level(base, d.ba[i]) + k; 1 <= l <= L && (ka[l] = true)
        end
        ph[i] || replay_row!(b, w, d, i, base, 0.0, sy, ob, lg, :prop)
        j = i + 1
        (j <= length(d) && !(ph[j] && d.typ[j] == 2)) || continue
        this = 0.0
        for k in 0:4
            l = level(base, d.bb[j]) - k; 1 <= l <= L && kb[l] && (this += abs(extvol(b.bid[l]) - d.depth[2k+1, j]))
            l = level(base, d.ba[j]) + k; 1 <= l <= L && ka[l] && (this += abs(extvol(b.ask[l]) - d.depth[2k+2, j]))
        end
        n += 1; mis += this > 1e-6; lots += this
        sync_snapshot!(b, d, j, base, sy, :prop)
    end
    return n, mis, lots
end

function flow(io, d::RawData, name, t0, t1)
    idx = rows_between(d, t0, t1)
    secs = t1 - t0
    mo = [i for i in idx if d.typ[i] == 1]
    grid = [at(d, x) for x in t0:1.0:(t1-1)]       # по времени, а не по строкам
    sp = [(d.ba[i] - d.bb[i]) ÷ TICK for i in grid]
    moves(h) = std(diff([mid(d, at(d, x)) for x in t0:h:t1]))
    touch = vcat([d.depth[1, i] for i in grid], [d.depth[2, i] for i in grid])
    @printf(io, "  %-12s событий/с %5.1f  сделок/с %5.2f  лотов сделок/с %6.1f  сделка: медиана %3.0f  у лучшей цены: медиана %6.0f, 10%% %5.0f  спред 1 шаг %5.1f%% времени  середина: ст.откл за 5 с %5.2f шага, за 5 мин %5.1f  цены %.1f..%.1f\n",
        name, length(idx) / secs, length(mo) / secs, sum(Int(d.vol[i]) for i in mo) / secs, med(d.vol[mo]), med(touch), quantile(touch, 0.1), pct(mean(sp .== 1)),
        moves(5.0), moves(300.0), minimum(d.bb[i] for i in idx) / 20, maximum(d.ba[i] for i in idx) / 20)
end

# Сценарии из пула против реальности, как во второй части recon() в run_real.jl
function scenario_check(io, d, pool, name, a, z, dt)
    rng = MersenneTwister(1)
    sel = rand(rng, collect(a:dt:(z-6dt)), 1000)
    for H in (1, 3)
        rl = Float64[]; rs = Float64[]; sm = Float64[]; ss = Float64[]
        for T in sel
            i = at(d, T); j = at(d, T + H * dt)
            m0 = (d.bb[i] + d.ba[i]) / 2
            push!(rl, ((d.bb[j] + d.ba[j]) / 2 - m0) / TICK)
            push!(rs, (d.ba[j] - d.bb[j]) / TICK)
            base, L = window_grid(d, i:i; margin = 60)
            x = book_from_snapshot(d, i, base, L)
            for h in 1:H
                bb, ba, b1, a1 = top_state(x)
                win = draw_window(rng, pool, ba - bb, b1, a1; conditional = true)
                x, anchor = window_start_book(x, pool, win)
                foreach(ev -> apply_event!(x, Wallet(0.0, 0.0), ev, 0.0; cross_own = true), window_events(pool, win, anchor, L))
            end
            bb, ba, _, _ = top_state(x)
            (bb > 0 && ba <= L) || continue
            push!(sm, ((x.C[bb] + x.C[ba]) / 2 - m0) / TICK)
            push!(ss, ba - bb)
        end
        @printf(io, "  %s, %g с: реальность ст.откл %.2f шага, спред %.2f | сценарии ст.откл %.2f, спред %.2f (сценариев %d из %d)\n", name, H * dt, std(rl), mean(rs), std(sm), mean(ss), length(sm), length(sel))
    end
end

function main()
    io = IOBuffer()
    println(io, "BTCUSD, 21 октября 2020 (обучающий день). Лот $BTC_LOT долларов, шаг цены 0,5 доллара.\n")
    raw = read_bybit(BTC_TRAIN)
    field_checks(io, raw)
    lot_table(io, raw)
    c, st, _ = to_events(raw)
    d = load_btc(BTC_TRAIN)
    all(getfield(d, f) == getfield(c, f) for f in fieldnames(RawData)) || error("файл btc_2020-10-21.bin.gz собран другой версией кода")
    conversion(io, st, d, raw)
    raw = nothing; c = nothing
    ph = phantom_mask(d)
    n, mis, lots = recon_rate(d, ph, 14 * 3600.0, 16 * 3600.0)
    @printf(io, "  стакан replay.jl против снимка следующей строки, 14:00–16:00: строк %d, расхождение на уже известных уровнях в %d (%.3f%%), %.3f лота на строку\n\n", n, mis, pct(mis / n), lots / n)
    println(io, "Поток (глубина, спред и движение цены — по секундной сетке времени)")
    flow(io, d, "весь день", BTC_T0 + 10, 86400.0 - 70)
    flow(io, d, "пул", BTC_POOL...)
    flow(io, d, "оценка", BTC_VAL[1], BTC_VAL[2] - 70)
    for h in 0:23
        flow(io, d, @sprintf("%02d:00", h), max(h * 3600.0, BTC_T0 + 10), min((h + 1) * 3600.0, 86400.0 - 70))
    end
    r = load_calib()
    mo = [i for i in 1:length(r) if r.typ[i] == 1]
    g = [i for i in (at(r, x) for x in T_OPEN:1.0:(T_CALIB_END-1)) if goodrow(r, i)]
    rt = med(vcat([r.depth[1, i] for i in g], [r.depth[2, i] for i in g]))
    qb = med(d.vol[d.typ .== 1])
    g = [at(d, x) for x in (BTC_T0+10):1.0:86330.0]
    bt = med(vcat([d.depth[1, i] for i in g], [d.depth[2, i] for i in g]))
    println(io, "\nПредел объёма: доля медианной сделки и медианной очереди у лучшей цены")
    @printf(io, "  RTS 10:00–14:00: сделка %.0f, очередь %.0f; ", med(r.vol[mo]), rt)
    foreach(V -> @printf(io, " Vmax %d: %.2f и %.1f%%;", V, V / med(r.vol[mo]), 100V / rt), (1, 5, 10))
    @printf(io, "\n  BTC: сделка %.0f (после отбрасывания мелких), очередь %.0f; ", qb, bt)
    foreach(V -> @printf(io, " Vmax %d: %.2f и %.2f%%;", V, V / qb, 100V / bt), (5, 25, 50))
    println(io, "\n\nСценарии бутстрапа, пул 21 октября 00:03–14:00, окна 5 с")
    pool = FlowPool(d, BTC_POOL..., 5.0)
    @printf(io, "  окон %d, событий %d, медиана 5-го уровня %.0f лотов, медиана b1+a1 %.0f\n", length(pool.ranges), length(pool.ev), pool.deep_fill, pool.touch_med)
    scenario_check(io, d, pool, "00:03–14:00", BTC_POOL..., 5.0)
    scenario_check(io, d, pool, "14:00–24:00", BTC_VAL[1], BTC_VAL[2] - 70, 5.0)
    println(io, "\nОкна run_window по 5 минут, 14:00–23:55, шаг 5 с, комиссия 0 (прибыль намеренно не выводится)")
    wins = collect(BTC_VAL[1]:300.0:(BTC_VAL[2]-600))
    rn = [length(rows_between(d, T, T + 300)) for T in wins]
    @printf(io, "  окон %d, событий в окне: медиана %.0f, наибольшее %d\n", length(wins), med(rn), maximum(rn))
    run_window(ladder_strategy(1.0, 1, 0, Inf, true), d, ph, wins[1], 60, 5.0; c = 0.0, G = 50.0, Vmax = 1.0)
    for (name, V, strat) in (("без торговли", 25.0, no_trade), (("лесенка у лучшей цены, Vmax $V", Float64(V), ladder_strategy(Float64(V), 1, 0, Inf, true)) for V in (5, 25, 50, 500))...)
        tm = Float64[]; fl = 0.0; po = 0.0; vol = 0.0; dr = 0.0
        for T in wins
            push!(tm, @elapsed x = run_window(strat, d, ph, T, 60, 5.0; c = 0.0, G = 50.0, Vmax = V))
            fl += x.fills; po += x.stats.posted; vol += x.vol; dr += x.drift
        end
        @printf(io, "  %-34s время окна: медиана %.3f с, наибольшее %.3f с; исполнено лотов на окно %7.1f = %.2f от Vmax; поправка сверки %.2f лота на строку\n",
            name, med(tm), maximum(tm), fl / length(wins), fl / length(wins) / V, dr / sum(rn))
    end
    s = String(take!(io))
    print(s)
    write(joinpath(@__DIR__, "describe_2020-10-21.txt"), s)
end
main()
