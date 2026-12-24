# Численная проверка утверждений и примеров из parts/theory.tex.
#
#   cd diplom/final/code
#   ./safe_run.sh theory 3G bash -c './jl.sh check_theory.jl example relax market layers saa > лог 2>&1'
#   ./safe_run.sh theory 3G bash -c './jl.sh check_theory.jl order > лог 2>&1'
#   ./safe_run.sh theory 3G bash -c './jl.sh check_theory.jl tree risk > лог 2>&1'
#   ./safe_run.sh theory 3G bash -c './jl.sh check_theory.jl real > лог 2>&1'
#
# Без аргументов выполняются все разделы. Код возврата ненулевой, если хотя бы одна проверка не прошла.
#   example — невыпуклость точной модели (сверка с симулятором engine.jl)
#   relax   — ослабление F <= V, F <= R, штрафы H и поправка катов
#   market  — предположение о малом трейдере: комнаты по нулевым маркерам против точного симулятора
#   layers  — слои: точность, погрешность Δ/4, условная доля, порядок заполнения
#   order   — как часто LP нарушает порядок слоёв на 10 тестовых задачах oneshot.jl
#   tree    — LP на дереве по формулам текста: совпадение с model.jl, выпуклость, каты, конечная сходимость
#   real    — LP текста с условиями для реальных данных: совпадение с model_real.jl
#   risk    — соответствие (λ, β) диссертации и EAVaR из SDDP.jl
#   saa     — смещение оценки по выборке сценариев (точный перебор)
using JuMP, HiGHS, Random, Printf
using JuMP: termination_status      # SDDP.jl экспортирует одноимённую функцию

const ALL = ["example", "relax", "market", "layers", "order", "tree", "real", "risk", "saa"]
const WANT = isempty(ARGS) ? ALL : ARGS
all(w -> w in ALL, WANT) || error("неизвестный раздел: $WANT")
const V4DIR = @__DIR__
if !isempty(intersect(WANT, ["tree", "risk"]))
    include(joinpath(V4DIR, "model.jl"))        # подключает SDDP.jl, engine.jl, scenarios.jl
end
if "real" in WANT
    include(joinpath(V4DIR, "model_real.jl"))   # то же и real_data.jl, bootstrap.jl
end
if isempty(intersect(WANT, ["tree", "risk", "real"]))
    include(joinpath(V4DIR, "engine.jl"))
    include(joinpath(V4DIR, "scenarios.jl"))
end
"order" in WANT && include(joinpath(V4DIR, "oneshot.jl"))

const NCHECK = Ref(0)
const NFAIL = Ref(0)
function check(name, ok, info = "")
    NCHECK[] += 1
    ok || (NFAIL[] += 1)
    println(ok ? "  [верно]   " : "  [ОШИБКА]  ", name, isempty(info) ? "" : "  — " * info)
    flush(stdout)
    return ok
end
near(a, b; tol = 1e-6) = abs(a - b) <= tol * max(1.0, abs(a), abs(b))
f2(x) = @sprintf("%.4g", x)
r4(x) = @sprintf("%.4f", round(x + 1e-12, RoundNearestTiesUp; digits = 4))     # половина округляется вверх, как в таблице текста
function quiet_model()
    m = Model(HiGHS.Optimizer)
    set_silent(m)
    set_attribute(m, "threads", 1)
    return m
end

# ---------------------------------------------------------------------------------------------------------------
# Основной пример: собственный бид объёма v по цене 99 стоит за внешней заявкой 5.
# Сценарий a (вероятность p): РО на продажу 45, затем РО на покупку 20 и внешний ЛО на покупку 100 по цене 101.
# Сценарий b (вероятность 1-p): РО на продажу 15.
const EC = [97.0, 98.0, 99.0, 100.0, 101.0, 102.0]
const EBID = [100.0, 0.0, 5.0, 0.0, 0.0, 0.0]
const EASK = [0.0, 0.0, 0.0, 10.0, 10.0, 100.0]
const Ec = 0.5
const EG = 10.0
const EVMAX = 50.0
const EVA = [Event(:mo_sell, 0, 45.0), Event(:mo_buy, 0, 20.0), Event(:lo_bid, 5, 100.0)]
const EVB = [Event(:mo_sell, 0, 15.0)]

# Точные затраты сценария; r > 0 — собственный РО на покупку в конце периода, r < 0 — на продажу
function ex_cost(evs, v; r = 0.0)
    b = Book(EC, EBID, EASK)
    w = Wallet(0.0, 0.0)
    own_lo!(b, :bid, 3, v, 1)
    apply_events!(b, w, evs, Ec)
    if r != 0
        F, _ = own_mo!(b, r > 0 ? :buy : :sell, abs(r))
        for l in eachindex(EC)
            w.A += r > 0 ? -(EC[l] + Ec) * F[l] : (EC[l] - Ec) * F[l]
            w.S += sign(r) * F[l]
        end
    end
    close_position!(b, w, Ec, EG)
    return -w.A
end
ex_true(p, v; r = 0.0) = p * ex_cost(EVA, v; r) + (1 - p) * ex_cost(EVB, v; r)
ex_formula(p, v) = -p * min(v, 40.0) + 3 * (1 - p) * min(v, 10.0)

# Выпуклая оболочка точек (xs, ys) в точке x: задача LP о наименьшей выпуклой комбинации
function envelope(xs, ys, x)
    m = quiet_model()
    @variable(m, w[eachindex(xs)] >= 0)
    @constraint(m, sum(w) == 1)
    @constraint(m, sum(w .* xs) == x)
    @objective(m, Min, sum(w .* ys))
    optimize!(m)
    return objective_value(m)
end

function run_example()
    println("== example: невыпуклость точной модели")
    grid = collect(0.0:0.5:EVMAX)
    for p in (0.5, 0.25)
        d = maximum(abs(ex_true(p, v) - ex_formula(p, v)) for v in grid)
        check("точный симулятор = формула f_p(v), p=$p", d < 1e-9, "наибольшее расхождение $(f2(d))")
        println("      f_p(0), f_p(10), f_p(30), f_p(40), f_p(50) = ", join([f2(ex_true(p, v)) for v in (0.0, 10.0, 30.0, 40.0, 50.0)], ", "))
        gain = maximum(ex_true(p, v) - ex_true(p, v; r) for v in 0.0:5.0:50.0, r in -50.0:5.0:50.0)
        check("собственный РО в конце периода затрат не уменьшает, p=$p", gain < 1e-9, "наибольшая выгода $(f2(gain))")
    end
    ys = [ex_true(0.5, v) for v in grid]
    e10 = envelope(grid, ys, 10.0)
    check("p=1/2: f(10)=10, выпуклая оболочка в точке 10 равна -1.25", near(ex_true(0.5, 10.0), 10) && near(e10, -1.25), "разрыв $(f2(ex_true(0.5, 10.0) - e10))")
    mtrue = minimum(ex_true(0.5, v) for v in 0.0:0.5:25.0)
    menv = minimum(envelope(grid, ys, v) for v in 0.0:0.5:25.0)
    check("p=1/2, v<=25: минимум f равен 0, минимум оболочки -3.125", near(mtrue, 0) && near(menv, -3.125))
    check("p=1/2: среднее двух решений v=0 и v=40 хуже среднего их затрат", near(ex_true(0.5, 20.0), 5) && near((ex_true(0.5, 0.0) + ex_true(0.5, 40.0)) / 2, -2.5))
    # Погрешность линейной интерполяции по слоям в деньгах: не больше Γ Δ/4 на заявку
    Γ = EC[end] - EC[1] + EG + Ec
    worst = 0.0
    for p in (0.5, 0.25, 0.0, 1.0), Δ in (10.0, 20.0, 25.0, 50.0), v in grid
        J = round(Int, EVMAX / Δ)
        vj = [clamp(v - (j - 1) * Δ, 0.0, Δ) for j in 1:J]
        fj(X) = sum(layer_frac(X, j, Δ) * vj[j] for j in 1:J)
        worst = max(worst, abs(-p * fj(40.0) + 3 * (1 - p) * fj(10.0) - ex_true(p, v)) / (Γ * Δ / 4))
    end
    check("слои по порядку: ошибка затрат не больше Γ Δ/4", 0 < worst <= 1, "наибольшая доля от границы $(f2(worst))")
    # Критерий выпуклости: f выпукла тогда и только тогда, когда в каждой внутренней комнате сумма p_s q_s не положительна
    rng = MersenneTwister(1)
    bad = 0
    nconv = 0
    for _ in 1:4000
        n = rand(rng, 1:3)
        x = Float64.(rand(rng, 1:4, n))
        q = Float64.(rand(rng, -2:2, n))
        g(v) = sum(q[i] * min(v, x[i]) for i in 1:n)
        convex = all(g(v - 0.5) + g(v + 0.5) - 2g(v) >= -1e-9 for v in 0.5:0.5:4.5)
        crit = all(sum((q[i] for i in 1:n if x[i] == z); init = 0.0) <= 1e-9 for z in 1.0:4.0)
        nconv += convex
        bad += convex != crit
    end
    check("критерий выпуклости на 4000 случайных наборах", bad == 0, "выпуклых $nconv")
end

