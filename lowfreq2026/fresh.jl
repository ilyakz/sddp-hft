# S&P 500, биткоин и деньги, 2017–2026: проверка по разделу Д файла ПЛАН_ПРОВЕРКИ.md.
# Модель, стратегии, симулятор и бутстрап берутся из lowfreq/ без изменений.
#
#   ../code/jl.sh fresh.jl time              время обучения на первом окне, доходности проверки не считаются
#   ../code/jl.sh fresh.jl run [шаблон]      расчёт стратегий, готовые файлы пропускаются
#   ../code/jl.sh fresh.jl main              главное число функциями lowfreq
#
# Деньги приносят доходность векселей. Чтобы не менять код lowfreq, где доходность денег равна нулю,
# все цены делятся на стоимость счёта в векселях. В этих единицах деньги не растут, а доходность актива —
# это доходность сверх денег. Задача однородна, поэтому решения те же, что в долларах при известной ставке.

const LF = normpath(joinpath(@__DIR__, "..", "lowfreq"))
foreach(f -> include(joinpath(LF, f)), ("data.jl", "model.jl", "strategies.jl", "backtest.jl"))
using Printf, Random

const FRED = normpath(joinpath(@__DIR__, "..", "data", "fred"))
const OUT = get(ENV, "FRESH_OUT", joinpath(@__DIR__, "results", "paths"))

# Главная настройка lowfreq (SDDP_l10); на этих данных ничего не подбирается
const FIRST_G = 53
const L0 = 52
const COST = 0.001
const MAIN = (L = L0, T = 12, λ = 0.10, β = 0.10, c_train = COST, retrain = 4, iters = 150, polish = 20, means = :raw, trade_every = 1)

# ---------- Данные ----------

"Ряд FRED без пустых строк."
function read_fred(file::String)
    out = Dict{Date,Float64}()
    for line in readlines(file)[2:end]
        d, v = split(line, ',')
        v = strip(v)
        (isempty(v) || v == ".") || (out[Date(d)] = parse(Float64, v))
    end
    return out
end

"Рост счёта в 91-дневных векселях за `n` календарных дней при ставке `d`, % годовых на базе дисконта."
bill_growth(d::Real, n::Real) = (1 / (1 - d / 100 * 91 / 360))^(n / 91)

"""
Рынок в единицах счёта в векселях. Дни — только те, где есть и индекс, и биткоин.
Ставка дня t применяется к промежутку от t до следующего дня: будущая ставка не используется.
"""
function build_market(sp::Dict{Date,Float64}, btc::Dict{Date,Float64}, tb::Dict{Date,Float64};
        from::Date = Date(2016, 12, 1))
    dates = sort([d for d in keys(sp) if haskey(btc, d) && d >= from])
    tbd = sort(collect(keys(tb)))
    rate = [tb[tbd[searchsortedlast(tbd, d)]] for d in dates]
    account = ones(length(dates))
    for t in 2:length(dates)
        account[t] = account[t-1] * bill_growth(rate[t-1], Dates.value(dates[t] - dates[t-1]))
    end
    P = hcat([sp[d] for d in dates], [btc[d] for d in dates]) ./ account
    mkt = Market(dates, ["SP500", "BTC"], P, [sp[d] for d in dates], rate, weekly_grid(dates))
    return mkt, account
end

fred_series() = Tuple(read_fred(joinpath(FRED, f * ".csv")) for f in ("SP500", "CBBTCUSD", "DTB3"))

# ---------- Стратегии ----------

"Купить доли `w` на первой дате и держать; при равных долях совпадает с buy_and_hold из lowfreq."
function buy_and_hold_weights(first_g::Int, w::Vector{Float64}; c::Float64)
    return (g, x, cash, Rknown) -> g == first_g ? trade_to_weights(x, cash, w, c) : (copy(x), cash)
end

"""
Стратегия видит обычные долларовые доходности и считает доходность денег нулевой, как в lowfreq.
`growth[k]` — рост денег на неделе k; используются только строки, уже переданные симулятором.
"""
function with_dollar_returns(decide, growth::Vector{Float64})
    return (g, x, cash, Rknown) -> decide(g, x, cash, Rknown .* @view(growth[1:size(Rknown, 1)]))
end

struct Task
    name::String
    lag::Int
    make::Function      # принимает журнал обучения
end

