# Тесты загрузчика, бэктеста и сценариев. Лента собирается вручную, поэтому ожидаемые исполнения считаются на бумаге.
using Test
include("sddp_strategy.jl")
using Logging
global_logger(ConsoleLogger(stderr, Logging.Error))

# Строка: (время, тип, направление, цена, объём); снимок перед событием считается реконструкцией от старта.
# Цена РО предельная: остаток, которому не хватило объёма в её пределах, встаёт в стакан агрессора, как в ленте RTS.
function mk_tape(rows; bb0 = 1000, ba0 = 1010, bid0 = [10, 10, 10, 10, 10], ask0 = [10, 10, 10, 10, 10])
    bids = Dict(bb0 - TICK * k => Int(bid0[k+1]) for k in 0:4)
    asks = Dict(ba0 + TICK * k => Int(ask0[k+1]) for k in 0:4)
    n = length(rows)
    t = Float64[]; typ = Int8[]; dir = Int8[]; price = Int32[]; vol = Int32[]; bb = Int32[]; ba = Int32[]
    depth = Matrix{Int32}(undef, 10, n)
    for (i, (tt, ty, s, p, v)) in enumerate(rows)
        bbn = maximum(k for (k, x) in bids if x > 0)
        ban = minimum(k for (k, x) in asks if x > 0)
        push!(t, tt); push!(typ, ty); push!(dir, s); push!(price, p); push!(vol, v); push!(bb, bbn); push!(ba, ban)
        for k in 0:4
            depth[2k+1, i] = get(bids, bbn - TICK * k, 0)
            depth[2k+2, i] = get(asks, ban + TICK * k, 0)
        end
        if ty == 0
            d = s == 1 ? bids : asks
            d[p] = get(d, p, 0) + v
        elseif ty == 2
            d = s == 1 ? bids : asks
            d[p] = max(get(d, p, 0) - v, 0)
        else
            d = s == 1 ? asks : bids
            rem = v
            for q in (s == 1 ? sort(collect(keys(d))) : sort(collect(keys(d)); rev = true))
                s * (q - p) > 0 && break
                x = min(d[q], rem)
                d[q] -= x
                rem -= x
            end
            own_side = s == 1 ? bids : asks
            rem > 0 && (own_side[p] = get(own_side, p, 0) + rem)
        end
    end
    return RawData(t, typ, dir, price, vol, bb, ba, depth)
end

# Стратегия по расписанию: на шаге k выдаёт заранее заданное действие в ценах
scripted(acts) = begin
    k = Ref(0)
    function (inp::StratInput)
        k[] += 1
        f = get(acts, k[], nothing)
        return f === nothing ? empty_action() : f(inp.b)
    end
end
lvl(b::Book, p) = findfirst(==(Float64(p)), b.C)
post_at(s, p, x) = b -> Action([(s, lvl(b, p), Float64(x))], Tuple{Int,Int,Float64}[], (0.0, 0.0), 0.0)

