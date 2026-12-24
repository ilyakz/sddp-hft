/-
  Утверждение 5. Смещение оценки по выборке сценариев.
  Диссертация: раздел razd:43, теорема th:saa, формула (eq:nt_saa), таблица tab:nt_saa
  (первые столбцы). Формализован нейтральный к риску критерий.
-/
import Common

namespace Diplom.T5

/-- Минимум `φ` по непустому конечному множеству решений, записанному как `x :: xs`. -/
def minOver {α : Type} (φ : α → Rat) : α → List α → Rat
  | x, [] => φ x
  | x, y :: ys => min (φ x) (minOver φ y ys)

/-- `minOver` есть настоящий минимум: достигается и является нижней гранью. -/
theorem minOver_spec {α : Type} (φ : α → Rat) (x : α) (xs : List α) :
    IsMinOf (fun u => u ∈ x :: xs) φ (minOver φ x xs) := by
  induction xs generalizing x with
  | nil => exact ⟨⟨x, by simp, rfl⟩, fun F hF => by simp at hF; subst hF; exact Rat.le_refl⟩
  | cons y ys ih =>
    obtain ⟨⟨u, hu, e⟩, hl⟩ := ih y
    constructor
    · by_cases h : φ x ≤ minOver φ y ys
      · exact ⟨x, by simp, by simp only [minOver]; grind⟩
      · exact ⟨u, List.mem_cons_of_mem _ hu, by simp only [minOver]; grind⟩
    · intro F hF
      simp only [minOver]
      rcases List.mem_cons.mp hF with h | h
      · subst h; grind
      · have := hl F h; grind

/-- Общий факт, на котором держится th:saa: среднее минимума не больше минимума среднего.
    `Z u k` есть значение решения `u` при исходе `k`, `w k ≥ 0` есть вес исхода `k < K`.
    Равенство суммы весов единице не понадобилось, поэтому в условие не включено. -/
theorem mean_min_le_min_mean {α : Type} (K : Nat) (w : Nat → Rat) (Z : α → Nat → Rat)
    (x : α) (xs : List α) (hw : ∀ k, k < K → 0 ≤ w k) :
    sumTo K (fun k => w k * minOver (fun u => Z u k) x xs)
      ≤ minOver (fun u => sumTo K (fun k => w k * Z u k)) x xs := by
  obtain ⟨⟨u, hu, e⟩, -⟩ := minOver_spec (fun u => sumTo K (fun k => w k * Z u k)) x xs
  rw [← e]
  apply sumTo_le
  intro k hk
  exact Rat.mul_le_mul_of_nonneg_left ((minOver_spec (fun u => Z u k) x xs).2 u hu) (hw k hk)

/-- Среднее `n` чисел. -/
def mean (n : Nat) (g : Nat → Rat) : Rat := sumTo n g / n

theorem mean_eq (n : Nat) (g : Nat → Rat) : mean n g = sumTo n (fun k => 1 / n * g k) := by
  rw [sumTo_mul, mean, Rat.div_def, Rat.div_def]; grind

/-- Смещение для конечного набора из `K` равновероятных выборок по `N` сценариев:
    `ξ k i` есть `i`-й сценарий выборки `k`, `P u s` есть затраты решения `u` в сценарии
    `s`, `μ u` есть истинное среднее. Если выборочное среднее каждого решения не смещено,
    то средний по выборкам оптимум не больше истинного оптимума. -/
