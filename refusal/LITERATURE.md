# Models examined for the paper

How published models write the executed or activated volume. This is the list behind the paragraph "How often it occurs" of the [paper](../paper/paper_en.pdf). The review is not systematic: it follows references and searches made in December 2026, mostly in English. The notes were compiled with Claude Code. Where only an abstract or a second-hand description was available, the table says so.

**Result.** Among 47 models of electricity trading and 14 models of exchange trading we found none in which the right to refuse was granted unintentionally. Some models let the optimizer choose the executed volume after the outcome is known, and their authors say so. In airline revenue management two models use inequalities only.

## Electricity: day-ahead market and hydropower

| Model | How the executed volume is written | Read |
|---|---|---|
| Fleten & Kristoffersen, EJOR 181 (2007) | Fixed P_i; y_s = linear interpolation of x_i, x_{i+1} at p_s, equality | second-hand, via later papers |
| Löhndorf, Wozabal & Minner, Oper. Res. 61 (2013) | Eq. (3): y_sh = X_{h,i-1} + (X_hi - X_{h,i-1})/(P_hi - P_{h,i-1})*(p_sh - P_{h,i-1}), equality; Eq. (4) monotone | full (2011 preprint) |
| Löhndorf & Wozabal, Oper. Res. 71 (2023) | Market orders, no price limit: day-ahead position y_1 is accepted with certainty, reward p_1'y_1 (Eq. 12) | full (submitted manuscript) |
| Boomsma, Juul & Fleten, EJOR 238 (2014) | Eq. (1): y_ts = x_its if P_it <= p_ts < P_{i+1,t} (or interpolation); Eq. (5): up-regulation y = x_it if price in the step and the system is up-regulated, else 0. All equalities | full (accepted manuscript) |
| Klæboe, Braathen, Eriksrud & Fleten, TOP 30 (2022) | Day-ahead Eq. (1): interpolation equality. Balancing Eq. (4): 0 <= y_mts <= nu_mts, nu = random market volume, y chosen AFTER price and volume are seen | full |
| Aasgård, Energy Systems 13 (2020/2022) | Eq. (1): y_mts <= V_mts, V random; Eq. (3): sum_m y = production +/- penalised deviations; Eq. (5) optional non-anticipativity of y | full |
| Aasgård, Naversen, Fodstad & Skjelbred, Energy Systems 9 (2017/2018) | No bid variable: Eq. (5) y_ts <= y_ts+ if p_ts < p_ts+; Eq. (6) equality if prices are equal. Accepted volume = production | full |
| Alnæs, Grøndahl, Fleten & Boomsma, IJSEPM 7 (2015) | Interpolation between price points | full |
| Engmark & Sandven, NTNU thesis (2017); Engmark, Sandven, Fleten & Klæboe, EEM (2018) | Intraday: accepted volume = sum_k Pi_sk * x_shk, Pi = precomputed "acceptance share"; Eq. (5.4) equality with production. Balancing: Eq. (5.3) abs(y) <= abs(V_sh) | full (both) |
| Schindler, Rujeerapaiboon, Kuhn & Wiesemann, arXiv 2103.02806 (2021/2022) | s_t + k_u*rho_u*u_t - k_v*rho_v*v_t = generation - pumping (problem (3)), equality almost surely; rho = exogenous random activated fraction | full |
| Seifert, Kraft, Bakker & Fleten, arXiv 2406.08390 (2024/2025), battery | Eq. (6): y_f = sum_n 1{P_n <= p}*(x_n - x_{n-1}), equality; bids are state variables | full (v3) |
| Wozabal & Rameseder, EJOR 280 (2020) | Seifert et al. say their model follows this paper's bid functions on discrete price levels | abstract + second-hand |
| Miskiw, Kraft & Fleten, Energy Economics 144 (2025) | Binary acceptance PARAMETERS beta computed from bid level vs scenario price; traded volume = sum beta*x (Eqs. 1, 3-5) | full |
| Hankimaa, Oliveira & Fanzeres, EEM (2025) | Eq. (3) interpolation equality; Eq. (4) reserve = sum of cleared offers; reserve assumed never activated | full |
| Finnah, Gönsch & Ziel, EJOR 301 (2022) | Self-schedule bids: always accepted. Appendix A: acceptance indicator computed from bid price vs clearing price | full (author version, targeted reading) |
| Flach, Barroso & Pereira, IET GTD 4 (2010) | Price-maker; revenue R(e) of the volume sold, replaced by a concave overestimator: e = sum a_n*E_n, sum a_n = 1 | abstract + second-hand, via later papers |
| Steeger, PhD thesis, Colorado School of Mines (2014); papers in IISE Trans. 47 (2015), EJOR 257 (2017), IISE Trans. 50 (2018) | Price-maker bids at ZERO price, so the whole bid is dispatched: e = production (3.5); R(e) by SOS2 (3.7)-(3.10) | full (thesis) |
| Dias Garcia & Street et al., arXiv 2403.07270 (2024) | Bid clearing problem (24)-(27): 0 <= q <= e; revenue pi(e)*e replaced by its convex hull (29)-(30) | full (v2, targeted reading) |
| Philpott, Wahid & Bonnans, MIDAS (preprint 2016; Math. Program. 2020) | Action taken after the price is seen; revenue p*g(v); offers read off the policy | full (2016 preprint, targeted reading) |
| Hjelmeland, Zou, Helseth & Ahmed, IEEE Trans. Sust. Energy (2018) | All energy sold at p, no bid | full |
| Helseth, Mo, Hågenvik & Schäffer, J. Water Res. Plan. Manage. 148 (2022) | Discharge allowed only above a level: q <= gamma*Qmax, v >= gamma*Vthr, gamma relaxed to [0,1] | full |
| Litlabø, Aaslid, Riise & Haugland, Energy Systems (2023) | Overflow q_S bounded by a function of level; LP lets q_S > 0 below full reservoir; binaries (13)-(14) fix it | full |

