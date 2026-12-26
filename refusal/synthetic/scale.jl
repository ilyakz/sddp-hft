# Во сколько полуспредов в среднем сдвигается цена при данном γ (полуспред 1,5)
include(joinpath(@__DIR__, "..", "..", "code", "oneshot.jl"))
inst = make_instance(); x = Float64[]
for seed in 2001:2200, evs in make_branches(inst; n = 8, seed); push!(x, abs(sum((e.kind == :mo_buy ? e.x : e.kind == :mo_sell ? -e.x : 0.0 for e in evs); init = 0.0)) / 100); end
for γ in (0.25, 0.5, 1.0, 1.5, 2.0, 3.0); println("γ = $γ: средний сдвиг ", round(γ * sum(x) / length(x); digits = 2), " = ", round(γ * sum(x) / length(x) / 1.5; digits = 2), " полуспреда"); end
