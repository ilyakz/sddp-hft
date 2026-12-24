# Запуск проверки вне выборки. Настройки зафиксированы в ПЛАН.md до первого запуска.
#
#   ../code/jl.sh run_backtest.jl <номер_исполнителя> <всего_исполнителей> [регулярное_выражение_имени]
#
# Порядок: быстрые стратегии без SDDP, главная конфигурация и варианты, случайные наборы, остальное.
# Каждая задача пишет results/paths/<набор>/<стратегия>.csv атомарно: готовые файлы при повторном
# запуске пропускаются, поэтому сбой теряет только текущую задачу. Файл либо полный, либо его нет.

include("data.jl")
include("model.jl")
include("strategies.jl")
include("backtest.jl")
using Printf, Random

const FIRST_G = 53          # первая дата решения 2017-01-06: перед ней 52 недели обучения
const FIRST_G_78 = 79       # то же для окна 78 недель
const COST = 0.001
const N_ASSETS = 8
const L0 = 52
const ITERS = parse(Int, get(ENV, "LF_ITERS", "150"))
const POLISH = parse(Int, get(ENV, "LF_POLISH", "20"))
const N_RANDOM = parse(Int, get(ENV, "LF_RANDOM", "12"))
const OUT = get(ENV, "LF_OUT", joinpath(@__DIR__, "results", "paths"))
const WORKERS = Ref(1)

mkt = load_market()
Rw = weekly_returns(mkt)
const BAD = corrupted_assets(mkt, mkt.grid[FIRST_G])
const U_MAIN = select_lowcorr(Rw[1:FIRST_G-1, :], N_ASSETS; exclude = BAD)
const U_78 = select_lowcorr(Rw[1:FIRST_G_78-1, :], N_ASSETS; exclude = corrupted_assets(mkt, mkt.grid[FIRST_G_78]))

sddp(g; λ = 0.10, β = 0.10, T = 12, L = L0, c_train = COST, means = :raw, polish = POLISH, trade_every = 1,
        retrain = 4, tl = Any[]) =
    sddp_rolling(g; L, T, λ, β, c_train, retrain, iters = ITERS, polish, means, trade_every, trainlog = tl)

"Намеренно заглядывает в будущее: положительный контроль конвейера, результатом не является."
function oracle(g0; λ = 0.10, β = 0.10)
    model = Ref{Any}(nothing)
    return (g, x, cash, Rknown) -> begin
        if (g - g0) % 4 == 0
            future = Rw[g:min(g + 12, size(Rw, 1)), U_MAIN]
            Random.seed!(1000 * g)
            model[] = nothing
            GC.gc()
            model[] = build_model(future; T = 12, c = COST, λ, β, x0 = x, cash0 = cash)
            train!(model[]; iterations = ITERS, λ, β)
        else
            set_state!(model[], x, cash)
            train!(model[]; iterations = POLISH, λ, β, add = true)
        end
        return first_decision(model[], x, cash)
    end
end

struct Job
    set::String
    name::String
    u::Vector{Int}
    first_g::Int
    lag::Int
    make::Function      # принимает список для журнала обучения
end

benchmarks(set, u, g; L = L0, lag = 1, suffix = "") = [
    Job(set, "BH" * suffix, u, g, lag, tl -> buy_and_hold(g; c = COST)),
    Job(set, "EW4" * suffix, u, g, lag, tl -> equal_weight(g; every = 4, c = COST)),
    Job(set, "EW1" * suffix, u, g, lag, tl -> equal_weight(g; every = 1, c = COST)),
    Job(set, "MV4" * suffix, u, g, lag, tl -> min_variance(g; L, every = 4, c = COST)),
]

function main_jobs()
    set = "main"
    u = U_MAIN
    g = FIRST_G
    jobs = benchmarks(set, u, g)
    append!(jobs, benchmarks(set, u, g; lag = 0, suffix = "_lag0"))
    append!(jobs, benchmarks(set, U_78, FIRST_G_78; L = 78, suffix = "_L78"))
    my(name; λ = 0.10, β = 0.10, means = :raw, c_train = COST, L = L0, gg = g, uu = u) =
        Job(set, name, uu, gg, 1, tl -> myopic(gg; L, λ, β, c_train, means))
    append!(jobs, [my("MY_l00"; λ = 0.0), my("MY_l05"; λ = 0.05), my("MY_l10"), my("MY_l15"; λ = 0.15), my("MY_l20"; λ = 0.20),
        my("MY_l10_b25"; β = 0.25), my("MY_l05_eq"; λ = 0.05, means = :equal), my("MY_l10_eq"; means = :equal),
        my("MY_l20_eq"; λ = 0.20, means = :equal), my("MY_l10_c0"; c_train = 0.0)])
    return jobs
end

sddp_job(name; lag = 1, g = FIRST_G, u = U_MAIN, kw...) = Job("main", name, u, g, lag, tl -> sddp(g; tl, kw...))

# Главная конфигурация и варианты, которые отвечают на вопрос «за счёт чего»
core_jobs() = [
    sddp_job("SDDP_l10"),
    sddp_job("SDDP_l00"; λ = 0.0),
    sddp_job("SDDP_l05"; λ = 0.05),
    sddp_job("SDDP_l15"; λ = 0.15),
    sddp_job("SDDP_l20"; λ = 0.20),
    sddp_job("SDDP_l10_eq"; means = :equal),
    sddp_job("SDDP_l10_c0"; c_train = 0.0),
    sddp_job("SDDP_l10_T4"; T = 4),
    sddp_job("SDDP_l10_pol0"; polish = 0),
    sddp_job("SDDP_l10_m4"; trade_every = 4, polish = 0),
    Job("main", "SDDP_l10_markov", U_MAIN, FIRST_G, 1,
        tl -> sddp_markov(FIRST_G; L = L0, T = 12, λ = 0.10, β = 0.10, c_train = COST, iters = ITERS, polish = POLISH, trainlog = tl)),
]

