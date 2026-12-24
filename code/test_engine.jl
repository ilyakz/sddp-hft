# Модульные тесты точного симулятора: FIFO, цены, комиссии, отмены, закрытие, предельная цена рыночного ордера.
using Test, Random
include("engine.jl")
C = [97.0, 98.0, 99.0, 101.0, 102.0, 103.0]
newbook() = Book(C, [100, 100, 100, 0, 0, 0], [0, 0, 0, 100, 100, 100])
@testset "engine" begin
    # FIFO: внешняя 100 стоит раньше собственной 50 на лучшем аске
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :ask, 4, 50.0, 1)
    apply_events!(b, w, [Event(:mo_buy, 0, 120.0)], 0.0)
    @test w.S == -20.0 && w.A == 20 * 101.0
    @test ownvol(b.ask[4]) == 30.0 && extvol(b.ask[4]) == 0.0
    # РО не доходит до собственной заявки
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :ask, 4, 50.0, 1)
    apply_events!(b, w, [Event(:mo_buy, 0, 100.0)], 0.0)
    @test w.S == 0.0 && w.A == 0.0
    # Продажа идёт сверху вниз, цена — бид, комиссия вычитается из денег при покупке
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :bid, 3, 40.0, 1)
    apply_events!(b, w, [Event(:mo_sell, 0, 130.0)], 0.5)
    @test w.S == 30.0 && w.A == -30 * 99.5
    # Заявка, вставшая позже внешней новой, исполняется раньше неё
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :ask, 4, 10.0, 1)
    ext_lo!(b, :ask, 4, 100.0)
    fills, rooms, _ = ext_mo!(b, :buy, 105.0)
    @test fills == [(4, 1, 5.0)] && rooms[(4, 1)] == 5.0
    # Внешний ОМ уменьшает только внешние заявки
    b = newbook(); own_lo!(b, :ask, 4, 10.0, 1)
    ext_cancel!(b, :ask, 4, 0.5)
    @test extvol(b.ask[4]) == 50.0 && ownvol(b.ask[4]) == 10.0
    # Собственный РО не бьёт собственные заявки и идёт вглубь
    b = newbook(); own_lo!(b, :ask, 4, 10.0, 1)
    F, rem = own_mo!(b, :buy, 150.0)
    @test F[4] == 100.0 && F[5] == 50.0 && rem == 0.0 && ownvol(b.ask[4]) == 10.0
    # post-only: бид на цене внешнего аска отклоняется
    b = newbook()
    @test own_lo!(b, :bid, 4, 10.0, 1) == 0.0
    @test own_lo!(b, :ask, 3, 10.0, 1) == 0.0
    # Закрытие с остатком сверх глубины по штрафной цене
    b = newbook(); w = Wallet(0.0, 350.0)
    close_position!(b, w, 0.0, 10.0)
    @test w.S == 0.0
    @test w.A == 100 * 99.0 + 100 * 98.0 + 100 * 97.0 + 50 * (97.0 - 10.0)
    # Маркер с нулевым объёмом даёт комнату, не влияя на исполнение
    b = newbook(); push!(b.ask[5], Ord(true, 2, 0.0))
    _, rooms, rem = ext_mo!(b, :buy, 170.0)
    @test rooms[(5, 2)] == 0.0 && rem == 0.0
    b = newbook(); push!(b.ask[5], Ord(true, 2, 0.0))
    _, rooms, rem = ext_mo!(b, :buy, 250.0)
    @test rooms[(5, 2)] == 50.0 && rem == 0.0
    # Отмена по объёму, пропорциональная: 40 из 100 лотов уходят равномерно, собственная заявка цела
    b = newbook(); own_lo!(b, :ask, 4, 10.0, 1); ext_lo!(b, :ask, 4, 100.0)
    apply_events!(b, Wallet(0.0, 0.0), [Event(:cxv_ask, 4, 80.0)], 0.0)
    @test extvol(b.ask[4]) ≈ 120.0 && ownvol(b.ask[4]) == 10.0
    @test b.ask[4][1].vol ≈ 60.0 && b.ask[4][3].vol ≈ 60.0
    # Режим :back снимает сначала объём за собственной заявкой, :front — перед ней
    b = newbook(); own_lo!(b, :ask, 4, 10.0, 1); ext_lo!(b, :ask, 4, 30.0)
    ext_cancel_abs!(b, :ask, 4, 40.0; mode = :back)
    @test b.ask[4][1].vol == 90.0 && b.ask[4][3].vol == 0.0 && ownvol(b.ask[4]) == 10.0
    b = newbook(); own_lo!(b, :ask, 4, 10.0, 1); ext_lo!(b, :ask, 4, 30.0)
    ext_cancel_abs!(b, :ask, 4, 40.0; mode = :front)
    @test b.ask[4][1].vol == 60.0 && b.ask[4][3].vol == 30.0
    # Отмена сверх внешнего объёма обнуляет его и не трогает собственную заявку
    for m in (:prop, :back, :front)
        b = newbook(); own_lo!(b, :bid, 3, 5.0, 1)
        ext_cancel_abs!(b, :bid, 3, 1000.0; mode = m)
        @test extvol(b.bid[3]) == 0.0 && ownvol(b.bid[3]) == 5.0
    end
    # Отмена на пустой цене ничего не делает
    b = newbook()
    @test ext_cancel_abs!(b, :bid, 5, 10.0) == 0.0 && extvol(b.bid[5]) == 0.0
    # Отмена впереди сокращает очередь: РО на 60 после снятия 50 из 100 исполняет собственную заявку на 10
    b = newbook(); w = Wallet(0.0, 0.0); own_lo!(b, :ask, 4, 30.0, 1)
    apply_events!(b, w, [Event(:cxv_ask, 4, 50.0), Event(:mo_buy, 0, 60.0)], 0.0)
    @test w.S == -10.0 && ownvol(b.ask[4]) == 20.0
    # Внешний ЛО, дошедший до собственной заявки, исполняется о неё только при cross_own=true
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :bid, 3, 10.0, 1)
    ext_cancel_abs!(b, :bid, 3, 100.0)        # внешний объём на цене 99 ушёл, собственный бид остался
    apply_events!(b, w, [Event(:lo_ask, 3, 4.0)], 0.0)
    @test w.S == 0.0 && extvol(b.ask[3]) == 4.0
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :bid, 3, 10.0, 1)
    ext_cancel_abs!(b, :bid, 3, 100.0)
    rs = apply_events!(b, w, [Event(:lo_ask, 3, 14.0)], 0.5; cross_own = true)
    @test w.S == 10.0 && w.A == -10 * 99.5 && extvol(b.ask[3]) == 4.0 && ownvol(b.bid[3]) == 0.0
    @test rs[1][2] == :bid && rs[1][3][(3, 1)] == 14.0
    # Слияние соседних внешних заявок не меняет порядок относительно собственной
    b = newbook(); ext_lo!(b, :ask, 4, 5.0)
    @test length(b.ask[4]) == 1 && extvol(b.ask[4]) == 105.0
    own_lo!(b, :ask, 4, 1.0, 1); ext_lo!(b, :ask, 4, 5.0)
    @test length(b.ask[4]) == 3
