# Загрузка prices.csv без сторонних пакетов, недельная сетка и правила выбора активов.
#
# В файле дневные скорректированные цены 100 акций и две колонки-индикатора: ^GSPC и ^TNX.
# Индикаторы активами не считаются: ^GSPC нужен только для разложения по рынку,
# ^TNX только для чувствительности к доходности денег.

using Dates, Random, Statistics

const PRICES_CSV = normpath(joinpath(@__DIR__, "..", "data", "prices.csv"))

struct Market
    dates::Vector{Date}          # все торговые дни
    tickers::Vector{String}      # только акции
    P::Matrix{Float64}           # дни × акции
    gspc::Vector{Float64}
    tnx::Vector{Float64}         # доходность 10-летних, % годовых, пропуски заполнены назад
    grid::Vector{Int}            # номера строк P: последний торговый день каждой ISO-недели
end

function load_market(path::String = PRICES_CSV)
    lines = readlines(path)
    header = split(lines[1], ',')
    names = String.(header[2:end])
    n, m = length(lines) - 1, length(names)
    dates = Vector{Date}(undef, n)
    raw = fill(NaN, n, m)
    for (t, line) in enumerate(lines[2:end])
        parts = split(line, ',')
        length(parts) == m + 1 || error("строка $t: $(length(parts)) полей вместо $(m + 1)")
        dates[t] = Date(parts[1])
        for j in 1:m
            isempty(parts[j+1]) || (raw[t, j] = parse(Float64, parts[j+1]))
        end
    end
    issorted(dates) && allunique(dates) || error("даты не упорядочены")
    stocks = findall(s -> !startswith(s, "^"), names)
    all(isfinite, raw[:, stocks]) || error("пропуски в ценах акций")
    all(>(0), raw[:, stocks]) || error("неположительные цены акций")
    tnx = raw[:, findfirst(==("^TNX"), names)]
    for t in 2:n   # единственный пропуск ^TNX заполняем последним известным значением
        isfinite(tnx[t]) || (tnx[t] = tnx[t-1])
    end
    grid = weekly_grid(dates)
    return Market(dates, names[stocks], raw[:, stocks],
        raw[:, findfirst(==("^GSPC"), names)], tnx, grid)
end

"Номера строк с последним торговым днём каждой ISO-недели."
function weekly_grid(dates::Vector{Date})
    iso(d) = (year(firstdayofweek(d) + Day(3)), week(d))
    return [t for t in eachindex(dates) if t == length(dates) || iso(dates[t]) != iso(dates[t+1])]
end

"Недельные валовые доходности по сетке: строка k — от grid[k] до grid[k+1]."
weekly_returns(mkt::Market) = mkt.P[mkt.grid[2:end], :] ./ mkt.P[mkt.grid[1:end-1], :]

"""
Акции, у которых до строки `upto` был однодневный скачок больше `limit` по модулю.
Для крупных компаний это признак ошибки корректировки цены (DHR, спин-офф 2016-07-05: +51,7%).
Правило видит только прошлое.
"""
function corrupted_assets(mkt::Market, upto::Int; limit::Float64 = 0.40)
    bad = Int[]
    for j in axes(mkt.P, 2), t in 2:upto
        if abs(mkt.P[t, j] / mkt.P[t-1, j] - 1) > limit
            push!(bad, j)
            break
        end
    end
    return bad
end

"""
Жадный выбор `n` акций с наименьшей взаимной корреляцией по окну `R`.
Средние доходности не используются вообще, поэтому правило не гонится за победителями.
Первая акция — с наименьшей средней корреляцией с остальными,
дальше на каждом шаге добавляется акция с наименьшей средней корреляцией с уже выбранными.
"""
function select_lowcorr(R::Matrix{Float64}, n::Int; exclude::Vector{Int} = Int[])
    C = cor(R)
    pool = setdiff(1:size(R, 2), exclude)
    avg(i, set) = mean(C[i, j] for j in set if j != i)
    chosen = [argmin_by(i -> avg(i, pool), pool)]
    while length(chosen) < n
        rest = setdiff(pool, chosen)
        push!(chosen, argmin_by(i -> avg(i, chosen), rest))
    end
    return chosen
end

argmin_by(f, xs) = xs[argmin([f(x) for x in xs])]

"`n` случайных акций: контроль того, насколько результат зависит от выбора набора."
function select_random(n_assets::Int, n::Int, seed::Int; exclude::Vector{Int} = Int[])
    pool = setdiff(1:n_assets, exclude)
    return sort(shuffle(MersenneTwister(seed), pool)[1:n])
end
