# Проверка загрузчика BTC 2026.
#   julia test_btc26.jl         разбор, преобразование на лентах, собранных вручную и случайно, готовый файл 1 ноября
#   julia test_btc26.jl full    то же и сверка событий 1 ноября с исходными обновлениями независимым воспроизведением
# День 1 декабря здесь не читается.
# Воспроизведение событий на словарях (replay_dicts!, events) берётся из test_btc.jl; его собственные проверки не выполняются.
include(ex -> ex isa Expr && ex.head in (:macrocall, :if) ? nothing : ex, "test_btc.jl")
include("btc26_data.jl")
include("pools.jl")

const DAY26 = "2026-11-01"
us(t) = midnight_us(DAY26) + round(Int64, 1e6t)
usd(x) = x == floor(x) ? string(Int(x)) : string(round(x; digits = 1))
book_row(t, side, p, a; snap = false, lt = t + 0.035) = "bybit,BTCUSD,$(us(t)),$(us(lt)),$snap,$side,$(usd(p)),$a"
trade_row(t, side, p, a) = "bybit,BTCUSD,$(us(t)),$(us(t + 0.035)),id,$side,$(usd(p)),$a"
const BHEAD = "exchange,symbol,timestamp,local_timestamp,is_snapshot,side,price,amount"
const THEAD = "exchange,symbol,timestamp,local_timestamp,id,side,price,amount"
book_of(lines) = parse_book26(IOBuffer(join([BHEAD; lines], "\n") * "\n"), DAY26)
trades_of(lines) = parse_trades26(IOBuffer(join([THEAD; lines], "\n") * "\n"), DAY26)
# Снимок: по 50 цен через d долларов, на каждой 1000 долларов
snapshot(t; bid = 1002.0, ask = 1003.0, d = 1.0, a = 1000, lt = t + 0.035) =
    [[book_row(t, "bid", bid - d * k, a; snap = true, lt) for k in 0:49]; [book_row(t, "ask", ask + d * k, a; snap = true, lt) for k in 0:49]]
convert26(book, trades = String[]; kw...) = to_events26(book_of(book), trades_of(trades); kw...)

@testset "разбор CSV" begin
    b = book_of([book_row(1.0, "bid", 77407, 5), book_row(1.0, "ask", 77407.3, 0), book_row(1.02, "ask", 77407.3, 7),
        "bybit,BTCUSD,1,2,false,bid,77407.35,5", "bybit,BTCUSD,1,2,false,bid,77407", "bybit,ETHUSD,1,2,false,bid,77407,5",
        "bybit,BTCUSD,1,2,false,bid,77407,5.5", "bybit,BTCUSD,1,2,maybe,bid,77407,5", "bybit,BTCUSD,1,2,false,mid,77407,5", "мусор", ""])
    @test b.nlines == 11 && b.nbad == 8 && b.mt == [1_000_000, 1_020_000] && b.first == [1, 3, 4]
    @test b.p == [774070, 774073, 774073] && b.a == [5, 0, 7] && b.side == [1, -1, -1] && !any(b.snap) && b.back == 0
    @test read_price(codeunits("100.50,"), 1) == (1005, 8) && read_price(codeunits("100."), 1)[1] == 1000 && read_price(codeunits(".5"), 1)[1] == -1
    # Два снимка подряд — два сообщения; строки одного снимка — одно
    b = book_of([snapshot(1.0); snapshot(1.0; lt = 2.0); book_row(0.9, "bid", 1002, 5); book_row(0.8, "bid", 1002, 5)])
    @test b.snap == [true, true, false, false] && b.back == 1       # после снимка время вправе вернуться, дальше — нет
    # Строки одного ордера складываются, near и far — лучшая и худшая для агрессора цены
    q = trades_of([trade_row(1.0, "buy", 100.5, 40), trade_row(1.0, "buy", 101, 60), trade_row(1.0, "sell", 100, 7), trade_row(1.0, "sell", 99, 8),
        trade_row(1.001, "sell", 100, 9), "bybit,BTCUSD,1,2,id,buy,100,0", "bybit,BTCUSD,1,2,id,none,100,5"])
    @test q.t == [1_000_000, 1_000_000, 1_001_000] && q.s == [1, -1, -1] && q.v == [100, 15, 9] && q.nbad == 2
    @test q.near == [1005, 1000, 1000] && q.far == [1010, 990, 1000]
    @test_throws ErrorException parse_book26(IOBuffer("a,b\n"), DAY26)
