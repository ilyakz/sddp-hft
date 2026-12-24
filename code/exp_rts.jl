# Опыт на RTS, раздел А плана (ПЛАН_ПРОВЕРКИ.md): повтор прежнего расчёта исправленным кодом и с несколькими зёрнами сценариев.
# Порядок запуска задаёт exp_rts.sh, статистику считает exp_rts.py.
#   ladder W N       сетка лесенок на 48 окнах калибровки 10:00–14:00, часть W из N
#   ladder_select    лучшая лесенка для каждой тройки «объём, комиссия, задержка» -> rts_ladder_selected.csv
#   val W N          настройки модели: пул 10:00–12:00, оценка на 24 окнах 12:00–14:00, 8 зёрен
#   freeze           выбор настройки по правилу плана -> rts_frozen.toml
#   final W N        проверочная часть 14:03–18:43, все настройки только из rts_frozen.toml
#
# Строка результата — одно окно при одном зерне, она пишется на диск сразу. Прерванный этап запускают той же командой,
# готовые строки не пересчитываются, число процессов N можно сменить.
# Проба кода: RTS_TRY=папка — 2 окна, 2 зерна, вывод в папку; этап final тоже идёт по калибровке, проверочная часть не читается.
include("fast_lp.jl")
using Dates, Statistics, TOML

const TRY = haskey(ENV, "RTS_TRY")
const OUT = TRY ? abspath(ENV["RTS_TRY"]) : joinpath(@__DIR__, "..", "results")
const FROZEN = joinpath(OUT, "rts_frozen.toml")

const G_PEN = 50.0              # надбавка к цене за объём глубже известного стакана, пункты
const C_BASE = 3.0              # комиссия за лот на сторону, пункты
const FEES = (0.0, C_BASE)
const WIN_LEN = 300.0           # окно 5 минут: старт без позиции, в конце позиция закрывается
const VMAXES = (1.0, 5.0, 10.0)
const VAL_V = 5.0               # объём, при котором выбирается настройка
const VAL_SEEDS = TRY ? 2 : 8
const FINAL_SEEDS = TRY ? 2 : 20

windows_of(t0, t1) = (w = collect(t0:WIN_LEN:(t1-WIN_LEN)); TRY ? w[1:2] : w)

# ---- Файлы результатов: rts_<этап>_w<процесс>.csv, первая строка — имена столбцов ----

# Готовые строки этапа из файлов всех процессов. Последняя строка без перевода строки оборвана, она отбрасывается.
function read_rows(stage)
    rows = Vector{SubString{String}}[]
    for f in sort(readdir(OUT))
        startswith(f, "rts_$(stage)_w") && endswith(f, ".csv") || continue
        lines = split(read(joinpath(OUT, f), String), '\n')
        append!(rows, split.(lines[2:end-1], ","))
    end
    return rows
end

# Убрать из своего файла оборванную строку
function cut_tail(path)
    isfile(path) || return
    k = something(findlast(==(UInt8('\n')), read(path)), 0)
    open(io -> truncate(io, k), path, "r+")
    return
end

# Посчитать задания процесса w из n. Задание — набор ключевых столбцов, play(задание) — остальные столбцы строки.
# Делится полный список, а не остаток: тогда процессы, запущенные не одновременно, не берут чужих заданий.
function run_jobs(play, stage, header, jobs, w, n)
    path = joinpath(OUT, "rts_$(stage)_w$(w).csv")
    cut_tail(path)
    nkey = length(first(jobs))
    done = Set(join(r[1:nkey], ",") for r in read_rows(stage))
    open(path, "a") do io
        position(seekend(io)) == 0 && println(io, join(header, ","))
        for (i, job) in enumerate(jobs)
            ((i - 1) % n == w - 1 && !(join(job, ",") in done)) || continue
            println(io, join((job..., play(job)...), ","))
            flush(io)
        end
    end
end

# ---- Прогон одного окна ----

# Издержки закрытия: потеря к середине на остатке позиции S. run_window их отдельно не возвращает, но съеденный закрытием
# объём виден как разность последнего снимка окна и стакана после закрытия. Глубже пяти уровней снимка — по шестому.
function close_cost(b::Book, d::RawData, ph, T_end, S)
    S > 1e-9 || return 0.0
    j = min(searchsortedfirst(d.t, T_end), length(d))
    while (ph[j] && d.typ[j] == 2) || !goodrow(d, j)        # с этими снимками run_window стакан не сверяет
        j -= 1
    end
    base = Int(b.C[1])
    eaten(q, p, k) = (l = level(base, p); 1 <= l <= length(q) ? max(d.depth[k, j] - extvol(q[l]), 0.0) : 0.0)
    bids = [eaten(b.bid, d.bb[j] - k * TICK, 2k + 1) for k in 0:4]
    asks = [eaten(b.ask, d.ba[j] + k * TICK, 2k + 2) for k in 0:4]
    x = abs(sum(bids) - S) < abs(sum(asks) - S) ? bids : asks       # с какой стороны закрывались
    half = (d.ba[j] - d.bb[j]) / 2
    return sum(x[k+1] * (half + k * TICK) for k in 0:4) + max(S - sum(x), 0.0) * (half + 5TICK)
