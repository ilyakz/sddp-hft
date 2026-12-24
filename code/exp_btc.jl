# Независимая проверка модели на BTC (раздел В плана проверки). Порядок запуска задаёт exp_btc.sh, статистику считает exp_btc.py.
#   ladder W N             сетка лесенок на всех окнах 21 октября, часть W из N
#   ladder_select          выбор лесенок -> results/btc_ladder_selected.csv
#   dev W N K              отладка: все прогоны проверки на K окнах 21 октября; пул — без самого окна и двух соседних
#   final W N --holdout    проверочный день 22 октября; без --holdout не запускается
#
# Единицы: цена — доллары × 20 (шаг 0,5 доллара = 10), лот — 100 долларов, прибыль — единицы цены × лоты.
# Все прогоны идут с нулевой комиссией в симуляторе. Решения стратегий от неё не зависят, а прибыль линейна:
#   pnl = pnl0 - c_m·fills - c_t·S_close,   fills — пассивный объём, S_close — объём закрытия в конце окна,
# поэтому любой тариф и безубыточная доплата за пассивную сделку считаются потом по тем же строкам.
include("fast_lp.jl")
include("btc_data.jl")
include("pools.jl")
using Statistics

const RES = get(ENV, "BTC_RES", joinpath(@__DIR__, "..", "results"))      # BTC_RES — другая папка для пробных запусков
const WIN_LEN = 300.0
const VMAX = 25.0               # лотов на цену: одна медианная сделка
const G_PEN = 50.0              # надбавка за закрытие сверх глубины стакана: 5 шагов цены, как в RTS
const DT = 5.0
# Замороженная настройка RTS (results/rts_frozen.toml, old). На BTC не подбирается, меняется только B в гипотезе В4.
cfg_of(B, cx) = SDDPCfg(H = 2, B = B, persist = false, conditional = true, allow_mo = false, cx = cx)

# Комиссии в долях цены: (пассивная, рыночная). «typ» — типичный тариф того времени, источник не найден: разведочный расчёт.
const TARIFFS = (zero = (0.0, 0.0), typ = (-0.00025, 0.00075))

const LADDER_GRID = [(k = k, off = off, smax = smax, persist = p, dt = dt)      # та же сетка, что на RTS
                     for k in (1, 2, 3), off in (0, 1, 2, 3), smax in (1.0, 2.0, 5.0, Inf), p in (true, false), dt in (1.0, 5.0)]

# ---- Окна ----

# Номера окон по 5 минут от полуночи, которые запись дня покрывает целиком (с точностью до 5 с у краёв). Окно без единой строки
# (перерыв записи) не годится: торговать в нём не с чем, и run_window его не считает.
win_start(m) = (m - 1) * WIN_LEN
day_windows(d) = [m for m in 1:288 if d.t[1] <= win_start(m) + 5 && d.t[end] >= win_start(m) + WIN_LEN - 5 &&
                                      !isempty(rows_between(d, win_start(m), win_start(m) + WIN_LEN))]

# ---- Один прогон окна ----

const COLS = ("strat", "B", "cx", "tariff", "seed", "win", "T0", "mid", "pnl", "fills", "S_close", "vol", "edge0", "edge10",
    "asked", "decisions", "late", "posted", "rejected", "tau_mean", "tau_max", "promise", "deep")

# Стратегия с наблюдением: сколько решений содержат заявки и каким остался стакан. Стакан в StratInput — тот самый, на котором
# run_window закрывает позицию, поэтому пустая сторона после прогона означает закрытие сверх известной глубины.
mutable struct Probe
    asked::Int
    book::Union{Nothing,Book}
end
function watched(strategy, pr::Probe)
    return function (inp)
        pr.book = inp.b
        a = strategy(inp)
        pr.asked += !isempty(a.post)
        return a
    end
end
side_empty(b::Book) = all(q -> extvol(q) <= 1e-9, b.bid) || all(q -> extvol(q) <= 1e-9, b.ask)

function mid_at(d::RawData, T0)
    i = searchsortedfirst(d.t, T0)
    return (d.bb[i] + d.ba[i]) / 2
end

