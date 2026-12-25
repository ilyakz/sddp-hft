include("exec.jl")
for day in ARGS; build_btc26(day); println(day, " готов"); end