@testset "real" begin
    # --- разбор файла ---
    path = tempname()
    write(path, "2014\t07\t01\t10\t00\t00\t012\t1\t-1\t130880\t78\t130950\t131050\t4\t1\t3\t5\t0\t67\t0\t5\t1\t24\t\n" *
                "2014\t07\t01\t14\t00\t01\t500\t0\t+1\t129750\t60\t130030\t130050\t73\t10\t36\t29\t81\t39\t53\t36\t888\t61\t\n")
    d = load_raw(path)
    @test length(d) == 2
    @test d.t[1] == 36000.012 && d.typ[1] == 1 && d.dir[1] == -1 && d.price[1] == 130880 && d.vol[1] == 78
    @test d.bb[1] == 130950 && d.ba[1] == 131050 && d.depth[:, 1] == [4, 1, 3, 5, 0, 67, 0, 5, 1, 24]
    @test d.dir[2] == 1
    # Калибровка физически не читает проверочные строки
    @test length(load_raw(path; t_to = T_CALIB_END)) == 1
    @test length(load_raw(path; t_from = T_CALIB_END)) == 1

    # --- фантомная пара и относительные уровни ---
    tp = mk_tape([(1.0, 0, 1, 1000, 3), (1.0, 2, 1, 1000, 3), (2.0, 0, 1, 990, 5), (3.0, 2, 1, 990, 5)])
    @test phantom_mask(tp) == BitVector([1, 1, 0, 0])    # только соседние строки
    # Ровно 2 мс — ещё пара, хотя в двоичных дробях разность больше 0,002; 3 мс — уже нет
    t2 = 41416.920
    @test (t2 + 0.002) - t2 > 0.002
    for (gap, want) in ((0.002, true), (0.003, false))
        tg = mk_tape([(t2, 0, 1, 1000, 3), (t2 + gap, 2, 1, 1000, 3)])
        @test all(phantom_mask(tg)) == want && any(phantom_mask(tg)) == want
    end
    e = rel_event(tp, 3, tp.bb[3])
    @test e.kind == 3 && e.rel == -1 && e.x == 5
    @test rel_event(tp, 3, 2000) === nothing             # дальше REL_MAX
    # РО хранит предельную цену; дальше REL_MAX она прижимается к краю, а сам ордер остаётся
    tm = mk_tape([(1.0, 1, 1, 1020, 7), (2.0, 1, -1, 500, 4)])
    e = rel_event(tm, 1, 1000)
    @test e.kind == 1 && e.rel == 2 && e.x == 7
    e = rel_event(tm, 2, 1000)
    @test e.kind == 2 && e.rel == -REL_MAX && e.x == 4
    # В сетке дерева 2W + 1 + спред цен, поэтому прижатый предел попадает на её край, за него или не дальше спреда от края
    @test REL_MAX >= 2 * SDDPCfg().W + 1
    # Пул нельзя построить на проверочной части
    @test_throws ErrorException FlowPool(tp, T_OPEN, T_CALIB_END + 1.0, 1.0)

    # --- очередь: вся видимая внешняя очередь впереди новой заявки ---
    # Бид 1000 с 10 лотами. Заявка на 5 лотов ставится на старте (delay=0). РО 8: не дошёл; РО 3 с пределом 990: дошёл на 1;
    # новые внешние 50 встают позади; РО 1: ещё 1.
    rows = [(0.5, 1, -1, 1000, 8), (1.5, 1, -1, 990, 3), (2.5, 0, 1, 1000, 50), (3.0, 1, -1, 1000, 1), (9.0, 2, 1, 980, 1)]
    tp = mk_tape(rows)
    r = run_window(scripted(Dict(1 => post_at(1, 1000, 5))), tp, phantom_mask(tp), 0.0, 10, 1.0; c = 0.0, G = 50.0, Vmax = 5.0, delay = 0)
    # Исполнено 1 + 1 = 2 лота по 1000 (внешние 50 встали позади); закрытие продажей по лучшему биду
    @test r.fills == 2.0
    @test r.vol == 4.0

    # --- предел цены РО в ленте ---
    # Покупка 3 лотов не дороже 1010, где стоит 1 лот: 2 лота встают бидом на 1010 (следующий снимок). Свой аск 1020 стоит за
    # 1 внешним лотом и не исполняется; свой аск 1010 исполняется на 2. С пределом 1020 исполнился бы и первый.
    book(p, own) = run_window(scripted(Dict(1 => post_at(2, own, 5))), mk_tape([(0.5, 1, 1, p, 3), (9.0, 2, 1, 980, 1)]; ask0 = [1, 1, 5, 5, 5]),
        falses(2), 0.0, 10, 1.0; c = 0.0, G = 50.0, Vmax = 5.0, delay = 0)
    tp = mk_tape([(0.5, 1, 1, 1010, 3), (9.0, 2, 1, 980, 1)]; ask0 = [1, 1, 5, 5, 5])
    @test tp.bb[2] == 1010 && tp.ba[2] == 1020 && tp.depth[1, 2] == 2
    @test book(1010, 1020).fills == 0.0
    @test book(1010, 1010).fills == 2.0
    @test book(1020, 1020).fills == 1.0
    # То же для продажи: 3 лота не дешевле 1000, где стоит 1 лот; свой бид 990 за 1 внешним лотом
    sell(p, own) = run_window(scripted(Dict(1 => post_at(1, own, 5))), mk_tape([(0.5, 1, -1, p, 3), (9.0, 2, -1, 1050, 1)]; bid0 = [1, 1, 5, 5, 5]),
        falses(2), 0.0, 10, 1.0; c = 0.0, G = 50.0, Vmax = 5.0, delay = 0)
    @test (sell(1000, 990).fills, sell(1000, 1000).fills, sell(990, 990).fills) == (0.0, 2.0, 1.0)

    # --- цена: сделка у нас по цене заявки, закрытие по стакану с комиссией ---
    rows = [(0.5, 1, -1, 1000, 12), (9.0, 2, 1, 980, 1)]
    tp = mk_tape(rows; bid0 = [10, 10, 10, 10, 10])
    r = run_window(scripted(Dict(1 => post_at(1, 1000, 5))), tp, phantom_mask(tp), 0.0, 10, 1.0; c = 1.0, G = 50.0, Vmax = 5.0, delay = 0)
    # Купили 2 по 1000 + c; внешний бид 1000 съеден целиком, поэтому продали по 990
    @test r.vol == 4.0
    @test r.pnl ≈ -2 * (1000 + 1) + 2 * (990 - 1)

    # --- внешний ЛО, дошедший до собственной заявки, исполняется о неё ---
    # Отмена снимает всю внешнюю очередь на 1000, затем продажа по 1000 (в ленте пассивная) бьёт собственный бид.
    rows = [(0.5, 2, 1, 1000, 10), (1.5, 0, -1, 1000, 3), (9.0, 2, 1, 980, 1)]
    tp = mk_tape(rows)
    r = run_window(scripted(Dict(1 => post_at(1, 1000, 5))), tp, phantom_mask(tp), 0.0, 10, 1.0; c = 0.0, G = 50.0, Vmax = 5.0, delay = 0)
    @test r.fills == 3.0

    # --- без торговли прибыль ровно нулевая, сверка с лентой без правок на тех же уровнях ---
    rows = [(0.5, 0, 1, 1000, 4), (1.5, 2, -1, 1020, 3), (2.5, 1, 1, 1010, 5), (9.0, 0, -1, 1040, 1)]
    tp = mk_tape(rows)
    r = run_window(no_trade, tp, phantom_mask(tp), 0.0, 10, 1.0; c = 3.0, G = 50.0, Vmax = 5.0, delay = 1)
    @test r.pnl == 0.0 && r.vol == 0.0 && r.drift == 0.0

    # --- время расчёта ---
    # delay=1: решение с шага T=0 вступает на T=1, поэтому РО в 0,5 с его не видит, а РО в 1,5 с видит.
    # Очередь 10 лотов уже снята первым РО наполовину; заявка на 2 лота встаёт за оставшимися 5.
    rows = [(0.5, 1, -1, 1000, 5), (1.5, 1, -1, 1000, 6), (9.0, 2, 1, 980, 1)]
    tp = mk_tape(rows)
    r = run_window(scripted(Dict(1 => post_at(1, 1000, 2))), tp, phantom_mask(tp), 0.0, 10, 1.0; c = 0.0, G = 50.0, Vmax = 5.0, delay = 1)
    @test r.fills == 1.0
    # Если решение ещё не посчитано к границе (τ = 1,3 с при dt = 1 с), оно вступает только на T=2, и РО в 1,5 с его не задевает.
    slow = let k = Ref(0)
        function (inp::StratInput)
            k[] += 1
            if k[] == 1
                t0 = time()
                while time() - t0 < 1.3
                end
                return post_at(1, 1000, 2)(inp.b)
            end
            return empty_action()
        end
    end
    r = run_window(slow, tp, phantom_mask(tp), 0.0, 10, 1.0; c = 0.0, G = 50.0, Vmax = 5.0, delay = 1)
    @test r.fills == 0.0 && r.stats.late == 1 && r.stats.decisions == 8    # шаг занят счётом, новый начат только после применения

    # --- последнее решение окна: принятое за два периода до конца работает один период ---
    # Окно из двух периодов: решение в T=0 вступает в T=1, РО в 1,5 с исполняет заявку. На последнем периоде решений нет.
    rems = Int[]
    st = inp -> (push!(rems, inp.rem); post_at(1, 1000, 2)(inp.b))
    tp = mk_tape([(0.2, 2, 1, 980, 1), (1.5, 1, -1, 990, 11), (1.9, 2, 1, 980, 1)])
    r = run_window(st, tp, phantom_mask(tp), 0.0, 2, 1.0; c = 0.0, G = 50.0, Vmax = 5.0, delay = 1)
    @test rems == [2] && r.fills == 1.0

    # --- лесенка: предел позиции не зависит от ошибки округления ---
    bk = Book([990.0, 1000.0, 1010.0, 1020.0], [5, 5, 0, 0], [0, 0, 5, 5])
    sides(S) = sort(unique(first.(ladder_strategy(1.0, 1, 0, 1.0, true)(StratInput(bk, Wallet(0.0, S), 5, 1)).post)))
    @test sides(0.0) == [1, 2] && sides(0.5) == [1, 2]
    @test sides(prevfloat(1.0)) == [2] && sides(1.0) == [2] && sides(-prevfloat(1.0)) == [1]
    # Стоит половина лота с ошибкой округления: вторая половина подаётся в обоих случаях
    for have in (0.5 - 1e-15, 0.5 + 1e-15)
        bh = Book([990.0, 1000.0, 1010.0, 1020.0], [5, 5, 0, 0], [0, 0, 5, 5])
        own_lo!(bh, :bid, 2, have, 1)
        a = ladder_strategy(1.0, 1, 0, 1.0, true)(StratInput(bh, Wallet(0.0, 0.0), 5, 1))
        apply_action!(a, bh, Wallet(0.0, 0.0), 0.0, 50.0, 2, 1.0, RunStats())
        @test ownvol(bh.bid[2]) ≈ 1.0
    end

    # --- заглядывания вперёд нет: решения до момента T не зависят от ленты после T ---
    rows = [(Float64(i) / 4, i % 3 == 0 ? 1 : 0, i % 2 == 0 ? 1 : -1, i % 2 == 0 ? 990 : 1020, 1 + i % 3) for i in 1:40]
    tp1 = mk_tape(rows)
    rows2 = [r[1] <= 5.0 ? r : (r[1], 1, -1, 1000, 2) for r in rows]
    tp2 = mk_tape(rows2)
    seen(tp) = begin
        log = Tuple{Int,Float64,Float64}[]
        base = ladder_strategy(1.0, 1, 0, Inf, true)
        st = function (inp::StratInput)
            push!(log, (inp.rem, inp.b.C[best_ext_bid(inp.b)], inp.b.C[best_ext_ask(inp.b)]))
            return base(inp)
        end
        run_window(st, tp, phantom_mask(tp), 0.0, 10, 1.0; c = 0.0, G = 50.0, Vmax = 1.0, delay = 1)
        return log
    end
    @test seen(tp1)[1:5] == seen(tp2)[1:5]
    @test seen(tp1) != seen(tp2)

    # --- сценарий: стартовый стакан окна и перенос места в очереди ---
    q = rebuilt_queue([Ord(false, 0, 30.0), Ord(true, 1, 0.0), Ord(false, 0, 5.0)], 20.0)
    @test extvol(q) == 20.0 && q[1].vol == 20.0 && q[2].own           # впереди не больше объёма цены
    q = rebuilt_queue([Ord(false, 0, 3.0), Ord(true, 1, 0.0)], 20.0)
    @test q[1].vol == 3.0 && q[2].own && q[3].vol == 17.0             # за маркером остальное
    q = rebuilt_queue(Ord[], 7.0)
    @test length(q) == 1 && q[1].vol == 7.0

    # --- дерево: доля ρ считается на бумаге ---
    # Все окна одинаковы: стартовый стакан по 10 лотов на цене, РО продажа 13 не дешевле 990 и восстановление объёма обратно.
    rows = Tuple{Float64,Int,Int,Int,Int}[]
    for k in 0:3
        T = 5.0 * k
        append!(rows, [(T + 0.5, 1, -1, 990, 13), (T + 1.0, 0, 1, 1000, 10), (T + 1.5, 0, 1, 990, 3)])
    end
    calib = mk_tape(rows)
    calib = RawData(calib.t .+ T_OPEN, calib.typ, calib.dir, calib.price, calib.vol, calib.bb, calib.ba, calib.depth)
    pool = FlowPool(calib, T_OPEN, T_OPEN + 20.0, 5.0)
    @test length(pool.ranges) == 4 && length(pool.ev) == 12 && pool.spread[1] == 1
    @test pool.bid0[:, 1] == [10, 10, 10, 10, 10]
    C = collect(960.0:10.0:1050.0)        # бид 1000 — уровень 5, аск 1010 — уровень 6
    sim = Book(C, [0, 10, 10, 10, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 10, 10, 10, 10, 10])
    push!(sim.bid[5], Ord(false, 0, 4.0)); own_lo!(sim, :bid, 5, 3.0, 1); push_ext!(sim.bid[5], 6.0)
    root, v0 = tree_root_book(sim, 1, 10)
    @test v0[1, 5] == 3.0 && extvol(root.bid[5]) == 10.0 && root.bid[5][1].vol == 4.0 && root.bid[5][2].own && root.bid[5][2].vol == 0.0
    nodes, data = build_boot_tree(root, pool, 2, 2; seed = 3, conditional = false)
    @test length(nodes) == 7 && isempty(nodes[4].children)
    @test data[1].allowed[(:bid, 5)] && !data[1].allowed[(:bid, 6)]
    # Стоящая заявка: впереди 4 лота, РО 13, комната 9. При слое 5 — исполнена целиком, при слое 20 — на 0,45.
    ch = nodes[1].children[1]
    @test layer_rho(data[ch], 1, 5, 1, 1, 5.0) == 1.0
    @test layer_rho(data[ch], 1, 5, 1, 1, 20.0) ≈ 9 / 20
    # Заявка партии 2 подана в конце узла глубины 1 за всей очередью (10 лотов), РО 13 в листе: комната 3, F = ρ·5 = 3,
    # столько же даёт настоящая очередь: min(5, 13 - 10).
    lf = nodes[ch].children[1]
    @test layer_rho(data[lf], 1, 5, 2, 1, 5.0) * 5.0 ≈ 3.0
    b = Book(C, [0, 10, 10, 10, 10, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 10, 10, 10, 10, 10])
    w = Wallet(0.0, 0.0)
    own_lo!(b, :bid, 5, 5.0, 2)
    apply_events!(b, w, [Event(:mo_sell, 0, 13.0)], 0.0)
    @test w.S == 3.0
    # На уровне 4 та же партия за 10 лотами: РО дошёл только на 3 лота в чужой очереди, заявка не задета
    @test layer_rho(data[lf], 1, 4, 2, 1, 5.0) == 0.0

    # --- предел цены РО в дереве ---
    # В каждом окне продажа 25 не дешевле 1000: внешние 10 съедены, 15 лотов встают аском на 1000 и затем снимаются.
    rows = Tuple{Float64,Int,Int,Int,Int}[]
    for k in 0:3
        T = 5.0 * k
        append!(rows, [(T + 0.5, 1, -1, 1000, 25), (T + 1.0, 2, -1, 1000, 15), (T + 1.5, 0, 1, 1000, 10)])
    end
    lim = mk_tape(rows)
    @test lim.ba[2] == 1000 && lim.bb[2] == 990 && lim.depth[2, 2] == 15 && lim.bb[4] == 1000
    lim = RawData(lim.t .+ T_OPEN, lim.typ, lim.dir, lim.price, lim.vol, lim.bb, lim.ba, lim.depth)
    lpool = FlowPool(lim, T_OPEN, T_OPEN + 20.0, 5.0)
    @test [Int(e.rel) for e in lpool.ev if e.kind == 2] == [0, 0, 0, 0]
    @test window_events(lpool, 1, 5, 10)[1].l == 5
    @test window_events(lpool, 1, 0, 10)[1].l == 1 && window_events(lpool, 1, 12, 10)[1].l == 10    # за краем сетки — край
    sim = Book(C, [0, 10, 10, 10, 0, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 10, 10, 10, 10, 10])
    push!(sim.bid[5], Ord(false, 0, 4.0)); own_lo!(sim, :bid, 5, 3.0, 1); push_ext!(sim.bid[5], 6.0)
    pushfirst!(sim.bid[4], Ord(true, 1, 3.0))       # своя заявка на 990 стоит первой в очереди
    root, v0 = tree_root_book(sim, 1, 10)
    nodes, data = build_boot_tree(root, lpool, 2, 2; seed = 3, conditional = false)
    ch = nodes[1].children[1]
    lf = nodes[ch].children[1]
    # Комната на 1000 равна 25 - 4 (маркер объёма не занимает). На 990 РО не заходит: комнаты нет ни у стоящей заявки, ни у новой.
    @test data[ch].cum_now[(1, 5, 1)] == 21.0
    @test all(k -> k[2] == 5 || k[1] == 2, keys(data[lf].cum_now))
    @test layer_rho(data[ch], 1, 4, 1, 1, 5.0) == 0.0 && layer_rho(data[lf], 1, 4, 2, 1, 5.0) == 0.0
    # В конце узла стакан восстановлен: остаток РО вставал аском на 1000 и снят своей отменой
    @test data[ch].E_bid[4:5] == [10.0, 10.0] && data[ch].E_ask[5:6] == [0.0, 10.0]

    # --- граница SDDP совпадает с детерминированным эквивалентом на дереве из потока ---
    b = Book(collect(960.0:10.0:1050.0), [0, 10, 10, 10, 10, 10, 0, 0, 0, 0], [0, 0, 0, 0, 0, 0, 10, 10, 10, 10])
    Q = vcat([(1, l) for l in 2:6], [(2, l) for l in 7:10])
    nodes, data = build_boot_tree(b, pool, 2, 2; seed = 5, conditional = false)
    inst = Instance(b.C, Float64[], Float64[], 0.0, 50.0, 1.0)
    model, info = build_real_model(inst, nodes, data, Q, zeros(2, 10))
    paths = tree_paths(nodes)
    @test length(paths) == 4 && all(length(p) == 4 for p in paths)
    SDDP.train(model; iteration_limit = 200, sampling_scheme = SDDP.Historical(paths), stopping_rules = [SDDP.BoundStalling(5; atol = 1e-6)],
        print_level = 0, log_file = "/dev/null", run_numerical_stability_report = false)
    fresh, _ = build_real_model(inst, nodes, data, Q, zeros(2, 10))
    de = SDDP.deterministic_equivalent(fresh, HiGHS.Optimizer)
    set_silent(de)
    optimize!(de)
    @test isapprox(SDDP.calculate_bound(model), objective_value(de); atol = 1e-4)
    # Оба решателя стратегии дают одно значение на одном дереве
    sim2 = Book(C, [0, 10, 10, 10, 10, 0, 0, 0, 0, 0], [0, 0, 0, 0, 0, 10, 10, 10, 10, 10])
    inp2 = StratInput(sim2, Wallet(0.0, 0.0), 20, 11)
    a1 = sddp_action(inp2, pool, SDDPCfg(H = 2, B = 2, W = 4, conditional = false); c = 0.0, G = 50.0, Vmax = 1.0)
    a2 = sddp_action(inp2, pool, SDDPCfg(H = 2, B = 2, W = 4, conditional = false, solver = :de); c = 0.0, G = 50.0, Vmax = 1.0)
    @test isapprox(a1.note, a2.note; atol = 1e-4)
    # Решение за два периода до конца окна ещё принимается (дерево глубины 2 при любом H), за один — только снимаются заявки.
    # При c = -1 (доплата за сделку) бид 1000 выгоден: его исполняет продажа 13 лотов.
    act(rem, H) = sddp_action(StratInput(sim2, Wallet(0.0, 0.0), rem, 11), pool, SDDPCfg(; H, B = 2, W = 4, conditional = false, solver = :de); c = -1.0, G = 50.0, Vmax = 1.0)
    @test act(2, 3).post == act(2, 2).post == act(20, 2).post == [(1, 5, 1.0)] && act(2, 3).note == act(20, 2).note
    @test isempty(act(1, 3).post)
    # Заявки корня читаются из эквивалента по именам: они есть и согласованы с пределом объёма
    @test all(0 < x[3] <= 1.0 for x in a2.post)