## Electricity: intraday market, reserves and storage

| Model | How the executed volume is written | Read |
|---|---|---|
| Shinde, Kouveliotis-Lysikatos & Amelin 2022 (IEEE TSTE), read as ch. 5 of the Shinde thesis 2023 | "Immediate" model: v1 = min(B1, s1), (5.11); next levels min(sum B - sum s, s_p), (5.12); v = max(.,0), (5.13). "Partial" model: leftover order is carried over, k_t = s_t + k_{t-1} - v_{t-1}, (5.14); v = max(min(f,k),0), (5.15)-(5.17). Cross-border: v = min(B, s, L), (5.18). All kept as equalities by Big-M binaries | full (thesis) |
| Shinde & Aravena 2026 (EJOR 328(3)) | Lower level = market matching, max sum (P_j - P_i) s_ij s.t. sum_i s_ij <= B_j (40), sum_j s_ij <= S_i (41); block orders sum_j s_j = S u with binary u (42), (47). Optimality conditions put into the upper level | full |
| Boukas et al. 2021 (arXiv 2004.05940) | Assumption 4: agent is an aggressor; action a_j in [0,1] is the fraction taken of existing order j | full |
| Bertrand & Papavasiliou, "An Analysis of Threshold Policies for Trading in Continuous Intraday Electricity Markets" | Accept an existing buy (sell) bid if its price is above (below) a threshold | full; the 2019/2020 journal paper on storage was not read |
| Schaurecker, Wozabal, Loehndorf & Staake 2025 (arXiv 2504.06932) | 0 <= q_i <= Q_i for each visible order i; result sent as fill-or-kill | full |
| Chancelier et al. 2025/2026 (arXiv 2512.08422; Comput. Manag. Sci.) | Buys or sells u at convex cost S_t(u) built from the current book, (1), (7) | full (arxiv) |
| Glas et al. 2020 (preprint) | Trading rate with half-spread and impact; footnote says market orders, not limit orders | full |
| Aid, Gruet & Pham 2016 (arXiv 1501.04575) | Trading rate with price impact | full (skimmed) |
| Kuppelwieser & Wozabal, weather trading (preprint) | "Patient" strategy posts limit orders on top of the book, partial fills simulated on order-level data, leftover closed by a market order | full (preprint) |
| Maekelae 2024 (Aalto MSc thesis) | Intraday and mFRR: 0 <= U <= eps, eps = random market volume, (16), (19); quantity chosen in the node where price, own generation and volume are known | full |
| Naversen, Farahmand & Helseth 2019 (arXiv 1903.04805) | Balancing-stage power balance contains the net-load deviation Delta, shedding and spilling at penalty cost, (25) | full |
| Gade et al. 2023 (arXiv 2309.01987) | p_act + s >= p_res * 1{bid accepted}, (6); s = undelivered, penalised; p_act <= p_res, (9j); product linearised with binary g, (7a)-(7e) | full |
| Pavic, Pandzic & Capuder 2020 (arXiv 2012.11158) | Activated energy = A * reserve, A in [0,1], enters the energy balance (D-7), (D-9); limits checked for full activation (D-10), (D-11) | full |
| Nolzen et al. 2022 (arXiv 2212.12507) | Requested power enters the balance as s_ep * BP with binary scenario parameter s_ep, (25) | full |
| Zahraoui et al. 2026 (arXiv 2609.18349) | SOE_{t+1} = SOE_t + eta(p_ch + gamma_dn r_dn) - (p_dis + gamma_up r_up)/eta, (8); full-delivery buffers (9)-(10) | full |
| K. Pandzic et al. 2020 (Energies 13, 6629) | Lower level (system operator): sum of activated = need per scenario, (15)-(16); q_act <= q_cap*dt, (23)-(24); battery state follows q_act, (6) | full |
| Rintamaeki, Siddiqui & Salo 2020 (EJOR 284(3)) | Lower level: demand equality (12), (17); g <= offer (13) | full |
| Hameed & Traeholt 2025 (arXiv 2506.08472) | Acceptance binary tied to the price threshold by two Big-M constraints; penalty if not delivered | full (skimmed) |
| Kraft, Russo, Keles & Bertsch 2023 (EJOR 308(1)) | Accepted volume = beta * bid, beta binary from prices, (3), (6), (51); energy activation left out | full (working paper) |
| Hjelmeland et al. 2019 (Energies 12, 189) | Reserve capacity limited by unit headroom, (4)-(5); no activated energy | full |
| Zhang, Ridinger & Wozabal 2025 (arXiv 2510.03209) | Energy drift from frequency data added to the state, (3); if limits are broken, forced repair trades | full (skimmed) |
| Gross & Pflug 2016 (Energy Systems), swing option seller | Buyer's exercise = solution of the buyer's own problem, inserted into the seller's | full (skimmed) |
| Akersveen & Graabak 2018, "A Multistage Stochastic Optimization Model for Trading on the German Intraday Power Market" | v = Xi * x, Xi in {0,1} random per scenario, (4.2.13)-(4.2.14); x <= book volume, (4.2.11)-(4.2.12). All or nothing, order lives one stage | full (model chapters, appendix a) |
| Kaarvik & Andreassen 2025, "Development of an Algorithm for Automated Trading of Reservoir Hydropower..." | No optimisation of posted orders. Rule: answer an incoming order with an opposite order of own chosen volume | full (method chapters) |
| Helseth, Fodstad & Mo 2016 (IEEE TSTE) | SDP/SDDP. Capacity sold a week earlier is a state variable and an obligation: sum_h r_kh = c_b, equality (5); water sufficient for up-regulation, (8) | full (model section) |