end

@testset "правило выбора шага" begin
    @test choose_step(0.2) == 1 && choose_step(0.21) == 5 && choose_step(4.0) == 20 && choose_step(4.01) == 50 && choose_step(10.0) == 50 && choose_step(90.0) == 500
end

# Снимок: биды 1002..953, аски 1003..1052, шаг 5 долларов. Укрупнённые биды: 1000 — 30 лотов, 995, 990, ... 955 — по 50, 950 видна частично
# (954, 953). Аски: 1005 — 30 лотов, 1010, ... 1050 — по 50, 1055 частично. Цена 1000 в единицах RawData — 2000.
@testset "события на бумаге" begin
    s0 = snapshot(1.0)
    b(t, p, a) = book_row(t, "bid", p, a)
    a(t, p, v) = book_row(t, "ask", p, v)
    # Перестановка внутри укрупнённой цены событий не даёт; вход новой 50-й цены — тоже
    d, _, fs = convert26([s0; b(1.02, 1001, 0); b(1.02, 1000, 2000); b(1.02, 952, 1000); b(1.04, 1002, 1300)])
    @test events(d) == [(0, 1, 2000, 3)] && d.t ≈ [1.04] && fs.not_full == 0
    @test (d.bb[1], d.ba[1]) == (2000, 2010) && d.depth[:, 1] == [30, 30, 50, 50, 50, 50, 50, 50, 50, 50]     # снимок до события
    # Сделка: рыночный ордер в своё время, отмены на его объём нет
    d, st, _ = convert26([s0; a(1.02, 1003, 700)], [trade_row(1.015, "buy", 1003, 300)])
    @test events(d) == [(1, 1, 2010, 3)] && d.t ≈ [1.015] && st.price_ok == st.full_ok == 1
    # Сделка за 1 мс до сообщения учтена следующим; раньше уже показанного сообщения она в ленту не встаёт
    d, _, _ = convert26([s0; b(1.02, 1002, 1200); a(1.04, 1003, 700)], [trade_row(1.019, "buy", 1003, 300)])
    @test events(d) == [(0, 1, 2000, 2), (1, 1, 2010, 3)] && d.t ≈ [1.02, 1.02]
    # Сделка через две укрупнённые цены: предел — худшая, 1003..1005 съедены целиком, с 1006 взято 500
    d, _, _ = convert26([s0; [a(1.02, p, 0) for p in 1003:1005]; a(1.02, 1006, 500); [a(1.02, p, 1000) for p in 1053:1055]],
        [[trade_row(1.01, "buy", p, 1000) for p in 1003:1005]; trade_row(1.01, "buy", 1006, 500)])
    @test events(d) == [(1, 1, 2020, 35)]
    # Лучшая укрупнённая цена снята
    d, _, _ = convert26([s0; [b(1.02, p, 0) for p in 1000:1002]; [b(1.02, p, 1000) for p in 950:952]; b(1.04, 999, 900)])
    @test events(d) == [(2, 1, 2000, 30), (2, 1, 1990, 1)] && d.bb == [2000, 1990]
    # Округление: бид 1002,9 и аск 1003 попадают в 1000 и 1005; бид ровно на сетке остаётся на ней, аск тоже
    d, _, _ = convert26([s0; b(1.02, 1002.9, 700); b(1.02, 953, 0)])
    @test events(d) == [(0, 1, 2000, 7)]
    d, _, _ = convert26([snapshot(1.0; bid = 1000.0, ask = 1000.1); a(1.02, 1000.1, 0); a(1.02, 1050.1, 1000)])
    @test events(d) == [(2, -1, 2010, 10)] && (d.bb[1], d.ba[1]) == (2000, 2010)
    # Мелкая сделка отброшена, её след в стакане — изменение меньше лота — тоже; невозможная сделка отброшена
    d, st, _ = convert26([s0; a(1.02, 1003, 960); b(1.04, 1002, 1100)], [trade_row(1.01, "buy", 1003, 40), trade_row(1.03, "sell", 1008, 500)])
    @test events(d) == [(0, 1, 2000, 1)] && st.trades_small == 1 && st.trades_cross == 1
    # Обновления до первого снимка и до полуночи событий не дают, сделка до первого сообщения дня — тоже
    d, st, _ = convert26([b(0.98, 1002, 5); snapshot(-0.2); b(-0.1, 1002, 1500); b(1.02, 1002, 1600)], [trade_row(-0.15, "sell", 1002, 300)])
    @test events(d) == [(0, 1, 2000, 1)] && d.depth[1, 1] == 35 && st.trades_edge == 1