end

# Дерево и бэктест исполняют заявку одинаково. Заявка ставится в начале 5-секундного окна калибровки; на ленте её исполняет
# replay_row! со сверкой по снимкам, в дереве — события того же окна из пула (комната маркера). Если в дереве не учесть предел
# цены РО, расходятся 2–4% случаев, а заявка на 4 шага глубже лучшей цены исполняется в 1,6 раза чаще, чем на ленте.
@testset "окно на ленте и в дереве, RTS" begin
    d = load_calib()
    ph = phantom_mask(d)
    pool = FlowPool(d, T_OPEN, T_CALIB_END, 5.0)
    q = 5.0
    W = SDDPCfg().W
    function on_tape(T0, s, off)
        rows = rows_between(d, T0, T0 + 5.0)
        i0 = rows[findfirst(i -> goodrow(d, i) && !(ph[i] && d.typ[i] == 2), rows)]
        base, L = window_grid(d, rows)
        b = book_from_snapshot(d, i0, base, L)
        w = Wallet(0.0, 0.0)
        own_lo!(b, s == 1 ? :bid : :ask, s == 1 ? level(base, d.bb[i0]) - off : level(base, d.ba[i0]) + off, q, 1)
        sy = SyncState(level(base, d.bb[i0]), level(base, d.ba[i0]), 0.0)
        ob = own_bounds(b)
        for i in i0:last(rows)
            !ph[i] && goodrow(d, i) && replay_row!(b, w, d, i, base, 0.0, sy, ob, FillLog(), :prop)
            i < length(d) && !(ph[i+1] && d.typ[i+1] == 2) && sync_snapshot!(b, d, i + 1, base, sy, :prop)
        end
        return w.vol
    end
    function in_tree(win, s, off)
        sp = Int(pool.spread[win])
        L = 2W + sp + 1
        parent = Book(collect(1.0:L), [l <= W + 1 ? 1.0 : 0.0 for l in 1:L], [l > W + sp ? 1.0 : 0.0 for l in 1:L])
        b, anchor = window_start_book(parent, pool, win)
        l = s == 1 ? anchor - off : anchor + sp + off
        push!(s == 1 ? b.bid[l] : b.ask[l], Ord(true, 1, 0.0))
        rs = apply_events!(b, Wallet(0.0, 0.0), window_events(pool, win, anchor, L), 0.0; cross_own = true)
        return min(q, sum((get(rooms, (l, 1), 0.0) for (_, side, rooms) in rs if side == (s == 1 ? :bid : :ask)); init = 0.0))
    end
    for off in (0, 1, 2, 4)
        tape = [on_tape(pool.start[win], s, off) for win in eachindex(pool.ranges), s in 1:2]
        tree = [in_tree(win, s, off) for win in eachindex(pool.ranges), s in 1:2]
        bad = count(abs.(tape .- tree) .> 0.01q)
        @printf("отступ %d: заявок %d, исполнено на ленте %.4f, в дереве %.4f, расхождений %d\n", off, length(tape), sum(tape) / q / length(tape), sum(tree) / q / length(tree), bad)
        @test bad <= 0.001 * length(tape)
    end
end
