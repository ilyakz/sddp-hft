/-
  Утверждение 4. Точность исполнения по слоям.
  Диссертация: раздел razd:33, определение def:layer, формула (eq:nt_kappa),
  теорема th:layers (пункты 1, 2 и 3). Статья: утверждение st:layers, формула (eq:layers).
  Отличие нумерации: слои здесь нумеруются с нуля, слой `j` отвечает позициям
  `[jΔ, (j+1)Δ)`; в тексте это слой `j+1`.
-/
import Common

namespace Diplom.T4

/-- Один слой: ширина `D = Δ > 0`, доля исполнения `ρ` из `[0,1]`, объём `v` из `[0,Δ]`.
    Ошибка замены `min(v, ρΔ)` на `ρ·v` лежит в `[0, Δ/4]`.
    Это последняя выкладка доказательства th:layers, пункт 2, с `θ = v/Δ`, `ξ = ρ`. -/
theorem one_layer (D ρ v : Rat) (hD : 0 < D) (h0 : 0 ≤ ρ) (h1 : ρ ≤ 1)
    (hv : 0 ≤ v) (hv1 : v ≤ D) :
    0 ≤ min v (ρ * D) - ρ * v ∧ min v (ρ * D) - ρ * v ≤ D / 4 := by
  have a1 := Rat.mul_nonneg h0 (b := D - v) (by grind)
  have a2 := Rat.mul_nonneg hv (b := 1 - ρ) (by grind)
  have a3 := Rat.mul_nonneg (Rat.le_of_lt hD) (sq_nonneg (ρ - 1/2))
  have a4 : v ≤ ρ * D → 0 ≤ (ρ * D - v) * (1 - ρ) :=
    fun h => Rat.mul_nonneg (by grind) (by grind)
  have a5 : ρ * D ≤ v → 0 ≤ (v - ρ * D) * ρ :=
    fun h => Rat.mul_nonneg (by grind) (by grind)
  constructor <;> grind

/-- Доля исполнения слоя `j` (нумерация с нуля) при накопленной комнате `X`,
    формула (eq:nt_kappa). -/
def kappa (D X : Rat) (j : Nat) : Rat := min 1 (max 0 ((X - j * D) / D))

/-- Объём заявки `V = Σ v_j`. -/
def volume (J : Nat) (v : Nat → Rat) : Rat := sumTo J v

/-- Исполненный объём в модели `F̂ = Σ κ_j(X)·v_j`. -/
def filled (D X : Rat) (J : Nat) (v : Nat → Rat) : Rat :=
  sumTo J (fun j => kappa D X j * v j)

/-- Слои допустимы: `0 ≤ v_j ≤ Δ`. -/
def Bounded (D : Rat) (J : Nat) (v : Nat → Rat) : Prop := ∀ j, j < J → 0 ≤ v j ∧ v j ≤ D

/-- Слои заполнены по порядку: из `v_{j+1} > 0` следует `v_j = Δ`. -/
def Ordered (D : Rat) (J : Nat) (v : Nat → Rat) : Prop :=
  ∀ j, j + 1 < J → 0 < v (j + 1) → v j = D

/-- Три случая для доли исполнения: слой не достигнут, пройден целиком, пройден частично. -/
theorem kappa_cases (D X : Rat) (j : Nat) (hD : 0 < D) :
    0 ≤ kappa D X j ∧ kappa D X j ≤ 1 ∧
    (X ≤ j * D → kappa D X j = 0) ∧ ((j + 1) * D ≤ X → kappa D X j = 1) ∧
    (j * D ≤ X → X ≤ (j + 1) * D → kappa D X j * D = X - j * D) := by
  have e : (X - j * D) / D * D = X - j * D := Rat.div_mul_cancel (by grind)
  unfold kappa
  generalize (X - j * D) / D = r at *
  have a : r ≤ 0 ∨ 0 < r := by grind
  have b : r ≤ 1 ∨ 1 < r := by grind
  have a1 : 0 < r → 0 < r * D := fun h => Rat.mul_pos h hD
  have a2 : r ≤ 0 → 0 ≤ (-r) * D := fun h => Rat.mul_nonneg (by grind) (Rat.le_of_lt hD)
  have b1 : 1 < r → 0 < (r - 1) * D := fun h => Rat.mul_pos (by grind) hD
  have b2 : r < 1 → 0 < (1 - r) * D := fun h => Rat.mul_pos (by grind) hD
  refine ⟨by grind, by grind, ?_, ?_, ?_⟩ <;> grind

