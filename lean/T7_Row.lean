/- Гарантия для одной строки. Замена `F ≥ v·x/X` ошибается на одном сценарии не больше чем на `x(1 - x/X)`,
    поэтому потеря её решения не больше `Σ p·max(q,0)·x(1 - x/X)`. Если спрос бывает только «всё или ничего», строка точна.
    Чтобы не делить, всё умножено на `X > 0`. -/
import T6_Option
namespace Diplom.T7
open Diplom

/-- На одном сценарии: `X·min(v,x) - v·x ≤ x·(X - x)` при `0 ≤ v ≤ X`, `0 ≤ x ≤ X`. -/
theorem row_gap (v x X : Rat) (_hv : 0 ≤ v) (_hvX : v ≤ X) (hx : 0 ≤ x) (hxX : x ≤ X) :
    X * min v x - v * x ≤ x * (X - x) := by
  rcases Rat.le_total (a := v) (b := x) with h | h
  · have h1 : min v x = v := by grind
    have h2 : 0 ≤ (x - v) * (X - x) := Rat.mul_nonneg (by grind) (by grind)
    rw [h1]; grind
  · have h1 : min v x = x := by grind
    have h2 : 0 ≤ x * (v - x) := Rat.mul_nonneg hx (by grind)
    rw [h1]; grind

/-- Строка не завышает исполнение: `v·x ≤ X·min(v,x)`. -/
theorem row_below (v x X : Rat) (hv : 0 ≤ v) (hvX : v ≤ X) (hx : 0 ≤ x) (hxX : x ≤ X) :
    v * x ≤ X * min v x := by
  rcases Rat.le_total (a := v) (b := x) with h | h
  · have h1 : min v x = v := by grind
    have h2 : 0 ≤ v * (X - x) := Rat.mul_nonneg hv (by grind)
    rw [h1]; grind
  · have h1 : min v x = x := by grind
    have h2 : 0 ≤ x * (X - v) := Rat.mul_nonneg hx (by grind)
    rw [h1]; grind

/-- «Всё или ничего»: при `x = 0` и `x = X` строка точна. -/
theorem row_exact (v x X : Rat) (hv : 0 ≤ v) (hvX : v ≤ X) (h : x = 0 ∨ x = X) :
    X * min v x = v * x := by
  rcases h with h | h
  · subst h; have h1 : min v 0 = 0 := by grind
    rw [h1]; grind
  · subst h; have h1 : min v x = v := by grind
    rw [h1]; grind

/-- Потеря решения модели: если `h ≤ f ≤ h + B` на допустимых решениях и `vh` минимизирует `h`, то `f vh ≤ f v + B`. -/
theorem decision_loss {α : Type} (S : α → Prop) (f h : α → Rat) (B : Rat) (vh v : α)
    (hlow : ∀ u, S u → h u ≤ f u) (hup : ∀ u, S u → f u ≤ h u + B) (hmin : ∀ u, S u → h vh ≤ h u)
    (hvh : S vh) (hv : S v) : f vh ≤ f v + B := by
  have a := hup vh hvh; have b := hmin v hv; have c := hlow v hv; grind

end Diplom.T7

#print axioms Diplom.T7.row_gap
#print axioms Diplom.T7.row_below
#print axioms Diplom.T7.row_exact
#print axioms Diplom.T7.decision_loss