theorem saa_bias_equiprobable {α σ : Type} (K N : Nat) (ξ : Nat → Nat → σ)
    (P : α → σ → Rat) (μ : α → Rat) (x : α) (xs : List α)
    (hunb : ∀ u, u ∈ x :: xs → mean K (fun k => mean N (fun i => P u (ξ k i))) = μ u) :
    mean K (fun k => minOver (fun u => mean N (fun i => P u (ξ k i))) x xs)
      ≤ minOver μ x xs := by
  obtain ⟨⟨u, hu, e⟩, -⟩ := minOver_spec μ x xs
  rw [← e, ← hunb u hu, mean_eq, mean_eq]
  apply sumTo_le
  intro k _
  have hK : (0 : Rat) ≤ 1 / K := by
    rcases Nat.eq_zero_or_pos K with h | h
    · subst h; decide +kernel
    · have := Rat.inv_pos.mpr (Rat.natCast_pos.mpr h)
      rw [Rat.div_def]; grind
  exact Rat.mul_le_mul_of_nonneg_left
    ((minOver_spec (fun u => mean N (fun i => P u (ξ k i))) x xs).2 u hu) hK

/-! Независимые выборки. Сценариев `S`, вероятность сценария `s < S` равна `p s`.
    Выборка длины `N` есть список номеров сценариев, её вероятность есть произведение
    вероятностей элементов. Здесь несмещённость уже не условие, а следствие. -/

/-- Среднее функции `g` от выборки `N` независимых сценариев: сумма по всем `S^N`
    выборкам с весами-произведениями, записанная рекурсивно по первому элементу. -/
def Ex (S : Nat) (p : Nat → Rat) : Nat → (List Nat → Rat) → Rat
  | 0, g => g []
  | N + 1, g => sumTo S (fun s => p s * Ex S p N (fun l => g (s :: l)))

/-- Сумма `φ` по элементам выборки. -/
def total (φ : Nat → Rat) : List Nat → Rat
  | [] => 0
  | s :: l => φ s + total φ l

section
variable {S : Nat} {p : Nat → Rat}

theorem Ex_congr {N : Nat} {g h : List Nat → Rat} (H : ∀ l, l.length = N → g l = h l) :
    Ex S p N g = Ex S p N h := by
  induction N generalizing g h with
  | zero => exact H [] rfl
  | succ N ih =>
    apply sumTo_congr
    intro s _
    rw [ih (fun l hl => H (s :: l) (by simp [hl]))]

theorem Ex_mono (hp : ∀ s, s < S → 0 ≤ p s) {N : Nat} {g h : List Nat → Rat}
    (H : ∀ l, l.length = N → g l ≤ h l) : Ex S p N g ≤ Ex S p N h := by
  induction N generalizing g h with
  | zero => exact H [] rfl
  | succ N ih =>
    apply sumTo_le
    intro s hs
    exact Rat.mul_le_mul_of_nonneg_left (ih (fun l hl => H (s :: l) (by simp [hl]))) (hp s hs)

theorem Ex_add (N : Nat) (g h : List Nat → Rat) :
    Ex S p N (fun l => g l + h l) = Ex S p N g + Ex S p N h := by
  induction N generalizing g h with
  | zero => rfl
  | succ N ih =>
    simp only [Ex, ih]
    rw [← sumTo_add]
    exact sumTo_congr (fun s _ => by grind)

theorem Ex_mul (N : Nat) (c : Rat) (g : List Nat → Rat) :
    Ex S p N (fun l => c * g l) = c * Ex S p N g := by
  induction N generalizing g with
  | zero => rfl
  | succ N ih =>
    simp only [Ex, ih]
    rw [← sumTo_mul]
    exact sumTo_congr (fun s _ => by grind)

theorem Ex_const (h1 : sumTo S p = 1) (N : Nat) (c : Rat) :
    Ex S p N (fun _ => c) = c := by
  induction N with
  | zero => rfl
  | succ N ih =>
    simp only [Ex, ih]
    have : sumTo S (fun s => p s * c) = c * sumTo S p := by
      rw [← sumTo_mul]; exact sumTo_congr (fun s _ => Rat.mul_comm _ _)
    rw [this, h1]; grind

