# Сводка результатов: читает готовые results/paths/*/*.csv и пишет таблицы.
# Отсутствующие задачи называются явно, частичных файлов быть не может: запись атомарная.
# Запуск: ../code/jl.sh analyze.jl > results/analysis.out

include("data.jl")
include("backtest.jl")
using Printf, Statistics, Random, LinearAlgebra

const PATHS = joinpath(@__DIR__, "results", "paths")
const B = 5000
const BLOCK = 4
const LABEL = (mean_ann = "Доходность, %/год", vol_ann = "Волатильность, %/год", sharpe = "Шарп (деньги = 0)",
    mdd = "Макс. просадка, %", avar10 = "AV@R 10%, %/нед", turnover_ann = "Оборот, долей/год", cost_ann = "Комиссии, %/год")
const SCALE = (mean_ann = 100, vol_ann = 100, sharpe = 1, mdd = 100, avar10 = 100, turnover_ann = 1, cost_ann = 100)

load_set(set) = begin
    dir = joinpath(PATHS, set)
    Dict(replace(f, ".csv" => "") => read_path_csv(joinpath(dir, f))
         for f in readdir(dir) if endswith(f, ".csv") && !endswith(f, ".train.csv"))
end

# Те же индексы бутстрапа для всех стратегий одного периода
boot(paths, names; B = B, b = BLOCK) = bootstrap_paths(Dict(n => paths[n] for n in names); B, b)

pct(x, s) = @sprintf("%.2f", s * x)
function cell(point, v, s)
    lo, hi = ci(v)
    return @sprintf("%.2f [%.2f; %.2f]", s * point, s * lo, s * hi)
end

function table_metrics(paths, names; title)
    out, ms = boot(paths, names)
    println("\n### ", title, "\n")
    println("| Показатель | ", join(names, " | "), " |")
    println("|---|", repeat("---|", length(names)))
    for (j, m) in enumerate(ms)
        pts = [metrics_point(paths[n])[m] for n in names]
        cells = [cell(pts[i], out[names[i]][:, j], SCALE[m]) for i in eachindex(names)]
        println("| ", LABEL[m], " | ", join(cells, " | "), " |")
    end
    return out, ms
end

function table_diff(paths, base, others; title)
    names = vcat(base, others)
    out, ms = boot(paths, names)
    println("\n### ", title, "\n")
    println("Разница «", base, " минус другая», в скобках 95% интервал парного блочного бутстрапа.\n")
    println("| Показатель | ", join(others, " | "), " |")
    println("|---|", repeat("---|", length(others)))
    pb = metrics_point(paths[base])
    for (j, m) in enumerate(ms)
        cells = String[]
        for o in others
            d = out[base][:, j] .- out[o][:, j]
            push!(cells, cell(pb[m] - metrics_point(paths[o])[m], d, SCALE[m]))
        end
        println("| ", LABEL[m], " | ", join(cells, " | "), " |")
    end
    return out, ms
end

function holdings(p::Path)
    w = p.weights
    risky = w[:, 1:end-1]
    eff = [sum(abs2, risky[k, :]) > 0 ? sum(risky[k, :])^2 / sum(abs2, risky[k, :]) : 0.0 for k in axes(w, 1)]
    return (cash = mean(w[:, end]), eff = mean(eff), maxw = mean(maximum(risky, dims = 2)))
end

function table_variants(paths, names, refs; title)
    allnames = unique(vcat(names, refs))
    out, ms = boot(paths, allnames)
    js = findfirst(==(:sharpe), ms)
    println("\n### ", title, "\n")
    println("| Стратегия | Доход % | Вол. % | Шарп | Просадка % | AV@R10 %/нед | Оборот | Комиссии % | Деньги | Эфф.число | ",
        join(["ΔШарп к " * r for r in refs], " | "), " |")
    println("|---|---|---|---|---|---|---|---|---|---|", repeat("---|", length(refs)))
    for n in names
        p = metrics_point(paths[n])
        h = holdings(paths[n])
        ds = [cell(p.sharpe - metrics_point(paths[r]).sharpe, out[n][:, js] .- out[r][:, js], 1) for r in refs]
        @printf("| %s | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %s |\n", n, 100p.mean_ann, 100p.vol_ann, p.sharpe,
            100p.mdd, 100p.avar10, p.turnover_ann, 100p.cost_ann, h.cash, h.eff, join(ds, " | "))
    end
end