function run_one(strategy, d, ph, m, dt, delay, cx, seed)
    T0 = win_start(m)
    pr = Probe(0, nothing)
    r = run_window(watched(strategy, pr), d, ph, T0, round(Int, WIN_LEN / dt), dt; c = 0.0, G = G_PEN, cx, delay, Vmax = VMAX, seed)
    s = r.stats
    return (T0, mid_at(d, T0), r.pnl, r.fills, r.S_close, r.vol, r.edge0, r.edge10, pr.asked, s.decisions, s.late, s.posted, s.rejected,
        mean(s.taus), maximum(s.taus), mean(s.notes), Int(side_empty(pr.book)))
end

# Модель. Комиссия в LP — доля от текущей цены; надбавка G по определению включает комиссию закрытия.
function model_strategy(pool, B, cx, tariff)
    cfg = cfg_of(B, cx)
    c_m, c_t = TARIFFS[tariff]
    return function (inp)
        bb, ba, _, _ = top_state(inp.b)
        mid = bb > 0 && ba <= length(inp.b.C) ? (inp.b.C[bb] + inp.b.C[ba]) / 2 : 0.0
        return fast_action(inp, pool, cfg; c = c_m * mid, G = G_PEN + c_t * mid, Vmax = VMAX, c_close = c_t * mid)
    end
end

ladder_of(g) = ladder_strategy(VMAX, g.k, g.off, g.smax * VMAX, g.persist)

# ---- Список прогонов ----

run_id(strat, B, cx, tariff, seed) = (; strat, B, cx, tariff, seed)
const MODEL_RUNS = [
    [run_id("model", 12, :prop, :zero, s) for s in 1:10];                       # главный расчёт
    [run_id("model", 12, :back, :zero, s) for s in 1:10];
    [run_id("model", B, :prop, :zero, s) for B in (3, 5, 8) for s in 1:10];     # гипотеза В4; при B = 24 и 50 зёрен меньше: долго
    [run_id("model", 24, :prop, :zero, s) for s in 1:2];
    run_id("model", 50, :prop, :zero, 1);
    [run_id("model", 12, :prop, :typ, s) for s in 1:3]                          # разведочный: типичный тариф
]
# Лесенки, выбранные на 21 октября (задержка 0 и 1, два тарифа), котировка у лучшей цены без подбора и отказ от торговли
const LADDER_RUNS = [
    [run_id("ladder$delay", 0, cx, t, 0) for delay in (0, 1) for t in (:zero, :typ) for cx in (:prop, :back)];
    [run_id("touch", 0, cx, :zero, 0) for cx in (:prop, :back)];
    run_id("none", 0, :prop, :zero, 0)
]

function run_job(run, m, d, ph, pool, ladders)
    if run.strat == "model"
        return run_one(model_strategy(pool, run.B, run.cx, run.tariff), d, ph, m, DT, 1, run.cx, 500_000 * run.seed + m)
    elseif run.strat == "none"
        return run_one(no_trade, d, ph, m, DT, 0, run.cx, 1)
    elseif run.strat == "touch"         # одна лучшая цена, заявка живёт, период 1 с, предел позиции 5 заявок — как на RTS
        return run_one(ladder_strategy(VMAX, 1, 0, 5VMAX, true), d, ph, m, 1.0, 0, run.cx, 1)
    end
    delay = parse(Int, run.strat[end])
    g = ladders[(run.tariff, delay)]
    return run_one(ladder_of(g), d, ph, m, g.dt, delay, run.cx, 1)
end

# ---- Файлы ----

show_num(x::AbstractFloat) = string(round(x; digits = 6))
show_num(x) = string(x)
csv_line(run, m, row) = join((values(run)..., m, show_num.(row)...), ",")
job_key(p) = join(p[1:6], ",")

# Возобновление после остановки: оборванная строка своего файла отбрасывается, готовые прогоны собираются по файлам всех процессов.
# Свой файл заменяется целиком (mv): остальные процессы читают его в это же время и не должны увидеть неполным.
function done_jobs(prefix, path)
    good(l) = (p = split(l, ","); length(p) == length(COLS) && tryparse(Int, p[end]) !== nothing)
    keep = isfile(path) ? filter(good, readlines(path)) : String[]
    open(path * ".tmp", "w") do io
        println(io, join(COLS, ","))
        foreach(l -> println(io, l), keep)
    end
    mv(path * ".tmp", path; force = true)
    done = Set{String}()
    for f in readdir(RES; join = true)
        startswith(basename(f), prefix * "_w") && endswith(f, ".csv") || continue
        union!(done, job_key(split(l, ",")) for l in eachline(f) if good(l))
    end
    return done
