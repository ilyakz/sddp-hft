# SDDP раздела Д, где актив с прогнозом тренда F ≤ 0 недоступен на весь горизонт (раздел Е плана).
#
#   ../code/jl.sh trend.jl run        пишет results/paths/SDDP_trend.csv
#
# Недоступный актив задаётся сценарием «−50% каждую неделю»: держать его хуже, чем продать с комиссией 0,1%,
# поэтому модель его не держит. Код модели, обучения и симулятора не менялся.

ENV["FRESH_OUT"] = joinpath(@__DIR__, "results", "paths")
include(joinpath(@__DIR__, "..", "lowfreq2026", "fresh.jl"))

function read_signal(mkt)
    rows = [split(l, ',') for l in readlines(joinpath(@__DIR__, "results", "signal.csv"))[2:end]]
    out = Dict{Int,NTuple{2,Bool}}()
    for (k, r) in enumerate(rows)
        g = FIRST_G + k - 1
        mkt.dates[mkt.grid[g]] == Date(r[1]) || error("даты сигнала и сетки разошлись: $(r[1])")
        out[g] = (parse(Float64, r[2]) > 0, parse(Float64, r[3]) > 0)
    end
    return out
end

"Как sddp_rolling, но для каждого набора доступных активов внутри четырёх недель своя модель на том же окне."
function sddp_trend(first_g, open_assets; L, T, λ, β, c_train, retrain, iters, polish, means, trade_every, seed = 1, trainlog = Any[])
    models = Dict{NTuple{2,Bool},Any}()
    window = Ref{Matrix{Float64}}()
    return (g, x, cash, Rknown) -> begin
        if (g - first_g) % retrain == 0
            empty!(models)
            GC.gc()
            window[] = Matrix(Rknown[end-L+1:end, :])
        end
        on = open_assets[g]
        any(on) || return trade_to_weights(x, cash, [0.0, 0.0], c_train)
        Random.seed!(seed + 1000 * g)
        if !haskey(models, on)
            R = copy(window[])
            foreach(i -> on[i] || (R[:, i] .= 0.5), 1:2)
            models[on] = build_model(prepare_scenarios(R, means); T, c = c_train, λ, β, x0 = x, cash0 = cash)
            t = @elapsed train!(models[on]; iterations = iters, λ, β)
            push!(trainlog, (g = g, kind = :train, seconds = t, bound = upper_value(models[on])))
        else
            set_state!(models[on], x, cash)
            t = @elapsed train!(models[on]; iterations = polish, λ, β, add = true)
            push!(trainlog, (g = g, kind = :polish, seconds = t, bound = upper_value(models[on])))
        end
        return first_decision(models[on], x, cash)
    end
end

let (mkt, account) = build_market(fred_series()...)
    sig = read_signal(mkt)
    run_task(mkt, account, Task("SDDP_trend", 1, tl -> sddp_trend(FIRST_G, sig; MAIN..., trainlog = tl)))
end
