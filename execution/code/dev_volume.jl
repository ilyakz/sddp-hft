# Обучающий день: сколько торгуется, сколько стоит у лучшей цены, как ходит середина. По этим числам выбираются объём и длина окна.
include("exec.jl")
d = load_day(ARGS[1])
mo = d.typ .== 1
for len in (600, 900, 1800, 3600)
    v = Float64[]; r = Float64[]
    for T0 in 0:len:(86400 - len)
        rows = rows_between(d, T0, T0 + len); isempty(rows) && continue
        push!(v, sum(d.vol[i] for i in rows if mo[i]; init = 0)); g = [i for i in (first(rows), last(rows))]
        m = [(d.bb[i] + d.ba[i]) / 2 for i in g]; push!(r, 1e4 * abs(m[2] / m[1] - 1))
    end
    println("окно $len с: объём сделок, лоты: медиана ", median(v), ", четверти ", quantile(v, [0.25, 0.75]), "; |ход| медиана б.п. ", round(median(r); digits = 1))
end
g = [i for i in 1:997:length(d) if goodrow(d, i)]
println("у лучшей цены, лоты: ", quantile([d.depth[1, i] for i in g], [0.1, 0.5, 0.9]), "; пять цен: ", quantile([sum(d.depth[1:2:9, i]) for i in g], [0.1, 0.5, 0.9]))
println("спред в шагах сетки: ", quantile([(d.ba[i] - d.bb[i]) ÷ TICK for i in g], [0.5, 0.9, 0.99]), "; середина ", (d.bb[g[1]] + d.ba[g[1]]) / 4, " долл.")
