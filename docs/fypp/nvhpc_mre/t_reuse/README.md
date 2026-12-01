# Reproductor (c): nvfortran 26.9 desde `-O2` adelanta la escritura de un temporal reutilizado entre dos llamadas incrustadas

Reproductor para un posible reporte a NVIDIA (no enviado). Sin MUSCLE y sin GPU: el error aparece en el código de host.
Medido el 2026-11-28; en MUSCLE se rodea con un segundo temporal (`tq` en `yield_hess_apply_yld2004p_3D`, D-057).

## Síntoma

`happly` (`r_law.f90`) sigue el patrón de la Hessiana de Yld2004p: un temporal `t` de un tipo de 6 componentes recibe dos
transformaciones lineales y después los dos argumentos de dos *pull-back* (`pull`, otro módulo) cuyos resultados se suman:

```fortran
t%vals = zp
res = pull(L1, c1, t)
t%vals = zq
res = res + pull(L2, c2, t)
```

Con nvfortran `-O2` o más, al incrustar los dos `pull` el compilador adelanta la segunda escritura de `t` sobre el primer
uso: el resultado tiene errores O(1). `r_main.f90` compara con el mismo cálculo hecho con matrices sobre 1000 entradas
aleatorias e imprime el mayor error relativo.

## Archivos

| Archivo | Qué es |
|---|---|
| `r_types.f90` | tipo `ten` de 6 componentes devuelto por valor (como los tensores) |
| `r_lin.f90` | `lin` (y = L : x) y `pull` (r = Lᵀ : x), bloque normal 3×3 y cortes escalados |
| `r_law.f90` | `happly`; `-DVARIANT=0` original (`t` reutilizado), `1` un segundo temporal `tq` (el rodeo), `2` temporales para los resultados |
| `r_main.f90` | driver: error relativo frente al cálculo con matrices |
| `run.sh` | compila cada archivo por separado (como la biblioteca) con nvfortran, ifx y gfortran y corre cada variante; `bash run.sh <carpeta de las fuentes>` |

## Resultados (hecho)

| Variante | nvfortran `-O0` | nvfortran `-O2`, `-O3`, `-O3 -Mnovect -Kieee` | ifx `-O3`, `-O3 -ipo` | gfortran `-O3` |
|---|---|---|---|---|
| 0 (`t` reutilizado) | bien | error relativo 1.10 | bien | bien |
| 1 (`tq`) | bien | bien | bien | bien |
| 2 (`rp`, `rq`) | bien | bien | bien | bien |

En la biblioteca, ifx `-ipo` también fallaba con la variante 2 (un temporal que recibe el resultado de una función); eso
no se reproduce fuera de la biblioteca. La variante 1 pasa con todos.