/-- Вклад слоя, добавленного к `j` полным слоям: `κ_j(X)·Δ` есть приращение `min(X, ·)`. -/
theorem kappa_step (D X : Rat) (j : Nat) (hD : 0 < D) :
    min X (j * D) + kappa D X j * D = min X (((j + 1 : Nat) : Rat) * D) := by
  obtain ⟨-, -, h0, h1, h2⟩ := kappa_cases D X j hD
  rw [Rat.natCast_add]
  have c : ((1 : Nat) : Rat) = 1 := rfl
  rw [c]
  by_cases a : X ≤ j * D
  · rw [h0 a]; grind
  · by_cases b : (j + 1) * D ≤ X
    · rw [h1 b]; grind
    · rw [h2 (by grind) (by grind)]; grind

/-- «Сумма по j ≤ q равна min(X, qΔ)» (доказательство пункта 1). -/
theorem kappa_sum (D X : Rat) (J : Nat) (hD : 0 < D) (hX : 0 ≤ X) :
    sumTo J (fun j => kappa D X j * D) = min X (J * D) := by
  induction J with
  | zero =>
    have c : ((0 : Nat) : Rat) = 0 := rfl
    simp only [sumTo, c]; grind
  | succ n ih => rw [← kappa_step D X n hD, ← ih, sumTo]

/-- Строение упорядоченной заявки: `i` полных слоёв и остаток `t` из `[0,Δ)`. -/
theorem ordered_form (D X : Rat) (J : Nat) (v : Nat → Rat) (hD : 0 < D) (hX : 0 ≤ X)
    (hb : Bounded D J v) (ho : Ordered D J v) :
    ∃ (i : Nat) (t : Rat), 0 ≤ t ∧ t < D ∧ volume J v = i * D + t ∧
      filled D X J v = min X (i * D) + kappa D X i * t := by
  suffices H : (volume J v = J * D ∧ filled D X J v = min X (J * D)) ∨
      ((∃ k, J = k + 1 ∧ v k < D) ∧ ∃ (i : Nat) (t : Rat), 0 ≤ t ∧ t < D ∧
        volume J v = i * D + t ∧ filled D X J v = min X (i * D) + kappa D X i * t) by
    rcases H with ⟨h1, h2⟩ | ⟨-, h⟩
    · exact ⟨J, 0, Rat.le_refl, hD, by grind, by grind⟩
    · exact h
  induction J with
  | zero =>
    left
    have c : ((0 : Nat) : Rat) = 0 := rfl
    simp only [volume, filled, sumTo, c]
    grind
  | succ n ih =>
    have hn := hb n (by omega)
    have ih := ih (fun j hj => hb j (by omega)) (fun j hj => ho j (by omega))
    simp only [volume, filled, sumTo] at ih ⊢
    rcases ih with ⟨h1, h2⟩ | ⟨⟨k, hk, hlt⟩, i, t, ht0, ht1, h1, h2⟩
    · rw [h1, h2]
      by_cases full : v n = D
      · left
        rw [full]
        refine ⟨?_, kappa_step D X n hD⟩
        have c : ((n + 1 : Nat) : Rat) = n + 1 := Rat.natCast_add n 1
        rw [c]; grind
      · right
        exact ⟨⟨n, rfl, by grind⟩, n, v n, hn.1, by grind, rfl, rfl⟩
    · right
      subst hk
      have hz : v (k + 1) = 0 := by
        have := ho k (by omega)
        grind
      refine ⟨⟨k + 1, rfl, by grind⟩, i, t, ht0, ht1, ?_, ?_⟩
      · rw [h1, hz]; grind
      · rw [h2, hz]; grind

/-- Теорема th:layers, пункт 2. Для заявки из любого числа `J` слоёв, заполненных по
    порядку, `0 ≤ min(V,X) - F̂ ≤ Δ/4`. Константа относится ко всей заявке.
    Условие `X ≥ 0` в тексте подразумевается: накопленная комната есть сумма объёмов.
    Отличие от текста: числа рациональные. -/
theorem layers_error (D X : Rat) (J : Nat) (v : Nat → Rat) (hD : 0 < D) (hX : 0 ≤ X)
    (hb : Bounded D J v) (ho : Ordered D J v) :
    0 ≤ min (volume J v) X - filled D X J v ∧
    min (volume J v) X - filled D X J v ≤ D / 4 := by
  obtain ⟨i, t, h0, h1, hV, hF⟩ := ordered_form D X J v hD hX hb ho
  obtain ⟨k0, k1, c0, c1, c2⟩ := kappa_cases D X i hD
  rw [hV, hF]
  by_cases a : X ≤ i * D
  · rw [c0 a]; grind
  · by_cases b : (i + 1) * D ≤ X
    · rw [c1 b]; grind
    · have e := c2 (by grind) (by grind)
      have o := one_layer D (kappa D X i) t hD k0 k1 h0 (Rat.le_of_lt h1)
      rw [e] at o
      grind

