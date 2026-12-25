# Проверки симулятора исполнения и ЛП на лентах, где ответ считается вручную, и на обучающем дне.
include("exec.jl")
using Test
near(a, b; tol = 1e-6) = abs(a - b) <= tol

# Лента: снимок до каждого события. Середина 1005, бид 1000, аск 1010, дальше шаг 10.
function tape(evs; bb0 = 1000, vol = 50, T = 100.0)
    n = length(evs) + 2
    t = [0.0; [e[1] for e in evs]; T - 0.01]
    typ = Int8[0; [e[2] for e in evs]; 0]; dir = Int8[1; [e[3] for e in evs]; 1]
    price = Int32[bb0 - 40; [e[4] for e in evs]; bb0 - 40]; v = Int32[1; [e[5] for e in evs]; 1]
    bb = Int32[bb0; [length(e) > 5 ? e[6] : bb0 for e in evs]; length(evs) > 0 && length(evs[end]) > 5 ? evs[end][6] : bb0]
    return RawData(t, typ, dir, price, v, bb, bb .+ Int32(10), fill(Int32(vol), 10, n))
end
mirror(d) = RawData(d.t, d.typ, -d.dir, Int32(4000) .- d.price, d.vol, Int32(4000) .- d.ba, Int32(4000) .- d.bb, d.depth[[2, 1, 4, 3, 6, 5, 8, 7, 10, 9], :])
none(d) = falses(length(d))