end

const ROW = ("pnl", "vol", "S_close", "fills", "edge0", "edge10", "close_cost", "posted", "rejected", "decisions", "post_decisions",
    "quoted", "late", "tau_mean", "tau_p99", "tau_max", "promise")

# edge0 и edge10 — выгода исполнений к середине в момент сделки и через 10 с, пункты × лоты; post_decisions — сколько решений
# подали хотя бы одну заявку; quoted — в скольких периодах в стакане стояла своя заявка; late — решений, не успевших к границе
function play_window(strat, d, ph, T0, dt; V, c, cx = :prop, delay = 1, seed = 1, N = round(Int, WIN_LEN / dt))
    book = Ref{Book}()
    npost = Ref(0)
    function watched(inp)
        book[] = inp.b
        a = strat(inp)
        npost[] += !isempty(a.post)
        return a
    end
    r = run_window(watched, d, ph, T0, N, dt; c, G = G_PEN, Vmax = V, cx, delay, seed)
    s = r.stats
    τ = sort(s.taus)
    return (r.pnl, r.vol, r.S_close, r.fills, r.edge0, r.edge10, close_cost(book[], d, ph, T0 + N * dt, r.S_close),
        s.posted, s.rejected, s.decisions, npost[], s.quoted_periods, s.late, mean(τ), τ[ceil(Int, 0.99 * length(τ))], τ[end], mean(s.notes))
end

# Первый вызов стратегии включает компиляцию Julia; чтобы она не попала во время решения, сначала три периода вхолостую
warmed(strat, d, ph, T0, dt) = (play_window(strat, d, ph, T0, dt; V = VAL_V, c = C_BASE, N = 3); strat)

# ---- Лесенки ----
const LADDER_GRID = [(k = k, off = off, smax = smax, persist = p, dt = dt)
                     for k in (1, 2, 3), off in (0, 1, 2, 3), smax in (1.0, 2.0, 5.0, Inf), p in (true, false), dt in (1.0, 5.0)]
const LADDER_KEY = ("Vmax", "delay", "k", "off", "smax", "persist", "dt", "window")

ladder(V, g) = ladder_strategy(V, g.k, g.off, g.smax * V, g.persist)     # предел позиции smax — в заявках

# Решения лесенки от комиссии не зависят, поэтому сетка считается при c = 0, а прибыль при любой c равна pnl - c·vol.
# Исключение — объём глубже всего стакана: надбавка G уже включает комиссию, а здесь она вычтется ещё раз.
function run_ladder(w, n)
    d = load_calib()
    ph = phantom_mask(d)
    wins = windows_of(T_OPEN, T_CALIB_END)
    warmed(ladder(VAL_V, LADDER_GRID[1]), d, ph, wins[1], 1.0)
    jobs = [(V, delay, g..., m) for V in VMAXES for delay in (0, 1) for g in LADDER_GRID for m in eachindex(wins)]
    run_jobs("ladder", (LADDER_KEY..., "pnl", "vol"), jobs, w, n) do (V, delay, k, off, smax, persist, dt, m)
        play_window(ladder(V, (; k, off, smax, persist)), d, ph, wins[m], dt; V, c = 0.0, delay)[1:2]
    end
end

const SELECTED_COLS = ("Vmax", "c", "delay", "k", "off", "smax", "persist", "dt", "calib_mean", "calib_se", "calib_vol")

function ladder_select()
    res = Dict{String,Vector{NTuple{2,Float64}}}()
    for r in read_rows("ladder")
        push!(get!(res, join(r[1:7], ","), NTuple{2,Float64}[]), (parse(Float64, r[9]), parse(Float64, r[10])))
    end
    nwin = length(windows_of(T_OPEN, T_CALIB_END))
    path = joinpath(OUT, "rts_ladder_selected.csv")
    open(path, "w") do io
        println(io, join(SELECTED_COLS, ","))
        for V in VMAXES, c in FEES, delay in (0, 1)
            table = map(vec(LADDER_GRID)) do g
                xs = get(res, join((V, delay, g...), ","), NTuple{2,Float64}[])
                length(xs) == nwin || error("лесенка $((V, delay, g...)): окон $(length(xs)) из $nwin, сначала закончите этап ladder")
                net = [p - c * q for (p, q) in xs]
                (; g, mean = mean(net), se = std(net) / sqrt(nwin), vol = mean(last.(xs)))
            end
            best = argmax(t -> t.mean, table)           # при равенстве — первая в сетке
            println(io, join((V, c, delay, best.g..., round.((best.mean, best.se, best.vol); digits = 3)...), ","))
        end
    end
    print(read(path, String))