theorem Ex_sumTo (h1 : sumTo S p = 1) (N n : Nat) (g : Nat → List Nat → Rat) :
    Ex S p N (fun l => sumTo n (fun i => g i l)) = sumTo n (fun i => Ex S p N (g i)) := by
  induction n with
  | zero => exact Ex_const h1 N 0
  | succ n ih => simp only [sumTo]; rw [Ex_add, ih]

/-- Среднее суммы `φ` по выборке равно `N·Eφ`. -/
theorem Ex_total (h1 : sumTo S p = 1) (N : Nat) (φ : Nat → Rat) :
    Ex S p N (total φ) = N * sumTo S (fun s => p s * φ s) := by
  induction N with
  | zero => simp [Ex, total]
  | succ N ih =>
    have a : ∀ s, Ex S p N (fun l => total φ (s :: l))
        = φ s + N * sumTo S (fun s => p s * φ s) := by
      intro s
      simp only [total]
      rw [Ex_add, Ex_const h1, ← ih]
    simp only [Ex, a]
    have b : ∀ c : Rat, sumTo S (fun s => p s * (φ s + c))
        = sumTo S (fun s => p s * φ s) + c * sumTo S p := by
      intro c
      rw [← sumTo_mul, ← sumTo_add]
      exact sumTo_congr (fun s _ => by grind)
    rw [b, h1, Rat.natCast_add]
    have c : ((1 : Nat) : Rat) = 1 := rfl
    rw [c]; grind

/-- Выборка с пропущенным `i`-м элементом распределена как выборка на единицу короче. -/
theorem Ex_eraseIdx (h1 : sumTo S p = 1) (N i : Nat) (hi : i ≤ N) (h : List Nat → Rat) :
    Ex S p (N + 1) (fun l => h (l.eraseIdx i)) = Ex S p N h := by
  induction N generalizing i h with
  | zero =>
    have : i = 0 := by omega
    subst this
    exact Ex_const h1 1 (h [])
  | succ N ih =>
    cases i with
    | zero =>
      have : ∀ c : Rat, sumTo S (fun s => p s * c) = c := by
        intro c
        have : sumTo S (fun s => p s * c) = c * sumTo S p := by
          rw [← sumTo_mul]; exact sumTo_congr (fun s _ => Rat.mul_comm _ _)
        rw [this, h1]; grind
      rw [Ex]
      simp only [List.eraseIdx_cons_zero]
      exact this _
    | succ i =>
      rw [Ex, Ex]
      apply sumTo_congr
      intro s _
      simp only [List.eraseIdx_cons_succ]
      rw [ih i (by omega) (fun l => h (s :: l))]
end

/-- Первый член суммы можно вынести отдельно. -/
theorem sumTo_succ_left (n : Nat) (g : Nat → Rat) :
    sumTo (n + 1) g = g 0 + sumTo n (fun i => g (i + 1)) := by
  induction n with
  | zero => simp only [sumTo]; grind
  | succ n ih => rw [sumTo, ih, sumTo]; grind

/-- Сумма по всем пропускам: каждый элемент встречается `N` раз из `N+1`. -/
theorem total_eraseIdx (φ : Nat → Rat) (l : List Nat) :
    sumTo l.length (fun i => total φ (l.eraseIdx i)) = (l.length - 1) * total φ l := by
  induction l with
  | nil => simp [sumTo, total]
  | cons s l ih =>
    rw [List.length_cons, sumTo_succ_left]
    simp only [List.eraseIdx_cons_zero, List.eraseIdx_cons_succ, total]
    rw [sumTo_add, sumTo_const, ih, Rat.natCast_add]
    have c : ((1 : Nat) : Rat) = 1 := rfl
    rw [c]; grind

/-- Оптимум по выборке `l`: `z = min_u (среднее P(u, ·) по выборке)`. -/
def zSample {α : Type} (P : α → Nat → Rat) (x : α) (xs : List α) (l : List Nat) : Rat :=
  minOver (fun u => total (P u) l / l.length) x xs