/-- Теорема th:layers, пункт 2, вторая фраза: ошибка отлична от нуля, только когда
    `V` и `X` лежат строго внутри одного и того же слоя. -/
theorem layers_error_where (D X : Rat) (J : Nat) (v : Nat → Rat) (hD : 0 < D) (hX : 0 ≤ X)
    (hb : Bounded D J v) (ho : Ordered D J v)
    (hne : min (volume J v) X - filled D X J v ≠ 0) :
    ∃ i : Nat, i * D < volume J v ∧ volume J v < (i + 1) * D ∧
      i * D < X ∧ X < (i + 1) * D := by
  obtain ⟨i, t, h0, h1, hV, hF⟩ := ordered_form D X J v hD hX hb ho
  obtain ⟨-, -, c0, c1, c2⟩ := kappa_cases D X i hD
  rw [hV, hF] at hne
  have a : ¬ X ≤ i * D := by
    intro a; rw [c0 a] at hne; grind
  have b : ¬ (i + 1) * D ≤ X := by
    intro b; rw [c1 b] at hne; grind
  have c : t ≠ 0 := by
    intro c; subst c; grind
  exact ⟨i, by grind, by grind, by grind, by grind⟩

/-- Теорема th:layers, пункт 1: если `V = qΔ` при целом `q` и слои заполнены по порядку,
    то `F̂ = min(V,X)`. -/
theorem layers_exact (D X : Rat) (J q : Nat) (v : Nat → Rat) (hD : 0 < D) (hX : 0 ≤ X)
    (hb : Bounded D J v) (ho : Ordered D J v) (hq : volume J v = q * D) :
    filled D X J v = min (volume J v) X := by
  apply Classical.byContradiction
  intro hne
  obtain ⟨i, h1, h2, -, -⟩ := layers_error_where D X J v hD hX hb ho (by grind)
  rw [hq] at h1 h2
  have a := Rat.lt_of_mul_lt_mul_right h1 (Rat.le_of_lt hD)
  have b := Rat.lt_of_mul_lt_mul_right h2 (Rat.le_of_lt hD)
  have c : ((i + 1 : Nat) : Rat) = i + 1 := Rat.natCast_add i 1
  rw [← c] at b
  have a' := Rat.natCast_lt_natCast.mp a
  have b' := Rat.natCast_lt_natCast.mp b
  omega

/-- Теорема th:layers, пункт 2, последняя фраза: константа `Δ/4` достигается при
    `V = X = (q + 1/2)Δ`, то есть при `q` полных слоях и слое, заполненном наполовину. -/
theorem layers_error_attained (D : Rat) (q : Nat) (hD : 0 < D) :
    ∃ v : Nat → Rat, Bounded D (q + 1) v ∧ Ordered D (q + 1) v ∧
      volume (q + 1) v = (q + 1/2) * D ∧
      min (volume (q + 1) v) ((q + 1/2) * D)
        - filled D ((q + 1/2) * D) (q + 1) v = D / 4 := by
  have hq : (0 : Rat) ≤ q := Rat.natCast_nonneg
  have hqD := Rat.mul_nonneg hq (Rat.le_of_lt hD)
  refine ⟨fun j => if j < q then D else D / 2, ?_, ?_, ?_⟩
  · intro j _; grind
  · intro j hj _
    have : j < q := by omega
    simp [this]
  · have hs : sumTo q (fun j => if j < q then D else D / 2) = q * D := by
      rw [← sumTo_const]
      exact sumTo_congr (fun i hi => by simp [hi])
    have hf : sumTo q (fun j => kappa D ((q + 1/2) * D) j * (if j < q then D else D / 2))
        = min ((q + 1/2) * D) (q * D) := by
      rw [← kappa_sum D _ q hD (by grind)]
      exact sumTo_congr (fun i hi => by simp [hi])
    have hk := (kappa_cases D ((q + 1/2) * D) q hD).2.2.2.2 (by grind) (by grind)
    have hV : volume (q + 1) (fun j => if j < q then D else D / 2) = (q + 1/2) * D := by
      simp only [volume, sumTo, hs, Nat.lt_irrefl, ite_false]; grind
    refine ⟨hV, ?_⟩
    rw [hV]
    simp only [filled, sumTo, hf, Nat.lt_irrefl, ite_false]
    grind