# ---------------------------------------------------------------------------------------------------------------
# LP первой версии: F <= V, F <= R, сумма F = R; очередь на цене: 1 — внешняя, 2 — собственная, 3 — новые внешние.
# H(side, l, k) — штраф за единицу сделки (nothing — без штрафов).
function old_branch!(m, evs, vown, H)
    L = length(EC)
    cur = Dict((s, l, k) => AffExpr(0.0) for s in 1:2, l in 1:L, k in 1:3)
    for l in 1:L
        cur[(1, l, 1)] = AffExpr(EBID[l])
        cur[(2, l, 1)] = AffExpr(EASK[l])
    end
    cur[(1, 3, 2)] = AffExpr(0.0) + vown
    A = AffExpr(0.0)
    S = AffExpr(0.0)
    pen = AffExpr(0.0)
    own = AffExpr(0.0)
    for ev in evs
        if ev.kind in (:mo_buy, :mo_sell)
            s = ev.kind == :mo_buy ? 2 : 1
            F = @variable(m, [1:L, 1:3], lower_bound = 0.0)
            @constraint(m, sum(F) == ev.x)       # вместе с F >= 0 даёт и F <= остаток РО
            for l in 1:L, k in 1:3
                @constraint(m, F[l, k] <= cur[(s, l, k)])
                cur[(s, l, k)] = cur[(s, l, k)] - F[l, k]
                H === nothing || add_to_expression!(pen, H(s, l, k), F[l, k])
            end
            for l in 1:L
                add_to_expression!(A, s == 2 ? EC[l] - Ec : -(EC[l] + Ec), F[l, 2])
                add_to_expression!(S, s == 2 ? -1.0 : 1.0, F[l, 2])
                add_to_expression!(own, 1.0, F[l, 2])
            end
        else                                       # внешний ЛО на покупку
            cur[(1, ev.l, 3)] = cur[(1, ev.l, 3)] + ev.x
        end
    end
    Zb = @variable(m, [1:L, 1:2], lower_bound = 0.0)
    Zs = @variable(m, [1:L, 1:2], lower_bound = 0.0)
    Wb = @variable(m, lower_bound = 0.0)
    Ws = @variable(m, lower_bound = 0.0)
    for l in 1:L, (i, k) in ((1, 1), (2, 3))
        @constraint(m, Zb[l, i] <= cur[(2, l, k)])
        @constraint(m, Zs[l, i] <= cur[(1, l, k)])
        add_to_expression!(A, -(EC[l] + Ec), Zb[l, i])
        add_to_expression!(A, EC[l] - Ec, Zs[l, i])
    end
    add_to_expression!(A, -(EC[end] + EG), Wb)
    add_to_expression!(A, EC[1] - EG, Ws)
    @constraint(m, S + sum(Zb) + Wb - sum(Zs) - Ws == 0)
    return A, pen, own
end

# Возрастающие по приоритету штрафы: для РО на продажу H(99, внешняя)=h, H(99, собственная)=2h, H(97)=3h, остальные между ними
function H_example(h)
    return function (s, l, k)
        s == 2 && return h * ((l - 1) * 3 + k) / 3
        l > 3 && return h * ((6 - l) * 3 + k) / 12
        l == 3 && return (h, 2h, 2.2h)[k]
        l == 2 && return (2.3h, 2.4h, 2.5h)[k]
        return (3h, 3.1h, 3.2h)[k]
    end
end

function old_lp(p, H; vfix = nothing)
    m = quiet_model()
    @variable(m, 0 <= v <= EVMAX)
    vfix === nothing || fix(v, vfix; force = true)
    Aa, Pa, oa = old_branch!(m, EVA, v, H)
    Ab, Pb, ob = old_branch!(m, EVB, v, H)
    cost = -p * Aa - (1 - p) * Ab
    pen = p * Pa + (1 - p) * Pb
    @objective(m, Min, cost + pen)
    optimize!(m)
    @assert JuMP.termination_status(m) == MOI.OPTIMAL
    slope = vfix === nothing ? NaN : dual(FixRef(v))
    return (; v = value(v), obj = objective_value(m), cost = value(cost), pen = value(pen), fa = value(oa), fb = value(ob), slope)
end

function run_relax()
    println("== relax: ослабление, штрафы, поправка катов")
    for (p, lo, tr) in ((0.5, -22.5, -5.0), (0.25, -11.25, 12.5))
        r = old_lp(p, nothing)
        check("p=$p: LP без штрафов обещает $lo, настоящие затраты $tr", near(r.obj, lo) && near(ex_true(p, r.v), tr),
            "v=$(f2(r.v)), исполнение a=$(f2(r.fa)), b=$(f2(r.fb))")
        ok = all(old_lp(p, nothing; vfix = v).obj <= ex_true(p, v) + 1e-7 for v in 0.0:2.5:50.0)
        check("p=$p: LP без штрафов — нижняя оценка f(v) на всей сетке v", ok)
        # Очередь соблюдена, но от исполнения можно отказаться: min по F из [0, min(v,x)] в каждом сценарии
        g(v) = -p * min(v, 40.0)
        gap = [ex_true(p, v) - g(v) for v in 0.0:1.0:50.0]
        want = [3 * (1 - p) * min(v, 10.0) for v in 0.0:1.0:50.0]
        check("p=$p: разрыв при соблюдённой очереди = средний убыток, от которого отказались", maximum(abs.(gap .- want)) < 1e-9, "g(40)=$(f2(g(40.0)))")
    end
    h = 4.0
    H = H_example(h)
    for p in (0.5, 0.25)
        ok = true
        base = old_lp(p, H; vfix = 0.0).obj
        for v in 0.0:2.5:50.0
            r = old_lp(p, H; vfix = v)
            ok &= near(r.fa, min(v, 40.0)) && near(r.fb, min(v, 10.0)) && near(r.cost, ex_true(p, v))
            ok &= near(r.obj - base, ex_true(p, v) - h * (p * min(v, 40.0) + (1 - p) * min(v, 10.0)); tol = 1e-5)
        end
        check("h=4, p=$p: при заданном v порядок верен, значение = f(v) - h*E min(v,x) + const", ok)
        r = old_lp(p, H)
        check("h=4, p=$p: оптимум LP со штрафами v >= 40", r.v >= 40 - 1e-6, "v=$(f2(r.v)), настоящие затраты $(f2(ex_true(p, r.v))), лучшие возможные $(f2(minimum(ex_true(p, v) for v in 0.0:1.0:50.0)))")
    end
    p = 0.25
    r = old_lp(p, H; vfix = 5.0)
    c0 = r.cost + r.slope * (0 - 5)
    check("p=1/4: исправленный кат из v*=5 в точке 0 равен 20 > f(0)=0", near(r.cost, 10) && near(r.slope, -2) && near(c0, 20), "значение $(f2(r.cost)), наклон $(f2(r.slope))")
    r40 = old_lp(p, H; vfix = 40.0)
    check("p=1/4: исправленный кат из v*=40 в точке 0 не меньше 12.5", r40.cost - 40 * r40.slope >= 12.5 - 1e-6 && -1.25 - 1e-6 <= r40.slope <= 1e-6, "наклон $(f2(r40.slope))")
    # Метод катов с поправкой
    m = quiet_model()
    @variable(m, 0 <= v <= EVMAX)
    @variable(m, θ >= -1e4)
    @objective(m, Min, θ)
    vs = Float64[]
    for _ in 1:40
        optimize!(m)
        push!(vs, value(v))
        r = old_lp(p, H; vfix = value(v))
        @constraint(m, θ >= r.cost + r.slope * (v - value(v)))
    end
    optimize!(m)
    lb = objective_value(m)
    check("p=1/4: \"нижняя оценка\" метода с поправкой катов выше настоящего минимума 0", lb > 1e-6, "оценка $(f2(lb)); последние v: $(join(f2.(vs[end-2:end]), ", ")); лучшее из опробованных f = $(f2(minimum(ex_true(p, x) for x in vs)))")
end

# ---------------------------------------------------------------------------------------------------------------
# Комнаты по нулевым маркерам против точного симулятора. Только сторона бидов; аски стоят далеко, поэтому внешний поток экзогенный.
function market_case(rng; norders, cancels)
    L = 7
    C = collect(1.0:7.0)
    bid0 = [rand(rng) < 0.7 ? Float64(rand(rng, 1:30)) : 0.0 for _ in 1:L]
    bid0[7] = 0.0
    ask0 = [zeros(6); 1e6]
    ex = Book(C, bid0, ask0)
    mk = Book(C, bid0, ask0)
    w = Wallet(0.0, 0.0)
    nstep = rand(rng, 4:14)
    when = sort(rand(rng, 1:nstep, norders))
    own = NamedTuple[]
    Xe = Float64[]; Xm = Float64[]; Fl = Float64[]
    ok = Dict(:room => true, :fill => true, :ahead => true, :depth => true, :single => true)
    for t in 1:nstep
        for i in findall(==(t), when)
            l = rand(rng, 1:6)
            vol = Float64(rand(rng, 1:20))
            push!(own, (; l, id = i, vol))
            own_lo!(ex, :bid, l, vol, i)
            push!(mk.bid[l], Ord(true, i, 0.0))
            push!(Xe, 0.0); push!(Xm, 0.0); push!(Fl, 0.0)
        end
        if cancels && !isempty(own) && rand(rng) < 0.3
            o = own[rand(rng, 1:length(own))]
            own_cancel!(ex, :bid, o.l, o.id, Float64(rand(rng, 1:10)))
        end
        u = rand(rng)
        if u < 0.5
            R = Float64(rand(rng, 1:50))
            before = [ownvol(filter(o -> o.vint == a.id, ex.bid[a.l])) for a in own]
            (_, re) = apply_event!(ex, w, Event(:mo_sell, 0, R), 0.0)
            (_, rm) = apply_event!(mk, w, Event(:mo_sell, 0, R), 0.0)
            for (i, a) in enumerate(own)
                Xe[i] += get(re, (a.l, a.id), 0.0)
                Xm[i] += get(rm, (a.l, a.id), 0.0)
                Fl[i] += before[i] - ownvol(filter(o -> o.vint == a.id, ex.bid[a.l]))
            end
        elseif u < 0.8
            e = Event(:lo_bid, rand(rng, 1:6), Float64(rand(rng, 1:20)))
            apply_event!(ex, w, e, 0.0)
            apply_event!(mk, w, e, 0.0)
        else
            e = Event(:cx_bid, rand(rng, 1:6), rand(rng))
            apply_event!(ex, w, e, 0.0)
            apply_event!(mk, w, e, 0.0)
        end
        for (i, a) in enumerate(own)
            Fa = sum((Fl[j] for (j, b) in enumerate(own) if b.l > a.l || (b.l == a.l && j < i)); init = 0.0)
            d = Xm[i] - Xe[i]
            ok[:room] &= -1e-7 <= d <= Fa + 1e-7
            if !cancels
                ok[:fill] &= abs(Fl[i] - min(a.vol, Xe[i])) < 1e-7
                e = min(a.vol, Xm[i]) - Fl[i]
                ok[:ahead] &= -1e-7 <= e <= Fa + 1e-7
                length(when) == 1 && (ok[:single] &= abs(d) < 1e-7 && abs(e) < 1e-7)
            end
        end
        ok[:depth] &= all(extvol(ex.bid[l]) >= extvol(mk.bid[l]) - 1e-7 for l in 1:L)
    end
    return ok, sum(Fl)