"""
Проверка на перебор вариантов (reality check Уайта): насколько велик лучший из вариантов,
если у всех истинная разница нулевая. Распределение центрируется наблюдаемыми разницами.
"""
function reality_check(paths, family, ref; metric = :sharpe)
    names = vcat(family, ref)
    out, ms = boot(paths, names)
    j = findfirst(==(metric), ms)
    obs = [metrics_point(paths[v])[metric] - metrics_point(paths[ref])[metric] for v in family]
    D = hcat([out[v][:, j] .- out[ref][:, j] for v in family]...)
    centered = maximum(D .- reshape(obs, 1, :), dims = 2)
    p = mean(centered .>= maximum(obs))
    best = family[argmax(obs)]
    @printf("| %s | %s | %.2f | %.3f |\n", ref, best, maximum(obs), p)
end

function subperiod(p::Path, idx)
    Path(p.tickers, p.dates, p.r[idx], p.cost[idx], p.traded[idx], p.weights[idx, :])
end

"""
Вклад акции в среднюю недельную доходность: доля в начале периода × доходность акции за период.
Сумма по акциям совпадает с доходностью до комиссий с точностью до первого входа.
"""
function asset_contribution(p::Path, mkt::Market)
    row = [findfirst(==(d), mkt.dates) for d in p.dates]
    cols = [findfirst(==(t), mkt.tickers) for t in p.tickers]
    n = length(cols)
    avg = vec(mean(p.weights[:, 1:n], dims = 1))
    contrib = zeros(n)
    for k in eachindex(p.r), i in 1:n
        contrib[i] += p.weights[k, i] * (mkt.P[row[k+1], cols[i]] / mkt.P[row[k], cols[i]] - 1)
    end
    return avg, 52 .* contrib ./ length(p.r)
end

function market_beta(p::Path, mkt::Market)
    # недельная доходность ^GSPC на тех же датах; индекс ценовой, поэтому альфа завышена на дивиденды
    idx = [findfirst(==(d), mkt.dates) for d in p.dates]
    m = mkt.gspc[idx[2:end]] ./ mkt.gspc[idx[1:end-1]] .- 1
    b = cov(p.r, m) / var(m)
    a = 52 * (mean(p.r) - b * mean(m))
    return b, a, cor(p.r, m)
end