/-- Среднее значение оптимума по независимой выборке длины `N`: число `E z_N` из текста. -/
def Ez {α : Type} (S : Nat) (p : Nat → Rat) (P : α → Nat → Rat) (x : α) (xs : List α)
    (N : Nat) : Rat := Ex S p N (zSample P x xs)

/-- Настоящий оптимум `z* = min_u E P(u, ξ)`. -/
def zStar {α : Type} (S : Nat) (p : Nat → Rat) (P : α → Nat → Rat) (x : α) (xs : List α) :
    Rat := minOver (fun u => sumTo S (fun s => p s * P u s)) x xs

theorem div_mul_nat (a : Rat) (N : Nat) (hN : 0 < N) : a / N * N = a :=
  Rat.div_mul_cancel (by have := Rat.natCast_pos.mpr hN; grind)

theorem div_nat_eq (a : Rat) (N : Nat) : a / N = 1 / N * a := by
  rw [Rat.div_def, Rat.div_def]; grind

/-- Теорема th:saa, правое неравенство (eq:nt_saa): `E z_N ≤ z*` при любом `N ≥ 1`.
    Отличия от текста: множество решений `x :: xs` и множество сценариев конечны
    (в тексте компакт и произвольное распределение с конечным средним), числа
    рациональные. Выборки независимы, как в тексте; несмещённость не предполагается. -/
theorem saa_bias {α : Type} (S : Nat) (p : Nat → Rat) (P : α → Nat → Rat)
    (x : α) (xs : List α) (N : Nat) (hN : 0 < N)
    (hp : ∀ s, s < S → 0 ≤ p s) (h1 : sumTo S p = 1) :
    Ez S p P x xs N ≤ zStar S p P x xs := by
  obtain ⟨⟨u, hu, e⟩, -⟩ := minOver_spec (fun u => sumTo S (fun s => p s * P u s)) x xs
  unfold Ez zStar
  rw [← e]
  have a : Ex S p N (zSample P x xs) ≤ Ex S p N (fun l => 1 / N * total (P u) l) := by
    apply Ex_mono hp
    intro l hl
    have := (minOver_spec (fun u => total (P u) l / l.length) x xs).2 u hu
    simp only [zSample]
    rw [hl] at this ⊢
    exact Rat.le_trans this (div_nat_eq _ N ▸ Rat.le_refl)
  rw [Ex_mul, Ex_total h1] at a
  have b := div_mul_nat 1 N hN
  grind

/-- Теорема th:saa, левое неравенство (eq:nt_saa): `E z_N ≤ E z_{N+1}` при `N ≥ 1`.
    Доказательство то же, что в тексте: среднее по `N+1` наблюдению есть среднее из
    `N+1` средних с одним пропуском. Отличия те же, что в `saa_bias`. -/