end

function run_market()
    println("== market: комнаты по нулевым маркерам")
    rng = MersenneTwister(11)
    for (label, norders, cancels) in (("одна заявка", 1, false), ("4 заявки", 4, false), ("4 заявки и собственные отмены", 4, true))
        acc = Dict(:room => true, :fill => true, :ahead => true, :depth => true, :single => true)
        filled = 0
        for _ in 1:5000
            ok, F = market_case(rng; norders, cancels)
            for k in keys(acc)
                acc[k] &= ok[k]
            end
            filled += F > 0
        end
        check("$label: 0 <= X_маркер - X_точно <= исполненный собственный объём впереди (5000 путей)", acc[:room], "с исполнением $filled")
        check("$label: внешняя глубина в точной модели не меньше, чем по маркерам", acc[:depth])
        if !cancels
            check("$label: накопленное исполнение = min(v, накопленная комната)", acc[:fill])
            check("$label: ошибка исполнения в [0, собственный объём впереди]", acc[:ahead])
        end
        norders == 1 && check("$label: комнаты и исполнение по маркерам точны", acc[:single])
    end
end

# ---------------------------------------------------------------------------------------------------------------
kap(X, j, Δ) = layer_frac(X, j, Δ)
fill_model(v, X, Δ) = sum(kap(X, j, Δ) * v[j] for j in eachindex(v))
inorder(V, J, Δ) = [clamp(V - (j - 1) * Δ, 0.0, Δ) for j in 1:J]
cond_rho(X0, X1, j, Δ) = kap(X0, j, Δ) >= 1 ? 0.0 : (kap(X1, j, Δ) - kap(X0, j, Δ)) / (1 - kap(X0, j, Δ))

# LP и MILP со слоями для основного примера: s[j] — ожидаемые затраты на единицу слоя j
ex_slopes(p, Δ, J) = [-p * kap(40.0, j, Δ) + 3 * (1 - p) * kap(10.0, j, Δ) for j in 1:J]
function solve_example_layers(p, Δ; ordered)
    J = round(Int, EVMAX / Δ)
    s = ex_slopes(p, Δ, J)
    m = quiet_model()
    @variable(m, 0 <= v[1:J] <= Δ)
    if ordered
        @variable(m, z[1:J], Bin)
        @constraint(m, [j = 1:J], v[j] >= Δ * z[j])
        @constraint(m, [j = 1:(J-1)], v[j+1] <= Δ * z[j])
    end
    @objective(m, Min, sum(s .* v))
    optimize!(m)
    vv = value.(v)
    # слой с нулевой ценностью на решение не влияет: считаем его пустым
    for j in 1:J
        abs(s[j]) < 1e-9 && !ordered && (vv[j] = 0.0)
    end
    return objective_value(m), vv, s
end

function run_layers()
    println("== layers: слои, доля исполнения, порядок")
    rng = MersenneTwister(3)
    Δ = 10.0
    J = 5
    e1 = 0.0; e2 = 0.0; elo = Inf; ehi = -Inf; g0 = Inf; g1 = -Inf
    for _ in 1:20000
        T = rand(rng, 1:5)
        X = [0.0; cumsum(rand(rng, T) .* 25 .* (rand(rng, T) .< 0.7))]
        q = rand(rng, 0:J)
        V = q * Δ
        v = inorder(V, J, Δ)
        rem = copy(v)
        tot = 0.0
        for t in 1:T
            F = 0.0
            for j in 1:J
                ρ = cond_rho(X[t], X[t+1], j, Δ)
                F += ρ * rem[j]
                rem[j] *= 1 - ρ
            end
            e1 = max(e1, abs(F - (min(V, X[t+1]) - min(V, X[t]))))      # точность по периодам
            tot += F
        end
        e2 = max(e2, abs(tot - fill_model(v, X[end], Δ)))                # свёртка условных долей
        W = rand(rng) * J * Δ                                             # произвольный объём, слои по порядку
        e = min(W, X[end]) - fill_model(inorder(W, J, Δ), X[end], Δ)
        elo = min(elo, e); ehi = max(ehi, e)
        u = rand(rng, J) .* Δ .* (rand(rng, J) .< 0.6)                    # произвольное заполнение
        e = min(sum(u), X[end]) - fill_model(u, X[end], Δ)
        g0 = min(g0, e); g1 = max(g1, e)
    end
    check("объём кратен Δ, слои по порядку: исполнение каждого периода точно", e1 < 1e-9, "наибольшая ошибка $(f2(e1))")
    check("произведение условных долей сворачивается в κ(X)", e2 < 1e-9)
    check("произвольный объём по порядку: ошибка в [0, Δ/4]", elo > -1e-9 && ehi <= Δ / 4 + 1e-9, "наблюдалось [$(f2(elo)), $(f2(ehi))] при Δ/4=$(Δ/4)")
    check("граница Δ/4 достигается при v = X = (q+1/2)Δ", near(min(25.0, 25.0) - fill_model(inorder(25.0, J, Δ), 25.0, Δ), Δ / 4))
    check("произвольное заполнение: ошибка в [0, Vmax/2]", g0 > -1e-9 && g1 <= J * Δ / 2 + 1e-9, "наблюдалось [$(f2(g0)), $(f2(g1))]")
    top = [0.0, 0.0, 10.0, 10.0]
    check("граница Vmax/2 достигается: заполнены верхние слои, X = Vmax/2", near(min(20.0, 20.0) - fill_model(top, 20.0, Δ), 20.0))
    for (p, lpv, tr, ov, ovol) in ((0.5, -15.0, 0.0, -5.0, 40.0), (0.25, -7.5, 15.0, 0.0, 0.0))
        obj, v, s = solve_example_layers(p, 10.0; ordered = false)
        V = sum(v)
        check("p=$p, Δ=10: LP берёт слои 2-4 и обещает $lpv, настоящие затраты $tr", near(obj, lpv) && near(V, 30) && v[1] < 1e-6 && near(ex_true(p, V), tr),
            "наклоны $(join(f2.(s), ", ")); слои $(join(f2.(v), ", "))")
        obj, v, _ = solve_example_layers(p, 10.0; ordered = true)
        check("p=$p, Δ=10: с порядком слоёв (MILP) оптимум $ov", near(obj, ov; tol = 1e-5) && near(ex_true(p, sum(v)), ov; tol = 1e-5) && (p == 0.25 || near(sum(v), ovol; tol = 1e-5)), "объём $(f2(sum(v)))")
        obj, v, s = solve_example_layers(p, 50.0; ordered = false)
        check("p=$p, один слой Δ=50: решение оптимально и для точной модели", near(ex_true(p, sum(v)), ov), "наклон $(f2(s[1])), объём $(f2(sum(v))), LP обещает $(f2(obj)), точно $(f2(ex_true(p, sum(v))))")
    end
    # Отмены: снятие заявки целиком оставляет ошибку в [0, Δ/4]; частичная отмена внутри слоя может сменить её знак
    function cancel_path(V, J, path)
        v = inorder(V, J, Δ); r = V; X = 0.0; fm = 0.0; fe = 0.0; lo = 0.0; hi = 0.0
        for (x, share) in path
            M = share .* v
            for j in 1:J
                ρ = cond_rho(X, X + x, j, Δ)
                fm += ρ * v[j]
                v[j] = (1 - ρ) * (v[j] - M[j])
            end
            X += x
            f = min(r, x); fe += f; r -= f
            r -= min(sum(M), r)
            lo = min(lo, fe - fm); hi = max(hi, fe - fm)
        end
        return lo, hi
    end
    w0 = 0.0; w1 = 0.0; pmin = 0.0; pmax = 0.0
    for _ in 1:20000
        T = rand(rng, 1:6); K = rand(rng, 1:3); stop = rand(rng, 1:T+1)
        lo, hi = cancel_path(rand(rng) * K * Δ, K, [(rand(rng) * 0.9Δ, t >= stop ? 1.0 : 0.0) for t in 1:T])
        w0 = min(w0, lo); w1 = max(w1, hi)
        lo, hi = cancel_path(Δ, 1, [(rand(rng) * 0.6Δ, rand(rng, (0.0, rand(rng)))) for _ in 1:T])
        pmin = min(pmin, lo); pmax = max(pmax, hi)
    end
    check("снятие заявки целиком: ошибка в [0, Δ/4]", w0 > -1e-9 && w1 <= Δ / 4 + 1e-9, "наблюдалось [$(f2(w0)), $(f2(w1))]")
    check("частичная отмена внутри слоя: модель может и завысить исполнение", pmin < -1e-3, "один слой, наблюдалось [$(f2(pmin)), $(f2(pmax))]")
    # Плата, растущая с номером слоя, не всегда выбирает упорядоченное решение, хотя оно есть среди равноценных
    let q = (-1.0, 1.0, -1.0), x = (Δ, 2Δ, 3Δ)
        s = [sum(q[i] * kap(x[i], j, Δ) for i in 1:3) for j in 1:3]
        m = quiet_model()
        @variable(m, 0 <= v[1:3] <= Δ)
        @objective(m, Min, sum((s[j] + 1e-3 * j) * v[j] for j in 1:3))
        optimize!(m)
        vv = value.(v)
        check("σ=(-1,0,-1): равноценное упорядоченное решение есть, но с платой слой 2 пуст", near(s[1], -1) && abs(s[2]) < 1e-9 && near(s[3], -1) && near(sum(s .* vv), sum(s) * Δ) && vv[2] < 1e-6 && vv[3] > Δ - 1e-6,
            "слои $(join(f2.(vv), ", "))")
    end
    # Если наклоны слоёв не убывают, порядок не нарушается
    bad = 0; mono = 0
    for _ in 1:3000
        n = rand(rng, 1:4)
        x = rand(rng, n) .* 50
        q = randn(rng, n)
        s = [sum(q[i] * kap(x[i], j, Δ) for i in 1:n) for j in 1:J]
        all(diff(s) .>= 0) || continue
        mono += 1
        lpv = sum(min.(s, 0.0)) * Δ
        ordv = minimum(sum(s[1:k]; init = 0.0) * Δ for k in 0:J)
        bad += !near(lpv, ordv)
    end
    check("неубывающие наклоны: оптимум LP достигается при заполнении по порядку", bad == 0 && mono > 0, "проверено наборов $mono")
