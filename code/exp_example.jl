# Численный пример к разделу 4.5 диссертации. Режимы:
#   one     — одно решение: LP диссертации, она же с правкой катов, новая постановка, лучшая найденная политика;
#   more    — те же способы на ста других зёрнах, без перебора: десяти зёрен мало, чтобы сравнить средние;
#   check   — LP с мерой риска на дереве из четырёх сценариев против расчёта вручную;
#   tree    — дерево глубины 3 с ветвлением 3: сходимость SDDP.jl к значению LP, в том числе с мерой риска;
#   summary — сводка по готовым CSV.
#
# Запуск из diplom/final/code:
#   ./safe_run.sh example-one 3G bash -c './jl.sh exp_example.jl one > лог 2>&1'
#   ./safe_run.sh example-more 3G bash -c './jl.sh exp_example.jl more > лог 2>&1'
#   ./safe_run.sh example-check 3G bash -c './jl.sh exp_example.jl check > лог 2>&1'
#   ./safe_run.sh example-tree 3G bash -c './jl.sh exp_example.jl tree > лог 2>&1'
#   ./safe_run.sh example-sum 3G bash -c './jl.sh exp_example.jl summary > лог 2>&1'
# Процессорное время: one 5 мин, more 4,5 мин, check 20 с, tree 6,5 мин, summary 10 с.
#
# ПРАВИЛО ВЫБОРА РЕШЕНИЯ. Записано до этого расчёта и после него не менялось. Средние прежних расчётов на тех же десяти
# задачах (61,04 для одного слоя, 69,17 для четырёх) были уже известны; правило выбрано по смыслу, а не по ним.
# Оптимум LP обычно не единственный, и точная прибыль зависит от того, какую вершину вернул решатель. На биржу уходит
# не набор слоёв, а одна заявка объёма V = сумма слоёв, и исполняется она с первой единицы. Отсюда правило:
#   1. Решается LP, её значение z*.
#   2. Среди решений со значением z* берётся решение с наименьшим суммарным объёмом. В остальном объёме модель не видит
#      пользы, а на бирже он может исполниться там, где модель этого не ждёт. Это предел малой платы за стоящий
#      объём, которая есть в расчётах на реальных данных.
#   3. Если таких решений несколько — с наименьшей суммой "номер слоя × объём", то есть ближе к началу очереди.
#   4. Объём V раскладывается по слоям по порядку. Симулятор получает V, обещание пересчитывается для этой раскладки.
#   5. Если решение после шага 3 было не по порядку, LP заняла место в очереди, которого нет. Такие случаи считаются
#      отдельно, рядом показана задача, где порядок задан двоичными переменными.
# К LP диссертации применяются те же шаги 1-2 (слоёв в ней нет), иначе сравнение было бы нечестным.
# Где правило важно: у LP диссертации с H ≥ 1 и у одного слоя прибыль от выбора оптимума почти не зависит, а у правки
# катов зависит сильно, и при H = 2 и 3 вершина решателя для неё лучше правила. Поэтому один слой сравнивается с ней по
# правилу, с вершиной решателя и с медианной вершиной.
# Основной вариант новой постановки — один слой, Δ = V̄: вопроса о порядке нет, задача выпукла, и так же считаются
# реальные данные. Предел V̄ задан условием задачи и по прибыли не выбирается; показаны все значения V̄.

using JuMP, HiGHS, Random, Printf
using JuMP: termination_status       # SDDP.jl экспортирует одноимённую функцию

const MODE = isempty(ARGS) ? "one" : ARGS[1]
MODE in ("one", "more", "check", "tree", "summary") || error("режим: one, more, check, tree или summary")
MODE in ("one", "more") && include("oneshot.jl")
MODE in ("check", "tree") && include("run_check.jl")
const RES = joinpath(@__DIR__, "..", "results")
const SEEDS = 1:(length(ARGS) > 1 ? parse(Int, ARGS[2]) : 10)      # меньшее число зёрен — для пробного запуска
const SEEDS_MORE = 11:(length(ARGS) > 1 ? 10 + parse(Int, ARGS[2]) : 110)

mean(x) = sum(x) / length(x)
median(x) = (y = sort(x); n = length(y); isodd(n) ? y[(n+1)÷2] : (y[n÷2] + y[n÷2+1]) / 2)

function solve!(m)
    optimize!(m)
    @assert termination_status(m) == MOI.OPTIMAL termination_status(m)
    return objective_value(m)
end

# ---------------------------------------------------------------------------------------------------------------
# Часть 1. Одно решение
# ---------------------------------------------------------------------------------------------------------------

# Итог по одному способу: обещание LP, объёмы по правилу и как их вернул решатель, точная прибыль на разных вершинах
struct Outcome
    promise::Float64           # обещание LP (без штрафов H)
    ordered_promise::Float64   # обещание после раскладки V по слоям по порядку
    v::Matrix{Float64}         # решение по правилу
    vraw::Matrix{Float64}      # решение, которое вернул решатель
    spread::Vector{Float64}    # точная прибыль случайных оптимальных вершин
    ordered::Bool              # слои решения по правилу уже заполнены по порядку
    width::Float64             # наибольшая неопределённость объёма на одной цене после шага 3
end

# Шаги 1-3 правила. V[s,l] — объёмы заявок как выражения, layers — переменные слоёв (или сами V), W — вес слоёв,
# promise — ожидаемая прибыль без штрафов.
function choose(m, inst, branches, V, layers, W, promise; nvert = 200, rng = MersenneTwister(1))
    obj = objective_function(m)
    z = solve!(m)
    vraw = value.(V)
    @constraint(m, obj <= z + 1e-7 + 1e-9 * abs(z))        # дальше только оптимальные решения
    # Случайные вершины: половина направлений по объёмам заявок, половина по отдельным слоям
    spread = Float64[]
    for k in 1:nvert
        @objective(m, Min, iseven(k) ? sum(randn(rng, size(V)) .* V) : sum(randn(rng) * x for x in layers))
        solve!(m)
        push!(spread, exact_value(inst, branches, max.(value.(V), 0.0)))
    end
    @objective(m, Min, sum(V))
    q = solve!(m)
    @constraint(m, sum(V) <= q + 1e-6)
    @objective(m, Min, W)
    w = solve!(m)
    v = max.(value.(V), 0.0)
    lay = value.(layers)
    pr = value(promise)
    @constraint(m, W <= w + 1e-5)
    width = 0.0
    for s in 1:2, l in axes(V, 2)
        allowed0(inst, SIDES[s], l) || continue
        @objective(m, Min, V[s, l])
        lo = solve!(m)
        @objective(m, Max, V[s, l])
        width = max(width, solve!(m) - lo)
    end
    @objective(m, Min, W)
    return (; z, v, vraw, spread, lay, pr, width)
end

# LP диссертации (раздел 4.3.2): F <= V, F <= R и штраф H^{l,k}·F за нарушение приоритетов. Как в программе диссертации,
# штраф линеен по месту в очереди: H^{l,k} = H·((l-1)·3 + k), а сумма F равна объёму РО. Если РО больше всего стакана,
# равенство невыполнимо, поэтому остаток разрешён за большую плату.
function run_thesis(inst, branches, H; nvert = 200)
    m = Model(HiGHS.Optimizer)
    set_silent(m)
    @variable(m, 0 <= v[s = 1:2, l = 1:length(inst.C)] <= (allowed0(inst, SIDES[s], l) ? inst.Vmax : 0.0))
    p = 1 / length(branches)
    cash = AffExpr(0.0)
    pen = AffExpr(0.0)
    for evs in branches
        a, b = add_branch_thesis!(m, inst, evs, v, H, "")
        add_to_expression!(cash, p, a)
        add_to_expression!(pen, p, b)
    end
    @objective(m, Min, pen - cash)
    r = choose(m, inst, branches, 1.0 .* v, vec(v), sum(v), cash; nvert)
    return Outcome(r.pr, NaN, r.v, r.vraw, r.spread, true, r.width)