end

@testset "снимки посреди дня" begin
    b(t, p, a; lt = t + 0.035) = book_row(t, "bid", p, a; lt)
    day = [snapshot(1.0); b(1.02, 1002, 1200); b(1.04, 1002, 1500)]
    # Снимок с более ранним временем и повтор обновлений: второй раз события не выпускаются
    again = [snapshot(1.0; lt = 2.0); b(1.02, 1002, 1200; lt = 2.0); b(1.04, 1002, 1500; lt = 2.0)]
    d, _, fs = convert26([day; again; b(1.06, 1002, 1000)])
    @test events(d) == [(0, 1, 2000, 2), (0, 1, 2000, 3), (2, 1, 2000, 5)] && fs.replayed == 2 && fs.compared == 1 && fs.snap_diff == 0 && fs.lost == 0
    # Повтор, который не сошёлся с накопленным стаканом, замечен
    _, _, fs = convert26([day; again[1:end-1]; b(1.04, 1002, 1400; lt = 2.0)])
    @test fs.compared == 1 && fs.snap_diff == 1
    # Снимок после потери связи: всё, что изменилось, — события со временем снимка
    d, _, fs = convert26([day; snapshot(5.0; a = 1100)])
    @test check_events(d) == 0 && all(d.t[3:end] .≈ 5.0) && fs.lost == 1
    # Стакан целиком ушёл вверх или вниз: сторона нигде не пустеет и не пересекается с другой
    for x in (-200.0, -30.0, -4.0, 4.0, 30.0, 200.0)
        d, _, _ = convert26([day; snapshot(5.0; bid = 1002 + x, ask = 1003 + x); b(5.02, 1002 + x, 1500)])
        @test check_events(d) == 0 && d.bb[end] == 10 * fld(1002 + x, 5) && d.ba[end] == 10 * cld(1003 + x, 5) && d.vol[end] == 5
        @test d.depth[1:2, end] == [10 * length(5fld(1002 + x, 5):(1002+x)), 10 * length((1003+x):5cld(1003 + x, 5))]
    end
end

# Частично видимая цена. Цены через 0,4 доллара: видно 19,6 доллара, пятая укрупнённая цена видна не целиком.
@testset "частично видимая цена" begin
    lv(k) = 1002.0 - 0.4k
    s = snapshot(1.0; d = 0.4)      # биды 1002,0 ... 982,4: в 995 входят 12 цен, в 980 — только 7
    d, _, fs = convert26([s; book_row(1.02, "bid", 1002, 1100)])
    @test d.depth[1:2:9, 1] == [60, 120, 130, 120, 70] && fs.part5 == 2 && fs.blind5 == 0      # обе стороны
    # Сверху пришли 5 заявок, снизу 5 цен вышли из обзора: объём 980 остаётся прежним, отмен нет
    up = [[book_row(1.02, "bid", 1002.1 + 0.1k, 1000) for k in 0:4]; [book_row(1.02, "bid", lv(k), 0) for k in 45:49]]
    d, _, _ = convert26([s; up; book_row(1.04, "bid", 1002, 1100)])
    @test events(d) == [(0, 1, 2000, 50), (0, 1, 2000, 1)] && d.depth[9, 2] == 70
    # Они ушли, цены снизу вернулись с прежним объёмом: заявок на 980 нет
    down = [[book_row(1.04, "bid", 1002.1 + 0.1k, 0) for k in 0:4]; [book_row(1.04, "bid", lv(k), 1000) for k in 45:49]]
    d, _, _ = convert26([s; up; down])
    @test events(d) == [(0, 1, 2000, 50), (2, 1, 2000, 50)]
