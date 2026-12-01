# Reproductor (a): nvfortran 26.9 no calcula `amax = maxval(...)` en código de dispositivo

Reproductor para un posible reporte a NVIDIA (no enviado). Sin MUSCLE: Fortran + OpenMP offload. Medido el 2026-11-30; en MUSCLE se rodea (D-057).

## Entorno

- nvfortran 26.9-0 (HPC SDK 26.9), CUDA 13.3 (ptxas V13.3.73), driver 595.99.02.
- GPU NVIDIA GeForce RTX 5060 (cc120), Linux x86-64 (kernel 7.0.0-44).
- Sin LTO de dispositivo (`-gpu=cc120`).

## Síntoma

En una rutina `!$omp declare target`, una variable local real asignada con `maxval` y cuyo único uso es pasarse
**por referencia** a una función:

```fortran
amax = maxval(abs(x))      ! o maxval(t)
e = fexp(amax)             ! fexp: devuelve el exponente binario de su argumento
```

el código de dispositivo **no calcula ni guarda `amax`**: se pasa a `fexp` la dirección de una ranura de pila
(`__local_depot`) en la que nunca se escribe, y `fexp` lee basura. En el código de host la misma rutina es correcta.

## Archivos

| Archivo | Qué es |
|---|---|
| `min_fp.f90` | módulo `min_fp`: `fexp(x)` (exponente a partir de los bits), compilado aparte |
| `min_k.F90` | módulo `min_k`: `kexp(t, e)`, la rutina afectada; variantes por cpp (abajo) |
| `min_dirty.f90` | `dirty(v)`: llena 256 reales de pila con `v` y se los pasa a `sink` (compilado aparte) |
| `min_main.f90` | driver: 64 vectores, `kexp` en la GPU (tras `dirty` con relleno 0 y 2^40) y en el host |
| `run_min.sh` | compila (`build`, CPU; extrae el SASS de `kexp`) y corre (`run`, GPU) cada variante |
| `opt_min.sh` | sólo PTX: barrido de niveles de optimización y banderas |
| `evid/` | PTX (`kexp_bug.ptx`, `kexp_fix.ptx`), SASS (`kexp.sass`) e IR del front end a `-O0` (`kexp_O0_nosum.gpu.ll`) |

La sonda original, más grande (descomposición espectral 3x3, como en MUSCLE), no se incluye.

Banderas (las de la biblioteca y los tests de MUSCLE):

```
módulos: nvfortran -c -O3 -mp=gpu -gpu=cc120 -cpp -mp -fPIC -Munixlogical -Mnovect -Kieee
driver:  nvfortran -c -O3 -Mnovect -Kieee -Mnoinline -mp=gpu -gpu=cc120 -Munixlogical
enlace:  nvfortran -mp=gpu -gpu=cc120 min_main.o min_k.o min_fp.o min_dirty.o
```

## Variantes de `min_k.F90`

| Variante | cpp | Código |
|---|---|---|
| bug | — | `amax = maxval(abs(x))`; `s = sum(abs(x))`; `if (s == 0) return`; `e = fexp(amax)` |
| fix (control) | `-DFIX` | `e = fexp(maxval(abs(x)))` (la expresión en vez de la local) |
| noret | `-DNORET` | sin el `return` temprano |
| nosum | `-DNOSUM` | sin `s` ni el `return` (lo mínimo: dos sentencias) |
| maxt | `-DNOSUM -DMAXT` | `amax = maxval(t)` (sin `abs`, sin copia) |
| max2 (control) | `-DNOSUM -DMAX2` | `amax = max(abs(t(1)), abs(t(2)))` (sin `maxval`) |
| plain (control) | `-DNOSUM -DPLAIN` | `amax = t(1) + 1.0` |
| vol (control) | `-DNOSUM -DVOL` | `amax` con `volatile` |
| localf | `-DNOSUM -DLOCALF` | la función llamada está en el mismo módulo (`fexp_here`, se expande en línea) |

## Resultados

### Ejecución en la RTX 5060 (hecho; `out/min_run.txt`)

Los vectores de prueba tienen su mayor |t(i)| en [128, 256): exponente esperado 8 (el driver imprime los 6 primeros de 64).

| Variante | e en el host | e en la GPU (relleno 0 y 2^40) | malos de 64 |
|---|---|---|---|
| bug | 8 8 8 8 8 8 | -126 en todos | 64 |
| fix (control) | 8 ... | 8 ... | 0 |
| noret | 8 ... | -126 | 64 |
| nosum | 8 ... | -126 | 64 |
| maxt | 8 ... | -126 | 64 |
| localf | 8 ... | -126 | 64 |
| max2 (control) | 7 8 8 8 8 8 | igual | 0 |
| plain (control) | 6 3 4 6 8 8 | igual | 0 |
| vol (control) | 8 ... | 8 ... | 0 |

-126 = exponente que `fexp` da para los bits 0: la ranura de pila que recibe vale 0 (en este driver el relleno con
`dirty` no llega a esa ranura; en la sonda grande, no incluida, sí: con relleno 1e30 el error relativo de
los autovalores pasaba de 2e-7 a 0.54).