end

# Та же LP с правкой катов (282): 60 итераций, затем главная задача со всеми катами решается по правилу
function run_corrected(inst, branches, H; nvert = 200)
    vlast, cuts = solve_thesis_corrected(inst, branches, H)
    m = Model(HiGHS.Optimizer)
    set_silent(m)
    @variable(m, 0 <= v[s = 1:2, l = 1:length(inst.C)] <= (allowed0(inst, SIDES[s], l) ? inst.Vmax : 0.0))
    @variable(m, θ >= -1e6)
    for (a, slope, x) in cuts
        @constraint(m, θ >= a + sum(slope .* (v .- x)))
    end
    @objective(m, Min, θ)
    r = choose(m, inst, branches, 1.0 .* v, vec(v), sum(v), -θ; nvert)
    return Outcome(r.pr, NaN, r.v, vlast, r.spread, true, r.width), cuts
end

# Данные сценария для новой постановки: накопленная комната на каждой цене и внешний стакан в момент закрытия
function branch_data(inst, evs)
    L = length(inst.C)
    b = Book(inst.C, inst.bid0, inst.ask0)
    for l in 1:L
        allowed0(inst, :bid, l) && push!(b.bid[l], Ord(true, 1, 0.0))
        allowed0(inst, :ask, l) && push!(b.ask[l], Ord(true, 1, 0.0))
    end
    room = zeros(2, L)
    for (_, side, rooms) in apply_events!(b, Wallet(0.0, 0.0), evs, 0.0), ((l, _), x) in rooms
        room[sidx(side), l] += x
    end
    return (; room, ask = extvol.(b.ask), bid = extvol.(b.bid))
end

# Новая постановка: заявка разбита на слои Δ, исполнение F = ρ·v. ordered=true задаёт порядок слоёв двоичными переменными.
function layers_model(inst, branches, Δ; ordered = false)
    L = length(inst.C)
    I = round(Int, inst.Vmax / Δ)
    c = inst.c
    m = Model(HiGHS.Optimizer)
    set_silent(m)
    @variable(m, 0 <= u[s = 1:2, l = 1:L, i = 1:I] <= (allowed0(inst, SIDES[s], l) ? Δ : 0.0))
    if ordered       # слой i+1 открывается, только когда слой i полон
        set_attribute(m, "mip_rel_gap", 0.0)
        set_attribute(m, "mip_abs_gap", 1e-7)
        @variable(m, full[1:2, 1:L, 1:I], Bin)
        @constraint(m, [s = 1:2, l = 1:L, i = 1:I], u[s, l, i] >= Δ * full[s, l, i])
        @constraint(m, [s = 1:2, l = 1:L, i = 1:(I-1)], u[s, l, i+1] <= Δ * full[s, l, i])
    end
    cash = AffExpr(0.0)
    p = 1 / length(branches)
    for evs in branches
        d = branch_data(inst, evs)
        pos = AffExpr(0.0)
        for s in 1:2, l in 1:L, i in 1:I
            ρ = layer_frac(d.room[s, l], i, Δ)
            add_to_expression!(cash, p * ρ * (s == 1 ? -(inst.C[l] + c) : inst.C[l] - c), u[s, l, i])
            add_to_expression!(pos, s == 1 ? ρ : -ρ, u[s, l, i])
        end
        # Закрытие позиции по внешнему стакану; глубже него — надбавка G
        @variable(m, 0 <= buy[l = 1:L] <= d.ask[l])
        @variable(m, 0 <= sell[l = 1:L] <= d.bid[l])
        @variable(m, extra[1:2] >= 0)
        @constraint(m, pos + sum(buy) + extra[1] == sum(sell) + extra[2])
        for l in 1:L
            add_to_expression!(cash, -p * (inst.C[l] + c), buy[l])
            add_to_expression!(cash, p * (inst.C[l] - c), sell[l])
        end
        add_to_expression!(cash, -p * (inst.C[end] + inst.G), extra[1])
        add_to_expression!(cash, p * (inst.C[1] - inst.G), extra[2])
        unregister.(m, (:buy, :sell, :extra))
    end
    @objective(m, Min, -cash)
    V = [sum(u[s, l, i] for i in 1:I) for s in 1:2, l in 1:L]
    W = sum(i * u[s, l, i] for s in 1:2, l in 1:L, i in 1:I)
    return m, u, V, W, cash
end

is_ordered(u, Δ) = all(u[s, l, i+1] < 1e-3 || u[s, l, i] > Δ - 1e-3 for s in axes(u, 1), l in axes(u, 2), i in 1:(size(u, 3)-1))

# Обещание LP для объёмов v, разложенных по слоям по порядку
function ordered_promise(inst, branches, Δ, v)
    m, u, _, _, _ = layers_model(inst, branches, Δ)
    for s in axes(u, 1), l in axes(u, 2), i in axes(u, 3)
        fix(u[s, l, i], clamp(v[s, l] - (i - 1) * Δ, 0.0, Δ); force = true)
    end
    return -solve!(m)
end

function run_layers(inst, branches, Δ; ordered = false, nvert = ordered ? 0 : 200)
    m, u, V, W, cash = layers_model(inst, branches, Δ; ordered)
    r = choose(m, inst, branches, V, vec(u), W, cash; nvert)
    return Outcome(r.pr, ordered_promise(inst, branches, Δ, r.v), r.v, r.vraw, r.spread, is_ordered(reshape(r.lay, size(u)), Δ), r.width)
end

const HS = (0.0, 0.01, 0.1, 1.0, 5.0, 20.0)
const HCUT = (1.0, 5.0, 20.0)
const DELTAS = (400.0, 200.0, 100.0, 50.0, 25.0, 10.0)
const DELTAS_ORD = (100.0, 50.0)
const CAPS = (400.0, 200.0, 100.0, 50.0, 25.0, 10.0)

function write_row(io, seed, cap, method, param, inst, branches, o::Outcome)
    ex = exact_value(inst, branches, o.v)
    raw = exact_value(inst, branches, max.(o.vraw, 0.0))
    sp = isempty(o.spread) ? (NaN, NaN, NaN) : (minimum(o.spread), median(o.spread), maximum(o.spread))
    @printf(io, "%d,%g,%s,%g,%.4f,%.4f,%.3f,%.4f,%.4f,%.4f,%.4f,%.4f,%d,%.4f,%s\n", seed, cap, method, param, o.promise, o.ordered_promise,
        sum(o.v), ex, raw, sp..., o.ordered, o.width, show_v(o.v, inst))
    flush(io)
    return ex
end

function write_best(io, seed, cap, method, inst, val, v)
    @printf(io, "%d,%g,%s,NaN,NaN,NaN,%.3f,%.4f,NaN,NaN,NaN,NaN,1,0,%s\n", seed, cap, method, sum(v), val, show_v(v, inst))
end

