# Настройка на использованных днях: длина окна и число сценариев. julia tune.jl биржа символ день выход
include("run.jl")
ex, sym, day, out = ARGS; M = load_win(ex, sym, day)
open(out, "w") do io
    println(io, HEAD)
    for h in 1:3, N in (60, 180, 360, 1080), rule in 1:2; R, c = run_day(M, h, rule, 1, 1, N); emit(io, ex, sym, day, h, rule, 1, 1, N, 1.0, R, c); end
end
