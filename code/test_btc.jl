# Проверка загрузчика BTC.
#   julia test_btc.jl         разбор, преобразование на лентах, собранных вручную, и готовый файл 21 октября
#   julia test_btc.jl full    то же и сверка событий 21 октября с исходными снимками архива независимым воспроизведением
# День 22 октября здесь не читается.
using Test
include("sddp_strategy.jl")
include("btc_data.jl")

# Строка CSV со 100 столбцами: снимок задаётся лучшими ценами в долларах и объёмами 10 уровней
fmt(x) = x == floor(x) ? string(Int(x)) : string(x)
const DAY0 = Int64(18556) * 86_400 * 1_000_000_000      # 21 октября 2020
function csv_line(; q, t, low = "", high = "", price = "", vol = "", tdir = "", act = "0", bid = 100.0, ask = 100.5, bv = fill(1000, 10), av = fill(1000, 10))
    f = fill("", 100)
    f[1] = string(q); f[2] = string(DAY0 + round(Int64, t * 1e9))
    f[5] = string(low); f[6] = string(high); f[7] = string(price); f[8] = string(vol); f[10] = string(tdir); f[12] = act
    for k in 0:9
        f[15+2k] = fmt(bid - 0.5k); f[16+2k] = string(bv[k+1])
        f[35+2k] = fmt(ask + 0.5k); f[36+2k] = string(av[k+1])
    end
    return join(f, '\t')
end
const HEAD = begin
    h = ["c$k" for k in 1:100]
    foreach(((k, v),) -> h[k] = v, CSV_HEADER)
    join(h, '\t')
end
parse_lines(lines) = parse_bybit(IOBuffer(join(vcat(HEAD, lines), "\n") * "\n"), "2020-10-21")

# Стакан из событий на словарях, без связи с кодом преобразования. Возвращает объём, которому не хватило заявок.
function replay_dicts!(bid, ask, d, i)
    s, p, v = Int(d.dir[i]), Int(d.price[i]), Int(d.vol[i])
    if d.typ[i] == 1
        book = s == 1 ? ask : bid
        while !isempty(book)
            q = s == 1 ? minimum(keys(book)) : maximum(keys(book))
            x = min(v, book[q])
            book[q] -= x
            v -= x
            book[q] == 0 && delete!(book, q)
            v == 0 && break
        end
        return v
    end
    book = s == 1 ? bid : ask
    x = get(book, p, 0) + (d.typ[i] == 0 ? v : -v)
    x == 0 ? delete!(book, p) : (book[p] = x)
    return x < 0 ? -x : 0
end

events(d) = [(Int(d.typ[i]), Int(d.dir[i]), Int(d.price[i]), Int(d.vol[i])) for i in 1:length(d)]
with(k, v) = (x = fill(1000, 10); x[k] = v; x)      # объёмы уровней, где уровень k отличается

@testset "разбор CSV" begin
    b = parse_lines([
        csv_line(q = 0, t = 200.0, price = 99.5, vol = 5000, act = "1"),
        csv_line(q = 1, t = 200.05, low = 100.5, high = 101, price = 100.7143, vol = 700, tdir = -1),
        "мусор\t1\t2",
        csv_line(q = 0, t = 200.1, price = 100.25, vol = 5000),                                  # цена не кратна шагу
        csv_line(q = 0, t = 200.2, price = 100, vol = 0, bid = 100.5),                           # стороны встретились
        csv_line(q = 0, t = 200.3, price = 100, vol = 0, bv = vcat(1000, fill(0, 9)))])          # неполный снимок
    @test b.nlines == 6 && b.nbad == 4 && length(b.lt) == 1 && length(b.tt) == 1
    @test b.lt[1] == 200_000_000_000 && b.lp[1] == 199 && b.lv[1] == 5000 && b.hid[1]
    @test b.bp[:, 1] == 200 .- (0:9) && b.ap[:, 1] == 201 .+ (0:9) && all(==(1000), b.bv)
    # trade_dir = −1: стояла заявка на продажу, агрессор покупал
    @test b.td[1] == 1 && b.tlo[1] == 201 && b.thi[1] == 202 && b.tv[1] == 700
    @test level_lots(0) == 0 && level_lots(10) == 1 && level_lots(149) == 1 && level_lots(150) == 2
    @test trade_lots(49) == 0 && trade_lots(50) == 1
    @test_throws ErrorException parse_bybit(IOBuffer("a\tb\n"), "2020-10-21")