# Лучшая из найденных политик; заявки, без которых прибыль та же, снимаются
function pick_best(inst, branches, found)
    b, v = found[argmax([(round(val; digits = 6), -sum(v)) for (val, v) in found])]
    v = copy(v)
    for i in eachindex(v)
        old = v[i]
        v[i] = 0.0
        exact_value(inst, branches, v) >= b - 1e-9 || (v[i] = old)
    end
    return b, v
end

# Лучшая политика при пределе объёма: грубая сетка, затем локальный поиск от десяти лучших точек и от решений моделей
function best_under_cap(inst, branches, starts)
    grid = inst.Vmax .* (0.0, 0.25, 0.5, 0.75, 1.0)
    pts = Tuple{Float64,Matrix{Float64}}[]
    for x in Iterators.product(ntuple(_ -> grid, 6)...)
        v = zeros(2, length(inst.C))
        v[1, 4], v[1, 3], v[1, 2], v[2, 7], v[2, 8], v[2, 9] = x
        push!(pts, (exact_value(inst, branches, v), v))
    end
    sort!(pts; by = first, rev = true)
    steps = Tuple(filter(<=(inst.Vmax / 2), [50.0, 25.0, 10.0, 5.0, 2.0, 1.0]))
    found = [polish(inst, branches, v; steps) for v in vcat(last.(pts[1:10]), starts)]
    return pick_best(inst, branches, found)
end

function part_one()
    inst = make_instance()
    header = "seed,cap,method,param,promise,ordered_promise,volume,exact,exact_solver,vert_min,vert_median,vert_max,ordered,width,policy"
    io = open(joinpath(RES, "example_one.csv"), "w")
    println(io, header)
    iocap = open(joinpath(RES, "example_cap.csv"), "w")
    println(iocap, header)
    iocut = open(joinpath(RES, "example_cuts.csv"), "w")
    println(iocut, "seed,H,cuts,above_truth,largest_excess")
    for seed in SEEDS
        t0 = time()
        branches = make_branches(inst; n = 8, seed)
        g, gv = brute_force(inst, branches)
        g, gv = polish(inst, branches, gv)
        starts = Matrix{Float64}[]
        for H in HS
            o = run_thesis(inst, branches, H)
            write_row(io, seed, inst.Vmax, "old", H, inst, branches, o)
            push!(starts, o.v)
        end
        allcuts = Any[]
        for H in HCUT
            o, cuts = run_corrected(inst, branches, H)
            write_row(io, seed, inst.Vmax, "corrected", H, inst, branches, o)
            push!(starts, o.v)
            push!(allcuts, (H, cuts))
        end
        for Δ in DELTAS
            o = run_layers(inst, branches, Δ)
            write_row(io, seed, inst.Vmax, "layers", Δ, inst, branches, o)
            push!(starts, o.v)
        end
        for Δ in DELTAS_ORD
            o = run_layers(inst, branches, Δ; ordered = true)
            write_row(io, seed, inst.Vmax, "ordered", Δ, inst, branches, o)
            push!(starts, o.v)
        end
        found = vcat([(g, gv)], [polish(inst, branches, v) for v in starts])
        b, bv = pick_best(inst, branches, found)
        write_best(io, seed, inst.Vmax, "grid", inst, g, gv)
        write_best(io, seed, inst.Vmax, "best", inst, b, bv)
        flush(io)
        # Верный кат — оценка затрат снизу. Проверка в точках, где настоящие затраты посчитаны симулятором
        pts = vcat([(b, bv), (g, gv)], [(exact_value(inst, branches, v), v) for v in starts])
        for (H, cuts) in allcuts
            ex = [maximum(a + sum(sl .* (v .- x)) + val for (val, v) in pts) for (a, sl, x) in cuts]
            @printf(iocut, "%d,%g,%d,%d,%.4f\n", seed, H, length(cuts), count(>(1e-6), ex), maximum(ex))
        end
        flush(iocut)
        # Одинаковый предел V̄ для всех способов
        for cap in CAPS
            ic = Instance(inst.C, inst.bid0, inst.ask0, inst.c, inst.G, cap)
            old0 = run_thesis(ic, branches, 0.0)
            old = run_thesis(ic, branches, 1.0)        # наименьший шаг из HS, при котором LP соблюдает приоритет цены
            new = run_layers(ic, branches, cap)
            write_row(iocap, seed, cap, "old", 0.0, ic, branches, old0)
            write_row(iocap, seed, cap, "old", 1.0, ic, branches, old)
            write_row(iocap, seed, cap, "layers", cap, ic, branches, new)
            extra = cap == inst.Vmax ? [old0.v, old.v, new.v, bv] : [old0.v, old.v, new.v]
            bc, bcv = best_under_cap(ic, branches, extra)
            write_best(iocap, seed, cap, "best", ic, bc, bcv)
            flush(iocap)
        end
        @printf("зерно %2d: сетка %.2f, лучшая %.2f, %.0f с\n", seed, g, b, time() - t0)
        flush(stdout)
    end
    foreach(close, (io, iocap, iocut))
end

MODE == "one" && part_one()

# Сто других зёрен, то же правило. Перебора нет: сравниваются только средние разных LP. Случайных вершин по 50 на задачу:
# по ним видно, какие из сравнений вообще зависят от правила. Полный алгоритм диссертации — с правкой катов, поэтому она
# считается при каждом V̄ и с разными шагами: H = 1 лучший для неё по правилу, H = 2 — если брать вершину решателя.
function part_more()
    inst = make_instance()
    io = open(joinpath(RES, "example_more.csv"), "w")
    println(io, "seed,cap,method,param,promise,ordered_promise,volume,exact,exact_solver,vert_min,vert_median,vert_max,ordered,width,policy")
    t0 = time()
    for seed in SEEDS_MORE
        branches = make_branches(inst; n = 8, seed)
        write_row(io, seed, inst.Vmax, "layers", 100.0, inst, branches, run_layers(inst, branches, 100.0; nvert = 50))
        for H in (3.0, 5.0)
            write_row(io, seed, inst.Vmax, "corrected", H, inst, branches, run_corrected(inst, branches, H; nvert = 50)[1])
        end
        for cap in CAPS
            ic = Instance(inst.C, inst.bid0, inst.ask0, inst.c, inst.G, cap)
            write_row(io, seed, cap, "old", 1.0, ic, branches, run_thesis(ic, branches, 1.0; nvert = 50))
            for H in (1.0, 2.0)          # два лучших шага: по правилу и по вершине решателя
                write_row(io, seed, cap, "corrected", H, ic, branches, run_corrected(ic, branches, H; nvert = 50)[1])
            end
            write_row(io, seed, cap, "layers", cap, ic, branches, run_layers(ic, branches, cap; nvert = 50))
        end
        seed % 10 == 0 && (println("зерно $seed, $(round(Int, time() - t0)) с"); flush(stdout))
    end
    close(io)
end
MODE == "more" && part_more()

# ---------------------------------------------------------------------------------------------------------------
# Часть 2. Дерево глубины 3 с ветвлением 3: SDDP.jl против прямой LP
# ---------------------------------------------------------------------------------------------------------------
if MODE in ("check", "tree")