### Código generado (hecho; estático, sin GPU)

- **PTX de `kexp`, variante nosum** (`opt_min.sh`): ni una carga de `t`, ni `max`, ni `st.local`; sólo
  `add.u64 %rd2, %SP, 0` y la llamada `min_fp_fexp_(%rd2)`. En bug, las 6 cargas de `t` están (para `sum`) pero no hay
  máximo ni almacenamiento de `amax`. En fix, `max`/`selp` y `st.local` antes de la llamada.
- **Todos los niveles de optimización**: `-O0`, `-O1`, `-O2`, `-O3`, `-fast`, con y sin `-Kieee -Mnovect`, igual
  (`opt_min.sh`, tabla abajo). Por lo tanto no es una optimización de NVVM ni de ptxas.
- **IR del front end a `-O0`** (`-gpu=keep`, `evid/kexp_O0_nosum.gpu.ll`): el bucle de `maxval` (línea 21 de la
  fuente) es un bucle vacío de 6 vueltas que sólo incrementa el contador; ninguna carga de `t`, ninguna comparación,
  ningún `store` a la `alloca` de `amax` (`%lsym2__1_0`), cuya dirección se pasa luego a `min_fp_fexp_`. **La falla está
  en la generación de código de dispositivo de nvfortran (front end), antes de NVVM.**
- Con `localf` (llamada dentro del mismo módulo, que se expande en línea) el PTX de `kexp` queda en
  `st.b32 [%rd1], -126`: la constante que resulta de leer un `amax` nunca escrito (cero).
- SASS (`evid/kexp.sass`, variante bug): `R4 = R1 + base local` se pasa a `fexp` sin ninguna `STL` previa a esa
  dirección; en fix hay la cadena `FSETP/FSEL` y `STL [R1+...]` antes del `CALL`.

Barrido de banderas (columnas: instrucciones de máximo/selección/comparación, `st.local`, cargas de 32 bits en el PTX de
`kexp`):

| Banderas | nosum | bug | fix | max2 | vol |
|---|---|---|---|---|---|
| `-O0` | 0 / 0 / 0 | 1 / 0 / 6 | 7 / 1 / 6 | 1 / 1 / 2 | 6 / 0 / 6 |
| `-O1`, `-O2`, `-O3`, `-fast` | 0 / 0 / 0 | 1 / 0 / 6 | 7 / 1 / 6 | 1 / 1 / 2 | 6 / 0 / 6 |
| `-O3 -Kieee -Mnovect [...]` | 0 / 0 / 0 | 1 / 0 / 6 | 13 / 1 / 6 | 1 / 1 / 2 | 11 / 0 / 6 |

(en bug el 1 es la comparación `s == 0`; vol guarda con `st.volatile`, que el contador no cuenta).

### Otras formas (hecho; PTX, `min_k2.F90`, `opt_min2.sh`, `out/opt_min2.txt`)

| Rutina | Código | ¿Se calcula la reducción? |
|---|---|---|
| `k_ret` | `amax = maxval(abs(t)); r = amax` (sin llamada) | sí |
| `k_expr` | `e = fexp(amax + 0.5)` (la local dentro de una expresión) | sí |
| `k_both` | `e = fexp(amax); r = amax` | sí (y se guarda antes de la llamada) |
| `k_minval` | `amin = minval(abs(t)); e = fexp(amin)` | **no** |
| `k_sum` | `s = sum(abs(t)); e = fexp(s)` | **no** |
| `k_loop` | máximo con un bucle explícito; `e = fexp(amax)` | sí |
| `k_acc` | la forma bug con `!$acc routine seq` y `-acc` (en vez de OpenMP) | **no** |

## Resumen para el reporte

- Esperado: `e = fexp(maxval(abs(x)))` igual con o sin la variable intermedia.
- Real: en código de dispositivo (OpenMP `-mp=gpu` y también OpenACC `-acc`, cc120, sin LTO), una local asignada con
  un intrínseco reductor (`maxval`, `minval`, `sum`) cuyo **único uso es ser argumento actual pasado por referencia**
  no se calcula ni se guarda: el llamado lee memoria local no inicializada. Da igual que el llamado esté en otro módulo
  compilado aparte o en el mismo (expandido en línea, el resultado queda constante). Pasa en todos los niveles de
  optimización; el IR del front end a `-O0` ya no tiene el cálculo (bucle vacío). Lo evitan: usar la local en otra
  parte, pasar una expresión, `max(...)` explícito o un bucle escrito a mano, `volatile`. El código de host es correcto.
- Cómo correrlo: `bash run_min.sh build && bash run_min.sh run` (o `all`); `bash opt_min.sh` y `bash opt_min2.sh` para
  el PTX.

## Hipótesis (sin comprobar)

- La expansión en línea de los intrínsecos reductores en código de dispositivo escribe el resultado en un temporal y la
  asignación a la local se pierde cuando la local sólo se usa como dirección (argumento por referencia); cuando la local
  se lee como valor, el front end sí usa el temporal. No se miró el código de host intermedio ni otras versiones de
  nvfortran (sólo se probó 26.9).