end

# ---------------------------------------------------------------------------------------------------------------
# LP на дереве по формулам раздела 4.4.1. Состояние x = (A, S, v), решение u = (Lo, M, R). s = 1 — биды, 2 — аски.
struct Ctx
    inst::Instance
    nodes::Vector{TreeNode}
    data::Dict{Int,NodeData}
    Δ::Float64
    J::Int                 # слоёв
    K::Int                 # собственных партий на цену и сторону
    Rmax::Float64
    μ::Float64
    λ::Float64
    β::Float64
end
function make_ctx(inst, nodes; Δ, Rmax, μ = 50.0, λ = 0.0, β = 0.5)
    data = Dict(n.id => node_data(inst, nodes, n.id) for n in nodes)
    return Ctx(inst, nodes, data, Δ, ceil(Int, inst.Vmax / Δ), maximum(n.depth for n in nodes), Rmax, μ, λ, β)
end
isleaf(ctx, n) = isempty(ctx.nodes[n].children)
function rho(ctx, n, s, l, k, j)
    d = ctx.data[n]
    return cond_rho(get(d.cum_prev, (s, l, k), 0.0), get(d.cum_now, (s, l, k), 0.0), j, ctx.Δ)
end
nL(ctx) = length(ctx.inst.C)

# Узел исполнения n: исполнение F = ρ v, отмены и новые ЛО, собственные РО; для n из N_T — закрытие позиции
function exec!(m, ctx, n, x, u)
    (; C, c, G) = ctx.inst
    d = ctx.data[n]
    L = nL(ctx)
    t = ctx.nodes[n].depth
    A = AffExpr(0.0) + x.A
    S = AffExpr(0.0) + x.S
    v = Array{AffExpr}(undef, 2, L, ctx.K, ctx.J)
    for s in 1:2, l in 1:L, k in 1:ctx.K, j in 1:ctx.J
        ρ = rho(ctx, n, s, l, k, j)
        if ρ > 0
            add_to_expression!(A, s == 1 ? -ρ * (C[l] + c) : ρ * (C[l] - c), x.v[s, l, k, j])
            add_to_expression!(S, s == 1 ? ρ : -ρ, x.v[s, l, k, j])
        end
        if k == t + 1
            v[s, l, k, j] = (d.allowed[(s == 1 ? :bid : :ask, l)] ? 1.0 : 0.0) * u.Lo[s, l, j] + AffExpr(0.0)
        else
            v[s, l, k, j] = (1 - ρ) * (x.v[s, l, k, j] - u.M[s, l, k, j]) + AffExpr(0.0)
        end
    end
    F = @variable(m, [1:2, 1:L], lower_bound = 0.0)       # 1 — покупка по аскам, 2 — продажа по бидам
    U = @variable(m, [1:2], lower_bound = 0.0)
    @constraint(m, [s = 1:2], sum(F[s, :]) + U[s] == u.R[s])
    for l in 1:L
        add_to_expression!(A, -(C[l] + c), F[1, l])
        add_to_expression!(A, C[l] - c, F[2, l])
        add_to_expression!(S, 1.0, F[1, l])
        add_to_expression!(S, -1.0, F[2, l])
    end
    add_to_expression!(A, -ctx.μ, U[1])
    add_to_expression!(A, -ctx.μ, U[2])
    if isleaf(ctx, n)
        Z = @variable(m, [1:2, 1:L], lower_bound = 0.0)
        W = @variable(m, [1:2], lower_bound = 0.0)
        for l in 1:L
            @constraint(m, F[1, l] + Z[1, l] <= d.E_ask[l])
            @constraint(m, F[2, l] + Z[2, l] <= d.E_bid[l])
            add_to_expression!(A, -(C[l] + c), Z[1, l])
            add_to_expression!(A, C[l] - c, Z[2, l])
        end
        add_to_expression!(A, -(C[L] + G), W[1])
        add_to_expression!(A, C[1] - G, W[2])
        @constraint(m, S + sum(Z[1, :]) + W[1] - sum(Z[2, :]) - W[2] == 0)
    else
        @constraint(m, [l = 1:L], F[1, l] <= d.E_ask[l])
        @constraint(m, [l = 1:L], F[2, l] <= d.E_bid[l])
    end
    return (; A, S, v), U
end

function decision!(m, ctx, x)
    L = nL(ctx)
    Lo = @variable(m, [1:2, 1:L, 1:ctx.J], lower_bound = 0.0, upper_bound = ctx.Δ)
    M = @variable(m, [1:2, 1:L, 1:ctx.K, 1:ctx.J], lower_bound = 0.0)
    R = @variable(m, [1:2], lower_bound = 0.0, upper_bound = ctx.Rmax)
    @constraint(m, [s = 1:2, l = 1:L, k = 1:ctx.K, j = 1:ctx.J], M[s, l, k, j] <= x.v[s, l, k, j])
    return (; Lo, M, R)
end

# (1-λ)E + λ(α + E[y]/β)
function risk_expr!(m, ctx, ps, cs)
    mean = sum(p * z for (p, z) in zip(ps, cs))
    ctx.λ == 0 && return mean
    α = @variable(m)
    y = @variable(m, [1:length(cs)], lower_bound = 0.0)
    @constraint(m, [i = 1:length(cs)], y[i] >= cs[i] - α)
    return (1 - ctx.λ) * mean + ctx.λ * (α + sum(ps[i] * y[i] for i in 1:length(cs)) / ctx.β)
end

function cost_D!(m, ctx, n, x)
    u = decision!(m, ctx, x)
    ch = ctx.nodes[n].children
    return risk_expr!(m, ctx, [ctx.nodes[i].prob for i in ch], [cost_P!(m, ctx, i, x, u) for i in ch])
end
function cost_P!(m, ctx, n, x, u)
    y, _ = exec!(m, ctx, n, x, u)
    return isleaf(ctx, n) ? -y.A : cost_D!(m, ctx, n, y)
end

# Наибольшее число собственных заявок плана на одном пути дерева
function plan_orders(ctx, plan, n)
    isleaf(ctx, n) && return 0
    here = any(i -> !isleaf(ctx, i), ctx.nodes[n].children) ? count(>(0), plan[n].Lo) : 0      # в узлах N_T новые ЛО не нужны
    return here + maximum(plan_orders(ctx, plan, i) for i in ctx.nodes[n].children)
end

zerostate(ctx) = (; A = 0.0, S = 0.0, v = zeros(2, nL(ctx), ctx.K, ctx.J))
flat(x) = [x.A; x.S; vec(x.v)]
flatu(u) = [vec(u.Lo); vec(u.M); vec(u.R)]
nx(ctx) = 2 + 2 * nL(ctx) * ctx.K * ctx.J
nu(ctx) = 2 * nL(ctx) * ctx.J * (1 + ctx.K) + 2
unflat(ctx, z) = (; A = z[1], S = z[2], v = reshape(z[3:nx(ctx)], 2, nL(ctx), ctx.K, ctx.J))
function unflatu(ctx, z)
    a = 2 * nL(ctx) * ctx.J
    b = a * ctx.K
    return (; Lo = reshape(z[1:a], 2, nL(ctx), ctx.J), M = reshape(z[a+1:a+b], 2, nL(ctx), ctx.K, ctx.J), R = z[a+b+1:a+b+2])