# Прямая LP на всём дереве по формулам раздела 4.4. Собрана отдельно от model.jl: счёт A накапливается до листа, затраты
# листа равны -A, а мера риска записана через α и y: (1-λ)·E[z] + λ·(α + E[y]/β), y ≥ z - α, y ≥ 0.
# Общие с model.jl только данные сценариев (комнаты и внешний стакан в узлах).
function tree_lp(inst, nodes; Δ, Rmax, λ = 0.0, β = 1.0)
    (; C, c, G) = inst
    L = length(C)
    K = maximum(n.depth for n in nodes)          # партий на цену; партия k поставлена на глубине k-1
    I = round(Int, inst.Vmax / Δ)
    data = Dict(n.id => node_data(inst, nodes, n.id) for n in nodes)
    m = Model(HiGHS.Optimizer)
    set_silent(m)
    plan = Dict{Int,Any}()
    account = Dict{Int,AffExpr}()                # итог на счёте в листе
    volume = AffExpr(0.0)                        # ожидаемый стоящий объём и собственные РО — для правила выбора решения

    # Затраты поддерева узла n при счёте A, позиции S и остатках слоёв v; q — вероятность узла
    function cost(n, A, S, v, q)
        kids = nodes[n].children
        t = nodes[n].depth
        Lo = @variable(m, [1:2, 1:L, 1:I], lower_bound = 0.0, upper_bound = Δ)
        M = @variable(m, [1:2, 1:L, 1:K, 1:I], lower_bound = 0.0)
        R = @variable(m, [1:2], lower_bound = 0.0, upper_bound = Rmax)
        @constraint(m, M .<= v)
        plan[n] = (; Lo, M, R)
        add_to_expression!(volume, q, sum(v) - sum(M) + sum(Lo) + sum(R))
        z = [exec(ch, t + 1, A, S, v, Lo, M, R, q * nodes[ch].prob) for ch in kids]
        p = [nodes[ch].prob for ch in kids]
        λ == 0 && return sum(p .* z)
        α = @variable(m)
        y = @variable(m, [1:length(kids)], lower_bound = 0.0)
        @constraint(m, y .>= z .- α)
        return (1 - λ) * sum(p .* z) + λ * (α + sum(p .* y) / β)
    end

    # Узел исполнения n на глубине t: внешний поток исполняет слои, затем вступают в силу отмены, новые ЛО и РО
    function exec(n, t, A, S, v, Lo, M, R, q)
        d = data[n]
        A = copy(A)
        S = copy(S)
        rest = Array{AffExpr}(undef, 2, L, K, I)
        for s in 1:2, l in 1:L, k in 1:K, i in 1:I
            κ0 = layer_frac(get(d.cum_prev, (s, l, k), 0.0), i, Δ)
            κ1 = layer_frac(get(d.cum_now, (s, l, k), 0.0), i, Δ)
            ρ = κ0 < 1 ? (κ1 - κ0) / (1 - κ0) : 0.0
            add_to_expression!(A, ρ * (s == 1 ? -(C[l] + c) : C[l] - c), v[s, l, k, i])
            add_to_expression!(S, s == 1 ? ρ : -ρ, v[s, l, k, i])
            if k == t + 1
                rest[s, l, k, i] = (d.allowed[(SIDE[s], l)] ? 1.0 : 0.0) * Lo[s, l, i]
            else
                rest[s, l, k, i] = (1 - ρ) * (v[s, l, k, i] - M[s, l, k, i])
            end
        end
        # Собственные РО по внешним заявкам; чего стакан не принял — по цене μ
        buy = @variable(m, [1:L], lower_bound = 0.0)
        sell = @variable(m, [1:L], lower_bound = 0.0)
        U = @variable(m, [1:2], lower_bound = 0.0)
        @constraint(m, sum(buy) + U[1] == R[1])
        @constraint(m, sum(sell) + U[2] == R[2])
        trade!(A, S, buy, sell)
        add_to_expression!(A, -MU_UNFILLED, U[1] + U[2])
        if !isempty(nodes[n].children)
            @constraint(m, buy .<= d.E_ask)
            @constraint(m, sell .<= d.E_bid)
            return cost(n, A, S, rest, q)
        end
        # Лист: позиция закрывается по оставшимся внешним заявкам, глубже стакана — с надбавкой G
        cbuy = @variable(m, [1:L], lower_bound = 0.0)
        csell = @variable(m, [1:L], lower_bound = 0.0)
        W = @variable(m, [1:2], lower_bound = 0.0)
        @constraint(m, buy .+ cbuy .<= d.E_ask)
        @constraint(m, sell .+ csell .<= d.E_bid)
        trade!(A, S, cbuy, csell)
        add_to_expression!(A, -(C[end] + G), W[1])
        add_to_expression!(A, C[1] - G, W[2])
        @constraint(m, S + W[1] - W[2] == 0)
        account[n] = A
        return -A
    end
    function trade!(A, S, buy, sell)
        for l in 1:L
            add_to_expression!(A, -(C[l] + c), buy[l])
            add_to_expression!(A, C[l] - c, sell[l])
            add_to_expression!(S, 1.0, buy[l])
            add_to_expression!(S, -1.0, sell[l])
        end
    end

    v0 = [AffExpr(0.0) for _ in 1:2, _ in 1:L, _ in 1:K, _ in 1:I]
    @objective(m, Min, cost(1, AffExpr(0.0), AffExpr(0.0), v0, 1.0))
    return m, plan, account, volume
end
const SIDE = (:bid, :ask)

# То же правило, что и в части 1: среди оптимальных планов — с наименьшим стоящим объёмом. Здесь оно задано малой платой
# за единицу объёма, как на реальных данных: на дереве ограничение "затраты не больше z*" численно слишком узкое, и HiGHS
# иногда останавливается с ошибкой. Проверяется, что плата не ухудшила само значение LP. Шаг 3 на дереве не применяется,
# единственность плана не проверялась.
function least_volume!(m, volume)
    obj = objective_function(m)
    z = solve!(m)
    @objective(m, Min, obj + 1e-5 * volume)
    solve!(m)
    @assert value(obj) - z <= 1e-6 * max(1.0, abs(z)) value(obj) - z
    return z
end

# Готовый план LP в виде, который принимает симулятор
function plan_decider(plan)
    return function (nid, b, w)
        (; Lo, M, R) = plan[nid]
        pL = [max(sum(value.(Lo[s, l, :])), 0.0) for s in axes(Lo, 1), l in axes(Lo, 2)]
        pC = Dict((s, l, k) => max(sum(value.(M[s, l, k, :])), 0.0) for s in axes(M, 1), l in axes(M, 2), k in axes(M, 3))
        return Pending(pL, pC, max.(value.(R), 0.0))
    end
end

# (1-λ)·E + λ·(среднее по худшей доле β)
function risk_value(p, z, λ, β)
    left = β
    tail = 0.0
    for i in sortperm(z; rev = true)
        x = min(p[i], left)
        tail += x * z[i]
        left -= x
    end
    return (1 - λ) * sum(p .* z) + λ * tail / β
end

# Затраты найденной SDDP политики полным обходом дерева: оценка оптимума с другой стороны
function policy_cost(model, nodes, λ, β)
    function rec(n, state)
        r = SDDP.evaluate(SDDP.DecisionRule(model; node = 2n), state)
        z = map(nodes[n].children) do ch
            e = SDDP.evaluate(SDDP.DecisionRule(model; node = 2ch - 1), r.outgoing_state)
            e.stage_objective + (isempty(nodes[ch].children) ? 0.0 : rec(ch, e.outgoing_state))
        end
        return risk_value([nodes[ch].prob for ch in nodes[n].children], z, λ, β)
    end
    return rec(1, copy(model.initial_root_state))
end

# Остановка: граница дошла до известного значения LP, и после этого сделано ещё extra итераций. Они нужны политике:
# граница в корне сходится раньше, чем каты в остальных узлах.
struct ReachedLP <: SDDP.AbstractStoppingRule
    z::Float64
    tol::Float64
    extra::Int