end

# Случайный рынок с полностью известным стаканом. Лента строится как у биржи: 50 цен стороны, 20 мс, сделка видна с запаздыванием 2 мс.
function random_market(rng, nmsg, gap)
    bid = Dict{Int,Int}(); ask = Dict{Int,Int}()
    c = 10_000
    for k in 1:150
        bid[c-rand(rng, 1:gap)*k] = rand(rng, 1:5000)
        ask[c+rand(rng, 1:gap)*k] = rand(rng, 1:5000)
    end
    view50(D, s) = Dict(p => D[p] for p in sort!(collect(keys(D)); rev = s == 1)[1:50])
    lines = String[]; trades = String[]; mos = Tuple{Int,Int,Int}[]
    vb, va = view50(bid, 1), view50(ask, -1)
    for (D, side) in ((vb, "bid"), (va, "ask")), (p, a) in D
        push!(lines, book_row(1.0, side, p / 10, a; snap = true))
    end
    for m in 1:nmsg
        t = 1.0 + 0.02m
        for _ in 1:rand(rng, 0:6)
            s = rand(rng, (1, -1))
            D, E = s == 1 ? (bid, ask) : (ask, bid)
            best = s == 1 ? maximum(keys(bid)) : minimum(keys(ask))
            other = s == 1 ? minimum(keys(ask)) : maximum(keys(bid))
            if rand(rng) < 0.6
                p = best + s * (rand(rng, 1:gap) - rand(rng, 0:30gap))
                s * p < s * other && (D[p] = get(D, p, 0) + rand(rng, 1:5000))
            elseif length(D) > 80
                p = rand(rng, sort!(collect(keys(D)); rev = s == 1)[1:60])
                x = rand(rng, 1:D[p])
                (D[p] -= x) == 0 && delete!(D, p)
            end
        end
        # Не больше одного рыночного ордера на сообщение и только последним: порядок внутри сообщения в ленте неизвестен
        if rand(rng) < 0.3
            s = rand(rng, (1, -1))
            D = s == 1 ? ask : bid
            left = rand(rng, (30, 400, 3000, 30_000))
            ts = t - 0.002 - 0.001 * rand(rng, 0:15)
            for p in sort!(collect(keys(D)); rev = s == -1)
                (left > 0 && length(D) > 80) || break
                x = min(left, D[p])
                push!(trades, trade_row(ts, s == 1 ? "buy" : "sell", p / 10, x))
                left -= x
                (D[p] -= x) == 0 && delete!(D, p)
            end
        end
        nb, na = view50(bid, 1), view50(ask, -1)
        for (old, new, side) in ((vb, nb, "bid"), (va, na, "ask"))
            foreach(p -> haskey(new, p) || push!(lines, book_row(t, side, p / 10, 0)), sort!(collect(keys(old))))
            foreach(p -> get(old, p, 0) == new[p] || push!(lines, book_row(t, side, p / 10, new[p])), sort!(collect(keys(new))))
        end
        vb, va = nb, na
    end
    return lines, trades
end