end

# Точные значения Q_n(x) и P_n(x, u): LP на всём поддереве
function Qexact(ctx, n, x)
    m = quiet_model()
    @objective(m, Min, cost_D!(m, ctx, n, x))
    optimize!(m)
    @assert JuMP.termination_status(m) == MOI.OPTIMAL JuMP.termination_status(m)
    return objective_value(m)
end
function Pexact(ctx, n, x, u)
    m = quiet_model()
    @objective(m, Min, cost_P!(m, ctx, n, x, u))
    optimize!(m)
    @assert JuMP.termination_status(m) == MOI.OPTIMAL JuMP.termination_status(m)
    return objective_value(m)
end

# Вложенная декомпозиция: отдельные подзадачи узлов исполнения P_n и узлов решения D_n, каты по узлам
struct Cut
    a::Float64
    g::Vector{Float64}
end
mutable struct Sub
    m::Model
    zin::Vector{VariableRef}
    θ::Vector{VariableRef}
    out::Vector{Any}          # выражения выхода
end
function subP(ctx, n, B)
    m = quiet_model()
    @variable(m, z[1:(nx(ctx)+nu(ctx))])
    x = unflat(ctx, z[1:nx(ctx)])
    u = unflatu(ctx, z[nx(ctx)+1:end])
    y, _ = exec!(m, ctx, n, x, u)
    if isleaf(ctx, n)
        @objective(m, Min, -y.A)
        return Sub(m, z, VariableRef[], Any[])
    end
    @variable(m, θ >= -B)
    @objective(m, Min, θ)
    return Sub(m, z, [θ], collect(Any, flat(y)))
end
function subD(ctx, n, B)
    m = quiet_model()
    @variable(m, z[1:nx(ctx)])
    x = unflat(ctx, z)
    u = decision!(m, ctx, x)
    ch = ctx.nodes[n].children
    θ = @variable(m, [1:length(ch)], lower_bound = -B)
    @objective(m, Min, risk_expr!(m, ctx, [ctx.nodes[i].prob for i in ch], θ))
    return Sub(m, z, θ, collect(Any, [z; flatu(u)]))
end
function solve_sub!(s::Sub, z)
    fix.(s.zin, z; force = true)
    optimize!(s.m)
    @assert JuMP.termination_status(s.m) == MOI.OPTIMAL JuMP.termination_status(s.m)
    return objective_value(s.m)
end
slope(s::Sub) = [dual(FixRef(v)) for v in s.zin]

function nested_benders(ctx, x0; maxit = 400, tol = 1e-6)
    L = nL(ctx)
    vol = 2 * L * ctx.K * ctx.J * ctx.Δ * 2 + 2 * ctx.Rmax * ctx.K + abs(x0.S)
    B = (ctx.inst.C[end] + ctx.inst.G) * vol + abs(x0.A)      # заведомо верная нижняя граница затрат -B
    P = Dict(n.id => subP(ctx, n.id, B) for n in ctx.nodes if n.id > 1)
    D = Dict(n.id => subD(ctx, n.id, B) for n in ctx.nodes if !isempty(n.children))
    cutsP = [(n, Cut[]) for n in 1:length(ctx.nodes)]          # каты функций P_n
    cutsQ = [(n, Cut[]) for n in 1:length(ctx.nodes)]          # каты функций Q_n
    lb = -Inf; ub = Inf
    trace = Tuple{Float64,Float64}[]
    for it in 1:maxit
        zD = Dict(1 => flat(x0)); zP = Dict{Int,Vector{Float64}}()
        # прямой ход по всем узлам
        for n in ctx.nodes
            if n.id > 1
                val = solve_sub!(P[n.id], zP[n.id])
                isempty(n.children) || (zD[n.id] = [value(e) for e in P[n.id].out])
            end
            isempty(n.children) && continue
            for i in 3:nx(ctx)                                  # убрать отрицательные нули решателя
                zD[n.id][i] = max(zD[n.id][i], 0.0)
            end
            val = solve_sub!(D[n.id], zD[n.id])
            n.id == 1 && (lb = val)
            out = [value(e) for e in D[n.id].out]
            for i in 1:length(out)
                i == 1 || i == 2 || (out[i] = max(out[i], 0.0))
            end
            # M <= v с точностью решателя
            for ch in n.children
                zP[ch] = out
            end
        end
        # настоящая ценность найденной политики
        cost = Dict{Int,Float64}()
        for n in reverse(ctx.nodes)
            if isempty(n.children)
                cost[n.id] = solve_sub!(P[n.id], zP[n.id])
            else
                ps = [ctx.nodes[i].prob for i in n.children]
                cs = [cost[i] for i in n.children]
                cost[n.id] = eavar(ps, cs, ctx.λ, ctx.β)
            end
        end
        ub = min(ub, cost[1])
        push!(trace, (lb, ub))
        ub - lb <= tol * max(1.0, abs(ub)) && return (; lb, ub, it, cutsP, cutsQ, trace)
        # обратный ход: каты без каких-либо поправок
        for n in reverse(ctx.nodes)
            if !isempty(n.children)
                for (i, ch) in enumerate(n.children)
                    val = solve_sub!(P[ch], zP[ch])
                    g = slope(P[ch])
                    push!(cutsP[ch][2], Cut(val - sum(g .* zP[ch]), g))
                    @constraint(D[n.id].m, D[n.id].θ[i] >= val + sum(g .* (D[n.id].out .- zP[ch])))
                end
                if n.id > 1
                    val = solve_sub!(D[n.id], zD[n.id])
                    g = slope(D[n.id])
                    push!(cutsQ[n.id][2], Cut(val - sum(g .* zD[n.id]), g))
                    @constraint(P[n.id].m, P[n.id].θ[1] >= val + sum(g .* (P[n.id].out .- zD[n.id])))
                end
            end
        end
    end
    return (; lb, ub, it = maxit, cutsP, cutsQ, trace)
end

# (1-λ)E + λ AV@R_β: среднее худшей доли β затрат
function eavar(ps, cs, λ, β)
    mean = sum(ps .* cs)
    λ == 0 && return mean
    left = β
    a = 0.0
    for i in sortperm(cs; rev = true)
        w = min(ps[i], left)
        a += w * cs[i]
        left -= w
        left <= 1e-15 && break
    end
    return (1 - λ) * mean + λ * a / β
end

# Фиксированный план: в каждом узле решения объёмы новых ЛО, новые (уменьшенные) объёмы стоящих заявок и РО.
# Точная ценность при предположении о малом трейдере: исполнение min(V, X), комнаты и глубина по нулевым маркерам.
function random_plan(rng, ctx; whole)
    L = nL(ctx)
    J, Δ = ctx.J, ctx.Δ
    vol() = whole ? rand(rng, 0:J) * Δ : rand(rng) * J * Δ
    plan = Dict{Int,Any}()
    for n in ctx.nodes
        isempty(n.children) && continue
        Lo = [rand(rng) < 0.6 ? vol() : 0.0 for s in 1:2, l in 1:L]
        cut = whole ? [rand(rng) < 0.3 ? rand(rng, 0:J) * Δ : Inf for s in 1:2, l in 1:L, k in 1:ctx.K] : [rand(rng) < 0.3 ? 0.0 : Inf for s in 1:2, l in 1:L, k in 1:ctx.K]
        plan[n.id] = (; Lo, cut, R = [rand(rng) < 0.5 ? rand(rng) * ctx.Rmax : 0.0 for _ in 1:2])
    end
    return plan
end
function greedy_fill(E, R)
    F = zeros(length(E))
    for l in eachindex(E)
        F[l] = min(E[l], R)
        R -= F[l]
    end
    return F, R
end
function plan_exact(ctx, plan, n, A, S, V)
    (; C, c, G) = ctx.inst
    L = nL(ctx)
    pl = plan[n]
    cs = Float64[]; ps = Float64[]
    for ch in ctx.nodes[n].children
        d = ctx.data[ch]
        a = A; q = S
        W = copy(V)
        for s in 1:2, l in 1:L, k in 1:ctx.K
            F = min(V[s, l, k], get(d.cum_now, (s, l, k), 0.0)) - min(V[s, l, k], get(d.cum_prev, (s, l, k), 0.0))
            a += s == 1 ? -(C[l] + c) * F : (C[l] - c) * F
            q += s == 1 ? F : -F
            W[s, l, k] = min(W[s, l, k], pl.cut[s, l, k])
            if k == ctx.nodes[ch].depth + 1
                W[s, l, k] = d.allowed[(s == 1 ? :bid : :ask, l)] ? pl.Lo[s, l] : 0.0
            end
        end
        Eb = reverse(d.E_bid); Ea = copy(d.E_ask)
        F, U = greedy_fill(Ea, pl.R[1])
        a -= sum((C .+ c) .* F) + ctx.μ * U; q += sum(F); Ea .-= F
        F, U = greedy_fill(Eb, pl.R[2])
        a += sum((reverse(C) .- c) .* F) - ctx.μ * U; q -= sum(F); Eb .-= F
        if isleaf(ctx, ch)
            if q > 0
                F, U = greedy_fill(Eb, q)
                a += sum((reverse(C) .- c) .* F) + (C[1] - G) * U
            else
                F, U = greedy_fill(Ea, -q)
                a -= sum((C .+ c) .* F) + (C[end] + G) * U
            end
            push!(cs, -a)
        else
            push!(cs, plan_exact(ctx, plan, ch, a, q, W))
        end
        push!(ps, ctx.nodes[ch].prob)
    end
    return eavar(ps, cs, ctx.λ, ctx.β)