end

# Предельная цена РО: третий уровень Event. Внешние биды на 97, 98, 99 (уровни 1–3), аски на 101, 102, 103 (уровни 4–6), по 100 лотов.
@testset "предел цены РО" begin
    vols(q) = [extvol(x) for x in q]
    # Покупка 250 не дороже 101: внешние 100 съедены, 150 лотов встают бидом на 101. Свой аск 102, до которого дошёл бы РО без
    # предела, не исполняется.
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :ask, 5, 10.0, 1)
    apply_events!(b, w, [Event(:mo_buy, 4, 250.0)], 0.0)
    @test w.S == 0.0 && w.vol == 0.0 && ownvol(b.ask[5]) == 10.0
    @test vols(b.ask) == [0, 0, 0, 0, 100, 100] && vols(b.bid) == [100, 100, 100, 150, 0, 0]
    @test best_ext_bid(b) == 4 && best_ext_ask(b) == 5
    # Тот же ордер без предела доходит до него
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :ask, 5, 10.0, 1)
    apply_events!(b, w, [Event(:mo_buy, 0, 250.0)], 0.0)
    @test w.S == -10.0 && vols(b.bid) == [100, 100, 100, 0, 0, 0]
    # Продажа 250 не дешевле 99 — зеркально
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :bid, 2, 10.0, 1)
    apply_events!(b, w, [Event(:mo_sell, 3, 250.0)], 0.0)
    @test w.S == 0.0 && w.vol == 0.0 && ownvol(b.bid[2]) == 10.0
    @test vols(b.bid) == [100, 100, 0, 0, 0, 0] && vols(b.ask) == [0, 0, 150, 100, 100, 100]
    @test best_ext_bid(b) == 2 && best_ext_ask(b) == 3
    # Своя заявка на предельной цене исполняется, остаток уменьшается на её объём: 180 = 100 внешних + 50 своих + 30 в стакан
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :ask, 4, 50.0, 1)
    apply_events!(b, w, [Event(:mo_buy, 4, 180.0)], 0.5)
    @test w.S == -50.0 && w.A == 50 * 100.5 && extvol(b.bid[4]) == 30.0
    # Предел на две цены вглубь: 100 по 99, 100 по 98, остаток 20 на 98
    b = newbook(); w = Wallet(0.0, 0.0)
    own_lo!(b, :bid, 3, 5.0, 1); own_lo!(b, :bid, 1, 5.0, 1)
    apply_events!(b, w, [Event(:mo_sell, 2, 225.0)], 0.0)
    @test w.S == 5.0 && w.A == -5 * 99.0 && ownvol(b.bid[1]) == 5.0 && vols(b.ask) == [0, 20, 0, 100, 100, 100]
    # Объёма в пределах цены хватило: в стакан ничего не встаёт
    b = newbook(); apply_events!(b, Wallet(0.0, 0.0), [Event(:mo_buy, 5, 200.0)], 0.0)
    @test vols(b.ask) == [0, 0, 0, 0, 0, 100] && vols(b.bid) == [100, 100, 100, 0, 0, 0]
    # Предел не достаёт до лучшей встречной цены: сделки нет, ордер целиком встаёт в конец очереди
    b = newbook(); own_lo!(b, :bid, 3, 5.0, 1)
    apply_events!(b, Wallet(0.0, 0.0), [Event(:mo_buy, 3, 40.0)], 0.0)
    @test vols(b.ask) == [0, 0, 0, 100, 100, 100] && extvol(b.bid[3]) == 140.0 && b.bid[3][end].vol == 40.0 && b.bid[3][2].own
    # Без предела (l = 0, синтетический поток scenarios.jl) остаток сверх всего стакана исчезает
    b = newbook(); apply_events!(b, Wallet(0.0, 0.0), [Event(:mo_buy, 0, 350.0)], 0.0)
    @test vols(b.ask) == zeros(6) && vols(b.bid) == [100, 100, 100, 0, 0, 0]
    # Маркер в пределах цены получает комнату, маркер за пределом — нет, даже если объём остался
    for (kind, lim, near, far) in ((:mo_buy, 4, 4, 5), (:mo_sell, 3, 3, 2))
        b = newbook()
        q = kind == :mo_buy ? b.ask : b.bid
        push!(q[near], Ord(true, 2, 0.0)); push!(q[far], Ord(true, 2, 0.0))
        (_, side, rooms), = apply_events!(b, Wallet(0.0, 0.0), [Event(kind, lim, 170.0)], 0.0)
        @test side == (kind == :mo_buy ? :ask : :bid) && rooms == Dict((near, 2) => 70.0)
    end
    # Остаток стоит в общей очереди: следующая продажа сначала берёт его
    b = newbook(); apply_events!(b, Wallet(0.0, 0.0), [Event(:mo_buy, 4, 130.0), Event(:mo_sell, 3, 50.0)], 0.0)
    @test vols(b.bid) == [100, 100, 80, 0, 0, 0] && vols(b.ask) == [0, 0, 0, 0, 100, 100]