# Независимая сверка: стакан ведётся только по событиям, а сравнивается с суммами обновлений ленты на ценах, видных целиком и в этом,
# и в прошлом сообщении. Цену, которая целиком видна впервые, брать из ленты можно: о ней ничего не было известно.
function check_against_feed(b::BookFeed, tr::Orders26, d::RawData, upto, step)
    fine = (Dict{Int,Int}(), Dict{Int,Int}()); sums = (Dict{Int,Int}(), Dict{Int,Int}()); got = (Dict{Int,Int}(), Dict{Int,Int}())
    full = [typemax(Int), typemin(Int)]        # до какой укрупнённой цены видно целиком: биды, аски
    res = (seen = Ref(0), bad = Ref(0), entered = Ref(0), unfilled = Ref(0), late = Ref(0), early = Ref(0))
    far = [0, 0]
    r = 0
    for m in eachindex(b.mt)
        if b.snap[m]
            foreach(empty!, fine); foreach(empty!, sums)
            far .= (typemax(Int), typemin(Int))
        end
        for q in b.first[m]:(b.first[m+1]-1)
            i = b.side[q] == 1 ? 1 : 2
            p = Int(b.p[q])
            k = TICK * (i == 1 ? fld(p, step) : cld(p, step))
            old = get(fine[i], p, 0)
            sums[i][k] = get(sums[i], k, 0) + b.a[q] - old
            sums[i][k] == 0 && delete!(sums[i], k)
            b.a[q] == 0 ? delete!(fine[i], p) : (fine[i][p] = b.a[q])
            if b.a[q] > 0
                far[i] = i == 1 ? min(far[i], p) : max(far[i], p)
            elseif far[i] == p
                far[i] = isempty(fine[i]) ? (i == 1 ? typemax(Int) : typemin(Int)) : i == 1 ? minimum(keys(fine[i])) : maximum(keys(fine[i]))
            end
        end
        upto[m] < 0 && continue            # до первого снимка, до полуночи или повтор после снимка
        shown = b.mt[m]
        for q in (r+1):upto[m]
            # Объёма не хватило: ошибка, если цена события была видна целиком (о частично видимых здесь ничего не хранится)
            i = (d.dir[q] == 1) == (d.typ[q] != 1) ? 1 : 2
            miss = replay_dicts!(got[1], got[2], d, q)
            (i == 1 ? d.price[q] >= full[1] : d.price[q] <= full[2]) && (res.unfilled[] += miss)
            res.late[] += round(Int, 1e6d.t[q]) > shown                           # событие позже сообщения, из которого оно известно
            d.typ[q] == 1 && continue
            res.early[] += round(Int, 1e6d.t[q]) < shown && !any(==(1), @view d.typ[q:upto[m]])    # раньше — только ради сделки
        end
        r = upto[m]
        now = [TICK * cld(far[1], step), TICK * fld(far[2], step)]
        for i in 1:2
            deeper(k) = i == 1 ? k < now[1] : k > now[2]
            known(k) = i == 1 ? k >= full[1] : k <= full[2]
            for k in union(keys(sums[i]), keys(got[i]))
                deeper(k) && continue
                want = level_lots(get(sums[i], k, 0))
                if known(k)
                    res.seen[] += 1
                    res.bad[] += get(got[i], k, 0) != want
                else
                    res.entered[] += 1
                    want == 0 ? delete!(got[i], k) : (got[i][k] = want)
                end
            end
            filter!(x -> !deeper(x.first), got[i])
        end
        full .= now
    end
    return map(x -> x[], res)
end

function convert_and_check(b, tr; step)
    upto = fill(-1, length(b.mt))
    d, st, fs = to_events26(b, tr; step, watch = (F, m, n) -> (upto[m] = n))
    return d, st, fs, check_against_feed(b, tr, d, upto, step)
end

@testset "случайный рынок" begin
    for (seed, gap, step) in ((1, 1, 5), (2, 2, 10), (3, 3, 20), (4, 6, 50), (5, 6, 20), (6, 10, 50))
        rng = MersenneTwister(seed)
        lines, trades = random_market(rng, 3000, gap)
        tr = trades_of(trades)
        d, st, fs, r = convert_and_check(book_of(lines), tr; step)
        @test check_events(d) == 0
        @test r.bad == 0 && r.late == 0 && r.early == 0 && r.unfilled == 0 && r.seen > 5_000
        @test fs.crossed == 0 && fs.not_full == 0 && st.trades_cross == 0 && st.trades_edge == 0
        # Все ордера не меньше половины лота на месте: число, объём с точностью до округления и предельная цена
        big = [j for j in eachindex(tr.t) if tr.v[j] >= BTC_LOT / 2]
        mo = findall(==(1), d.typ)
        @test length(mo) == length(big) > 250
        @test all(abs(d.vol[i] - trade_lots(tr.v[j])) <= 1 && d.dir[i] == tr.s[j] for (i, j) in zip(mo, big))
        @test all(d.price[i] == TICK * (tr.s[j] == 1 ? cld(tr.far[j], step) : fld(tr.far[j], step)) for (i, j) in zip(mo, big))
        # Ни одно событие не раньше сделки, ради которой оно понадобилось, и сделка — не раньше своего времени
        @test all(d.t[i] >= tr.t[j] / 1e6 - 1e-9 for (i, j) in zip(mo, big))
    end