# Дополнительная чувствительность: считается после случайных наборов
extra_jobs() = [
    Job("main", "ORACLE", U_MAIN, FIRST_G, 1, tl -> oracle(FIRST_G)),
    sddp_job("SDDP_l10_lag0"; lag = 0),
    sddp_job("SDDP_l10_b25"; β = 0.25),
    sddp_job("SDDP_l05_eq"; λ = 0.05, means = :equal),
    sddp_job("SDDP_l20_eq"; λ = 0.20, means = :equal),
    sddp_job("SDDP_l10_L78"; L = 78, g = FIRST_G_78, u = U_78),
    sddp_job("SDDP_l10_T26"; T = 26),
]

function random_jobs()
    jobs = Job[]
    for i in 1:N_RANDOM
        set = @sprintf("rnd%02d", i)
        u = select_random(size(mkt.P, 2), N_ASSETS, 100 + i; exclude = BAD)
        append!(jobs, benchmarks(set, u, FIRST_G))
        push!(jobs, Job(set, "MY_l10", u, FIRST_G, 1, tl -> myopic(FIRST_G; L = L0, λ = 0.10, β = 0.10, c_train = COST)))
        push!(jobs, Job(set, "SDDP_l10", u, FIRST_G, 1, tl -> sddp(FIRST_G; tl)))
    end
    return jobs
end

"Условия расчёта по каждой задаче: дата, время, пик памяти процесса, загрузка машины, число исполнителей."
function log_job(job::Job, seconds)
    file = joinpath(dirname(OUT), "jobs_log.csv")
    isfile(file) || write(file, "finished,set,name,seconds,maxrss_gb,load1,workers,threads,iters,polish\n")
    open(file, "a") do io
        @printf(io, "%s,%s,%s,%.1f,%.2f,%.1f,%d,%d,%d,%d\n", Dates.format(now(), "yyyy-mm-ddTHH:MM:SS"), job.set, job.name,
            seconds, Sys.maxrss() / 2^30, Sys.loadavg()[1], WORKERS[], Threads.nthreads(), ITERS, POLISH)
    end
end

# Добавлено после просмотра результатов, отмечено в отчёте: импульс как простое объяснение концентрации
# и равные средние на случайных наборах, потому что только этот вариант снижает риск.
function posthoc_jobs()
    mom(set, u) = Job(set, "MOM2", u, FIRST_G, 1, tl -> momentum_topk(FIRST_G; L = L0, k = 2, every = 4, c = COST))
    jobs = [mom("main", U_MAIN)]
    slow = Job[]
    for i in 1:N_RANDOM
        set = @sprintf("rnd%02d", i)
        u = select_random(size(mkt.P, 2), N_ASSETS, 100 + i; exclude = BAD)
        push!(jobs, mom(set, u))
        push!(jobs, Job(set, "MY_l10_eq", u, FIRST_G, 1, tl -> myopic(FIRST_G; L = L0, λ = 0.10, β = 0.10, c_train = COST, means = :equal)))
        push!(slow, Job(set, "SDDP_l10_eq", u, FIRST_G, 1, tl -> sddp(FIRST_G; tl, means = :equal)))
    end
    return vcat(jobs, slow)
end

function run_job(job::Job)
    dir = joinpath(OUT, job.set)
    mkpath(dir)
    file = joinpath(dir, job.name * ".csv")
    isfile(file) && return :skip
    tl = Any[]
    t = @elapsed p = simulate(mkt, job.u, job.make(tl); first_g = job.first_g, lag = job.lag, c = COST)
    tmp = file * ".tmp$(getpid())"
    write_path_csv(tmp, p)
    mv(tmp, file; force = true)
    if !isempty(tl)
        open(joinpath(dir, job.name * ".train.csv"), "w") do io
            println(io, "g,kind,seconds,bound")
            for e in tl
                println(io, e.g, ",", e.kind, ",", e.seconds, ",", e.bound)
            end
        end
    end
    GC.gc()
    log_job(job, t)
    @printf("%s/%s готово за %.0f с: итог %.3f, сделки %.2f в год\n", job.set, job.name, t, prod(1 .+ p.r), 52 * mean(p.traded))
    flush(stdout)
    return :done
end

function main(args)
    worker = parse(Int, args[1])
    total = parse(Int, args[2])
    WORKERS[] = total
    pattern = length(args) >= 3 ? args[3] : ""
    fast(j) = !occursin("SDDP", j.name) && j.name != "ORACLE"
    rnd = random_jobs()
    ordered = vcat(main_jobs(), filter(fast, rnd), core_jobs(), filter(!fast, rnd), extra_jobs(), posthoc_jobs())
    jobs = filter(j -> occursin(Regex(pattern), j.set * "/" * j.name), ordered)
    println("всего задач ", length(jobs), "; исполнитель ", worker, " из ", total)
    println("набор main: ", join(mkt.tickers[U_MAIN], " "))
    println("итераций ", ITERS, ", дообучение ", POLISH, ", случайных наборов ", N_RANDOM)
    flush(stdout)
    for (i, job) in enumerate(jobs)
        (i - 1) % total == worker - 1 || continue
        run_job(job)
    end
    println("исполнитель $worker завершил работу")
end

main(ARGS)