function main()
    mkt = load_market()
    paths = load_set("main")
    wanted = ["BH", "EW4", "EW1", "MV4", "MY_l10", "SDDP_l10"]
    missing_main = setdiff(wanted, keys(paths))
    isempty(missing_main) || println("НЕ ХВАТАЕТ главных результатов: ", missing_main)
    sets_ok = isempty(missing_main)
    println("# Сводка проверки вне выборки\n")
    println("Период: ", paths["EW4"].dates[1], " — ", paths["EW4"].dates[end], ", недель: ", length(paths["EW4"].r))
    println("Набор main: ", join(paths["EW4"].tickers, " "))
    println("Бутстрап: круговой блочный, блок $BLOCK недели, $B выборок, индексы общие для всех стратегий.")
    sets_ok || return

    table_metrics(paths, wanted; title = "Главная таблица: 95% интервал блочного бутстрапа")
    table_diff(paths, "SDDP_l10", ["BH", "EW4", "EW1", "MV4", "MY_l10"]; title = "SDDP (λ=0,1, β=0,1) против остальных")
    table_diff(paths, "MY_l10", ["BH", "EW4", "EW1", "MV4"]; title = "Близорукая LP (λ=0,1, β=0,1) против простых стратегий")
    table_diff(paths, "SDDP_l10_eq", ["BH", "EW4", "EW1", "MV4", "MY_l10_eq"]; title = "SDDP с равными средними (только риск) против остальных")
    if haskey(paths, "MOM2")
        table_diff(paths, "SDDP_l10", ["MOM2"]; title = "SDDP против импульса: две лучшие акции за окно (добавлено после просмотра результатов)")
    end

    println("\n### Доходность до комиссий, комиссии, позиции и рыночная бета\n")
    println("| Стратегия | До комиссий %/год | Комиссии %/год | После комиссий %/год | Оборот | Деньги | Эфф.число | Макс.доля | β к ^GSPC | α %/год |")
    println("|---|---|---|---|---|---|---|---|---|---|")
    for n in wanted
        p = paths[n]
        m = metrics_point(p)
        h = holdings(p)
        b, a, _ = market_beta(p, mkt)
        @printf("| %s | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f |\n", n, 100(m.mean_ann + m.cost_ann), 100m.cost_ann, 100m.mean_ann, m.turnover_ann,
            h.cash, h.eff, h.maxw, b, 100a)
    end

    println("\n### Откуда доходность: средняя доля и вклад каждой акции, %/год\n")
    show_names = filter(n -> haskey(paths, n), ["EW4", "MV4", "MY_l10", "SDDP_l10", "SDDP_l10_eq", "SDDP_l00"])
    println("| Акция | ", join(["доля " * n * " | вклад " * n for n in show_names], " | "), " |")
    println("|---|", repeat("---|", 2 * length(show_names)))
    parts = Dict(n => asset_contribution(paths[n], mkt) for n in show_names)
    for (i, t) in enumerate(paths["EW4"].tickers)
        cells = [@sprintf("%.2f | %.2f", parts[n][1][i], 100 * parts[n][2][i]) for n in show_names]
        println("| ", t, " | ", join(cells, " | "), " |")
    end
    println("| Итого вклад | ", join([@sprintf(" | %.2f", 100 * sum(parts[n][2])) for n in show_names], " | "), " |")
    # Доля главной акции в доходе по каждой неделе не считается: достаточно средних за период

    println("\n### Что даёт каждый элемент модели\n")
    println("Разница главной конфигурации и конфигурации без этого элемента, 95% интервал.\n")
    println("| Сравнение | Смысл | ΔДоход %/год | ΔВол. %/год | ΔШарп | ΔПросадка % | ΔAV@R10 %/нед | ΔОборот |")
    println("|---|---|---|---|---|---|---|---|")
    for (a, o, meaning) in (("SDDP_l10", "MY_l10", "многошаговость: T=12 против T=1"), ("SDDP_l10", "SDDP_l10_T4", "горизонт: T=12 против T=4"),
        ("SDDP_l10", "SDDP_l10_c0", "учёт комиссии при обучении"), ("SDDP_l10", "SDDP_l00", "AV@R: λ=0,1 против λ=0"),
        ("SDDP_l10", "SDDP_l10_eq", "оценки средних: как есть против равных"), ("SDDP_l10", "SDDP_l10_pol0", "дообучение на новой точке"),
        ("SDDP_l10", "SDDP_l10_m4", "сделки раз в неделю против раза в 4 недели"), ("SDDP_l10_markov", "SDDP_l10", "марковский режим против независимых этапов"))
        (haskey(paths, a) && haskey(paths, o)) || (println("| ", a, " − ", o, " | ", meaning, " | ещё нет | | | | | |"); continue)
        out, ms = boot(paths, [a, o])
        pa, po = metrics_point(paths[a]), metrics_point(paths[o])
        cells = String[]
        for m in (:mean_ann, :vol_ann, :sharpe, :mdd, :avar10, :turnover_ann)
            j = findfirst(==(m), ms)
            push!(cells, cell(pa[m] - po[m], out[a][:, j] .- out[o][:, j], SCALE[m]))
        end
        println("| ", a, " − ", o, " | ", meaning, " | ", join(cells, " | "), " |")
    end

    family_sd = filter(n -> startswith(n, "SDDP") && !occursin("lag0", n) && !occursin("L78", n), collect(keys(paths)))
    family_my = filter(n -> startswith(n, "MY") && !occursin("lag0", n) && !occursin("L78", n), collect(keys(paths)))
    sort!(family_sd)
    sort!(family_my)
    table_variants(paths, vcat(family_sd, family_my, filter(n -> haskey(paths, n), ["MOM2", "BH", "EW4", "EW1", "MV4"])), ["EW4", "MV4"]; title = "Все варианты на одном периоде")
    haskey(paths, "SDDP_l10_markov") && println("\nМарковский вариант обучен на том же окне, в режиме в среднем по 26 строк.")

    println("\n### Поправка на перебор вариантов (reality check Уайта, ΔШарп)\n")
    println("Вариантов SDDP: ", length(family_sd), ", близоруких: ", length(family_my),
        ". Значение p показывает, насколько часто лучший вариант получился бы случайно при нулевой истинной разнице.\n")
    println("| С чем сравнение | Лучший вариант | ΔШарп | p |")
    println("|---|---|---|---|")
    fam = vcat(family_sd, family_my)
    for ref in ("EW4", "EW1", "MV4", "BH")
        reality_check(paths, fam, ref)
    end

    println("\n### Чувствительность интервала к длине блока: SDDP_l10 минус другая, ΔШарп\n")
    println("| Блок, недель | EW4 | MV4 | BH | MY_l10 |")
    println("|---|---|---|---|---|")
    for b in (1, 2, 4, 8, 13)
        names = ["SDDP_l10", "EW4", "MV4", "BH", "MY_l10"]
        out, ms = boot(paths, names; b)
        j = findfirst(==(:sharpe), ms)
        pts = Dict(n => metrics_point(paths[n]).sharpe for n in names)
        @printf("| %d | %s |\n", b, join([cell(pts["SDDP_l10"] - pts[o], out["SDDP_l10"][:, j] .- out[o][:, j], 1) for o in ("EW4", "MV4", "BH", "MY_l10")], " | "))
    end

    println("\n### По годам\n")
    println("| Период | Стратегия | За период, % | Вол. %/год | Просадка % | AV@R10 %/нед | Сделки за период, долей | Деньги |")
    println("|---|---|---|---|---|---|---|---|")
    for (lab, sel) in (("2017", d -> year(d) == 2017), ("2018", d -> year(d) >= 2018),
        ("I кв. 2018 (февральское падение)", d -> Date(2018, 1, 1) <= d < Date(2018, 4, 1)),
        ("IV кв. 2018 (осеннее падение)", d -> Date(2018, 10, 1) <= d))
        for n in wanted
            p = paths[n]
            idx = findall(sel, p.dates[1:end-1])
            sp = subperiod(p, idx)
            m = metrics_point(sp)
            @printf("| %s | %s | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f |\n", lab, n, 100 * (prod(1 .+ sp.r) - 1), 100m.vol_ann, 100m.mdd,
                100m.avar10, sum(exit_entry(sp)), mean(p.weights[idx, end]))
        end
    end

    println("\n### Деньги под доходность ^TNX вместо нуля\n")
    println("^TNX — 10-летняя ставка, поэтому это оценка сверху. Решения не пересчитывались, менялась только оценка.\n")
    println("| Стратегия | Доход %/год | Шарп к деньгам |")
    println("|---|---|---|")
    for n in vcat(wanted, ["SDDP_l10_eq", "MY_l10_eq"])
        p = paths[n]
        idx = [findfirst(==(d), mkt.dates) for d in p.dates[1:end-1]]
        rfw = mkt.tnx[idx] ./ 100 ./ 52
        r2 = p.r .+ p.weights[:, end] .* rfw
        @printf("| %s | %.2f | %.2f |\n", n, 5200 * mean(r2), sqrt(52) * mean(r2 .- rfw) / std(r2 .- rfw))
    end

    println("\n### Исполнение на том же закрытии (lag = 0) против следующего дня (lag = 1)\n")
    println("| Стратегия | Шарп lag=1 | Шарп lag=0 | Доход lag=1 %/год | Доход lag=0 %/год |")
    println("|---|---|---|---|---|")
    for (a, b) in (("BH", "BH_lag0"), ("EW4", "EW4_lag0"), ("EW1", "EW1_lag0"), ("MV4", "MV4_lag0"), ("SDDP_l10", "SDDP_l10_lag0"))
        (haskey(paths, a) && haskey(paths, b)) || continue
        pa, pb = metrics_point(paths[a]), metrics_point(paths[b])
        @printf("| %s | %.2f | %.2f | %.2f | %.2f |\n", a, pa.sharpe, pb.sharpe, 100pa.mean_ann, 100pb.mean_ann)
    end

    if haskey(paths, "SDDP_l10_L78")
        table_variants(paths, ["SDDP_l10_L78", "BH_L78", "EW4_L78", "EW1_L78", "MV4_L78"], ["EW4_L78", "MV4_L78"];
            title = "Окно 78 недель: свой набор активов, период проверки короче (78 недель)")
        println("\nНабор: ", join(paths["EW4_L78"].tickers, " "))
    end

    if haskey(paths, "ORACLE")
        table_variants(paths, ["ORACLE", "EW4", "MV4"], ["EW4", "MV4"]; title = "Положительный контроль: модель видит будущие 13 недель")
    end

    # Случайные наборы
    sets = sort(filter(s -> startswith(s, "rnd"), readdir(PATHS)))
    complete = filter(s -> all(isfile(joinpath(PATHS, s, n * ".csv")) for n in ("BH", "EW4", "EW1", "MV4", "MY_l10", "SDDP_l10")), sets)
    println("\n### Случайные наборы по 8 акций\n")
    println("Готовых наборов: ", length(complete), " из ", length(sets), ". Период один, поэтому наборы не независимы: разброс показывает зависимость от выбора акций, но не заменяет другие периоды.\n")
    if !isempty(complete)
        println("| Набор | Акции | Шарп SDDP | Шарп MY | Шарп EW4 | Шарп MV4 | Шарп BH | ΔШарп SDDP−EW4 | Вол. SDDP | Вол. EW4 | Вол. MV4 |")
        println("|---|---|---|---|---|---|---|---|---|---|---|")
        names = ["SDDP_l10", "MY_l10", "EW4", "EW1", "MV4", "BH"]
        all_paths = Dict(s => load_set(s) for s in complete)
        deltas = Dict(n => Float64[] for n in names[2:end])
        ci_hits = Dict(n => 0 for n in names[2:end])
        volΔ = Dict(n => Float64[] for n in names[2:end])
        for s in complete
            ps = all_paths[s]
            pt = Dict(n => metrics_point(ps[n]) for n in names)
            out, ms = boot(ps, names; B = 1000)
            j = findfirst(==(:sharpe), ms)
            for n in names[2:end]
                push!(deltas[n], pt["SDDP_l10"].sharpe - pt[n].sharpe)
                push!(volΔ[n], pt["SDDP_l10"].vol_ann - pt[n].vol_ann)
                lo, hi = ci(out["SDDP_l10"][:, j] .- out[n][:, j])
                (lo > 0) && (ci_hits[n] += 1)
            end
            @printf("| %s | %s | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.1f | %.1f | %.1f |\n", s, join(ps["EW4"].tickers, " "), pt["SDDP_l10"].sharpe, pt["MY_l10"].sharpe, pt["EW4"].sharpe, pt["MV4"].sharpe,
                pt["BH"].sharpe, pt["SDDP_l10"].sharpe - pt["EW4"].sharpe, 100pt["SDDP_l10"].vol_ann, 100pt["EW4"].vol_ann, 100pt["MV4"].vol_ann)
        end
        println("\n| SDDP минус | Медиана ΔШарп | Мин. | Макс. | Доля наборов с ΔШарп > 0 | Наборов, где интервал выше нуля | Медиана ΔВол., п.п. |")
        println("|---|---|---|---|---|---|---|")
        for n in names[2:end]
            @printf("| %s | %.2f | %.2f | %.2f | %.2f | %d из %d | %.2f |\n", n, median(deltas[n]), minimum(deltas[n]), maximum(deltas[n]), mean(deltas[n] .> 0), ci_hits[n], length(complete), 100median(volΔ[n]))
        end
        # Средний портфель по всем наборам: доходность усредняется по наборам внутри недели
        K = length(all_paths[complete[1]]["EW4"].r)
        avg = Dict{String,Path}()
        for n in names
            r = mean(reduce(hcat, [all_paths[s][n].r for s in complete]), dims = 2)[:]
            cost = mean(reduce(hcat, [all_paths[s][n].cost for s in complete]), dims = 2)[:]
            tr = mean(reduce(hcat, [all_paths[s][n].traded for s in complete]), dims = 2)[:]
            cash = mean(reduce(hcat, [all_paths[s][n].weights[:, end] for s in complete]), dims = 2)[:]
            avg[n] = Path(["среднее"], all_paths[complete[1]][n].dates, r, cost, tr, hcat(1 .- cash, cash))
        end
        table_metrics(avg, names; title = "Портфель из всех случайных наборов сразу (усреднение по наборам внутри недели)")
        table_diff(avg, "SDDP_l10", names[2:end]; title = "То же: SDDP минус другая")

        # Добавлено после просмотра результатов: только риск и импульс на случайных наборах
        extra = ("MOM2", "MY_l10_eq", "SDDP_l10_eq")
        have = filter(s -> all(haskey(all_paths[s], n) for n in extra), complete)
        println("\n### Добавлено после просмотра результатов: равные средние и импульс на случайных наборах\n")
        println("Готовых наборов: ", length(have), " из ", length(complete), ".\n")
        if !isempty(have)
            println("| Набор | Шарп SDDP равн.ср. | Шарп MY равн.ср. | Шарп MOM2 | Шарп SDDP | Шарп EW4 | Шарп MV4 | Вол. SDDP равн.ср. | Вол. MV4 | Вол. EW4 | Деньги SDDP равн.ср. | Оборот SDDP равн.ср. | Оборот MV4 |")
            println("|---|---|---|---|---|---|---|---|---|---|---|---|---|")
            for s in have
                ps = all_paths[s]
                pt = Dict(n => metrics_point(ps[n]) for n in vcat(names, collect(extra)))
                @printf("| %s | %.2f | %.2f | %.2f | %.2f | %.2f | %.2f | %.1f | %.1f | %.1f | %.2f | %.2f | %.2f |\n", s, pt["SDDP_l10_eq"].sharpe, pt["MY_l10_eq"].sharpe,
                    pt["MOM2"].sharpe, pt["SDDP_l10"].sharpe, pt["EW4"].sharpe, pt["MV4"].sharpe, 100pt["SDDP_l10_eq"].vol_ann, 100pt["MV4"].vol_ann,
                    100pt["EW4"].vol_ann, holdings(ps["SDDP_l10_eq"]).cash, pt["SDDP_l10_eq"].turnover_ann, pt["MV4"].turnover_ann)
            end
            println("\n| Сравнение | Медиана ΔШарп | Мин. | Макс. | Доля наборов с ΔШарп > 0 | Наборов, где интервал ΔШарп выше нуля | Медиана ΔВол., п.п. | Наборов, где интервал ΔВол. ниже нуля |")
            println("|---|---|---|---|---|---|---|---|")
            for (x, y) in (("SDDP_l10_eq", "EW4"), ("SDDP_l10_eq", "MV4"), ("SDDP_l10_eq", "BH"), ("SDDP_l10_eq", "MY_l10_eq"), ("SDDP_l10", "MOM2"), ("MOM2", "EW4"))
                dS = Float64[]
                dV = Float64[]
                hitS = 0
                hitV = 0
                for s in have
                    ps = all_paths[s]
                    out, ms = boot(ps, [x, y]; B = 1000)
                    js = findfirst(==(:sharpe), ms)
                    jv = findfirst(==(:vol_ann), ms)
                    a, b = metrics_point(ps[x]), metrics_point(ps[y])
                    push!(dS, a.sharpe - b.sharpe)
                    push!(dV, a.vol_ann - b.vol_ann)
                    ci(out[x][:, js] .- out[y][:, js])[1] > 0 && (hitS += 1)
                    ci(out[x][:, jv] .- out[y][:, jv])[2] < 0 && (hitV += 1)
                end
                @printf("| %s − %s | %.2f | %.2f | %.2f | %.2f | %d из %d | %.2f | %d из %d |\n", x, y, median(dS), minimum(dS), maximum(dS), mean(dS .> 0), hitS, length(have), 100median(dV), hitV, length(have))
            end
            avg2 = Dict{String,Path}()
            for n in vcat(names, collect(extra))
                r = mean(reduce(hcat, [all_paths[s][n].r for s in have]), dims = 2)[:]
                cost = mean(reduce(hcat, [all_paths[s][n].cost for s in have]), dims = 2)[:]
                tr = mean(reduce(hcat, [all_paths[s][n].traded for s in have]), dims = 2)[:]
                cash = mean(reduce(hcat, [all_paths[s][n].weights[:, end] for s in have]), dims = 2)[:]
                avg2[n] = Path(["среднее"], all_paths[have[1]][n].dates, r, cost, tr, hcat(1 .- cash, cash))
            end
            table_metrics(avg2, ["SDDP_l10_eq", "MY_l10_eq", "MOM2", "SDDP_l10", "EW4", "MV4"]; title = "Портфель из всех случайных наборов: равные средние и импульс")
            table_diff(avg2, "SDDP_l10_eq", ["EW4", "MV4", "MY_l10_eq"]; title = "То же: SDDP с равными средними минус другая")
            table_diff(avg2, "SDDP_l10", ["MOM2"]; title = "То же: SDDP минус импульс")
        end
    end

    # Журнал обучения
    tfiles = filter(f -> endswith(f, ".train.csv"), readdir(joinpath(PATHS, "main")))
    println("\n### Время обучения, набор main\n")
    println("| Стратегия | Переобучений | Среднее время, с | Дообучений | Среднее время, с |")
    println("|---|---|---|---|---|")
    for f in sort(tfiles)
        rows = split.(readlines(joinpath(PATHS, "main", f))[2:end], ',')
        t = [parse(Float64, r[3]) for r in rows if r[2] == "train"]
        pp = [parse(Float64, r[3]) for r in rows if r[2] == "polish"]
        @printf("| %s | %d | %.1f | %d | %.1f |\n", replace(f, ".train.csv" => ""), length(t), mean(t), length(pp), isempty(pp) ? 0.0 : mean(pp))
    end
end

main()