end

@testset "1 ноября, готовый файл" begin
    d = load_btc26(BTC26_TRAIN)
    @test check_events(d) == 0 && all(i -> goodrow(d, i), 1:length(d))
    @test 0 <= d.t[1] < 1 && 86399 < d.t[end] < 86400
    # Рыночный ордер: в пределах его цены в стакане есть весь его объём, поэтому предел цены в replay.jl внешний объём не режет
    nmo = 0; deep = 0; ok = true
    for i in findall(==(1), d.typ)
        i == length(d) && continue
        nmo += 1
        s = Int(d.dir[i])
        side, best = s == 1 ? (2, d.ba[i]) : (1, d.bb[i])
        k = s * (Int(d.price[i]) - best) ÷ TICK
        ok &= k >= 0
        k > 4 && (deep += 1; continue)
        ok &= sum(Int(d.depth[2j+side, i]) for j in 0:k) >= d.vol[i]
        ok &= s == 1 ? d.bb[i+1] == d.bb[i] : d.ba[i+1] == d.ba[i]
    end
    @test ok && nmo > 9000 && deep < 0.02nmo
    ph = phantom_mask(d)
    for T0 in 0:7200.0:79200.0
        r0 = run_window(no_trade, d, ph, T0, 60, 5.0; c = 0.0, G = 50.0, Vmax = VMAX26)
        @test r0.pnl == 0.0 && r0.vol == 0.0
        for (persist, delay) in ((true, 1), (false, 1), (true, 0))
            r1 = run_window(ladder_strategy(VMAX26, 1, 0, 2VMAX26, persist), d, ph, T0, 60, 5.0; c = 0.0, G = 50.0, Vmax = VMAX26, delay)
            @test isfinite(r1.pnl) && r1.stats.posted > 0
        end
    end
    pool = full_day_pool(d, 5.0)
    @test length(pool.ranges) > 17_000
    T0 = 15 * 3600.0
    rows = rows_between(d, T0, T0 + 300.0)
    base, L = window_grid(d, rows)
    b = book_from_snapshot(d, first(rows), base, L)
    a = sddp_action(StratInput(b, Wallet(0.0, 0.0), 60, 1), pool, SDDPCfg(H = 2, B = 4, persist = false, solver = :de); c = 0.0, G = 50.0, Vmax = VMAX26)
    @test isfinite(a.note) && all(1 <= x[3] <= VMAX26 for x in a.post)
end

if "full" in ARGS
    @testset "1 ноября, события против обновлений архива" begin
        b, tr = read_book26(BTC26_TRAIN), read_trades26(BTC26_TRAIN)
        d, st, fs, r = convert_and_check(b, tr; step = STEP26)
        e = load_btc26(BTC26_TRAIN)
        @test all(getfield(d, f) == getfield(e, f) for f in fieldnames(RawData))
        println("сверка с архивом: сообщений $(fs.msgs), сравнений цен $(r.seen), с расхождением $(r.bad); цен, впервые видных целиком, $(r.entered); ",
            "событий позже своего сообщения $(r.late), раньше него без сделки $(r.early); объём событий сверх стакана $(r.unfilled); память до $(round(Int, Sys.maxrss() / 2^20)) МБ")
        @test r.bad == 0 && r.late == 0 && r.early == 0 && r.unfilled == 0
        @test count(==(1), d.typ) == st.trades - st.trades_small - st.trades_cross - st.trades_edge
    end
end