end
function plan_lp(ctx, plan, x0)
    m = quiet_model()
    function rec(n, x)
        pl = plan[n]
        L = nL(ctx)
        Lo = [inorder(pl.Lo[s, l], ctx.J, ctx.Δ)[j] for s in 1:2, l in 1:L, j in 1:ctx.J]
        M = [pl.cut[s, l, k] <= (j - 1) * ctx.Δ + 1e-9 ? x.v[s, l, k, j] : 0.0 * x.v[s, l, k, j] for s in 1:2, l in 1:L, k in 1:ctx.K, j in 1:ctx.J]
        u = (; Lo, M, pl.R)
        ch = ctx.nodes[n].children
        cs = map(ch) do i
            y, _ = exec!(m, ctx, i, x, u)
            isleaf(ctx, i) ? -y.A : rec(i, y)
        end
        return risk_expr!(m, ctx, [ctx.nodes[i].prob for i in ch], cs)
    end
    @objective(m, Min, rec(1, x0))
    optimize!(m)
    @assert JuMP.termination_status(m) == MOI.OPTIMAL
    return objective_value(m)
end

const TFLOW = (mo_sizes = [10, 40, 80, 120], lo_sizes = [10, 30, 50], p_lo = 0.2, p_cx = 0.15, keep = 0.6)
tree_inst(; Vmax = 30.0) = Instance(collect(98.0:103.0), [120.0, 60.0, 30.0, 0, 0, 0], [0, 0, 0, 30.0, 60.0, 120.0], 0.05, 5.0, Vmax)

function random_state(rng, ctx, depth)
    x = zerostate(ctx)
    for s in 1:2, l in 1:nL(ctx), k in 1:min(ctx.K, depth + 1), j in 1:ctx.J
        rand(rng) < 0.5 && (x.v[s, l, k, j] = rand(rng) * ctx.Δ)
    end
    return (; A = 100 * randn(rng), S = 40 * randn(rng), v = x.v)
end
function random_decision(rng, ctx, x)
    return (; Lo = ctx.Δ .* rand(rng, 2, nL(ctx), ctx.J), M = rand(rng, size(x.v)...) .* x.v, R = ctx.Rmax .* rand(rng, 2))
end
mixs(a, b, t) = (; A = t * a.A + (1 - t) * b.A, S = t * a.S + (1 - t) * b.S, v = t .* a.v .+ (1 - t) .* b.v)
mixu(a, b, t) = (; Lo = t .* a.Lo .+ (1 - t) .* b.Lo, M = t .* a.M .+ (1 - t) .* b.M, R = t .* a.R .+ (1 - t) .* b.R)

# Состояние корня: позиция S0 и стоящие заявки v0[сторона, цена], разложенные по слоям по порядку
function start_state(ctx, v0, S0)
    x = zerostate(ctx)
    for s in 1:2, l in 1:nL(ctx), j in 1:ctx.J
        x.v[s, l, 1, j] = clamp(v0[s, l] - (j - 1) * ctx.Δ, 0.0, ctx.Δ)
    end
    return (; A = 0.0, S = S0, v = x.v)
end
const V0TEST = [0.0 0.0 25.0 0.0 0.0 0.0; 0.0 0.0 0.0 10.0 30.0 0.0]

function run_tree()
    println("== tree: LP на дереве")
    inst = tree_inst()
    Γ = inst.C[end] - inst.C[1] + inst.G + inst.c
    v0 = V0TEST
    println("   Γ = C^L - C^1 + G + c = $(f2(Γ)), цена неисполненного РО μ = 50")
    # 1. Совпадение с рабочей реализацией model.jl
    for (seed, depth, br, Δ) in ((1, 2, 3, 15.0), (2, 2, 3, 30.0), (3, 3, 2, 15.0))
        nodes = build_tree(inst, depth, br; seed, flow = TFLOW)
        ctx = make_ctx(inst, nodes; Δ, Rmax = 40.0)
        x0 = start_state(ctx, v0, 7.0)
        q = Qexact(ctx, 1, x0)
        model, _ = build_model(inst, nodes; Δ, Rmax = 40.0, S0 = 7.0, v0)
        de = SDDP.deterministic_equivalent(model, HiGHS.Optimizer)
        set_silent(de)
        optimize!(de)
        # model.jl сдвигает цены на P0; позиция S0 на входе переоценивается на S0*P0
        shift = -7.0 * sum(inst.C) / 6
        check("дерево $depth уровня по $br, Δ=$Δ: LP текста = LP model.jl", near(q, objective_value(de) + shift; tol = 1e-6), "$(f2(q)) и $(f2(objective_value(de) + shift)), узлов $(length(nodes))")
    end
    # 1а. Точность на дереве при фиксированном плане
    rng = MersenneTwister(21)
    for (whole, λ) in ((true, 0.0), (true, 0.5), (false, 0.0), (false, 0.5))
        worst = 0.0; ratio = 0.0; lim = true
        for it in 1:40
            nodes = build_tree(inst, 3, 2; seed = 100 + it, flow = TFLOW)
            ctx = make_ctx(inst, nodes; Δ = 10.0, Rmax = 60.0, λ, β = 0.4)
            plan = random_plan(rng, ctx; whole)
            V = zeros(2, 6, ctx.K)
            for s in 1:2, l in 1:6
                rand(rng) < 0.5 && (V[s, l, 1] = whole ? rand(rng, 0:ctx.J) * ctx.Δ : rand(rng) * ctx.J * ctx.Δ)
            end
            S0 = 10 * randn(rng)
            x0 = (; A = AffExpr(0.0), S = AffExpr(S0), v = [AffExpr(clamp(V[s, l, k] - (j - 1) * ctx.Δ, 0.0, ctx.Δ)) for s in 1:2, l in 1:6, k in 1:ctx.K, j in 1:ctx.J])
            e = abs(plan_lp(ctx, plan, x0) - plan_exact(ctx, plan, 1, 0.0, S0, V))
            norder = count(>(0), V) + plan_orders(ctx, plan, 1)
            worst = max(worst, e)
            ratio = max(ratio, e / (Γ * ctx.Δ / 4 * norder))
        end
        whole ? check("λ=$λ: план с объёмами, кратными Δ, и отменой целых слоёв: LP = точные затраты (40 деревьев)", worst < 1e-5, "наибольшее расхождение $(f2(worst))") :
        check("λ=$λ: произвольные объёмы, ОМ снимают заявки целиком: расхождение не больше Γ Δ/4 на заявку (40 деревьев)", 0 < ratio <= 1, "наибольшая доля от границы $(f2(ratio)), расхождение до $(f2(worst))")
    end
    # 2. Выпуклость, конечность, сдвиг по A, наклон по S
    rng = MersenneTwister(5)
    for λ in (0.0, 0.5)
        nodes = build_tree(inst, 2, 3; seed = 4, flow = TFLOW)
        ctx = make_ctx(inst, nodes; Δ = 15.0, Rmax = 40.0, λ, β = 0.4)
        worst = -Inf; worstP = -Inf; ea = 0.0; sl = Float64[]
        for _ in 1:60
            a = random_state(rng, ctx, 0); b = random_state(rng, ctx, 0); t = rand(rng)
            qa = Qexact(ctx, 1, a); qb = Qexact(ctx, 1, b)
            worst = max(worst, Qexact(ctx, 1, mixs(a, b, t)) - t * qa - (1 - t) * qb)
            ua = random_decision(rng, ctx, a); ub = random_decision(rng, ctx, b)
            n = rand(rng, 2:4)
            worstP = max(worstP, Pexact(ctx, n, mixs(a, b, t), mixu(ua, ub, t)) - t * Pexact(ctx, n, a, ua) - (1 - t) * Pexact(ctx, n, b, ub))
            ea = max(ea, abs(Qexact(ctx, 1, (; A = a.A + 10, a.S, a.v)) - qa + 10))
            push!(sl, (Qexact(ctx, 1, (; a.A, S = a.S + 3, a.v)) - qa) / 3)
        end
        check("λ=$λ: задача разрешима во всех случайных состояниях, Q выпукла (60 троек точек)", worst < 1e-5, "наибольшее нарушение $(f2(worst))")
        check("λ=$λ: P_n выпукла по (x, u)", worstP < 1e-5, "наибольшее нарушение $(f2(worstP))")
        check("λ=$λ: Q(A+δ, S, v) = Q(A, S, v) - δ", ea < 1e-5)
        lo, hi = -(inst.C[end] + inst.G), -(inst.C[1] - inst.G)
        check("λ=$λ: наклон по S лежит в [-(C^L+G), -(C^1-G)]", all(lo - 1e-6 .<= sl .<= hi + 1e-6), "наблюдалось [$(f2(minimum(sl))), $(f2(maximum(sl)))] в [$lo, $hi]")
    end
    # 3. Собственный РО исполняется по порядку цен и целиком, если μ >= Γ; при малом μ модель от него отказывается
    nodes = build_tree(inst, 2, 3; seed = 4, flow = TFLOW)
    for μ in (Γ, 1.0)
        ctx = make_ctx(inst, nodes; Δ = 30.0, Rmax = 200.0, μ)
        diff = 0.0
        for _ in 1:60
            x = random_state(rng, ctx, 0); u = random_decision(rng, ctx, x)
            n = rand(rng, 2:length(nodes))
            free = Pexact(ctx, n, x, u)
            d = ctx.data[n]
            m = quiet_model()
            y, U = exec!(m, ctx, n, x, u)
            @constraint(m, U[1] == max(0.0, u.R[1] - sum(d.E_ask)))
            @constraint(m, U[2] == max(0.0, u.R[2] - sum(d.E_bid)))
            @objective(m, Min, isleaf(ctx, n) ? -y.A : cost_D!(m, ctx, n, y))
            optimize!(m)
            diff = max(diff, objective_value(m) - free)
        end
        if μ == Γ
            check("μ = Γ: РО исполняется полностью в пределах глубины", diff < 1e-5, "наибольшая выгода от отказа $(f2(diff))")
        else
            check("μ = 1 < Γ: модель может выгодно отказаться от РО, условие μ >= Γ нужно", diff > 1e-3, "наибольшая выгода от отказа $(f2(diff))")
        end
    end
    # 4. Вложенная декомпозиция: конечное число итераций, каты — нижние оценки
    for (seed, λ, Δ) in ((4, 0.0, 30.0), (4, 0.5, 30.0), (6, 0.0, 15.0), (6, 0.5, 15.0))
        nodes = build_tree(inst, 2, 3; seed, flow = TFLOW)
        ctx = make_ctx(inst, nodes; Δ, Rmax = 40.0, λ, β = 0.4)
        x0 = start_state(ctx, v0, 7.0)
        q = Qexact(ctx, 1, x0)
        r = nested_benders(ctx, x0)
        check("seed=$seed, λ=$λ: декомпозиция сошлась к оптимуму LP", near(r.lb, q; tol = 2e-6) && near(r.ub, q; tol = 2e-6), "LP $(f2(q)), итераций $(r.it)")
        check("seed=$seed, λ=$λ: нижняя оценка не убывает и не выше оптимума", all(diff(first.(r.trace)) .>= -1e-5) && all(first.(r.trace) .<= q + 1e-5))
        viol = -Inf; ncut = 0
        for (n, cuts) in r.cutsP, cut in cuts
            rand(rng) < 0.5 && continue
            x = random_state(rng, ctx, nodes[n].depth - 1); u = random_decision(rng, ctx, x)
            viol = max(viol, cut.a + sum(cut.g .* [flat(x); flatu(u)]) - Pexact(ctx, n, x, u)); ncut += 1
        end
        for (n, cuts) in r.cutsQ, cut in cuts
            x = random_state(rng, ctx, nodes[n].depth)
            viol = max(viol, cut.a + sum(cut.g .* flat(x)) - Qexact(ctx, n, x)); ncut += 1
        end
        check("seed=$seed, λ=$λ: каты без поправок не выше настоящих функций", viol < 1e-4, "проверено катов $ncut, наибольшее превышение $(f2(viol))")
    end
