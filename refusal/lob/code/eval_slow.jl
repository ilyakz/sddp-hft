# Все условия для одного дня: julia eval.jl биржа символ день выход
include("run.jl")
const N0 = 1080
function main()
    ex, sym, day, out = ARGS; M = load_win(ex, sym, day)
    open(out, "w") do io
        println(io, HEAD * ",kind")
        go(kind, h, rule, cl, fee, N; kw...) = begin
            R, c = run_day(M, h, rule, cl, fee, N; every = h == 1 ? 6 : 1, kw...); b = IOBuffer(); emit(b, ex, sym, day, h, rule, cl, fee, N, get(kw, :vmul, 1.0), R, c)
            for l in split(chomp(String(take!(b))), '\n'); isempty(l) || println(io, l, ",", kind); end
        end
        for h in (3, 1), rule in 1:2, cl in 1:2, fee in 1:4; go("осн", h, rule, cl, fee, N0); end
        for rule in 1:2
            for v in (0.1, 5.0); go("объём", 3, rule, 1, 1, N0; vmul = v); end
            for N in (90, 360); go("сценариев", 3, rule, 1, 1, N); end
            go("давность 1 ч", 3, rule, 1, 1, N0; gap = 360); go("связь разорвана", 3, rule, 1, 1, N0; shift = 137)
        end
    end
end
main()