end
SDDP.stopping_rule_status(::ReachedLP) = :reached_lp
SDDP.convergence_test(::SDDP.PolicyGraph, log::Vector{SDDP.Log}, r::ReachedLP) =
    length(log) > r.extra && abs(log[end-r.extra].bound - r.z) <= r.tol

# Последняя пара (λ, β) — это EAVaR(0.01, 0.01) из первой версии программы
const RISKS = ((0.0, 1.0), (0.3, 0.5), (0.7, 0.5), (0.99, 0.01))
const CONFIGS = (
    # один слой, объём мал рядом с внешними РО (40-320), как требует предположение о малом трейдере. Этот вариант добавлен
    # вторым, после 1x100, поэтому в сводке показаны оба
    (name = "1x10", V = 10.0, Δ = 10.0, R = 10.0, risks = RISKS),
    # один слой, крупный объём: размер слоя как в run_check.jl
    (name = "1x100", V = 100.0, Δ = 100.0, R = 300.0, risks = RISKS),
    # три слоя: размеры из run_check.jl
    (name = "3x100", V = 300.0, Δ = 100.0, R = 300.0, risks = RISKS[1:2]),
)

function solve_case(io, ioc, cfg, seed, λ, β; depth = 3, branching = 3, limit = 2000)
    base = make_multi_instance()
    inst = Instance(base.C, base.bid0, base.ask0, base.c, base.G, cfg.V)
    nodes = build_tree(inst, depth, branching; seed, flow = FLOW)
    t_lp = @elapsed begin
        m, plan, account, volume = tree_lp(inst, nodes; Δ = cfg.Δ, Rmax = cfg.R, λ, β)
        z = solve!(m)
    end
    # Эквивалент SDDP.jl не принимает меру риска: функция получает только граф
    t_de = @elapsed begin
        det = SDDP.deterministic_equivalent(first(build_model(inst, nodes; Δ = cfg.Δ, Rmax = cfg.R)), HiGHS.Optimizer)
        set_silent(det)
        de = solve!(det)
    end
    t_build = @elapsed ((model, info) = build_model(inst, nodes; Δ = cfg.Δ, Rmax = cfg.R))
    Random.seed!(seed)
    SDDP.train(model; iteration_limit = limit, print_level = 0, log_file = "/dev/null", run_numerical_stability_report = false,
        risk_measure = SDDP.EAVaR(; lambda = 1 - λ, beta = β), stopping_rules = [ReachedLP(z, 1e-6 * abs(z), 50)])
    log = model.most_recent_training_results.log
    for r in log
        @printf(io, "%s,%d,%g,%g,%d,%.6f,%.3e,%.4f,%d\n", cfg.name, seed, λ, β, r.iteration, -r.bound, (z - r.bound) / abs(z), r.time, r.total_solves)
    end
    reached(tol) = something(findfirst(r -> abs(r.bound - z) <= tol * abs(z), log), 0)
    at(k) = k == 0 ? NaN : log[k].time
    over = maximum(r.bound - z for r in log) / abs(z)          # граница не должна превышать значение LP
    upper = policy_cost(model, nodes, λ, β)
    # План на точном симуляторе. При λ → 1 узел, который ни разу не худший, входит в критерий с весом ((1-λ)/3)^t. Если вес
    # меньше точности решателя (1e-7), решения в таких узлах произвольны, и оценивать план бессмысленно.
    promised = worst = exact = exact_worst = sddp_exact = NaN
    if ((1 - λ) / branching)^depth > 1e-6
        sddp_exact, _ = exact_eval(sddp_decider(model, inst, info), inst, nodes)
        least_volume!(m, volume)
        gains = [(prod(nodes[k].prob for k in path_to(nodes, n)), value(a)) for (n, a) in account]
        promised, worst = sum(p * a for (p, a) in gains), minimum(last.(gains))
        exact, leaves = exact_eval(plan_decider(plan), inst, nodes)
        exact_worst = minimum(last.(leaves))
    end
    k2, k4, k6 = reached(1e-2), reached(1e-4), reached(1e-6)
    @printf(ioc, "%s,%d,%g,%g,%.9f,%.9f,%.9f,%.9f,%.2e,%d,%d,%d,%d,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f,%d,%.4f,%.4f,%.4f,%.4f,%.4f\n",
        cfg.name, seed, λ, β, -z, -de, -log[end].bound, -upper, over, k2, k4, k6, length(log),
        t_build, at(k2), at(k4), at(k6), t_de, t_lp, num_variables(m),
        promised, worst, exact, exact_worst, sddp_exact)
    flush(io)
    flush(ioc)
    return z, log[end].iteration
end

function part_tree()
    solve_case(devnull, devnull, CONFIGS[1], 99, 0.3, 0.5; limit = 30)      # прогрев: время компиляции не входит в замеры
    io = open(joinpath(RES, "example_conv.csv"), "w")
    println(io, "config,seed,lambda,beta,iteration,bound,rel_gap,time,solves")
    ioc = open(joinpath(RES, "example_tree.csv"), "w")
    println(ioc, "config,seed,lambda,beta,lp,de,sddp,policy,overshoot,it2,it4,it6,iterations,t_build,t2,t4,t6,t_de,t_lp,lp_vars,",
        "plan_mean,plan_worst,exact_mean,exact_worst,sddp_exact")
    for cfg in CONFIGS, seed in SEEDS, (λ, β) in cfg.risks
        t = @elapsed ((z, it) = solve_case(io, ioc, cfg, seed, λ, β))
        @printf("%s, зерно %2d, λ=%g, β=%g: LP %.4f, итераций %d, %.1f с\n", cfg.name, seed, λ, β, -z, it, t)
        flush(stdout)
    end
    close(io)
    close(ioc)
end
MODE == "tree" && part_tree()

# Дерево из четырёх сценариев, где ответ находится вручную. Лучший внешний бид 99:100, аск 102:100, комиссия 0,05, V̄ = Δ = 10.
# Заявки корня встают в стакан после событий периода 1, поэтому исполняются только в периоде 2; более поздние решения
# исполниться не успевают.
#   период 1:  узел a — продажа 60, перед собственным бидом по 99 остаётся 40;
#              узел b — покупка 40, перед собственным аском по 102 остаётся 60;
#   период 2:  a1 — покупка 130 и продажа 130, исполнены обе заявки:             10·(102 - 99 - 0,1) = 29
#              a2 — продажа 200, исполнен бид, на 98 пусто, закрытие по 97:      10·(97 - 99 - 0,1) = -21
#              b1 — продажа 130 и покупка 130, исполнены обе заявки:             29
#              b2 — покупка 130, исполнен аск, на 102 пусто, закрытие по 103:    10·(102 - 103 - 0,1) = -11
# Одна только покупка или продажа не даёт прибыли ни в одном сценарии, добавка по другим ценам убыточна в среднем, поэтому решение —
# либо обе заявки по 10, либо ничего. Затраты двух равновероятных исходов x ≥ y: ρ = (1-λ)(x+y)/2 + λ·AV@R_β, где
# AV@R_β = x при β ≤ 1/2 и (x/2 + (β-1/2)y)/β при β > 1/2; мера вложенная: ρ(ρ(21, -29), ρ(11, -29)).
#   λ = 0:             ρ_a = -4,        ρ_b = -9,        ρ = -6,5
#   λ = 0,2; β = 0,5:  ρ_a = 1,         ρ_b = -5,        ρ = 0,8·(-2) + 0,2·1 = -1,4
#   λ = 0,2; β = 0,75: ρ_a = -2,33333,  ρ_b = -7,66667,  ρ = 0,8·(-5) + 0,2·(-4,11111) = -4,82222
#   λ = 0,3; β = 0,5:  ρ_a = 3,5,       ρ_b = -3,        ρ = 0,7·0,25 + 0,3·3,5 = 1,225 > 0, поэтому выгоднее не торговать
const HAND = ((0.0, 1.0, 6.5), (0.2, 0.5, 1.4), (0.2, 0.75, 4 + 0.2 * 37 / 9), (0.3, 0.5, 0.0))