end

# ---------------------------------------------------------------------------------------------------------------
# Условия для реальных данных: заявки только на ценах Q, предел Vmax на цену, плата fee за единицу стоящего объёма,
# режим persist=false (M = v). Затраты и плата вместе должны совпасть с model_real.jl.
function cost_Dreal!(m, ctx, n, x; Q, persist, fee)
    u = decision!(m, ctx, x)
    pay = AffExpr(0.0)
    for s in 1:2, l in 1:nL(ctx)
        if !((s, l) in Q)
            @constraint(m, [j = 1:ctx.J], u.Lo[s, l, j] == 0)
        end
        persist || @constraint(m, [k = 1:ctx.K, j = 1:ctx.J], u.M[s, l, k, j] == x.v[s, l, k, j])
        stand = sum(x.v[s, l, k, j] - u.M[s, l, k, j] for k in 1:ctx.K, j in 1:ctx.J) + sum(u.Lo[s, l, :])
        @constraint(m, stand <= ctx.inst.Vmax)
        add_to_expression!(pay, fee, stand)
    end
    cost = AffExpr(0.0) + pay
    for i in ctx.nodes[n].children
        y, _ = exec!(m, ctx, i, x, u)
        add_to_expression!(cost, ctx.nodes[i].prob, isleaf(ctx, i) ? -y.A : cost_Dreal!(m, ctx, i, y; Q, persist, fee))
    end
    return cost
end
function run_real()
    println("== real: LP текста и model_real.jl")
    inst = tree_inst()
    Q = [(1, 1), (1, 2), (1, 3), (1, 4), (2, 3), (2, 4), (2, 5), (2, 6)]
    shift = -7.0 * sum(inst.C) / 6          # модель сдвигает цены на P0, позиция S0 переоценивается
    for (seed, depth, br, Δ, persist, mo) in ((1, 2, 4, 30.0, false, false), (2, 2, 4, 30.0, true, false), (3, 3, 2, 30.0, true, true), (4, 3, 2, 15.0, true, true), (5, 3, 2, 30.0, false, true))
        nodes = build_tree(inst, depth, br; seed, flow = TFLOW)
        ctx = make_ctx(inst, nodes; Δ, Rmax = mo ? 40.0 : 0.0)
        m = quiet_model()
        @objective(m, Min, cost_Dreal!(m, ctx, 1, start_state(ctx, V0TEST, 7.0); Q, persist, fee = 0.01))
        optimize!(m)
        q = objective_value(m)
        model, _ = build_real_model(inst, nodes, ctx.data, Q, V0TEST; S0 = 7.0, allow_mo = mo, Rmax = 40.0, persist, Δ, eps = 0.01)
        de = SDDP.deterministic_equivalent(model, HiGHS.Optimizer)
        set_silent(de)
        optimize!(de)
        d = objective_value(de) + shift
        check("дерево $depth уровня по $br, Δ=$Δ, persist=$persist, РО=$mo: LP текста = LP model_real.jl", near(q, d; tol = 1e-6), @sprintf("%.4f и %.4f", q, d))
    end
end

# ---------------------------------------------------------------------------------------------------------------
function run_risk()
    println("== risk: соответствие λ, β и EAVaR")
    rng = MersenneTwister(8)
    e1 = 0.0; e2 = 0.0
    for _ in 1:300
        n = rand(rng, 2:12)
        ps = rand(rng, n); ps ./= sum(ps)
        cs = 50 .* randn(rng, n)
        λ = rand(rng); β = 0.05 + 0.9 * rand(rng)
        m = quiet_model()
        @variable(m, α)
        @variable(m, y[1:n] >= 0)
        @constraint(m, [i = 1:n], y[i] >= cs[i] - α)
        @objective(m, Min, (1 - λ) * sum(ps .* cs) + λ * (α + sum(ps[i] * y[i] for i in 1:n) / β))
        optimize!(m)
        q = zeros(n)
        SDDP.adjust_probability(SDDP.EAVaR(; lambda = 1 - λ, beta = β), q, ps, SDDP.Noise.(collect(1:n), ps), cs, true)
        e1 = max(e1, abs(objective_value(m) - sum(q .* cs)))
        e2 = max(e2, abs(objective_value(m) - eavar(ps, cs, λ, β)))
    end
    check("формула диссертации = EAVaR(lambda = 1-λ, beta = β), 300 случаев", e1 < 1e-5, "наибольшее расхождение $(f2(e1))")
    check("она же = (1-λ)E + λ * среднее худшей доли β", e2 < 1e-5)
    inst = tree_inst()
    shift = -7.0 * sum(inst.C) / 6
    for (seed, λ, β) in ((4, 0.5, 0.4), (6, 0.3, 0.5))
        nodes = build_tree(inst, 2, 3; seed, flow = TFLOW)
        ctx = make_ctx(inst, nodes; Δ = 30.0, Rmax = 40.0, λ, β)
        x0 = start_state(ctx, V0TEST, 7.0)
        q = Qexact(ctx, 1, x0)
        qn = Qexact(make_ctx(inst, nodes; Δ = 30.0, Rmax = 40.0), 1, x0)
        bounds = Float64[]
        for lam in (1 - λ, λ == 0.5 ? 0.8 : λ)          # второе значение заведомо неверное
            model, _ = build_model(inst, nodes; Δ = 30.0, Rmax = 40.0, S0 = 7.0, v0 = V0TEST)
            r = SDDP.EAVaR(; lambda = lam, beta = β)
            SDDP.train(model; iteration_limit = 400, print_level = 0, log_file = "/dev/null", run_numerical_stability_report = false,
                risk_measure = r, stopping_rules = [SDDP.BoundStalling(60; atol = 1e-7)])
            push!(bounds, SDDP.calculate_bound(model) + shift)
        end
        check("дерево, seed=$seed, λ=$λ, β=$β: LP текста = SDDP.jl с EAVaR(1-λ, β)", near(q, bounds[1]; tol = 1e-6) && !near(q, bounds[2]; tol = 1e-6),
            @sprintf("LP %.4f, SDDP.jl %.4f; без риска %.4f; с неверным lambda %.4f", q, bounds[1], qn, bounds[2]))
    end
end

# ---------------------------------------------------------------------------------------------------------------
# Законы распределения как словари значение => вероятность
conv(a, b) = begin
    out = Dict{Float64,Float64}()
    for (x, p) in a, (y, q) in b
        z = round(x + y; digits = 9)
        out[z] = get(out, z, 0.0) + p * q
    end
    out
end
function law_mean(d, N)
    s = Dict(0.0 => 1.0)
    for _ in 1:N
        s = conv(s, d)
    end
    out = Dict{Float64,Float64}()
    for (x, p) in s
        z = round(x / N; digits = 9)
        out[z] = get(out, z, 0.0) + p
    end
    return out