@testset "исполнение" begin
    c_m, c_t = FEE_M * 1005 + EDGE, FEE_T * 1005 - EDGE
    d = tape([])
    # Сразу по рынку: 50 лотов по 1010 и 30 по 1020
    st, mid = run_exec(at_once, d, none(d), 0.0, 20, 1, 80.0; lat = 0)
    @test mid == 1005 && near(st.cost, (50 * 1010 + 30 * 1020) / 80 + c_t - 1005) && st.market == 80 && st.closed == 0
    # Ничего не делать: всё закрывается в конце по тем же ценам
    idle(inp) = ExecAction(Tuple{Int,Float64}[], Tuple{Int,Float64}[], 0.0)
    st2, _ = run_exec(idle, d, none(d), 0.0, 20, 1, 80.0; lat = 0)
    @test near(st2.cost, st.cost) && st2.closed == 80 && st2.market == 0 && st2.done == 100
    # Глубже стакана: 250 лотов на пяти ценах, остальные по краю сетки с надбавкой
    st3, _ = run_exec(at_once, d, none(d), 0.0, 20, 1, 300.0; lat = 0)
    # (следующая строка ленты возвращает снимок, поэтому 50 лотов докупаются по 1010 периодом позже)
    @test st3.market == 300 && st3.closed == 0 && near(st3.cost, (50 * (1010 + 1020 + 1030 + 1040 + 1050) + 50 * 1010) / 300 + c_t - 1005)
    st3b, _ = run_exec(idle, d, none(d), 0.0, 20, 1, 300.0; lat = 0)      # в конце пополнения уже нет: 50 лотов по краю сетки, 1310, с надбавкой
    @test st3b.closed == 300 && near(st3b.cost, (50 * (1010 + 1020 + 1030 + 1040 + 1050) + 50 * (1310 + G_PEN)) / 300 + c_t - 1005)
    # Очередь: перед заявкой 50 лотов. Продажа 70 по 1000 даёт нам 20, следующая 100 — остальные 10
    e = tape([(10.0, 1, -1, 1000, 70), (30.0, 1, -1, 1000, 100)])
    st4, _ = run_exec(peg(30.0, 20, 0, Inf), e, none(e), 0.0, 20, 1, 30.0; lat = 0)
    @test near(st4.passive, 30) && near(st4.cost, 1000 + c_m - 1005) && st4.closed == 0
    # Первая продажа меньше очереди: сделки нет, очередь впереди сокращается до 0, снимок возвращает объём за нами
    e = tape([(10.0, 1, -1, 1000, 50), (30.0, 1, -1, 1000, 12)])
    st5, _ = run_exec(peg(30.0, 20, 0, Inf), e, none(e), 0.0, 20, 1, 30.0; lat = 0)
    @test near(st5.passive, 12) && near(st5.closed, 18) && near(st5.cost, (12 * (1000 + c_m) + 18 * (1010 + c_t)) / 30 - 1005)
    # Равномерно по рынку: 4 части по 20
    quiet = tape([(10.0k, 0, 1, 960, 1) for k in 1:9])       # каждая строка возвращает снимок
    st6, _ = run_exec(twap(80.0, 20, 5), quiet, none(quiet), 0.0, 20, 1, 80.0; lat = 0)
    @test near(st6.market, 80) && near(st6.cost, 1010 + c_t - 1005) && st6.done == 80
    # С задержкой расчёта та же заявка встаёт на период позже
    st7, _ = run_exec(peg(30.0, 20, 0, Inf), tape([(3.0, 1, -1, 1000, 500)]), falses(3), 0.0, 20, 1, 30.0; lat = 5.0)
    @test near(st7.passive, 0) && near(st7.closed, 30)
    # Задержка 0,2 с: продажа через 0,1 с после начала проходит мимо, через 3 с — исполняет
    e = tape([(0.1, 1, -1, 1000, 500), (3.0, 1, -1, 1000, 60)])
    st7b, _ = run_exec(peg(30.0, 20, 0, Inf), e, none(e), 0.0, 20, 1, 30.0; lat = 0.2)
    @test near(st7b.passive, 10)
    # График: отставание больше допуска докупается по рынку, сумма всегда равна объёму
    st8, _ = run_exec(peg(80.0, 20, 0, 0.25), d, none(d), 0.0, 20, 1, 80.0; lat = 0)
    @test st8.market > 0 && near(st8.market + st8.closed + st8.passive, 80)
    # Поровну на две цены: 40 по 1000 и 40 по 990; продажа 100 по 990 снимает 50 внешних и 40 своих по 1000, до 990 не доходит
    e = tape([(10.0, 1, -1, 990, 100)])
    st9, _ = run_exec(split_peg(2), e, none(e), 0.0, 3, 1, 80.0; lat = 0)
    @test near(st9.passive, 40) && near(st9.closed, 40)
    # Продажа — зеркало покупки
    for (s, q) in ((split_peg(3), 80.0), (peg(30.0, 20, 0, Inf), 30.0), (peg(80.0, 20, 1, 0.2), 80.0), (twap(80.0, 20, 5), 80.0), (at_once, 80.0))
        e = tape([(10.0, 1, -1, 1000, 70), (22.0, 1, 1, 1010, 60), (41.0, 1, -1, 990, 90), (43.0, 0, 1, 1000, 5, 990)])
        a, m1 = run_exec(s, e, none(e), 0.0, 20, 1, q; lat = 0); b, m2 = run_exec(s, mirror(e), none(e), 0.0, 20, 2, q; lat = 0)
        fee = (FEE_M * a.passive + FEE_T * (a.market + a.closed)) / q      # комиссия зависит от цены, остальное совпадает
        fee2 = (FEE_M * b.passive + FEE_T * (b.market + b.closed)) / q
        @test near(a.cost - fee * m1, b.cost - fee2 * m2) && near(a.passive, b.passive) && near(a.closed, b.closed)
    end
end

@testset "лист ЛП с ценой остатка" begin
    price = [-10.0, 0.0, 10.0]; nd = NodeData(Tuple{Symbol,Dict{Tuple{Int,Int},Float64}}[], Dict{Tuple{Symbol,Int},Bool}(), [30.0, 0, 0], [0, 0, 40.0], Dict{Tuple{Int,Int,Int},Float64}(), Dict{Tuple{Int,Int,Int},Float64}())
    # Остаток 60 к покупке, аск 40 по 10 с комиссией 2; отложить: 20 лотов по 5 от середины 0, остальные по 30
    SEG[], WID[] = [5.0, 30.0], [20.0, 1e4]
    for (S0, sign) in ((-60.0, 1), (60.0, -1))
        lp = SparseLP(); e = sign == 1 ? nd : NodeData(nd.rooms, nd.allowed, [40.0, 0, 0], [0, 0, 30.0], nd.cum_prev, nd.cum_now)
        exec_leaf!(lp, [Term(S0, 0)], S0, S0, e, price, 50.0, 1.0, 2.0)
        _, obj = solve_lp(lp)
        @test near(obj, 20 * 5 + 40 * 12)
    end
end
println("проверки пройдены")