function part_check()
    base = make_multi_instance()
    inst = Instance(base.C, base.bid0, base.ask0, base.c, base.G, 10.0)
    mo(xs...) = [Event(kind, 0, x) for (kind, x) in xs]
    nodes = [TreeNode(1, 0, 0, 1.0, Event[], [2, 3]),
        TreeNode(2, 1, 1, 0.5, mo((:mo_sell, 60.0)), [4, 5]),
        TreeNode(3, 1, 1, 0.5, mo((:mo_buy, 40.0)), [6, 7]),
        TreeNode(4, 2, 2, 0.5, mo((:mo_buy, 130.0), (:mo_sell, 130.0)), Int[]),
        TreeNode(5, 2, 2, 0.5, mo((:mo_sell, 200.0)), Int[]),
        TreeNode(6, 3, 2, 0.5, mo((:mo_sell, 130.0), (:mo_buy, 130.0)), Int[]),
        TreeNode(7, 3, 2, 0.5, mo((:mo_buy, 130.0)), Int[])]
    io = IOBuffer()
    println(io, "Дерево из четырёх сценариев (условие и расчёт вручную — в exp_example.jl). Значение критерия, прибыль:")
    println(io, "   λ     β    вручную        LP   SDDP.jl | прибыль в листьях: LP | точный симулятор")
    for (λ, β, hand) in HAND
        m, plan, account, volume = tree_lp(inst, nodes; Δ = 10.0, Rmax = 10.0, λ, β)
        lp = -least_volume!(m, volume)
        model, _ = build_model(inst, nodes; Δ = 10.0, Rmax = 10.0)
        Random.seed!(1)
        SDDP.train(model; iteration_limit = 100, print_level = 0, log_file = "/dev/null", run_numerical_stability_report = false,
            risk_measure = SDDP.EAVaR(; lambda = 1 - λ, beta = β))
        bound = -SDDP.calculate_bound(model)
        leaves = [value(account[n]) for n in 4:7]
        _, sim = exact_eval(plan_decider(plan), inst, nodes)
        clean(x) = abs(x) < 1e-9 ? 0.0 : x        # чтобы не печатать -0.00
        show_leaves(x) = join([@sprintf("%.2f", clean(a)) for a in x], " ")
        @printf(io, "%4.1f  %4.2f  %9.5f %9.5f %9.5f | %s | %s\n", λ, β, hand, clean(lp), clean(bound), show_leaves(leaves), show_leaves(last.(sim)))
        @assert abs(lp - hand) < 1e-6 && abs(bound - hand) < 1e-6
        @assert maximum(abs.(leaves .- last.(sim))) < 1e-6
        @assert maximum(abs.(leaves .- (hand > 0) .* [29, -21, 29, -11])) < 1e-4
    end
    text = String(take!(io))
    write(joinpath(RES, "example_check.txt"), text)
    println(text, "Совпало.")
end
MODE == "check" && part_check()

end

# ---------------------------------------------------------------------------------------------------------------
# Сводка по готовым CSV
# ---------------------------------------------------------------------------------------------------------------
if MODE == "summary"

function read_csv(name)
    lines = readlines(joinpath(RES, name))
    keys = Tuple(Symbol.(split(lines[1], ",")))
    parse_field(x) = something(tryparse(Float64, x), String(x))
    return [NamedTuple{keys}(Tuple(parse_field.(split(line, ",")))) for line in lines[2:end]]
end
col(rows, k) = [Float64(r[k]) for r in rows]
avg(rows, k) = mean(col(rows, k))
const CAPS_ALL = (400.0, 200.0, 100.0, 50.0, 25.0, 10.0)
fmt(x) = isnan(x) ? "—" : replace(@sprintf("%.2f", x), "." => ",")
sci(x) = x <= 1e-6 ? "≤1e-6" : @sprintf("%.0e", x)

# Среднее попарной разности и интервал Стьюдента 95%; по десяти зёрнам квантиль 2,262
function paired(a, b)
    d = a .- b
    n = length(d)
    haskey(T975, n) || return "зёрен $n, интервал не считается"
    se = T975[n] * sqrt(sum(abs2, d .- mean(d)) / (n - 1) / n)
    s = @sprintf("%+.2f [%+.2f; %+.2f]", mean(d), mean(d) - se, mean(d) + se)
    return replace(s, "." => ",") * ", лучше на $(count(>(1e-6), d)), хуже на $(count(<(-1e-6), d)) из $n"
end
const T975 = Dict(10 => 2.262, 100 => 1.984)