/-- Теорема th:layers, пункт 3: при ЛЮБОМ заполнении слоёв
    `0 ≤ min(V,X) - F̂ ≤ V̄/2`, где `V̄ = JΔ`. -/
theorem layers_any_order (D X : Rat) (J : Nat) (v : Nat → Rat) (hD : 0 < D) (hX : 0 ≤ X)
    (hb : Bounded D J v) :
    0 ≤ min (volume J v) X - filled D X J v ∧
    min (volume J v) X - filled D X J v ≤ J * D / 2 := by
  have k := fun j => kappa_cases D X j hD
  have s1 : filled D X J v ≤ volume J v := sumTo_le (fun j hj => by
    have := Rat.mul_nonneg (a := 1 - kappa D X j) (b := v j)
      (by have := (k j).2.1; grind) (hb j hj).1
    grind)
  have s2 : filled D X J v ≤ sumTo J (fun j => kappa D X j * D) := sumTo_le (fun j hj =>
    Rat.mul_le_mul_of_nonneg_left (hb j hj).2 (k j).1)
  have s3 : sumTo J (fun j => (v j + kappa D X j * D) - D) ≤ filled D X J v :=
    sumTo_le (fun j hj => by
      have := Rat.mul_nonneg (a := 1 - kappa D X j) (b := D - v j)
        (by have := (k j).2.1; grind) (by have := (hb j hj).2; grind)
      grind)
  have s4 : 0 ≤ filled D X J v :=
    sumTo_nonneg (fun j hj => Rat.mul_nonneg (k j).1 (hb j hj).1)
  have s5 : volume J v ≤ J * D := by
    rw [← sumTo_const]; exact sumTo_le (fun j hj => (hb j hj).2)
  rw [sumTo_sub, sumTo_add, sumTo_const, kappa_sum D X J hD hX] at s3
  rw [kappa_sum D X J hD hX] at s2
  have hV : volume J v = sumTo J v := rfl
  rw [← hV] at s3
  constructor <;> grind

/-- Теорема th:layers, пункт 3, последняя фраза: при чётном `J = 2r` граница `V̄/2`
    достигается, если заполнены только верхние `r` слоёв и `X = V̄/2`. -/
theorem layers_any_order_attained (D : Rat) (r : Nat) (hD : 0 < D) :
    ∃ v : Nat → Rat, Bounded D (r + r) v ∧
      min (volume (r + r) v) (r * D) - filled D (r * D) (r + r) v
        = ((r + r : Nat) : Rat) * D / 2 := by
  have hr : (0 : Rat) ≤ r := Rat.natCast_nonneg
  have hrD := Rat.mul_nonneg hr (Rat.le_of_lt hD)
  refine ⟨fun j => if j < r then 0 else D, fun j _ => by grind, ?_⟩
  have hV : ∀ m : Nat, volume (r + m) (fun j => if j < r then 0 else D) = m * D := by
    intro m
    induction m with
    | zero =>
      have c : ((0 : Nat) : Rat) = 0 := rfl
      have : sumTo r (fun j => if j < r then 0 else D) = r * 0 := by
        rw [← sumTo_const]; exact sumTo_congr (fun i hi => by simp [hi])
      simp only [volume, Nat.add_zero, this, c]; grind
    | succ m ih =>
      have c : ((m + 1 : Nat) : Rat) = m + 1 := Rat.natCast_add m 1
      simp only [volume] at ih
      simp only [volume, sumTo, c]; grind
  have hF : filled D (r * D) (r + r) (fun j => if j < r then 0 else D) = 0 := by
    have : filled D (r * D) (r + r) (fun j => if j < r then 0 else D)
        = sumTo (r + r) (fun _ => 0) := by
      apply sumTo_congr
      intro i _
      by_cases h : i < r
      · simp [h]
      · have h1 : (r : Rat) ≤ i := Rat.natCast_le_natCast.mpr (by omega)
        have h2 := Rat.mul_le_mul_of_nonneg_right h1 (Rat.le_of_lt hD)
        simp [h, (kappa_cases D (r * D) i hD).2.2.1 h2]
    rw [this, sumTo_const]; grind
  have c : ((r + r : Nat) : Rat) = r + r := Rat.natCast_add r r
  rw [hV r, hF, c]
  grind

end Diplom.T4

#print axioms Diplom.T4.one_layer
#print axioms Diplom.T4.layers_exact
#print axioms Diplom.T4.layers_error
#print axioms Diplom.T4.layers_error_where
#print axioms Diplom.T4.layers_error_attained
#print axioms Diplom.T4.layers_any_order
#print axioms Diplom.T4.layers_any_order_attained
