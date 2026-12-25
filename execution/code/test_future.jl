# Нет заглядывания вперёд: решения до момента t не меняются, если всю ленту после t подменить лентой другого часа.
include("value.jl")
using Test
d = load_day("2026-05-01"); ph = phantom_mask(d); V = read_value(["2026-05-01"])
pool = full_day_pool(d, 5.0; t0 = 40000.0, t1 = 80000.0)
struct Seen; k::Vector{Int}; a::Vector{ExecAction}; left::Vector{Float64}; end
spy(f, s) = inp -> (a = f(inp); push!(s.k, inp.rem); push!(s.a, a); push!(s.left, inp.left); a)
same(x, y) = x.post == y.post && x.cancel == y.cancel && x.mo == y.mo
# Подмена: после момента cut — события другого времени, сдвинутые так, чтобы цена продолжалась
function graft(d, cut, from)
    i = searchsortedfirst(d.t, cut); j = searchsortedfirst(d.t, from); n = min(200_000, length(d) - j, length(d) - i)
    while !goodrow(d, i - 1); i -= 1; end
    s = d.bb[i-1] - d.bb[j]; J = j:(j+n); f(x) = vcat(x[1:i-1], x[J])
    return RawData(vcat(d.t[1:i-1], d.t[J] .- d.t[j] .+ cut), f(d.typ), f(d.dir), vcat(d.price[1:i-1], d.price[J] .+ s), f(d.vol), vcat(d.bb[1:i-1], d.bb[J] .+ s), vcat(d.ba[1:i-1], d.ba[J] .+ s), hcat(d.depth[:, 1:i-1], d.depth[:, J]))
end
@testset "решения не зависят от будущего" begin
    for T0 in (3600.0, 9000.0, 14400.0), side in 1:2, (name, mk) in (("модель", () -> model(pool, V, 1000.0)), ("правило", () -> peg(1000.0, 180, 3, Inf)))
        cut = T0 + 25.0; g = graft(d, cut, T0 + 20000); s1, s2 = (Seen(Int[], ExecAction[], Float64[]) for _ in 1:2)
        run_exec(spy(mk(), s1), d, ph, T0, 180, side, 1000.0; seed = 7); run_exec(spy(mk(), s2), g, phantom_mask(g), T0, 180, side, 1000.0; seed = 7)
        n = min(count(>=(180 - 4), s1.k), count(>=(180 - 4), s2.k))        # решения в 0, 5, 10, 15, 20 с
        # уровень сетки зависит от диапазона цен окна (он задаёт только размер массива), поэтому сравниваются разности уровней
        lv(a) = isempty(a.post) ? Float64[] : [p[1] - s for (p, s) in zip(a.post, Iterators.repeated(a.post[1][1]))]
        @test n >= 1 && s1.left[1:n] == s2.left[1:n] && all(k -> lv(s1.a[k]) == lv(s2.a[k]) && [p[2] for p in s1.a[k].post] == [p[2] for p in s2.a[k].post] && s1.a[k].mo == s2.a[k].mo, 1:n)
    end
end