function table_one(io)
    rows = read_csv("example_one.csv")
    pick(m, x) = filter(r -> r.method == m && (isnan(x) || r.param == x), rows)
    best = pick("best", NaN)
    println(io, "1. ОДНО РЕШЕНИЕ. Средние по $(length(best)) зёрнам; 8 сценариев, V̄ = 400 на цену. Прибыль считает точный симулятор на тех же сценариях.\n")
    println(io, "Лучшая найденная: перебор по сетке и локальный поиск $(fmt(avg(pick("grid", NaN), :exact))); вместе с локальным поиском от решений всех моделей $(fmt(avg(best, :exact))) (оценка максимума снизу).\n")
    println(io, "«по правилу» — среди оптимумов LP наименьший объём, затем меньшие номера слоёв; «решатель» — вершина, которую вернул HiGHS;")
    println(io, "«вершины» — наименьшая, медианная и наибольшая точная прибыль 200 случайных оптимальных вершин (каждая усреднена по зёрнам).\n")
    println(io, rpad("Способ", 34), "| обещание | по раскладке | по правилу | решатель | вершины: мин / медиана / макс | разброс>0 | объём | по порядку")
    specs = vcat([("старая LP, H = $H", "old", H) for H in (0.0, 0.01, 0.1, 1.0, 5.0, 20.0)],
        [("с правкой катов (282), H = $H", "corrected", H) for H in (1.0, 5.0, 20.0)],
        [("новая, " * (Δ == 400 ? "один слой" : "$(Int(400 / Δ)) сл.") * ", Δ = $(Int(Δ))", "layers", Δ) for Δ in (400.0, 200.0, 100.0, 50.0, 25.0, 10.0)],
        [("новая, порядок задан, Δ = $(Int(Δ))", "ordered", Δ) for Δ in (100.0, 50.0)])
    for (name, m, x) in specs
        r = pick(m, x)
        isempty(r) && continue
        moved = count(q -> q.vert_max - q.vert_min > 1e-3, r)
        @printf(io, "%s| %8s | %12s | %10s | %8s | %8s / %8s / %8s | %9s | %5.0f | %s\n", rpad(name, 34), fmt(avg(r, :promise)), fmt(avg(r, :ordered_promise)),
            fmt(avg(r, :exact)), fmt(avg(r, :exact_solver)), fmt(avg(r, :vert_min)), fmt(avg(r, :vert_median)), fmt(avg(r, :vert_max)),
            m == "ordered" ? "—" : "$moved из $(length(r))", avg(r, :volume), m in ("old", "corrected") ? "—" : "$(count(q -> q.ordered == 1, r)) из $(length(r))")
    end
    loose = filter(r -> r.width > 0.01, rows)
    println(io, "\nПосле шага 3 объём хотя бы на одной цене остался неоднозначным (больше 0,01) в $(length(loose)) случаях из $(count(r -> r.method in ("old", "corrected", "layers", "ordered"), rows))",
        isempty(loose) ? "." : ": " * join(["$(r.method) $(r.param), зерно $(Int(r.seed)), до $(fmt(r.width))" for r in loose], "; ") * ".")
    println(io, "\nПопарная разность точной прибыли (по правилу): среднее, интервал Стьюдента 95%, число зёрен")
    new = col(pick("layers", 400.0), :exact)
    for (name, m, x) in specs
        r = pick(m, x)
        (isempty(r) || (m == "layers" && x == 400.0)) && continue
        println(io, "  один слой минус ", rpad(name, 34), paired(new, col(r, :exact)))
    end
    println(io, "  один слой минус ", rpad("лучшая найденная", 34), paired(new, col(best, :exact)))

    cuts = read_csv("example_cuts.csv")
    println(io, "\nКаты с правкой (282), прошедшие выше настоящих затрат хотя бы в одной из проверенных точек (верный кат — оценка снизу):")
    for H in (1.0, 5.0, 20.0)
        r = filter(q -> q.H == H, cuts)
        @printf(io, "  H = %g: %d из %d катов, наибольшее превышение %s\n", H, sum(col(r, :above_truth)), sum(col(r, :cuts)), fmt(maximum(col(r, :largest_excess))))
    end

    cap = read_csv("example_cap.csv")
    println(io, "\nОдин слой при разном пределе V̄; тот же предел у старой LP (H = 1) и у лучшей найденной политики")
    println(io, "  V̄  | лучшая | новая: обещание | новая: точно (вершины мин–макс) | доля от лучшей | старая: обещание | старая: точно (вершины мин–макс) | новая минус старая")
    for V in CAPS_ALL
        g(m) = filter(r -> r.cap == V && r.method == m, cap)
        b, n, o = g("best"), g("layers"), filter(r -> r.param == 1.0, g("old"))
        @printf(io, " %4d | %6s | %15s | %8s (%s – %s) | %3.0f%% | %16s | %8s (%s – %s) | %s\n", V, fmt(avg(b, :exact)), fmt(avg(n, :promise)), fmt(avg(n, :exact)), fmt(avg(n, :vert_min)),
            fmt(avg(n, :vert_max)), 100 * avg(n, :exact) / avg(b, :exact), fmt(avg(o, :promise)), fmt(avg(o, :exact)), fmt(avg(o, :vert_min)), fmt(avg(o, :vert_max)), paired(col(n, :exact), col(o, :exact)))
    end

    if isfile(joinpath(RES, "example_more.csv"))
        more = read_csv("example_more.csv")
        h(V, m, x) = filter(r -> r.cap == V && r.method == m && r.param == x, more)
        ref = h(400.0, "old", 1.0)
        println(io, "\nТе же способы ещё на $(length(ref)) зёрнах (11–$(Int(maximum(r.seed for r in ref)))), точная прибыль по правилу.")
        println(io, "Расчёт добавлен после просмотра десяти зёрен, потому что их не хватило; правило и способы те же.")
        println(io, "«решатель» — вершина, которую вернул HiGHS; «вершины» — 50 случайных оптимальных вершин на задачу;")
        println(io, "«разброс>0» — на скольких зёрнах точная прибыль зависит от вершины. H = 2 и 3 у правки катов добавлены при проверке.\n")
        println(io, "  V̄ = 400                        | обещание | по правилу | решатель | вершины: мин / медиана / макс | разброс>0")
        one, four = h(400.0, "layers", 400.0), h(400.0, "layers", 100.0)
        others = vcat([("старая LP, H = 1", ref)], [("с правкой катов (282), H = $H", h(400.0, "corrected", Float64(H))) for H in (1, 2, 3, 5)],
            [("новая, 4 сл., Δ = 100", four)])
        for (name, r) in vcat([("новая, один слой", one)], others)
            @printf(io, "  %s| %8s | %10s | %8s | %8s / %8s / %8s | %d из %d\n", rpad(name, 31), fmt.((avg(r, :promise), avg(r, :exact), avg(r, :exact_solver),
                avg(r, :vert_min), avg(r, :vert_median), avg(r, :vert_max)))..., count(q -> q.vert_max - q.vert_min > 1e-3, r), length(r))
        end
        println(io, "\n  Один слой минус другой способ: по правилу | если у другого способа взять вершину решателя | медианную вершину")
        for (name, r) in others
            println(io, "  ", rpad(name, 31), "| ", join([paired(col(one, :exact), col(r, k)) for k in (:exact, :exact_solver, :vert_median)], " | "))
        end
        println(io, "  Четыре слоя: решение по порядку на $(count(r -> r.ordered == 1, four)) зёрнах из $(length(ref)). Объём после шага 3 неоднозначен (больше 0,01) в $(count(r -> r.width > 0.01, more)) расчётах из $(length(more)).")

        println(io, "\n  Один слой против LP диссертации при одинаковом пределе, точная прибыль. Правка катов: по правилу / вершина решателя.")
        println(io, "  Последний столбец — с лучшим по среднему из пяти вариантов старого способа; он выбран задним числом, в пользу старого.")
        println(io, "  V̄  | новая: обещание | новая | старая | с правкой, H = 1 | с правкой, H = 2 | новая минус старая | новая минус лучший старый")
        for V in CAPS_ALL
            n, o, k1, k2 = h(V, "layers", V), h(V, "old", 1.0), h(V, "corrected", 1.0), h(V, "corrected", 2.0)
            variants = [col(r, k) for (r, k) in ((o, :exact), (k1, :exact), (k1, :exact_solver), (k2, :exact), (k2, :exact_solver))]
            means = fmt.(mean.(variants))
            @printf(io, " %4d | %15s | %5s | %6s | %6s / %6s  | %6s / %6s  | %s | %s\n", V, fmt(avg(n, :promise)), fmt(avg(n, :exact)), means...,
                paired(col(n, :exact), variants[1]), paired(col(n, :exact), variants[argmax(mean.(variants))]))
        end
        for (name, main) in (("один слой", r -> r.method == "layers" && r.param == r.cap), ("старая LP, H = 1", r -> r.method == "old"),
            ("с правкой катов", r -> r.method == "corrected"))
            d = [r.vert_max - r.vert_min for r in more if main(r)]
            println(io, "  Зависит ли прибыль от вершины, $name: в $(count(>(1e-3), d)) задачах из $(length(d)), наибольший разброс $(fmt(maximum(d)))")
        end
    end
    println(io, "\nРешения для зерна 1 (B — бид, A — аск, цена:объём):")
    for (name, m, x) in vcat(specs, [("перебор и локальный поиск", "grid", NaN), ("лучшая найденная", "best", NaN)]), r in pick(m, x)
        r.seed == 1 && println(io, "  ", rpad(name, 34), rpad(fmt(r.exact), 9), r.policy)
    end
    println(io, "При H до 0,1 старая LP считает, что РО исполнит её бид по 96 раньше внешних бидов по 99-97: штраф меньше выгоды от цены.")
    println(io, "При H = 20 порядок соблюдён и обещание почти равно точной прибыли, но объёмы выбирает уже штраф: каждая единица собственной заявки")
    println(io, "вытесняет сделку с большим штрафом, поэтому выгодно любое исполнение. Правка катов (282) должна это исправить, но её каты неверны.")
