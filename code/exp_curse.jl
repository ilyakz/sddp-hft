# Раздел Б плана: обещает ли модель с малым деревом прибыль, которой нет.
#
# Для состояния рынка с пустой позицией (H = 2, заявки живут один период) считаются три величины одного решения:
#   promise  обещание LP: ожидаемая прибыль плана на том дереве, на котором план найден;
#   indep    прибыль тех же заявок на независимом дереве из того же пула: 204 окна первого периода × 12 второго;
#   tape     прибыль тех же заявок на настоящей ленте: через период вступили в силу, период работали, позиция закрыта по рынку.
#
# promise - indep — плата за выбор лучшего решения на конечной выборке сценариев («проклятие победителя»). В среднем по
# деревьям она неотрицательна: E max_x f̂(x) ≥ max_x f(x) ≥ E f(x̂). С точностью до платы ε за заявку это верно и для
# округлённых заявок.
# indep - tape — то, чем сценарии пула отличаются от настоящей ленты.
#
# Второй шаг при H = 2 оптимизировать не нужно: решать там нечего. Заявка, поданная решением узла глубины 1, встала бы в очередь
# только в листе, где дерево кончается; заявка корня снимается сама; рыночные ордера запрещены. Остаётся закрытие позиции, а оно
# однозначно: объём берётся от лучшей цены вглубь. Поэтому decision_value просто считает прибыль листьев. Режим test сравнивает
# её с LP, где корень закреплён, а все остальные решения свободны, и обе оценки, дерева и ленты, — с ответом, посчитанным вручную.
#
# Пул для рынка, на котором берутся состояния, содержит и само состояние с его исходом. Поэтому из пула — и для дерева решения, и
# для независимого дерева — убираются все окна ближе EMBARGO секунд к отрезку [T, T + 2·dt). Режим test проверяет это порчей ленты.
#
#   julia exp_curse.jl test                               проверки (только калибровка RTS)
#   julia exp_curse.jl run РЫНОК W N [параметры]          часть W из N; РЫНОК: rts, btc21, btc22
#     --seeds=8      зёрен дерева на каждое B
#     --thin=1       брать каждое thin-е состояние (малая выборка — подмножество полной)
#     --out=ПАПКА    куда писать curse_РЫНОК_wW.csv (по умолчанию ../results); готовые состояния не пересчитываются
#     --holdout      без него btc22 (проверочный день) не читается
# Время: rts 717 состояний по 2,4 с, btc21 и btc22 около 1435 состояний по 1,7 с на одном ядре; память до 1,5 ГБ.
# Таблица и данные рисунка: python3 exp_curse.py
include("fast_lp.jl")
include("btc_data.jl")
include("pools.jl")
using Statistics

const DT = 5.0
const G_PEN = 50.0                      # надбавка за объём глубже стакана, как в run_real.jl
const BS = (3, 5, 8, 12, 24, 50)
const EMBARGO = 60.0
const INDEP_TREES, INDEP_B = 17, 12     # 17 деревьев 12×12 — это то же, что одно дерево 204×12: окна тянутся независимо
const MAX_SEEDS = 50

struct Market
    d::RawData                          # лента, на которой берутся состояния и исходы
    ph::BitVector
    pool::FlowPool
    exclude::Bool                       # пул с того же дня: окна вокруг состояния убираются
    c::Float64
    Vmax::Float64
    step::Float64                       # промежуток между состояниями, с; больше 2·DT, чтобы исходы на ленте не перекрывались
end

function load_market(name; holdout = false)
    if name == "rts"
        d = load_calib()
        return Market(d, phantom_mask(d), full_day_pool(d, DT; t0 = T_OPEN, t1 = T_CALIB_END), true, 3.0, 5.0, 20.0)
    end
    name in ("btc21", "btc22") || error("рынок: rts, btc21 или btc22")
    name == "btc22" && !holdout && error("btc22 — проверочный день, нужен явный --holdout")
    train = load_btc(BTC_TRAIN)
    pool = full_day_pool(train, DT)     # тот же пул, что в расчётах прибыли exp_btc.jl
    d = name == "btc21" ? train : load_btc(BTC_TEST)
    return Market(d, phantom_mask(d), pool, name == "btc21", 0.0, 25.0, 60.0)
end

# Моменты состояний: сетка step. Первая минута записи не берётся: на открытии RTS цена скачет с предторгового уровня.
function moments(m::Market, name)
    first_t = (name == "rts" ? max(T_OPEN, m.d.t[1]) : m.d.t[1]) + 60.0
    return m.step*ceil(first_t / m.step):m.step:(m.d.t[end]-2DT)