end

# Случайные стаканы с собственными заявками: проход РО сверяется с расчётом по одному лоту, покупка — с зеркальной продажей.
@testset "предел цены РО: перебор" begin
    # Лоты стороны в порядке исполнения: (цена, номер своей заявки или 0). k-й лот достаётся РО, если k ≤ R и цена в пределе.
    lots(book, order) = [(l, o.own ? o.vint : 0) for l in order for o in book[l] for _ in 1:Int(o.vol)]
    rng = MersenneTwister(1)
    nrest = 0
    for _ in 1:2000
        L = 6
        a, z = newbook(), newbook()                     # z — зеркало a: биды и аски поменялись местами
        for l in 1:L
            q = [Ord(rand(rng) < 0.4, n, Float64(rand(rng, 0:3))) for n in 1:rand(rng, 0:4)]
            a.ask[l] = l >= 3 ? q : Ord[]
            a.bid[l] = l >= 3 ? Ord[] : [Ord(false, 0, 2.0)]
            z.bid[L+1-l] = [Ord(o.own, o.vint, o.vol) for o in a.ask[l]]
            z.ask[L+1-l] = [Ord(o.own, o.vint, o.vol) for o in a.bid[l]]
        end
        R, lim = rand(rng, 1:20), rand(rng, 0:L)
        within = [x for x in lots(a.ask, 1:L) if lim == 0 || x[1] <= lim]
        taken = within[1:min(R, end)]
        wa, wz = Wallet(0.0, 0.0), Wallet(0.0, 0.0)
        apply_event!(a, wa, Event(:mo_buy, lim, Float64(R)), 0.0)
        apply_event!(z, wz, Event(:mo_sell, lim == 0 ? 0 : L + 1 - lim, Float64(R)), 0.0)
        @test wa.S == -count(x -> x[2] > 0, taken)
        @test wa.A == sum(C[l] for (l, n) in taken if n > 0; init = 0.0)
        rest = lim == 0 ? 0 : R - length(taken)
        nrest += rest > 0
        @test [extvol(q) for q in a.bid] == [(l < 3 ? 2 : 0) + (l == lim ? rest : 0) for l in 1:L]
        @test wz.S == -wa.S && all(l -> extvol(a.ask[l]) == extvol(z.bid[L+1-l]) && extvol(a.bid[l]) == extvol(z.ask[L+1-l]), 1:L)
    end
    @test nrest > 200       # случаи с остатком действительно встречались
end