end

function table_tree(io)
    rows = read_csv("example_tree.csv")
    conv = read_csv("example_conv.csv")
    cases = unique((r.config, r.lambda, r.beta) for r in rows)
    of(rs, c) = filter(r -> (r.config, r.lambda, r.beta) == c, rs)
    println(io, "\n\n2. ДЕРЕВО. Глубина 3, ветвление 3, 27 сценариев. SDDP.jl работала, пока граница не отличалась от значения LP меньше чем на 1e-6 относительно, и ещё 50 итераций.")
    println(io, "1x10 — один слой, V̄ = 10, собственный РО до 10; 1x100 — один слой, V̄ = 100, РО до 300; 3x100 — три слоя по 100, V̄ = 300, РО до 300. Меру риска в SDDP.jl задаёт EAVaR(lambda = 1-λ, beta = β).")
    println(io, "Вариант 1x10 добавлен после 1x100: при объёме 100 рядом с внешними РО 40-320 предположение о малом трейдере нарушено, и обещание сильно завышено.\n")
    println(io, "Относительная разность границы SDDP и значения LP: медиана (наибольшая) по зёрнам. Начальная граница прибыли 1e5 задана в model.jl;")
    println(io, "за итерацию проходится один путь дерева, и граница остаётся порядка 1e4, пока каты не построены во всех девяти узлах глубины 2.")
    its = (1, 2, 5, 10, 20, 30, 50, 100, 200, 300, 500, 1000)
    println(io, rpad("задача", 26), join([lpad(k, 16) for k in its]))
    for c in cases
        byseed = [sort(filter(r -> r.seed == s, of(conv, c)); by = r -> r.iteration) for s in unique(r.seed for r in of(conv, c))]
        cells = map(its) do k
            g = [max(r[min(k, length(r))].rel_gap, 0.0) for r in byseed]      # после остановки разность уже не больше 1e-6
            lpad("$(sci(median(g))) ($(sci(maximum(g))))", 16)
        end
        println(io, rpad("$(c[1]), λ=$(c[2]), β=$(c[3])", 26), join(cells))
    end
    println(io, "\nГраница против итерации, нейтральный критерий, 1x10 (прибыль; SDDP даёт оценку прибыли сверху)")
    c = first(cases)
    seeds = Int.(unique(r.seed for r in of(conv, c)))
    println(io, "итерация ", join([lpad("зерно $s", 11) for s in seeds]))
    for k in its
        vals = map(seeds) do s
            r = sort(filter(r -> r.seed == s, of(conv, c)); by = r -> r.iteration)
            k <= length(r) ? lpad(fmt(r[k].bound), 11) : lpad("·", 11)
        end
        all(x -> strip(x) == "·", vals) || println(io, lpad(k, 8), " ", join(vals))
    end
    println(io, "LP       ", join([lpad(fmt(r.lp), 11) for r in of(rows, c)]))

    println(io, "«·» — расчёт уже остановлен.")
    println(io, "\nСверка значений (в единицах прибыли). Функция SDDP.deterministic_equivalent меру риска не принимает: при любом λ она равна LP с λ = 0.")
    println(io, "задача, зерно                    LP          SDDP.jl      политика SDDP   детерм. эквивалент")
    for r in rows
        @printf(io, "%-26s %2d %12.4f %14.4f %14.4f %14.4f\n", "$(r.config), λ=$(r.lambda), β=$(r.beta)", r.seed, r.lp, r.sddp, r.policy, r.de)
    end
    rel(r, k) = abs(r[k] - r.lp) / abs(r.lp)
    println(io, "\nНаибольшее относительное расхождение с LP:")
    for c in cases
        r = of(rows, c)
        neutral = Dict(q.seed => q.lp for q in of(rows, (c[1], 0.0, 1.0)))
        @printf(io, "  %-24s граница SDDP %.1e; политика SDDP %.1e; граница выше LP не более чем на %.1e; эквивалент SDDP.jl %.1e (а от LP с λ=0 %.1e)\n",
            "$(c[1]), λ=$(c[2])", maximum(rel.(r, :sddp)), maximum(rel.(r, :policy)), max(0.0, maximum(col(r, :overshoot))), maximum(rel.(r, :de)),
            maximum(abs(q.de - neutral[q.seed]) / abs(q.de) for q in r))
    end

    println(io, "\nВремя, секунды (медиана по зёрнам; один поток, машина занята и другими расчётами)")
    println(io, "задача                   итераций до 1e-2 / 1e-4 / 1e-6 (наиб.) | SDDP до 1e-2 / 1e-4 / 1e-6 | сборка графа | эквивалент SDDP.jl | прямая LP | переменных в LP")
    for c in cases
        r = of(rows, c)
        md(k) = median(col(r, k))
        @printf(io, "%-24s %4.0f / %4.0f / %4.0f (%4.0f) | %6.2f / %6.2f / %6.2f | %6.2f | %6.2f | %6.2f | %d\n", "$(c[1]), λ=$(c[2]), β=$(c[3])",
            md(:it2), md(:it4), md(:it6), maximum(col(r, :it6)), md(:t2), md(:t4), md(:t6), md(:t_build), md(:t_de), md(:t_lp), Int(first(r).lp_vars))
    end

    println(io, "\nПлан LP по правилу наименьшего объёма: что обещает модель и что даёт точный симулятор (средние по зёрнам)")
    println(io, "«—»: при λ = 0,99 узлы, которые ни разу не худшие, входят в критерий с весом до (0,01/3)^3 ≈ 4e-8. Это меньше точности решателя, решения в них произвольны.")
    println(io, "задача                   критерий LP | средняя прибыль плана | худший лист | точно: средняя | точно: худший лист | точно: политика SDDP")
    for c in cases
        r = of(rows, c)
        @printf(io, "%-24s %11s | %21s | %11s | %14s | %18s | %s\n", "$(c[1]), λ=$(c[2]), β=$(c[3])", fmt.((avg(r, :lp), avg(r, :plan_mean), avg(r, :plan_worst), avg(r, :exact_mean), avg(r, :exact_worst), avg(r, :sddp_exact)))...)
    end
end

open(joinpath(RES, "example_summary.txt"), "w") do io
    println(io, "Численный пример к разделу 4.5. Код: code/exp_example.jl; данные: example_one.csv, example_cap.csv, example_cuts.csv, example_more.csv, example_conv.csv, example_tree.csv, example_check.txt\n")
    println(io, "Правило выбора решения (записано до этого расчёта, обоснование — в начале exp_example.jl):")
    println(io, "  1) решить LP; 2) среди оптимумов взять наименьший суммарный объём; 3) при равенстве — ближе к началу очереди;")
    println(io, "  4) разложить объём каждой заявки по слоям по порядку и оценивать именно его. Основной вариант — один слой, Δ = V̄.\n")
    table_one(io)
    isfile(joinpath(RES, "example_tree.csv")) && table_tree(io)
    isfile(joinpath(RES, "example_check.txt")) && print(io, "\n\n3. СВЕРКА ВРУЧНУЮ. ", read(joinpath(RES, "example_check.txt"), String))
end
print(read(joinpath(RES, "example_summary.txt"), String))

end
