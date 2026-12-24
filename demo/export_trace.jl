# Запись работы модели на нескольких 5-минутных окнах для показа (docs/index.html). Запуск: ./run_demo.sh --rebuild
#
# Настройка модели — прежняя замороженная: H = 2, B = 12, период 5 с, заявки живут один период. Vmax и комиссия — как в расчётах:
# RTS 5 лотов и 3 пункта, BTC 25 лотов и 0. Данные: RTS 12:00–14:00 (часть калибровки), пул сценариев 10:00–12:00;
# BTC 21 октября (день обучения), пул — тот же день без самого окна и двух соседних. Проверочные части не читаются.
#
# run_window не отдаёт промежуточных состояний. Поэтому сначала окно считает сам run_window, а обёртка стратегии запоминает
# решения и состояние в начале каждого периода. Затем replay_trace проигрывает те же решения теми же функциями симулятора и
# снимает состояние каждую секунду. Совпадение с run_window проверяется в каждом периоде и по итогу, при расхождении — ошибка.
const CODE = joinpath(@__DIR__, "..", "code")
include(joinpath(CODE, "fast_lp.jl"))
include(joinpath(CODE, "btc_data.jl"))
include(joinpath(CODE, "pools.jl"))
using Statistics

const DT = 5.0                  # период решений, с
const N = 60                    # периодов в окне
const WIN_LEN = N * DT
const STEPS = 5                 # кадров в периоде: состояние раз в секунду
const G_PEN = 50.0              # надбавка за закрытие глубже стакана, как в расчётах
const CFG = SDDPCfg(H = 2, B = 12, persist = false, conditional = true, allow_mo = false)

# ---- Прогон ----

samequeue(p, q) = length(p) == length(q) && all(((x, y),) -> x.own == y.own && x.vol == y.vol, zip(p, q))
samebook(x::Book, y::Book) = x.C == y.C && all(samequeue.(x.bid, y.bid)) && all(samequeue.(x.ask, y.ask))

# Прогон окна симулятором. Возвращает итог, решения и состояния, которые видела стратегия.
function run_recorded(strategy, d, ph, T0; c, Vmax, seed)
    actions = Action[]
    seen = Tuple{Book,Float64,Float64}[]
    function watched(inp)
        a = strategy(inp)
        push!(actions, a)
        push!(seen, (copybook(inp.b), inp.w.A, inp.w.S))
        return a
    end
    r = run_window(watched, d, ph, T0, N, DT; c, G = G_PEN, Vmax, seed)
    r.stats.late == 0 || error("окно $(hms(T0)): решение не успело к границе периода, повторите запуск на свободной машине")
    return r, actions, seen
end

# Цикл run_window при известных решениях: каждое вступает в силу через период. frame!(стакан, кошелёк) вызывается раз в секунду,
# в начале периода — уже после замены заявок. Возвращает журнал сделок, кошелёк до закрытия и прибыль после него.
function replay_trace(frame!, actions, seen, d, ph, T0; c, Vmax)
    rows = rows_between(d, T0, T0 + WIN_LEN)
    i0 = first(rows)
    while !goodrow(d, i0)
        i0 += 1
    end
    base, L = window_grid(d, rows)
    b = book_from_snapshot(d, i0, base, L)
    w = Wallet(0.0, 0.0)
    sy = SyncState(level(base, d.bb[i0]), level(base, d.ba[i0]), 0.0)
    ob = own_bounds(b)
    log = FillLog()
    stats = RunStats()
    i = first(rows)
    for k in 0:(N-1)
        if k > 0
            apply_action!(actions[k], b, w, c, G_PEN, k + 1, Vmax, stats)
            ob = own_bounds(b)
        end
        k < N - 1 && ((sb, A, S) = seen[k+1]; samebook(sb, b) && A == w.A && S == w.S || error("период $k: состояние не совпало с run_window"))
        for j in 0:(STEPS-1)
            frame!(b, w)
            t1 = j == STEPS - 1 ? T0 + k * DT + DT : T0 + k * DT + (j + 1) * DT / STEPS
            while i <= last(rows) && d.t[i] < t1
                !ph[i] && goodrow(d, i) && replay_row!(b, w, d, i, base, c, sy, ob, log, :prop)
                i < length(d) && !(ph[i+1] && d.typ[i+1] == 2) && sync_snapshot!(b, d, i + 1, base, sy, :prop)
                i += 1
            end
        end
        ob = own_bounds(b)
    end
    frame!(b, w)
    before = (; w.A, w.S)
    close_position!(b, w, c, G_PEN)
    return log, before, w.A
end

# ---- Что записывается ----

# Собственная заявка: сторона, уровень, лоты, внешний объём впереди и позади неё
function own_orders(b::Book)
    out = Vector{Float64}[]
    for (s, side) in ((1, b.bid), (2, b.ask)), (l, q) in enumerate(side)
        own = ownvol(q)
        own > 1e-9 || continue
        k = findfirst(o -> o.own, q)
        ahead = sum((o.vol for o in view(q, 1:(k-1)) if !o.own); init = 0.0)
        push!(out, [s, l, own, round(ahead; digits = 1), round(extvol(q) - ahead; digits = 1)])
    end
    return out
end

