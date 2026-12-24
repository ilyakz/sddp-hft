# Portfolios over months / Портфель на месяцах

[English](#english) · [Русский](#русский)

## English

Two questions, both with rules written down before the calculation.

### 1. What do simple rules give?

Monthly decisions, 0.1% cost per trade. Full tables: [`results/c_portfolio.md`](results/c_portfolio.md).

| Data | Rule | Growth per year | Sharpe | Largest drawdown |
|---|---|---:|---:|---:|
| 10 funds, 2007–2026 | 60% US stocks, 40% bonds | 8.1% | 0.70 | 32% |
| | US stocks only | 10.7% | 0.64 | 55% |
| | equal weights | 5.7% | 0.46 | 33% |
| | equal weights with a trend filter | 4.6% | 0.57 | 10% |
| 10 US industries, 1954–2026 | equal weights | 12.0% | 0.56 | 53% |
| | equal weights with a trend filter | 10.8% | 0.67 | 30% |

The trend filter cuts drawdowns and costs growth. It is insurance, not a way to beat the market. No advantage in the Sharpe ratio was shown.

### 2. Does planning many steps ahead help?

The most favourable case I could think of: a ten-year goal with regular withdrawals of 4% a year, stocks and Treasury bills, 171 start dates since 1974. The multi-step problem is solved exactly by dynamic programming. SDDP approximates the same solution and cannot beat it; four dates were checked with SDDP.jl.

| Opponent | Gain of the multi-step plan inside the model | On history, 95% interval |
|---|---:|---:|
| best constant share, chosen again every quarter | 0.0018 | 0.006 [0.001; 0.011] |
| best constant share, chosen once | 0.008 | −0.004 [−0.015; 0.006] |
| one-step model that does not know the goal | 0.049 | 0.106 [0.053; 0.172] |

Knowing the goal matters. Planning 40 quarters ahead hardly does. The threshold for "useful", written in advance, was 0.01 of the capital.

**Limits.** One country with an unusually good century, two assets in the second test, no taxes.

## Русский

Два вопроса, правила для обоих записаны до расчёта.

### 1. Что дают простые правила

Решения раз в месяц, издержки 0,1% со сделки. Полные таблицы: [`results/c_portfolio.md`](results/c_portfolio.md).

| Данные | Правило | Рост в год | Шарп | Наибольшая просадка |
|---|---|---:|---:|---:|
| 10 фондов, 2007–2026 | 60% акций США, 40% облигаций | 8,1% | 0,70 | 32% |
| | только акции США | 10,7% | 0,64 | 55% |
| | равные доли | 5,7% | 0,46 | 33% |
| | равные доли с трендом | 4,6% | 0,57 | 10% |
| 10 отраслей США, 1954–2026 | равные доли | 12,0% | 0,56 | 53% |
| | равные доли с трендом | 10,8% | 0,67 | 30% |

Тренд уменьшает просадки ценой роста. Это страховка, а не способ обогнать рынок. Преимущество по коэффициенту Шарпа не показано.

### 2. Помогает ли план на много шагов

Самый благоприятный случай, какой удалось придумать: цель на десять лет и выплаты 4% в год, акции и векселя, 171 дата начала с 1974 года. Многошаговая задача решена точно динамическим программированием. SDDP приближает то же решение и лучше быть не может; на четырёх датах это проверено с SDDP.jl.

| Соперник | Выигрыш многошагового плана внутри модели | На истории, 95% интервал |
|---|---:|---:|
| лучшая постоянная доля, выбирается заново каждый квартал | 0,0018 | 0,006 [0,001; 0,011] |
| лучшая постоянная доля, выбрана один раз | 0,008 | −0,004 [−0,015; 0,006] |
| одношаговая модель, которая не знает цели | 0,049 | 0,106 [0,053; 0,172] |

Знать цель важно. Планировать на 40 кварталов вперёд почти незачем. Порог полезности, записанный заранее, — 0,01 капитала.

**Ограничения.** Одна страна с необычно удачным столетием, во втором расчёте всего два актива, налоги не учтены.

## Run / запуск

```bash
cd portfolio/code
python3 c_portfolio.py
python3 d_goal.py 0.01
```