end

@testset "события на бумаге" begin
    # Сделка в 200,01 учтена сообщением 200,02: рыночный ордер на 3 лота, отмены на этой цене нет. Второе изменение того же
    # сообщения (рост 3-го бида на 5 лотов) — лимитная заявка.
    d, st, upto = to_events(parse_lines([
        csv_line(q = 0, t = 200.0, price = 95, vol = 1000),
        csv_line(q = 0, t = 200.02, price = 100.5, vol = 700),
        csv_line(q = 1, t = 200.01, low = 100.5, high = 100.5, price = 100.5, vol = 300, tdir = -1),
        csv_line(q = 0, t = 200.04, price = 95, vol = 1000, av = with(1, 700), bv = with(3, 1500))]))
    @test events(d) == [(1, 1, 2010, 3), (0, 1, 1980, 5)]
    @test d.t ≈ [200.01, 200.02] && upto == [0, 0, 2]
    @test d.bb == [2000, 2000] && d.ba == [2010, 2010]
    @test d.depth[:, 1] == fill(10, 10) && d.depth[2, 2] == 7 && d.depth[5, 2] == 10     # снимок до события
    @test st.price_ok == 1 && st.full_ok == 1 && st.pre_limit == 0

    # Лучший бид снят, снизу стал виден уровень 95,0: одна отмена, появление нижнего уровня событием не считается
    d, _, _ = to_events(parse_lines([
        csv_line(q = 0, t = 200.0, price = 100, vol = 0),
        csv_line(q = 0, t = 200.02, price = 94, vol = 1000, bid = 99.5)]))
    @test events(d) == [(2, 1, 2000, 10)]
    # Обратно: новый бид 100, уровень 95,0 вышел из видимости — одна лимитная заявка
    d, _, _ = to_events(parse_lines([
        csv_line(q = 0, t = 200.0, price = 100, vol = 1000, bid = 99.5),
        csv_line(q = 0, t = 200.02, price = 94, vol = 1000)]))
    @test events(d) == [(0, 1, 2000, 10)] && d.bb == [1990]

    # Пропущенные сообщения: известное изменение датируется своим временем, остальные — перед следующей строкой
    d, _, _ = to_events(parse_lines([
        csv_line(q = 0, t = 200.0, price = 99, vol = 1200, act = "1"),
        csv_line(q = 0, t = 200.5, price = 94, vol = 1000, bv = with(3, 1200), av = with(2, 400))]))
    @test events(d) == [(0, 1, 1980, 2), (2, -1, 2020, 6)] && d.t ≈ [200.0, 200.485]
    # Сделку в такой паузе учло пропущенное сообщение, хотя следующая строка намного позже
    d, st, _ = to_events(parse_lines([
        csv_line(q = 0, t = 200.0, price = 94, vol = 1200, act = "1"),
        csv_line(q = 1, t = 200.1, low = 100.5, high = 100.5, price = 100.5, vol = 400, tdir = -1),
        csv_line(q = 0, t = 200.5, price = 94, vol = 1000, av = with(1, 600))]))
    @test events(d) == [(1, 1, 2010, 4)] && d.t ≈ [200.1] && st.full_ok == 1

    # Сделка больше видимого объёма: недостающие 5 лотов поданы перед ней. Сделка меньше половины лота отброшена.
    d, st, _ = to_events(parse_lines([
        csv_line(q = 0, t = 200.0, price = 95, vol = 1000),
        csv_line(q = 1, t = 200.005, low = 100, high = 100, price = 100, vol = 1500, tdir = 1),
        csv_line(q = 1, t = 200.006, low = 100, high = 100, price = 100, vol = 49, tdir = 1),
        csv_line(q = 0, t = 200.02, price = 100, vol = 200),
        csv_line(q = 0, t = 200.04, price = 95, vol = 1000, bv = with(1, 200))]))
    @test events(d) == [(0, 1, 2000, 5), (1, -1, 2000, 15), (0, 1, 2000, 2)]
    @test st.trades_small == 1 && st.pre_limit == 1 && st.price_ok == 1 && st.full_ok == 0

    # Покупка по цене ниже лучшего бида невозможна и отбрасывается
    d, st, _ = to_events(parse_lines([
        csv_line(q = 0, t = 200.0, price = 95, vol = 1000),
        csv_line(q = 1, t = 200.005, low = 99, high = 99, price = 99, vol = 1500, tdir = -1),
        csv_line(q = 0, t = 200.02, price = 94, vol = 1000),
        csv_line(q = 0, t = 200.04, price = 94, vol = 1000)]))
    @test length(d) == 0 && st.trades_cross == 1

    # Стакан ушёл целиком вверх или вниз: сторона ни в одной строке не пустеет и не пересекается с другой
    far = csv_line(q = 0, t = 200.02, price = 94, vol = 1000, bid = 120.0, ask = 120.5)
    d, _, _ = to_events(parse_lines([csv_line(q = 0, t = 200.0, price = 100.5, vol = 0), far]))
    @test check_events(d) == 0 && d.bb[1] == 2000
    near = csv_line(q = 0, t = 200.0, price = 120, vol = 0, bid = 120.0, ask = 120.5)
    d, _, _ = to_events(parse_lines([near, csv_line(q = 0, t = 200.02, price = 95, vol = 1000)]))
    @test check_events(d) == 0 && d.bb[1] == 2400

    # Проверка целостности замечает испорченную ленту
    bad = RawData(d.t, d.typ, d.dir, d.price, d.vol .+ Int32(1), d.bb, d.ba, d.depth)
    @test check_events(bad) > 0

    # Запись и чтение
    path = tempname()
    save_btc(d, path)
    e = load_btc("нет"; path)
    @test all(getfield(d, f) == getfield(e, f) for f in fieldnames(RawData))
    @test length(load_btc("нет"; path, t_to = 0.0)) == 0