end

# Полный список прогонов и число окон: по нему exp_btc.py узнаёт, что этап досчитан
function write_runs(prefix, runs, wins)
    open(joinpath(RES, "$(prefix)_runs.csv"), "w") do io
        println(io, "strat,B,cx,tariff,seed,windows")
        foreach(run -> println(io, join((values(run)..., length(wins)), ",")), runs)
    end
end

# Все прогоны на всех окнах, порядок общий для всех процессов; pool_of(m) — пул сценариев для окна m
function run_jobs(prefix, wins, w, n, d, ph, pool_of)
    runs = [MODEL_RUNS; LADDER_RUNS]
    w == 1 && write_runs(prefix, runs, wins)
    jobs = [(run, m) for run in runs for m in wins]
    path = joinpath(RES, "$(prefix)_w$w.csv")
    done = done_jobs(prefix, path)
    ladders = read_selected()
    open(path, "a") do io
        for (j, (run, m)) in enumerate(jobs)
            (j - 1) % n == w - 1 || continue
            join((values(run)..., m), ",") in done && continue
            row = run_job(run, m, d, ph, run.strat == "model" ? pool_of(m) : nothing, ladders)
            println(io, csv_line(run, m, row))
            flush(io)
        end
    end
    println("$prefix, процесс $w из $n: готово, память до $(round(Int, Sys.maxrss() / 2^20)) МБ")
end

# Первый расчёт в процессе включает компиляцию Julia, поэтому делается до замера времени решений
warmup(pool, d, ph) = for tariff in keys(TARIFFS)
    run_window(watched(model_strategy(pool, 3, :prop, tariff), Probe(0, nothing)), d, ph, 36000.0, 4, DT; c = 0.0, G = G_PEN, Vmax = VMAX, delay = 0)
end

# ---- 21 октября: лесенки ----

const LADDER_COLS = ("delay", "k", "off", "smax", "persist", "dt", "win", "mid", "pnl", "fills", "S_close", "deep")

function run_ladders(w, n)
    d = load_btc(BTC_TRAIN)
    ph = phantom_mask(d)
    wins = day_windows(d)
    jobs = [(delay, g) for delay in (0, 1) for g in vec(LADDER_GRID)]
    open(joinpath(RES, "btc_ladder_w$w.csv"), "w") do io
        println(io, join(LADDER_COLS, ","))
        for (j, (delay, g)) in enumerate(jobs), m in wins
            (j - 1) % n == w - 1 || continue
            _, mid, pnl, fills, S = (r = run_one(ladder_of(g), d, ph, m, g.dt, delay, :prop, 1))
            println(io, join((delay, values(g)..., m, show_num.((mid, pnl, fills, S, r[end]))...), ","))
        end
    end
    println("лесенки, процесс $w из $n: готово, память до $(round(Int, Sys.maxrss() / 2^20)) МБ")
end