function tasks(mkt::Market, account::Vector{Float64}; first_g::Int = FIRST_G)
    g = first_g
    growth = account[mkt.grid[2:end]] ./ account[mkt.grid[1:end-1]]
    my() = myopic(g; L = L0, λ = 0.10, β = 0.10, c_train = COST)
    sd(tl; seed = 1) = sddp_rolling(g; MAIN..., seed, trainlog = tl)
    return [
        Task("BH", 1, tl -> buy_and_hold(g; c = COST)),
        Task("EW4", 1, tl -> equal_weight(g; every = 4, c = COST)),
        Task("MV4", 1, tl -> min_variance(g; L = L0, every = 4, c = COST)),
        Task("SP", 1, tl -> buy_and_hold_weights(g, [1.0, 0.0]; c = COST)),
        Task("BTC", 1, tl -> buy_and_hold_weights(g, [0.0, 1.0]; c = COST)),
        Task("EW4_lag0", 0, tl -> equal_weight(g; every = 4, c = COST)),
        Task("MY_l10", 1, tl -> my()),
        Task("MY_l10_r0", 1, tl -> with_dollar_returns(my(), growth)),
        Task("SDDP_l10", 1, tl -> sd(tl)),
        Task("SDDP_l10_s2", 1, tl -> sd(tl; seed = 2)),
        Task("SDDP_l10_r0", 1, tl -> with_dollar_returns(sd(tl), growth)),
        Task("SDDP_l10_lag0", 0, tl -> sd(tl)),
    ]
end

# ---------- Запуск ----------

function run_task(mkt::Market, account::Vector{Float64}, task::Task)
    file = joinpath(OUT, task.name * ".csv")
    isfile(file) && (println(task.name, " уже есть"); return)
    mkpath(OUT)
    tl = Any[]
    t = @elapsed p = simulate(mkt, [1, 2], task.make(tl); first_g = FIRST_G, lag = task.lag, c = COST)
    # рост денег за каждый период: нужен, чтобы перевести доходности в доллары
    row = [findfirst(==(d), mkt.dates) for d in p.dates]
    open(joinpath(OUT, task.name * ".cash.csv"), "w") do io
        println(io, "date_start,date_end,cash_growth")
        for k in eachindex(p.r)
            println(io, p.dates[k], ",", p.dates[k+1], ",", account[row[k+1]] / account[row[k]])
        end
    end
    if !isempty(tl)
        open(joinpath(OUT, task.name * ".train.csv"), "w") do io
            println(io, "g,kind,seconds,bound")
            foreach(e -> println(io, e.g, ",", e.kind, ",", e.seconds, ",", e.bound), tl)
        end
    end
    tmp = file * ".tmp$(getpid())"
    write_path_csv(tmp, p)
    mv(tmp, file; force = true)
    @printf("%s готово за %.0f с, пик памяти %.2f ГБ\n", task.name, t, Sys.maxrss() / 2^30)
    flush(stdout)
end

"Доходности сверх денег в долларах: r − rf = r'·G, где r' — доходность в единицах счёта в векселях."
function excess_path(name::String)
    p = read_path_csv(joinpath(OUT, name * ".csv"))
    G = [parse(Float64, split(l, ',')[3]) for l in readlines(joinpath(OUT, name * ".cash.csv"))[2:end]]
    return Path(p.tickers, p.dates, p.r .* G, p.cost, p.traded, p.weights)
end

function main_number()
    names = ["SDDP_l10", "EW4", "BH", "MV4", "MY_l10", "SP"]
    paths = Dict(n => excess_path(n) for n in names)
    out, ms = bootstrap_paths(paths; B = 5000, b = 4)
    j = findfirst(==(:sharpe), ms)
    println("strategy,sharpe,diff_sddp,lo95,hi95,se_boot,share_nonpositive")
    for n in names
        s = metrics_point(paths[n]).sharpe
        d = out["SDDP_l10"][:, j] .- out[n][:, j]
        lo, hi = ci(d)
        @printf("%s,%.10f,%.10f,%.6f,%.6f,%.6f,%.4f\n", n, s, metrics_point(paths["SDDP_l10"]).sharpe - s, lo, hi, std(d), share_nonpositive(d))
    end
end

function main(args)
    if args[1] == "main"
        return main_number()
    end
    mkt, account = build_market(fred_series()...)
    println("общих дней ", length(mkt.dates), ", ", mkt.dates[1], " — ", mkt.dates[end], "; недельных дат ", length(mkt.grid),
        "; первая дата решения ", mkt.dates[mkt.grid[FIRST_G]], "; недель проверки ", length(mkt.grid) - FIRST_G)
    if args[1] == "time"
        Rw = weekly_returns(mkt)[1:FIRST_G-1, :]
        tl = Any[]
        decide = sddp_rolling(FIRST_G; MAIN..., trainlog = tl)
        for g in FIRST_G:FIRST_G+3       # окно не меняется, поэтому доходности проверки не нужны
            decide(g, [0.3, 0.3], 0.4, Rw)
        end
        foreach(e -> @printf("%s %.1f с\n", e.kind, e.seconds), tl)
    elseif args[1] == "run"
        pattern = Regex(length(args) >= 2 ? args[2] : "")
        for task in tasks(mkt, account)
            occursin(pattern, task.name) && run_task(mkt, account, task)
        end
    else
        error("режим: time, run или main")
    end
end

abspath(PROGRAM_FILE) == @__FILE__() && main(ARGS)