end

state_pool(m::Market, T) = m.exclude ? without_interval(m.pool, m.d, T - EMBARGO, T + 2DT + EMBARGO) : m.pool

# Стакан в момент T на той же сетке, что построит run_window(…, T, 2, DT)
function state_book(d::RawData, T)
    rows = rows_between(d, T, T + 2DT)
    k = findfirst(i -> goodrow(d, i), rows)
    k === nothing && return nothing
    return book_from_snapshot(d, rows[k], window_grid(d, rows)...)
end

config(B) = SDDPCfg(H = 2, B = B, persist = false)      # остальное — как в замороженной настройке main

tree(plan, pool, B, seed, cfg) = build_boot_tree(plan.root, pool, 2, B; seed, conditional = cfg.conditional, cx = cfg.cx)

# Деньги от закрытия позиции S по объёмам листа, с комиссией; сверх стакана — цена края сетки с надбавкой G, как в LP
function close_cash(C, d::NodeData, S, c, G)
    cash = 0.0
    if S > 0
        for l in length(C):-1:1
            x = min(d.E_bid[l], S)
            cash += (C[l] - c) * x
            S -= x
            S <= 1e-12 && return cash
        end
        return cash + (C[1] - G) * S
    end
    S = -S
    for l in eachindex(C)
        x = min(d.E_ask[l], S)
        cash -= (C[l] + c) * x
        S -= x
        S <= 1e-12 && return cash
    end
    return cash - (C[end] + G) * S
end

# Прибыль заявок x (лоты на ценах Q), поставленных решением корня, при пустой начальной позиции. По числу на каждое окно
# первого периода: среднее по его продолжениям. Заявка корня встаёт в конце узла глубины 1 с номером партии 2.
function decision_value(nodes, data, Q, x, C; c, G, Vmax)
    active = findall(>(0), x)
    return map(nodes[1].children) do n1
        mean(nodes[n1].children) do leaf
            d = data[leaf]
            cash = 0.0
            S = 0.0
            for q in active
                s, l = Q[q]
                can_post(data[n1], Q[q]) || continue
                f = layer_rho(d, s, l, 2, 1, Vmax) * x[q]
                cash += s == 1 ? -(C[l] + c) * f : (C[l] - c) * f
                S += s == 1 ? f : -f
            end
            cash + close_cash(C, d, S, c, G)
        end
    end
end

# Решение корня на дереве с ветвлением B: заявки на ленте (Action), они же лотами на ценах Q, обещание и та же величина
# после округления заявок до целых лотов
function decide(m::Market, plan, cancel, pool, B, seed)
    cfg = config(B)
    nodes, data = tree(plan, pool, B, seed, cfg)
    C = plan.root.C
    inst = Instance(C, Float64[], Float64[], m.c, G_PEN, m.Vmax)
    pL, pC, pR, objective = fast_root_action(inst, nodes, data, plan.Q, plan.v0; persist = false)
    pL[pL .< 1e-6] .= 0.0   # погрешность симплекса: без этого обещание решения без заявок бывает порядка 1e-9, а не 0
    value(x) = mean(decision_value(nodes, data, plan.Q, x, C; m.c, G = G_PEN, m.Vmax))
    promise = value(pL)     # цель LP без условной платы ε за заявку, которой ни на дереве проверки, ни на ленте нет
    abs(promise - POST_EPS * sum(pL) - objective) < 1e-6 * (1 + abs(objective)) || error("обещание LP не воспроизводится: $promise и $objective")
    lots = [x >= 1 ? x : 0.0 for x in round.(pL)]
    return plan_action(plan, copy(cancel), cfg, pL, pC, pR, promise), lots, promise, value(lots)
end

# Исход на ленте: решение принято в T, действует с T + DT, в T + 2·DT позиция закрывается
function tape_outcome(m::Market, T, book, action)
    same(p, q) = length(p) == length(q) && all(extvol(a) == extvol(b) for (a, b) in zip(p, q))
    function strategy(inp)
        inp.b.C == book.C && same(inp.b.bid, book.bid) && same(inp.b.ask, book.ask) || error("стакан ленты не тот, на котором принято решение")
        return action
    end
    return run_window(strategy, m.d, m.ph, T, 2, DT; m.c, G = G_PEN, delay = 1, m.Vmax)
end

# Зёрна дерева решения и независимых деревьев не пересекаются
decision_seed(k, B, r) = 10_000_000 * r + 100 * k + B
indep_seed(k, j) = 900_000_000 + 100 * k + j