theorem saa_monotone {α : Type} (S : Nat) (p : Nat → Rat) (P : α → Nat → Rat)
    (x : α) (xs : List α) (N : Nat) (hN : 0 < N)
    (hp : ∀ s, s < S → 0 ≤ p s) (h1 : sumTo S p = 1) :
    Ez S p P x xs N ≤ Ez S p P x xs (N + 1) := by
  have hNr : (0 : Rat) < N := Rat.natCast_pos.mpr hN
  have c : ((N + 1 : Nat) : Rat) = N + 1 := Rat.natCast_add N 1
  have key : Ex S p (N + 1) (fun l => sumTo (N + 1) (fun i => zSample P x xs (l.eraseIdx i)))
      ≤ Ex S p (N + 1) (fun l => (N + 1) * zSample P x xs l) := by
    apply Ex_mono hp
    intro l hl
    obtain ⟨⟨u, hu, e⟩, -⟩ := minOver_spec (fun u => total (P u) l / l.length) x xs
    have e' : zSample P x xs l = total (P u) l / l.length := e.symm
    have b1 : sumTo (N + 1) (fun i => zSample P x xs (l.eraseIdx i))
        ≤ sumTo (N + 1) (fun i => 1 / N * total (P u) (l.eraseIdx i)) := by
      apply sumTo_le
      intro i hi
      have hlen : (l.eraseIdx i).length = N := by
        rw [List.length_eraseIdx]; simp [hl, hi]
      have := (minOver_spec (fun u => total (P u) (l.eraseIdx i) / (l.eraseIdx i).length)
        x xs).2 u hu
      simp only [zSample]
      rw [hlen] at this ⊢
      exact Rat.le_trans this (div_nat_eq _ N ▸ Rat.le_refl)
    have b2 := total_eraseIdx (P u) l
    rw [hl, c] at b2
    rw [sumTo_mul, b2] at b1
    have b3 := div_mul_nat (total (P u) l) (N + 1) (by omega)
    have b4 := div_mul_nat 1 N hN
    rw [e', hl]
    rw [c] at b3 ⊢
    have b5 : 1 / (N : Rat) * ((N + 1 - 1) * total (P u) l) = total (P u) l := by
      have : (N : Rat) + 1 - 1 = N := by grind
      rw [this, ← Rat.mul_assoc, b4, Rat.one_mul]
    rw [b5] at b1
    grind
  rw [Ex_sumTo h1, Ex_mul] at key
  have k2 : sumTo (N + 1) (fun i => Ex S p (N + 1) (fun l => zSample P x xs (l.eraseIdx i)))
      = (N + 1) * Ez S p P x xs N := by
    rw [← c, ← sumTo_const]
    exact sumTo_congr (fun i hi => Ex_eraseIdx h1 N i (by omega) (zSample P x xs))
  rw [k2] at key
  exact Rat.le_of_mul_le_mul_left key (by grind)

/-- Теорема th:saa целиком для нейтрального к риску критерия:
    `E z_N ≤ E z_{N+1} ≤ z*`, `N = 1, 2, …`. -/
theorem saa {α : Type} (S : Nat) (p : Nat → Rat) (P : α → Nat → Rat)
    (x : α) (xs : List α) (N : Nat) (hN : 0 < N)
    (hp : ∀ s, s < S → 0 ≤ p s) (h1 : sumTo S p = 1) :
    Ez S p P x xs N ≤ Ez S p P x xs (N + 1) ∧ Ez S p P x xs (N + 1) ≤ zStar S p P x xs :=
  ⟨saa_monotone S p P x xs N hN hp h1, saa_bias S p P x xs (N + 1) (by omega) hp h1⟩

/-- Рынок без преимущества из абзаца перед таблицей tab:nt_saa: решения «не торговать»
    (0) и «торговать» (1), затраты `c ± 1` с равными вероятностями, `c = 0,1`.
    Значения `E z_N` при `N = 1, 2, 4` совпадают с первыми столбцами таблицы
    (в тексте указана обещанная прибыль `-E z_N`; `5/32 = 0,15625`), и `z* = 0`. -/
theorem no_edge_market :
    let p : Nat → Rat := fun _ => 1/2
    let P : Rat → Nat → Rat := fun u s => u * (if s = 0 then 1/10 - 1 else 1/10 + 1)
    zStar 2 p P 0 [1] = 0 ∧ Ez 2 p P 0 [1] 1 = -9/20 ∧ Ez 2 p P 0 [1] 2 = -9/40 ∧
      Ez 2 p P 0 [1] 4 = -5/32 := by
  decide +kernel

end Diplom.T5

#print axioms Diplom.T5.minOver_spec
#print axioms Diplom.T5.mean_min_le_min_mean
#print axioms Diplom.T5.saa_bias_equiprobable
#print axioms Diplom.T5.saa_bias
#print axioms Diplom.T5.saa_monotone
#print axioms Diplom.T5.saa
#print axioms Diplom.T5.no_edge_market