end
law_map(f, d) = begin
    out = Dict{Float64,Float64}()
    for (x, p) in d
        z = round(f(x); digits = 9)
        out[z] = get(out, z, 0.0) + p
    end
    out
end
law_E(d) = sum(x * p for (x, p) in d)

function run_saa()
    println("== saa: смещение оценки по выборке сценариев")
    c = 0.1
    ξ = Dict(-1.0 + c => 0.5, 1.0 + c => 0.5)       # затраты на лот: рынок без преимущества и комиссия 0.1
    neg(x) = min(x, 0.0)
    z = [law_E(law_map(neg, law_mean(ξ, N))) for N in 1:64]
    check("E z_N <= z* = 0 и E z_N не убывает по N (N = 1..64)", all(z .<= 1e-12) && all(diff(z) .>= -1e-9))
    println("      обещанная прибыль на лот -E z_N: ", join(["N=$N: $(r4(-z[N]))" for N in (1, 2, 3, 4, 8, 12, 16, 32, 64)], ", "))
    # Настоящая ценность решения, принятого по выборке: торгуем при отрицательном выборочном среднем и платим в среднем c за лот
    lossP(N) = sum((p for (x, p) in law_mean(ξ, N) if x < 0); init = 0.0) * c
    println("      настоящие средние затраты этого решения на лот: ", join(["N=$N: $(r4(lossP(N)))" for N in (1, 2, 3, 4, 8, 12, 16, 32, 64)], ", "))
    check("настоящие затраты решения по выборке положительны при всех N", all(lossP(N) > 0 for N in 1:64))
    # Двухэтапная задача с мерой риска: min по v из [0,1] от v * AV@R_β выборки
    function risk_mean(N, λ, β)
        total = 0.0
        for k in 0:N
            cs = [fill(1.0 + c, k); fill(-1.0 + c, N - k)]
            total += binomial(N, k) / 2.0^N * min(0.0, eavar(fill(1 / N, N), cs, λ, β))
        end
        return total
    end
    r = [risk_mean(N, 0.5, 0.6) for N in 1:20]
    tr = min(0.0, eavar([0.5, 0.5], [1.0 + c, -1.0 + c], 0.5, 0.6))
    check("то же с критерием (1-λ)E + λAV@R (λ=0.5, β=0.6)", all(r .<= tr + 1e-12) && all(diff(r) .>= -1e-9), "истина $(f2(tr)); N=1: $(f2(r[1])), N=20: $(f2(r[20]))")
    # Трёхэтапная задача: v2 <= v1, затраты v1 ξ1 + v2 ξ2; условная независимая выборка N1 x N2
    zz = zeros(6, 6)
    for N2 in 1:6
        w = conv(ξ, law_map(neg, law_mean(ξ, N2)))
        for N1 in 1:6
            zz[N1, N2] = law_E(law_map(neg, law_mean(w, N1)))
        end
    end
    check("многоэтапная без риска: E z <= z* = 0", all(zz .<= 1e-12))
    check("многоэтапная без риска: не убывает и по N1, и по N2", all(diff(zz; dims = 1) .>= -1e-9) && all(diff(zz; dims = 2) .>= -1e-9))
    println("      -E z при (N1,N2): (1,1) $(@sprintf("%.4f", -zz[1, 1])), (3,3) $(@sprintf("%.4f", -zz[3, 3])), (6,6) $(@sprintf("%.4f", -zz[6, 6]))")
    # Мера риска только в последнем периоде решений: затраты ξ1 + min(0, риск выборки ξ2), торговля в корне по желанию
    function last_risk(N1, N2)
        inner = Dict{Float64,Float64}()
        for k in 0:N2
            q = round(min(0.0, eavar(fill(1 / N2, N2), [fill(0.4, k); fill(-1.6, N2 - k)], 0.5, 0.6)); digits = 9)
            inner[q] = get(inner, q, 0.0) + binomial(N2, k) / 2.0^N2
        end
        return law_E(law_map(neg, law_mean(conv(ξ, inner), N1)))
    end
    zr = [last_risk(a, b) for a in 1:6, b in 1:6]
    trr = min(0.0, law_E(ξ) + min(0.0, eavar([0.5, 0.5], [0.4, -1.6], 0.5, 0.6)))
    check("риск только при t=T-1: E z <= z* и не убывает по N1, N2", trr < -0.1 && all(zr .<= trr + 1e-9) && all(diff(zr; dims = 1) .>= -1e-9) && all(diff(zr; dims = 2) .>= -1e-9), "z*=$(f2(trr)); (1,1) $(f2(zr[1, 1])), (6,6) $(f2(zr[6, 6]))")
    # Вложенный AV@R: первый период AV@R_{1/2} по двум узлам, второй — среднее одной реализации ±1
    ex = sum(max(a, b) / 4 for a in (-1.0, 1.0), b in (-1.0, 1.0))
    chk = sum(eavar([0.5, 0.5], [a, b], 1.0, 0.5) / 4 for a in (-1.0, 1.0), b in (-1.0, 1.0))
    check("вложенный AV@R: E z = 1/2 > z* = 0, оценка снизу неверна", near(ex, 0.5) && near(chk, 0.5))
end

# ---------------------------------------------------------------------------------------------------------------
# Порядок слоёв на тестовых задачах oneshot.jl: один ход, 8 сценариев, объём выбирается сразу
function oneshot_layers(inst, branches, Δ; ordered, eps = 0.0)
    nodes = [TreeNode(1, 0, 0, 1.0, Event[], collect(2:length(branches)+1))]
    for (i, evs) in enumerate(branches)
        push!(nodes, TreeNode(i + 1, 1, 1, 1 / length(branches), evs, Int[]))
    end
    ctx = make_ctx(inst, nodes; Δ, Rmax = 0.0)
    L = length(inst.C)
    m = quiet_model()
    set_attribute(m, "time_limit", 20.0)
    @variable(m, 0 <= v[s = 1:2, l = 1:L, k = 1:1, j = 1:ctx.J] <= (allowed0(inst, SIDES[s], l) ? Δ : 0.0))
    if ordered
        @variable(m, z[1:2, 1:L, 1:ctx.J], Bin)
        @constraint(m, [s = 1:2, l = 1:L, j = 1:ctx.J], v[s, l, 1, j] >= Δ * z[s, l, j])
        @constraint(m, [s = 1:2, l = 1:L, j = 1:(ctx.J-1)], v[s, l, 1, j+1] <= Δ * z[s, l, j])
    end
    x = (; A = AffExpr(0.0), S = AffExpr(0.0), v)
    fee = eps * sum(j * v[s, l, 1, j] for s in 1:2, l in 1:L, j in 1:ctx.J)     # плата растёт с номером слоя: выбор между равными решениями
    @objective(m, Min, cost_D!(m, ctx, 1, x) + fee)
    optimize!(m)
    ok = JuMP.termination_status(m) == MOI.OPTIMAL
    vv = [sum(value(v[s, l, 1, j]) for j in 1:ctx.J) for s in 1:2, l in 1:L]
    inord = all(value(v[s, l, 1, j+1]) < 1e-6 || value(v[s, l, 1, j]) > Δ - 1e-6 for s in 1:2, l in 1:L, j in 1:(ctx.J-1))
    return objective_value(m) - value(fee), vv, ok, inord
end

function run_order()
    println("== order: порядок слоёв на задачах oneshot.jl")
    inst = make_instance()
    for Δ in (400.0, 100.0, 50.0)
        viol = 0; same = true; allopt = true; ord1 = 0; ord3 = 0
        P = [Float64[] for _ in 1:3]; X = [Float64[] for _ in 1:3]
        for seed in 1:10
            br = make_branches(inst; n = 8, seed)
            r1 = oneshot_layers(inst, br, Δ; ordered = false)
            r2 = oneshot_layers(inst, br, Δ; ordered = true)
            r3 = oneshot_layers(inst, br, Δ; ordered = false, eps = 1e-5)
            _, promise = solve_layers(inst, br; Δ)
            same &= near(-r1[1], promise; tol = 1e-5)
            allopt &= r1[3] && r2[3] && r3[3]
            viol += r2[1] > r1[1] + 1e-4
            ord1 += r1[4]
            ord3 += r3[4]
            for (i, r) in enumerate((r1, r2, r3))
                push!(P[i], -r[1])
                push!(X[i], exact_value(inst, br, r[2]))
            end
        end
        av(x) = @sprintf("%.2f", sum(x) / length(x))
        check("Δ=$Δ: LP текста совпала с solve_layers из oneshot.jl на 10 задачах; все задачи решены до оптимума", same && allopt)
        println("      упорядоченное решение хуже оптимума LP в $viol из 10; решение решателя упорядочено в $ord1 из 10, с возрастающей платой в $ord3 из 10")
        for (i, name) in enumerate(("LP как есть", "порядок задан (MILP)", "LP с возрастающей платой"))
            println("      $name: обещание $(av(P[i])), точная прибыль $(av(X[i]))")
        end
    end
end

"example" in WANT && run_example()
"relax" in WANT && run_relax()
"market" in WANT && run_market()
"layers" in WANT && run_layers()
"order" in WANT && run_order()
"tree" in WANT && run_tree()
"real" in WANT && run_real()
"risk" in WANT && run_risk()
"saa" in WANT && run_saa()
println("Проверок $(NCHECK[]), ошибок $(NFAIL[])")
exit(NFAIL[] == 0 ? 0 : 1)
