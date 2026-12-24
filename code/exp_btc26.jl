# Проверка модели на BTC 2026 года (раздел Г плана). Порядок запуска задаёт exp_btc26.sh, статистику считает exp_btc26.py.
#   ladder W N             сетка лесенок на всех окнах 1 ноября, часть W из N
#   ladder_select          выбор лесенок -> results/btc26/btc_ladder_selected.csv
#   dev W N K              отладка: все прогоны проверки на K окнах 1 ноября; пул — без самого окна и двух соседних
#   final W N --holdout    проверочный день 1 декабря; без --holdout не запускается
#
# Всё считает exp_btc.jl: прогон окна, сетка и выбор лесенок, файлы, возобновление. Здесь меняются только константы.
# Julia (с версии 1.12) разрешает дать константе новое значение: функции, определённые раньше, при следующем вызове видят его.
# Имена файлов прежние (btc_*.csv), поэтому результаты лежат в отдельной папке results/btc26.
#
# Единицы: цена — доллары × 2 (шаг сетки 5 долларов = 10), лот — 100 долларов, прибыль — единицы цены × лоты.
# G_PEN = 50, то есть 5 шагов сетки, как на RTS и на BTC 2020 года. DT, WIN_LEN, cfg_of (H = 2, заявки живут один период) — тоже прежние.
include("exp_btc.jl")
include("btc26_data.jl")

const RES = get(ENV, "BTC_RES", joinpath(@__DIR__, "..", "results", "btc26"))
const BTC_DIR = BTC26_DIR
const BTC_TRAIN = BTC26_TRAIN
const BTC_TEST = BTC26_TEST
const VMAX = VMAX26

# Опубликованный тариф Bybit (пассивная, рыночная), доли цены. Модель с ним не считается: план сравнивает с ним безубыточную доплату.
const TARIFFS = (zero = (0.0, 0.0), typ = (0.0002, 0.00055))

const MODEL_RUNS = [
    [run_id("model", 12, :prop, :zero, s) for s in 1:10];                       # главный расчёт
    [run_id("model", 12, :back, :zero, s) for s in 1:10]                        # дополнительно: отмены с конца очереди
]
# Лесенки, выбранные на 1 ноября (задержка 0 и 1), котировка у лучшей цены без подбора и отказ от торговли
const LADDER_RUNS = [
    [run_id("ladder$delay", 0, cx, :zero, 0) for delay in (0, 1) for cx in (:prop, :back)];
    [run_id("touch", 0, cx, :zero, 0) for cx in (:prop, :back)];
    run_id("none", 0, :prop, :zero, 0)
]

function main26(args)
    mode = args[1]
    int(k) = parse(Int, args[k])
    # Старые функции обязаны видеть новые константы
    ladder_of(first(LADDER_GRID)).q == VMAX26 && dirname(btc_path(BTC_TRAIN)) == BTC26_DIR || error("константы exp_btc.jl не заменились")
    if mode == "ladder"
        run_ladders(int(2), int(3))
    elseif mode == "ladder_select"
        ladder_select()
    elseif mode == "dev"
        run_dev(int(2), int(3), int(4))
    elseif mode == "final"
        "--holdout" in args || error("1 декабря — проверочный день, он читается один раз. Для запуска нужен аргумент --holdout")
        isfile(joinpath(RES, "btc_final_opened.txt")) || error("запускайте через exp_btc26.sh: он записывает, каким кодом открыт проверочный день")
        run_day(BTC_TEST, "btc_final", int(2), int(3))
    else
        error("неизвестный режим $mode")
    end
end

abspath(PROGRAM_FILE) == @__FILE__() && main26(ARGS)