const HEADER = "state,time,B,seed,promise,rounded,indep,indep_se,tape,lots,quoted,posted,filled,mid"

function state_rows(m::Market, k, T, seeds)
    book = state_book(m.d, T)
    book === nothing && return nothing
    plan, cancel = root_plan(StratInput(book, Wallet(0.0, 0.0), 2, 0), config(1))
    plan === nothing && return nothing
    pool = state_pool(m, T)
    C = plan.root.C
    mid = (book.C[best_ext_bid(book)] + book.C[best_ext_ask(book)]) / 2
    big = [tree(plan, pool, INDEP_B, indep_seed(k, j), config(INDEP_B)) for j in 1:INDEP_TREES]
    rows = String[]
    for B in BS, r in 1:seeds
        action, lots, promise, rounded = decide(m, plan, cancel, pool, B, decision_seed(k, B, r))
        quoted = !isempty(action.post)
        indep = se = tape = posted = filled = 0.0
        if quoted
            v = reduce(vcat, [decision_value(nodes, data, plan.Q, lots, C; m.c, G = G_PEN, m.Vmax) for (nodes, data) in big])
            indep, se = mean(v), std(v) / sqrt(length(v))
            out = tape_outcome(m, T, book, action)
            tape, posted, filled = out.pnl, out.stats.posted, out.fills
        end
        push!(rows, join((k, T, B, r, promise, rounded, indep, se, tape, sum(lots), Int(quoted), posted, filled, mid), ","))
    end
    return rows
end

# Состояния, у которых в файлах этого рынка есть все строки. Недописанное состояние считается заново, его строки удаляются.
function finished_states(dir, name, own, per_state)
    done = Set{Int}()
    for f in readdir(dir; join = true)
        occursin(Regex("curse_$(name)_w\\d+\\.csv\$"), f) || continue
        # Оборванная строка: не хватает полей или нет конца строки (тогда последнее число могло записаться не целиком)
        lines = [chomp(l) for l in readlines(f; keep = true)[2:end] if endswith(l, '\n') && count(==(','), l) == count(==(','), HEADER)]
        n = Dict{Int,Int}()
        id(l) = parse(Int, first(split(l, ',')))
        foreach(l -> n[id(l)] = get(n, id(l), 0) + 1, lines)
        # Без этой остановки запуск с меньшим числом зёрен принял бы готовые состояния за недописанные и стёр их
        any(>(per_state), values(n)) && error("$f посчитан с большим числом зёрен; нужно то же --seeds или другая папка --out")
        union!(done, k for (k, x) in n if x == per_state)
        f == own && write(f, join([HEADER; filter(l -> n[id(l)] == per_state, lines)], "\n") * "\n")
    end
    return done
end

function run_market(name, W, N; seeds = 8, thin = 1, dir = joinpath(@__DIR__, "..", "results"), holdout = false)
    1 <= seeds <= MAX_SEEDS || error("зёрен должно быть от 1 до $MAX_SEEDS")
    m = load_market(name; holdout)
    path = joinpath(dir, "curse_$(name)_w$W.csv")
    isfile(path) || write(path, HEADER * "\n")
    done = finished_states(dir, name, path, seeds * length(BS))
    todo = collect(moments(m, name))[1:thin:end][W:N:end]
    t0 = time()
    n = 0
    for T in todo
        k = round(Int, T / m.step)
        k in done && continue
        rows = state_rows(m, k, T, seeds)
        rows === nothing && (println("состояние $k ($(hms(T))): нет данных, пропущено"); continue)
        open(io -> foreach(r -> println(io, r), rows), path, "a")
        n += 1
        n % 10 == 0 && (println("$name часть $W/$N: $n состояний, $(round((time() - t0) / n; digits = 2)) с на состояние"); flush(stdout))
    end
    @printf("%s часть %d/%d: посчитано %d из %d, %.1f с\n", name, W, N, n, length(todo), time() - t0)
end

# ---- Проверки ----

# Закрепить решение корня в LP: значение с оптимальными дальнейшими решениями
function value_fixed_root(inst, nodes, data, Q, v0, x)
    lp, root = build_fast_lp(inst, nodes, data, Q, v0; persist = false)
    paid = 0.0
    for q in eachindex(Q)
        col = root.post[q, 1]
        col == 0 && continue            # заявка ни в одном сценарии не исполняется, её вклад — ноль
        lp.lb[col] = lp.ub[col] = x[q]
        paid += POST_EPS * x[q]
    end
    return -last(solve_lp(lp)) + paid