function record(m, T0, r, actions, seen)
    f = (; bb = Int[], ba = Int[], bid = Vector{Float64}[], ask = Vector{Float64}[], own = Vector{Vector{Float64}}[], S = Float64[], A = Float64[], P = Float64[])
    price0 = Ref(0.0)
    log, before, pnl = replay_trace(actions, seen, m.d, m.ph, T0; m.c, m.Vmax) do b, w
        price0[] = b.C[1]
        bb, ba, _, _ = top_state(b)
        L = length(b.C)
        push!(f.bb, bb)
        push!(f.ba, ba)
        push!(f.bid, [round(extvol(b.bid[max(bb - k, 1)]); digits = 1) for k in 0:4])
        push!(f.ask, [round(extvol(b.ask[min(ba + k, L)]); digits = 1) for k in 0:4])
        push!(f.own, own_orders(b))
        push!(f.S, w.S)
        push!(f.A, w.A)
        # Прибыль по середине цены считается здесь, до округления: ошибка позиции 0,0005 лота при цене 130000 — это 65 пунктов
        push!(f.P, w.A + w.S * (b.C[bb] + b.C[ba]) / 2)
    end
    pnl == r.pnl && abs(before.S) == r.S_close && sum((x[4] for x in log.idx); init = 0.0) == r.fills || error("окно $(hms(T0)): итог не совпал с run_window")
    lev(p) = level(price0[], round(Int, p))
    # Сделка: секунда окна, сторона (1 купили, 2 продали), уровень, лоты, середина цены перед сделкой
    fills = [[round(m.d.t[i] - T0; digits = 3), s, lev(p), x, (m.d.bb[i] + m.d.ba[i]) / 2] for (i, s, p, x) in log.idx]
    # Решение: обещание LP и новые заявки (сторона, уровень, лоты). Прежние заявки снимаются всегда.
    decisions = [(promise = round(a.note; digits = 2), post = [[s, l, x] for (s, l, x) in a.post]) for a in actions]
    return (; market = m.name, t0 = T0, price0 = price0[], f..., fills, decisions, closed = before.S, pnl)
end

# ---- Отбор окон ----

# Правило одно для обоих рынков: наибольший убыток, наибольшая прибыль и первое по времени окно без сделок
function choose(all)
    traded = filter(x -> x.fills > 0, all)
    picks = Pair{String,Float64}[]
    isempty(traded) || push!(picks, "worst" => argmin(x -> x.pnl, traded).t0, "best" => argmax(x -> x.pnl, traded).t0)
    idle = findfirst(x -> x.fills == 0, all)
    idle === nothing || push!(picks, "idle" => all[idle].t0)
    return picks
end

# m — рынок: лента, комиссия, пул сценариев для окна, зерно
function market(m, starts)
    runs = Dict{Float64,Any}()
    all = map(starts) do T0
        strategy = fast_strategy(m.pool(T0), CFG; m.c, G = G_PEN, m.Vmax)
        x = run_recorded(strategy, m.d, m.ph, T0; m.c, m.Vmax, seed = m.seed(T0))
        runs[T0] = x
        r = x[1]
        posting = count(a -> !isempty(a.post), x[2])
        println("$(m.name) $(hms(T0)): прибыль $(round(r.pnl; digits = 2)), исполнено $(r.fills), решений с заявками $posting из $(r.stats.decisions), ",
            "решение до $(round(maximum(r.stats.taus); digits = 2)) с")
        flush(stdout)
        b0 = x[3][1][1]
        bb, ba, _, _ = top_state(b0)
        (; t0 = T0, mid = (b0.C[bb] + b0.C[ba]) / 2, r.pnl, r.fills, posting)
    end
    windows = [(; pick, record(m, T0, runs[T0]...)...) for (pick, T0) in choose(all)]
    return all, windows
end

# ---- Запись ----

num(x) = (y = round(x; digits = 3); isinteger(y) ? string(Int(y)) : string(y))
js(x::Real) = num(x)
js(x::AbstractString) = "\"$x\""
js(x::AbstractVector) = "[" * join(js.(x), ",") * "]"
js(x::NamedTuple) = "{" * join(("\"$k\":$(js(v))" for (k, v) in pairs(x)), ",") * "}"

function main()
    d = load_calib()
    fit = FlowPool(d, T_OPEN, T_FIT_END, DT)
    # Зерно — первое из восьми, с которыми настройки сравнивались на калибровке (exp_rts.jl)
    rts = (name = "rts", d, ph = phantom_mask(d), c = 3.0, Vmax = 5.0, pool = _ -> fit, seed = T0 -> 3_001_000 + round(Int, (T0 - T_FIT_END) / WIN_LEN) + 1)
    run_recorded(fast_strategy(fit, CFG; rts.c, G = G_PEN, rts.Vmax), d, rts.ph, T_FIT_END; rts.c, rts.Vmax, seed = 1)     # компиляция
    rts_all, rts_windows = market(rts, collect(T_FIT_END:WIN_LEN:(T_CALIB_END-WIN_LEN)))

    d = load_btc(BTC_TRAIN)
    pool(T0) = full_day_pool(d, DT; exclude = [(T0 - WIN_LEN, T0 + 2WIN_LEN)])
    btc = (name = "btc", d, ph = phantom_mask(d), c = 0.0, Vmax = 25.0, pool, seed = T0 -> 500_000 + round(Int, T0 / WIN_LEN) + 1)
    btc_all, btc_windows = market(btc, [3600.0h + 1800 for h in 0:23])

    data = (; dt = DT, tick = TICK, H = CFG.H, B = CFG.B,
        markets = (rts = (; rts.c, rts.Vmax, all = rts_all), btc = (; btc.c, btc.Vmax, lot = BTC_LOT, all = btc_all)),
        windows = [rts_windows; btc_windows])
    path = joinpath(@__DIR__, "..", "docs", "data.js")
    write(path * ".tmp", "// Записано export_trace.jl, руками не править\nwindow.DEMO = " * js(data) * ";\n")
    mv(path * ".tmp", path; force = true)
    println("data.js: окон $(length(data.windows)), $(filesize(path) ÷ 1024) КБ")
end

main()