end

# Две цены в одной сделке: предел РО — вторая из них. Заявка на ней исполняется, заявка на шаг глубже — нет.
@testset "предел цены сделки" begin
    d, _, _ = to_events(parse_lines([
        csv_line(q = 0, t = 200.0, price = 95, vol = 1000),
        csv_line(q = 1, t = 201.01, low = 100.5, high = 101, price = 100.75, vol = 2000, tdir = -1),
        csv_line(q = 0, t = 201.02, price = 100.5, vol = 0),
        csv_line(q = 0, t = 201.04, price = 95, vol = 1000, bid = 100.0, ask = 101.5),
        csv_line(q = 0, t = 203.0, price = 95, vol = 1000, bid = 100.0, ask = 101.5)]))
    @test events(d)[1] == (1, 1, 2020, 20)
    ask_at(p, x) = inp -> inp.rem == 3 ? Action([(2, findfirst(==(Float64(p)), inp.b.C), x)], Tuple{Int,Int,Float64}[], (0.0, 0.0), 0.0) : empty_action()
    # Свой аск 5 лотов стоит за 10 внешними; РО на 20 лотов берёт 10 по 2010 и 10 по 2020
    fills(p) = run_window(ask_at(p, 5.0), d, phantom_mask(d), 200.5, 3, 1.0; c = 0.0, G = 50.0, Vmax = 5.0, delay = 0)
    @test fills(2010).fills == 5.0      # на 2010 после 10 внешних объём ордера ещё не исчерпан
    @test fills(2020).fills == 0.0      # на 2020 он весь ушёл во внешние 10
    @test fills(2030).fills == 0.0
end