end

# ---- Настройки модели ----

# Те же 26 настроек, что в прежнем плане, и под теми же номерами. Номера 17, 18, 19 повторяли 9, 3, 16 и отличались только
# решателем: быстрая сборка решает ту же LP, поэтому здесь их нет.
conf(id, dt, H, B, persist; conditional = true, allow_mo = false) = (; id, dt, H, B, persist, conditional, allow_mo)
const VAL_CFGS = [
    conf(1, 2.0, 2, 5, true), conf(2, 2.0, 2, 5, false),
    conf(3, 2.0, 2, 8, true), conf(4, 2.0, 2, 8, false),
    conf(5, 2.0, 3, 3, true), conf(6, 2.0, 3, 3, false),
    conf(7, 5.0, 2, 5, true), conf(8, 5.0, 2, 5, false),
    conf(9, 5.0, 2, 8, true), conf(10, 5.0, 2, 8, false),
    conf(11, 5.0, 3, 3, true), conf(12, 5.0, 3, 3, false),
    conf(13, 1.0, 2, 5, true), conf(14, 1.0, 3, 3, true),
    conf(15, 5.0, 2, 3, true), conf(16, 5.0, 2, 12, true),
    conf(20, 10.0, 2, 12, true), conf(21, 10.0, 2, 20, true),
    conf(22, 5.0, 3, 4, true), conf(23, 5.0, 3, 5, true),
    conf(24, 5.0, 2, 12, false),
    conf(25, 5.0, 2, 12, true; conditional = false),
    conf(26, 5.0, 2, 12, true; allow_mo = true)
]
const OLD_ID = 24               # прежняя замороженная настройка
const VAL_KEY = ("cfg", "seed", "window")

model(pool, v; V, c, cx = :prop) =
    fast_strategy(pool, SDDPCfg(; v.H, v.B, v.persist, v.conditional, v.allow_mo, cx); c, G = G_PEN, Vmax = V)

# Зерно сценариев. Числа не совпадают с зёрнами прежнего расчёта (1000 + окно и 500000·повтор + окно): те результаты уже известны.
scenario_seed(stage, z, m) = stage * 1_000_000 + 1000z + m

function run_val(w, n)
    d = load_calib()
    ph = phantom_mask(d)
    wins = windows_of(T_FIT_END, T_CALIB_END)
    pools = Dict(dt => FlowPool(d, T_OPEN, T_FIT_END, dt) for dt in unique(v.dt for v in VAL_CFGS))
    confs = Dict(v.id => v for v in VAL_CFGS)
    strats = Dict(v.id => warmed(model(pools[v.dt], v; V = VAL_V, c = C_BASE), d, ph, wins[1], v.dt) for v in VAL_CFGS)
    jobs = [(v.id, z, m) for v in VAL_CFGS for z in 1:VAL_SEEDS for m in eachindex(wins)]
    run_jobs("val", (VAL_KEY..., ROW...), jobs, w, n) do (id, z, m)
        play_window(strats[id], d, ph, wins[m], confs[id].dt; V = VAL_V, c = C_BASE, seed = scenario_seed(3, z, m))
    end
end

# Число или логическое значение из CSV; бесконечность в TOML пишется строчными буквами
toml_value(x) = TOML.parse("x = " * lowercase(x))["x"]

# ---- Заморозка: правило плана — наибольшая средняя прибыль среди настроек, где опоздало не больше 1% решений ----
function freeze()
    isfile(FROZEN) && error("настройки уже заморожены: $FROZEN")
    isempty(read_rows("final")) || error("проверочная часть уже считалась, выбирать настройку заново нельзя")
    nwin = length(windows_of(T_FIT_END, T_CALIB_END))
    rows = read_rows("val")
    col(name) = length(VAL_KEY) + findfirst(==(name), ROW)
    table = map(VAL_CFGS) do v
        rs = [r for r in rows if parse(Int, r[1]) == v.id]
        length(rs) == nwin * VAL_SEEDS || error("настройка $(v.id): строк $(length(rs)) из $(nwin * VAL_SEEDS), сначала закончите этап val")
        get(name) = [parse(Float64, r[col(name)]) for r in rs]
        window = [parse(Int, r[3]) for r in rs]
        pnl = [mean(get("pnl")[window.==m]) for m in 1:nwin]        # среднее по зёрнам для каждого окна
        (; v, mean = mean(pnl), se = std(pnl) / sqrt(nwin), late = sum(get("late")) / sum(get("decisions")))
    end
    best = argmax(t -> t.mean, filter(t -> t.late <= 0.01, table))
    dict(t) = Dict{String,Any}([string(k) => x for (k, x) in pairs(t.v)]..., "val_mean" => t.mean, "val_se" => t.se, "val_late" => t.late)
    sel = readlines(joinpath(OUT, "rts_ladder_selected.csv"))
    names = split(sel[1], ",")
    f = Dict{String,Any}(
        "frozen_at" => string(now()),
        "rule" => "наибольшая средняя прибыль при доле опоздавших решений не больше 0,01",
        "final_part" => TRY ? "ПРОБА НА КАЛИБРОВКЕ, проверочная часть не читалась" : "ПРОВЕРОЧНАЯ ЧАСТЬ 14:03–18:43",
        "final_seeds" => FINAL_SEEDS, "final_windows" => length(test_windows()),
        "main" => dict(best), "old" => dict(only(t for t in table if t.v.id == OLD_ID)),
        "ladder" => [Dict(k => toml_value(x) for (k, x) in zip(names, split(line, ","))) for line in sel[2:end]])
    open(io -> TOML.print(io, f; sorted = true), FROZEN, "w")
    print(read(FROZEN, String))