end

# Лента, в которой на отрезке [a, b) испорчены стороны, объёмы, цены и снимки
function spoiled(d::RawData, a, b)
    r = rows_between(d, a, b)
    dir, vol, depth, price, bb, ba = copy(d.dir), copy(d.vol), copy(d.depth), copy(d.price), copy(d.bb), copy(d.ba)
    dir[r] .*= -1
    vol[r] .= 7 .* vol[r] .+ 1
    depth[:, r] .= 5 .* reverse(d.depth[:, r]; dims = 1) .+ 1
    price[r] .-= 17TICK
    bb[r] .-= 17TICK
    ba[r] .-= 15TICK
    return RawData(d.t, d.typ, dir, price, vol, bb, ba, depth)
end

# Лента с известным ответом. Стакан — по 10 лотов на цене, спред один шаг. Раз в DT секунд ордер стороны s на 20 лотов
# забирает лучшую цену и остатком встаёт на неё, то есть весь стакан сдвигается на шаг в сторону s.
function staircase(s; n = 60)
    bb = Int32[100_000 + s * TICK * j for j in 0:n-1]
    ba = bb .+ Int32(TICK)
    return RawData([DT * j + 1 for j in 0:n-1], ones(Int8, n), fill(Int8(s), n), s == 1 ? ba : bb, fill(Int32(20), n), bb, ba, fill(Int32(10), 10, n))
end