## Exchange trading

| Model | How the executed volume is written | Read |
|---|---|---|
| Cont & Kukanov, order placement across venues, arXiv v4 2014, Quant. Finance 17(1) 2017 | True min: F_k = min((xi_k - Q_k)+, L_k), eq. (1) | full |
| Kumaresan & Krejic, atomic orders, preprint 2009, Comput. Optim. Appl. | Expected fill as an equality: H_i(q) = q * F_i(q), F_i = fill probability, eq. (7), (13) | full |
| Kumaresan & Krejic, two venues, preprint 2013, Ann. Oper. Res. 229 (2015) | Same H_i(q) = q F_i(q), eq. (7), (11), (12); bilevel NLP (14)-(18) | full (sections 2-3) |
| McAuliffe, ..., Bertsekas, Tsagaris, MPC for trade execution, 2026 | Expected fill as an equality: m = q_t + pi'u - s_{t+1}, QP (3.1), plus fill covariance constraint u'Sigma u <= beta | full |
| Baldacci & Manziuk, liquidity pools, 2020 | Random executed proportion: fill = l^n * eps^n, eps in [0,1], eq. (2.1) | full (section 2) |
| Fan et al., Uniswap v3 liquidity provision, 2022 | PnL(l, P) linear in l for every price path P, eq. (3.9), Prop. 6 | full (sections 3-4) |
| Guilbaud & Pham, pro-rata market, 2012 | Executed volume is exogenous (compound Poisson), eq. (2.3)-(2.5) | full (sections 2, 5) |
| Moallemi & Yuan, queue position value, 2017 | Value V(q, delta) = alpha(q) delta - beta(q), eq. (5) | full (main results) |
| Guo, de Larrard & Ruan; Ruan's thesis (Berkeley 2015) | Filled with prob. 1, 0 or q depending on the path | full for the thesis section 2.4, abstract for the article |
| Hult & Kiessling, Markov chain LOB, 2010 | MDP on the whole book | snippet + description in Ruan's thesis |
| Laruelle, Lehalle & Pages, dark pools, 2009-2011 | True min: E min(r_i V, D_i), eq. (2.2) | full (sections 2, 8) |
| Angeris, Chitra, Evans & Boyd, CFMM routing, 2021-2022 | Equality phi(R + gamma D - L) = phi(R) relaxed to >= | full (section 2) |
| Schaurecker, Wozabal, Lohndorf & Staake, battery trading in the intraday LOB, 2025-2026 | 0 <= q_i <= Q_i, eq. (4) | full (section 3) |
| Walther (Gnosis), batch auction clearing, 2018 | NLP: x_i <= limit amount and price condition; MIP: binary z_i | partial |

## Airline revenue management

| Model | How the executed volume is written | Read |
|---|---|---|
| Möller, Römisch & Weber 2004, protection levels on a scenario tree | (1 - gamma) B_t <= P_(t-1) (2); b_t <= d_t (4); B_t = B_(t-1) + b_t (3) | full (model), [MoRW04](https://www.mathematik.hu-berlin.de/~romisch/papers/MoRW04.pdf) |
| Möller, Römisch & Weber 2008 | b_t = min{.} (2), then B_t <= B_t^aux (6), b_t <= d_t (7) and "(6) or (7) are active" (8), modelled with binaries | full (model), [MoRW08](https://www.mathematik.hu-berlin.de/~romisch/papers/MoRW08.pdf) |
| Escudero, Monge, Romero Morales & Wang 2009, model DEM_P | B^g = B^rho(g) + b^g (3.2); B^g <= P^rho(g) (3.3); 0 <= b^g <= d^g (3.5) | full (model), [optimization-online 2498](https://optimization-online.org/wp-content/uploads/2009/12/2498.pdf) |