# Правило из плана: наибольшая средняя прибыль на 21 октября, отдельно для каждого тарифа и задержки.
# main = 1 — соперник модели в гипотезе В2: лучшая при нулевой комиссии из обеих задержек.
function ladder_select()
    agg = Dict{Tuple,Vector{Vector{Float64}}}()
    for f in readdir(RES; join = true)
        occursin(r"^btc_ladder_w\d+\.csv$", basename(f)) || continue
        for l in Iterators.drop(eachline(f), 1)
            p = split(l, ",")
            key = (parse(Int, p[1]), (k = parse(Int, p[2]), off = parse(Int, p[3]), smax = parse(Float64, p[4]), persist = parse(Bool, p[5]), dt = parse(Float64, p[6])))
            push!(get!(agg, key, Vector{Float64}[]), parse.(Float64, p[7:end]))
        end
    end
    nwin = maximum(length, values(agg))
    length(agg) == 2length(LADDER_GRID) && all(x -> length(unique(first.(x))) == length(x) == nwin, values(agg)) ||
        error("сетка лесенок посчитана не полностью или с повторами")
    # Строка окна: номер, середина, прибыль, пассивный объём, объём закрытия, закрытие сверх глубины
    net(x, (c_m, c_t)) = [r[3] - c_m * r[2] * r[4] - c_t * r[2] * r[5] for r in x]
    out = []
    for tariff in keys(TARIFFS), delay in (0, 1)
        cand = [(mean(net(agg[(delay, g)], TARIFFS[tariff])), (delay, g)) for g in vec(LADDER_GRID)]     # при равенстве — первая по сетке
        m, key = argmax(first, cand)
        x = agg[key]
        push!(out, (tariff, delay, key[2], m, std(net(x, TARIFFS[tariff])) / sqrt(nwin), mean(r[4] for r in x), mean(r[5] for r in x)))
    end
    main = argmax(r -> r[4], filter(r -> r[1] == :zero, out))
    open(joinpath(RES, "btc_ladder_selected.csv"), "w") do io
        println(io, "tariff,delay,k,off,smax,persist,dt,main,train_mean,train_se,train_fills,train_close,n_windows")
        for r in out
            println(io, join((r[1], r[2], values(r[3])..., Int(r === main), show_num.(r[4:7])..., nwin), ","))
        end
    end
    print(read(joinpath(RES, "btc_ladder_selected.csv"), String))
    deep = sum(r[6] for x in values(agg) for r in x)
    closed = sum(r[5] > 0 for x in values(agg) for r in x)
    println("закрытие сверх глубины стакана: $(Int(deep)) окон из $closed с закрытием позиции")
end

function read_selected()
    path = joinpath(RES, "btc_ladder_selected.csv")
    isfile(path) || error("сначала ladder и ladder_select")
    out = Dict{Tuple{Symbol,Int},NamedTuple}()
    for l in Iterators.drop(eachline(path), 1)
        p = split(l, ",")
        out[(Symbol(p[1]), parse(Int, p[2]))] =
            (k = parse(Int, p[3]), off = parse(Int, p[4]), smax = parse(Float64, p[5]), persist = parse(Bool, p[6]), dt = parse(Float64, p[7]))
    end
    return out
end

# ---- Прогоны модели ----

# Отладка на обучающем дне: окна равномерно по дню. Выводов о прибыли по ней не делать, настройки не менять.
function run_dev(w, n, K)
    d = load_btc(BTC_TRAIN)
    ph = phantom_mask(d)
    warmup(full_day_pool(d, DT), d, ph)
    wins = day_windows(d)
    sel = wins[unique(round.(Int, range(1, length(wins); length = K + 2)[2:end-1]))]
    pools = Dict{Int,FlowPool}()
    pool_of(m) = get!(() -> full_day_pool(d, DT; exclude = [(win_start(m) - WIN_LEN, win_start(m) + 2WIN_LEN)]), pools, m)
    run_jobs("btc_dev", sel, w, n, d, ph, pool_of)
end

# Все прогоны на всех окнах дня day; пул — весь день 21 октября. Главный расчёт идёт первым.
function run_day(day, prefix, w, n)
    train = load_btc(BTC_TRAIN)
    pool = full_day_pool(train, DT)
    warmup(pool, train, phantom_mask(train))
    train = nothing
    d = load_btc(day)
    run_jobs(prefix, day_windows(d), w, n, d, phantom_mask(d), _ -> pool)
end

function main(args)
    mode = args[1]
    int(k) = parse(Int, args[k])
    if mode == "ladder"
        run_ladders(int(2), int(3))
    elseif mode == "ladder_select"
        ladder_select()
    elseif mode == "dev"
        run_dev(int(2), int(3), int(4))
    elseif mode == "final"
        "--holdout" in args || error("22 октября — проверочный день, он читается один раз. Для запуска нужен аргумент --holdout")
        isfile(joinpath(RES, "btc_final_opened.txt")) || error("запускайте через exp_btc.sh: он записывает, каким кодом открыт проверочный день")
        run_day(BTC_TEST, "btc_final", int(2), int(3))
    else
        error("неизвестный режим $mode")
    end
end

abspath(PROGRAM_FILE) == @__FILE__() && main(ARGS)