function test_curse()
    m = load_market("rts")
    all_t = collect(moments(m, "rts"))
    rng = MersenneTwister(1)

    # 1. Прибыль листьев против LP со свободным вторым шагом, заявки случайные, в том числе невыгодные
    worst = 0.0
    n = 0
    for T in all_t[5:72:end], B in (3, 8), c in (0.0, 3.0)
        plan, _ = root_plan(StratInput(state_book(m.d, T), Wallet(0.0, 0.0), 2, 0), config(B))
        nodes, data = tree(plan, state_pool(m, T), B, n, config(B))
        inst = Instance(plan.root.C, Float64[], Float64[], c, G_PEN, m.Vmax)
        x = [rand(rng) < 0.5 ? 0.0 : m.Vmax * rand(rng) for _ in plan.Q]
        direct = mean(decision_value(nodes, data, plan.Q, x, plan.root.C; c, G = G_PEN, m.Vmax))
        worst = max(worst, abs(direct - value_fixed_root(inst, nodes, data, plan.Q, plan.v0, x)))
        n += 1
    end
    worst < 1e-6 || error("значение решения расходится с LP на $worst")
    println("1. Прямой счёт и LP с закреплённым корнем: $n случаев, наибольшее расхождение $worst")

    # 2. Исключение. Лента пула портится на всём запретном отрезке. С исключением решение и оценка на независимом дереве не
    #    должны измениться ни в одной цифре. Без исключения они должны меняться, иначе проверка ничего не ловит.
    changed = Dict(true => 0, false => 0)
    quoted = 0
    states = all_t[3:36:end]
    for T in states
        a, b = T - EMBARGO, T + 2DT + EMBARGO
        bad_d = spoiled(m.d, a, b)
        bad_pool = full_day_pool(bad_d, DT; t0 = T_OPEN, t1 = T_CALIB_END)
        book = state_book(m.d, T)
        plan, cancel = root_plan(StratInput(book, Wallet(0.0, 0.0), 2, 0), config(1))
        for ex in (true, false)
            function answer(pool, d)
                p = ex ? without_interval(pool, d, a, b) : pool
                ex && any(tw -> tw < b && tw + DT > a, p.start) && error("в пуле осталось запретное окно")
                _, lots, promise, _ = decide(m, plan, cancel, p, 12, 77)
                probe = lots .+ (m.Vmax .* (eachindex(plan.Q) .== 3))     # чтобы проверка работала и без заявок модели
                v = mean(mean(decision_value(tree(plan, p, INDEP_B, j, config(INDEP_B))..., plan.Q, probe, plan.root.C; m.c, G = G_PEN, m.Vmax)) for j in 1:INDEP_TREES)
                return lots, promise, v
            end
            clean = answer(m.pool, m.d)
            changed[ex] += clean != answer(bad_pool, bad_d)
            ex && (quoted += any(>(0), clean[1]))
        end
    end
    println("2. Порча ленты вокруг состояния, $(length(states)) состояний (с заявками $quoted): с исключением ответ изменился в $(changed[true]), без исключения в $(changed[false])")
    changed[true] == 0 || error("исключение не работает")
    changed[false] > 0 || error("проверка исключения нечувствительна")

    # 3. Исход на ленте равен прямому прогону стратегии через run_window с тем же решением внутри
    for T in all_t[7:180:end]
        k = round(Int, T / m.step)
        book = state_book(m.d, T)
        plan, cancel = root_plan(StratInput(book, Wallet(0.0, 0.0), 2, 0), config(3))
        pool = state_pool(m, T)
        action, = decide(m, plan, cancel, pool, 3, decision_seed(k, 3, 1))
        strategy(inp) = fast_action(StratInput(inp.b, inp.w, inp.rem, decision_seed(k, 3, 1)), pool, config(3); m.c, G = G_PEN, m.Vmax)
        x = tape_outcome(m, T, book, action)
        y = run_window(strategy, m.d, m.ph, T, 2, DT; m.c, G = G_PEN, m.Vmax)
        (x.pnl, x.fills, x.stats.posted) == (y.pnl, y.fills, y.stats.posted) || error("исход на ленте не совпал, $(hms(T))")
    end
    println("3. Исход на ленте совпал с fast_strategy внутри run_window")

    # 4. Знак и задержка исхода. На ленте-лестнице заявка, стоящая на пути цены, исполняется целиком и закрывается на шаг хуже:
    #    убыток на лот равен шагу цены и двум комиссиям. Из трёх заявок исполниться должна одна:
    #    у лучшей цены на момент решения — нет, через период эта цена уже по другую сторону рынка, и заявка не принимается;
    #    на шаг дальше — да, во втором периоде; у лучшей цены другой стороны — нет, рынок от неё уходит.
    for s in (1, -1)
        d = staircase(s)
        x = Market(d, phantom_mask(d), full_day_pool(d, DT), false, 3.0, 5.0, 20.0)
        T = 100.0
        book = state_book(d, T)
        plan, cancel = root_plan(StratInput(book, Wallet(0.0, 0.0), 2, 0), config(3))
        bid, ask = best_ext_bid(plan.root), best_ext_ask(plan.root)
        orders = s == 1 ? ((2, ask), (2, ask + 1), (1, bid)) : ((1, bid), (1, bid - 1), (2, ask))
        lots = [q in orders ? x.Vmax : 0.0 for q in plan.Q]
        nodes, data = tree(plan, x.pool, 3, 1, config(3))
        on_tree = decision_value(nodes, data, plan.Q, lots, plan.root.C; x.c, G = G_PEN, x.Vmax)
        out = tape_outcome(x, T, book, plan_action(plan, cancel, config(3), lots, zero(lots), (0.0, 0.0), 0.0))
        by_hand = -(TICK + 2x.c) * x.Vmax
        all(v -> isapprox(v, by_hand; atol = 1e-6), on_tree) || error("лестница $s: на дереве $on_tree, вручную $by_hand")
        isapprox(out.pnl, by_hand; atol = 1e-6) && out.fills == x.Vmax || error("лестница $s: на ленте $(out.pnl) при объёме $(out.fills), вручную $by_hand")
    end
    println("4. Лестница вверх и вниз: дерево и лента дают посчитанный вручную убыток")

    # 5. Проверочный день без флага не читается
    refused = try
        load_market("btc22")
        false
    catch e
        occursin("--holdout", sprint(showerror, e))
    end
    refused || error("btc22 прочитан без --holdout")
    println("5. btc22 без --holdout отклонён")
end

function main(args)
    flags = filter(startswith("--"), args)
    pos = filter(!startswith("--"), args)
    known = r"^--(holdout|(seeds|thin)=\d+|out=.+)$"
    all(f -> occursin(known, f), flags) || error("неизвестный параметр: $(join(flags, ' '))")
    opt(name, default) = (i = findfirst(startswith("--$name="), flags); i === nothing ? default : String(split(flags[i], "="; limit = 2)[2]))
    if pos == ["test"]
        test_curse()
    elseif length(pos) == 4 && pos[1] == "run"
        run_market(pos[2], parse(Int, pos[3]), parse(Int, pos[4]); seeds = parse(Int, opt("seeds", "8")), thin = parse(Int, opt("thin", "1")),
            dir = opt("out", joinpath(@__DIR__, "..", "results")), holdout = "--holdout" in flags)
    else
        error("запуск: exp_curse.jl test | run РЫНОК W N [--seeds= --thin= --out= --holdout]")
    end
end

abspath(PROGRAM_FILE) == @__FILE__() && main(ARGS)
