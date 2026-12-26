#!/usr/bin/env bash
# Проверяет все файлы .lean этой папки, печатает теоремы и аксиомы.
# Завершается с ошибкой, если файл не проверяется, есть sorry, admit, axiom, native_decide
# или теорема опирается на аксиому не из списка: propext, Quot.sound, Classical.choice.
# Другой lean можно указать так: LEAN=/путь/к/lean ./check.sh
set -u
cd "$(dirname "$(readlink -f "$0")")" || exit 1

LEAN="${LEAN:-$HOME/.lean-sddp/lean-4.37.1-linux/bin/lean}"
[ -x "$LEAN" ] || LEAN="$(command -v lean)" || { echo "lean не найден"; exit 1; }
"$LEAN" --version

# Порядок важен: каждый файл использует предыдущие.
FILES="Common T1_Nonconvex T2_Relax T3_Penalty T4_Layers T5_SAA T6_Option T7_Row"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT
fail=0
total=0

for f in *.lean; do
  case " $FILES " in *" ${f%.lean} "*) ;; *) echo "ОШИБКА: $f не входит в список проверки"; fail=1;; esac
done

# Запрещённые слова ищутся в тексте без строк «#print axioms».
if grep -nwE 'sorry|admit|axiom|native_decide|sorryAx|unsafe|implemented_by|extern' *.lean \
    | grep -v '#print axioms'; then
  echo "ОШИБКА: запрещённое слово в исходном тексте"; fail=1
fi

for m in $FILES; do
  start=$(date +%s.%N)
  LEAN_PATH="$OUT" nice -n 10 "$LEAN" -o "$OUT/$m.olean" "$m.lean" > "$OUT/$m.log" 2>&1
  code=$?
  printf '\n== %s.lean: код %d, %.1f с\n' "$m" "$code" \
    "$(echo "$(date +%s.%N) - $start" | bc | tr . "$(locale decimal_point)")"
  if [ $code -ne 0 ]; then cat "$OUT/$m.log"; fail=1; continue; fi
  if grep -nE "sorry|: error" "$OUT/$m.log"; then echo "ОШИБКА в $m"; fail=1; fi
  # Длинный список аксиом Lean переносит на новую строку; склеиваем.
  tr '\n' ' ' < "$OUT/$m.log" | sed "s/ 'Diplom/\n'Diplom/g" | sed 's/  */ /g' > "$OUT/$m.ax"
  while IFS= read -r line; do
    case "$line" in
      *"does not depend on any axioms"*)
        total=$((total + 1)); echo "  $line" ;;
      *"depends on axioms:"*)
        total=$((total + 1)); echo "  $line"
        extra=$(echo "$line" | sed 's/.*\[//; s/\].*//' | tr ',' '\n' | tr -d ' ' \
          | grep -vxE 'propext|Quot\.sound|Classical\.choice|')
        if [ -n "$extra" ]; then echo "  ОШИБКА: лишняя аксиома: $extra"; fail=1; fi ;;
      *) [ -n "${line// /}" ] && echo "  сообщение: $line" ;;
    esac
  done < <(cat "$OUT/$m.ax"; echo)
  want=$(grep -c '^#print axioms' "$m.lean")
  got=$(grep -cE 'axioms' "$OUT/$m.ax")
  if [ "$want" -ne "$got" ]; then echo "  ОШИБКА: запрошено $want теорем, получено $got"; fail=1; fi
done

echo
if [ $fail -eq 0 ]; then
  echo "ИТОГ: проверка пройдена, главных теорем: $total"
else
  echo "ИТОГ: ПРОВЕРКА НЕ ПРОЙДЕНА"; exit 1
fi