@testset "21 октября, готовый файл" begin
    d = load_btc(BTC_TRAIN)
    @test check_events(d) == 0
    @test all(i -> goodrow(d, i), 1:length(d))
    @test d.t[1] >= BTC_T0 && d.t[end] < 86400
    part = load_btc(BTC_TRAIN; t_from = 50000.0, t_to = 50300.0)
    r = rows_between(d, 50000.0, 50300.0)
    @test part.t == d.t[r] && part.depth == d.depth[:, r] && part.price == d.price[r]
    # Цена РО — худшая цена сделки, а в пределах этой цены в стакане всегда есть весь её объём. Поэтому предел цены в replay.jl
    # не режет внешний объём, остатка нет, и сторона агрессора после РО не меняется.
    nmo = 0
    deep = 0
    ok = true
    for i in 1:(length(d)-1)
        d.typ[i] == 1 || continue
        nmo += 1
        s = Int(d.dir[i])
        side, best = s == 1 ? (2, d.ba[i]) : (1, d.bb[i])
        k = s * (Int(d.price[i]) - best) ÷ TICK          # на сколько цен вглубь прошла сделка
        ok &= k >= 0
        k > 4 && (deep += 1; continue)                   # глубже пяти уровней в файле не видно
        ok &= sum(Int(d.depth[2j+side, i]) for j in 0:k) >= d.vol[i]
        ok &= s == 1 ? d.bb[i+1] == d.bb[i] : d.ba[i+1] == d.ba[i]
    end
    @test ok && nmo > 100_000 && deep < 0.02nmo
    ph = phantom_mask(d)
    for T0 in 14*3600.0:3600.0:23*3600.0
        r0 = run_window(no_trade, d, ph, T0, 60, 5.0; c = 0.0, G = 50.0, Vmax = 25.0)
        @test r0.pnl == 0.0 && r0.vol == 0.0
        for (persist, delay) in ((true, 1), (false, 1), (true, 0))
            r1 = run_window(ladder_strategy(25.0, 1, 0, 50.0, persist), d, ph, T0, 60, 5.0; c = 0.0, G = 50.0, Vmax = 25.0, delay)
            @test isfinite(r1.pnl) && r1.stats.posted > 0
        end
    end
    # Пул и одно решение модели
    @test_throws ErrorException FlowPool(d, BTC_VAL[1], BTC_VAL[2], 5.0)
    pool = FlowPool(d, BTC_POOL..., 5.0)
    @test length(pool.ranges) > 9900
    T0 = 15 * 3600.0
    rows = rows_between(d, T0, T0 + 300.0)
    base, L = window_grid(d, rows)
    b = book_from_snapshot(d, first(rows), base, L)
    a = sddp_action(StratInput(b, Wallet(0.0, 0.0), 60, 1), pool, SDDPCfg(H = 2, B = 4, persist = false, solver = :de); c = 0.0, G = 50.0, Vmax = 25.0)
    @test isfinite(a.note) && all(1 <= x[3] <= 25 for x in a.post)
end

# Полная сверка: стакан ведётся только по событиям, а сравнивается с 10 уровнями исходных снимков CSV
if "full" in ARGS
    @testset "21 октября, события против снимков архива" begin
        raw = read_bybit(BTC_TRAIN)
        d, st, upto = to_events(raw)
        e = load_btc(BTC_TRAIN)
        @test all(getfield(d, f) == getfield(e, f) for f in fieldnames(RawData))
        bid = Dict{Int,Int}()
        ask = Dict{Int,Int}()
        for k in 1:10
            bid[TICK*raw.bp[k, 1]] = level_lots(raw.bv[k, 1])
            ask[TICK*raw.ap[k, 1]] = level_lots(raw.av[k, 1])
        end
        bad_rows = 0; bad_levels = 0; unfilled = 0; entered = 0; seen = 0
        for i in 2:length(raw.lt)
            # Уровни глубже прошлого снимка берутся из нового снимка; обо всём, что было видно, обязаны рассказать события
            kb, ka = TICK * raw.bp[10, i-1], TICK * raw.ap[10, i-1]
            for k in 1:10
                p = TICK * raw.bp[k, i]
                p < kb && (bid[p] = level_lots(raw.bv[k, i]); entered += 1)
                p = TICK * raw.ap[k, i]
                p > ka && (ask[p] = level_lots(raw.av[k, i]); entered += 1)
            end
            for r in (upto[i-1]+1):upto[i]
                unfilled += replay_dicts!(bid, ask, d, r)
            end
            filter!(q -> q.first >= TICK * raw.bp[10, i], bid)
            filter!(q -> q.first <= TICK * raw.ap[10, i], ask)
            nb = count(k -> get(bid, TICK * raw.bp[k, i], 0) != level_lots(raw.bv[k, i]), 1:10) + abs(length(bid) - 10) +
                 count(k -> get(ask, TICK * raw.ap[k, i], 0) != level_lots(raw.av[k, i]), 1:10) + abs(length(ask) - 10)
            bad_rows += nb > 0
            bad_levels += nb
            seen += 20
        end
        println("сверка с архивом: снимков $(length(raw.lt) - 1), с расхождением $bad_rows; уровней $seen, с расхождением $bad_levels, взято из снимка как вошедшие в глубину $entered; объём событий сверх стакана $unfilled")
        @test bad_rows == 0 && unfilled == 0
    end
end