end

# ---- Проверочная часть ----
const FINAL_KEY = ("strategy", "Vmax", "c", "cx", "seed", "window")
# Первым считается главный запуск плана: Vmax = 5, комиссия 3, отмены пропорционально
const FINAL_RUNS = sort([(V, c, cx) for V in VMAXES for c in FEES for cx in (:prop, :back)]; by = r -> r != (5.0, C_BASE, :prop))

test_windows() = TRY ? windows_of(T_FIT_END, T_CALIB_END) : windows_of(T_TEST_START, T_CLOSE)

# Стратегии: cfg<номер> — модель; ladder1 и ladder0 — подобранные лесенки с задержкой в период и без неё;
# touch — одна заявка у лучшей цены без подбора: живёт, период 1 с, предел позиции 5 заявок, без задержки
function run_final(w, n)
    isfile(FROZEN) || error("нет $FROZEN: проверочная часть считается только после этапа freeze")
    fz = TOML.parsefile(FROZEN)
    confs = Dict("cfg$(f["id"])" => conf(f["id"], f["dt"], f["H"], f["B"], f["persist"]; conditional = f["conditional"], allow_mo = f["allow_mo"])
                 for f in (fz["old"], fz["main"]))
    ladders = Dict((f["Vmax"], f["c"], f["delay"]) => (; k = f["k"], off = f["off"], smax = f["smax"], persist = f["persist"], dt = f["dt"])
                   for f in fz["ladder"])
    touch = (k = 1, off = 0, smax = 5.0, persist = true, dt = 1.0)

    calib = load_calib()
    phc = phantom_mask(calib)
    t_pool = TRY ? T_FIT_END : T_CALIB_END
    pools = Dict(dt => FlowPool(calib, T_OPEN, t_pool, dt) for dt in unique(v.dt for v in values(confs)))
    strats = Dict((name, run) => model(pools[v.dt], v; V = run[1], c = run[2], cx = run[3]) for (name, v) in confs for run in FINAL_RUNS)
    for (name, v) in confs
        warmed(strats[name, FINAL_RUNS[1]], calib, phc, T_FIT_END, v.dt)
    end
    warmed(ladder(VAL_V, touch), calib, phc, T_FIT_END, touch.dt)

    d = TRY ? calib : load_test()
    calib = nothing
    ph = phantom_mask(d)
    wins = test_windows()
    names = unique(["cfg$(fz["main"]["id"])", "cfg$(fz["old"]["id"])", "ladder1", "ladder0", "touch"])
    seeds(name) = haskey(confs, name) ? FINAL_SEEDS : 1            # у лесенок случайности нет
    jobs = [(name, run..., z, m) for run in FINAL_RUNS for name in names for z in 1:seeds(name) for m in eachindex(wins)]
    run_jobs("final", (FINAL_KEY..., ROW...), jobs, w, n) do (name, V, c, cx, z, m)
        if haskey(confs, name)
            play_window(strats[name, (V, c, cx)], d, ph, wins[m], confs[name].dt; V, c, cx, seed = scenario_seed(4, z, m))
        else
            delay = name == "ladder1" ? 1 : 0
            g = name == "touch" ? touch : ladders[V, c, delay]
            play_window(ladder(V, g), d, ph, wins[m], g.dt; V, c, cx, delay)
        end
    end
end

function main(args)
    mode = args[1]
    part() = (parse(Int, args[2]), parse(Int, args[3]))
    mode == "ladder" ? run_ladder(part()...) :
    mode == "ladder_select" ? ladder_select() :
    mode == "val" ? run_val(part()...) :
    mode == "freeze" ? freeze() :
    mode == "final" ? run_final(part()...) : error("неизвестный этап $mode")
end

if abspath(PROGRAM_FILE) == @__FILE__
    main(ARGS)
end
